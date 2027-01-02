//! The past of one quantity of a lane batch on its time grid: the rows'
//! charges, or the unknowns. Per entry and lane, the value at an attempt's
//! new point, at the last accepted point and the two before it, the rates
//! at the new and the accepted point; per lane, which of them an attempt
//! reads and with what weight. `rate` writes the new point's rate from the
//! companion's weights, `accept` shifts an accepted lane's past by one
//! point, and `discard` gives a rejected lane back its accepted point. Every move is per lane and leaves
//! the other lanes' bytes as they were.
//! Cites: ngspice `CKTstates[0..3]` and the companion current `CKTstate0[qcap+1]`
//! (`niinteg.c`, `cktterr.c`) through the `spice-engine` skill, step 4; build
//! brief 4.7 (a rejected step restores).
//!
//! Contents:
//! - `pub const Past = struct`: the past of one quantity of a lane batch.
//!     - `pub fn init(gpa: Allocator, entry_count: u32, lane_count: u32) Allocator.Error!Past`
//!     - `pub fn deinit(past: *Past, gpa: Allocator) void`
//!     - `pub fn start(past: *Past, values: []const f64) void`
//!     - `pub fn startPlaced(past: *Past, values: []f64, given: []const f64) void`
//!     - `pub fn reads(past: Past) [3][]const f64`
//!     - `pub fn rate(past: *Past, current: []const f64, history: []const f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn accept(past: *Past, lanes: []const bool) void`
//!     - `pub fn discard(past: *const Past, lanes: []const bool, into: []f64) void`
//!     - `pub fn predict(past: *const Past, factors: []const f64, bends: []const f64, lanes: []const bool, into: []f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn isFinite(past: *const Past, lane: usize) bool`
//!     - `pub fn mover(past: *const Past, circuit: *const core.circuit.Circuit, lane: usize) ?core.UnknownId`
//!     - `pub fn replace(past: *Past, lane: usize, values: []const f64, rates: []const f64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const companion = @import("companion.zig");
const elements = @import("elements.zig");
const laneIndex = core.lanes.laneIndex;

/// The past of one quantity of a lane batch, each plane one value per
/// entry and lane, lanes adjacent. Invariant: every plane holds
/// `entry_count * lane_count` values.
pub const Past = struct {
    /// `at[0]` the attempt's new point, `at[1]` the last accepted point,
    /// `at[2]` and `at[3]` the two accepted before it.
    at: [4][]f64,
    /// The rate at the new point (`[0]`) and at the last accepted one (`[1]`).
    rates: [2][]f64,
    lane_count: u32,
    /// One allocation for every plane.
    memory: []f64,

    /// Allocates the planes. Caller owns them and frees them with `deinit`.
    /// Asserts at least one lane.
    pub fn init(gpa: Allocator, entry_count: u32, lane_count: u32) Allocator.Error!Past {
        assert(lane_count >= 1);
        const length = @as(usize, entry_count) * lane_count;
        const memory = try gpa.alloc(f64, 6 * length);
        var past: Past = undefined;
        past.lane_count = lane_count;
        past.memory = memory;
        for (&past.at, 0..) |*plane, k| plane.* = memory[k * length ..][0..length];
        for (&past.rates, 0..) |*plane, k| plane.* = memory[(4 + k) * length ..][0..length];
        assert(past.rates[1].len == length);
        return past;
    }

    /// Frees the planes.
    pub fn deinit(past: *Past, gpa: Allocator) void {
        assert(past.memory.len == 6 * past.at[0].len);
        gpa.free(past.memory);
        past.* = undefined;
    }

    /// Starts every lane at rest at `values`: every point the same, every
    /// rate zero, as at an operating point. Asserts one plane's length.
    pub fn start(past: *Past, values: []const f64) void {
        assert(values.len == past.at[0].len);
        for (past.at) |plane| @memcpy(plane, values);
        for (past.rates) |plane| @memset(plane, 0);
    }

    /// `start` at `given` but for what is zero there and so is not known: that is at `values`, which the rest is written into. Asserts one lane and one plane's length.
    pub fn startPlaced(past: *Past, values: []f64, given: []const f64) void {
        assert(past.lane_count == 1);
        for (values, given) |*value, known| value.* = if (known == 0) value.* else known;
        past.start(values);
    }

    /// The planes an attempt's history reads, in the order of its weights:
    /// the accepted point, the one before, the rate there.
    pub fn reads(past: Past) [3][]const f64 {
        assert(past.at[1].len == past.rates[1].len);
        return .{ past.at[1], past.at[2], past.rates[1] };
    }

    /// The rate at the new point, `current[lane] at[0] + history`, into
    /// `rates[0]`: the companion's own `dq/dt` there. Allocates nothing.
    /// Asserts one weight per lane and a history plane's length.
    pub fn rate(past: *Past, current: []const f64, history: []const f64, pool: *exec.Pool, width: exec.Width) void {
        assert(current.len == past.lane_count);
        assert(history.len == past.at[0].len);
        companion.rate(pool, width, current, past.at[0], history, past.rates[0]);
    }

    /// Shifts the past of every lane flagged in `lanes` by one accepted
    /// point: the new point and its rate become the accepted ones. Other
    /// lanes keep their bytes. The planes of `at[0]` and `rates[0]` hold
    /// nothing after it until the next point is written. A lane alone in
    /// its batch moves no value: its planes change places.
    /// Asserts one flag per lane.
    pub fn accept(past: *Past, lanes: []const bool) void {
        assert(lanes.len == past.lane_count);
        if (lanes.len == 1) {
            if (!lanes[0]) return;
            const at = past.at;
            past.at = .{ at[3], at[0], at[1], at[2] };
            std.mem.swap([]f64, &past.rates[0], &past.rates[1]);
            return;
        }
        moveLanes(past.at[3], past.at[2], lanes);
        moveLanes(past.at[2], past.at[1], lanes);
        moveLanes(past.at[1], past.at[0], lanes);
        moveLanes(past.rates[1], past.rates[0], lanes);
    }

    /// Writes the accepted point of every lane flagged in `lanes` into
    /// `into`, which holds the entries of every lane and may be longer
    /// (an iterate with its ground entry). Asserts one flag per lane.
    pub fn discard(past: *const Past, lanes: []const bool, into: []f64) void {
        assert(lanes.len == past.lane_count);
        assert(into.len >= past.at[1].len);
        moveLanes(into[0..past.at[1].len], past.at[1], lanes);
    }

    /// Writes the first iterate of every lane flagged in `lanes` into
    /// `into` (which may be longer: an iterate with its ground entry),
    /// ngspice's MODEINITPRED: the accepted point plus `factors[lane]`
    /// times its difference from the one before, less `bends[lane]` times the
    /// difference before that (`clock.propose`). Where a lane bends its guess, an entry whose last two moves went
    /// opposite ways is taken to go back to the point before the last: so goes a node that is too fast for the trapezoid, to and fro
    /// undamped, and a parabola would foretell that sevenfold and lie where a switch stands the other way.
    /// Asserts one entry per lane.
    pub fn predict(past: *const Past, factors: []const f64, bends: []const f64, lanes: []const bool, into: []f64, pool: *exec.Pool, width: exec.Width) void {
        assert(factors.len == past.lane_count and bends.len == past.lane_count);
        assert(lanes.len == past.lane_count and into.len >= past.at[1].len);
        const context: Prediction = .{ .last = past.at[1], .before = past.at[2], .oldest = past.at[3], .factors = factors, .bends = bends, .lanes = lanes, .into = into };
        const entries = past.at[1].len / past.lane_count;
        if (std.mem.allEqual(f64, bends, 0)) return elements.run(pool, width, past.lane_count, entries, &context, Predicted(.along_a_line).pass);
        elements.run(pool, width, past.lane_count, entries, &context, Predicted(.along_a_parabola).pass);
    }

    /// Whether every entry of lane `lane`'s new point is a finite number.
    pub fn isFinite(past: *const Past, lane: usize) bool {
        assert(lane < past.lane_count);
        for (0..past.at[0].len / past.lane_count) |entry| {
            if (!std.math.isFinite(past.at[0][laneIndex(entry, lane, past.lane_count)])) return false;
        }
        return true;
    }

    /// The node of `circuit`, whose unknowns these are, that moved most from one to the next of the three accepted points lane `lane` still has; not one that a source
    /// ties to ground, which moves and has its value. What lies within the rounding of a node's volts is no move. Null where none moved.
    pub fn mover(past: *const Past, circuit: *const core.circuit.Circuit, lane: usize) ?core.UnknownId {
        const at, const sources = .{ past.at, circuit.voltage_sources };
        var most: f64 = 0;
        var found: ?core.UnknownId = null;
        for (0..circuit.nodeCount()) |node| {
            const own = laneIndex(node, lane, past.lane_count);
            const step = @max(@abs(at[1][own] - at[2][own]), @abs(at[2][own] - at[3][own])) - 4 * std.math.floatEps(f64) * @abs(at[1][own]);
            if (step <= most) continue;
            const is_given = for (sources.plus, sources.minus) |plus, minus| {
                if ((if (minus == core.circuit.ground) plus else if (plus == core.circuit.ground) minus else continue) == core.circuit.NodeId.from(node)) break true;
            } else false;
            if (!is_given) most, found = .{ step, .from(node) };
        }
        return found;
    }

    /// Makes lane `lane`'s new point and its rate those of `values` and
    /// `rates` (every lane's planes; the lane's entries are read): an event
    /// that cuts a step moves its end. Asserts planes as long as the past's.
    pub fn replace(past: *Past, lane: usize, values: []const f64, rates: []const f64) void {
        assert(values.len == past.at[0].len);
        assert(rates.len == past.at[0].len);
        assert(lane < past.lane_count);
        for (0..values.len / past.lane_count) |entry| {
            const at = laneIndex(entry, lane, past.lane_count);
            past.at[0][at] = values[at];
            past.rates[0][at] = rates[at];
        }
    }
};

/// What `Past.predict` passes to its entries.
const Prediction = struct { last: []const f64, before: []const f64, oldest: []const f64, factors: []const f64, bends: []const f64, lanes: []const bool, into: []f64 };

// ---- private ----

/// `Past.predict` on entries `first .. end` of the lanes a vector of `G` holds from `lane` on; along a line the oldest point is not read.
fn Predicted(comptime shape: enum { along_a_line, along_a_parabola }) type {
    return struct {
        fn pass(comptime G: type, of: *const Prediction, lane: usize, first: usize, end: usize) void {
            const F = G.F;
            const moves = G.where(of.lanes, lane, true);
            if (!F.any(moves)) return;
            const factor = G.perLane(of.factors, lane);
            const bend = G.perLane(of.bends, lane);
            const bends = F.cmp(.neq, bend, F.splat(0));
            var entry = first;
            while (entry < end) : (entry += G.step) {
                const at = G.at(entry, lane, of.lanes.len);
                const from = F.load(of.last, at);
                const behind = F.load(of.before, at);
                const moved = from - behind;
                var guess = from + factor * moved;
                if (shape == .along_a_parabola) {
                    const earlier = behind - F.load(of.oldest, at);
                    const alternates = F.both(bends, F.cmp(.lt, moved * earlier, F.splat(0)));
                    guess = F.select(alternates, behind, guess - bend * earlier);
                }
                F.store(of.into, at, F.select(moves, guess, F.load(of.into, at)));
            }
        }
    };
}

/// `destination = source` on every lane whose flag is set, entry by entry.
/// Most steps flag none for some of the moves, and every lane is then left alone.
fn moveLanes(destination: []f64, source: []const f64, lanes: []const bool) void {
    const lane_count = lanes.len;
    assert(destination.len == source.len);
    assert(destination.len % lane_count == 0);
    if (std.mem.findScalar(bool, lanes, true) == null) return;
    if (std.mem.findScalar(bool, lanes, false) == null) return @memcpy(destination, source);
    for (0..destination.len / lane_count) |entry| for (lanes, 0..) |set, lane| {
        const at = laneIndex(entry, lane, lane_count);
        if (set) destination[at] = source[at];
    };
}

// ---- tests ----

const testing = std.testing;

test "accepting shifts only the flagged lanes; a discard gives a lane its accepted point back" {
    // Oracle: a model of the protocol on two entries and two lanes, worked by hand.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var past: Past = try .init(gpa, 2, 2);
    defer past.deinit(gpa);
    past.start(&.{ 1, 2, 3, 4 });
    @memcpy(past.at[0], &[_]f64{ 10, 20, 30, 40 });
    // Backward Euler at h = 0.5 on lane 0, h = 0.25 on lane 1: rate = (new - old) / h.
    past.rate(&.{ 2, 4 }, &.{ -2, -8, -6, -16 }, &pool, .w2);
    try testing.expectEqualSlices(f64, &.{ 18, 72, 54, 144 }, past.rates[0]);
    past.accept(&.{ true, false });
    try testing.expectEqualSlices(f64, &.{ 10, 2, 30, 4 }, past.at[1]);
    try testing.expectEqualSlices(f64, &.{ 1, 2, 3, 4 }, past.at[2]);
    try testing.expectEqualSlices(f64, &.{ 18, 0, 54, 0 }, past.rates[1]);
    var iterate = [5]f64{ 7, 7, 7, 7, 0 };
    past.discard(&.{ false, true }, &iterate);
    try testing.expectEqualSlices(f64, &.{ 7, 2, 7, 4, 0 }, &iterate);
}

test "a lane alone keeps the points its batch-mates' copies would give it" {
    // Oracle: the copying path, the same lane beside another that takes the same steps:
    // the accepted points, the rate and the first iterate after five steps, one of them
    // rejected, equal bit for bit.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var alone: Past = try .init(gpa, 2, 1);
    defer alone.deinit(gpa);
    var beside: Past = try .init(gpa, 2, 2);
    defer beside.deinit(gpa);
    alone.start(&.{ 1, 2 });
    beside.start(&.{ 1, 1, 2, 2 });
    for (0..5) |step| {
        const accepted = step != 2;
        for (0..2) |entry| {
            const value = @as(f64, @floatFromInt(step * step + 3)) * (@as(f64, @floatFromInt(entry)) + 0.7);
            alone.at[0][entry] = value;
            alone.rates[0][entry] = -value;
            for (0..2) |lane| {
                beside.at[0][laneIndex(entry, lane, 2)] = value;
                beside.rates[0][laneIndex(entry, lane, 2)] = -value;
            }
        }
        alone.accept(&.{accepted});
        beside.accept(&.{ accepted, accepted });
        for (0..2) |entry| {
            const both = laneIndex(entry, 0, 2);
            for (1..4) |k| try testing.expectEqual(beside.at[k][both], alone.at[k][entry]);
            try testing.expectEqual(beside.rates[1][both], alone.rates[1][entry]);
        }
    }
    var one: [2]f64 = undefined;
    var two: [4]f64 = undefined;
    alone.predict(&.{0.5}, &.{0}, &.{true}, &one, &pool, .w4);
    beside.predict(&.{ 0.5, 0.5 }, &.{ 0, 0 }, &.{ true, true }, &two, &pool, .w2);
    try testing.expectEqualSlices(f64, &.{ two[0], two[2] }, &one);
}

test "the first iterate is the line through each flagged lane's own two points, or bent by the third; other lanes keep theirs" {
    // Oracle: the line `from + factor (from - behind)` worked by hand. Two entries, three
    // lanes: lane 0 from its accepted point 3 (behind 1) by 0.5 gives 4 and from 30 (behind
    // 10) gives 40; lane 1 from 6 (behind 4) by 2 gives 10 and from 60 (behind 40) gives
    // 100, less a quarter of what it moved before that, 2 and 20: 9.5 and 95; lane 2 is not flagged. Where
    // what it moved before that was the other way, -2, its guess is the point before its last, and lane 0's stays the line.
    const gpa = testing.allocator;
    var past: Past = try .init(gpa, 2, 3);
    defer past.deinit(gpa);
    @memcpy(past.at[1], &[_]f64{ 3, 6, 5, 30, 60, 50 });
    @memcpy(past.at[2], &[_]f64{ 1, 4, 0, 10, 40, 0 });
    @memcpy(past.at[3], &[_]f64{ 7, 2, 7, 7, 20, 7 });
    var iterate = [7]f64{ 9, 9, 9, 9, 9, 9, 0 };
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    for (std.enums.values(exec.Width)) |width| {
        iterate = .{ 9, 9, 9, 9, 9, 9, 0 };
        past.predict(&.{ 0.5, 2, 3 }, &.{ 0, 0.25, 7 }, &.{ true, true, false }, &iterate, &pool, width);
        try testing.expectEqualSlices(f64, &.{ 4, 9.5, 9, 40, 95, 9, 0 }, &iterate);
        past.at[3][1] = 6;
        defer past.at[3][1] = 2;
        past.predict(&.{ 0.5, 2, 3 }, &.{ 0, 0.25, 7 }, &.{ true, true, false }, &iterate, &pool, width);
        try testing.expectEqualSlices(f64, &.{ 4, 4, 9, 40, 95, 9, 0 }, &iterate);
    }
}
