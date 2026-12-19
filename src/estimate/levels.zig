//! Levels of a multilevel estimator, as first-class rows, and the
//! allocation a pilot run sizes them by. A level is how one sample's
//! quantity is computed: its Newton iteration budget, the precision it runs
//! at (an estimator level may be single precision, because the telescope
//! removes its bias), and its fidelity. Per level, the moments of the level
//! difference `Y_l - Y_(l-1)` and the cost of one sample of it in; the
//! lanes each level needs to reach a target variance at least cost out.
//! Cites: build brief 4.5 ("levels are first class: iteration budget,
//! precision, fidelity"; "a pilot run to size the levels") and 4.2 (the
//! estimator-level precision role); round 2 `RESEARCH-challengers-v2.md` B4
//! ("Precision as a level", the optimal lanes per level); Giles, "Multilevel
//! Monte Carlo path simulation", Operations Research 56(3), 2008, eq. 12
//! (the allocation), from memory, unverified.
//!
//! Contents:
//! - `pub const Level = struct`: how one level computes a sample.
//! - `pub const LevelId`, `pub const Levels`: the table of a run's levels.
//! - `pub const Moments = struct`: one level's sample moments and cost.
//!     - `pub fn add(moments: *Moments, difference: f64, cost: f64) void`
//!     - `pub fn mean(moments: Moments) f64`
//!     - `pub fn variance(moments: Moments) f64`
//!     - `pub fn costPerSample(moments: Moments) f64`
//! - `pub fn allocate(moments: []const Moments, target_variance: f64, lanes: []u32) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");

/// How one level computes a sample's quantity.
pub const Level = struct {
    /// Newton iterations a lane of this level may take; the analysis's
    /// `itl1` while the level runs. Must be at least the coarser level's.
    budget: u16,
    /// The precision of the level's kernels: `estimator_level` allows both.
    precision: core.precision.Precision,
    /// The analysis's discretisation rank, 0 its finest; an operating point
    /// has one rank, a transient's are its step-size multiples.
    fidelity: u8,
};

/// One level of a run.
pub const LevelId = core.Handle("level");

/// A run's levels, coarsest first.
pub const Levels = core.Table(Level, LevelId);

/// One level's samples of `Y_l - Y_(l-1)` (of `Y_0` for the coarsest), as
/// running sums, and the cost they took in the caller's unit.
pub const Moments = struct {
    count: u64 = 0,
    sum: f64 = 0,
    sum_squares: f64 = 0,
    cost: f64 = 0,

    /// Adds one sample of the level difference and the cost of computing it.
    /// Asserts a finite difference and a non-negative cost.
    pub fn add(moments: *Moments, difference: f64, cost: f64) void {
        assert(std.math.isFinite(difference));
        assert(cost >= 0);
        moments.count += 1;
        moments.sum += difference;
        moments.sum_squares += difference * difference;
        moments.cost += cost;
    }

    /// The sample mean. Asserts at least one sample.
    pub fn mean(moments: Moments) f64 {
        assert(moments.count >= 1);
        return moments.sum / @as(f64, @floatFromInt(moments.count));
    }

    /// The unbiased sample variance of one sample. Asserts at least two samples.
    pub fn variance(moments: Moments) f64 {
        assert(moments.count >= 2);
        const n: f64 = @floatFromInt(moments.count);
        const centred = moments.sum_squares - moments.sum * moments.sum / n;
        return @max(centred, 0) / (n - 1);
    }

    /// The mean cost of one sample. Asserts at least one sample.
    pub fn costPerSample(moments: Moments) f64 {
        assert(moments.count >= 1);
        return moments.cost / @as(f64, @floatFromInt(moments.count));
    }
};

comptime {
    // A level's running sums: one count and three sums, read per sample.
    assert(@sizeOf(Moments) == 4 * 8);
}

/// Writes into `lanes` the samples each level needs so that the estimator's
/// variance `sum_l V_l / N_l` is at most `target_variance` at the least
/// total cost: `N_l = ceil(sqrt(V_l / C_l) sum_k sqrt(V_k C_k) / target)`,
/// at least one. `moments` is the pilot's, one row per level. Asserts at
/// least two pilot samples and a positive cost per level, a positive
/// target, and one output per level.
pub fn allocate(moments: []const Moments, target_variance: f64, lanes: []u32) void {
    assert(lanes.len == moments.len);
    assert(target_variance > 0);
    var spread: f64 = 0;
    for (moments) |level| {
        assert(level.costPerSample() > 0);
        spread += @sqrt(level.variance() * level.costPerSample());
    }
    for (moments, lanes) |level, *count| {
        const wanted = @sqrt(level.variance() / level.costPerSample()) * spread / target_variance;
        assert(wanted < std.math.maxInt(u32));
        count.* = @max(1, @as(u32, @intFromFloat(@ceil(wanted))));
    }
}

// ---- tests ----

const testing = std.testing;

/// Moments with exactly the given sample variance and cost per sample:
/// two samples `mean -+ sqrt(variance / 2)`.
fn momentsOf(mean_value: f64, variance_value: f64, cost: f64) Moments {
    var moments: Moments = .{};
    const half = @sqrt(variance_value / 2);
    moments.add(mean_value - half, cost);
    moments.add(mean_value + half, cost);
    return moments;
}

test "the allocation meets the target variance exactly when the counts come out whole" {
    // Oracle: hand arithmetic. V = (4, 1), C = (1, 4), target 0.01: sum sqrt(V C) = 4,
    // N = (100 * 2 * 4, 100 * 0.5 * 4) = (800, 200), and 4 / 800 + 1 / 200 = 0.01.
    var lanes: [2]u32 = undefined;
    allocate(&.{ momentsOf(1, 4, 1), momentsOf(0.1, 1, 4) }, 0.01, &lanes);
    try testing.expectEqualSlices(u32, &.{ 800, 200 }, &lanes);
    const variance = 4.0 / 800.0 + 1.0 / 200.0;
    try testing.expectApproxEqRel(@as(f64, 0.01), variance, 1e-15);
}

test "a level whose difference never varies still gets one sample" {
    // Oracle: its mean must be known; a zero count would drop it from the telescope.
    var lanes: [2]u32 = undefined;
    allocate(&.{ momentsOf(1, 4, 1), momentsOf(0.5, 0, 4) }, 0.01, &lanes);
    try testing.expectEqual(@as(u32, 1), lanes[1]);
    try testing.expectEqual(@as(u32, 400), lanes[0]);
}

test "moments give the sample mean, the unbiased variance and the cost per sample" {
    // Oracle: the samples 1, 2, 3, 4 by hand: mean 2.5, variance 5/3, costs 1 to 4.
    var moments: Moments = .{};
    for ([_]f64{ 1, 2, 3, 4 }, 1..) |x, cost| moments.add(x, @floatFromInt(cost));
    try testing.expectEqual(@as(f64, 2.5), moments.mean());
    try testing.expectApproxEqRel(@as(f64, 5.0 / 3.0), moments.variance(), 1e-15);
    try testing.expectEqual(@as(f64, 2.5), moments.costPerSample());
}
