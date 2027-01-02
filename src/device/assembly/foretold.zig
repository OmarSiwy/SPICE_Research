//! Whether the devices of a lane stand where they were foretold: what each staged an iteration ago, and where it stood, in; whether its
//! currents and charges at the iterate are those its slopes gave there, out. A linear solve balances every row with the foretold currents, so an
//! iterate where the real ones are the same is a point of the circuit, however far the rounding of large linear terms still moves it; and one
//! where they are not is none, however well that rounding hides them. SPICE asks the same of each device's currents in every iteration.
//! Not asked: a device whose block an assembly reads in place of its partials (`Layout.blocked`), for its currents are not staged.
//! Cites: ngspice 47 `asrccnvt.c`, `diocnvt.c`; docs/DECISIONS.md SC18.
//!
//! Contents:
//! - `pub const Foretold = struct`: what one lane batch's devices staged an iteration ago.
//!     - `pub fn keep(past: *Foretold, gpa: Allocator, stage: *const Stage, x: []const f64) Allocator.Error!void`
//!     - `pub fn holds(past: *const Foretold, circuit: *const Circuit, layout: Layout, stage: *const Stage, x: []const f64, voltage: []const bool, accuracy: core.Accuracy, lane: usize) bool`
//! - `pub fn farthest(circuit: *const Circuit, layout: Layout, x: []const f64, voltage: []const bool, lane: usize, lanes: u32, into: []f64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const staged_file = @import("staged.zig");
const Stage = @import("stage.zig").Stage;
const Layout = @import("stage.zig").Layout;
const Circuit = core.circuit.Circuit;
const laneIndex = core.lanes.laneIndex;
const unknowns_max = device.contract.unknowns_max;

/// What one lane batch's devices staged an iteration ago, and the iterate they stood at. Empty until the first `keep`.
pub const Foretold = struct {
    /// `Stage.cells`, then the unknown plane with its ground.
    kept: []f64 = &.{},

    /// Keeps what `stage` holds at `x`, for every lane, in the stage's own allocator, which frees it with the stage. Allocates at the
    /// first call alone, for few runs ever ask. Errors: `OutOfMemory`. Asserts one stage a `Foretold`.
    pub fn keep(past: *Foretold, gpa: Allocator, stage: *const Stage, x: []const f64) Allocator.Error!void {
        if (past.kept.len == 0) past.kept = try gpa.alloc(f64, stage.cells.len + x.len);
        assert(past.kept.len == stage.cells.len + x.len);
        @memcpy(past.kept[0..stage.cells.len], stage.cells);
        @memcpy(past.kept[stage.cells.len..], x);
    }

    /// Whether every device of `lane` that `stage` now holds at `x` has the currents and charges that its slopes at the kept iterate foretold: a
    /// current within `reltol` of itself and `abstol`, or `vntol` where its row is an equation of volts (`voltage` false), a charge within `reltol` of itself or
    /// `chgtol`, the larger, as the truncation test has it. False on NaN, and where nothing was kept. Asserts the planes' sizes. Scalar: it is asked once in
    /// a solve that would else fail.
    pub fn holds(past: *const Foretold, circuit: *const Circuit, layout: Layout, stage: *const Stage, x: []const f64, voltage: []const bool, accuracy: core.Accuracy, lane: usize) bool {
        if (past.kept.len == 0) return false;
        const lanes = stage.lane_count;
        assert(x.len == @as(usize, layout.entry_count) * lanes and past.kept.len == stage.cells.len + x.len);
        assert(voltage.len + 1 == layout.entry_count and lane < lanes);
        const cells = past.kept[0..stage.cells.len];
        const before = past.kept[stage.cells.len..];
        for (circuit.batches, layout.offsets, layout.staged, layout.blocked_of) |batch, offsets, staged, place| {
            if (batch.plane != .iteration or place != Layout.unblocked) continue;
            const record = device.layoutOf(device.kindOf(batch));
            for (0..offsets.instance_count) |instance| {
                // Of each row the current, then the charge.
                var miss: [2][unknowns_max]f64 = @splat(@splat(0));
                var size: [2][unknowns_max]f64 = @splat(@splat(0));
                for (staged.outputs, 0..) |output, number| {
                    const kind = @intFromBool(output.plane == .q or output.plane == .c);
                    const cell = laneIndex(device.staging.cellOf(offsets.first_cell, offsets.instance_count, @intCast(number), @intCast(instance)), lane, lanes);
                    var buffer: [staged_file.places_max]staged_file.Place = undefined;
                    for (staged_file.placesOf(record, output, &buffer)) |entered| {
                        const change = if (entered.column) |column| change: {
                            const at = laneIndex(layout.entries[offsets.first_unknown + @as(usize, column) * offsets.instance_count + instance], lane, lanes);
                            break :change -cells[cell] * (x[at] - before[at]);
                        } else stage.cells[cell] - cells[cell];
                        miss[kind][entered.row] += if (entered.minus) -change else change;
                        if (entered.column == null) size[kind][entered.row] += @abs(stage.cells[cell]);
                    }
                }
                for (0..record.unknown_count) |row| {
                    const entry = layout.entries[offsets.first_unknown + row * offsets.instance_count + instance];
                    if (entry == voltage.len) continue; // ground's row is no equation
                    if (!(@abs(miss[0][row]) <= accuracy.reltol * size[0][row] + if (voltage[entry]) accuracy.abstol else accuracy.vntol)) return false;
                    if (!(@abs(miss[1][row]) <= accuracy.reltol * @max(size[1][row], accuracy.chgtol))) return false;
                }
            }
        }
        return true;
    }
};

/// Of each unknown the volts of the farthest node of any device of its iteration plane that reads it, zero where none does. A kernel takes its device's volts from
/// one of its own nodes, so what a device makes of the difference of two others is known to the last digit of the farthest alone: 10 siemens between two
/// nodes at 0 V, whose device ends at 20 V, move by 3.6e-14 A. Asserts the sizes. Scalar: asked where `holds` is.
pub fn farthest(circuit: *const Circuit, layout: Layout, x: []const f64, voltage: []const bool, lane: usize, lanes: u32, into: []f64) void {
    assert(into.len == voltage.len and x.len == voltage.len * lanes);
    @memset(into, 0);
    for (circuit.batches, layout.offsets) |batch, offsets| if (batch.plane == .iteration) for (0..offsets.instance_count) |instance| {
        const own = layout.entries[offsets.first_unknown + instance ..];
        var most: f64 = 0;
        for ([_]bool{ false, true }) |known| for (0..device.layoutOf(device.kindOf(batch)).unknown_count) |row| {
            const entry = own[row * offsets.instance_count];
            if (entry == voltage.len or !voltage[entry]) continue;
            if (known) into[entry] = @max(into[entry], most) else most = @max(most, @abs(x[laneIndex(entry, lane, lanes)]));
        };
    };
}
