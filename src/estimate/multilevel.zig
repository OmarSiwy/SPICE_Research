//! B4, multilevel Monte Carlo: registered item 4 of build brief 2.5, an
//! estimator. The mean of a quantity over random parameters, from levels
//! that compute it more cheaply and less exactly: the finest level's mean is
//! the coarsest level's plus the mean of each level's difference from the
//! one below, and those differences vary little, so few lanes are spent
//! where a sample is dear. The caller owns the flow: `next` asks for a
//! level and a range of point-set lanes, each to be evaluated at that level
//! and at the level below; `feed` hands back the differences and their
//! cost; after a pilot of every level the driver allocates each level's
//! lanes for the target variance (`levels.allocate`) and asks for the rest;
//! `estimate` is the telescope (`combine.telescope`).
//!
//! Admitted (`plan.Item.multilevel_monte_carlo`): more than one sample.
//! Fallback: plain Monte Carlo with independent samples
//! (`plan.Estimator.independent`). Oracle (brief 4.10): B4 against plain
//! Monte Carlo, which it must match without bias (the test below, on a
//! problem whose levels are Newton budgets). Levels run through the
//! analysis with their budget as `itl1`; running a level's lanes on the
//! batch's shared nominal factor, the cheapness the registration names, is
//! the analysis's to build (docs/REQUESTS.md, request 19). Round 2's "1.68
//! times above the floor" holds only for independent samples with the
//! linear control variate (`combine.Surrogate`); scrambled Sobol cut
//! level-1 variance 15 to 53 times at 64 to 1,024 lanes on a six-parameter
//! toy (X4), and independent sampling stays the default until decision 6.7.
//!
//! Kill experiment (round 2 `RESEARCH-challengers-v2.md`, B4): round 1's A4
//! and A5 decks; dead as a default if the level-2 variance is above a
//! quarter of level 1's, or if more than 10% of lanes leave the shared
//! factor. Not run on a deck; on round 2's toy (DC, six parameters) B4 took
//! 580 times fewer passes than plain Monte Carlo for the mean (reproduced
//! by round 3's audit), and round 4 measured 590 times at 400 mismatch
//! parameters on one 120-unknown cascade.
//! Cites: build brief 2.5 item 4, 4.5 and decision 6.7; round 3
//! `audit/AUDIT.md` 2(g); round 2 script `x4_mlmc_h2.py` (`out/experiments2.zip`).
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const Options = struct`: the target and the pilot.
//! - `pub const Request = struct`: lanes to evaluate at one level.
//! - `pub const Estimator = struct`: the driver.
//!     - `pub fn init(gpa: Allocator, level_count: u32, options: Options) Allocator.Error!Estimator`
//!     - `pub fn deinit(estimator: *Estimator, gpa: Allocator) void`
//!     - `pub fn next(estimator: *Estimator) ?Request`
//!     - `pub fn feed(estimator: *Estimator, request: Request, differences: []const f64, cost: f64) void`
//!     - `pub fn estimate(estimator: Estimator) combine.Estimate`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const levels = @import("levels.zig");
const combine = @import("combine.zig");

/// The planner's tag for this item (`plan.Item`).
pub const item = .multilevel_monte_carlo;
/// Its class (`plan.Class`): equal to plain Monte Carlo in expectation, not run by run.
pub const class = .estimator;
/// Nothing beyond what its analysis requires: an estimator only changes
/// parameters between runs (A13's box).
pub const requires: core.requirements.Set = .empty;

/// What one estimate asks for.
pub const Options = struct {
    /// The variance of the mean the estimate must reach: its squared standard error.
    target_variance: f64,
    /// Lanes of the pilot, per level; at least two, so each level has a variance.
    pilot_lanes: u32 = 32,
    /// Lanes of the point set; requests never reach past it.
    lane_count: u32,
};

/// Lanes `first .. first + count` of the point set, each to be evaluated at
/// `level` and at `level - 1` (nothing for level 0), and fed back as the
/// difference of the two.
pub const Request = struct {
    level: u32,
    first: u32,
    count: u32,
};

/// The driver of one estimate. Invariant: every level has been fed exactly
/// the lanes it was asked for whenever the caller calls `next`.
pub const Estimator = struct {
    options: Options,
    moments: []levels.Moments,
    /// Lanes each level will have when the estimate is done: the pilot,
    /// then the allocation.
    planned: []u32,
    /// Lanes each level has been asked for.
    asked: []u32,
    /// The next unused lane of the point set.
    cursor: u32 = 0,
    allocated: bool = false,

    /// A driver for `level_count` levels. Caller owns it and frees it with
    /// `deinit`. Asserts at least one level, a pilot of two lanes and a
    /// positive target.
    pub fn init(gpa: Allocator, level_count: u32, options: Options) Allocator.Error!Estimator {
        assert(level_count >= 1);
        assert(options.pilot_lanes >= 2);
        assert(options.target_variance > 0);
        const moments = try gpa.alloc(levels.Moments, level_count);
        errdefer gpa.free(moments);
        const counts = try gpa.alloc(u32, 2 * @as(usize, level_count));
        @memset(moments, .{});
        @memset(counts, 0);
        const estimator: Estimator = .{ .options = options, .moments = moments, .planned = counts[0..level_count], .asked = counts[level_count..] };
        @memset(estimator.planned, options.pilot_lanes);
        return estimator;
    }

    /// Frees the driver.
    pub fn deinit(estimator: *Estimator, gpa: Allocator) void {
        assert(estimator.planned.len == estimator.moments.len);
        gpa.free(estimator.moments);
        gpa.free(estimator.planned.ptr[0 .. 2 * estimator.moments.len]);
        estimator.* = undefined;
    }

    /// The next lanes to evaluate, or null when the estimate is done. The
    /// pilot comes first, coarsest level first; then each level's lanes
    /// past its pilot. Asserts that every earlier request was fed, and that
    /// the point set holds the lanes asked for.
    pub fn next(estimator: *Estimator) ?Request {
        if (std.debug.runtime_safety) for (estimator.moments, estimator.asked) |level, asked| assert(level.count == asked);
        if (estimator.shortfall()) |found| return found;
        if (estimator.allocated) return null;
        estimator.allocated = true;
        levels.allocate(estimator.moments, estimator.options.target_variance, estimator.planned);
        for (estimator.planned, estimator.moments) |*planned, level| planned.* = @max(planned.*, @as(u32, @intCast(level.count)));
        return estimator.shortfall();
    }

    /// Takes the differences of one request's lanes, in lane order, and the
    /// cost of the whole request in the caller's unit. Asserts one finite
    /// difference per lane of the request.
    pub fn feed(estimator: *Estimator, request: Request, differences: []const f64, cost: f64) void {
        assert(differences.len == request.count);
        assert(request.level < estimator.moments.len);
        const per_lane = cost / @as(f64, @floatFromInt(request.count));
        for (differences) |difference| estimator.moments[request.level].add(difference, per_lane);
        assert(estimator.moments[request.level].count <= estimator.asked[request.level]);
    }

    /// The finest level's mean and the variance of that mean, from every
    /// lane fed so far. Asserts every level has a sample.
    pub fn estimate(estimator: Estimator) combine.Estimate {
        if (std.debug.runtime_safety) for (estimator.moments) |level| assert(level.count >= 1);
        return combine.telescope(estimator.moments);
    }

    // ---- private ----

    /// The first level still short of its plan, as a request for the rest.
    fn shortfall(estimator: *Estimator) ?Request {
        for (estimator.planned, estimator.asked, 0..) |planned, *asked, level| {
            if (asked.* >= planned) continue;
            const count = planned - asked.*;
            assert(@as(u64, estimator.cursor) + count <= estimator.options.lane_count);
            const found: Request = .{ .level = @intCast(level), .first = estimator.cursor, .count = count };
            asked.* = planned;
            estimator.cursor += count;
            return found;
        }
        return null;
    }
};

// ---- tests ----

const testing = std.testing;
const PointSet = @import("points.zig").PointSet;

/// The toy's quantity at level `level`: the root of `x^3 + x = a` after
/// `budgets[level]` Newton iterations from `x = a`, with
/// `a = 1 + 0.3 t0 + 0.2 t1`.
fn toyQuantity(point: [2]f64, level: u32) f64 {
    const budgets = [_]u32{ 1, 2, 6 };
    const a = 1 + 0.3 * point[0] + 0.2 * point[1];
    var x = a;
    for (0..budgets[level]) |_| x -= (x * x * x + x - a) / (3 * x * x + 1);
    return x;
}

test "B4 matches plain Monte Carlo without bias, from levels that are Newton budgets" {
    // Oracle: plain Monte Carlo of the finest level on 40,000 independent points (another
    // seed). The two estimates must agree within four combined standard errors; and B4
    // must differ from the coarsest level alone, whose bias is about 0.085, by far more,
    // so it is not the coarse level that agrees.
    const gpa = testing.allocator;
    var points: PointSet = try .init(gpa, 2, 40_000, 1);
    defer points.deinit(gpa);
    points.fillIndependent(11);
    var estimator: Estimator = try .init(gpa, 3, .{ .target_variance = 4e-6, .lane_count = points.laneCount() });
    defer estimator.deinit(gpa);
    var differences: std.ArrayList(f64) = .empty;
    defer differences.deinit(gpa);
    var requests: u32 = 0;
    while (estimator.next()) |request| : (requests += 1) {
        try differences.resize(gpa, request.count);
        for (differences.items, request.first..) |*difference, lane| {
            const point = [2]f64{ points.value(0, @intCast(lane)), points.value(1, @intCast(lane)) };
            const below = if (request.level == 0) 0 else toyQuantity(point, request.level - 1);
            difference.* = toyQuantity(point, request.level) - below;
        }
        estimator.feed(request, differences.items, @floatFromInt(request.count * (1 + request.level)));
    }
    // Three pilot requests and at most three more.
    try testing.expect(requests >= 3);
    try testing.expect(requests <= 6);
    const multilevel = estimator.estimate();
    // The pilot's 32 lanes estimate each variance to about 25%; the target holds to twice.
    try testing.expect(multilevel.variance <= 8e-6);

    var plain_points: PointSet = try .init(gpa, 2, 40_000, 1);
    defer plain_points.deinit(gpa);
    plain_points.fillIndependent(12);
    var plain: levels.Moments = .{};
    var coarse: levels.Moments = .{};
    for (0..plain_points.laneCount()) |lane| {
        const point = [2]f64{ plain_points.value(0, @intCast(lane)), plain_points.value(1, @intCast(lane)) };
        plain.add(toyQuantity(point, 2), 1);
        coarse.add(toyQuantity(point, 0), 1);
    }
    const plain_error = plain.variance() / @as(f64, @floatFromInt(plain.count));
    try testing.expect(@abs(multilevel.mean - plain.mean()) < 4 * @sqrt(plain_error + multilevel.variance));
    try testing.expect(@abs(multilevel.mean - coarse.mean()) > 20 * @sqrt(plain_error + multilevel.variance));
}

test "the driver asks for every pilot first, coarsest first, then only what the allocation adds" {
    // Oracle: the protocol, step by step, with level differences of known spread: level 0
    // varies (samples -1 and 1 alternate) and level 1 does not, so after the pilot of 2
    // the allocation asks level 0 for more and level 1 for none.
    const gpa = testing.allocator;
    var estimator: Estimator = try .init(gpa, 2, .{ .target_variance = 1.0 / 128.0, .pilot_lanes = 2, .lane_count = 1_000 });
    defer estimator.deinit(gpa);
    const first = estimator.next().?;
    try testing.expectEqual(Request{ .level = 0, .first = 0, .count = 2 }, first);
    estimator.feed(first, &.{ -1, 1 }, 4);
    const second = estimator.next().?;
    try testing.expectEqual(Request{ .level = 1, .first = 2, .count = 2 }, second);
    estimator.feed(second, &.{ 0.5, 0.5 }, 4);
    const third = estimator.next().?;
    // Pilot V = (2, 0), C = (2, 2): N0 = sqrt(2 / 2) * sqrt(2 * 2) * 128 = 256, N1 = 1.
    try testing.expectEqual(Request{ .level = 0, .first = 4, .count = 254 }, third);
    var alternating: [254]f64 = undefined;
    for (&alternating, 0..) |*sample, k| sample.* = if (k % 2 == 0) -1 else 1;
    estimator.feed(third, &alternating, 508);
    try testing.expectEqual(@as(?Request, null), estimator.next());
    try testing.expectEqual(@as(f64, 0.5), estimator.estimate().mean);
}
