//! Events known in advance: a source's edges, a digital block's next
//! breakpoint. The current time, a proposed step, the partition's step
//! bound and its breakpoints in; the step that lands on the next breakpoint
//! out. A step that would pass a breakpoint is clipped to end on it, so
//! finding one costs no rejection.
//! Cites: build brief 4.7 ("an event known in advance is landed by clipping
//! the step"); ngspice `dctran.c` (a step that would pass a breakpoint is
//! cut to land on it, and a breakpoint closer than `delmin` counts as
//! reached) through the `spice-engine` skill's NUMERICS.md, "Breakpoints".
//!
//! Contents:
//! - `pub const Clip = struct`: the step to take and whether it ends on a breakpoint.
//! - `pub fn clip(now: f64, proposed: f64, step_max: f64, breakpoints: []const f64, resolution: f64) Clip`

const std = @import("std");
const assert = std.debug.assert;

/// The step a policy takes from `now`.
pub const Clip = struct {
    /// Seconds to step; at most the proposed step and the partition's bound.
    step: f64,
    /// Whether the step ends on a breakpoint, which drops the integrator to
    /// its first order for the next step.
    lands: bool,
};

/// Clips `proposed` to the partition's `step_max`, then to end on the first
/// breakpoint after `now`. A breakpoint within `resolution` of `now` counts
/// as reached, and a step that ends within `resolution` before one is
/// stretched to land on it, so no step shorter than `resolution` is left
/// over. Asserts a positive step and bound, a non-negative resolution, and
/// `breakpoints` ascending around the one found.
pub fn clip(now: f64, proposed: f64, step_max: f64, breakpoints: []const f64, resolution: f64) Clip {
    assert(proposed > 0);
    assert(step_max > 0);
    assert(resolution >= 0);
    const bounded = @min(proposed, step_max);
    const next = std.sort.partitionPoint(f64, breakpoints, now + resolution, reachedBy);
    if (next == breakpoints.len) return .{ .step = bounded, .lands = false };
    if (next > 0) assert(breakpoints[next - 1] <= breakpoints[next]);
    const gap = breakpoints[next] - now;
    assert(gap > resolution);
    if (bounded < gap - resolution) return .{ .step = bounded, .lands = false };
    return .{ .step = gap, .lands = true };
}

// ---- private ----

/// Whether `breakpoint` is at or before `time`, so already reached.
fn reachedBy(time: f64, breakpoint: f64) bool {
    return breakpoint <= time;
}

// ---- tests ----

const testing = std.testing;

test "a step that would pass a breakpoint is clipped to end on it" {
    // Oracle: hand arithmetic on a grid of edges at 1, 2 and 3 seconds.
    const edges = [_]f64{ 1, 2, 3 };
    try testing.expectEqual(Clip{ .step = 0.5, .lands = false }, clip(0, 0.5, 10, &edges, 1e-9));
    try testing.expectEqual(Clip{ .step = 1, .lands = true }, clip(0, 1.5, 10, &edges, 1e-9));
    try testing.expectEqual(Clip{ .step = 0.75, .lands = true }, clip(1.25, 5, 10, &edges, 1e-9));
    try testing.expectEqual(Clip{ .step = 4, .lands = false }, clip(3, 4, 10, &edges, 1e-9));
}

test "the partition's bound clips before the breakpoint does" {
    // Oracle: hand arithmetic; the bound 0.25 is shorter than the gap to the edge at 1.
    const edges = [_]f64{1};
    try testing.expectEqual(Clip{ .step = 0.25, .lands = false }, clip(0, 0.9, 0.25, &edges, 1e-9));
    try testing.expectEqual(Clip{ .step = 0.25, .lands = true }, clip(0.75, 0.9, 0.5, &edges, 1e-9));
}

test "a breakpoint within the resolution counts as reached, and none is left a sliver short" {
    // Oracle: hand arithmetic with a resolution of 1e-3 around an edge at 1.
    const edges = [_]f64{ 1, 2 };
    // At 0.9995 the edge at 1 is reached; the next is 2.
    try testing.expectEqual(Clip{ .step = 0.5, .lands = false }, clip(0.9995, 0.5, 10, &edges, 1e-3));
    // A step ending 5e-4 before the edge is stretched to land on it.
    const stretched = clip(0.5, 0.4995, 10, &edges, 1e-3);
    try testing.expect(stretched.lands);
    try testing.expectEqual(@as(f64, 0.5), stretched.step);
}
