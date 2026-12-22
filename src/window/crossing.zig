//! Watched crossings of a window: a step that converged at the front in;
//! whether a watched node crossed its level inside it, and what becomes of
//! the step, out. Looked for on no other step, since only the front's end
//! is known. The crossing is a root of the step's dense output; one device
//! evaluation there decides whether the step ends at it or is taken again
//! to land on it (decision 6.12). There is no joint solve for the state and
//! the crossing time (O-TI). The steps behind a moved end stand on another
//! grid from then on and move, as after any step.
//! Cites: build brief 4.7 and decision 6.12; docs/DECISIONS.md O-TI and TW6;
//! `analysis/tran.zig` (`locate`, `residualAt`, `cutAt`), whose bits a
//! window of one lane has.
//!
//! Contents:
//! - `pub fn locate(window: anytype, context: anytype, lane: anytype, turn: *Turn) events.locate.Decision`
//! - `pub fn cut(window: anytype, context: anytype, lane: anytype, turn: *Turn, theta: f64) void`

const std = @import("std");
const assert = std.debug.assert;
const events = @import("events");
const probe = @import("probe");
const solver = @import("solver");
const assembly = @import("assembly");
const Turn = @import("lane.zig").Turn;
const companion = solver.integrate.companion;
const dense_output = solver.integrate.dense_output;

/// The unknowns' rates at `turn`'s converged end, then the earliest watched
/// crossing inside its step, checked. With one found, the lane's scratch
/// holds the interpolated point (`updated`), its slope (`moved`), the
/// charges there (`history`) and their rate `C x'` (`dx`), which `cut`
/// reads, and the lane's own evaluation is spent. Asserts a watched window.
pub fn locate(window: anytype, context: anytype, lane: anytype, turn: *Turn) events.locate.Decision {
    assert(window.watch.sides.len > 0);
    const T = @TypeOf(window.*).Technique;
    const site = context.site;
    const n: usize = context.system.unknown_count;
    const point = turn.point;
    const past = turn.past;
    const attempt = turn.attempt;
    const located = probe.begin(site.io);
    companion.history(context.pool, context.width, turn.onPast(), .{ past[0].x[0..n], past[1].x[0..n], past[0].slope, past[0].x[0..n] }, lane.moved);
    companion.rate(context.pool, context.width, &.{turn.weights.current}, point.x[0..n], lane.moved, point.slope);
    const step = [1]f64{attempt.step};
    const ends: dense_output.Ends = .{ .x_old = past[0].x[0..n], .x_new = point.x[0..n], .rate_old = past[0].slope, .rate_new = point.slope, .step = &step };
    const aimed = attempt.target == attempt.aimed;
    const found = if (aimed) null else window.watch.earliest(ends, 0, window.track.lane.grid.merge / attempt.step);
    probe.end(located, site.io, site.ledger, site.worker, site.query, .events, @intFromBool(found != null));
    const theta = found orelse return .none;

    const at = point.updated;
    dense_output.interpolate(ends, &.{theta}, at[0..n], lane.moved);
    lane.sourcesAt(context, attempt.time + theta * attempt.step);
    T.stampSources(context.system, &lane.planes, lane.base, lane.volts);
    assembly.linearize(.iteration, context.circuit, context.layout, &lane.stage, at, context.pool, context.width, site);
    T.assemble(context.system, lane.stage, &lane.planes, at[0..n], context.pool, context.width, site);
    T.capacitance(context.system, lane.stage, &lane.planes, context.pool, context.width);
    solver.linear.apply(context.system.capacitance.pattern, lane.planes.capacitance, lane.moved, lane.dx, 1, context.pool, context.width);
    T.deviceCharges(context.system, lane.stage, &lane.planes, context.pool, context.width);
    T.charges(context.system, &lane.planes, at[0..n], lane.history, context.pool, context.width);
    return events.locate.decide(theta, solver.integrate.watch.passes(lane.planes.residual, lane.dx, context.system.voltage, context.accuracy, 0));
}

/// Makes the crossing `locate` found at `theta` the end of `turn`'s step:
/// the unknowns, their slopes, the charges and their rate there; the
/// devices' charges with the secant's rate, as the order-1 step that
/// follows an event begins from (`assembly.StepCharges.cut`).
pub fn cut(window: anytype, context: anytype, lane: anytype, turn: *Turn, theta: f64) void {
    assert(theta > 0);
    assert(theta <= 1);
    // Lanes entering behind it in this round start from the iterate `x`.
    for (turn.step + 1..turn.first + window.lanes.len) |step| _ = window.waited(context, .ready, step, turn.round);
    const point = turn.point;
    @memcpy(point.x, point.updated);
    @memcpy(point.slope, lane.moved);
    @memcpy(point.charge, lane.history);
    @memcpy(point.rate, lane.dx);
    window.charges.read(context.circuit, lane.stage, point.x, point.device_charge, context.pool, context.width);
    const duration = theta * turn.attempt.step;
    for (point.device_rate, point.device_charge, turn.past[0].device_charge) |*rate, new, old| rate.* = (new - old) / duration;
}
