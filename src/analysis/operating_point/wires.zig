//! The operating point of a circuit with a wire that only a leak, a shut device or a capacitor holds: a batch and a lane in whose last factor rounding alone made
//! a pivot, or that found no point; the lane solved on a system that has one row of each such wire for what enters the whole of it, out. Which wires those are is
//! seen at a point, for a transistor is a wire where it conducts: at the one the lane has, which is right but for the levels of those wires, and then at the
//! one that was found, until it has no other. A lane without a point begins with what is wire whatever the volts.
//! From a point Newton goes on, so the state that was found stays. Without one a circuit whose gates float comes to rest in time first, for of two states that is
//! the one it comes up in (DECISIONS C14); any other climbs the ladder from zero, on which such wires are held first and let go last.
//! Cites: docs/DECISIONS.md C27 and C14.
//!
//! Contents:
//! - `pub fn mayFloat(gpa: Allocator, context: anytype, batch: anytype, lane: usize) Allocator.Error!bool`
//! - `pub fn solve(comptime T: type, gpa: Allocator, context: anytype, batch: anytype, lane: usize, nodes: []const core.UnknownId) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const assembly = @import("assembly");
const newton = @import("nonlinear").newton;
const linear = @import("linear");
const sparse_lu = @import("sparse_lu");
const adrift = @import("adrift.zig");
const heeded = @import("heeded.zig");
const late = @import("late.zig");
const laneIndex = core.lanes.laneIndex;

/// How far a current into every node moves one of them, over what it moves it by through its strongest link alone, where some wire may be too weakly held: a
/// hundredth of what it does where one is, for that is the lesser of 1e8 and what rounding leaves.
const far = 1e6;

/// How often a point may show other wires than it was found with.
const turns_max = 4;

/// Whether `lane`, which stands at a point of `batch`'s own factor with a pivot of rounding, can have a wire that is too weakly held: what a current into every
/// node does there, for one solve in place of a look at every device. Most such pivots are a transistor's. Errors: `OutOfMemory`.
pub fn mayFloat(gpa: Allocator, context: anytype, batch: anytype, lane: usize) Allocator.Error!bool {
    const lanes = batch.lane_count;
    const n: usize = context.circuit.unknown_count;
    const volts = try gpa.alloc(f64, n * lanes + n);
    defer gpa.free(volts);
    const moved, const strongest = .{ volts[0 .. n * lanes], volts[n * lanes ..] };
    for (moved, 0..) |*value, at| value.* = @floatFromInt(@intFromBool(context.system.voltage[at / lanes]));
    try linear.solve(context.linear, &batch.numeric, moved, gpa, context.pool, context.width);
    @memset(strongest, 0);
    const pattern = context.system.conductance.pattern;
    for (pattern.row_of, 0..) |row, slot| strongest[row.index()] = @max(strongest[row.index()], @abs(batch.planes.jacobian[laneIndex(slot, lane, lanes)]));
    return for (strongest, 0..) |siemens, unknown| {
        // False is for no number as well.
        if (context.system.voltage[unknown] and !(@abs(moved[laneIndex(unknown, lane, lanes)]) * siemens < far)) break true;
    } else false;
}

/// Solves `lane` of `batch` (`operating_point.Batch`), whose climb has ended, with a row of each wire that is too weakly held for the matrix there, and gives it
/// that point; nothing is done where no wire is, nor where a node of `nodes`, those that no direct current reaches, has a charge that is summed along the path of
/// the volts, for what a slow rise left there is no solve's to find again. Errors: `OutOfMemory`. Asserts a system whose every row is its own.
pub fn solve(comptime T: type, gpa: Allocator, context: anytype, batch: anytype, lane: usize, nodes: []const core.UnknownId) Allocator.Error!void {
    assert(context.system.summed == null);
    const lanes = batch.lane_count;
    const n: usize = context.circuit.unknown_count;
    const stood = batch.state.verdicts[lane] == .converged;
    if (stood and try adrift.atDevice(gpa, context.circuit, nodes, .path) != null) return;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var lone = try heeded.loneOf(gpa, context, batch, lane);
    defer lone.deinit(gpa);
    const held = try arena.alloc(u32, lone.anchors.items.len);
    for (held, lone.anchors.items) |*node, anchor| node.* = anchor.node.index();
    const x = try arena.alloc(f64, n + 1);
    for (x, 0..) |*value, unknown| value.* = batch.x[laneIndex(unknown, lane, lanes)];

    var layout = context.layout.opened();
    layout.dropBlocks();
    var found = stood;
    var last: ?*const T.Wires = null;
    for (0..turns_max) |_| {
        const wires = try arena.create(T.Wires);
        layout.share_cell_count = 0;
        wires.* = try .of(arena, gpa, context.circuit, layout, context.pool, context.width, context.site, .{ .at = if (found) x else null, .like = &lone.stage, .held = held });
        if (wires.list.len == 0 or last != null and last.?.holds(wires)) break;
        last = wires;
        layout.share_cell_count = @intCast(wires.shares.len);
        var system = try T.summedUnknowns(gpa, context.circuit, layout, wires);
        defer system.deinit();
        var symbolic = sparse_lu.Symbolic.init(gpa, system.conductance.pattern, .minimum_degree) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.StructurallySingular => break,
        };
        defer symbolic.deinit(gpa);
        var other = context;
        other.layout = layout;
        other.system = &system;
        other.linear = .{ .member = .{ .sparse_lu = .{ .symbolic = &symbolic } } };
        other.initialiser = .continuation;
        other.graph = null;
        var alone: @TypeOf(batch.*) = try .init(gpa, other, 1);
        defer alone.deinit(gpa);
        alone.own_fields[0] = lone.own_fields[0];
        @memcpy(alone.volts, lone.volts);
        @memcpy(alone.stage.fields, lone.stage.fields);
        @memcpy(alone.stage.state.committed, lone.stage.state.committed);
        try alone.anchors.appendSlice(gpa, lone.anchors.items);
        @memset(alone.x, 0);
        alone.stampStepSize(other);
        // What a wire has for good is its charge with everything at 0 V.
        assembly.seedLimits(context.circuit, layout, &alone.stage, alone.x, context.pool);
        assembly.linearize(.iteration, context.circuit, layout, &alone.stage, alone.x, context.pool, context.width, context.site);
        T.beginHolding(&system, &alone.stage, &alone.planes, alone.x[0..n]);

        if (!found and nodes.len > 0 and held.len == 0 and try adrift.atDevice(gpa, context.circuit, nodes, .curve) != null) {
            const nowhere = try arena.alloc(u32, n);
            @memset(nowhere, adrift.no_island);
            const raised = try adrift.atDevice(gpa, context.circuit, nodes, .memory) != null;
            found = try late.settle(T, gpa, other, &alone.stage, alone.volts, alone.x, .{ .of = nowhere }, if (raised) .raised else .as_it_is);
            if (found) @memcpy(x, alone.x);
        }
        if (found) {
            @memcpy(alone.x, x);
            alone.ladder.settle(0, 0);
            alone.state.verdicts[0] = .converged;
            alone.state.restart(0, alone.ladder.warmStart(0));
            assembly.seedLimits(context.circuit, layout, &alone.stage, alone.x, context.pool);
        } else assembly.seedJunctions(context.circuit, layout, &alone.stage, alone.x, context.pool);
        while (alone.state.running()) try alone.iterate(gpa, other);
        try late.climb(T, gpa, other, &alone);
        if (alone.state.verdicts[0] != .converged) {
            // The point it has stays, and its user is told of a node whose level rounding may have made.
            const record = &batch.ladder.records[lane];
            if (stood and !record.summed) record.stray = record.stray orelse wires.list[0].row;
            return;
        }
        // Where nothing has moved its links are those it was found with.
        const stays = found and for (x[0..n], alone.x[0..n], system.voltage) |old, new, is_voltage| {
            if (is_voltage and !newton.rowWithin(core.lanes.Lanes(f64, 1), old, new, context.accuracy.vntol, context.accuracy.reltol)) break false;
        } else true;
        found = true;
        @memcpy(x, alone.x);
        try alone.judge(gpa, other, 0);
        keep(batch, lane, &alone, wires, &system);
        if (stays) break;
    }
}

// ---- private ----

/// Gives `lane` of `batch` the point of `alone`, and says in its record what stands there by its charge.
fn keep(batch: anytype, lane: usize, alone: anytype, wires: anytype, system: anytype) void {
    const lanes = batch.lane_count;
    const before = batch.ladder.records[lane];
    batch.ladder.copyLane(lane, &alone.ladder, 0);
    const record = &batch.ladder.records[lane];
    for (&record.iterations.values, before.iterations.values) |*count, earlier| count.* += earlier;
    record.summed = true;
    // The climb has seen which nodes no current reaches whatever the volts; of the others the first that none reaches here is told.
    record.adrift = before.adrift;
    if (!record.adrift) for (wires.list, 0..) |wire, index| if (!system.summed.?.isHeld(&alone.planes, index)) {
        record.stray = wire.row;
        break;
    };
    batch.state.verdicts[lane] = .converged;
    for (alone.x, 0..) |value, unknown| batch.x[laneIndex(unknown, lane, lanes)] = value;
    for (alone.stage.state.committed, 0..) |value, entry| batch.stage.state.committed[laneIndex(entry, lane, lanes)] = value;
}
