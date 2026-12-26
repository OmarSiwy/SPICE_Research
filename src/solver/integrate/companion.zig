//! The companion system of a transient step, per lane: each lane's weight
//! of `C` (the `current` weight of its step, `coefficients.Weights`) and the
//! planes it scales in; the Newton matrix `G + w C` and the residual
//! `f + w q + history` out. Lanes step on their own grids, so the weight is
//! one value per lane, and every body here runs over groups of adjacent
//! lanes (`groups.run`), each lane's bytes its own whatever the width or
//! the workers. `C` lives on its own pattern; `slots` names the slot of the
//! Newton matrix's pattern each of its slots lies at, so the scatter writes
//! each destination once.
//! Cites: ngspice `niinteg.c` and `nicomcof.c` (the Newton matrix `G +
//! ag0 C` and the dynamic current `ag0 q + history`) through the
//! `spice-engine` skill, step 4; build brief 4.2 (the step-size plane is
//! restamped only when the step size changes) and 4.4.
//!
//! Contents:
//! - `pub fn scatterScaled(pool: *exec.Pool, width: exec.Width, weights: []const f64, slots: []const u32, values: []const f64, out: []f64) void`
//! - `pub fn residual(pool: *exec.Pool, width: exec.Width, weights: []const f64, currents: []const f64, charges: []const f64, history: []const f64, out: []f64) void`
//! - `pub fn rate(pool: *exec.Pool, width: exec.Width, weights: []const f64, charges: []const f64, history: []const f64, out: []f64) void`
//! - `pub fn history(pool: *exec.Pool, width: exec.Width, weights: [4][]const f64, planes: [4][]const f64, out: []f64) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const groups = @import("../groups.zig");
const elements = @import("elements.zig");
const laneIndex = core.lanes.laneIndex;

/// `out[slots[s]] += weights[lane] * values[s]` for every slot `s` of a
/// plane and every lane: `C`'s slots scaled into the Newton matrix. One
/// weight per lane; both planes hold their slots' lanes adjacent.
/// Allocates nothing. Asserts plane lengths that match the weights and a
/// destination inside `out` for every slot.
pub fn scatterScaled(pool: *exec.Pool, width: exec.Width, weights: []const f64, slots: []const u32, values: []const f64, out: []f64) void {
    const lane_count: u32 = @intCast(weights.len);
    assert(values.len == slots.len * lane_count);
    assert(out.len % lane_count == 0);
    const Context = struct { weights: []const f64, slots: []const u32, values: []const f64, out: []f64 };
    const context: Context = .{ .weights = weights, .slots = slots, .values = values, .out = out };
    // One lane is one worker's group, so its slots are cut instead: each has a destination of its own.
    if (lane_count == 1) return pool.run(@intCast(@divCeil(slots.len, exec.chunk_len)), &context, struct {
        fn chunk(shared: *const Context, index: u32, _: u32) void {
            const first = @as(usize, index) * exec.chunk_len;
            const end = @min(shared.slots.len, first + exec.chunk_len);
            for (shared.slots[first..end], shared.values[first..end]) |slot, value| shared.out[slot] += shared.weights[0] * value;
        }
    }.chunk);
    groups.run(pool, width, lane_count, &context, struct {
        fn group(comptime F: type, shared: *const Context, first: usize) void {
            const lanes = shared.weights.len;
            const weight = F.load(shared.weights, first);
            for (shared.slots, 0..) |slot, source| {
                const at = laneIndex(slot, first, lanes);
                F.store(shared.out, at, F.load(shared.out, at) + weight * F.load(shared.values, laneIndex(source, first, lanes)));
            }
        }
    }.group);
}

/// `out = currents + weights[lane] * charges + history`, entry by entry and
/// lane by lane: the residual of a transient step from the currents and the
/// charges at the iterate and the step's history part of `dq/dt`.
/// Allocates nothing. Asserts planes of one length, a whole number of lanes.
pub fn residual(pool: *exec.Pool, width: exec.Width, weights: []const f64, currents: []const f64, charges: []const f64, history_plane: []const f64, out: []f64) void {
    const lane_count: u32 = @intCast(weights.len);
    assert(out.len % lane_count == 0);
    assert(currents.len == out.len);
    assert(charges.len == out.len);
    assert(history_plane.len == out.len);
    const Context = struct { weights: []const f64, currents: []const f64, charges: []const f64, history: []const f64, out: []f64 };
    const context: Context = .{ .weights = weights, .currents = currents, .charges = charges, .history = history_plane, .out = out };
    groups.run(pool, width, lane_count, &context, struct {
        fn group(comptime F: type, shared: *const Context, first: usize) void {
            const lanes = shared.weights.len;
            const weight = F.load(shared.weights, first);
            for (0..shared.out.len / lanes) |entry| {
                const at = laneIndex(entry, first, lanes);
                const dynamic = weight * F.load(shared.charges, at) + F.load(shared.history, at);
                F.store(shared.out, at, F.load(shared.currents, at) + dynamic);
            }
        }
    }.group);
}

/// `out = weights[lane] * charges + history`, entry by entry and lane by
/// lane: `dq/dt` at a step's new point by the companion that made it.
/// Allocates nothing. Asserts planes of one length, a whole number of lanes.
pub fn rate(pool: *exec.Pool, width: exec.Width, weights: []const f64, charges: []const f64, history_plane: []const f64, out: []f64) void {
    const lane_count: u32 = @intCast(weights.len);
    assert(out.len % lane_count == 0);
    assert(charges.len == out.len);
    assert(history_plane.len == out.len);
    const Context = struct { weights: []const f64, charges: []const f64, history: []const f64, out: []f64 };
    const context: Context = .{ .weights = weights, .charges = charges, .history = history_plane, .out = out };
    elements.run(pool, width, lane_count, out.len / lane_count, &context, struct {
        fn pass(comptime G: type, shared: *const Context, lane: usize, first: usize, end: usize) void {
            const weight = G.perLane(shared.weights, lane);
            var entry = first;
            while (entry < end) : (entry += G.step) {
                const at = laneIndex(entry, lane, shared.weights.len);
                G.F.store(shared.out, at, weight * G.F.load(shared.charges, at) + G.F.load(shared.history, at));
            }
        }
    }.pass);
}

/// The part of `dq/dt` at a step's new point that its past gives, entry by
/// entry and lane by lane: `sum_k weights[k][lane] planes[k]`, the past
/// points and rate an attempt reads with each lane's own weights (on the
/// last accepted point, the one before it and the rate there). Read once per attempt; the attempt's Newton iterations add
/// `current q`. Allocates nothing. Asserts planes of one length and one
/// weight of each kind per lane.
pub fn history(pool: *exec.Pool, width: exec.Width, weights: [3][]const f64, planes: [3][]const f64, out: []f64) void {
    const lane_count: u32 = @intCast(weights[0].len);
    for (weights) |column| assert(column.len == lane_count);
    for (planes) |plane| assert(plane.len == out.len);
    assert(out.len % lane_count == 0);
    const Context = struct { weights: [3][]const f64, planes: [3][]const f64, out: []f64 };
    const context: Context = .{ .weights = weights, .planes = planes, .out = out };
    elements.run(pool, width, lane_count, out.len / lane_count, &context, struct {
        fn pass(comptime G: type, shared: *const Context, lane: usize, first: usize, end: usize) void {
            var weight: [3]G.F.V = undefined;
            for (&weight, shared.weights) |*w, column| w.* = G.perLane(column, lane);
            var entry = first;
            while (entry < end) : (entry += G.step) {
                const at = laneIndex(entry, lane, shared.weights[0].len);
                var sum = weight[0] * G.F.load(shared.planes[0], at);
                inline for (weight[1..], shared.planes[1..]) |w, plane| sum += w * G.F.load(plane, at);
                G.F.store(shared.out, at, sum);
            }
        }
    }.pass);
}

// ---- tests ----

const testing = std.testing;

test "every lane is scaled by its own weight and equals its run alone, at every width" {
    // Oracle: each lane computed alone, at width 1 on a batch of one lane, bitwise; and
    // a hand-worked value for one lane.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    const lanes = 5;
    const weights = [lanes]f64{ 2, 0.5, -1, 3e9, std.math.nan(f64) };
    const slots = [_]u32{ 2, 0 };
    var values: [2 * lanes]f64 = undefined;
    for (&values, 0..) |*v, i| v.* = 0.25 * @as(f64, @floatFromInt(i + 1));
    var currents: [3 * lanes]f64 = undefined;
    var charges: [3 * lanes]f64 = undefined;
    var past: [3 * lanes]f64 = undefined;
    for (&currents, &charges, &past, 0..) |*c, *q, *h, i| {
        c.* = @as(f64, @floatFromInt(i)) - 4;
        q.* = 1e-12 * @as(f64, @floatFromInt(i * i));
        h.* = 1e-3 / @as(f64, @floatFromInt(i + 1));
    }
    for ([_]exec.Width{ .w1, .w2, .w4, .w8 }) |width| {
        var matrix: [3 * lanes]f64 = @splat(1);
        scatterScaled(&pool, width, &weights, &slots, &values, &matrix);
        var out: [3 * lanes]f64 = undefined;
        residual(&pool, width, &weights, &currents, &charges, &past, &out);
        for (0..lanes) |lane| {
            var one_matrix: [3]f64 = @splat(1);
            var one_values: [2]f64 = undefined;
            for (&one_values, 0..) |*v, s| v.* = values[laneIndex(s, lane, lanes)];
            scatterScaled(&pool, .w1, weights[lane..][0..1], &slots, &one_values, &one_matrix);
            var one_out: [3]f64 = undefined;
            var parts: [3][3]f64 = undefined;
            for (0..3) |entry| {
                parts[0][entry] = currents[laneIndex(entry, lane, lanes)];
                parts[1][entry] = charges[laneIndex(entry, lane, lanes)];
                parts[2][entry] = past[laneIndex(entry, lane, lanes)];
            }
            residual(&pool, .w1, weights[lane..][0..1], &parts[0], &parts[1], &parts[2], &one_out);
            for (0..3) |entry| {
                try testing.expectEqual(@as(u64, @bitCast(one_matrix[entry])), @as(u64, @bitCast(matrix[laneIndex(entry, lane, lanes)])));
                try testing.expectEqual(@as(u64, @bitCast(one_out[entry])), @as(u64, @bitCast(out[laneIndex(entry, lane, lanes)])));
            }
        }
        // Lane 1, slot 0 lands on entry 2: 1 + 0.5 * values[laneIndex(0, 1, 5)] = 1 + 0.5 * 0.5.
        try testing.expectEqual(@as(f64, 1.25), matrix[laneIndex(2, 1, lanes)]);
        // Entry 1 takes nothing: no slot of C lies there.
        try testing.expectEqual(@as(f64, 1), matrix[laneIndex(1, 3, lanes)]);
    }
}

test "the history is the weighted sum of the past, lane by lane" {
    // Oracle: hand arithmetic on two lanes with the trapezoid's and Gear-2's weights.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const old = [4]f64{ 1, 2, 3, 4 };
    const older = [4]f64{ 0.5, 1, 1.5, 2 };
    const slopes = [4]f64{ 10, 20, 30, 40 };
    var out: [4]f64 = undefined;
    history(&pool, .w2, .{ &.{ -2, -4 }, &.{ 0, 1 }, &.{ -1, 0 } }, .{ &old, &older, &slopes }, &out);
    try testing.expectEqualSlices(f64, &.{ -2 - 10, -8 + 1, -6 - 30, -16 + 2 }, &out);
}
