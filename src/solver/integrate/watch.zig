//! Watched crossings: the levels whose crossing by a node's voltage is an
//! event on each lane, and the side of each level every lane's node stood
//! on at its last accepted point. The interpolant of a lane's step in,
//! the earliest crossing of any of its levels on it out (`earliest`), found
//! as a root of the dense output (`events.locate.earliest`) only where a
//! node ended the step on the other side of its level; after one device
//! evaluation there, whether that residual is within SPICE's tolerances
//! (`passes`), which decides the event (decision 6.12). A located crossing
//! never solves for the state and the time together (owner rule O-TI).
//! Cites: build brief 4.7 (an event not known in advance is located as a
//! root of the dense output and checked by one device evaluation) and
//! decision 6.12; ngspice `niconv.c` (the row test) through the
//! `spice-engine` skill, applied to the KCL residual as Kundert and
//! Clifford (1993, slide 20) state Spectre's: `|f| < reltol max |f_j| + abstol`.
//!
//! Contents:
//! - `pub const Crossing = struct`: a level a node's crossing of is an event.
//! - `pub const Side = enum(i8)`: the side of a level a node stands on.
//! - `pub fn sideOf(value: f64, threshold: f64) Side`
//! - `pub const Watch = struct`: every lane's crossings and sides.
//!     - `pub fn init(gpa: Allocator, lists: []const []const Crossing) Allocator.Error!Watch`
//!     - `pub fn deinit(watch: *Watch, gpa: Allocator) void`
//!     - `pub fn settle(watch: *Watch, lane: usize, x: []const f64) void`
//!     - `pub fn earliest(watch: Watch, ends: dense_output.Ends, lane: usize, minimum: f64) ?f64`
//! - `pub fn passes(static: []const f64, dynamic: []const f64, voltage: []const bool, accuracy: core.Accuracy, lane: usize) bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const events = @import("events");
const dense_output = @import("dense_output.zig");
const laneIndex = core.lanes.laneIndex;

/// A level whose crossing by a node's voltage is an event: located on the
/// accepted step's dense output, checked by one device evaluation, and
/// settled by cutting the step there or landing a retry on it. A node above
/// the level is below it again once it has fallen `band` volts under it:
/// a Schmitt trigger's memory, for a device that has one.
pub const Crossing = struct { node: core.circuit.NodeId, threshold: f64, band: f64 = 0 };

/// Which side of its level a watched node stands on: the sign of `v - threshold`.
pub const Side = enum(i8) { below = -1, above = 1 };

/// Every lane's watched crossings and the side each node stood on at the
/// lane's last accepted point. Lane `l`'s are at `[starts[l] .. starts[l + 1]]`.
pub const Watch = struct {
    lists: []const []const Crossing,
    sides: []Side,
    starts: []u32,

    /// Allocates the sides of every lane's crossings, which `settle` sets.
    /// `lists` are the caller's and must outlive the watch. Caller owns the
    /// watch and frees it with `deinit`.
    pub fn init(gpa: Allocator, lists: []const []const Crossing) Allocator.Error!Watch {
        const starts = try gpa.alloc(u32, lists.len + 1);
        errdefer gpa.free(starts);
        starts[0] = 0;
        for (lists, 0..) |list, lane| starts[lane + 1] = starts[lane] + @as(u32, @intCast(list.len));
        const sides = try gpa.alloc(Side, starts[lists.len]);
        @memset(sides, .below);
        assert(sides.len == starts[lists.len]);
        return .{ .lists = lists, .sides = sides, .starts = starts };
    }

    pub fn deinit(watch: *Watch, gpa: Allocator) void {
        assert(watch.starts.len == watch.lists.len + 1);
        gpa.free(watch.sides);
        gpa.free(watch.starts);
        watch.* = undefined;
    }

    /// Sets lane `lane`'s sides from its unknowns `x` (every lane's, lanes
    /// adjacent): at its start, and at each point it accepts.
    pub fn settle(watch: *Watch, lane: usize, x: []const f64) void {
        const count = watch.lists.len;
        assert(lane < count);
        for (watch.lists[lane], watch.sides[watch.starts[lane]..watch.starts[lane + 1]]) |crossing, *side| {
            // A step sent to a level ends a little to either side of it, and the node may turn back there. The
            // device turns at a millionth of its levels early (`ideal_switch.va`), so its watch must: at any other
            // allowance it turns unseen, and the level that turns it back is not looked for.
            const half = crossing.band / 2;
            const early = @min(half, 1e-6 * (@abs(crossing.threshold - half) + half) + 1e-12);
            side.* = sideOf(x[laneIndex(crossing.node.index(), lane, count)], levelOf(crossing, side.*) + early * @as(f64, @floatFromInt(@backingInt(side.*))));
        }
    }

    /// The earliest place in lane `lane`'s step, in (`minimum`, 1], where a
    /// node that ended the step across its level crosses it on the
    /// interpolant `ends`; null when none did. A crossing at or before
    /// `minimum` (the grid's resolution, as a share of the step) is the last
    /// step's located event read back an ulp short by the interpolant: its
    /// side settles at this step's end, and a later crossing still counts.
    pub fn earliest(watch: Watch, ends: dense_output.Ends, lane: usize, minimum: f64) ?f64 {
        const count = watch.lists.len;
        assert(ends.step.len == count);
        assert(minimum >= 0);
        var first: ?f64 = null;
        for (watch.lists[lane], watch.sides[watch.starts[lane]..watch.starts[lane + 1]]) |crossing, side| {
            const node = crossing.node.index();
            const level = levelOf(crossing, side);
            const old = ends.x_old[laneIndex(node, lane, count)];
            const new = ends.x_new[laneIndex(node, lane, count)];
            if (sideOf(new, level) == side) continue;
            const cubic = dense_output.cubicOf(ends, node, lane, level);
            if (cubic[0] == 0) continue;
            // What a trigger turns often sets its own node: after a jump the trapezoid's slope there holds the
            // rounding of the shortest step since, which it never damps. A cubic that such slopes bend back (they
            // are not both within 0 to 3 times the secant's, Fritsch and Carlson 1980) gives way to the secant.
            const slopes = [2]f64{ cubic[1] / (new - old), (cubic[1] + 2 * cubic[2] + 3 * cubic[3]) / (new - old) };
            const bends = @min(slopes[0], slopes[1]) < 0 or @max(slopes[0], slopes[1]) > 3;
            const at = if (crossing.band > 0 and bends) (level - old) / (new - old) else events.locate.earliest(cubic) orelse continue;
            if (at <= minimum) continue;
            first = if (first) |earlier| @min(earlier, at) else at;
        }
        if (first) |at| assert(at > 0 and at <= 1);
        return first;
    }
};

/// The side of `threshold` that `value` lies on; on it counts as above.
pub fn sideOf(value: f64, threshold: f64) Side {
    return if (value < threshold) .below else .above;
}

/// Whether lane `lane`'s residual, its static part `f` and its dynamic part
/// `C x'` per row, is within SPICE's tolerances on every row: `reltol` of
/// the larger part plus `abstol` on a node's current, `vntol` on a branch's
/// voltage (`voltage[row]` names a node row). NaN fails. Asserts planes of
/// one length.
pub fn passes(static: []const f64, dynamic: []const f64, voltage: []const bool, accuracy: core.Accuracy, lane: usize) bool {
    assert(static.len == dynamic.len);
    assert(static.len % voltage.len == 0);
    const count = static.len / voltage.len;
    for (voltage, 0..) |node, row| {
        const at = laneIndex(row, lane, count);
        const floor = if (node) accuracy.abstol else accuracy.vntol;
        if (!(@abs(static[at] + dynamic[at]) <= accuracy.reltol * @max(@abs(static[at]), @abs(dynamic[at])) + floor)) return false;
    }
    return true;
}

// ---- private ----

/// The level that ends a stay on `side` of `crossing`.
fn levelOf(crossing: Crossing, side: Side) f64 {
    return if (side == .above) crossing.threshold - crossing.band else crossing.threshold;
}

// ---- tests ----

const testing = std.testing;

test "a crossing is located only where a node ended its step across its level, at the earliest root" {
    // Oracle: steps worked by hand. One node, two lanes, levels 0.5 and 0.9: lane 0
    // rises linearly from 0 to 1 over its step (dense output of a straight line), so
    // it crosses 0.5 at 0.5 and 0.9 at 0.9, the earliest 0.5; lane 1 stays below both.
    const gpa = testing.allocator;
    const lists = [_][]const Crossing{ &.{ .{ .node = .from(0), .threshold = 0.9 }, .{ .node = .from(0), .threshold = 0.5 } }, &.{.{ .node = .from(0), .threshold = 0.5 }} };
    var watch: Watch = try .init(gpa, &lists);
    defer watch.deinit(gpa);
    const start = [2]f64{ 0, 0.1 };
    watch.settle(0, &start);
    watch.settle(1, &start);
    const ends: dense_output.Ends = .{ .x_old = &.{ 0, 0.1 }, .x_new = &.{ 1, 0.2 }, .rate_old = &.{ 1, 0.1 }, .rate_new = &.{ 1, 0.1 }, .step = &.{ 1, 1 } };
    try testing.expectApproxEqAbs(@as(f64, 0.5), watch.earliest(ends, 0, 0).?, 1e-15);
    try testing.expectEqual(@as(?f64, null), watch.earliest(ends, 1, 0));
    // Once lane 0 settles above both levels, the same step locates nothing.
    watch.settle(0, &.{ 1, 0.2 });
    try testing.expectEqual(@as(?f64, null), watch.earliest(ends, 0, 0));
}

test "a crossing at the step's start, an ulp short of the last cut, is passed over for a later one" {
    // Oracle: a step worked by hand. A node falls linearly from 0.9 + 1e-15 to 0.7 over
    // the step, watched at 0.9 (settled above, the last step's cut read an ulp high)
    // and at 0.8: the crossing of 0.9 at theta 5e-15 is within the minimum of 1e-12 and
    // is passed over; the crossing of 0.8 at theta 0.5 is the step's event.
    const gpa = testing.allocator;
    const lists = [_][]const Crossing{&.{ .{ .node = .from(0), .threshold = 0.9 }, .{ .node = .from(0), .threshold = 0.8 } }};
    var watch: Watch = try .init(gpa, &lists);
    defer watch.deinit(gpa);
    watch.settle(0, &.{0.9 + 1e-15});
    const ends: dense_output.Ends = .{ .x_old = &.{0.9 + 1e-15}, .x_new = &.{0.7}, .rate_old = &.{-0.2}, .rate_new = &.{-0.2}, .step = &.{1} };
    try testing.expectApproxEqAbs(@as(f64, 0.5), watch.earliest(ends, 0, 1e-12).?, 1e-12);
    try testing.expect(watch.earliest(ends, 0, 0).? < 1e-12);
}

test "a node with a band is past its level until it has fallen through the band, and may turn back on landing" {
    // Oracle: a Schmitt trigger by hand: level 3, band 1, each step a straight line. 2.5 to 3.5 crosses 3 halfway; back to
    // 2.5 crosses nothing; 2.5 to 1.5 crosses 2 halfway, and is sent there, but ends 1e-7 above it: it is past it all the
    // same, so the way up to 4 crosses 3 halfway. A slope at the end 1e6 times the line's, which bends the cubic back,
    // moves no crossing.
    const gpa = testing.allocator;
    const lists = [_][]const Crossing{&.{.{ .node = .from(0), .threshold = 3, .band = 1 }}};
    var watch: Watch = try .init(gpa, &lists);
    defer watch.deinit(gpa);
    watch.settle(0, &.{2.5});
    const landed = 2 + 1e-7;
    for ([_]struct { f64, f64, ?f64, f64 }{ .{ 2.5, 3.5, 0.5, 3.5 }, .{ 3.5, 2.5, null, 2.5 }, .{ 2.5, 1.5, 0.5, landed }, .{ landed, 4, 0.5, 4 } }) |case| {
        const from, const to, const wanted, const ends = case;
        for ([_]f64{ 1, 1e6 }) |bend| {
            const found = watch.earliest(.{ .x_old = &.{from}, .x_new = &.{to}, .rate_old = &.{to - from}, .rate_new = &.{bend * (to - from)}, .step = &.{1} }, 0, 0);
            if (wanted) |theta| try testing.expectApproxEqAbs(theta, found.?, 1e-6) else try testing.expectEqual(null, found);
        }
        watch.settle(0, &.{ends});
    }
}

test "the check passes a residual within the row test and fails one past it, or NaN" {
    // Oracle: the row test worked by hand at reltol 1e-3: a node row with f = 1e-3 A
    // and C x' = -1e-3 + 5e-7 A sums to 5e-7, under 1e-3 * 1e-3 + 1e-12; a sum of 2e-6
    // is not; a branch row is held to vntol.
    const voltage = [_]bool{ true, false };
    try testing.expect(passes(&.{ 1e-3, 0 }, &.{ -1e-3 + 5e-7, 5e-7 }, &voltage, .{}, 0));
    try testing.expect(!passes(&.{ 1e-3, 0 }, &.{ -1e-3 + 2e-6, 0 }, &voltage, .{}, 0));
    try testing.expect(!passes(&.{ 1e-3, 0 }, &.{ -1e-3, 2e-6 }, &voltage, .{}, 0));
    try testing.expect(!passes(&.{ std.math.nan(f64), 0 }, &.{ 0, 0 }, &voltage, .{}, 0));
}
