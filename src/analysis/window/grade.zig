//! The grid of a lane's next round: the bounds its present iterate gives
//! and the grid of the step before it in; whether it stays, moves, starts
//! over or falls past the end, and where the step after it starts, out.
//! ngspice's rule, run ahead (`grid.zig`).
//! Cites: round 5 `window`, section 2 ("How the grid is guessed"), `win.cpp`.
//!
//! Contents:
//! - `pub fn grade(window: anytype, context: anytype, lane: anytype, round: u32) void`
//! - `pub fn boundsOf(window: anytype, context: anytype, turn: *const Turn, rates: ?[2][]const f64) grid.Bounds`
//! - `pub fn regrid(track: grid.Track, turn: *Turn, pred: ?*const Turn) void`

const std = @import("std");
const assert = std.debug.assert;
const probe = @import("probe");
const grid = @import("grid.zig");
const Turn = @import("lane.zig").Turn;
const clock = @import("integrate").clock;
const policy = @import("integrate").policy;

/// The grid of a lane's next round, from its own bounds and the
/// grid of the step before it. Lanes grade in step order, each after
/// the parallel part, its bounds.
pub fn grade(window: anytype, context: anytype, lane: anytype, round: u32) void {
    const site = context.site;
    const turn = lane.turnAt(round);
    const track = window.track;
    if (!turn.heard.ended and turn.published) {
        turn.onward = turn.after;
    } else if (!turn.heard.ended) {
        const graded = probe.begin(site.io, site.ledger);
        const bounds: ?grid.Bounds = if (turn.live and !turn.rejected) boundsOf(window, context, turn, null) else null;
        probe.end(graded, site.io, site.ledger, site.worker, site.query, .step_control, 1);
        const pred: ?*const Turn = if (turn.front) null else window.waited(context, .graded, lane.step - 1, round);
        turn.move = .keep;
        turn.next = turn.attempt;
        turn.next_weights = turn.weights;
        turn.changed = false;
        regrid(window.track, turn, pred);
        // Newton cannot go on from a point that gives no number.
        if (turn.move == .keep and (turn.over or turn.lost and !turn.front)) turn.move = .enter;
        // Nor from a guess off given volts, where it may have come to a point that is none: once the first step stands those behind it begin again from that.
        if (window.given and turn.first == 1 and turn.heard.settled != &window.origin_point and turn.move != .idle) turn.move = .enter;
        turn.onward = if (turn.move == .idle) turn.next else grid.forecast(track, turn.next, if (turn.move == .keep) bounds else null, turn.heard.last_promoted);
    }
    lane.graded.raise(site.io, round);
    if (turn.step + 1 == turn.first + window.lanes.len) window.finished.raise(site.io, round);
    if (turn.published) lane.step += window.lanes.len;
}

/// The truncation bounds of `turn`'s attempt from its devices'
/// charges, with the rates given or, null, their differences.
pub fn boundsOf(window: anytype, context: anytype, turn: *const Turn, rates: ?[2][]const f64) grid.Bounds {
    const attempt = turn.attempt;
    const history: policy.History = .{
        .charges = &.{ turn.point.device_charge, turn.past[0].device_charge, turn.past[1].device_charge, turn.past[2].device_charge },
        .rates = if (rates) |*known| known else null,
        .steps = .{ &.{attempt.step}, &.{attempt.taken}, &.{attempt.taken_before} },
        .lane_count = 1,
    };
    const method = window.track.lane.method;
    var bound: [1]f64 = undefined;
    policy.bounds(method, &.{attempt.order}, history, context.accuracy, &bound, context.pool, context.width);
    var promoted = bound;
    if (attempt.order == 1) policy.bounds(method, &.{2}, history, context.accuracy, &promoted, context.pool, context.width);
    return .{ .bound = bound[0], .promoted = promoted[0] };
}

/// Where `turn`'s lane stands next, now that the step before it,
/// `pred` (null at the front), knows its own place: on the same
/// attempt, on another, or past the end. Leaves the front as it is
/// unless its attempt was rejected.
pub fn regrid(track: grid.Track, turn: *Turn, pred: ?*const Turn) void {
    if (pred == null and !turn.rejected) return;
    const from = if (turn.rejected) turn.after else pred.?.onward;
    if (from.status != .running) {
        turn.move = .idle;
        turn.next = from;
        turn.changed = true;
        return;
    }
    const now, const weights = clock.propose(track.lane, track.breakpoints, from);
    turn.move = .enter;
    if (turn.live and !turn.rejected) {
        const before = pred.?;
        // A guess stands until its predecessor moves, or is close enough to its answer to say otherwise.
        const guessed = !before.published and !before.changed;
        const stands = if (guessed) !before.near or !grid.drifted(turn.attempt, now) else grid.same(now, turn.attempt);
        turn.move = if (stands) .keep else .follow;
        if (stands and guessed) {
            // The same step may yet have another clock behind it: a step cut to land on a
            // corner ends there whatever length was asked, which is what follows the corner.
            if (grid.same(now, turn.attempt)) turn.next = now;
            return;
        }
        turn.changed = !stands or before.changed;
    } else turn.changed = true;
    turn.next = now;
    turn.next_weights = weights;
}
