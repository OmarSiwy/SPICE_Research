//! The nodesets that a climb forgot: a batch whose lanes have their points in; every lane that `gmin` or a later rung brought there, on the sides that its
//! nodesets name, out. Plain Newton holds the nodesets until it first passes. The rungs behind it hold nothing, for their first diagonal drowns every cell, so
//! that a latch comes down between its states or on either side. Here the nodes that stand elsewhere than asked are held at their volts, from the point that was
//! found, and let go: a cell stays, all that nobody named begins where it stood, and a node that the circuit drives elsewhere, by the current its hold then
//! carries, goes back to where it was. A voltage moves by half the point's volts an iteration at most, for BSIM-CMG and PSP103 limit nothing and logic behind
//! a cell that turns would send Newton away. The point that was found stands wherever this does not arrive, keeps no more nodesets, or loses one.
//! Cites: ngspice 47 `cktop.c` and `cktload.c`, which forget them; docs/DECISIONS.md C22 and C5.
//!
//! Contents:
//! - `pub fn apart(gpa: Allocator, context: anytype, batch: anytype) Allocator.Error!bool`
//! - `pub fn solveAlone(gpa: Allocator, context: anytype, batch: anytype, lane: usize, loops: []const Kept) Allocator.Error!void`
//! - `pub fn loneOf(gpa: Allocator, context: anytype, batch: anytype, lane: usize) Allocator.Error!@TypeOf(batch.*)`
//! - `pub fn turn(comptime T: type, gpa: Allocator, context: anytype, batch: anytype) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const assembly = @import("assembly");
const homotopy = @import("nonlinear").homotopy;
const Kept = @import("charged.zig").Kept;
const laneIndex = core.lanes.laneIndex;

/// The share of a point's volts, from the lowest to the highest, that a node may stand from its nodeset and keep it: a guess need only be near.
const kept_share = 0.25;

/// The share of the same volts that one may move in an iteration: from a rail to the middle, where a stage turns, and no farther.
const step_share = 0.5;

/// A lane's turn takes at most this part of the iterations its climb took, but `itl4`: what is asked against the circuit costs no more than that.
const climb_part = 20;

/// Solves every lane of `batch`, prepared, by itself, where there are several and some point gives a node volts: which order a start may have hangs on them
/// (`ties.zig`), so each has its own and its bytes are its run's alone. False, and nothing done, elsewhere. Errors: `OutOfMemory`.
pub fn apart(gpa: Allocator, context: anytype, batch: anytype) Allocator.Error!bool {
    const lanes = batch.lane_count;
    if (lanes == 1 or batch.names.items.len == 0 or context.initialiser != .wave_order) return false;
    for (0..lanes) |lane| try solveAlone(gpa, context, batch, lane, batch.loops);
    return true;
}

/// Turns every lane of `batch` (`operating_point.Batch`) that some rung behind plain Newton brought to its point towards its nodesets, and notes in each record the
/// first node that keeps its nodeset not. Nothing is allocated for a batch without nodesets. Errors: `OutOfMemory`. Asserts that no lane runs.
pub fn turn(comptime T: type, gpa: Allocator, context: anytype, batch: anytype) Allocator.Error!void {
    assert(!batch.state.running());
    const holds = &batch.holds;
    if (holds.len == 0) return;
    const lanes = batch.lane_count;
    const found = try gpa.alloc(f64, batch.x.len / lanes);
    defer gpa.free(found);
    for (0..lanes) |lane| {
        const record = &batch.ladder.records[lane];
        if (record.converged_on == null) continue;
        for (found, 0..) |*value, unknown| value.* = batch.x[laneIndex(unknown, lane, lanes)];
        const span = spanOf(found[0..context.circuit.nodeCount()]);
        const before = forsaken(holds, lane, found, span);
        if (before.count > 0 and record.converged_on != .plain and !record.adrift and record.stray == null and !record.summed) {
            if (try turned(T, gpa, context, batch, lane, found, span, before.count)) continue;
        }
        record.forsaken = before.first;
    }
}

/// Solves `lane` of `batch` from where it stands on the whole ladder, as a batch of one that has the lane's nodesets and the loops `loops`; its point, record
/// and memory are then the lane's. Errors: `OutOfMemory`.
pub fn solveAlone(gpa: Allocator, context: anytype, batch: anytype, lane: usize, loops: []const Kept) Allocator.Error!void {
    const lanes = batch.lane_count;
    var alone = try loneOf(gpa, context, batch, lane);
    defer alone.deinit(gpa);
    gpa.free(alone.loops);
    alone.loops = &.{};
    alone.loops = try gpa.dupe(Kept, loops);
    const holds = batch.holds;
    const own: homotopy.Holds = try .init(gpa, holds.len);
    alone.holds.deinit(gpa);
    alone.holds = own;
    for (holds.rows[0..holds.len], holds.slots[0..holds.len], holds.lanes[0..holds.len], holds.volts[0..holds.len]) |row, slot, of, volts| if (of == lane) {
        alone.holds.append(row, slot, 0, volts);
        try alone.names.append(gpa, .{ .row = row, .volts = volts, .gives_way = true });
    };
    for (alone.anchors.items) |anchor| try alone.names.append(gpa, .{ .row = anchor.node.index(), .volts = anchor.volts, .gives_way = false });
    for (alone.x, 0..) |*value, unknown| value.* = batch.x[laneIndex(unknown, lane, lanes)];
    if (alone.holds.len > 0) alone.ladder.hold(0);
    if (batch.ladder.held[lane]) batch.ladder.letGo(lane);
    assembly.seedJunctions(context.circuit, context.layout, &alone.stage, alone.x, context.pool);
    alone.stampStepSize(context);
    try alone.solve(gpa, context);
    batch.ladder.copyLane(lane, &alone.ladder, 0);
    batch.state.verdicts[lane] = alone.state.verdicts[0];
    for (alone.x, 0..) |value, unknown| batch.x[laneIndex(unknown, lane, lanes)] = value;
    for (alone.stage.state.committed, 0..) |value, entry| batch.stage.state.committed[laneIndex(entry, lane, lanes)] = value;
}

/// A batch of `lane` of `batch` alone: its sources, instance fields, memory and what it holds to its end. The caller must `deinit` it with `gpa`.
pub fn loneOf(gpa: Allocator, context: anytype, batch: anytype, lane: usize) Allocator.Error!@TypeOf(batch.*) {
    const lanes = batch.lane_count;
    var alone: @TypeOf(batch.*) = try .init(gpa, context, 1);
    errdefer alone.deinit(gpa);
    alone.own_fields[0] = batch.own_fields[lane];
    inline for (.{ .{ alone.volts, batch.volts }, .{ alone.stage.fields, batch.stage.fields }, .{ alone.stage.state.committed, batch.stage.state.committed } }) |pair| {
        for (pair[0], 0..) |*value, entry| value.* = pair[1][laneIndex(entry, lane, lanes)];
    }
    for (batch.anchors.items) |anchor| if (anchor.lane == lane) {
        var own = anchor;
        own.lane = 0;
        try alone.anchors.append(gpa, own);
    };
    alone.loops = try gpa.dupe(Kept, batch.loops);
    return alone;
}

// ---- private ----

/// `turn` of one lane whose point `found` keeps all but `count` nodesets. Returns whether it has another now, which keeps more.
fn turned(comptime T: type, gpa: Allocator, context: anytype, batch: anytype, lane: usize, found: []const f64, span: f64, count: u32) Allocator.Error!bool {
    var alone = try loneOf(gpa, context, batch, lane);
    defer alone.deinit(gpa);
    const kept = alone.anchors.items.len;
    const holds = batch.holds;
    for (holds.rows[0..holds.len], holds.lanes[0..holds.len], holds.volts[0..holds.len]) |row, of, volts| {
        if (of == lane and !keeps(found[row], volts, span)) try alone.anchors.append(gpa, .{ .node = .from(row), .volts = volts, .siemens = homotopy.hold_siemens });
    }
    @memcpy(alone.x, found);
    alone.stampStepSize(context);
    alone.ladder.settle(0, 0);
    alone.volts_most = step_share * span;
    const record = &batch.ladder.records[lane];
    const most: u32 = @max(context.accuracy.itl4, @as(u32, @intCast(record.total())) / climb_part);
    var left = most;
    defer record.iterations.getPtr(.plain).* += most - left;
    if (!try arrives(gpa, context, &alone, &left)) return false;
    // The currents without the holds: a cell that stands by itself has next to none.
    assembly.linearize(.iteration, context.circuit, context.layout, &alone.stage, alone.x, context.pool, context.width, context.site);
    T.assemble(context.system, alone.stage, &alone.planes, alone.x[0..context.system.unknown_count], context.pool, context.width, context.site);
    var some = false;
    for (alone.anchors.items[kept..]) |anchor| {
        const row = anchor.node.index();
        const slot = homotopy.diagonalSlot(context.system.conductance.pattern, row).?;
        const entry = if (context.linear.split) |split| split.entry_of[slot] else slot;
        const stays = @abs(alone.planes.residual[row]) <= kept_share * span * @abs(alone.planes.jacobian[entry]);
        some = some or stays;
        if (!stays) alone.x[row] = found[row];
    }
    alone.anchors.shrinkRetainingCapacity(kept);
    if (!some or !try arrives(gpa, context, &alone, &left)) return false;
    const after = forsaken(&batch.holds, lane, alone.x, span);
    if (after.count >= count) return false;
    for (holds.rows[0..holds.len], holds.lanes[0..holds.len], holds.volts[0..holds.len]) |row, of, volts| {
        if (of == lane and keeps(found[row], volts, span) and !keeps(alone.x[row], volts, span)) return false;
    }
    try alone.judge(gpa, context, 0);
    record.undecided = alone.ladder.records[0].undecided;
    record.forsaken = after.first;
    for (alone.x, 0..) |value, unknown| batch.x[laneIndex(unknown, lane, batch.lane_count)] = value;
    return true;
}

/// Whether Newton, with the anchors that the one lane of `alone` has now, ends from where it stands within `left` iterations, which it takes from there; if not,
/// the lane is of no more use.
fn arrives(gpa: Allocator, context: anytype, alone: anytype, left: *u32) Allocator.Error!bool {
    if (left.* == 0) return false;
    alone.state.verdicts[0] = .converged;
    alone.state.restart(0, @intCast(@min(left.*, alone.ladder.warmStart(0))));
    assembly.seedLimits(context.circuit, context.layout, &alone.stage, alone.x, context.pool);
    while (alone.state.running() and !alone.ladder.moved[0]) try alone.iterate(gpa, context);
    left.* -= @intCast(alone.ladder.records[0].total());
    return alone.state.verdicts[0] == .converged;
}

/// How many nodesets of `lane` the point `x` does not keep, and the first of their nodes, `maxInt` for none.
fn forsaken(holds: *const homotopy.Holds, lane: usize, x: []const f64, span: f64) struct { count: u32, first: u32 } {
    var count: u32 = 0;
    var first: u32 = std.math.maxInt(u32);
    for (holds.rows[0..holds.len], holds.lanes[0..holds.len], holds.volts[0..holds.len]) |row, of, volts| {
        if (of != lane or keeps(x[row], volts, span)) continue;
        count += 1;
        first = @min(first, row);
    }
    return .{ .count = count, .first = first };
}

fn keeps(stands: f64, asked: f64, span: f64) bool {
    return @abs(stands - asked) <= kept_share * span;
}

/// From the lowest to the highest volt of `nodes` and ground.
fn spanOf(nodes: []const f64) f64 {
    var ends = [2]f64{ 0, 0 };
    for (nodes) |volts| ends = .{ @min(ends[0], volts), @max(ends[1], volts) };
    return ends[1] - ends[0];
}
