//! Events not known in advance, located on an accepted step's dense output.
//! A crossing function as a cubic in the step's normalised time
//! `theta` in [0, 1] in, its earliest sign change out; then the outcome of
//! the one device evaluation that checks the located point decides what the
//! step does. A check that passes cuts the step there, on its dense output;
//! one that fails rejects the step and retries it clipped to end at the
//! located time. There is no joint solve for the state and the crossing time.
//! Cites: build brief 4.7 (located as a root on the dense output, checked by
//! one device evaluation) and decision 6.12 (reject and land by clipping;
//! no joint solve); round 2 `RESEARCH-challengers-v2.md` B5 ("Events on the
//! dense output": 51 of 51 crossings found, no rejected step).
//!
//! Contents:
//! - `pub const Cubic = [4]f64`: `c[0] + c[1] theta + c[2] theta^2 + c[3] theta^3`.
//! - `pub fn earliest(cubic: Cubic) ?f64`: the first `theta` in (0, 1] at which the cubic changes sign.
//! - `pub const Decision = union(enum)`: what the step does after the check.
//! - `pub fn decide(crossing: ?f64, check_passed: bool) Decision`

const std = @import("std");
const assert = std.debug.assert;

/// A crossing function over one step, `c[0] + c[1] theta + c[2] theta^2 +
/// c[3] theta^3`, as the dense output gives it.
pub const Cubic = [4]f64;

/// What a step does once its crossings are located and checked.
pub const Decision = union(enum) {
    /// No crossing inside the step: it stands as accepted.
    none,
    /// The check at the located `theta` passed: the step ends there, at its
    /// dense output's value, and the event is recorded at that time.
    cut: f64,
    /// The check failed: reject the step and take it again, clipped to end
    /// at the located `theta`, so the solver lands on the event; one that was sent there already goes half of that (`integrate.clock`).
    reject_and_clip: f64,
};

/// The turning points of a cubic inside (0, 1), ascending: at most two.
const Turns = struct { points: [2]f64, count: u8 };

/// The smallest `theta` in (0, 1] at which `cubic` is zero or has the
/// opposite sign to its value at 0, to within one ulp of `theta`; null when
/// it is neither anywhere in the step. The cubic is split at its turning points into monotone pieces, and the
/// first piece whose ends differ in sign is bisected, so the earliest of
/// several crossings is found. Asserts finite coefficients and a nonzero
/// value at 0: a crossing at a step's start belongs to the step before.
pub fn earliest(cubic: Cubic) ?f64 {
    if (std.debug.runtime_safety) for (cubic) |coefficient| assert(std.math.isFinite(coefficient));
    assert(cubic[0] != 0);
    const turns = turningPoints(cubic);
    var start: f64 = 0;
    var ends: [3]f64 = undefined;
    @memcpy(ends[0..turns.count], turns.points[0..turns.count]);
    ends[turns.count] = 1;
    for (ends[0 .. turns.count + 1]) |end| {
        if (crosses(cubic, end)) return bisect(cubic, start, end);
        start = end;
    }
    return null;
}

/// The step's outcome after the check of the located crossing (decision
/// 6.12). Asserts a crossing in (0, 1] when there is one.
pub fn decide(crossing: ?f64, check_passed: bool) Decision {
    const theta = crossing orelse return .none;
    assert(theta > 0);
    assert(theta <= 1);
    return if (check_passed) .{ .cut = theta } else .{ .reject_and_clip = theta };
}

// ---- private ----

fn turningPoints(cubic: Cubic) Turns {
    // The derivative is a theta^2 + b theta + c.
    const a = 3 * cubic[3];
    const b = 2 * cubic[2];
    const c = cubic[1];
    var turns: Turns = .{ .points = undefined, .count = 0 };
    var roots: [2]f64 = .{ -1, -1 };
    if (a == 0) {
        if (b != 0) roots[0] = -c / b;
    } else {
        const discriminant = b * b - 4 * a * c;
        if (discriminant > 0) {
            // The stable form: no cancellation between b and the square root.
            const q = -0.5 * (b + std.math.copysign(@sqrt(discriminant), b));
            roots = .{ q / a, if (q != 0) c / q else -1 };
        }
    }
    if (roots[0] > roots[1]) std.mem.swap(f64, &roots[0], &roots[1]);
    for (roots) |root| {
        if (root > 0 and root < 1) {
            turns.points[turns.count] = root;
            turns.count += 1;
        }
    }
    assert(turns.count <= 2);
    if (turns.count == 2) assert(turns.points[0] <= turns.points[1]);
    return turns;
}

/// Whether the cubic at `theta` is zero or of the opposite sign to its value at 0.
fn crosses(cubic: Cubic, theta: f64) bool {
    const value = evaluate(cubic, theta);
    return value == 0 or std.math.signbit(value) != std.math.signbit(cubic[0]);
}

/// Halves [low, high] while it holds the crossing: `crosses` is false at
/// `low` and true at `high`. Returns `high` once no float lies between them.
fn bisect(cubic: Cubic, low_start: f64, high_start: f64) f64 {
    var low = low_start;
    var high = high_start;
    assert(!crosses(cubic, low));
    assert(crosses(cubic, high));
    // Each halving shrinks the bracket by 2; 1,100 halvings reach adjacent floats from any bracket in (0, 1].
    for (0..1_100) |_| {
        const middle = low + (high - low) / 2;
        if (middle <= low or middle >= high) return high;
        if (crosses(cubic, middle)) high = middle else low = middle;
    }
    unreachable;
}

/// Horner's form.
fn evaluate(cubic: Cubic, theta: f64) f64 {
    return cubic[0] + theta * (cubic[1] + theta * (cubic[2] + theta * cubic[3]));
}

// ---- tests ----

const testing = std.testing;

/// The cubic `scale (theta - r0)(theta - r1)(theta - r2)` in coefficient form.
fn fromRoots(scale: f64, r0: f64, r1: f64, r2: f64) Cubic {
    return .{
        -scale * r0 * r1 * r2,
        scale * (r0 * r1 + r0 * r2 + r1 * r2),
        -scale * (r0 + r1 + r2),
        scale,
    };
}

test "the earliest of several crossings is found, to within an ulp" {
    // Oracle: cubics built from their roots; the expected crossing is the smallest root in (0, 1].
    const cases = [_]struct { cubic: Cubic, expected: f64 }{
        .{ .cubic = fromRoots(1, 0.3, 2, -1), .expected = 0.3 },
        .{ .cubic = fromRoots(-4, 0.25, 0.5, 0.75), .expected = 0.25 },
        .{ .cubic = fromRoots(2, 0.9, 1.5, 3), .expected = 0.9 },
        // Two crossings and the same sign at both ends: only the split finds the first.
        .{ .cubic = fromRoots(1, 0.2, 0.6, 2), .expected = 0.2 },
        // Three crossings: a bisection of the whole step would find the last.
        .{ .cubic = fromRoots(1, 0.3, 0.45, 0.9), .expected = 0.3 },
        .{ .cubic = .{ 0.5, -1, 0, 0 }, .expected = 0.5 },
        .{ .cubic = .{ -0.25, 0, 1, 0 }, .expected = 0.5 },
    };
    for (cases) |case| {
        const found = earliest(case.cubic).?;
        try testing.expectApproxEqAbs(case.expected, found, 2 * std.math.floatEps(f64));
        // The crossing is located at or just after the root, never before it.
        try testing.expect(found >= case.expected - std.math.floatEps(f64));
    }
}

test "a cubic with no root in the step has no crossing" {
    // Oracle: (theta - 0.5)^2 + 0.1 has no real root; (theta - 1.2)(theta - 1.5)(theta + 1)
    // has none in [0, 1]; -(theta - 0.5)^2 - 1e-3 turns inside the step without reaching zero.
    try testing.expectEqual(@as(?f64, null), earliest(.{ 0.35, -1, 1, 0 }));
    try testing.expectEqual(@as(?f64, null), earliest(fromRoots(1, 1.2, 1.5, -1)));
    try testing.expectEqual(@as(?f64, null), earliest(.{ -0.251, 1, -1, 0 }));
}

test "a crossing at the step's end is found at 1" {
    // Oracle: theta - 1 is zero at 1 and negative before it.
    try testing.expectEqual(@as(?f64, 1), earliest(.{ -1, 1, 0, 0 }));
}

test "decision 6.12: a passed check cuts the step, a failed one rejects and clips it" {
    // Oracle: the decision as the brief states it, case by case.
    try testing.expectEqual(Decision.none, decide(null, true));
    try testing.expectEqual(Decision.none, decide(null, false));
    try testing.expectEqual(Decision{ .cut = 0.4 }, decide(0.4, true));
    try testing.expectEqual(Decision{ .reject_and_clip = 0.4 }, decide(0.4, false));
}

test "owner rule O-TI: an event has no joint solve for the state and the crossing time" {
    // Oracle: the owner's decision of 2026-12-20 (docs/DECISIONS.md, O-TI): the
    // only outcomes are none, cut and reject_and_clip. A fourth outcome, such as
    // solving for the state and the crossing time together, fails this test.
    const names = std.meta.fieldNames(Decision);
    try testing.expectEqual(@as(usize, 3), names.len);
    try testing.expectEqualStrings("none", names[0]);
    try testing.expectEqualStrings("cut", names[1]);
    try testing.expectEqualStrings("reject_and_clip", names[2]);
}
