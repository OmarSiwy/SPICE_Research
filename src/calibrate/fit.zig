//! Two prices from a few timed problems: each problem's two counts and its
//! time in; the prices whose largest miss, told over taken either way, is
//! the least, out. The largest miss and not the mean square, since a price
//! is held to the case it tells worst (docs/DECISIONS.md KR4).
//!
//! Contents:
//! - `pub const Point = struct`: one timed problem.
//! - `pub fn two(points: []const Point) [2]f64`

const std = @import("std");
const assert = std.debug.assert;

/// One timed problem: how much of each priced thing it has, and its nanoseconds.
pub const Point = struct { counts: [2]f64, nanoseconds: f64 };

/// One ratio of the prices at its best scale.
const Tried = struct { prices: [2]f64, spread: f64 };

/// Ratios of the two prices tried a decade, over the decades around equal parts.
const steps_a_decade = 500;
const decades = 4;

/// The two prices, neither negative, that tell `points` with the least
/// largest ratio. For one ratio of the prices the best scale centres the
/// misses, so the search is over the ratio alone, on a fine grid and at
/// both ends (one price zero). Allocates nothing.
/// Asserts at least two points, each with a time and both counts positive.
pub fn two(points: []const Point) [2]f64 {
    assert(points.len >= 2);
    if (std.debug.runtime_safety) for (points) |point| assert(point.nanoseconds > 0 and point.counts[0] > 0 and point.counts[1] > 0);
    var best = centred(points, .{ 1, 0 });
    keep(&best, centred(points, .{ 0, 1 }));
    for (0..2 * decades * steps_a_decade + 1) |step| {
        const exponent = @as(f64, @floatFromInt(step)) / steps_a_decade - decades;
        keep(&best, centred(points, .{ 1, std.math.pow(f64, 10, exponent) }));
    }
    return best.prices;
}

// ---- private ----

fn keep(best: *Tried, tried: Tried) void {
    if (tried.spread < best.spread) best.* = tried;
}

/// `mix` scaled so that its largest and least miss are as far from one, and how far apart they are.
fn centred(points: []const Point, mix: [2]f64) Tried {
    var least = std.math.inf(f64);
    var largest: f64 = 0;
    for (points) |point| {
        const ratio = (mix[0] * point.counts[0] + mix[1] * point.counts[1]) / point.nanoseconds;
        least = @min(least, ratio);
        largest = @max(largest, ratio);
    }
    const scale = 1 / @sqrt(least * largest);
    return .{ .prices = .{ scale * mix[0], scale * mix[1] }, .spread = largest / least };
}

// ---- tests ----

const testing = std.testing;

test two {
    // Oracle: times made from prices of 5 and 0.1, which the fit gives back to the grid's
    // step; then one time told 10% too long and one 10% too short, whose best miss is no
    // more than those 10%; and a second price that no time shows.
    var points = [_]Point{
        .{ .counts = .{ 100, 200 }, .nanoseconds = 520 },
        .{ .counts = .{ 1_000, 100_000 }, .nanoseconds = 15_000 },
        .{ .counts = .{ 2_000, 1_000_000 }, .nanoseconds = 110_000 },
    };
    const found = two(&points);
    try testing.expectApproxEqRel(@as(f64, 5), found[0], 5e-3);
    try testing.expectApproxEqRel(@as(f64, 0.1), found[1], 5e-3);
    points[0].nanoseconds *= 1.1;
    points[2].nanoseconds /= 1.1;
    const near = two(&points);
    for (points) |point| {
        const ratio = (near[0] * point.counts[0] + near[1] * point.counts[1]) / point.nanoseconds;
        try testing.expect(ratio < 1.102 and ratio > 1.0 / 1.102);
    }
    const alone = two(&.{ .{ .counts = .{ 10, 1 }, .nanoseconds = 20 }, .{ .counts = .{ 100, 900 }, .nanoseconds = 200 } });
    try testing.expectApproxEqRel(@as(f64, 2), alone[0], 1e-12);
    try testing.expectEqual(@as(f64, 0), alone[1]);
}
