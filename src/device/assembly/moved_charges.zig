//! Staged charges at another point: the cells of the last `linearize` and a
//! displacement in, each charge moved along its own staged partials, `q + c
//! dv`, out: a limited device's back at the iterate, and a published step's
//! after its last update, with no evaluation. What a batch stages, and which
//! partials it leaves out, is its layout's (`staged.zig`): a kernel's column
//! of the reference terminal is minus the sum of the others.
//! Cites: docs/DECISIONS.md TW5 and TW10; round 5 `window` (`win.cpp`, `Sh`).
//!
//! Contents:
//! - `pub const Which = enum`: the charges that hold a current, or all.
//! - `pub fn carryCharges(circuit: *const Circuit, layout: Layout, stage: *Stage, which: Which, lanes: []const bool) void`
//! - `pub fn startCharges(circuit: *const Circuit, layout: Layout, stage: *Stage, charged: []const bool, forward: []u32, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn moveCharges(circuit: *const Circuit, layout: Layout, stage: *Stage, step: []const f64, pool: *exec.Pool, width: exec.Width) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const planes = @import("stage.zig");
const replay = @import("replay.zig");
const run = @import("run.zig");
const staging = device.staging;
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;
const Layout = planes.Layout;
const Stage = planes.Stage;

/// Which charges `carryCharges` takes: those that hold a current by its transit time (`Properties.stores`), or all.
pub const Which = enum { stored, all };

/// More siemens than any part has: a junction of 1e-14 A has them from 1.1 V on.
const siemens_most = 1e6;

/// A displacement of a batch's columns from its evaluated point to its iterate, for the charges of `sites`.
const FromPoint = struct {
    iterate: []const f64,
    point: []const f64,
    sites: device.Sites,

    fn at(from: FromPoint, column: usize, element: usize, lanes: usize) f64 {
        return from.iterate[column * lanes + element] - from.point[column * lanes + element];
    }

    fn moves(from: FromPoint, site: usize) bool {
        return site -% from.sites.first < from.sites.count;
    }
};

/// Behind a `linearize`, carries the staged charges of every limiting batch from the point it was evaluated at, `stage.limited`, back to the
/// iterate along their staged capacitances, as `linearize` carries the currents, in those of `lanes` that a limiter moved a device in. A step whose charges other
/// steps read under iteration (`window`) must not leave `all` of them there. One solved alone may, which only costs it iterations, but for the `stored`: they ask Newton for a
/// step too short by one plus the transit time over the time step, and a shorter time step makes it worse. A batch that replays has its charges at the iterate.
/// The bytes do not depend on the lanes a batch holds. Allocates nothing. Asserts one flag a lane.
pub fn carryCharges(circuit: *const Circuit, layout: Layout, stage: *Stage, which: Which, lanes: []const bool) void {
    assert(lanes.len == stage.lane_count);
    for (circuit.batches, 0..) |batch, index| {
        const kind = device.kindOf(batch);
        const record = device.layoutOf(kind);
        const sites: device.Sites = if (which == .all) .{ .first = 0, .count = record.site_count } else storesOf(kind);
        if (!record.limits or sites.count == 0) continue;
        if (stage.kept) |kept| if (kept.replays(index)) continue;
        for (lanes, stage.moved_lanes, 0..) |asked, moved, lane| if (asked and moved) moveLane(circuit, layout, stage, index, lane, .{ .iterate = stage.unknowns, .point = stage.limited, .sites = sites });
    }
}

/// Behind the `linearize` at the start: in the lanes `charged`, which start at volts that capacitors alone were given (`tran.Params.charged`), gives every device that conducts
/// more than `siemens_most` there the stored charges of its first iteration from zero volts, where its limiter leaves it. A free node starts at 0 V beside a charged
/// capacitor, and a diode between them would begin with the transit time of 1e24 A and take the run to let go of it; ngspice has every device at 0 V there. What its
/// capacitance holds on a line to those volts it keeps, and every gate all it has (docs/DECISIONS.md NL32, T21). In the other lanes such a device keeps it, for volts given to a node by name
/// may be the state of a latch. Writes into `forward` each lane's first such device, counted through the batches in their order, `maxInt` for none (T29). Allocates nothing. Asserts one flag and one place a lane.
pub fn startCharges(circuit: *const Circuit, layout: Layout, stage: *Stage, charged: []const bool, forward: []u32, pool: *exec.Pool, width: exec.Width) void {
    const lanes: usize = stage.lane_count;
    assert(charged.len == lanes and forward.len == lanes);
    @memset(forward, std.math.maxInt(u32));
    var before: u32 = 0;
    for (circuit.batches, layout.offsets, layout.staged, 0..) |batch, offsets, staged, index| {
        defer before += batch.instance_count;
        const sites = storesOf(device.kindOf(batch));
        if (sites.count == 0) continue;
        const elements = @as(usize, offsets.instance_count) * lanes;
        var found = false;
        // Scalar: once a run.
        for (0..elements) |element| {
            var most: f64 = 0;
            for (staged.outputs, 0..) |output, number| if (output.plane == .g) {
                most = @max(most, @abs(staging.column(f64, stage.cells, offsets.first_cell, offsets.instance_count, @intCast(number), stage.lane_count)[element]));
            };
            if (most <= siemens_most) continue;
            const lane = element % lanes;
            forward[lane] = @min(forward[lane], before + @as(u32, @intCast(element / lanes)));
            if (!charged[lane]) continue;
            found = true;
            for (0..batch.terminal_count + batch.internal_count) |unknown| stage.limited[columnOf(offsets, unknown) * lanes + element] = 0;
        }
        if (!found) continue;
        // The others stand where they stood.
        run.linearize(batch, offsets, stage, .{ .first = 0, .end = elements }, .nothing, pool, layout.widthOf(index, width));
        for (charged, 0..) |is_charged, lane| if (is_charged) moveLane(circuit, layout, stage, index, lane, .{ .iterate = stage.unknowns, .point = stage.limited, .sites = sites });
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
        moveBy(layout, stage, index, device.layoutOf(device.kindOf(batch)).reference, step);
    }
}

// ---- private ----

/// Adds to the staged charges of batch `index` their staged partials times what `step` moves their unknowns by, against the
/// displacement of the `reference` unknown where one floats with it. Scalar: each element has its unknowns somewhere else.
fn moveBy(layout: Layout, stage: *Stage, index: usize, reference: u8, step: []const f64) void {
    const offsets, const count: usize, const lanes: usize = .{ layout.offsets[index], layout.offsets[index].instance_count, stage.lane_count };
    for (layout.staged[index].moves) |move| {
        const charges = staging.column(f64, stage.cells, offsets.first_cell, offsets.instance_count, move.charge, stage.lane_count);
        const partials = staging.column(f64, stage.cells, offsets.first_cell, offsets.instance_count, move.partial, stage.lane_count);
        const entries = layout.entries[columnOf(offsets, move.column)..][0..count];
        const against: ?[]const u32 = if (move.floats) layout.entries[columnOf(offsets, reference)..][0..count] else null;
        for (entries, 0..) |entry, instance| for (0..lanes) |lane| {
            const moved = step[laneIndex(entry, lane, lanes)];
            charges[instance * lanes + lane] += partials[instance * lanes + lane] * (if (against) |own| moved - step[laneIndex(own[instance], lane, lanes)] else moved);
        };
    }
}

/// `moveBatch` for the elements of `lane`: where there is no other, side by side.
fn moveLane(circuit: *const Circuit, layout: Layout, stage: *Stage, index: usize, lane: usize, back: FromPoint) void {
    if (stage.lane_count == 1) return moveBatch(circuit, layout, stage, index, back, 0, 1);
    moveBatch(circuit, layout, stage, index, back, lane, stage.lane_count);
}

/// Adds to the staged charges of batch `index`, for its elements `first`, `first + stride` and so on, their staged partials times
/// `displacement` of each column. A partial by an unknown that floats with
/// the model's reference is, negated, the reference's too (`placesOf`).
fn moveBatch(circuit: *const Circuit, layout: Layout, stage: *Stage, index: usize, displacement: FromPoint, first: usize, stride: usize) void {
    const lanes: usize = stage.lane_count;
    const offsets = layout.offsets[index];
    const record = device.layoutOf(device.kindOf(circuit.batches[index]));
    for (layout.staged[index].moves) |move| {
        if (!displacement.moves(layout.staged[index].outputs[move.partial].row)) continue;
        const charges = staging.column(f64, stage.cells, offsets.first_cell, offsets.instance_count, move.charge, stage.lane_count);
        const partials = staging.column(f64, stage.cells, offsets.first_cell, offsets.instance_count, move.partial, stage.lane_count);
        // The unknowns that a card merges stand in one place of the circuit, but a limiter moves only the one behind the resistance: the last of those this charge reads.
        const own = std.mem.findScalarLast(u16, layout.staged[index].places, move.partial);
        const column = columnOf(offsets, if (own) |place| record.outputs[place].column else move.column);
        const reference = columnOf(offsets, record.reference);
        var element = first;
        while (element < charges.len) : (element += stride) {
            const moved = displacement.at(column, element, lanes);
            charges[element] += partials[element] * (if (move.floats) moved - displacement.at(reference, element, lanes) else moved);
        }
    }
}

/// The charge sites of `kind` that hold a current: its model's, and all of a kernel's, which are its nodes' sums.
fn storesOf(kind: device.Kind) device.Sites {
    const sites = device.propertiesOf(kind).stores;
    return if (sites.count == 0 or device.modelOfKernel(kind) == kind) sites else .{ .first = 0, .count = device.layoutOf(kind).site_count };
}

/// The column of the plane of unknowns that `unknown` of a batch at `offsets` has.
fn columnOf(offsets: planes.Offsets, unknown: usize) usize {
    return offsets.first_unknown + unknown * offsets.instance_count;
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
        @memset(stage.moved_lanes, true);
        carryCharges(&circuit, layout, &stage, .all, &.{ true, true });
        try expectCharges(layout, stage, ahead, at);
    }
}

test "a limited junction's charge stands on its tangent at the iterate, behind a resistance or on the terminal, and a lane beside it keeps its bits" {
    // Oracle: by hand, `q = tt i` of Shockley's law and its tangent, at the point ngspice's `DEVpnjlim` gives from 0.6 V. The first lane is a junction that stands where it stood.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const thermal = device.physics.thermalVoltage(300.15);
    const volts = [2]f64{ 0.55, 0.9 };
    const point = 0.6 + thermal * (2 + @log((volts[1] - 0.6) / thermal - 2));
    const at_point = 1e-9 * 1e-14 * @exp(point / thermal);
    for ([_]f64{ 0, 10 }) |ohms| {
        const words = try device.prepare(gpa, .diode, &.{ .{ .name = "is", .value = 1e-14 }, .{ .name = "tt", .value = 1e-9 }, .{ .name = "rs", .value = ohms } }, &.{});
        defer gpa.free(words);
        var circuit = built: {
            var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 2, .batches = 1 });
            errdefer b.deinit();
            const nodes = [2]core.circuit.NodeId{ b.node("a"), b.node("c") };
            try (try device.productionCard(&b, .diode, words, 1)).instance(&b, &nodes, &.{});
            break :built try b.finish();
        };
        defer circuit.deinit();
        var layout: Layout = try .init(gpa, &circuit);
        defer layout.deinit(gpa);
        var stage: Stage = try .init(gpa, &circuit, layout, 2, .none);
        defer stage.deinit(gpa);
        const site = for (layout.staged[0].outputs, 0..) |output, index| {
            if (output.plane == .q) break @as(u32, @intCast(index));
        } else unreachable;
        const x = try gpa.alloc(f64, @as(usize, layout.entry_count) * 2);
        defer gpa.free(x);
        var alone: f64 = undefined;
        for ([_]bool{ false, true }) |moves| {
            // Every unknown but the cathode and ground stands at the anode's volts, now and before.
            const root = @import("root.zig");
            for ([_][2]f64{ .{ volts[0], 0.6 }, .{ volts[0], if (moves) volts[1] else 0.6 } }, 0..) |of, pass| {
                for (0..layout.entry_count) |entry| for (0..2) |lane| {
                    x[laneIndex(entry, lane, 2)] = if (entry == 1 or entry == layout.entry_count - 1) 0 else of[lane];
                };
                if (pass == 0) root.seedLimits(&circuit, layout, &stage, x, &pool);
            }
            root.linearize(.iteration, &circuit, layout, &stage, x, &pool, .w4, .{ .io = testing.io, .ledger = null, .worker = 0, .query = @enumFromInt(0) });
            const charges = staging.column(f64, stage.cells, layout.offsets[0].first_cell, 1, site, 2);
            carryCharges(&circuit, layout, &stage, .stored, &.{ true, true });
            if (moves) {
                try testing.expectEqualSlices(bool, &.{ false, true }, stage.moved_lanes);
                try testing.expectEqual(alone, charges[0]);
                try testing.expectApproxEqRel(at_point * (1 + (volts[1] - point) / thermal), @abs(charges[1]), 1e-4);
            } else alone = charges[0];
        }
    }
}

/// The one batch of `circuit` at `x`, which was its last point too: its limiter leaves it there.
fn evaluateAt(circuit: Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool) void {
    for (layout.entries, 0..) |entry, at| for (0..stage.lane_count) |lane| {
        const value = x[laneIndex(entry, lane, stage.lane_count)];
        stage.unknowns[at * stage.lane_count + lane] = value;
        stage.limited[at * stage.lane_count + lane] = value;
    };
    run.linearize(circuit.batches[0], layout.offsets[0], stage, .{ .first = 0, .end = @as(usize, layout.offsets[0].instance_count) * stage.lane_count }, .nothing, pool, .w4);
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
