//! The dense output of an accepted step. Per lane the step's length, per
//! unknown and lane the values and slopes at both ends in; the cubic Hermite
//! interpolant in normalised time `theta` in [0, 1] out (`t = start + theta *
//! step`), made where it is read. It reproduces a cubic trajectory exactly
//! and is third-order accurate on a smooth one. A state event is located as
//! a root of it (`events.locate`).
//! Cites: build brief 4.7 ("every accepted step exposes a dense-output
//! object built from its stage points"); round 2 `RESEARCH-challengers-v2.md`
//! B5 (events on the dense output); the cubic Hermite basis, standard.
//!
//! Contents:
//! - `pub const Ends = struct`: a lane batch's planes at both ends of its steps.
//! - `pub fn interpolate(ends: Ends, theta: []const f64, values: []f64, slopes: []f64) void`
//! - `pub fn cubicOf(ends: Ends, entry: usize, lane: usize, threshold: f64) events.locate.Cubic`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const events = @import("events");

/// A lane batch's values and rates at both ends of each lane's step, and
/// the steps: what the interpolant of every unknown is built from, read in place.
pub const Ends = struct {
    x_old: []const f64,
    x_new: []const f64,
    rate_old: []const f64,
    rate_new: []const f64,
    /// Each lane's step, in seconds.
    step: []const f64,
};

/// Every entry's interpolated value and rate (per second) at each lane's
/// own `theta`, into `values` and `slopes`. Allocates nothing. Asserts one
/// theta per lane in [0, 1] and planes of one length.
pub fn interpolate(ends: Ends, theta: []const f64, values: []f64, slopes: []f64) void {
    const lanes = ends.step.len;
    assert(theta.len == lanes);
    assert(values.len == ends.x_old.len);
    assert(slopes.len == ends.x_old.len);
    if (std.debug.runtime_safety) for (theta) |at| assert(at >= 0 and at <= 1);
    for (0..values.len / lanes) |entry| for (theta, ends.step, 0..) |at, step, lane| {
        const index = core.lanes.laneIndex(entry, lane, lanes);
        const c = hermite(ends.x_old[index], ends.x_new[index], step * ends.rate_old[index], step * ends.rate_new[index]);
        values[index] = c[0] + at * (c[1] + at * (c[2] + at * c[3]));
        slopes[index] = (c[1] + at * (2 * c[2] + at * 3 * c[3])) / step;
    };
}

/// The crossing function `x[entry] - threshold` of `lane` over its step,
/// as the cubic `events.locate.earliest` finds roots of.
pub fn cubicOf(ends: Ends, entry: usize, lane: usize, threshold: f64) events.locate.Cubic {
    const lanes = ends.step.len;
    const index = core.lanes.laneIndex(entry, lane, lanes);
    assert(index < ends.x_old.len);
    const step = ends.step[lane];
    var cubic = hermite(ends.x_old[index], ends.x_new[index], step * ends.rate_old[index], step * ends.rate_new[index]);
    cubic[0] -= threshold;
    assert(std.math.isFinite(cubic[0]));
    return cubic;
}

// ---- private ----

/// The cubic Hermite interpolant in `theta` from the values at both ends and
/// the rises `step * dx/dt` there: coefficients of `1, theta, theta^2, theta^3`.
fn hermite(x_old: f64, x_new: f64, rise_old: f64, rise_new: f64) [4]f64 {
    const change = x_new - x_old;
    return .{
        x_old,
        rise_old,
        3 * change - 2 * rise_old - rise_new,
        -2 * change + rise_old + rise_new,
    };
}

// ---- tests ----

const testing = std.testing;

test "a cubic trajectory is reproduced, and its crossing located on it at the known time" {
    // Oracle: the trajectory x(s) = 2 (s - 0.3)(s - 2)(s + 1) + 0.6 with s the
    // normalised time of each lane's step: the interpolant of a cubic is the cubic,
    // and x crosses its threshold 0.6 at s = 0.3.
    const step = [2]f64{ 1e-9, 2.5e-7 };
    const trajectory = struct {
        fn at(s: f64) f64 {
            return 2 * (s - 0.3) * (s - 2) * (s + 1) + 0.6;
        }
        fn slope(s: f64) f64 {
            // d/ds of 2 (s^3 - 1.3 s^2 - 1.7 s + 0.6).
            return 2 * (3 * s * s - 2.6 * s - 1.7);
        }
    };
    const ends: Ends = .{
        .x_old = &.{ trajectory.at(0), trajectory.at(0) },
        .x_new = &.{ trajectory.at(1), trajectory.at(1) },
        .rate_old = &.{ trajectory.slope(0) / step[0], trajectory.slope(0) / step[1] },
        .rate_new = &.{ trajectory.slope(1) / step[0], trajectory.slope(1) / step[1] },
        .step = &step,
    };
    for ([_][2]f64{ .{ 0, 1 }, .{ 0.25, 0.7 }, .{ 0.7, 0 }, .{ 1, 0.25 } }) |theta| {
        var values: [2]f64 = undefined;
        var slopes: [2]f64 = undefined;
        interpolate(ends, &theta, &values, &slopes);
        for (theta, step, values, slopes) |at, duration, value, slope| {
            try testing.expectApproxEqAbs(trajectory.at(at), value, 1e-14);
            try testing.expectApproxEqRel(trajectory.slope(at) / duration, slope, 1e-13);
        }
    }
    for (0..2) |lane| try testing.expectApproxEqAbs(0.3, events.locate.earliest(cubicOf(ends, 0, lane, 0.6)).?, 4 * std.math.floatEps(f64));
}

test "on a smooth trajectory the interpolant's error falls as the fourth power of the step" {
    // Oracle: x(t) = exp(-t); the midpoint error of a cubic Hermite interpolant is
    // h^4 x''''(t) / 384 to leading order, so halving h divides it by 16.
    var errors: [2]f64 = undefined;
    for (&errors, [_]f64{ 0.2, 0.1 }) |*err, h| {
        const t0: f64 = 0.5;
        const ends: Ends = .{ .x_old = &.{@exp(-t0)}, .x_new = &.{@exp(-(t0 + h))}, .rate_old = &.{-@exp(-t0)}, .rate_new = &.{-@exp(-(t0 + h))}, .step = &.{h} };
        var value: [1]f64 = undefined;
        var slope: [1]f64 = undefined;
        interpolate(ends, &.{0.5}, &value, &slope);
        err.* = @abs(value[0] - @exp(-(t0 + h / 2)));
        try testing.expectApproxEqRel(h * h * h * h * @exp(-(t0 + h / 2)) / 384, err.*, 0.05);
    }
    try testing.expectApproxEqRel(@as(f64, 16), errors[0] / errors[1], 0.05);
}
