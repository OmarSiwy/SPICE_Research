//! Guessing the grid ahead of the front: a step under iteration and the
//! truncation bounds its present iterate gives in; where the next step
//! would start, whether this one will be rejected, and whether a guess still
//! stands, out. Every rule is ngspice's own, run ahead on a copy of the
//! clock's state (`integrate.clock`); a guess only decides where a lane
//! iterates. The front accepts a step on the grid the published step before
//! it gives and no other (round 5 `window`: keeping a guessed step because
//! it passes its own test costs 431 mV where ngspice has 46).
//! Cites: round 5 `window`, section 2 ("How the grid is guessed"),
//! `win.cpp` (`forecast`, the regrid after a sweep).
//!
//! Contents:
//! - `pub const Track = struct`: the run every step of a window belongs to.
//! - `pub const Bounds = struct`: the truncation bounds an iterate gives its step.
//! - `pub fn forecast(track: Track, attempt: State, bounds: ?Bounds, last_promoted: f64) State`
//! - `pub fn shortened(track: Track, attempt: State, bounds: Bounds) ?State`
//! - `pub fn same(a: State, b: State) bool`, `pub fn drifted(attempt: State, now: State) bool`

const std = @import("std");
const assert = std.debug.assert;
const integrate = @import("solver").integrate;
const clock = integrate.clock;
const State = clock.State;

/// The run every step of a window belongs to: what it is asked for and its
/// breakpoints, the end last. The caller owns the breakpoints.
pub const Track = struct { lane: clock.Lane, breakpoints: []const f64 };

/// The truncation bounds an iterate gives its step (`policy.bounds`): at
/// the step's order, and at order 2 (the same one for a step of order 2).
pub const Bounds = struct { bound: f64, promoted: f64 };

/// The share of a step ngspice's verdict must leave it to stand.
const accepted_share = 0.9;
/// A forecast never rejects: a bound that would is read as just enough.
const forecast_share = 0.91;
/// A step expected to be rejected is not cut below this share at once.
const cut_share = 0.1;
/// A cut that leaves a step this long is not worth moving a lane for.
const cut_worth = 0.95;
/// How far, relative to a step, its forecast may move before its lane does.
const drift = 1e-3;

/// The state the next step starts from, were `attempt` accepted with the
/// bounds its iterate gives now. Without `bounds` (a lane not evaluated on
/// this grid yet) the step repeats, or grows as the last accepted one's
/// order-2 bound `last_promoted` allows.
/// Asserts an attempt that runs.
pub fn forecast(track: Track, attempt: State, bounds: ?Bounds, last_promoted: f64) State {
    assert(attempt.status == .running);
    const step = attempt.step;
    const given = bounds orelse Bounds{ .bound = @max(last_promoted, step), .promoted = @max(last_promoted, step) };
    // `@max` drops a NaN bound: the step repeats.
    const bound = @max(given.bound, forecast_share * step);
    var next, const result = clock.verdict(track.lane, track.breakpoints, attempt, .{ .converged = true, .bound = bound, .promoted = given.promoted });
    assert(result == .accepted);
    next.proposed = @max(next.proposed, 2 * track.lane.grid.step_min);
    return next;
}

/// The shorter attempt `attempt` should make way for, when ngspice's
/// verdict on its present bounds would reject it, or null: the rejection
/// foreseen before it reaches the front.
pub fn shortened(track: Track, attempt: State, bounds: Bounds) ?State {
    assert(attempt.status == .running);
    const step = attempt.step;
    // The first step stands untested (`policy.judge`).
    if (attempt.accepted == 0) return null;
    if (!(@min(2 * step, bounds.bound) <= accepted_share * step)) return null;
    var base = attempt;
    base.proposed = @max(bounds.bound, cut_share * step);
    const cut, _ = clock.propose(track.lane, track.breakpoints, base);
    return if (cut.step < cut_worth * step) cut else null;
}

/// Whether two attempts are one step: the same end, length and order after
/// steps of the same lengths, bit for bit.
pub fn same(a: State, b: State) bool {
    return a.target == b.target and a.step == b.step and a.order == b.order and a.taken == b.taken and a.taken_before == b.taken_before;
}

/// Whether `attempt`'s length has drifted from the one its forecast gives
/// now, `now`, by more than a lane stays put for.
pub fn drifted(attempt: State, now: State) bool {
    assert(attempt.step > 0);
    return @abs(now.step - attempt.step) > drift * attempt.step;
}

// ---- tests ----

const testing = std.testing;

/// A run to 10 s with an edge at 4 s, printed every second, steps of at most 2 s.
const test_track: Track = .{
    .lane = .{ .end = 10, .print_step = 1, .grid = .of(2), .kind = .ngspice, .method = .trapezoid },
    .breakpoints = &.{ 4, 10 },
};

/// The attempt of a step of 0.5 s from 1 s at order 2, after one as long.
fn halfSecond() State {
    var state: State = .init(test_track.lane, 4);
    state.time = 1;
    state.accepted = 5;
    state.order = 2;
    state.taken = 0.5;
    state.taken_before = 0.5;
    state.proposed = 0.5;
    const attempt, _ = clock.propose(test_track.lane, test_track.breakpoints, state);
    return attempt;
}

test forecast {
    // Oracle: dctran.c's rules by hand. A bound of 0.8 s lets the next step be 0.8 s; one
    // under 0.9 of the step would reject it, so the forecast takes 0.91 of it; none repeats it
    // or takes the last bound, at most twice the step.
    const attempt = halfSecond();
    const longer = forecast(test_track, attempt, .{ .bound = 0.8, .promoted = 0.8 }, 0);
    try testing.expectEqual(@as(f64, 1.5), longer.time);
    try testing.expectEqual(@as(f64, 0.8), longer.proposed);
    try testing.expectApproxEqRel(@as(f64, 0.455), forecast(test_track, attempt, .{ .bound = 0.1, .promoted = 0.1 }, 0).proposed, 1e-15);
    try testing.expectApproxEqRel(@as(f64, 0.455), forecast(test_track, attempt, .{ .bound = std.math.nan(f64), .promoted = 0 }, 0).proposed, 1e-15);
    try testing.expectEqual(@as(f64, 0.5), forecast(test_track, attempt, null, 0.3).proposed);
    try testing.expectEqual(@as(f64, 0.7), forecast(test_track, attempt, null, 0.7).proposed);
    try testing.expectEqual(@as(f64, 1), forecast(test_track, attempt, null, std.math.inf(f64)).proposed);
}

test shortened {
    // Oracle: ngspice's verdict (`policy.judge`) by hand: 0.45 s of 0.5 is rejected, more
    // stands. The cut goes to the bound, not under a tenth; the first step is never tested.
    var attempt = halfSecond();
    try testing.expectEqual(@as(?State, null), shortened(test_track, attempt, .{ .bound = 0.46, .promoted = 0.46 }));
    try testing.expectEqual(@as(f64, 1.25), shortened(test_track, attempt, .{ .bound = 0.25, .promoted = 0.25 }).?.target);
    try testing.expectApproxEqRel(@as(f64, 0.05), shortened(test_track, attempt, .{ .bound = 1e-6, .promoted = 1e-6 }).?.step, 1e-14);
    attempt.accepted = 0;
    try testing.expectEqual(@as(?State, null), shortened(test_track, attempt, .{ .bound = 0.25, .promoted = 0.25 }));
}

test same {
    // Oracle: the definitions. A step moved by one unit in the last place is another step,
    // and has not drifted; one a hundredth longer has.
    const attempt = halfSecond();
    var moved = attempt;
    try testing.expect(same(attempt, moved));
    moved.step = std.math.nextAfter(f64, moved.step, 1);
    try testing.expect(!same(attempt, moved));
    try testing.expect(!drifted(attempt, moved));
    moved.step *= 1.01;
    try testing.expect(drifted(attempt, moved));
}
