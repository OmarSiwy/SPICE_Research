//! What the host decides between two rounds of a card, by the window's own
//! rules: the sums a round left in; which steps are published, what grid the
//! others stand on and where each one's next iterate comes from, out, as
//! weights of the slots (`loop.zig`).
//! Cites: `../pass.zig` (the verdict), `../grade.zig` (the grid),
//! `../enter.zig` (the guesses), which decide so for a window on the host.
//!
//! Contents:
//! - `pub const Step = struct`, `pub const Kept = struct`: a step of the window, and a published one still read.
//! - `pub fn judge(loop: anytype) !?clock.State`
//! - `pub fn join(loop: anytype, from: clock.State) void`

const std = @import("std");
const abi = @import("model_abi");
const clock = @import("integrate").clock;
const grid = @import("../grid.zig");
const grading = @import("../grade.zig");
const sweep = @import("../sweep.zig");
const Turn = @import("../lane.zig").Turn;
const layout = @import("view.zig");
const lanes_max = layout.lanes_max;
const slots_max = layout.slots_max;

/// One step in the window.
pub const Step = struct {
    turn: Turn,
    slot: u32,
    seed: u32,
    iterates: u32,
    led: u32,
    /// Whether its next iterate moves, and its weights on the slots.
    moves: bool,
    weights: [slots_max]f64,
};

/// A published step still read.
pub const Kept = struct { time: f64, slot: u32 };

/// Tolerances from its answer at which a step's bounds are trusted (`sweep.zig`).
const near_tolerances = 30;
/// The slot under every other in `loop.free`, which holds two more than a window takes: until a step stands nobody has written it, and every node is at 0 V there.
const untaken = 1;

/// ngspice's verdict on the steps in front (`pass.zig`), the grid ahead of them (`grade.zig`) and where
/// every step goes next (`enter.zig`). The clock's last state once the run ended.
pub fn judge(loop: anytype) !?clock.State {
    const view = &loop.view;
    const track = loop.window.track;
    const accuracy = loop.window.context.accuracy;
    const steps = loop.steps[0..loop.count];
    // The window as this round had it, for the steps that follow its trajectory.
    var path: [3 + lanes_max]Kept = undefined;
    for (0..3) |back| path[back] = loop.past[2 - back];
    // Whether the first step from given volts is in front, and with it guesses off those volts alone.
    const first = loop.window.given and steps[0].turn.attempt.accepted == 0;
    loop.falls = first;
    loop.published = 0;
    for (steps, 0..) |*step, k| {
        const turn = &step.turn;
        var leads = k == 0;
        turn.published = false;
        turn.rejected = false;
        turn.over = false;
        if (k > 0 and steps[k - 1].turn.published) {
            const exact, const weights = clock.propose(track.lane, track.breakpoints, steps[k - 1].turn.after);
            leads = grid.same(exact, turn.attempt);
            if (leads) turn.attempt = exact;
            if (leads) turn.weights = weights;
        }
        path[3 + k] = .{ .time = turn.attempt.target, .slot = step.slot };
        loop.totals.iterations += 1;
        step.iterates += 1;
        step.led += @intFromBool(leads);
        const worst = @max(loop.round.worst[k], loop.branches(step.slot, k));
        turn.near = worst <= near_tolerances;
        turn.lost = !std.math.isFinite(worst);
        if (!leads) continue;
        const passed = worst <= 1 and loop.round.limited[k] == 0 and step.iterates >= 2;
        const begins = first and k == 0;
        const converged = passed and (!(first or loop.round.loose[k] != 0) or try loop.balances(step, k));
        const limit = clock.iterations(turn.attempt.patient or (passed and begins), accuracy);
        if (!converged and !turn.lost and step.led < limit) continue;
        turn.over = !converged and step.iterates > step.led;
        if (turn.over) continue;
        const bounds = boundsOf(loop, k);
        turn.after, const result = clock.verdict(track.lane, track.breakpoints, turn.attempt, .{ .converged = converged, .bound = bounds.bound, .promoted = bounds.promoted });
        turn.published = result == .accepted;
        turn.rejected = result == .rejected;
        if (turn.published) {
            loop.last_promoted = bounds.promoted;
            loop.round.published[loop.published] = step.slot;
            loop.times[loop.published] = turn.after.time;
            loop.know(step.slot, k, loop.published);
            loop.published += 1;
        }
        if (turn.after.status != .running) return turn.after;
    }

    // The grid of the next round, step after step.
    var alive: usize = steps.len;
    for (steps, 0..) |*step, k| {
        const turn = &step.turn;
        if (turn.published) {
            turn.onward = turn.after;
            continue;
        }
        turn.move = .keep;
        turn.next = turn.attempt;
        turn.next_weights = turn.weights;
        turn.changed = false;
        grading.regrid(track, turn, if (k == 0) null else &steps[k - 1].turn);
        if (turn.move == .keep and (turn.over or turn.lost and k > 0)) turn.move = .enter;
        if (first and loop.published > 0 and turn.move != .idle) turn.move = .enter;
        if (turn.move == .idle) {
            alive = k;
            break;
        }
        turn.onward = grid.forecast(track, turn.next, if (turn.move == .keep and !turn.rejected) boundsOf(loop, k) else null, loop.last_promoted);
    }

    // Those past what a solve was found to take start over when there is room for them again.
    alive = @min(alive, loop.published + loop.wide);
    // The published steps go into the past, the others to the front, new ones behind.
    for (steps[0..loop.published]) |step| {
        const gone = loop.past[2].slot;
        std.mem.copyBackwards(Kept, loop.past[1..], loop.past[0..2]);
        loop.past[0] = .{ .time = step.turn.after.time, .slot = step.slot };
        for (loop.past) |kept| {
            if (kept.slot == gone) break;
        } else loop.free.appendAssumeCapacity(gone);
    }
    for (steps[alive..]) |step| loop.free.appendAssumeCapacity(step.slot);
    const onward = steps[alive - 1].turn.onward; // a front that moves runs
    loop.count = alive - loop.published;
    std.mem.copyForwards(Step, loop.steps[0..loop.count], loop.steps[loop.published..alive]);
    for (loop.steps[0..loop.count], 0..) |*step, k| {
        const turn = &step.turn;
        turn.attempt = turn.next;
        turn.weights = turn.next_weights;
        step.seed = abi.no_seed;
        step.moves = turn.move != .keep;
        switch (turn.move) {
            .keep => step.weights = unit(step.slot),
            .follow => {
                follow(path[0 .. 3 + steps.len], turn.attempt.target, step.weights[0..view.slots]);
                loop.totals.moves += 1;
            },
            .enter => enter(loop, k),
            .idle => unreachable,
        }
    }
    join(loop, onward);
    return null;
}

/// Fills the window with new steps, the first of them starting from `from`.
pub fn join(loop: anytype, from: clock.State) void {
    const track = loop.window.track;
    var state = from;
    while (loop.count < loop.wide and state.status == .running) {
        const step = &loop.steps[loop.count];
        step.turn = undefined;
        step.turn.live = true;
        step.turn.attempt, step.turn.weights = clock.propose(track.lane, track.breakpoints, state);
        step.slot = loop.free.pop().?;
        enter(loop, loop.count);
        loop.count += 1;
        state = grid.forecast(track, step.turn.attempt, null, loop.last_promoted);
    }
}

// ---- private ----

/// Step `k` starts on the line through the two before it.
fn enter(loop: anytype, k: usize) void {
    const step = &loop.steps[k];
    const last = if (k == 0) unit(loop.past[0].slot) else loop.steps[k - 1].weights;
    const second = if (k == 0) unit(loop.past[1].slot) else if (k == 1) unit(loop.past[0].slot) else loop.steps[k - 2].weights;
    const predict = if (loop.falls and k > 0) 0 else step.turn.weights.predict;
    for (&step.weights, last, second) |*weight, a, b| weight.* = a + predict * (a - b);
    // A first step from given voltages that begins anew has its devices come up from zero volts, as in the loop (`tran.zig`, `attempt`).
    const anew = loop.window.given and step.turn.attempt.patient and step.turn.attempt.accepted == 0;
    step.seed = if (anew) untaken else if (k == 0) loop.past[0].slot else loop.steps[k - 1].slot;
    step.moves = true;
    step.iterates = 0;
    step.led = 0;
}

/// The truncation bounds of step `k`'s attempt, as the card lowered them.
fn boundsOf(loop: anytype, k: usize) grid.Bounds {
    const bound = &loop.round.bound;
    const second = @sqrt(bound[1][k]);
    return .{ .bound = if (loop.steps[k].turn.attempt.order == 1) bound[0][k] else second, .promoted = second };
}

/// All of one slot.
fn unit(slot: u32) [slots_max]f64 {
    var weights: [slots_max]f64 = @splat(0);
    weights[slot] = 1;
    return weights;
}

/// The weights of the window's trajectory `path` at `time` (`enter.zig`, `follow`).
fn follow(path: []const Kept, time: f64, weights: []f64) void {
    var units: [3 + lanes_max][slots_max]f64 = undefined;
    var trajectory: sweep.Trajectory = .{};
    var later: u32 = 0;
    for (path, units[0..path.len], 0..) |point, *own, k| {
        if (later == 2) break;
        own.* = unit(point.slot);
        trajectory.append(point.time, own[0..weights.len]);
        if (k >= 3) later += @intFromBool(point.time >= time);
    }
    trajectory.through(time, weights);
}
