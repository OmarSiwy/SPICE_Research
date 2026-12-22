//! Each lane's place on its own time grid, and the incumbent's step
//! control over it: per lane the last accepted time, the step being
//! attempted, the order, the steps taken before, the breakpoints still
//! ahead and whether the lane runs, as one array per field. `propose`
//! turns each running lane's proposed step into an attempt (clipped onto
//! the next breakpoint, `events.breakpoints.clip`) and writes the attempt's
//! companion weights; `settle` takes each attempt's outcome (Newton's
//! verdict and the truncation bounds of `policy.bounds`) and applies
//! ngspice's rules (`policy.judge`, `afterFailure`, `afterLanding`,
//! `floor`), or, on a fixed grid, accepts every converged step. B5's grid
//! takes each step in two stages, the trapezoid to `gamma h` and Gear-2 to
//! `h` (`step_machine.zig`), with its own estimate and no restart after a
//! breakpoint. An event located inside a step its grid accepts either cuts
//! the step there or rejects it and aims the next attempt at the event
//! (`events.locate.Decision`).
//! Lanes are independent: a lane's grid depends on its own values only.
//! Cites: ngspice `dctran.c` (the order, the first step, landing on a
//! breakpoint, the cut after a Newton failure) through the `spice-engine`
//! skill's NUMERICS.md; build brief 4.7 and decision 6.12; ESpice
//! `development` `src/analysis/tran/Sim.zig` (`end`), `host_ops.zig`
//! (`attempt`, the first iterate's factor) and `trbdf2.zig` (`step`,
//! `accept`) at a5364cd (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const Status = enum(u8)`: where a lane stands.
//! - `pub const Grid = enum(u8)`: ngspice's grid, or fixed steps.
//! - `pub const Lane = struct`: what a lane's run is asked for.
//! - `pub const Weights = struct`: the companion weights of every lane's attempt, one column each.
//! - `pub const Outcome = struct`: what one attempt of a lane ended with.
//! - `pub const Result = enum(u8)`: what `settle` did with a lane's attempt.
//!     - `pub fn planesMoved(result: Result) u64`
//! - `pub const Clock = struct`: the grids of a lane batch.
//!     - `pub fn init(gpa: Allocator, lanes: []const Lane, breakpoints: []const f64, starts: []const u32) Allocator.Error!Clock`
//!     - `pub fn deinit(clock: *Clock, gpa: Allocator) void`
//!     - `pub fn running(clock: Clock) bool`
//!     - `pub fn propose(clock: *Clock, weights: Weights) void`
//!     - `pub fn bounds(clock: *const Clock, charges: *const Past, accuracy: core.Accuracy, orders: []u8, out: [2][]f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn settle(clock: *Clock, outcomes: []const Outcome, results: []Result) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const events = @import("events");
const coefficients = @import("coefficients.zig");
const Past = @import("past.zig").Past;
const policy = @import("policy.zig");
const step_machine = @import("step_machine.zig");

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
    /// B5's: each step two stages (`step_machine.zig`), its bound from the
    /// three rates inside the step, no order drop and no cut after a breakpoint.
    tr_bdf2,
};

/// What one lane's run is asked for.
pub const Lane = struct {
    end: f64,
    /// ngspice's print step: it sizes the first step, and is the step of a fixed grid.
    print_step: f64,
    grid: policy.Grid,
    kind: Grid,
    /// The method: the trapezoid or Gear-2, or backward Euler on a fixed grid.
    method: coefficients.Method,
};

/// The companion weights of every lane's attempt (`coefficients.Weights`),
/// one column each, one entry per lane. A lane that does not run keeps
/// the weights of its last attempt.
pub const Weights = struct {
    current: []f64,
    previous: []f64,
    before: []f64,
    slope: []f64,
    /// On the stage point of the step (B5's second stage).
    stage: []f64,
    /// The first iterate's factor, ngspice's MODEINITPRED `xfact`: the
    /// first iterate is the point the attempt starts from plus this times
    /// its difference from the point before (`Past.predict`).
    predict: []f64,
};

/// What one lane's attempt ended with.
pub const Outcome = struct {
    converged: bool,
    /// The truncation bound at the attempt's order (`policy.bounds`).
    bound: f64,
    /// At order 1, the bound at order 2; unread otherwise.
    promoted: f64,
    /// What an event located inside the attempt's step decided.
    event: events.locate.Decision = .none,
};

/// What `settle` did with a lane's attempt.
pub const Result = enum(u8) {
    /// The lane did not run.
    idle,
    /// The attempt stands: its end is the lane's new accepted point.
    accepted,
    /// The attempt is taken again from the last accepted point.
    rejected,
    /// The attempt was a step's first stage: its point is the step's stage
    /// point, and the second stage starts from it.
    staged,

    /// The planes of a past the result moves for its lane (`Past.accept`,
    /// `Past.stage`, `Past.discard`), over two quantities.
    pub fn planesMoved(result: Result) u64 {
        return switch (result) {
            .idle => 0,
            .accepted => 8,
            .staged => 4,
            .rejected => 1,
        };
    }
};

/// The grids of a lane batch, one entry per lane in every column.
/// Invariant: a running lane's `time + step` lies at or before its end.
pub const Clock = struct {
    lanes: []const Lane,
    status: []Status,
    /// The last accepted time, in seconds.
    time: []f64,
    /// The step being attempted.
    step: []f64,
    /// Where the attempt's step ends: `time + step`, or the breakpoint itself
    /// when it lands on one, so a breakpoint is reached bit for bit.
    target: []f64,
    /// The time the attempt solves at: the step's end, or its stage point.
    at: []f64,
    /// A time the lane's next attempt must end on (an event located inside
    /// a rejected step), or NaN.
    aimed: []f64,
    /// Which stage of a two-stage step the attempt is: 0 or 1.
    stage: []u8,
    /// The time of an event the last `settle` completed on the lane: a step
    /// cut at it, or an aimed step that landed on it; NaN otherwise.
    event_time: []f64,
    /// Events completed.
    events: []u32,
    /// The step the next attempt starts from, before any clip.
    proposed: []f64,
    /// The step proposed before the attempt was clipped onto a breakpoint.
    saved: []f64,
    /// Whether the attempt ends on a breakpoint.
    lands: []bool,
    /// The order the attempt integrates at: 1 is backward Euler.
    order: []u8,
    /// The last two accepted steps, newest first (ngspice's `CKTdeltaOld`).
    taken: [2][]f64,
    /// Accepted steps; 0 before the first.
    accepted: []u32,
    /// Rejected attempts.
    rejected: []u32,
    /// Lane `l`'s breakpoints are `breakpoints[starts[l] .. starts[l + 1]]`, its end last.
    breakpoints: []const f64,
    starts: []const u32,
    /// One allocation for every column of floats above.
    memory: []f64,

    /// Starts every lane at t = 0 on its first step (`policy.firstStep`, or
    /// the print step on a fixed grid). `breakpoints` and `starts` are the
    /// caller's and must outlive the clock. Caller owns the clock and frees
    /// it with `deinit`. Asserts each lane's list ascending and ending at its end.
    pub fn init(gpa: Allocator, lanes: []const Lane, breakpoints: []const f64, starts: []const u32) Allocator.Error!Clock {
        const count = lanes.len;
        assert(count >= 1);
        assert(starts.len == count + 1);
        const memory = try gpa.alloc(f64, 10 * count);
        errdefer gpa.free(memory);
        const status = try gpa.alloc(Status, count);
        errdefer gpa.free(status);
        const flags = try gpa.alloc(bool, count);
        errdefer gpa.free(flags);
        const order = try gpa.alloc(u8, 2 * count);
        errdefer gpa.free(order);
        const counts = try gpa.alloc(u32, 3 * count);
        var clock: Clock = .{
            .lanes = lanes,
            .status = status,
            .time = memory[0..count],
            .step = memory[count..][0..count],
            .proposed = memory[2 * count ..][0..count],
            .saved = memory[3 * count ..][0..count],
            .taken = .{ memory[4 * count ..][0..count], memory[5 * count ..][0..count] },
            .target = memory[6 * count ..][0..count],
            .at = memory[7 * count ..][0..count],
            .aimed = memory[8 * count ..][0..count],
            .event_time = memory[9 * count ..][0..count],
            .stage = undefined,
            .lands = flags,
            .order = order[0..count],
            .accepted = counts[0..count],
            .rejected = counts[count..][0..count],
            .events = counts[2 * count ..],
            .breakpoints = breakpoints,
            .starts = starts,
            .memory = memory,
        };
        clock.stage = order[count..];
        @memset(clock.stage, 0);
        @memset(clock.aimed, std.math.nan(f64));
        @memset(status, .running);
        @memset(clock.time, 0);
        @memset(counts, 0);
        @memset(clock.event_time, std.math.nan(f64));
        for (lanes, 0..) |lane, index| {
            const own = breakpoints[starts[index]..starts[index + 1]];
            assert(own.len >= 1);
            assert(own[own.len - 1] == lane.end);
            const first = switch (lane.kind) {
                .ngspice, .tr_bdf2 => policy.firstStep(lane.print_step, lane.end, lane.grid, own[0]),
                .fixed => lane.print_step,
            };
            clock.proposed[index] = first;
            clock.saved[index] = first;
            if (lane.kind != .fixed) assert(lane.method.order() == 2);
            clock.order[index] = if (lane.kind == .fixed and lane.method != .gear2) lane.method.order() else 1;
            // ngspice starts the history of steps at the longest step.
            for (clock.taken) |column| column[index] = lane.grid.step_max;
        }
        return clock;
    }

    /// Frees every column.
    pub fn deinit(clock: *Clock, gpa: Allocator) void {
        assert(clock.memory.len == 10 * clock.status.len);
        gpa.free(clock.memory);
        gpa.free(clock.status);
        gpa.free(clock.lands);
        gpa.free(clock.order.ptr[0 .. 2 * clock.status.len]);
        gpa.free(clock.accepted.ptr[0 .. 3 * clock.status.len]);
        clock.* = undefined;
    }

    /// Whether some lane still runs.
    pub fn running(clock: Clock) bool {
        return std.mem.findScalar(Status, clock.status, .running) != null;
    }

    /// Makes each running lane's attempt from its proposed step: at most
    /// its longest step, clipped onto the next breakpoint (merged within
    /// the grid's `merge`, its end included) or onto the time it is aimed
    /// at, and writes the attempt's weights: backward Euler at order 1,
    /// else the lane's method, from the attempt's step and the last step
    /// taken; on B5's grid, its stage's (`step_machine.stageWeights`).
    /// Writes the first iterate's factor too: the attempt's step over the
    /// last step taken (on B5's grid, the first stage's), the second
    /// stage's over the first's for B5's second stage, 0 before the first
    /// accepted step (ESpice `host_ops.zig` and `trbdf2.zig`).
    /// Asserts that every running lane is short of its end.
    pub fn propose(clock: *Clock, weights: Weights) void {
        for (clock.lanes, 0..) |lane, index| {
            if (clock.status[index] != .running) continue;
            const now = clock.time[index];
            assert(now < lane.end);
            var w: coefficients.Weights = undefined;
            var on_stage: f64 = 0;
            if (clock.stage[index] == 0) {
                const own = clock.breakpoints[clock.starts[index]..clock.starts[index + 1]];
                var clipped = events.breakpoints.clip(now, clock.proposed[index], lane.grid.step_max, own, lane.grid.merge);
                var target = if (clipped.lands) breakpointAfter(own, now, lane.grid.merge) else now + clipped.step;
                const aimed = clock.aimed[index];
                if (aimed < target) {
                    clipped = .{ .step = aimed - now, .lands = true };
                    target = aimed;
                }
                clock.step[index] = clipped.step;
                clock.lands[index] = clipped.lands;
                clock.target[index] = target;
                clock.saved[index] = clock.proposed[index];
            }
            const step = clock.step[index];
            switch (lane.kind) {
                .ngspice, .fixed => {
                    const method: coefficients.Method = if (clock.order[index] == 1) .backward_euler else lane.method;
                    w = coefficients.weights(method, step, clock.taken[0][index]);
                    clock.at[index] = clock.target[index];
                    weights.predict[index] = step / clock.taken[0][index];
                },
                .tr_bdf2 => {
                    const stage = step_machine.stageWeights(clock.stage[index], step, clock.accepted[index] == 0);
                    w = stage.weights;
                    on_stage = stage.on_stage;
                    clock.at[index] = if (clock.stage[index] == 0) now + step_machine.gamma * step else clock.target[index];
                    const gamma = step_machine.gamma;
                    weights.predict[index] = if (clock.stage[index] == 0) gamma * step / clock.taken[0][index] else (1 - gamma) / gamma;
                },
            }
            // Before the first accepted step the point before is the start itself.
            if (clock.accepted[index] == 0 and clock.stage[index] == 0) weights.predict[index] = 0;
            weights.current[index] = w.current;
            weights.previous[index] = w.previous;
            weights.before[index] = w.before;
            weights.slope[index] = w.slope;
            weights.stage[index] = on_stage;
            assert(clock.at[index] <= lane.end + lane.grid.merge);
        }
    }

    /// Each lane's bound on its attempt from the charges' past, into
    /// `out[0]`: B5's from the three rates inside its step on B5's grid,
    /// else ngspice's at the lane's order, with the bound at order 2 into
    /// `out[1]` when some lane is at order 1 (`orders` is the scratch it is
    /// asked at). A batch of backward Euler on a fixed grid reads none.
    /// Allocates nothing. Asserts one entry per lane in every column.
    pub fn bounds(clock: *const Clock, charges: *const Past, accuracy: core.Accuracy, orders: []u8, out: [2][]f64, pool: *exec.Pool, width: exec.Width) void {
        const lanes: u32 = @intCast(clock.lanes.len);
        assert(orders.len == lanes);
        for (out) |column| assert(column.len == lanes);
        const method = clock.lanes[0].method;
        if (clock.lanes[0].kind == .tr_bdf2) return step_machine.bounds(.{
            .charge_start = charges.at[1],
            .charge_end = charges.at[0],
            .rate_start = charges.rates[1],
            .rate_stage = charges.stage_point[1],
            .rate_end = charges.rates[0],
            .steps = clock.step,
        }, accuracy, out[0], pool, width);
        if (method.order() == 1) return;
        const history: policy.History = .{
            .charges = .{ charges.at[0], charges.at[1], charges.at[2], charges.at[3] },
            .rates = .{ charges.rates[0], charges.rates[1] },
            .steps = .{ clock.step, clock.taken[0], clock.taken[1] },
            .lane_count = lanes,
        };
        policy.bounds(method, clock.order, history, accuracy, out[0], pool, width);
        if (std.mem.findScalar(u8, clock.order, 1) == null) return;
        @memset(orders, 2);
        policy.bounds(method, orders, history, accuracy, out[1], pool, width);
    }

    /// Takes each running lane's outcome: an accepted attempt moves the
    /// lane's time, counts, steps taken and order, a rejected one only its
    /// next proposal (`policy`'s rules on ngspice's grid; on a fixed grid
    /// every converged attempt stands). A lane whose proposal falls under
    /// its grid's shortest step twice fails; one that reaches its end is
    /// done. Writes what it did with each lane into `results`.
    /// Asserts one outcome and one result per lane.
    pub fn settle(clock: *Clock, outcomes: []const Outcome, results: []Result) void {
        assert(outcomes.len == clock.lanes.len);
        assert(results.len == clock.lanes.len);
        for (clock.lanes, outcomes, results, 0..) |lane, outcome, *result, index| {
            result.* = .idle;
            clock.event_time[index] = std.math.nan(f64);
            if (clock.status[index] != .running) continue;
            const step = clock.step[index];
            const first = clock.accepted[index] == 0;
            if (lane.kind == .tr_bdf2 and clock.stage[index] == 0 and outcome.converged) {
                clock.stage[index] = 1;
                result.* = .staged;
                continue;
            }
            clock.stage[index] = 0;
            var verdict: policy.Verdict = switch (lane.kind) {
                .ngspice => if (outcome.converged) policy.judge(clock.order[index], step, outcome.bound, outcome.promoted, first) else policy.afterFailure(step),
                .fixed => if (outcome.converged) .{ .accept = true, .next = lane.print_step, .order = lane.method.order() } else policy.afterFailure(step),
                .tr_bdf2 => if (outcome.converged) step_machine.judge(step, outcome.bound, first) else policy.afterFailure(step),
            };
            // An event inside a step that stands either ends it there or sends it back.
            if (verdict.accept) switch (outcome.event) {
                .none => {},
                .cut => |theta| {
                    clock.target[index] = clock.time[index] + theta * step;
                    clock.step[index] = clock.target[index] - clock.time[index];
                    clock.lands[index] = true;
                    clock.saved[index] = step;
                    clock.event_time[index] = clock.target[index];
                },
                .reject_and_clip => |theta| {
                    verdict = .{ .accept = false, .next = theta * step, .order = verdict.order };
                    clock.aimed[index] = clock.time[index] + theta * step;
                },
            };
            result.* = if (verdict.accept) .accepted else .rejected;
            if (!verdict.accept) {
                clock.rejected[index] += 1;
                clock.order[index] = verdict.order;
                const next = policy.floor(verdict.next, step, lane.grid) orelse {
                    clock.status[index] = .failed;
                    continue;
                };
                clock.proposed[index] = next;
                continue;
            }
            clock.time[index] = clock.target[index];
            clock.accepted[index] += 1;
            clock.taken[1][index] = clock.taken[0][index];
            clock.taken[0][index] = clock.step[index];
            clock.order[index] = verdict.order;
            var next = @min(verdict.next, lane.grid.step_max);
            if (clock.time[index] == clock.aimed[index]) {
                clock.aimed[index] = std.math.nan(f64);
                clock.event_time[index] = clock.time[index];
            }
            if (!std.math.isNan(clock.event_time[index])) clock.events[index] += 1;
            if (clock.lands[index]) switch (lane.kind) {
                .ngspice => {
                    const own = clock.breakpoints[clock.starts[index]..clock.starts[index + 1]];
                    clock.order[index] = 1;
                    const gap = if (clock.time[index] < lane.end) breakpointAfter(own, clock.time[index], lane.grid.merge) - clock.time[index] else next;
                    next = policy.afterLanding(next, clock.saved[index], gap, lane.grid);
                },
                .fixed => {},
                // B5 takes back the step the clip saved: no restart.
                .tr_bdf2 => next = @min(clock.saved[index], lane.grid.step_max),
            };
            if (clock.time[index] >= lane.end - lane.grid.merge) clock.status[index] = .done;
            clock.proposed[index] = next;
        }
    }
};

// ---- private ----

/// The first breakpoint past `now` by more than `merge`. Asserts there is
/// one: a running lane's end is its last breakpoint.
fn breakpointAfter(breakpoints: []const f64, now: f64, merge: f64) f64 {
    const next = std.sort.partitionPoint(f64, breakpoints, now + merge, struct {
        fn reached(time: f64, breakpoint: f64) bool {
            return breakpoint <= time;
        }
    }.reached);
    assert(next < breakpoints.len);
    return breakpoints[next];
}

// ---- tests ----

const testing = std.testing;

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
    const weights: Weights = .{ .current = &columns[0], .previous = &columns[1], .before = &columns[2], .slope = &columns[3], .stage = &columns[4], .predict = &columns[5] };
    try testing.expectApproxEqRel(@as(f64, 1e-3), clock.proposed[0], 1e-15);
    var landed_at_four = false;
    for (0..200) |_| {
        if (!clock.running()) break;
        clock.propose(weights);
        // Order 1 integrates by backward Euler, order 2 by the trapezoid.
        try testing.expectEqual(if (clock.order[0] == 1) 1 / clock.step[0] else 2 / clock.step[0], columns[0][0]);
        const lands = clock.lands[0];
        var result: [1]Result = undefined;
        clock.settle(&.{.{ .converged = true, .bound = 1e9, .promoted = 1e9 }}, &result);
        try testing.expectEqual(Result.accepted, result[0]);
        if (lands and clock.time[0] == 4) {
            landed_at_four = true;
            try testing.expectEqual(@as(u8, 1), clock.order[0]);
            try testing.expect(clock.proposed[0] <= 0.1 * 6);
        }
    }
    try testing.expect(landed_at_four);
    try testing.expectEqual(Status.done, clock.status[0]);
    try testing.expectEqual(@as(f64, 10), clock.time[0]);
}

test "a lane that keeps failing Newton fails under the shortest step; its neighbour is untouched" {
    // Oracle: each failure divides the step by 8 (dctran.c); from 1e-3 s the step falls
    // under delmin = 1e-11 * 2 after 9 failures, is tried once at delmin, then fails.
    const gpa = testing.allocator;
    const lane: Lane = .{ .end = 10, .print_step = 1, .grid = .of(2), .kind = .ngspice, .method = .gear2 };
    var clock: Clock = try .init(gpa, &.{ lane, lane }, &.{ 10, 10 }, &.{ 0, 1, 2 });
    defer clock.deinit(gpa);
    var columns: [6][2]f64 = undefined;
    const weights: Weights = .{ .current = &columns[0], .previous = &columns[1], .before = &columns[2], .slope = &columns[3], .stage = &columns[4], .predict = &columns[5] };
    var attempts: u32 = 0;
    while (clock.status[0] == .running) : (attempts += 1) {
        clock.propose(weights);
        var results: [2]Result = undefined;
        clock.settle(&.{ .{ .converged = false, .bound = 0, .promoted = 0 }, .{ .converged = true, .bound = 1e9, .promoted = 1e9 } }, &results);
        try testing.expect(results[0] != .accepted);
        try testing.expect(attempts < 64);
    }
    try testing.expectEqual(Status.failed, clock.status[0]);
    try testing.expectEqual(@as(u32, 0), clock.accepted[0]);
    try testing.expect(clock.accepted[1] >= attempts);
}
