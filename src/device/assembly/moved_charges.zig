//! Staged charges at another point: the cells of the last `linearize` and a
//! displacement in, each charge moved along its own staged partials, `q + c
//! dv`, out. A window of time steps reads its charges so: a limited device's
//! at the iterate and a published step's after its last update, with no
//! evaluation. What a batch stages, and which partials it leaves out, is its
//! layout's (`staged.zig`): a kernel's column of the reference terminal is
//! minus the sum of the others.
//! Cites: docs/DECISIONS.md TW5 and TW10; round 5 `window` (`win.cpp`, `Sh`).
//!
//! Contents:
//! - `pub fn carryCharges(circuit: *const Circuit, layout: Layout, stage: *Stage) void`
//! - `pub fn moveCharges(circuit: *const Circuit, layout: Layout, stage: *Stage, step: []const f64, pool: *exec.Pool, width: exec.Width) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const planes = @import("stage.zig");
const replay = @import("replay.zig");
const staging = device.staging;
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;
const Layout = planes.Layout;
const Stage = planes.Stage;

/// A displacement of a batch's columns from its evaluated point to its iterate.
const FromPoint = struct {
    iterate: []const f64,
    point: []const f64,

    fn at(from: FromPoint, column: usize, element: usize, lanes: usize) f64 {
        return from.iterate[column * lanes + element] - from.point[column * lanes + element];
    }
};

/// A displacement of a batch's columns by a step of the circuit's unknowns.
const ByStep = struct {
    entries: []const u32,
    step: []const f64,
    lanes: usize,

    fn at(by: ByStep, column: usize, element: usize, lanes: usize) f64 {
        assert(lanes == by.lanes);
        return by.step[laneIndex(by.entries[column + element / lanes], element % lanes, lanes)];
    }
};

/// Carries the staged charges of every limiting batch from the point its
/// last `linearize` evaluated, `stage.limited`, back to the iterate along
/// their staged capacitances, as `linearize` carries the currents. A step
/// solved alone leaves them at the point, which only costs it iterations;
/// a step whose charges other steps read under iteration (`window`) must
/// not. The bytes do not depend on the lanes a batch holds. Allocates nothing.
pub fn carryCharges(circuit: *const Circuit, layout: Layout, stage: *Stage) void {
    for (circuit.batches, 0..) |batch, index| {
        if (!device.layoutOf(device.kindOf(batch)).limits) continue;
        moveBatch(circuit, layout, stage, index, FromPoint{ .iterate = stage.unknowns, .point = stage.limited });
    }
}

/// Moves the staged charges of every batch along their staged capacitances
/// by `step`, a displacement of the unknowns laid out as `linearize`'s `x`,
/// ground's entry zero: `q + c step`, the charges of the linear models of
/// the last `linearize` at the point `step` away. A batch of constant partials
/// keeps its charges at zero volts and is left to its reader (`StepCharges.read`).
/// Allocates nothing. Asserts the plane's length.
/// A batch that replays has its charges read off its transistors' own lines
/// there (`replay.moveCharges`), across `pool`.
pub fn moveCharges(circuit: *const Circuit, layout: Layout, stage: *Stage, step: []const f64, pool: *exec.Pool, width: exec.Width) void {
    assert(step.len == @as(usize, layout.entry_count) * stage.lane_count);
    // The currents stay behind where they were.
    if (stage.kept != null) replay.moveCharges(circuit, layout, stage, step, pool, width);
    for (circuit.batches, 0..) |batch, index| {
        if (batch.plane == .step_size) continue;
        if (stage.kept) |kept| if (kept.replays(index)) continue;
        moveBatch(circuit, layout, stage, index, ByStep{ .entries = layout.entries, .step = step, .lanes = stage.lane_count });
    }
}

// ---- private ----

/// Adds to the staged charges of batch `index` their staged partials times
/// `displacement` of each column. A partial by an unknown that floats with
/// the model's reference is, negated, the reference's too (`placesOf`).
fn moveBatch(circuit: *const Circuit, layout: Layout, stage: *Stage, index: usize, displacement: anytype) void {
    const lanes: usize = stage.lane_count;
    const offsets = layout.offsets[index];
    const record = device.layoutOf(device.kindOf(circuit.batches[index]));
    const outputs = layout.staged[index].outputs;
    for (outputs, 0..) |output, partial_index| {
        if (output.plane != .c) continue;
        // A constant capacitance stages no charge.
        const site: u32 = for (outputs, 0..) |charge, position| {
            if (charge.plane == .q and charge.row == output.row) break @intCast(position);
        } else continue;
        const charges = staging.column(f64, stage.cells, offsets.first_cell, offsets.instance_count, site, stage.lane_count);
        const partials = staging.column(f64, stage.cells, offsets.first_cell, offsets.instance_count, @intCast(partial_index), stage.lane_count);
        const column = @as(usize, offsets.first_unknown) + @as(usize, output.column) * offsets.instance_count;
        const floats = record.floating >> @intCast(output.column) & 1 != 0;
        const reference = @as(usize, offsets.first_unknown) + @as(usize, record.reference) * offsets.instance_count;
        for (charges, partials, 0..) |*charge, partial, element| {
            const moved = displacement.at(column, element, lanes);
            charge.* += partial * (if (floats) moved - displacement.at(reference, element, lanes) else moved);
        }
    }
}

// ---- tests ----

const testing = std.testing;

test "a charge moved along its linear model is the charge evaluated there, kernel or not" {
    // Oracle: the evaluation at the moved point, for steps of tens of microvolts, over which
    // a charge bends by far less than a hundredth of what it moves. Every terminal moves by
    // its own step, the reference among them, whose partials a kernel does not stage; two
    // lanes; a transistor with four parallel devices and one with its gate on its drain.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const words = try device.example(gpa, .bsim4va_bench);
    defer gpa.free(words);
    for ([2]device.Kind{ .bsim4va_bench, .bsim4va }) |kind| {
        if (kind == .bsim4va) device.withoutKernel(.bsim4va, words);
        var circuit = built: {
            var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 4, .batches = 1 });
            errdefer b.deinit();
            const nodes = [4]core.circuit.NodeId{ b.node("d"), b.node("g"), b.node("s"), b.node("b") };
            const batch = try device.productionCard(&b, .bsim4va, words, 2);
            try testing.expectEqual(kind, batch.kind);
            try batch.instance(&b, &.{ nodes[0], nodes[1], nodes[2], nodes[3] }, &.{.{ .name = "mfactor", .value = 4 }});
            try batch.instance(&b, &.{ nodes[0], nodes[0], nodes[2], nodes[3] }, &.{});
            break :built try b.finish();
        };
        defer circuit.deinit();
        var layout: Layout = try .init(gpa, &circuit);
        defer layout.deinit(gpa);
        var stage: Stage = try .init(gpa, &circuit, layout, 2, .none);
        defer stage.deinit(gpa);
        const x = [_]f64{ 0.9, 0.3, 0.7, 1.1, 0.2, 0.05, -0.1, 0, 0, 0 };
        const step = [_]f64{ 1e-5, -2e-5, 3e-5, 2e-5, -4e-5, 5e-5, 2e-5, -1e-5, 0, 0 };
        var there: [x.len]f64 = undefined;
        for (&there, x, step) |*value, from, by| value.* = from + by;
        const at = try gpa.alloc(f64, stage.cells.len);
        defer gpa.free(at);
        const ahead = try gpa.alloc(f64, stage.cells.len);
        defer gpa.free(ahead);

        evaluateAt(circuit, layout, &stage, &there, &pool);
        @memcpy(ahead, stage.cells);
        evaluateAt(circuit, layout, &stage, &x, &pool);
        @memcpy(at, stage.cells);
        moveCharges(&circuit, layout, &stage, &step, &pool, .w4);
        try expectCharges(layout, stage, at, ahead);

        // The same the other way: evaluated at the moved point, carried back to the iterate.
        evaluateAt(circuit, layout, &stage, &there, &pool);
        for (0..circuit.batches[0].terminal_count + circuit.batches[0].internal_count) |column| for (0..2) |instance| for (0..2) |lane| {
            const entry = layout.entries[column * 2 + instance];
            stage.unknowns[(column * 2 + instance) * 2 + lane] = x[laneIndex(entry, lane, 2)];
        };
        carryCharges(&circuit, layout, &stage);
        try expectCharges(layout, stage, ahead, at);
    }
}

/// The one batch of `circuit` at `x`, which was its last point too: its limiter leaves it there.
fn evaluateAt(circuit: Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool) void {
    for (layout.entries, 0..) |entry, at| for (0..stage.lane_count) |lane| {
        const value = x[laneIndex(entry, lane, stage.lane_count)];
        stage.unknowns[at * stage.lane_count + lane] = value;
        stage.limited[at * stage.lane_count + lane] = value;
    };
    @import("run.zig").linearize(circuit.batches[0], layout.offsets[0], stage, .{ .first = 0, .end = @as(usize, layout.offsets[0].instance_count) * stage.lane_count }, .nothing, pool, .w4);
}

/// Every staged charge of `stage` against `want`, within a hundredth of the
/// largest way one went from `from`; and at least one that went.
fn expectCharges(layout: Layout, stage: Stage, from: []const f64, want: []const f64) !void {
    const offsets = layout.offsets[0];
    var furthest: f64 = 0;
    for ([_]bool{ true, false }) |measuring| for (layout.staged[0].outputs, 0..) |output, index| {
        if (output.plane != .q) continue;
        const first = @as(usize, device.staging.cellOf(offsets.first_cell, offsets.instance_count, @intCast(index), 0)) * stage.lane_count;
        for (first..first + offsets.instance_count * stage.lane_count) |cell| {
            if (measuring) furthest = @max(furthest, @abs(want[cell] - from[cell])) else try testing.expectApproxEqAbs(want[cell], stage.cells[cell], furthest / 100);
        }
    };
    try testing.expect(furthest > 0);
}
