//! Whether the devices of a lane stand where they were foretold: what each staged an iteration ago, and where it stood, in; whether its
//! currents at the iterate are those its slopes gave there, out. A linear solve balances every row with the foretold currents, so an
//! iterate where the real ones are the same is a point of the circuit, however far the rounding of large linear terms still moves it; and one
//! where they are not is none, however well that rounding hides them. SPICE asks the same of each device in every iteration.
//! Not asked: a device whose block an assembly reads in place of its partials (`Layout.blocked`), for its currents are not staged; and charges.
//! Cites: ngspice 47 `asrccnvt.c`, `diocnvt.c`; docs/DECISIONS.md SC18.
//!
//! Contents:
//! - `pub const Foretold = struct`: what one lane batch's devices staged an iteration ago.
//!     - `pub fn keep(past: *Foretold, gpa: Allocator, stage: *const Stage, x: []const f64) Allocator.Error!void`
//!     - `pub fn holds(past: *const Foretold, circuit: *const Circuit, layout: Layout, stage: *const Stage, x: []const f64, voltage: []const bool, accuracy: core.Accuracy, lane: usize) bool`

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

    /// Whether every device of `lane` that `stage` now holds at `x` has the currents that its slopes at the kept iterate foretold, each
    /// within `reltol` of itself and `abstol`, or `vntol` where its row is an equation of volts (`voltage` false). False on NaN, and where nothing was kept.
    /// Asserts the planes' sizes. Scalar: it is asked once in a solve that would else fail.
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
                var miss: [unknowns_max]f64 = @splat(0);
                var size: [unknowns_max]f64 = @splat(0);
                for (staged.outputs, 0..) |output, number| {
                    if (output.plane != .f and output.plane != .g) continue;
                    const cell = laneIndex(device.staging.cellOf(offsets.first_cell, offsets.instance_count, @intCast(number), @intCast(instance)), lane, lanes);
                    var buffer: [staged_file.places_max]staged_file.Place = undefined;
                    for (staged_file.placesOf(record, output, &buffer)) |entered| {
                        const change = if (entered.column) |column| change: {
                            const at = laneIndex(layout.entries[offsets.first_unknown + @as(usize, column) * offsets.instance_count + instance], lane, lanes);
                            break :change -cells[cell] * (x[at] - before[at]);
                        } else stage.cells[cell] - cells[cell];
                        miss[entered.row] += if (entered.minus) -change else change;
                        if (entered.column == null) size[entered.row] += @abs(stage.cells[cell]);
                    }
                }
                for (miss[0..record.unknown_count], size[0..record.unknown_count], 0..) |off, current, row| {
                    const entry = layout.entries[offsets.first_unknown + row * offsets.instance_count + instance];
                    if (entry == voltage.len) continue; // ground's row is no equation
                    if (!(@abs(off) <= accuracy.reltol * current + if (voltage[entry]) accuracy.abstol else accuracy.vntol)) return false;
                }
            }
        }
        return true;
    }
};
