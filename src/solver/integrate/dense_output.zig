//! The dense output of an accepted step. Per lane the step's start and
//! length, per unknown and lane the values and slopes at both ends in; the
//! cubic Hermite interpolant in normalised time `theta` in [0, 1] out
//! (`t = start + theta * step`), stored as four coefficient planes with the
//! lanes of one unknown adjacent. It reproduces a cubic trajectory exactly
//! and is third-order accurate on a smooth one. A state event is located as
//! a root of it (`events.locate`), and the defect audit evaluates the
//! residual at its interior points (`defect.zig`). TR-BDF2's interpolant
//! through its stage point is B5's (`step_machine.zig`).
//! Cites: build brief 4.7 ("every accepted step exposes a dense-output
//! object built from its stage points"); round 2 `RESEARCH-challengers-v2.md`
//! B5 (events on the dense output); the cubic Hermite basis, standard.
//!
//! Contents:
//! - `pub const DenseOutput = struct`: the interpolants of one lane batch's step.
//!     - `pub fn init(gpa: Allocator, entry_count: u32, lane_count: u32) Allocator.Error!DenseOutput`
//!     - `pub fn deinit(dense: *DenseOutput, gpa: Allocator) void`
//!     - `pub fn fill(dense: *DenseOutput, start: []const f64, step: []const f64, x_old: []const f64, x_new: []const f64, rate_old: []const f64, rate_new: []const f64) void`
//!     - `pub fn value(dense: DenseOutput, entry: u32, lane: u32, theta: f64) f64`
//!     - `pub fn rate(dense: DenseOutput, entry: u32, lane: u32, theta: f64) f64`
//!     - `pub fn crossing(dense: DenseOutput, entry: u32, lane: u32, threshold: f64) events.locate.Cubic`
//! - `pub inline fn hermite(comptime F: type, x_old: F.V, x_new: F.V, rise_old: F.V, rise_new: F.V) [4]F.V`
//! - `pub const Ends = struct`: a lane batch's planes at both ends of its steps.
//! - `pub fn interpolate(ends: Ends, theta: []const f64, values: []f64, slopes: []f64) void`
//! - `pub fn cubicOf(ends: Ends, entry: usize, lane: usize, threshold: f64) events.locate.Cubic`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const events = @import("events");

/// The interpolants of one lane batch's accepted step. Invariant: every
/// coefficient plane holds `entry_count * lane_count` values, and `start`
/// and `step` one per lane.
pub const DenseOutput = struct {
    /// Each lane's step start, in seconds.
    start: []f64,
    /// Each lane's step length, in seconds.
    step: []f64,
    /// `coefficients[k][laneIndex(entry, lane, lane_count)]` multiplies `theta^k`.
    coefficients: [4][]f64,
    lane_count: u32,

    /// Allocates the planes, uninitialised until `fill`. Caller owns them
    /// and frees them with `deinit`. Asserts at least one lane.
    pub fn init(gpa: Allocator, entry_count: u32, lane_count: u32) Allocator.Error!DenseOutput {
        assert(lane_count >= 1);
        const length = @as(usize, entry_count) * lane_count;
        const timing = try gpa.alloc(f64, 2 * @as(usize, lane_count));
        errdefer gpa.free(timing);
        const planes = try gpa.alloc(f64, 4 * length);
        var dense: DenseOutput = .{ .start = timing[0..lane_count], .step = timing[lane_count..], .coefficients = undefined, .lane_count = lane_count };
        for (&dense.coefficients, 0..) |*plane, k| plane.* = planes[k * length ..][0..length];
        assert(dense.coefficients[3].len == length);
        return dense;
    }

    /// Frees the planes. Invalidates every slice of them.
    pub fn deinit(dense: *DenseOutput, gpa: Allocator) void {
        assert(dense.step.len == dense.lane_count);
        gpa.free(dense.start.ptr[0 .. 2 * dense.lane_count]);
        gpa.free(dense.coefficients[0].ptr[0 .. 4 * dense.coefficients[0].len]);
        dense.* = undefined;
    }

    /// Builds each unknown's interpolant from its values and its `dx/dt` at
    /// both ends of each lane's step. Asserts plane lengths that match the
    /// output's and positive steps.
    pub fn fill(
        dense: *DenseOutput,
        start: []const f64,
        step: []const f64,
        x_old: []const f64,
        x_new: []const f64,
        rate_old: []const f64,
        rate_new: []const f64,
    ) void {
        const length = dense.coefficients[0].len;
        assert(start.len == dense.lane_count);
        assert(step.len == dense.lane_count);
        assert(x_old.len == length);
        assert(x_new.len == length);
        assert(rate_old.len == length);
        assert(rate_new.len == length);
        if (std.debug.runtime_safety) for (step) |duration| assert(duration > 0);
        @memcpy(dense.start, start);
        @memcpy(dense.step, step);
        const Scalar = core.lanes.Lanes(f64, 1);
        for (0..length / dense.lane_count) |entry| for (step, 0..) |duration, lane| {
            const index = core.lanes.laneIndex(entry, lane, dense.lane_count);
            const cubic = hermite(Scalar, x_old[index], x_new[index], duration * rate_old[index], duration * rate_new[index]);
            for (dense.coefficients, cubic) |plane, coefficient| plane[index] = coefficient;
        };
    }

    /// The interpolated value of `entry` on `lane` at `theta`.
    /// Asserts `theta` in [0, 1] and an entry and lane inside the output.
    pub fn value(dense: DenseOutput, entry: u32, lane: u32, theta: f64) f64 {
        const cubic = dense.at(entry, lane);
        assert(theta >= 0);
        assert(theta <= 1);
        return cubic[0] + theta * (cubic[1] + theta * (cubic[2] + theta * cubic[3]));
    }

    /// The interpolated `dx/dt` of `entry` on `lane` at `theta`, per second.
    /// Asserts `theta` in [0, 1] and an entry and lane inside the output.
    pub fn rate(dense: DenseOutput, entry: u32, lane: u32, theta: f64) f64 {
        const cubic = dense.at(entry, lane);
        assert(theta >= 0);
        assert(theta <= 1);
        return (cubic[1] + theta * (2 * cubic[2] + theta * 3 * cubic[3])) / dense.step[lane];
    }

    /// The crossing function `x[entry] - threshold` over the step, as the
    /// cubic `events.locate.earliest` finds roots of.
    pub fn crossing(dense: DenseOutput, entry: u32, lane: u32, threshold: f64) events.locate.Cubic {
        var cubic = dense.at(entry, lane);
        cubic[0] -= threshold;
        assert(std.math.isFinite(cubic[0]));
        return cubic;
    }

    // ---- private ----

    /// The four coefficients of `entry` on `lane`.
    fn at(dense: DenseOutput, entry: u32, lane: u32) [4]f64 {
        assert(lane < dense.lane_count);
        const index = core.lanes.laneIndex(entry, lane, dense.lane_count);
        assert(index < dense.coefficients[0].len);
        var cubic: [4]f64 = undefined;
        for (&cubic, dense.coefficients) |*coefficient, plane| coefficient.* = plane[index];
        return cubic;
    }
};

/// A lane batch's values and rates at both ends of each lane's step, and
/// the steps: what the interpolant of every unknown is built from, read in
/// place without filling a `DenseOutput`.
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
    const Scalar = core.lanes.Lanes(f64, 1);
    for (0..values.len / lanes) |entry| for (theta, ends.step, 0..) |at, step, lane| {
        const index = core.lanes.laneIndex(entry, lane, lanes);
        const c = hermite(Scalar, ends.x_old[index], ends.x_new[index], step * ends.rate_old[index], step * ends.rate_new[index]);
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
    var cubic = hermite(core.lanes.Lanes(f64, 1), ends.x_old[index], ends.x_new[index], step * ends.rate_old[index], step * ends.rate_new[index]);
    cubic[0] -= threshold;
    assert(std.math.isFinite(cubic[0]));
    return cubic;
}

/// The cubic Hermite interpolant in `theta` from the values at both ends and
/// the rises `step * dx/dt` there: coefficients of `1, theta, theta^2,
/// theta^3`. The element body of the fill kernel, generic over the lane family.
pub inline fn hermite(comptime F: type, x_old: F.V, x_new: F.V, rise_old: F.V, rise_new: F.V) [4]F.V {
    const change = x_new - x_old;
    return .{
        x_old,
        rise_old,
        F.splat(3) * change - F.splat(2) * rise_old - rise_new,
        F.splat(-2) * change + rise_old + rise_new,
    };
}

// ---- tests ----

const testing = std.testing;

test "a cubic trajectory is reproduced, and its crossing located on it at the known time" {
    // Oracle: the trajectory x(s) = 2 (s - 0.3)(s - 2)(s + 1) + 0.6 with s the
    // normalised time of each lane's step: the interpolant of a cubic is the cubic,
    // and x crosses its threshold 0.6 at s = 0.3, so at start + 0.3 step.
    const gpa = testing.allocator;
    var dense: DenseOutput = try .init(gpa, 1, 2);
    defer dense.deinit(gpa);
    const start = [2]f64{ 5e-9, 1e-6 };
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
    var x_old: [2]f64 = undefined;
    var x_new: [2]f64 = undefined;
    var rate_old: [2]f64 = undefined;
    var rate_new: [2]f64 = undefined;
    for (0..2) |lane| {
        x_old[lane] = trajectory.at(0);
        x_new[lane] = trajectory.at(1);
        rate_old[lane] = trajectory.slope(0) / step[lane];
        rate_new[lane] = trajectory.slope(1) / step[lane];
    }
    dense.fill(&start, &step, &x_old, &x_new, &rate_old, &rate_new);
    for (0..2) |lane_index| {
        const lane: u32 = @intCast(lane_index);
        for ([_]f64{ 0, 0.25, 0.7, 1 }) |theta| {
            try testing.expectApproxEqAbs(trajectory.at(theta), dense.value(0, lane, theta), 1e-14);
            try testing.expectApproxEqRel(trajectory.slope(theta) / step[lane], dense.rate(0, lane, theta), 1e-13);
        }
        const theta = events.locate.earliest(dense.crossing(0, lane, 0.6)).?;
        const time = dense.start[lane] + theta * dense.step[lane];
        try testing.expectApproxEqAbs(start[lane] + 0.3 * step[lane], time, 4 * std.math.floatEps(f64) * time);
    }
}

test "on a smooth trajectory the interpolant's error falls as the fourth power of the step" {
    // Oracle: x(t) = exp(-t); the midpoint error of a cubic Hermite interpolant is
    // h^4 x''''(t) / 384 to leading order, so halving h divides it by 16.
    const gpa = testing.allocator;
    var errors: [2]f64 = undefined;
    for (&errors, [_]f64{ 0.2, 0.1 }) |*err, h| {
        var dense: DenseOutput = try .init(gpa, 1, 1);
        defer dense.deinit(gpa);
        const t0: f64 = 0.5;
        dense.fill(&.{t0}, &.{h}, &.{@exp(-t0)}, &.{@exp(-(t0 + h))}, &.{-@exp(-t0)}, &.{-@exp(-(t0 + h))});
        err.* = @abs(dense.value(0, 0, 0.5) - @exp(-(t0 + h / 2)));
        try testing.expectApproxEqRel(h * h * h * h * @exp(-(t0 + h / 2)) / 384, err.*, 0.05);
    }
    try testing.expectApproxEqRel(@as(f64, 16), errors[0] / errors[1], 0.05);
}

test "the fill body at width 4 equals width 1, lane by lane, bitwise" {
    // Oracle: the width-1 instantiation.
    const Wide = core.lanes.Lanes(f64, 4);
    const Scalar = core.lanes.Lanes(f64, 1);
    const x_old = [4]f64{ 1, -2, std.math.nan(f64), 0 };
    const x_new = [4]f64{ 0.5, 3, 1, -0.0 };
    const rise_old = [4]f64{ 0.1, -0.2, 0, std.math.inf(f64) };
    const rise_new = [4]f64{ -0.3, 0.4, 2, 1 };
    const vectors = hermite(Wide, Wide.load(&x_old, 0), Wide.load(&x_new, 0), Wide.load(&rise_old, 0), Wide.load(&rise_new, 0));
    var wide: [4][4]f64 = undefined;
    for (&wide, vectors) |*coefficient, vector| coefficient.* = vector;
    for (0..4) |lane| {
        const narrow = hermite(Scalar, x_old[lane], x_new[lane], rise_old[lane], rise_new[lane]);
        for (narrow, wide) |n, w| try testing.expectEqual(@as(u64, @bitCast(n)), @as(u64, @bitCast(w[lane])));
    }
}
