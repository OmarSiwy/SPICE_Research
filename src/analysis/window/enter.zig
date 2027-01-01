//! The start of a lane's round: the step it holds, the grid it stands on
//! and the iterate it is evaluated at, from what the last sweep left. A lane
//! goes on from its own Newton update, follows the window's trajectory to
//! its new time, or enters on the line through the two points before it,
//! where ngspice starts a step. A guess ahead of the front is held near the
//! range of the sources, an iterate never.
//! Cites: round 5 `window` (REPORT.md section 1, iterates are not clipped; section 2, how a
//! step is filled in; `win.cpp`); ngspice `dctran.c` (MODEINITPRED).
//!
//! Contents:
//! - `pub fn ready(window: anytype, context: anytype, lane: anytype, round: u32) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const probe = @import("probe");
const assembly = @import("assembly");
const clock = @import("integrate").clock;
const grid = @import("grid.zig");
const sweep = @import("sweep.zig");
const lanes = @import("lane.zig");
const Turn = lanes.Turn;
const rounds_kept = lanes.rounds_kept;

/// The end of round `round` for `lane` and the start of its next: the step
/// it holds then, on which grid, and the iterate to evaluate; then its
/// `ready` flag. A lane whose step was published takes the first step no
/// lane holds. Waits for the steps it starts from.
pub fn ready(window: anytype, context: anytype, lane: anytype, round: u32) void {
    const site = context.site;
    const next_round = round + 1;
    // The planes of the next round were last written `rounds_kept` rounds before it.
    if (next_round > rounds_kept) window.wait(context, &window.finished, next_round + 1 - rounds_kept);
    const joins = round == 0 or lane.turnAt(round).published;
    const next = lane.turnAt(next_round);
    // The turn of the step before, where the iterate or the grid comes from it.
    var before: ?*const Turn = null;
    if (!joins) {
        const turn = lane.turnAt(round);
        assert(turn.step == lane.step);
        next.* = turn.*;
        next.attempt = turn.next;
        next.weights = turn.next_weights;
        next.live = turn.move != .idle;
        next.known = turn.heard;
        next.successor = turn.onward;
        if (!turn.front) next.front = window.turnOf(lane.step - 1, round).published;
        if (!turn.heard.ended and turn.move == .enter and !next.front) before = window.waited(context, .ready, lane.step - 1, next_round);
    } else {
        // Step 0 leads round 0, so step 1 is the first after a round's last too.
        const led = if (round == 0) lane.step == 1 else lane.turnAt(round).front;
        next.* = undefined;
        const pred = if (led) window.waited(context, .graded, lane.step - 1, round) else window.waited(context, .ready, lane.step - 1, next_round);
        next.known = if (led) pred.heard else pred.known;
        next.front = led and pred.published;
        next.move = .enter;
        before = pred;
        if (next.front) {
            next.past = .{ pred.point, pred.past[0], pred.past[1] };
            next.successor = pred.after;
        } else if (!next.known.ended) {
            if (led) before = window.waited(context, .ready, lane.step - 1, next_round);
            next.successor = before.?.successor;
        }
    }
    next.round = next_round;
    next.step = lane.step;
    next.point = lane.points[next_round % rounds_kept];
    next.published = false;
    next.rejected = false;
    next.over = false;
    next.changed = false;
    next.heard = next.known;
    if (!next.known.ended) {
        const controlled = probe.begin(site.io, site.ledger);
        if (joins) {
            // The step's start is `successor` as the step before left it; what follows it is a guess.
            const from = next.successor;
            next.live = from.status == .running;
            if (next.live) {
                next.attempt, next.weights = clock.propose(window.track.lane, window.track.breakpoints, from);
                next.successor = grid.forecast(window.track, next.attempt, null, next.known.last_promoted);
            }
        }
        if (next.live) place(window, context, lane, round, next, before);
        probe.end(controlled, site.io, site.ledger, site.worker, site.query, .step_control, 1);
    }
    lane.ready.raise(site.io, next_round);
}

// ---- private ----

/// The iterate `next` is evaluated at: the lane's own update, the
/// window's trajectory at its new time, or the line through the two
/// points before it, where `before` is the turn of the step before
/// it unless that is published.
fn place(window: anytype, context: anytype, lane: anytype, round: u32, next: *Turn, before: ?*const Turn) void {
    const n: usize = context.system.unknown_count;
    const x = next.point.x;
    switch (next.move) {
        .keep => @memcpy(x, lane.turnAt(round).point.updated),
        .follow => {
            follow(window, context, lane.step, round, next.attempt.target, x[0..n]);
            lane.moves += 1;
        },
        .enter => {
            const last = if (next.front) next.past[0].updated else before.?.point.x;
            const second = if (next.front) next.past[1].updated else if (before.?.front) before.?.past[0].updated else window.waited(context, .ready, lane.step - 2, next.round).point.x;
            // The line from given volts to the first point that stands is their fall, in picoseconds: carried on over every step ahead it led a memory cell into its other state.
            const falls = window.given and !next.front and round > 0 and lane.turnAt(round).first == 1;
            sweep.extrapolate(context.pool, context.width, last[0..n], second[0..n], if (falls) 0 else next.weights.predict, x[0..n]);
            // Limited against the step before it, as a step solved alone is: a corner between
            // the last published point and here would limit every step past it.
            assembly.seedLimits(context.circuit, context.layout, &lane.stage, last, context.pool);
            // A first step from given voltages that begins anew has its devices come up from zero volts, as in the loop (`tran.zig`, `attempt`).
            if (window.given and next.attempt.patient and next.attempt.accepted == 0) assembly.zeroLimits(&lane.stage, 0);
            lane.iterates = 0;
            lane.led = 0;
        },
        .idle => unreachable,
    }
    if (next.move == .keep) {
        // An iterate may pass the band, but where nothing limits a device by no more than twice what a node moves at once.
        const past = 2 * window.stride;
        if (!next.front and std.math.isFinite(past)) hold(context.system.voltage, .{ window.band[0] - past, window.band[1] + past }, next.known.settled.updated[0..n], x[0..n]);
        return;
    }
    lane.sourcesAt(context, next.attempt.target);
    // A step far ahead starts across edges it has not seen: its sources are known.
    if (window.lanes.len > 1) knownNodes(context.circuit, lane.volts, x);
    if (!next.front) hold(context.system.voltage, window.band, next.known.settled.updated[0..n], x[0..n]);
}

/// The window's trajectory in round `round` at `time`, for step
/// `step`: every step's point or update, as its sweep left it.
fn follow(window: anytype, context: anytype, step: u64, round: u32, time: f64, out: []f64) void {
    const first = window.turnOf(step, round).first;
    const front = window.waited(context, .swept, first, round);
    var trajectory: sweep.Trajectory = .{};
    var back: usize = lanes.past_points;
    while (back > 0) : (back -= 1) trajectory.append(front.past[back - 1].time, front.past[back - 1].updated[0..out.len]);
    // The cubic wants two points at or past `time`.
    var later: u32 = 0;
    for (first..first + window.lanes.len) |other| {
        if (later == 2) break;
        const turn = window.waited(context, .swept, other, round);
        if (!turn.live) break;
        trajectory.append(turn.attempt.target, turn.point.updated[0..out.len]);
        later += @intFromBool(turn.attempt.target >= time);
    }
    trajectory.through(time, out);
}

/// Holds the voltages of a guess to `band`, widened to where the last
/// published point `settled` has them: a line through two steps under
/// iteration can run volts away, from where Newton takes rounds to come
/// back. Where every device limits itself only the start of an iteration is held, never an iterate: a node
/// between two stacked transistors truly passes the rails.
fn hold(is_voltage: []const bool, band: [2]f64, settled: []const f64, x: []f64) void {
    assert(band[0] <= band[1]);
    assert(settled.len == x.len);
    for (is_voltage, settled, x) |voltage, at, *guess| {
        if (voltage) guess.* = @min(@max(guess.*, @min(band[0], at)), @max(band[1], at));
    }
}

/// Puts the nodes a source ties to ground at that source's value.
fn knownNodes(circuit: *const core.circuit.Circuit, volts: []const f64, x: []f64) void {
    const ground = core.circuit.ground;
    for (circuit.voltage_sources.plus, circuit.voltage_sources.minus, volts) |plus, minus, value| {
        if (minus == ground and plus != ground) x[plus.index()] = value;
        if (plus == ground and minus != ground) x[minus.index()] = -value;
    }
}
