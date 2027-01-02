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
//! - `pub const restless_max`, `pub const restless_way`: how often in how little time a level turns that does not rest.
//! - `pub const Watch = struct`: every lane's crossings and sides, and how often each undid its own turn.
//!     - `pub fn init(gpa: Allocator, lists: []const []const Crossing) Allocator.Error!Watch`
//!     - `pub fn deinit(watch: *Watch, gpa: Allocator) void`
//!     - `pub fn settle(watch: *Watch, lane: usize, x: []const f64, time: f64, longest: f64) bool`
//!     - `pub fn turns(watch: Watch, lane: usize, x: []const f64, step: []const f64) bool`
//!     - `pub fn restless(watch: Watch, lane: usize) ?u32`
//!     - `pub fn earliest(watch: Watch, ends: dense_output.Ends, lane: usize, minimum: f64, sent: bool) ?f64`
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

/// Turns in a row, each undone at the very next accepted point, after which a level turns without rest where the run has come
/// less than `restless_way` of its longest step meanwhile: over a whole run that is millions of turns (docs/DECISIONS.md SC22).
pub const restless_max = 10_000;
pub const restless_way = 0.1;

/// Every lane's watched crossings and the side each node stood on at the
/// lane's last accepted point. Lane `l`'s are at `[starts[l] .. starts[l + 1]]`.
pub const Watch = struct {
    lists: []const []const Crossing,
    sides: []Side,
    starts: []u32,
    /// Per crossing: whether its last point turned it and undid nothing by it, the turns in a row that the next point undid,
    /// and the time of the first of those.
    fresh: []bool,
    undone: []u16,
    since: []f64,

    /// Allocates the sides of every lane's crossings, which `settle` sets.
    /// `lists` are the caller's and must outlive the watch. Caller owns the
    /// watch and frees it with `deinit`.
    pub fn init(gpa: Allocator, lists: []const []const Crossing) Allocator.Error!Watch {
        const starts = try gpa.alloc(u32, lists.len + 1);
        errdefer gpa.free(starts);
        starts[0] = 0;
        for (lists, 0..) |list, lane| starts[lane + 1] = starts[lane] + @as(u32, @intCast(list.len));
        const sides = try gpa.alloc(Side, starts[lists.len]);
        errdefer gpa.free(sides);
        @memset(sides, .below);
        assert(sides.len == starts[lists.len]);
        const fresh = try gpa.alloc(bool, sides.len);
        errdefer gpa.free(fresh);
        @memset(fresh, false);
        const undone = try gpa.alloc(u16, sides.len);
        errdefer gpa.free(undone);
        @memset(undone, 0);
        return .{ .lists = lists, .sides = sides, .starts = starts, .fresh = fresh, .undone = undone, .since = try gpa.alloc(f64, sides.len) };
    }

    pub fn deinit(watch: *Watch, gpa: Allocator) void {
        assert(watch.starts.len == watch.lists.len + 1);
        gpa.free(watch.since);
        gpa.free(watch.undone);
        gpa.free(watch.fresh);
        gpa.free(watch.sides);
        gpa.free(watch.starts);
        watch.* = undefined;
    }

    /// Sets lane `lane`'s sides from its unknowns `x` (every lane's, lanes
    /// adjacent): at its start, and at each point it accepts, `time`. Returns whether one of its levels turns without
    /// rest, in a run whose longest step is `longest`: no position of what it turns is an answer, however short the step.
    pub fn settle(watch: *Watch, lane: usize, x: []const f64, time: f64, longest: f64) bool {
        const count = watch.lists.len;
        assert(lane < count);
        assert(longest > 0);
        var rests = true;
        for (watch.lists[lane], watch.sides[watch.starts[lane]..watch.starts[lane + 1]], watch.starts[lane]..) |crossing, *side, at| {
            // A step sent to a level ends a little to either side of it, and the node may turn back there. The
            // device turns at a millionth of its levels early (`ideal_switch.va`), so its watch must: at any other
            // allowance it turns unseen, and the level that turns it back is not looked for.
            const half = crossing.band / 2;
            const early = @min(half, 1e-6 * (@abs(crossing.threshold - half) + half) + 1e-12);
            const now = sideOf(x[laneIndex(crossing.node.index(), lane, count)], levelOf(crossing, side.*) + early * @as(f64, @floatFromInt(@backingInt(side.*))));
            const turned = now != side.*;
            side.* = now;
            if (!turned and !watch.fresh[at]) continue;
            if (watch.fresh[at]) {
                if (watch.undone[at] == 0) watch.since[at] = time;
                watch.undone[at] = if (turned) watch.undone[at] + 1 else 0;
            }
            watch.fresh[at] = turned and !watch.fresh[at];
            if (watch.undone[at] < restless_max) continue;
            if (time - watch.since[at] < restless_way * longest) rests = false else watch.undone[at] = 0;
        }
        return !rests;
    }

    /// Whether a watched node of lane `lane` would stand across its level after the Newton step `step` from `x`.
    pub fn turns(watch: Watch, lane: usize, x: []const f64, step: []const f64) bool {
        const count = watch.lists.len;
        assert(lane < count and step.len <= x.len);
        return for (watch.lists[lane], watch.sides[watch.starts[lane]..watch.starts[lane + 1]]) |crossing, side| {
            const at = laneIndex(crossing.node.index(), lane, count);
            if (sideOf(x[at] + step[at], levelOf(crossing, side)) != side) break true;
        } else false;
    }

    /// Of a run that failed, the crossing of lane `lane`, by its place in the lane's list, with the most turns in a row that
    /// the next point undid; null where none has a hundred, for a few undo themselves in a run that fails for another reason.
    pub fn restless(watch: Watch, lane: usize) ?u32 {
        const undone = watch.undone[watch.starts[lane]..watch.starts[lane + 1]];
        if (undone.len == 0) return null;
        const place = std.mem.findMax(u16, undone);
        return if (undone[place] < 100) null else @intCast(place);
    }

    /// The earliest place in lane `lane`'s step, in (`minimum`, 1], where a
    /// node that ended the step across its level crosses it on the
    /// interpolant `ends`; null when none did. A crossing at or before
    /// `minimum` (the grid's resolution, as a share of the step) is the last
    /// step's located event read back an ulp short by the interpolant: its
    /// side settles at this step's end, and a later crossing still counts. A step
    /// that was `sent` to a level is there where it crosses in its last hundredth (`arrives`).
    pub fn earliest(watch: Watch, ends: dense_output.Ends, lane: usize, minimum: f64, sent: bool) ?f64 {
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
            if (at <= minimum or (sent and at > arrives)) continue;
            first = if (first) |earlier| @min(earlier, at) else at;
        }
        if (first) |at| assert(at > 0 and at <= 1);
        return first;
    }
};

/// The share of a step that was sent to a level from which on it counts as ended there. What is past the level is then at most a hundredth of what
/// the node moved in the step, and so is what a period that is counted from there is off.
const arrives = 0.99;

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
    _ = watch.settle(0, &start, 0, 1);
    _ = watch.settle(1, &start, 0, 1);
    const ends: dense_output.Ends = .{ .x_old = &.{ 0, 0.1 }, .x_new = &.{ 1, 0.2 }, .rate_old = &.{ 1, 0.1 }, .rate_new = &.{ 1, 0.1 }, .step = &.{ 1, 1 } };
    try testing.expectApproxEqAbs(@as(f64, 0.5), watch.earliest(ends, 0, 0, false).?, 1e-15);
    try testing.expectEqual(@as(?f64, null), watch.earliest(ends, 1, 0, false));
    // Once lane 0 settles above both levels, the same step locates nothing.
    _ = watch.settle(0, &.{ 1, 0.2 }, 0, 1);
    try testing.expectEqual(@as(?f64, null), watch.earliest(ends, 0, 0, false));
}

test "a Newton step across a watched level is seen before it is taken" {
    // Oracle: by hand. Two lanes of one node, a level of 1 V with a band of 0.2: a node under it turns at 1 V, one over it at 0.8 V.
    const crossings = [_]Crossing{.{ .node = .from(0), .threshold = 1, .band = 0.2 }};
    var watch: Watch = try .init(testing.allocator, &.{ &crossings, &crossings });
    defer watch.deinit(testing.allocator);
    for ([_]f64{ 0.5, 1.5 }, 0..) |volts, lane| _ = watch.settle(lane, &.{ volts, volts }, 0, 1);
    const x = [_]f64{ 0.9, 0.9 };
    for ([_][2]f64{ .{ 0.09, -0.09 }, .{ 0.11, -0.11 } }, [_]bool{ false, true }) |step, turned| {
        for (0..2) |lane| try testing.expectEqual(turned, watch.turns(lane, &x, &step));
    }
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
    _ = watch.settle(0, &.{0.9 + 1e-15}, 0, 1);
    const ends: dense_output.Ends = .{ .x_old = &.{0.9 + 1e-15}, .x_new = &.{0.7}, .rate_old = &.{-0.2}, .rate_new = &.{-0.2}, .step = &.{1} };
    try testing.expectApproxEqAbs(@as(f64, 0.5), watch.earliest(ends, 0, 1e-12, false).?, 1e-12);
    try testing.expect(watch.earliest(ends, 0, 0, false).? < 1e-12);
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
    _ = watch.settle(0, &.{2.5}, 0, 1);
    const landed = 2 + 1e-7;
    for ([_]struct { f64, f64, ?f64, f64 }{ .{ 2.5, 3.5, 0.5, 3.5 }, .{ 3.5, 2.5, null, 2.5 }, .{ 2.5, 1.5, 0.5, landed }, .{ landed, 4, 0.5, 4 } }) |case| {
        const from, const to, const wanted, const ends = case;
        for ([_]f64{ 1, 1e6 }) |bend| {
            const found = watch.earliest(.{ .x_old = &.{from}, .x_new = &.{to}, .rate_old = &.{to - from}, .rate_new = &.{bend * (to - from)}, .step = &.{1} }, 0, 0, false);
            if (wanted) |theta| try testing.expectApproxEqAbs(theta, found.?, 1e-6) else try testing.expectEqual(null, found);
        }
        _ = watch.settle(0, &.{ends}, 0, 1);
    }
}

test "a level turns without rest where each turn is undone at the next point, ten thousand times in a tenth of the longest step" {
    // Oracle: by hand (docs/DECISIONS.md SC22). A node goes to and fro over its level, a point a side, `apart` seconds between
    // points, at a longest step of 1 s. A pair of points is a turn and its undoing, so the 20,000th point is the ten thousandth
    // undoing. At 4 us a point that is 80 ms of way; at 6 us it is 120 ms, over the tenth, and so for as long as one looks. A
    // turn that lasts begins the count anew: here a period of 20,000 points has 9,998 turns undone, one up that lasts for two
    // points and one down that does. (Were it the one up alone, the node would come to rest above, and its ways down be the
    // turns that are undone.) What a failed run is told is the level that is at it, the second here, and nothing where none is.
    const gpa = testing.allocator;
    const lists = [_][]const Crossing{&.{ .{ .node = .from(0), .threshold = 5 }, .{ .node = .from(0), .threshold = 0.5 } }};
    for ([_]struct { f64, bool, ?usize }{ .{ 4e-6, false, 2 * restless_max }, .{ 6e-6, false, null }, .{ 4e-6, true, null } }) |case| {
        const apart, const lasts, const wanted = case;
        var watch: Watch = try .init(gpa, &lists);
        defer watch.deinit(gpa);
        try testing.expect(!watch.settle(0, &.{0}, 0, 1));
        try testing.expectEqual(null, watch.restless(0));
        const ended = for (1..6 * restless_max) |point| {
            const left = 2 * restless_max - point % (2 * restless_max);
            const above = if (lasts and left <= 2) left == 2 else point % 2 == 1;
            if (watch.settle(0, &.{if (above) 1 else 0}, apart * @as(f64, @floatFromInt(point)), 1)) break point;
        } else null;
        try testing.expectEqual(wanted, ended);
        if (wanted != null) try testing.expectEqual(1, watch.restless(0));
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
