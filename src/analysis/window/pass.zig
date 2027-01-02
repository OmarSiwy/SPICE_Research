//! The sweep's pass over one lane: what the steps before it changed in; its
//! own Newton update, handed on to the next, or the step published, out.
//! The sweep is exact, so the step at the front makes the Newton iteration
//! it would make alone, and is judged as `dctran.c` judges a step: by the
//! row test of its iteration, which no device limited and which is not the
//! step's first, then by the truncation bound of its devices' charges
//! against the three published points before it. A step behind it is judged
//! in the same pass once the one before it is published, where it stands on
//! the grid that one gives, bit for bit.
//! Cites: round 5 `window`, sections 3 and 4 (the test, the walking sweep);
//! ngspice `niiter.c`, `niconv.c`, `cktterr.c`, `dctran.c` through
//! `integrate` and `nonlinear.newton`.
//!
//! Contents:
//! - `pub fn pass(window: anytype, context: anytype, lane: anytype, round: u32) void`
//! - `pub fn balanced(window: anytype, context: anytype, lane: anytype, turn: *const Turn) bool`

const std = @import("std");
const assert = std.debug.assert;
const probe = @import("probe");
const assembly = @import("assembly");
const matrix = @import("matrix");
const nonlinear = @import("nonlinear");
const crossing = @import("crossing.zig");
const grade = @import("grade.zig");
const grid = @import("grid.zig");
const sweep = @import("sweep.zig");
const Turn = @import("lane.zig").Turn;
const linear = @import("linear");
const clock = @import("integrate").clock;
const companion = @import("integrate").companion;

/// The sweep's pass over one lane: its Newton update with what the
/// steps before it changed, handed on; or, for a step whose
/// predecessors are all published and that passes ngspice's test
/// against them, its publication.
pub fn pass(window: anytype, context: anytype, lane: anytype, round: u32) void {
    const site = context.site;
    const turn = lane.turnAt(round);
    turn.first = lane.step;
    turn.near = false;
    turn.lost = false;
    // Whether the step stands on the grid its published predecessor gives.
    var leads = turn.front;
    if (!turn.front) {
        const pred = window.waited(context, .swept, lane.step - 1, round);
        turn.first = pred.first;
        turn.heard = pred.heard;
        turn.past = .{ pred.point, pred.past[0], pred.past[1] };
        if (pred.published and turn.live and !turn.heard.ended) {
            const exact, const weights = clock.propose(window.track.lane, window.track.breakpoints, pred.after);
            leads = grid.same(exact, turn.attempt);
            if (leads) turn.attempt = exact;
            if (leads) turn.weights = weights;
        }
    } else if (window.out_of_memory.load(.acquire)) {
        turn.heard.ended = true;
    }
    if (turn.live and !turn.heard.ended) {
        const passed = update(window, context, lane, turn);
        lane.led += @intFromBool(leads);
        const settled = leads and judge(window, context, lane, turn, passed);
        if (!settled) handOn(context, lane, turn, passed);
    }
    lane.swept.raise(site.io, round);
}

/// Whether the currents balance at the lane's iterate, `lane.history` being what its past gives of the rows' rates. Asked of the
/// first step from given voltages (DECISIONS C12), for the devices are limited from those there and no solve made them, and of every
/// step beside volts at which Newton's test lets a junction pass on its way (T23), as `tran.zig` does.
pub fn balanced(window: anytype, context: anytype, lane: anytype, turn: *const Turn) bool {
    const n: usize = context.system.unknown_count;
    const residual = window.room[0..n];
    sweep.rightSide(context.pool, context.width, lane.planes.residual, turn.weights.current, lane.planes.charge, lane.history, residual);
    for (residual) |*sum| sum.* = -sum.*;
    return nonlinear.balance.stands(window.room[n..], context, .{ .lanes = 1, .x = turn.point.x, .planes = &lane.planes, .cells = lane.stage.padded(), .residual = residual }, 0);
}

// ---- private ----

/// Solves the lane's update into `lane.dx` and its next iterate into
/// the point's `updated`; returns how far it moved. A lane without a
/// factor, or whose update is no number, does not move.
fn update(window: anytype, context: anytype, lane: anytype, turn: *Turn) sweep.Moved {
    const site = context.site;
    const n: usize = context.system.unknown_count;
    const point = turn.point;
    const past = turn.past;
    const dx = lane.dx[0..n];
    const solved = probe.begin(site.io, site.ledger);
    companion.history(context.pool, context.width, turn.onPast(), .{ past[0].carried, past[1].carried, past[0].rate }, lane.history);
    sweep.rightSide(context.pool, context.width, lane.planes.residual, turn.weights.current, lane.planes.charge, lane.history, dx);
    var moved: sweep.Moved = .{ .within = false, .near = false, .finite = false };
    if (!lane.singular) {
        linear.solve(context.linear, &lane.numeric, dx, window.gpa, context.pool, context.width) catch {
            window.out_of_memory.store(true, .release);
            @memset(dx, std.math.nan(f64));
        };
        moved = sweep.advance(context.width, point.x[0..n], dx, window.floors, context.accuracy.reltol, point.updated[0..n]);
    }
    // After the test, which a step so long has failed.
    if (moved.finite and std.math.isFinite(window.stride)) for (context.system.voltage, point.x[0..n], dx, point.updated[0..n]) |is_voltage, x, *step, *onto| if (is_voltage) {
        step.* = @min(@max(step.*, -window.stride), window.stride);
        onto.* = x + step.*;
    };
    if (!moved.finite) {
        @memset(dx, 0);
        @memcpy(point.updated, point.x);
    }
    turn.near = moved.near;
    turn.lost = !moved.finite;
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, 1);
    return moved;
}

/// ngspice's verdict on a step every step before which is published:
/// nothing while Newton goes on; accepted, it is published; rejected
/// by its truncation bound, or by `itl4` iterations at the front
/// without converging, it is taken again. Says whether the step
/// converged, its values then settled for the steps after it.
fn judge(window: anytype, context: anytype, lane: anytype, turn: *Turn, moved: sweep.Moved) bool {
    const site = context.site;
    const passed = moved.within and !lane.limited[0] and lane.iterates >= 2;
    const begins = window.given and turn.attempt.accepted == 0;
    const converged = passed and (!(begins or nonlinear.balance.isLoose(context, turn.point.x, 0, 1)) or balanced(window, context, lane, turn));
    // A first step that passed and does not balance goes on: a shorter one would start from the same voltages.
    const limit = clock.iterations(turn.attempt.patient or (passed and begins), context.accuracy);
    if (!converged and !lane.singular and lane.led < limit) return false;
    // It began on guesses, and Newton wandered from there, or came to another solution than the published points lead to (TW15): once from those, as a step solved alone, before its
    // length is at fault or it is believed.
    turn.over = lane.iterates > lane.led and (!converged or sweep.leaps(context.width, turn.point.updated[0..window.floors.len], turn.past[0].updated[0..window.floors.len], turn.past[1].updated[0..window.floors.len]));
    if (turn.over) return false;
    const measured = probe.begin(site.io, site.ledger);
    var outcome: clock.Outcome = .{ .converged = converged, .bound = 0, .promoted = 0 };
    if (converged) {
        settle(window, context, lane, turn, moved);
        const bounds = grade.boundsOf(window, context, turn, .{ turn.point.device_rate, turn.past[0].device_rate });
        outcome.bound = bounds.bound;
        outcome.promoted = bounds.promoted;
        if (window.watch.sides.len > 0) outcome.event = crossing.locate(window, context, lane, turn);
    }
    turn.after, const result = clock.verdict(window.track.lane, window.track.breakpoints, turn.attempt, outcome);
    assert(result == .accepted or result == .rejected);
    turn.published = result == .accepted;
    turn.rejected = result == .rejected;
    probe.end(measured, site.io, site.ledger, site.worker, site.query, .step_control, 1);
    if (turn.published) publish(window, context, lane, turn, outcome);
    if (turn.after.status == .running) return converged;
    turn.heard.ended = true;
    window.end = turn.after;
    window.rounds = turn.round;
    return converged;
}

/// The values a converged step publishes: the point evaluated, as ngspice,
/// or the one after the last update, as every lane hands it on: `x + dx`,
/// the charges and the devices' own moved there along the last evaluation's
/// linear models, and the rates of the moved charges, never of the old
/// ones: a charge left behind is a current of `w C dx` in every later step
/// (DECISIONS TW10).
fn settle(window: anytype, context: anytype, lane: anytype, turn: *Turn, moved: sweep.Moved) void {
    const point = turn.point;
    assert(moved.finite);
    if (window.published == .linearised) {
        assert(window.lanes.len == 1);
        @memcpy(point.updated, point.x);
        @memcpy(point.carried, point.charge);
        companion.rate(context.pool, context.width, &.{turn.weights.current}, point.charge, lane.history, point.rate);
    } else {
        handOn(context, lane, turn, moved);
        assembly.moveCharges(context.circuit, context.layout, &lane.stage, lane.dx, context.pool, context.width);
        window.charges.read(context.circuit, &lane.stage, point.updated, point.device_charge, context.pool, context.width);
    }
    const past = turn.past;
    companion.history(context.pool, context.width, turn.onPast(), .{ past[0].device_charge, past[1].device_charge, past[0].device_rate }, lane.device_history);
    companion.rate(context.pool, context.width, &.{turn.weights.current}, point.device_charge, lane.device_history, point.device_rate);
}

/// Publishes an accepted step, whose values `settle` left: its point on
/// the waveform, in time order since the sweep is.
fn publish(window: anytype, context: anytype, lane: anytype, turn: *Turn, outcome: clock.Outcome) void {
    const site = context.site;
    const n: usize = context.system.unknown_count;
    const point = turn.point;
    const recorded = probe.begin(site.io, site.ledger);
    point.time = turn.after.time;
    if (outcome.event == .cut) crossing.cut(window, context, lane, turn, outcome.event.cut);
    // ponytail: a window goes on where a level turns without rest (SC22); no user's deck runs in one.
    _ = window.watch.settle(0, point.updated, point.time, window.track.lane.grid.step_max);
    turn.heard.settled = point;
    turn.heard.last_promoted = outcome.promoted;
    if (window.waveform.append(window.gpa, point.time, point.updated[0..n], 0, 1)) |has_room| {
        if (!has_room) turn.after.status = .failed;
    } else |_| window.out_of_memory.store(true, .release);
    if (!std.math.isNan(turn.after.event_time)) window.waveform.events.append(window.gpa, turn.after.event_time) catch window.out_of_memory.store(true, .release);
    window.last = point;
    lane.keep(turn.round);
    probe.end(recorded, site.io, site.ledger, site.worker, site.query, .output, (n + 1) * @sizeOf(f64));
}

/// Hands an unpublished lane's update on: its charges after it and their rate.
fn handOn(context: anytype, lane: anytype, turn: *Turn, moved: sweep.Moved) void {
    const site = context.site;
    const point = turn.point;
    const handed = probe.begin(site.io, site.ledger);
    if (moved.finite) matrix.apply(context.system.capacitance.pattern, lane.planes.capacitance, lane.dx[0..lane.moved.len], lane.moved, 1, context.pool, context.width) else @memset(lane.moved, 0);
    sweep.handOn(context.pool, context.width, point.charge, lane.moved, turn.weights.current, lane.history, point.carried, point.rate);
    probe.end(handed, site.io, site.ledger, site.worker, site.query, .converge, 1);
}
