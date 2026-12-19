//! How an ensemble's samples become one number. The telescoping combiner:
//! per level the moments of its difference `Y_l - Y_(l-1)` in; the mean of
//! the finest level's quantity and the estimator's variance out, unbiased
//! for the finest level whatever the coarser levels compute, provided each
//! level computes its quantity the same way in both of its roles. Importance
//! weights for tails: a point drawn from a standard normal shifted by `mu`
//! in, its likelihood ratio against the unshifted normal out (mean-shift
//! importance sampling, decision 6.7's default for tails). The linear
//! surrogate: a nominal value and its gradient in the parameters (from
//! sensitivities, which are not built) in, the surrogate at a point out;
//! its mean under the standard normal is the nominal, which makes it a
//! control variate.
//! Cites: build brief 4.5 (the telescoping combiner, the linear surrogate
//! from sensitivities, importance weights for tails) and decision 6.7;
//! round 2 `RESEARCH-challengers-v2.md` B4 ("the telescope is unbiased for
//! the top level's quantity"); round 3 `audit/AUDIT.md` 2(g) (tails:
//! importance sampling as a plug-in, published gains only below about 1e-4).
//!
//! Contents:
//! - `pub const Estimate = struct`: a mean and the variance of that mean.
//! - `pub fn telescope(levels: []const levels_file.Moments) Estimate`
//! - `pub fn importanceWeight(point: []const f64, shift: []const f64) f64`
//! - `pub const Surrogate = struct`: a linear model of the quantity in the parameters.
//!     - `pub fn at(surrogate: Surrogate, point: []const f64) f64`

const std = @import("std");
const assert = std.debug.assert;
const levels_file = @import("levels.zig");

/// A mean and the variance of that mean (the square of its standard error).
pub const Estimate = struct {
    mean: f64,
    variance: f64,
};

/// A linear model of the quantity in the parameters: `nominal + gradient .
/// point`. With standard normal parameters its mean is `nominal`, so `y -
/// (at(point) - nominal)` has the mean of `y` and, when `y` is nearly
/// linear, much less variance.
pub const Surrogate = struct {
    /// The quantity at the nominal point.
    nominal: f64,
    /// Its derivative in each parameter, per standard deviation.
    gradient: []const f64,

    /// The surrogate at `point`. Asserts one coordinate per parameter.
    pub fn at(surrogate: Surrogate, point: []const f64) f64 {
        assert(point.len == surrogate.gradient.len);
        assert(std.math.isFinite(surrogate.nominal));
        var value = surrogate.nominal;
        for (surrogate.gradient, point) |slope, x| value += slope * x;
        return value;
    }
};

/// The telescoping sum of the levels' mean differences, and the sum of their
/// variances over their counts. Levels with one sample add no variance term.
/// Asserts at least one level, each with a sample.
pub fn telescope(levels: []const levels_file.Moments) Estimate {
    assert(levels.len >= 1);
    var estimate: Estimate = .{ .mean = 0, .variance = 0 };
    for (levels) |level| {
        estimate.mean += level.mean();
        if (level.count >= 2) estimate.variance += level.variance() / @as(f64, @floatFromInt(level.count));
    }
    assert(estimate.variance >= 0);
    return estimate;
}

/// The likelihood ratio `phi(point) / phi(point - shift)` of a point drawn
/// from the standard normal shifted by `shift`: `exp(-shift . point +
/// |shift|^2 / 2)`. Weighting each such sample's indicator by it estimates
/// the unshifted tail. Asserts equal lengths.
pub fn importanceWeight(point: []const f64, shift: []const f64) f64 {
    assert(point.len == shift.len);
    assert(point.len >= 1);
    var exponent: f64 = 0;
    for (point, shift) |x, mu| exponent += mu * (mu / 2 - x);
    return @exp(exponent);
}

// ---- tests ----

const testing = std.testing;

test "the telescope sums the level means: a geometric series in closed form" {
    // Oracle: level l's difference is exactly 2^-l with no spread, so the estimate is
    // sum_{l=0}^{L-1} 2^-l = 2 - 2^(1-L) and its variance 0. Then one level with spread:
    // samples 1 and 3 add mean 2 and variance 2 / 2 = 1.
    var levels: [6]levels_file.Moments = @splat(.{});
    for (&levels, 0..) |*level, l| {
        const difference = std.math.pow(f64, 0.5, @floatFromInt(l));
        for (0..3) |_| level.add(difference, 1);
    }
    const flat = telescope(&levels);
    try testing.expectEqual(@as(f64, 2 - std.math.pow(f64, 2, 1 - 6)), flat.mean);
    try testing.expectEqual(@as(f64, 0), flat.variance);
    var spread: levels_file.Moments = .{};
    spread.add(1, 1);
    spread.add(3, 1);
    const both = telescope(&.{ levels[0], spread });
    try testing.expectEqual(@as(f64, 3), both.mean);
    try testing.expectEqual(@as(f64, 1), both.variance);
}

test "importance weights estimate a normal tail within their sampling error" {
    // Oracle: P(z > 3) = erfc(3 / sqrt 2) / 2 for a standard normal z; points drawn from the
    // normal shifted to 3, weighted, estimate it. The weight at the shift itself is
    // exp(-9 / 2), by hand. Fixed seed; bound five standard errors.
    const complementary = struct {
        /// erfc by its continued fraction for x >= 2 (Abramowitz and Stegun
        /// 7.1.14), to about 1e-12 with 60 terms.
        fn erf(x: f64) f64 {
            assert(x >= 2);
            var fraction: f64 = x;
            var k: f64 = 60;
            while (k >= 1) : (k -= 1) fraction = x + (k / 2) / fraction;
            return @exp(-x * x) / (@sqrt(std.math.pi) * fraction);
        }
    };
    try testing.expectApproxEqRel(@exp(-4.5), importanceWeight(&.{3}, &.{3}), 1e-15);
    var stream: std.Random.DefaultPrng = .init(3);
    const random = stream.random();
    const count = 20_000;
    var sum: f64 = 0;
    var squares: f64 = 0;
    for (0..count) |_| {
        const x = 3 + random.floatNorm(f64);
        const sample = if (x > 3) importanceWeight(&.{x}, &.{3}) else 0;
        sum += sample;
        squares += sample * sample;
    }
    const n: f64 = count;
    const mean = sum / n;
    const error_bar = @sqrt((squares / n - mean * mean) / n);
    const exact = complementary.erf(3.0 / std.math.sqrt2) / 2;
    try testing.expect(@abs(mean - exact) < 5 * error_bar);
    try testing.expect(error_bar < 0.05 * exact);
}

test "the surrogate is its nominal plus the gradient along the point" {
    // Oracle: hand arithmetic, 2 + (0.5 * 2 - 1 * 3) = 0.
    const surrogate: Surrogate = .{ .nominal = 2, .gradient = &.{ 0.5, -1 } };
    try testing.expectEqual(@as(f64, 0), surrogate.at(&.{ 2, 3 }));
    try testing.expectEqual(@as(f64, 2), surrogate.at(&.{ 0, 0 }));
}
