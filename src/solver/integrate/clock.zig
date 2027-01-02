//! A place on a time grid, and the incumbent's step control over it. The
//! place is a small value (`State`): the last accepted time, the step being
//! attempted, the order, the steps taken before. Two pure functions move it.
//! `propose` turns its proposed step into an attempt (clipped onto the next
//! breakpoint, `events.breakpoints.clip`) with the attempt's companion
//! weights; `verdict` takes the attempt's outcome (Newton's verdict and the
//! truncation bounds of `policy.bounds`) and applies ngspice's rules
//! (`policy.judge`, `afterFailure`, `afterLanding`, `floor`), or, on a fixed
//! grid, accepts every converged step. A caller may run either ahead on a
//! copy and drop it. `Clock` holds one state a lane, one array per field,
//! and moves every running lane of a batch by the same two functions. An
//! event located inside a step its grid accepts either cuts the step there
//! or rejects it and aims the next attempt at the event
//! (`events.locate.Decision`); one that was sent there and ends past it
//! goes half of the way (docs/DECISIONS.md T26).
//! Lanes are independent: a lane's grid depends on its own values only.
//! Cites: ngspice `dctran.c` (the order, the first step, landing on a
//! breakpoint, the cut after a Newton failure) through the `spice-engine`
//! skill's NUMERICS.md; build brief 4.7 and decision 6.12; ESpice
//! `development` `src/analysis/tran/Sim.zig` (`end`) and `host_ops.zig`
//! (`attempt`, the first iterate's factor) at a5364cd (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const Status = enum(u8)`: where a lane stands.
//! - `pub const Grid = enum(u8)`: ngspice's grid, fixed steps, or ours.
//!     - `pub fn tested(grid: Grid, accuracy: core.Accuracy) core.Accuracy`
//! - `pub const Lane = struct`: what a lane's run is asked for.
//! - `pub const Weights = struct`: the companion weights of every lane's attempt, one column each.
//! - `pub const StepWeights = struct`: the companion weights of one attempt.
//! - `pub const Outcome = struct`: what one attempt of a lane ended with.
//! - `pub const Result = enum(u8)`: what a verdict did with an attempt.
//!     - `pub fn planesMoved(result: Result) u64`
//! - `pub const State = struct`: one place on a grid.
//!     - `pub fn init(lane: Lane, first_breakpoint: f64) State`
//! - `pub const Unresolved = struct`: where steps stood that were too long for their error.
//! - `pub const Clock = struct`: the grids of a lane batch.
//!     - `pub fn init(gpa: Allocator, lanes: []const Lane, breakpoints: []const f64, starts: []const u32) Allocator.Error!Clock`
//!     - `pub fn deinit(clock: *Clock, gpa: Allocator) void`
//!     - `pub fn column(clock: Clock, comptime field: Field) []@FieldType(State, @tagName(field))`, `pub const Field`
//!     - `pub fn running(clock: Clock) bool`
//!     - `pub fn attempt(clock: *Clock, weights: Weights) void`
//!     - `pub fn bounds(clock: *const Clock, charges: *const Past, accuracy: core.Accuracy, out: [2][]f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn settle(clock: *Clock, outcomes: []const Outcome, results: []Result) void`
//! - `pub inline fn propose(lane: Lane, all: []const f64, state: State) struct { State, StepWeights }`
//! - `pub fn alongLine(attempt: State) f64`
//! - `pub fn goesOn(attempt: State) bool`
//! - `pub fn verdict(lane: Lane, breakpoints: []const f64, state: State, outcome: Outcome) struct { State, Result }`
//! - `pub inline fn iterations(patient: bool, accuracy: core.Accuracy) u16`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const events = @import("events");
const coefficients = @import("coefficients.zig");
const Past = @import("past.zig").Past;
const policy = @import("policy.zig");

/// Where one lane stands.
pub const Status = enum(u8) {
    /// It has an attempt to take.
    running,
    /// It reached its end.
    done,
    /// Its step fell under the shortest step ("timestep too small").
    failed,
};

/// The grid a lane steps on.
pub const Grid = enum(u8) {
    /// ngspice's: the truncation bound chooses the step and the order.
    ngspice,
    /// Steps of the print step, every converged one accepted, the method's
    /// order from the start (Gear-2 opens with backward Euler): the grid of
    /// the research collection's hand-worked runs and of order tests.
    fixed,
    /// Ours: ngspice's rules with the error held tighter (`tested`) and a first iterate through three points (`propose`);
    /// what a deck gets that names no `trtol` (docs/DECISIONS.md SC28).
    own,

    /// The tolerances by which a step's error is tested on this grid (`policy.bounds`): `accuracy`'s, and on ours `own_trtol`
    /// with a floor of `own_floor` of its `chgtol`.
    pub fn tested(grid: Grid, accuracy: core.Accuracy) core.Accuracy {
        var held = accuracy;
        if (grid == .own) held.trtol, held.chgtol = .{ own_trtol, own_floor * accuracy.chgtol };
        return held;
    }
};

/// What one lane's run is asked for.
pub const Lane = struct {
    end: f64,
    /// ngspice's print step: it sizes the first step, and is the step of a fixed grid.
    print_step: f64,
    grid: policy.Grid,
    kind: Grid,
    method: coefficients.Method,
    /// The trapezoid's (`coefficients.weights`).
    damping: f64 = coefficients.undamped,
    /// A breakpoint of the run and of no source (`events.breakpoints.Run`); past the end for none.
    corner: f64 = std.math.inf(f64),
    /// Whether it starts from voltages no solve made: its first step is then short (`first_given`), and where that fails it begins once more (`State.patient`).
    given: bool = false,
    /// Whether every device holds Newton near a guess, by a limiter of its own. Else the guess does not bend: on a parabola BSIM-CMG, which has none, lost Newton in
    /// 4 steps of 88 where the line lost none, and in 9 of 100 for 4.
    near: bool = true,
};

/// The companion weights of every lane's attempt (`coefficients.Weights`),
/// one column each, one entry per lane. A lane that does not run keeps
/// the weights of its last attempt.
pub const Weights = struct {
    current: []f64,
    previous: []f64,
    before: []f64,
    slope: []f64,
    /// The first iterate's factor, ngspice's MODEINITPRED `xfact`: the
    /// first iterate is the point the attempt starts from plus this times
    /// its difference from the point before (`Past.predict`).
    predict: []f64,
    /// What it takes off of the difference before that one: 0 for a guess along a line, `bend_least` for such a guess of a lane with three points to ask which unknown alternates.
    bend: []f64,
};

/// `Weights` of one attempt.
pub const StepWeights = struct { current: f64, previous: f64, before: f64, slope: f64, predict: f64, bend: f64 };

/// What one lane's attempt ended with.
pub const Outcome = struct {
    converged: bool,
    /// The truncation bound at the attempt's order (`policy.bounds`).
    bound: f64,
    /// At order 1, the bound at order 2; unread otherwise, and where the method has none.
    promoted: f64,
    /// What an event located inside the attempt's step decided.
    event: events.locate.Decision = .none,
    /// Whether it failed and left a value that is no number, which no further iteration mends.
    lost: bool = false,
};

/// What a verdict did with a lane's attempt.
pub const Result = enum(u8) {
    /// The lane did not run.
    idle,
    /// The attempt stands: its end is the lane's new accepted point.
    accepted,
    /// The attempt is taken again from the last accepted point.
    rejected,

    /// The planes of a past the result moves for its lane (`Past.accept`,
    /// `Past.discard`), over two quantities.
    pub fn planesMoved(result: Result) u64 {
        return switch (result) {
            .idle => 0,
            .accepted => 8,
            .rejected => 1,
        };
    }
};

/// Where steps stood that were too long for their error and could be no shorter (DECISIONS SC20).
pub const Unresolved = struct {
    /// When the first began, in seconds.
    first: f64 = 0,
    /// The run's shortest step, in seconds.
    shortest: f64 = 0,
    /// The time to which the last went, in seconds.
    last: f64 = 0,
    /// Places where they stood, more than twenty shortest steps apart; 0 for none. As wide as its neighbours: reports are compared by
    /// their bytes.
    places: u64 = 0,
};

/// One place on a grid: a plain value, so a lane's next steps can be
/// proposed and judged ahead on a copy.
/// Invariant: while it runs, `time + step` lies at or before the lane's end.
pub const State = struct {
    status: Status = .running,
    /// The order the attempt integrates at: 1 is backward Euler.
    order: u8,
    /// Whether the attempt ends on a breakpoint.
    lands: bool = false,
    /// Whether the attempt starts from the accepted point itself, for one that was carried on from it was lost.
    unguessed: bool = false,
    /// Accepted steps since the last corner or event, 2 for more: with two, the points a guess is drawn through lie on one side of it.
    smooth: u8 = 0,
    unresolved: Unresolved = .{},
    /// The time at the last look at how far the run has come (`policy.creeps`).
    seen_time: f64 = 0,
    /// Accepted steps; 0 before the first.
    accepted: u32 = 0,
    /// Rejected attempts.
    rejected: u32 = 0,
    /// Events completed.
    events: u32 = 0,
    /// The place of the last breakpoint at or before `time`; 0 for none too. Every search for the next begins there.
    passed: u32 = 0,
    /// The last accepted time, in seconds.
    time: f64 = 0,
    /// The step being attempted; 0 before the first `propose`.
    step: f64 = 0,
    /// Where the attempt's step ends: `time + step`, or the breakpoint itself
    /// when it lands on one, so a breakpoint is reached bit for bit.
    target: f64 = 0,
    /// A time the next attempt must end on (an event located inside a
    /// rejected step), or NaN.
    aimed: f64 = std.math.nan(f64),
    /// Where in itself the last step that was sent to an event and ended past it met it, as a share; 0 once a step stands.
    missed: f64 = 0,
    /// The time of an event the last verdict completed: a step cut at it,
    /// or an aimed step that landed on it; NaN otherwise.
    event_time: f64 = std.math.nan(f64),
    /// The longest step that Newton left unsolved, until one as long stands; 0 for none. In an attempt no longer than it Newton has the stored charges of
    /// limited devices at its iterate (`assembly.carryCharges`).
    unsolved: f64 = 0,
    /// Whether the run would have ended, and went back to that step, or began once more, its first steps from given voltages having failed: until a step stands, Newton may
    /// take as many iterations as at an operating point (`iterations`), and such a first step forgets where the devices were given to stand.
    patient: bool = false,
    /// The step the next attempt starts from, before any clip; the attempt keeps it until its verdict.
    proposed: f64,
    /// The last accepted step, and the one before it (ngspice's `CKTdeltaOld`).
    taken: f64,
    taken_before: f64,

    /// The start of `lane`'s run at t = 0, on its first step
    /// (`policy.firstStep`, or the print step on a fixed grid).
    pub fn init(lane: Lane, first_breakpoint: f64) State {
        const first = switch (lane.kind) {
            .ngspice, .own => @min(policy.firstStep(lane.print_step, lane.end, lane.grid, first_breakpoint), if (lane.given) first_given else lane.end),
            .fixed => lane.print_step,
        };
        assert(first > 0);
        return .{
            .order = if (lane.kind == .fixed and lane.method != .gear2) lane.method.order() else 1,
            .proposed = first,
            // ngspice starts the history of steps at the longest step.
            .taken = lane.grid.step_max,
            .taken_before = lane.grid.step_max,
        };
    }
};

/// The grids of a lane batch, one state a lane.
pub const Clock = struct {
    lanes: []const Lane,
    states: std.MultiArrayList(State).Slice,
    /// Lane `l`'s breakpoints are `breakpoints[starts[l] .. starts[l + 1]]`, its end last.
    breakpoints: []const f64,
    starts: []const u32,

    /// The fields of `State`, as the argument of `column`.
    pub const Field = std.MultiArrayList(State).Field;

    /// Starts every lane at t = 0 (`State.init`). `lanes`, `breakpoints`
    /// and `starts` are the caller's and must outlive the clock. Caller
    /// owns the clock and frees it with `deinit`. Asserts each lane's list
    /// ending at its end.
    pub fn init(gpa: Allocator, lanes: []const Lane, breakpoints: []const f64, starts: []const u32) Allocator.Error!Clock {
        assert(lanes.len >= 1);
        assert(starts.len == lanes.len + 1);
        var states: std.MultiArrayList(State) = .empty;
        try states.setCapacity(gpa, lanes.len);
        for (lanes, 0..) |lane, index| {
            const own = breakpoints[starts[index]..starts[index + 1]];
            assert(own.len >= 1);
            assert(own[own.len - 1] == lane.end);
            states.appendAssumeCapacity(.init(lane, own[0]));
        }
        return .{ .lanes = lanes, .states = states.slice(), .breakpoints = breakpoints, .starts = starts };
    }

    /// Frees every column.
    pub fn deinit(clock: *Clock, gpa: Allocator) void {
        assert(clock.states.len == clock.lanes.len);
        clock.states.deinit(gpa);
        clock.* = undefined;
    }

    /// One field of every lane's state, valid until `deinit`.
    pub fn column(clock: Clock, comptime field: Field) []@FieldType(State, @tagName(field)) {
        return clock.states.items(field);
    }

    /// Whether some lane still runs.
    pub fn running(clock: Clock) bool {
        return std.mem.findScalar(Status, clock.column(.status), .running) != null;
    }

    /// Makes each running lane's attempt (`propose`) and writes its weights;
    /// a lane that does not run keeps its last ones.
    pub fn attempt(clock: *Clock, weights: Weights) void {
        assert(weights.current.len == clock.lanes.len);
        for (clock.lanes, 0..) |lane, index| {
            const state = clock.states.get(index);
            if (state.status != .running) continue;
            const attempted, const own = propose(lane, clock.breakpoints[clock.starts[index]..clock.starts[index + 1]], state);
            inline for (.{ .step, .target, .lands }) |field| clock.column(field)[index] = @field(attempted, @tagName(field));
            inline for (@typeInfo(StepWeights).@"struct".field_names) |name| @field(weights, name)[index] = @field(own, name);
        }
    }

    /// Each lane's bound on its attempt from the charges' past, into
    /// `out[0]`: ngspice's at the lane's order, with the bound at order 2 into
    /// `out[1]` when some lane is at order 1 and its method has another.
    /// Allocates nothing. Asserts one entry per lane in every column.
    pub fn bounds(clock: *const Clock, charges: *const Past, accuracy: core.Accuracy, out: [2][]f64, pool: *exec.Pool, width: exec.Width) void {
        const lanes: u32 = @intCast(clock.lanes.len);
        for (out) |each| assert(each.len == lanes);
        const method = clock.lanes[0].method;
        const history: policy.History = .{
            .charges = &charges.at,
            .rates = &charges.rates,
            .steps = .{ clock.column(.step), clock.column(.taken), clock.column(.taken_before) },
            .lane_count = lanes,
        };
        policy.bounds(method, clock.column(.order), history, accuracy, out[0], pool, width);
        if (method.order() == 2 and std.mem.findScalar(u8, clock.column(.order), 1) != null) policy.bounds(method, null, history, accuracy, out[1], pool, width);
    }

    /// Takes each running lane's outcome (`verdict`) and writes what it did
    /// with the lane into `results`. Asserts one outcome and one result per lane.
    pub fn settle(clock: *Clock, outcomes: []const Outcome, results: []Result) void {
        assert(outcomes.len == clock.lanes.len);
        assert(results.len == clock.lanes.len);
        for (clock.lanes, outcomes, results, 0..) |*lane, outcome, *result, index| {
            var state = clock.states.get(index);
            result.* = decide(lane, clock.breakpoints[clock.starts[index]..clock.starts[index + 1]], &state, outcome);
            clock.states.set(index, state);
        }
    }
};

/// ngspice's `trtol` on our grid. Its error constant leaves out what makes a divided difference a derivative, a factor of six at order 2,
/// so a step may still miss 0.7% of a charge, where ngspice's 7 lets 4% pass (docs/DECISIONS.md SC28).
const own_trtol = 1.2;

/// Times `chgtol`: a charge under this is tested as if it were this large, 0.05 pC at the defaults. With ngspice's own floor the nets of on-chip logic take a quarter
/// more work for a tenth less error, since their answers hang on the longest step (docs/DECISIONS.md SC28).
const own_floor = 5.0;

/// The longest first step of a run from given voltages, in seconds, under any cell's own time. Over a longer one a latch has several solutions, and which
/// of them Newton meets is chance; over a short one there is that beside the given state alone (docs/DECISIONS.md C12).
const first_given = 1e-11;
/// A bend that moves no guess by a last digit and is none the less not 0.
const bend_least = std.math.floatMin(f64);

/// A first step of fewer of the grid's shortest steps leaves the next one, which the error test may want shorter, no room.
const room = 100.0;

/// Two steps from one point, one under half as long as the other, that meet an event at shares of themselves this near jump over it at their start. What falls
/// through a resistance differs by more, until the longer step is a thousand of its time constants.
const jumps_within = 1e-3;

/// The attempt `state` takes from its proposed step, and its weights. The
/// step is at most the lane's longest, clipped onto the next of
/// `all` breakpoints (the lane's, its end last) or onto the time it is aimed at. The weights are backward
/// Euler's at order 1, else the lane's method's, from the attempt's step and
/// the last step taken. The first iterate's factor is the attempt's step over
/// the last step taken, 0 before the first accepted step (ESpice `host_ops.zig`); on our grid
/// it lies on the parabola through the last three points where no corner is among them.
/// Asserts a running state short of its end.
pub inline fn propose(lane: Lane, all: []const f64, state: State) struct { State, StepWeights } {
    assert(state.status == .running);
    assert(state.time < lane.end);
    const breakpoints = all[state.passed..];
    var next = state;
    var clipped = events.breakpoints.clip(state.time, state.proposed, lane.grid.step_max, breakpoints, lane.grid.merge, if (lane.kind == .fixed) .proposed else .equal);
    // A step that was refused here (its target still ahead) is not stretched onto the breakpoint: it would be the refused one again.
    // One that was stretched has its target ahead, for it always moves the time (`events.breakpoints`' test).
    if (state.target > state.time and clipped.step > state.proposed) clipped = .{ .step = @min(clipped.step / 2, state.proposed), .lands = false };
    next.target = if (clipped.lands) breakpoints[events.breakpoints.ahead(breakpoints, state.time)] else state.time + clipped.step;
    if (state.aimed <= next.target) {
        clipped = .{ .step = state.aimed - state.time, .lands = true };
        next.target = state.aimed;
    }
    next.step = clipped.step;
    next.lands = clipped.lands;
    assert(next.target <= lane.end + lane.grid.merge);
    assert(next.step > 0);
    const method: coefficients.Method = if (state.order == 1) .backward_euler else lane.method;
    const w = coefficients.weights(method, lane.damping, next.step, state.taken);
    // Before the first accepted step the point before is the start itself.
    const line = alongLine(next);
    // Newton's parabola through three points, by the two differences between them.
    const curved = lane.kind == .own and state.smooth == 2 and line != 0;
    const bend = if (!curved) 0 else if (!lane.near) bend_least else next.step * (next.step + state.taken) / (state.taken_before * (state.taken + state.taken_before));
    return .{ next, .{ .current = w.current, .previous = w.previous, .before = w.before, .slope = w.slope, .predict = line + bend * state.taken_before / state.taken, .bend = bend } };
}

/// The first iterate's factor of `attempt` along a line on any grid: what a step takes that begins at points still under iteration, as in a window of steps.
pub fn alongLine(attempt: State) f64 {
    return if (attempt.accepted == 0 or attempt.unguessed) 0 else attempt.step / attempt.taken;
}

/// Whether `attempt` goes on from where the steps before it led and nothing was begun anew: it is of order 2, two steps past the last corner or event, no step
/// that Newton left or lost before, and not a run's last resort. Its first iteration may then be its last (docs/DECISIONS.md SC30).
pub fn goesOn(attempt: State) bool {
    return attempt.order == 2 and attempt.smooth == 2 and attempt.step > attempt.unsolved and !attempt.unguessed and !attempt.patient;
}

/// Where `outcome` leaves `state`, whose attempt it ended, and what became
/// of the attempt: an accepted one moves the time, counts, steps taken and
/// order, a rejected one only the next proposal (`policy`'s rules on
/// ngspice's grid; on a fixed grid every converged attempt stands). A state
/// whose proposal falls under its grid's shortest step twice fails; one from given
/// voltages whose first steps failed down to `room` of them begins once more; one that
/// reaches the end is done; one that does not run is left as it is.
pub fn verdict(lane: Lane, breakpoints: []const f64, state: State, outcome: Outcome) struct { State, Result } {
    var next = state;
    const result = decide(&lane, breakpoints, &next, outcome);
    return .{ next, result };
}

/// The most Newton iterations an attempt may take: `itl4`, which ends a step too long for its error before that error is made; one that is `patient`
/// (`State`) `itl1`, as ngspice gives every step 100 (docs/DECISIONS.md T22).
pub inline fn iterations(patient: bool, accuracy: core.Accuracy) u16 {
    return if (patient) @max(accuracy.itl1, accuracy.itl4) else accuracy.itl4;
}

// ---- private ----

/// `verdict` where the state stands.
inline fn decide(lane: *const Lane, breakpoints: []const f64, next: *State, outcome: Outcome) Result {
    const state = next.*;
    next.event_time = std.math.nan(f64);
    if (state.status != .running) return .idle;
    // A guess carried past a corner may lie where a device has no value, the root of less than zero: once more without it.
    next.unguessed = outcome.lost;
    if (outcome.lost and !state.unguessed) {
        next.rejected += 1;
        return .rejected;
    }
    const step = state.step;
    const first = state.accepted == 0;
    var judged: policy.Verdict = switch (lane.kind) {
        .ngspice, .own => if (outcome.converged) policy.judge(state.order, step, outcome.bound, if (lane.method.order() == 2) outcome.promoted else std.math.nan(f64), first) else policy.afterFailure(step),
        .fixed => if (outcome.converged) .{ .accept = true, .next = lane.print_step, .order = lane.method.order() } else policy.afterFailure(step),
    };
    // What is there is shorter than the run resolves: Newton has its point, and only the error asks for a step that there is not. Not
    // where the shortest step is lost beside the time: two points would share one. The next is of the method's order, but behind a corner: a row
    // of backward Euler's would damp away what rings. So it is where the run would have ended and Newton has gone back and solved it
    // (`State.patient`), on our grid alone: what snaps there has no step that both can do with (docs/DECISIONS.md SC29).
    const grid = if (judged.accept) lane.grid else gridAt(lane.*, breakpoints[state.passed..], state.time, !outcome.converged);
    if (!judged.accept and outcome.converged and (step <= grid.step_min or (state.patient and lane.kind == .own)) and state.target > state.time and !std.math.isNan(outcome.bound)) {
        judged = .{ .accept = true, .next = step, .order = lane.method.order() };
        if (next.unresolved.places == 0) next.unresolved = .{ .first = state.time, .shortest = lane.grid.step_min };
        next.unresolved.places += @intFromBool(next.unresolved.places == 0 or state.time > next.unresolved.last + 20 * lane.grid.step_min);
        next.unresolved.last = state.target;
    }
    // The step as it was proposed, before it was clipped onto what it lands on.
    var unclipped = state.proposed;
    // An event inside a step that stands either ends it there or sends it back.
    if (judged.accept) switch (outcome.event) {
        .none => {},
        .cut => |theta| {
            next.target = state.time + theta * step;
            next.step = next.target - state.time;
            next.lands = true;
            unclipped = step;
            next.event_time = next.target;
            next.aimed = std.math.nan(f64);
        },
        .reject_and_clip => |theta| {
            // One that was sent here and is past the event was aimed by a dense output too long to go by: half of the way, and the event is
            // looked for anew from there. Not where the longer one met it at the same share: a node that jumps is past its level after any step.
            const sent = state.target == state.aimed;
            const shorter = if (sent) theta * step / 2 else theta * step;
            if (!sent or (@abs(theta - state.missed) > jumps_within and shorter > lane.grid.step_min)) {
                judged = .{ .accept = false, .next = shorter, .order = judged.order };
                next.aimed = if (sent) std.math.nan(f64) else state.time + shorter;
                next.missed = if (sent) theta else state.missed;
            }
        },
    };
    next.order = judged.order;
    if (!judged.accept) {
        next.rejected += 1;
        if (!outcome.converged) next.unsolved = @max(state.unsolved, step);
        // An event may have sent back a step that stood.
        const refused = gridAt(lane.*, breakpoints[state.passed..], state.time, !outcome.converged);
        if (first and lane.given and !state.patient and judged.next < room * refused.step_min) {
            const rejected, const unsolved = .{ next.rejected, next.unsolved };
            next.* = .init(lane.*, breakpoints[0]);
            next.rejected, next.unsolved, next.patient = .{ rejected, unsolved, true };
        } else if (policy.floor(judged.next, step, refused)) |shorter| {
            next.proposed = shorter;
        } else if (!outcome.converged and !state.patient) {
            next.patient = true;
            next.proposed = next.unsolved;
        } else next.status = .failed;
        return .rejected;
    }
    next.time = next.target;
    if (next.step >= state.unsolved) next.unsolved = 0;
    next.patient = false;
    next.accepted += 1;
    next.missed = 0;
    next.smooth = if (next.lands) 0 else @min(state.smooth + 1, 2);
    next.taken_before = state.taken;
    next.taken = next.step;
    next.proposed = @min(judged.next, lane.grid.step_max);
    if (next.time == next.aimed) {
        next.aimed = std.math.nan(f64);
        next.event_time = next.time;
    }
    if (!std.math.isNan(next.event_time)) next.events += 1;
    const ahead = events.breakpoints.ahead(breakpoints[state.passed..], next.time);
    next.passed = @intCast(state.passed + ahead -| 1);
    if (next.lands) switch (lane.kind) {
        .ngspice, .own => {
            next.order = 1;
            const gap = if (next.time < lane.end) breakpoints[state.passed + ahead] - next.time else next.proposed;
            next.proposed = policy.afterLanding(next.proposed, unclipped, gap, lane.grid);
        },
        .fixed => {},
    };
    if (next.accepted % policy.look_every == 0) {
        // Not while it passes corners of its sources: those end, and it is they that make its steps short.
        const last = breakpoints[next.passed..][0..1];
        if (events.breakpoints.ahead(last, next.time) == events.breakpoints.ahead(last, state.seen_time) and policy.creeps(next.time - state.seen_time, lane.grid)) next.status = .failed;
        next.seen_time = next.time;
    }
    if (next.time >= lane.end - lane.grid.merge) next.status = .done;
    return .accepted;
}

/// The grid by which `lane` shortens a step it refuses at `time`. A run from given voltages that has not come `room` of its shortest steps yet may take
/// shorter ones, down to that part of its first: where the longest step is over 10 ms the grid's own shortest is longer than that, and a hundred of them
/// longer than a cell's own time. Between corners nearer than twenty of the shortest steps the step was no choice of the run (`policy.afterLanding`): there
/// the error may ask for a tenth of their distance, and where Newton `failed` it comes down to a thousandth, as long as that moves the time (DECISIONS SC23).
fn gridAt(lane: Lane, breakpoints: []const f64, time: f64, failed: bool) policy.Grid {
    var grid = lane.grid;
    if (lane.given and time < room * grid.step_min) grid.step_min = @min(grid.step_min, first_given / room);
    const next = events.breakpoints.ahead(breakpoints, time);
    const apart = breakpoints[next] - if (next > 0) breakpoints[next - 1] else 0;
    if (apart < 20 * lane.grid.step_min) grid.step_min = @min(grid.step_min, @max(apart / @as(f64, if (failed) 1000 else 10), 1e-15 * breakpoints[next]));
    return grid;
}

// ---- tests ----

const testing = std.testing;

test "a step is no longer than one that Newton left until one as long stands" {
    // Oracle: by hand. ngspice's first step of a run to 10 s is 1 ms, a cut is an eighth and a step that stands is doubled: left at 1 ms, the next are 1/8, 1/4 and 1/2 of it, and the fourth, as long again, ends it.
    const lane: Lane = .{ .end = 10, .print_step = 1, .grid = .of(2), .kind = .ngspice, .method = .trapezoid };
    var state: State = .init(lane, 10);
    state.accepted = 1;
    for ([_]bool{ false, true, true, true, true, true }, [_]f64{ 1e-3, 1.25e-4, 2.5e-4, 5e-4, 1e-3, 2e-3 }, [_]f64{ 0, 1e-3, 1e-3, 1e-3, 1e-3, 0 }) |solved, wanted, before| {
        state, _ = propose(lane, &.{10}, state);
        try testing.expectApproxEqRel(wanted, state.step, 1e-12);
        try testing.expectEqual(before, state.unsolved);
        state, _ = verdict(lane, &.{10}, state, .{ .converged = solved, .bound = 1, .promoted = 1 });
    }
}

test "a run that Newton would end goes back to the longest step it left and takes more iterations from there, once" {
    // Oracle: by hand. ngspice's first step of a run to 10 s is 1 ms and its cut an eighth, so from there to 2e-11 s there are ten lengths, 1e-3 / 8^k and the shortest itself. Nothing is solved:
    // each is tried with ten iterations, and once more with a hundred, and the run has ended. Where the second try of a length is solved the next step has ten again.
    const lane: Lane = .{ .end = 10, .print_step = 1, .grid = .of(2), .kind = .ngspice, .method = .trapezoid };
    const unsolved: Outcome = .{ .converged = false, .bound = 0, .promoted = 0 };
    for ([_]bool{ false, true }) |helps| {
        var state: State = .init(lane, 10);
        var tried: [2]u32 = .{ 0, 0 };
        while (state.status == .running and state.accepted == 0) {
            state, _ = propose(lane, &.{10}, state);
            const patient = state.patient;
            tried[@intFromBool(patient)] += 1;
            if (patient and tried[1] == 1) try testing.expectEqual(1e-3, state.step);
            // No longer than one that was left.
            try testing.expectEqual(tried[0] + tried[1] > 1, state.step <= state.unsolved);
            state, _ = verdict(lane, &.{10}, state, if (helps and tried[1] == 3) .{ .converged = true, .bound = 1, .promoted = 1 } else unsolved);
        }
        try testing.expectEqual([2]u32{ 10, if (helps) 3 else 10 }, tried);
        try testing.expectEqual(if (helps) Status.running else Status.failed, state.status);
        if (!helps) continue;
        // One as long that stands ends it.
        try testing.expect(!state.patient);
        while (state.taken < 1e-3) {
            try testing.expectEqual(1e-3, state.unsolved);
            state, _ = propose(lane, &.{10}, state);
            state, _ = verdict(lane, &.{10}, state, .{ .converged = true, .bound = 1, .promoted = 1 });
        }
        try testing.expectEqual(0, state.unsolved);
    }
}

test "a step that Newton solves where the run would have ended stands, whatever its error, and is told" {
    // Oracle: by hand, as the test before. Newton fails on every length down to the shortest and the run goes back to 1 ms; there it is solved, and the error asks
    // for a millionth of it. The step stands at its length, one place is noted from its start to its end, and the next attempt has its ten iterations and is judged again.
    // On ngspice's grid, which a deck with `trtol` asks for, the same attempt is refused (`dctran.c`: `newdelta > .9 * CKTdelta`).
    const lane: Lane = .{ .end = 10, .print_step = 1, .grid = .of(2), .kind = .own, .method = .trapezoid };
    var state: State = .init(lane, 10);
    state.accepted = 1;
    while (!state.patient) {
        try testing.expectEqual(Status.running, state.status);
        state, _ = propose(lane, &.{10}, state);
        state, const result = verdict(lane, &.{10}, state, .{ .converged = false, .bound = 0, .promoted = 0 });
        try testing.expectEqual(Result.rejected, result);
    }
    const refused: Outcome = .{ .converged = true, .bound = 1e-9, .promoted = 1e-9 };
    state, _ = propose(lane, &.{10}, state);
    try testing.expectEqual(1e-3, state.step);
    var theirs = lane;
    theirs.kind = .ngspice;
    _, const sent = verdict(theirs, &.{10}, state, refused);
    try testing.expectEqual(Result.rejected, sent);
    state, const stood = verdict(lane, &.{10}, state, refused);
    try testing.expectEqual(Result.accepted, stood);
    try testing.expectEqual(1e-3, state.time);
    try testing.expectEqual(1, state.unresolved.places);
    try testing.expectEqual(1e-3, state.unresolved.last);
    try testing.expect(!state.patient);
    state, _ = propose(lane, &.{10}, state);
    _, const judged = verdict(lane, &.{10}, state, refused);
    try testing.expectEqual(Result.rejected, judged);
}

test "a lane lands on each breakpoint exactly, restarts at order 1 a tenth short, and ends on its end" {
    // Oracle: dctran.c's rules worked by hand. One lane to 10 s with a breakpoint at
    // 4 s and an end of 10 s, steps that always pass (bound 1e9). The first step is
    // min(1, 10 / 100) / 10 = 0.01, then / 10 again; steps double until the clip lands
    // on 4 exactly, after which the order is 1 and the next step a tenth of
    // min(saved, 10 - 4).
    const gpa = testing.allocator;
    const lane: Lane = .{ .end = 10, .print_step = 1, .grid = .of(2), .kind = .ngspice, .method = .trapezoid };
    var clock: Clock = try .init(gpa, &.{lane}, &.{ 4, 10 }, &.{ 0, 2 });
    defer clock.deinit(gpa);
    var columns: [6][1]f64 = undefined;
    const weights: Weights = .{ .current = &columns[0], .previous = &columns[1], .before = &columns[2], .slope = &columns[3], .predict = &columns[4], .bend = &columns[5] };
    try testing.expectApproxEqRel(@as(f64, 1e-3), clock.column(.proposed)[0], 1e-15);
    var landed_at_four = false;
    for (0..200) |_| {
        if (!clock.running()) break;
        clock.attempt(weights);
        // Order 1 integrates by backward Euler, order 2 by the trapezoid.
        try testing.expectEqual(if (clock.column(.order)[0] == 1) 1 / clock.column(.step)[0] else 2 / clock.column(.step)[0], columns[0][0]);
        const lands = clock.column(.lands)[0];
        var result: [1]Result = undefined;
        clock.settle(&.{.{ .converged = true, .bound = 1e9, .promoted = 1e9 }}, &result);
        try testing.expectEqual(Result.accepted, result[0]);
        if (lands and clock.column(.time)[0] == 4) {
            landed_at_four = true;
            try testing.expectEqual(@as(u8, 1), clock.column(.order)[0]);
            try testing.expect(clock.column(.proposed)[0] <= 0.1 * 6);
        }
    }
    try testing.expect(landed_at_four);
    try testing.expectEqual(Status.done, clock.column(.status)[0]);
    try testing.expectEqual(@as(f64, 10), clock.column(.time)[0]);
}

test "a step sent back to an event lands on it: order 1 and a tenth of the step from there" {
    // Oracle: dctran.c's rule for a step that lands on a breakpoint, which an event is once a step is sent to it. A
    // lane of steps of 1 s finds an event at 0.4 of one: the retry takes 0.4 s, and the step after it at most a tenth.
    const gpa = testing.allocator;
    const lane: Lane = .{ .end = 100, .print_step = 1, .grid = .of(1), .kind = .ngspice, .method = .trapezoid };
    var clock: Clock = try .init(gpa, &.{lane}, &.{100}, &.{ 0, 1 });
    defer clock.deinit(gpa);
    var columns: [6][1]f64 = undefined;
    const weights: Weights = .{ .current = &columns[0], .previous = &columns[1], .before = &columns[2], .slope = &columns[3], .predict = &columns[4], .bend = &columns[5] };
    var result: [1]Result = undefined;
    while (clock.column(.proposed)[0] < 1) {
        clock.attempt(weights);
        clock.settle(&.{.{ .converged = true, .bound = 1e9, .promoted = 1e9 }}, &result);
    }
    clock.attempt(weights);
    clock.settle(&.{.{ .converged = true, .bound = 1e9, .promoted = 1e9, .event = .{ .reject_and_clip = 0.4 } }}, &result);
    try testing.expectEqual(Result.rejected, result[0]);
    clock.attempt(weights);
    try testing.expectApproxEqRel(@as(f64, 0.4), clock.column(.step)[0], 1e-12);
    clock.settle(&.{.{ .converged = true, .bound = 1e9, .promoted = 1e9 }}, &result);
    try testing.expectEqual(@as(u32, 1), clock.column(.events)[0]);
    try testing.expectEqual(@as(u8, 1), clock.column(.order)[0]);
    try testing.expect(clock.column(.proposed)[0] <= 0.1);
}

test "a step sent to an event and past it goes half of the way, but not to where a node jumps nor under the shortest step" {
    // Oracle: by hand (docs/DECISIONS.md T26). A step of 1 s finds an event at 0.8 of it. The retry of 0.8 s is past it too, at half of its way: the next takes
    // 0.2 s and is sent nowhere. That one finds it at 0.5 and is sent 0.1 s, past it at a share of a fifth, so that 0.01 s is tried; and where the share is a half
    // again but for a thousandth of it, the node jumps, and the step stands as one that landed. So does one of 1.5 shortest steps, for there is no half of it.
    const lane: Lane = .{ .end = 100, .print_step = 1, .grid = .of(1), .kind = .ngspice, .method = .trapezoid };
    const at = struct {
        fn at(share: f64) Outcome {
            return .{ .converged = true, .bound = 1e9, .promoted = 1e9, .event = .{ .reject_and_clip = share } };
        }
    }.at;
    for ([_]bool{ false, true }) |jumps| {
        var state: State = .init(lane, 100);
        state.accepted = 1;
        state.proposed = 1;
        const shares = [_]f64{ 0.8, 0.5, 0.5, if (jumps) 0.5005 else 0.2 };
        for (shares, [_]f64{ 1, 0.8, 0.2, 0.1 }, 0..) |share, wanted, k| {
            state, _ = propose(lane, &.{100}, state);
            try testing.expectApproxEqRel(wanted, state.step, 1e-12);
            state, const result = verdict(lane, &.{100}, state, at(share));
            try testing.expectEqual(if (jumps and k == 3) Result.accepted else Result.rejected, result);
        }
        try testing.expectEqual(@intFromBool(jumps), state.events);
        if (jumps) try testing.expectEqual(0, state.missed) else try testing.expectApproxEqRel(0.01, state.proposed, 1e-12);
    }
    var state: State = .init(lane, 100);
    state.accepted = 1;
    state.proposed = 3e-11;
    for ([_]Result{ .rejected, .accepted }) |wanted| {
        state, _ = propose(lane, &.{100}, state);
        state, const result = verdict(lane, &.{100}, state, at(0.5));
        try testing.expectEqual(wanted, result);
    }
}

test "a lane that keeps failing Newton fails under the shortest step; its neighbour is untouched" {
    // Oracle: each failure divides the step by 8 (dctran.c); from 1e-3 s the step falls
    // under delmin = 1e-11 * 2 after 9 failures and is tried once at delmin; all ten once more (T22), then it fails. Its neighbour is at its end by then.
    const gpa = testing.allocator;
    const lane: Lane = .{ .end = 10, .print_step = 1, .grid = .of(2), .kind = .ngspice, .method = .gear2 };
    var clock: Clock = try .init(gpa, &.{ lane, lane }, &.{ 10, 10 }, &.{ 0, 1, 2 });
    defer clock.deinit(gpa);
    var columns: [6][2]f64 = undefined;
    const weights: Weights = .{ .current = &columns[0], .previous = &columns[1], .before = &columns[2], .slope = &columns[3], .predict = &columns[4], .bend = &columns[5] };
    var attempts: u32 = 0;
    while (clock.column(.status)[0] == .running) : (attempts += 1) {
        clock.attempt(weights);
        var results: [2]Result = undefined;
        clock.settle(&.{ .{ .converged = false, .bound = 0, .promoted = 0 }, .{ .converged = true, .bound = 1e9, .promoted = 1e9 } }, &results);
        try testing.expect(results[0] != .accepted);
        try testing.expect(attempts < 64);
    }
    try testing.expectEqual(Status.failed, clock.column(.status)[0]);
    try testing.expectEqual(@as(u32, 0), clock.column(.accepted)[0]);
    try testing.expectEqual(20, attempts);
    try testing.expectEqual(Status.done, clock.column(.status)[1]);
}

test "a step at the shortest length stands where the error alone refuses it, and fails where Newton does" {
    // Oracle: by hand. The shortest step of a run of 50 s is 1e-11 s. An error that always asks for a tenth brings the step
    // down to it, and there it stands, noted once with its time; a failure of Newton's there ends the run as in `dctran.c`.
    const lane: Lane = .{ .end = 50, .print_step = 1, .grid = .of(1), .kind = .ngspice, .method = .gear2 };
    for ([_]bool{ true, false }) |converged| {
        var state: State = .init(lane, 50);
        state.accepted = 1;
        var result: Result = .rejected;
        for (0..40) |_| {
            state, _ = propose(lane, &.{50}, state);
            state, result = verdict(lane, &.{50}, state, .{ .converged = converged, .bound = 0.1 * state.step, .promoted = 0 });
            if (result == .accepted or state.status == .failed) break;
        }
        try testing.expectEqual(if (converged) Result.accepted else Result.rejected, result);
        try testing.expectEqual(if (converged) Status.running else Status.failed, state.status);
        if (converged) try testing.expectEqual(lane.grid.step_min, state.taken);
        // It began at order 1, and what follows it is of order 2: a row of backward Euler's damps away what rings.
        if (converged) try testing.expectEqual(2, state.order);
        try testing.expectEqual(@intFromBool(converged), state.unresolved.places);
        // Where every step is refused so, the run stands a shortest step further each time, and the look at its way ends it (SC19).
        if (converged) for (0..3 * policy.look_every) |_| {
            if (state.status == .failed) break;
            state, _ = propose(lane, &.{50}, state);
            state, _ = verdict(lane, &.{50}, state, .{ .converged = true, .bound = 0.1 * state.step, .promoted = 0 });
        } else return error.NoEnd;
        // All that was one place. More than twenty of the shortest steps on it is a second.
        if (converged) {
            try testing.expectEqual(1, state.unresolved.places);
            state.status = .running;
            for ([_]f64{ 30 * lane.grid.step_min, lane.grid.step_min }) |step| {
                state.proposed = step;
                state, _ = propose(lane, &.{50}, state);
                state, _ = verdict(lane, &.{50}, state, .{ .converged = true, .bound = if (step > lane.grid.step_min) step else 0.1 * step, .promoted = step });
            }
            try testing.expectEqual(2, state.unresolved.places);
        }
    }
}

test "in a young run from given volts a step the error refuses is shortened before it stands" {
    // Oracle: by hand (`gridAt`). Of a run of 50 s the shortest step is 1e-11 s, and until a hundred of those are over a run from given
    // volts may take 1e-13. Its first step is 1e-11 and is not judged. An error that asks for a tenth of whatever it is given brings
    // the next to 1e-13, and there it stands. Without given volts it stands at 1e-11, and so it does with them after 1 ns.
    for ([_]struct { bool, f64, f64 }{ .{ true, 1e-11, 1e-13 }, .{ false, 1e-11, 1e-11 }, .{ true, 2e-9, 1e-11 } }) |case| {
        const given, const time, const stands = case;
        const lane: Lane = .{ .end = 50, .print_step = 1, .grid = .of(1), .kind = .ngspice, .method = .gear2, .given = given };
        var state: State = .init(lane, 50);
        state.accepted = 1;
        state.time = time;
        state.target = time;
        state.taken = 1e-11;
        state.proposed = 1e-11;
        for (0..40) |_| {
            state, _ = propose(lane, &.{50}, state);
            state, const result = verdict(lane, &.{50}, state, .{ .converged = true, .bound = 0.1 * state.step, .promoted = 0 });
            if (result == .accepted) break;
        } else return error.NoEnd;
        try testing.expectApproxEqRel(stands, state.taken, 1e-9);
        // What is told is the run's own shortest step, whatever holds for the moment.
        try testing.expectEqual(lane.grid.step_min, state.unresolved.shortest);
    }
}

test "between near corners a step is split below the shortest, by the error to a tenth of their distance and for Newton further" {
    // Oracle: by hand. Of a run of 50 s the shortest step is 1e-11 s. Behind a corner at 25 s with the next 5e-11 s on, the step is a
    // tenth of that, 5e-12, and Newton fails on it: an eighth each time, 6.25e-13, 7.8e-14, then a thousandth of the distance,
    // 5e-14, and there the run ends, after the same lengths once more (T22). Where Newton succeeds and the error asks for a tenth of the next step, 1e-11, that comes to 5e-12
    // again, and there it stands. With the next corner 3e-10 s on, thirty of the shortest, it is 3e-11 and then 1e-11, the last.
    const lane: Lane = .{ .end = 50, .print_step = 1, .grid = .of(1), .kind = .ngspice, .method = .gear2 };
    for ([_]struct { f64, []const f64 }{ .{ 25 + 5e-11, &.{ 5e-12, 6.25e-13, 7.8125e-14, 5e-14 } }, .{ 25 + 3e-10, &.{ 3e-11, 1e-11 } } }) |case| {
        const second, const tries = case;
        const corners = [_]f64{ 25, second, 50 };
        var state: State = .init(lane, 25);
        state.accepted = 10;
        state.time = 24.5;
        state.target = 24.5;
        state.taken = 0.5;
        state.proposed = 0.6;
        state, _ = propose(lane, &corners, state);
        state, _ = verdict(lane, &corners, state, .{ .converged = true, .bound = 1, .promoted = 1 });
        try testing.expectEqual(25, state.time);
        for (0..2) |_| for (tries) |wanted| {
            try testing.expectEqual(Status.running, state.status);
            state, _ = propose(lane, &corners, state);
            // The time tells 3.6e-15 s apart there, and the distance of the corners is a rounding off.
            try testing.expectApproxEqRel(wanted, state.step, 1e-3);
            state, _ = verdict(lane, &corners, state, .{ .converged = false, .bound = 0, .promoted = 0 });
        };
        try testing.expectEqual(Status.failed, state.status);
        if (tries.len == 2) continue;
        state = .init(lane, 25);
        state.accepted = 10;
        state.time = 25;
        state.target = 25;
        state.taken = 0.5;
        state.proposed = 5e-12;
        for ([_]struct { f64, f64, Result }{ .{ 5e-12, 1, .accepted }, .{ 1e-11, 1e-12, .rejected }, .{ 5e-12, 5e-13, .accepted } }) |step| {
            state, _ = propose(lane, &corners, state);
            try testing.expectApproxEqRel(step[0], state.step, 1e-3);
            state, const result = verdict(lane, &corners, state, .{ .converged = true, .bound = step[1], .promoted = step[1] });
            try testing.expectEqual(step[2], result);
        }
        try testing.expectEqual(1, state.unresolved.places);
    }
}

test "a step at the shortest length that does not move the time stands nowhere" {
    // Oracle: by hand. Of a run of 1 s at steps of 1 us the shortest is 1e-17 s, and numbers near 0.5 lie 1.1e-16 apart. An error
    // that always asks for a tenth brings the step down there, and the run ends as it does where Newton finds nothing.
    const lane: Lane = .{ .end = 1, .print_step = 1e-6, .grid = .of(1e-6), .kind = .ngspice, .method = .gear2 };
    var state: State = .init(lane, 1);
    state.accepted = 1;
    state.time = 0.5;
    for (0..64) |_| {
        state, _ = propose(lane, &.{1}, state);
        state, const result = verdict(lane, &.{1}, state, .{ .converged = true, .bound = 0.1 * state.step, .promoted = 0 });
        try testing.expectEqual(Result.rejected, result);
        if (state.status == .failed) break;
    } else return error.NoEnd;
    try testing.expectEqual(@as(f64, 0.5), state.time);
    try testing.expectEqual(0, state.unresolved.places);
}

test "a step refused before a breakpoint is never tried as long again" {
    // Oracle: `dctran.c`, which never lengthens a step onto a breakpoint. In a run of 20 s breakpoints within 4e-11 s are one, and
    // the next is 1e-10 s away. An error that asks for 0.7 of the step leaves 3e-11, less than that, and a failure cut to an
    // eighth in the end too: stretched to land, either would be the step that was refused, for ever.
    const lane: Lane = .{ .end = 20, .print_step = 0.4, .grid = .of(0.4), .kind = .ngspice, .method = .gear2 };
    for ([_]bool{ true, false }) |converged| {
        var state: State = .init(lane, 1e-10);
        state.accepted = 1;
        state.proposed = 1e-10;
        var before = std.math.inf(f64);
        for (0..40) |_| {
            state, _ = propose(lane, &.{ 1e-10, 20 }, state);
            try testing.expect(state.step < before);
            before = state.step;
            state, const result = verdict(lane, &.{ 1e-10, 20 }, state, .{ .converged = converged, .bound = 0.7 * state.step, .promoted = 0 });
            if (result == .accepted or state.patient) break;
        }
        // At the shortest step, 4e-12 s, the one Newton solved stands (SC20) and the other goes back, which it does once (T22).
        try testing.expectEqual(!converged, state.patient);
        try testing.expectEqual(lane.grid.step_min, before);
    }
}

test "a run that comes nowhere in ten thousand steps ends, whether its steps fail or not" {
    // Oracle: by hand. In a run of 10 s the shortest step is 2e-11 s: ten thousand of 1 of them come 2e-7 s where 1.1 are asked
    // for, and of 10 of them 2e-6 s, which is enough. In a run of 10 ns it is 1e-21, and 500 of them, 5e-19 s, are under
    // the 1e-18 asked for there. One step of 20,000 shortest more is way enough for the first. A run of 1e-17 s at its
    // longest step, 1e-22 s, comes as far as it can, though each is far under 1e-18.
    const long: Lane = .{ .end = 10, .print_step = 1, .grid = .of(2), .kind = .ngspice, .method = .gear2 };
    const short: Lane = .{ .end = 1e-8, .print_step = 1e-10, .grid = .of(1e-10), .kind = .ngspice, .method = .gear2 };
    const scaled: Lane = .{ .end = 1e-17, .print_step = 1e-22, .grid = .of(1e-22), .kind = .ngspice, .method = .gear2 };
    for ([_]struct { Lane, f64, f64, Status }{
        .{ long, 1, 1, .failed },      .{ long, 1, 20_000, .running },    .{ long, 10, 10, .running },
        .{ short, 500, 500, .failed }, .{ short, 5000, 5000, .running }, .{ scaled, 1e11, 1e11, .running },
    }) |case| {
        const lane, const times, const once, const expected = case;
        var state: State = .init(lane, lane.end);
        for (0..policy.look_every) |k| {
            try testing.expectEqual(Status.running, state.status);
            state.proposed = (if (k == 7) once else times) * lane.grid.step_min;
            const good: Outcome = .{ .converged = true, .bound = 1, .promoted = 1 };
            state, const result = verdict(lane, &.{lane.end}, (propose(lane, &.{lane.end}, state))[0], good);
            try testing.expectEqual(Result.accepted, result);
        }
        try testing.expectEqual(expected, state.status);
    }
}

test "on our grid a guess lies on the parabola through three points that no corner parts" {
    // Oracle: by hand, a parabola foretells itself. v = 3 t^2 - 2 t + 1 through whatever the last three times are gives v at the
    // attempt's end, to rounding, once two steps lie behind the corner at 4 s or the start; before that the guess is ngspice's line, and
    // so it is throughout on ngspice's grid, and on ours where a device has no limiter.
    const wave = struct {
        fn at(t: f64) f64 {
            return 3 * t * t - 2 * t + 1;
        }
    }.at;
    // There it is still known to have three points, by a bend that moves nothing (`Past.predict`).
    for ([_]Grid{ .own, .ngspice, .own }, [_]bool{ true, true, false }) |kind, near| {
        const lane: Lane = .{ .end = 10, .print_step = 1, .grid = .of(2), .kind = kind, .method = .trapezoid, .near = near };
        var state: State = .init(lane, 4);
        var times: [3]f64 = @splat(0);
        var since: u32 = 0;
        var parabolas: u32 = 0;
        while (state.status == .running) {
            const attempted, const weights = propose(lane, &.{ 4, 10 }, state);
            const guess = wave(times[0]) + weights.predict * (wave(times[0]) - wave(times[1])) - weights.bend * (wave(times[1]) - wave(times[2]));
            if (kind == .own and near and since >= 2) {
                parabolas += 1;
                try testing.expectApproxEqRel(wave(attempted.target), guess, 1e-9);
            } else {
                try testing.expectEqual(if (kind == .own and since >= 2) bend_least else 0, weights.bend);
                try testing.expectEqual(alongLine(attempted), weights.predict);
            }
            state, _ = verdict(lane, &.{ 4, 10 }, attempted, .{ .converged = true, .bound = 1.3 * attempted.step, .promoted = 1.3 * attempted.step });
            std.mem.copyBackwards(f64, times[1..], times[0..2]);
            times[0] = state.time;
            since = if (state.time == 4) 0 else since + 1;
        }
        try testing.expectEqual(kind == .own and near, parabolas > 20);
    }
}

test "an attempt goes on from the steps before it but behind a corner, an event, a failure or a loss" {
    // Oracle: by hand, the list of docs/DECISIONS.md SC30, one thing wrong at a time.
    const lane: Lane = .{ .end = 10, .print_step = 1, .grid = .of(2), .kind = .own, .method = .trapezoid };
    var state: State = .init(lane, 4);
    var counted: [2]u32 = .{ 0, 0 };
    var since: u32 = 0;
    while (state.time < 6) {
        state, _ = propose(lane, &.{ 4, 10 }, state);
        try testing.expectEqual(since >= 2, goesOn(state));
        counted[@intFromBool(goesOn(state))] += 1;
        state, _ = verdict(lane, &.{ 4, 10 }, state, .{ .converged = true, .bound = 1.5 * state.step, .promoted = 1.5 * state.step });
        since = if (state.time == 4) 0 else since + 1;
    }
    // Two behind the start and two behind the corner do not.
    try testing.expectEqual(4, counted[0]);
    const good = state;
    try testing.expect(goesOn(good));
    for (0..5) |wrong| {
        state = good;
        switch (wrong) {
            0 => state.order = 1,
            1 => state.smooth = 1,
            2 => state.unguessed = true,
            3 => state.patient = true,
            else => state.unsolved = state.step,
        }
        try testing.expect(!goesOn(state));
    }
}

test "on our grid the error is held tighter but for the smallest charges, and a trtol asked for is ngspice's" {
    // Oracle: docs/DECISIONS.md SC28, its two numbers typed here once.
    const asked: core.Accuracy = .{ .reltol = 1e-4, .trtol = 3, .chgtol = 1e-15 };
    const ours = Grid.own.tested(asked);
    try testing.expectEqual(1.2, ours.trtol);
    try testing.expectApproxEqRel(5e-15, ours.chgtol, 1e-15);
    try testing.expectEqual(asked.reltol, ours.reltol);
    for ([_]Grid{ .ngspice, .fixed }) |grid| try testing.expectEqual(asked, grid.tested(asked));
}

test "an attempt that ends in no number is tried again whole from the accepted point, and cut if that ends so too" {
    // Oracle: by hand. After two steps the guess carries the last difference on, a factor over 0; the attempt after the
    // one lost is as long and carries nothing on. Lost again it is a failure like any other, an eighth. A step that
    // stands ends it: the next has its guess, and may be lost once more.
    const lane: Lane = .{ .end = 10, .print_step = 1, .grid = .of(2), .kind = .ngspice, .method = .gear2 };
    const good: Outcome = .{ .converged = true, .bound = 1, .promoted = 1 };
    const lost: Outcome = .{ .converged = false, .bound = 0, .promoted = 0, .lost = true };
    var state: State = .init(lane, 10);
    for (0..2) |_| state, _ = verdict(lane, &.{10}, (propose(lane, &.{10}, state))[0], good);
    for (0..2) |_| {
        const whole, const guessed = propose(lane, &.{10}, state);
        try testing.expect(guessed.predict > 0);
        state, const result = verdict(lane, &.{10}, whole, lost);
        try testing.expectEqual(Result.rejected, result);
        const again, const plain = propose(lane, &.{10}, state);
        try testing.expectEqual(whole.step, again.step);
        try testing.expectEqual(@as(f64, 0), plain.predict);
        const cut, _ = verdict(lane, &.{10}, again, lost);
        try testing.expectEqual(whole.step / 8, (propose(lane, &.{10}, cut))[0].step);
        state, _ = verdict(lane, &.{10}, again, good);
    }
}

test "a grid judged ahead on a copy leaves the state it started from, and the real one follows it" {
    // Oracle: the clock's own run, step by step: a copy run ahead by `propose` and
    // `verdict` alone must land on the times the clock then takes, and the state it was
    // copied from must hold its bytes. Bounds that cut, promote and pass in turn.
    const gpa = testing.allocator;
    const lane: Lane = .{ .end = 10, .print_step = 1, .grid = .of(2), .kind = .ngspice, .method = .trapezoid };
    const breakpoints = [_]f64{ 4, 10 };
    var clock: Clock = try .init(gpa, &.{lane}, &breakpoints, &.{ 0, 2 });
    defer clock.deinit(gpa);
    var columns: [6][1]f64 = undefined;
    const weights: Weights = .{ .current = &columns[0], .previous = &columns[1], .before = &columns[2], .slope = &columns[3], .predict = &columns[4], .bend = &columns[5] };
    const outcomes = [_]Outcome{ .{ .converged = true, .bound = 1, .promoted = 1 }, .{ .converged = true, .bound = 1e-3, .promoted = 5e-3 }, .{ .converged = false, .bound = 0, .promoted = 0 } };
    for (0..40) |round| {
        if (!clock.running()) break;
        const before = clock.states.get(0);
        var ahead = before;
        for (0..3) |k| {
            if (ahead.status != .running) break;
            ahead, _ = propose(lane, &breakpoints, ahead);
            ahead, _ = verdict(lane, &breakpoints, ahead, outcomes[(round + k) % outcomes.len]);
        }
        try testing.expectEqual(before.time, clock.column(.time)[0]);
        try testing.expectEqual(before.proposed, clock.column(.proposed)[0]);
        for (0..3) |k| {
            if (!clock.running()) break;
            clock.attempt(weights);
            var result: [1]Result = undefined;
            clock.settle(outcomes[(round + k) % outcomes.len ..][0..1], &result);
        }
        try testing.expectEqual(ahead.time, clock.column(.time)[0]);
        try testing.expectEqual(ahead.taken, clock.column(.taken)[0]);
        try testing.expectEqual(ahead.rejected, clock.column(.rejected)[0]);
    }
}
