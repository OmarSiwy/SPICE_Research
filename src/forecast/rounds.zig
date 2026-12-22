//! How many rounds a query takes, before it runs: what it asks (a span of
//! time with its sources' corners, a sweep, frequencies) and what runs of
//! its kind did in, a range of steps and of Newton iterations out. The
//! low end is a bound: no run on ngspice's grid takes fewer steps than its
//! step rule allows when no truncation test ever cuts one. No bound exists
//! at the other end (a step may shrink 1e11 times), so the high end is what
//! past runs did, never a promise.
//! Cites: out of ngspice `dctran.c` through `solver.integrate.policy` (the
//! first step, the doubling, the restart after a corner); docs/DECISIONS.md FC1, FC2.
//!
//! Contents:
//! - `pub const Range = struct`: a low, a middle and a high value.
//!     - `pub fn exactly(value: f64) Range`
//!     - `pub fn plus(a: Range, b: Range) Range`
//!     - `pub fn times(a: Range, b: Range) Range`
//!     - `pub fn holds(range: Range, value: f64) bool`
//! - `pub const Kind = enum(u8)`: the analyses a forecast covers.
//! - `pub const Span = struct`: what a transient asks.
//! - `pub const Extent = union(Kind)`: what a query asks, in numbers.
//! - `pub const Habits = struct`: what runs of a kind did beyond their least.
//! - `pub const Rounds = struct`: the steps and iterations of one query.
//! - `pub fn leastSteps(span: Span) u64`
//! - `pub fn least(extent: Extent) u64`
//! - `pub fn of(extent: Extent, habits: Habits) Rounds`

const std = @import("std");
const assert = std.debug.assert;
const events = @import("events");
const policy = @import("solver").integrate.policy;

/// A quantity known within bounds. `low <= middle <= high`.
pub const Range = struct {
    low: f64,
    middle: f64,
    high: f64,

    pub fn exactly(value: f64) Range {
        return .{ .low = value, .middle = value, .high = value };
    }

    pub fn plus(a: Range, b: Range) Range {
        return .{ .low = a.low + b.low, .middle = a.middle + b.middle, .high = a.high + b.high };
    }

    /// The product of two quantities that are not negative, end by end.
    pub fn times(a: Range, b: Range) Range {
        assert(a.low >= 0);
        assert(b.low >= 0);
        return .{ .low = a.low * b.low, .middle = a.middle * b.middle, .high = a.high * b.high };
    }

    /// Whether `value` lies inside, both ends included.
    pub fn holds(range: Range, value: f64) bool {
        return value >= range.low and value <= range.high;
    }
};

/// The analyses a forecast covers, named as their files are.
pub const Kind = enum(u8) { op, dc, tran, ac };

/// What a transient asks of its clock.
pub const Span = struct {
    /// The end of the run, in seconds.
    end: f64,
    /// ngspice's print step.
    print_step: f64,
    /// The longest step (`policy.stepMax`).
    step_max: f64,
    /// Where the step must land: the sources' corners inside the run,
    /// ascending and merged, the end last (`events.breakpoints.gather`).
    corners: []const f64,
    /// Whether the run steps on ngspice's grid; false on a fixed grid of `step_max`.
    adaptive: bool = true,
};

/// What a query asks, in numbers: nothing for an operating point, the
/// points of a sweep, a span of time, the frequencies.
pub const Extent = union(Kind) { op, dc: u32, tran: Span, ac: u32 };

/// What runs of one kind did beyond the least they could.
pub const Habits = struct {
    /// Steps attempted over `least`.
    steps: Range,
    /// Newton iterations a step: per attempt of a transient, per point of
    /// a sweep, of the whole operating point.
    iterations: Range,
    /// Recorded runs the middle rests on; 0 when it is assumed.
    runs: u32,
    /// Whether those runs were of this very circuit and query.
    same_circuit: bool = false,
};

/// The rounds of one query.
pub const Rounds = struct {
    /// Attempts of a transient, points of a sweep, frequencies; 1 for an operating point.
    steps: Range,
    /// Newton iterations over all steps.
    iterations: Range,
};

/// The fewest steps ngspice's rule takes over `span`: from its first step,
/// doubling up to the longest, landing on every corner and restarting
/// there a tenth short. Costs a few operations a corner, whatever the length
/// of the run. Asserts positive times and corners that end at `span.end`.
pub fn leastSteps(span: Span) u64 {
    assert(span.end > 0);
    assert(span.corners.len >= 1);
    assert(span.corners[span.corners.len - 1] == span.end);
    if (!span.adaptive) return @intFromFloat(@ceil(span.end / span.step_max * (1 - 1e-9)));
    const grid: policy.Grid = .of(span.step_max);
    var proposed = policy.firstStep(span.print_step, span.end, grid, span.corners[0]);
    var now: f64 = 0;
    var steps: u64 = 0;
    for (span.corners, 0..) |corner, index| {
        var gap = corner - now;
        assert(gap > 0);
        while (true) {
            // At the longest step the rest of the gap is a division.
            if (proposed >= grid.step_max and gap > 2 * grid.step_max) {
                const whole = @floor(gap / grid.step_max) - 1;
                steps += @intFromFloat(whole);
                gap -= whole * grid.step_max;
            }
            const clipped = events.breakpoints.clip(0, proposed, grid.step_max, &.{gap}, grid.merge);
            steps += 1;
            const doubled = if (steps == 1) clipped.step else 2 * clipped.step;
            if (clipped.lands) {
                const after = if (index + 1 < span.corners.len) span.corners[index + 1] - corner else corner;
                proposed = policy.afterLanding(@min(doubled, grid.step_max), proposed, after, grid);
                break;
            }
            gap -= clipped.step;
            proposed = @min(doubled, grid.step_max);
        }
        now = corner;
    }
    assert(steps >= span.corners.len);
    return steps;
}

/// The fewest steps `extent` can take: a bound for a transient, the count
/// itself for the others.
pub fn least(extent: Extent) u64 {
    return switch (extent) {
        .op => 1,
        .dc, .ac => |points| points,
        .tran => |span| leastSteps(span),
    };
}

/// The rounds of a query that asks `extent`, where runs of its kind have
/// `habits`. Asserts that no habit is under the least.
pub fn of(extent: Extent, habits: Habits) Rounds {
    assert(habits.steps.low >= 1);
    assert(habits.iterations.low >= 0);
    const count: Range = .exactly(@floatFromInt(least(extent)));
    const steps = if (extent == .tran) count.times(habits.steps) else count;
    return .{ .steps = steps, .iterations = if (extent == .ac) .exactly(0) else steps.times(habits.iterations) };
}

// ---- tests ----

const testing = std.testing;

test "leastSteps walks ngspice's rule by hand" {
    // Oracle: dctran.c's rules worked by hand, to 10 s with a corner at 6 s, print step 1 s and
    // longest step 2 s. The first step is min(1, 10 / 100) / 10 / 10 = 0.001, repeated once, then
    // doubled: times 0.001 0.002 0.004 and so on to 2.048 are 12 steps, then 4.048 and the corner,
    // 14. It restarts at a tenth of min(2, 4) = 0.2: 6.2 6.6 7.4 9.0 and the end, 5 more.
    try testing.expectEqual(@as(u64, 19), leastSteps(.{ .end = 10, .print_step = 1, .step_max = 2, .corners = &.{ 6, 10 } }));
}

test "leastSteps is the count ngspice itself takes where nothing cuts a step" {
    // Oracle: ngspice 45.2's own record of `tran_chain_1k` (research/vs-ngspice/logs): 231 steps
    // after the point at zero, on 2 ns at a print step of 10 ps with the pulse train of 0.1 ns
    // delay, 50 ps edges, 0.45 ns high and a period of 1 ns; and of `ring_100`, 213, whose only
    // corners are its enable's edge at 50 and 70 ps.
    const pulse = [_]f64{ 0.1e-9, 0.15e-9, 0.6e-9, 0.65e-9, 1.1e-9, 1.15e-9, 1.6e-9, 1.65e-9, 2e-9 };
    try testing.expectEqual(@as(u64, 231), leastSteps(.{ .end = 2e-9, .print_step = 10e-12, .step_max = 10e-12, .corners = &pulse }));
    try testing.expectEqual(@as(u64, 213), leastSteps(.{ .end = 2e-9, .print_step = 10e-12, .step_max = 10e-12, .corners = &.{ 50e-12, 70e-12, 2e-9 } }));
}

test "leastSteps of a long run divides, and a fixed grid counts its steps" {
    // Oracle: by hand. The end at 1e6 s is the one corner and a step at most 1 s: from
    // min(1, 1e4) / 100 = 0.01 s seven doublings reach 1 s inside the first two seconds, so the
    // count is a million and at most ten more. Fixed: 10 s at 0.1 s is 100 steps.
    const long = leastSteps(.{ .end = 1e6, .print_step = 1, .step_max = 1, .corners = &.{1e6} });
    try testing.expect(long >= 1_000_000 and long <= 1_000_010);
    try testing.expectEqual(@as(u64, 100), leastSteps(.{ .end = 10, .print_step = 0.1, .step_max = 0.1, .corners = &.{10}, .adaptive = false }));
}

test of {
    // Oracle: hand arithmetic. A sweep of 64 points at 1, 2 and 5 iterations a point takes 64,
    // 128 and 320; its points do not stretch. A fixed 100-step transient at 1 to 1.5 times its
    // least and 2 to 3 iterations a step takes 100 to 150 steps and 200 to 450 iterations.
    const swept = of(.{ .dc = 64 }, .{ .steps = .{ .low = 1, .middle = 2, .high = 9 }, .iterations = .{ .low = 1, .middle = 2, .high = 5 }, .runs = 0 });
    try testing.expectEqual(Range.exactly(64), swept.steps);
    try testing.expectEqual(Range{ .low = 64, .middle = 128, .high = 320 }, swept.iterations);
    const span: Span = .{ .end = 10, .print_step = 0.1, .step_max = 0.1, .corners = &.{10}, .adaptive = false };
    const stepped = of(.{ .tran = span }, .{ .steps = .{ .low = 1, .middle = 1.25, .high = 1.5 }, .iterations = .{ .low = 2, .middle = 2.5, .high = 3 }, .runs = 4 });
    try testing.expectEqual(Range{ .low = 100, .middle = 125, .high = 150 }, stepped.steps);
    try testing.expectEqual(Range{ .low = 200, .middle = 312.5, .high = 450 }, stepped.iterations);
    // An AC sweep solves linear systems.
    try testing.expectEqual(Range.exactly(0), of(.{ .ac = 1001 }, .{ .steps = .exactly(1), .iterations = .exactly(3), .runs = 1 }).iterations);
}
