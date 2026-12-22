//! The time-grid policy, kept apart from the integrator: ngspice's grid,
//! the incumbent's. Per lane, the charge history of every row with the
//! rates and steps that produced it, the order each lane integrated at and
//! the accuracy options in; the largest step the truncation error allows
//! out (`bounds`, ngspice's `CKTterr` and `CKTtrunc`). Then, per lane and
//! with no arithmetic over rows, dctran.c's rules: whether a converged step
//! stands, the next step and order (`judge`), the cut after a Newton
//! failure (`afterFailure`), the first step (`firstStep`), the restart
//! after a breakpoint (`afterLanding`) and the floor under which a run
//! ends (`floor`). The policy reads only an integrator's order and error
//! constant (`coefficients.Method`); breakpoints and a partition's bound
//! clip the step it proposes (`events.breakpoints.clip`). The bound runs
//! per row on the rows' summed charges, not per device charge state
//! (docs/DECISIONS.md T3). TR-BDF2 brings its own estimate
//! (`step_machine.zig`).
//! Cites: build brief 4.7 ("keep the integrator separate from the
//! time-grid policy"); ngspice `cktterr.c`, `ckttrunc.c`, `dctran.c` and
//! `traninit.c` through the `spice-engine` skill's NUMERICS.md ("Local
//! truncation error", "Breakpoints"); ESpice `development`
//! `src/analysis/tran/integrator.zig` (`stepBound`, `minDel`),
//! `Sim.zig` (`end`, `floorRetry`) and `sim_init.zig` (the first step) at
//! a5364cd (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const History = struct`: the charges, rates and steps the bound reads.
//! - `pub const Verdict = struct`: one lane's outcome of a converged step.
//! - `pub const Grid = struct`: the run's constants of ngspice's grid.
//!     - `pub fn of(step_max: f64) Grid`
//! - `pub fn bounds(method: coefficients.Method, orders: []const u8, history: History, accuracy: core.Accuracy, out: []f64, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn judge(order: u8, step: f64, bound: f64, promoted: f64, first: bool) Verdict`
//! - `pub fn afterFailure(step: f64) Verdict`
//! - `pub fn stepMax(asked: f64, print_step: f64, end: f64) f64`
//! - `pub fn firstStep(print_step: f64, end: f64, grid: Grid, first_breakpoint: f64) f64`
//! - `pub fn afterLanding(next: f64, saved: f64, gap: f64, grid: Grid) f64`
//! - `pub fn floor(step: f64, last: f64, grid: Grid) ?f64`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const coefficients = @import("coefficients.zig");
const groups = @import("../groups.zig");
const elements = @import("elements.zig");
const laneIndex = core.lanes.laneIndex;
const Lanes = core.lanes.Lanes;

/// What ngspice's bound reads of one step, per row and lane.
pub const History = struct {
    /// `charges[k][laneIndex(row, lane, lane_count)]`: the charge `k` points back,
    /// `k = 0` the step's new point.
    charges: [4][]const f64,
    /// `rates[k]`: `dq/dt` at the new point (`k = 0`) and the one before,
    /// each by the method that made it (ngspice's companion currents); or
    /// null, for a bound that only guides a guess, where the charges' own
    /// differences stand in and no rate is known yet.
    rates: ?[2][]const f64,
    /// `steps[k][lane]`: the step `k` back, `k = 0` the step just taken.
    steps: [3][]const f64,
    lane_count: u32,
};

/// One lane's outcome of a step.
pub const Verdict = struct {
    /// Whether the step stands; a rejected one is taken again at `next`.
    accept: bool,
    /// The next step, in seconds, before breakpoints and bounds clip it.
    next: f64,
    /// The order the next step integrates at: 1 is backward Euler.
    order: u8,
};

/// The constants of ngspice's grid for one run, from its largest step.
pub const Grid = struct {
    /// The longest step, in seconds (`tmax`).
    step_max: f64,
    /// The shortest step a run may take (`delmin`, `1e-11 tmax`).
    step_min: f64,
    /// Breakpoints closer than this are one (`CKTminBreak`, ten `delmin`).
    merge: f64,

    /// The grid of a run whose longest step is `step_max` (ngspice
    /// `traninit.c` and `dctran.c`). Asserts a positive, finite step.
    pub fn of(step_max: f64) Grid {
        assert(step_max > 0);
        assert(std.math.isFinite(step_max));
        const step_min = 1e-11 * step_max;
        return .{ .step_max = step_max, .step_min = step_min, .merge = 10 * step_min };
    }
};

/// What `bounds` is asked, as its bodies read it.
const Asked = struct {
    method: coefficients.Method,
    orders: []const u8,
    history: History,
    accuracy: core.Accuracy,
    out: []f64,
};

/// Writes into `out` each lane's bound on its next step: ngspice's
/// `CKTterr` per entry of `history`, the smallest over them, at the lane's order
/// (`orders[lane]`: 1 integrates and is bounded as backward Euler, 2 as
/// `method`). Per entry, with `i` the rates and `q` the charges:
/// `tol = max(abstol + reltol max(|i0|, |i1|), reltol max(|q0|, |q1|,
/// chgtol) / h0)`, `dd` the plain (order + 1)-th divided difference of `q`,
/// `del = trtol tol / max(abstol, constant |dd|)`, its square root at
/// order 2. NaN for a lane where any value read is NaN or infinite, so a
/// non-finite charge is never taken for a small error. Allocates nothing.
/// Asserts one order of 1 or 2 per lane, an order-2 `method`, and planes
/// that hold whole rows.
pub fn bounds(method: coefficients.Method, orders: []const u8, history: History, accuracy: core.Accuracy, out: []f64, pool: *exec.Pool, width: exec.Width) void {
    const lanes = history.lane_count;
    assert(method.order() == 2);
    assert(orders.len == lanes);
    assert(out.len == lanes);
    if (std.debug.runtime_safety) for (orders) |order| assert(order == 1 or order == 2);
    for (history.charges) |plane| assert(plane.len == history.charges[0].len);
    if (history.rates) |rates| for (rates) |plane| assert(plane.len == history.charges[0].len);
    for (history.steps) |plane| assert(plane.len == lanes);
    assert(history.charges[0].len % lanes == 0);
    const context: Asked = .{ .method = method, .orders = orders, .history = history, .accuracy = accuracy, .out = out };
    // One lane: its rows go through whole vectors, and the smallest bound of
    // a vector is the smallest of its rows, in any order.
    if (lanes == 1) return switch (width) {
        inline else => |w| {
            const W = comptime w.lanes();
            const rows = history.charges[0].len;
            const wide = boundGroup(elements.Group(W, .entries), context, 0, 0, rows / W * W, .{ std.math.inf(f64), 0 });
            const smallest, const poison = if (W == 1) wide else .{ @reduce(.Min, wide[0]), @reduce(.Add, wide[1]) };
            const found = boundGroup(elements.Group(1, .entries), context, 0, rows / W * W, rows, .{ smallest, poison });
            finish(Lanes(f64, 1), context, 0, found);
        },
    };
    groups.run(pool, width, lanes, &context, struct {
        fn group(comptime F: type, shared: *const Asked, first: usize) void {
            finish(F, shared.*, first, boundGroup(elements.Group(F.width, .lanes), shared.*, first, 0, shared.history.charges[0].len / shared.history.lane_count, .{ std.math.inf(f64), 0 }));
        }
    }.group);
}

/// ngspice's verdict on a converged step of `step` seconds at `order`,
/// from its bound at that order and, at order 1, at order 2 (`promoted`,
/// unread otherwise). The first step after the operating point skips the
/// truncation test and repeats. Otherwise the step stands when the bound,
/// `min(2 step, bound)`, exceeds 0.9 of it; a rejected step is taken again
/// at the bound and the same order, or at an eighth and order 1 when the
/// bound is NaN. An accepted order-1 step moves to order 2 when that
/// order's bound exceeds 1.05 of the step, and that bound is the next step
/// whichever order follows (`dctran.c`). Asserts a positive step and an
/// order of 1 or 2.
pub fn judge(order: u8, step: f64, bound: f64, promoted: f64, first: bool) Verdict {
    assert(step > 0);
    assert(order == 1 or order == 2);
    if (first) return .{ .accept = true, .next = step, .order = order };
    if (std.math.isNan(bound)) return afterFailure(step);
    const next = @min(2 * step, bound);
    if (!(next > 0.9 * step)) return .{ .accept = false, .next = next, .order = order };
    if (order == 2 or std.math.isNan(promoted)) return .{ .accept = true, .next = next, .order = order };
    const raised = @min(2 * step, promoted);
    return .{ .accept = true, .next = raised, .order = if (raised > 1.05 * step) 2 else 1 };
}

/// ngspice's retry after Newton did not converge on a step of `step`
/// seconds: an eighth of it, at order 1. Asserts a positive step.
pub fn afterFailure(step: f64) Verdict {
    assert(step > 0);
    const verdict: Verdict = .{ .accept = false, .next = step / 8, .order = 1 };
    assert(verdict.next < step);
    return verdict;
}

/// A run's longest step in seconds: `asked`, or for 0 ngspice's
/// `min(print_step, end / 50)`.
pub fn stepMax(asked: f64, print_step: f64, end: f64) f64 {
    assert(print_step > 0);
    assert(end > 0);
    return if (asked > 0) asked else @min(print_step, end / 50);
}

/// ngspice's first step of a run to `end` printed every `print_step`:
/// `min(print_step, end / 100) / 10`, at most the grid's longest step and
/// a tenth of the way to the first breakpoint, then a tenth of that
/// (`dctran.c`, the first time through its breakpoint branch). Asserts
/// positive times.
pub fn firstStep(print_step: f64, end: f64, grid: Grid, first_breakpoint: f64) f64 {
    assert(print_step > 0);
    assert(end > 0);
    assert(first_breakpoint > 0);
    const step = @min(@min(print_step, end / 100) / 10, grid.step_max, 0.1 * first_breakpoint) / 10;
    assert(step > 0);
    return @max(step, 2 * grid.step_min);
}

/// The next step after a step that landed on a breakpoint: order 1, and at
/// most a tenth of the smaller of `saved` (the step proposed before it was
/// clipped onto the breakpoint) and `gap` (the time to the next one), but
/// not under twice the shortest step (`dctran.c`). Asserts positive steps.
pub fn afterLanding(next: f64, saved: f64, gap: f64, grid: Grid) f64 {
    assert(next > 0);
    assert(saved > 0);
    assert(gap > 0);
    return @max(@min(next, 0.1 * @min(saved, gap)), 2 * grid.step_min);
}

/// The step a run takes after a rejection proposed `step` from a step of
/// `last` seconds, or null when the run must end: a proposal under the
/// shortest step is tried once at it, unless `last` was already that short
/// ("timestep too small", ESpice `Sim.floorRetry` after `dctran.c`).
pub fn floor(step: f64, last: f64, grid: Grid) ?f64 {
    assert(last > 0);
    if (step >= grid.step_min) return step;
    if (last > grid.step_min) return grid.step_min;
    return null;
}

// ---- private ----

/// The smallest `del` of `bounds` before its root over the rows `from ..
/// to`, for the lanes a vector of `G` starts at `first`, and a value that is
/// NaN once any value read is NaN or infinite: `@min` would drop a NaN.
/// `found` starts both in every element.
fn boundGroup(comptime G: type, asked: Asked, first: usize, from: usize, to: usize, found: [2]f64) [2]G.F.V {
    const F = G.F;
    const history = asked.history;
    const accuracy = asked.accuracy;
    const lanes = history.lane_count;
    const second = secondOrder(G, asked.orders, first);
    const h0 = G.perLane(history.steps[0], first);
    const h1 = G.perLane(history.steps[1], first);
    const h2 = G.perLane(history.steps[2], first);
    // cktterr.c's sums of steps, in its order: h0 + h1, h1 + h2, (h1 + h2) + h0.
    const sum01 = h0 + h1;
    const sum12 = h1 + h2;
    const sum012 = sum12 + h0;
    const constant = F.select(second, F.splat(asked.method.errorConstant()), F.splat(coefficients.Method.backward_euler.errorConstant()));
    const reltol = F.splat(accuracy.reltol);
    const abstol = F.splat(accuracy.abstol);
    var smallest = F.splat(found[0]);
    var poison = F.splat(found[1]);
    var row = from;
    while (row < to) : (row += G.step) {
        const at = laneIndex(row, first, lanes);
        const q0 = F.load(history.charges[0], at);
        const q1 = F.load(history.charges[1], at);
        const q2 = F.load(history.charges[2], at);
        const q3 = F.load(history.charges[3], at);
        const newest_difference = (q0 - q1) / h0;
        const first_difference = (q1 - q2) / h1;
        const rate0 = if (history.rates) |rates| F.load(rates[0], at) else newest_difference;
        const rate1 = if (history.rates) |rates| F.load(rates[1], at) else first_difference;
        const current_tolerance = abstol + reltol * @max(@abs(rate0), @abs(rate1));
        const charge_tolerance = reltol * @max(@max(@abs(q0), @abs(q1)), F.splat(accuracy.chgtol)) / h0;
        const tolerance = @max(current_tolerance, charge_tolerance);
        const second_difference = (newest_difference - first_difference) / sum01;
        const third_difference = (second_difference - (first_difference - (q2 - q3) / h2) / sum12) / sum012;
        const difference = F.select(second, third_difference, second_difference);
        const bound = F.splat(accuracy.trtol) * tolerance / @max(abstol, constant * @abs(difference));
        poison += (q0 - q0) + (q1 - q1) + (q2 - q2) + (q3 - q3) + (rate0 - rate0) + (rate1 - rate1);
        poison += F.select(F.cmp(.eq, bound, bound), F.splat(0), bound);
        smallest = @min(smallest, bound);
    }
    return .{ smallest, poison };
}

/// Writes each lane's bound: `found`'s smallest, its root at order 2, or NaN.
fn finish(comptime F: type, asked: Asked, first: usize, found: [2]F.V) void {
    const second = secondOrder(elements.Group(F.width, .lanes), asked.orders, first);
    const rooted = F.select(second, @sqrt(found[0]), found[0]);
    F.store(asked.out, first, F.select(F.cmp(.eq, found[1], found[1]), rooted, F.splat(std.math.nan(f64))));
}

/// The elements of a vector of `G` whose lane is at order 2.
fn secondOrder(comptime G: type, orders: []const u8, first: usize) G.F.Mask {
    if (G.step == G.F.width) return if (orders[first] == 2) G.F.every else G.F.none;
    var mask = G.F.none;
    for (0..G.F.width) |lane| {
        const one = @as(@Int(.unsigned, G.F.width), 1) << @intCast(lane);
        if (orders[first + lane] == 2) mask |= one;
    }
    return mask;
}

// ---- tests ----

const testing = std.testing;

test "the bound is ngspice's on a cubic charge, and its verdict accepts or rejects as dctran.c" {
    // Oracle: a spec example worked by hand from ngspice's formula (the `spice-engine`
    // skill, NUMERICS.md). One row on two lanes, the trapezoid, `q = t^3`, whose third
    // divided difference is 1 on any grid. Lane 0 at t = 1.0, 0.9, 0.75, 0.5: tol =
    // max(1e-12 + 1e-3 * 3, 1e-3 * 1 / 0.1) = 0.01, bound sqrt(7 * 0.01 / 0.08333333333)
    // = 0.91651..., above 0.9 h = 0.09, so accepted with next step min(2h, bound) = 0.2.
    // Lane 1 at t = 4, 1, 0.9, 0.75: tol = 1e-12 + 1e-3 * 48, bound 2.00798... below
    // 0.9 h = 2.7, so rejected with next step the bound.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const lanes = [2][4]f64{ .{ 1.0, 0.9, 0.75, 0.5 }, .{ 4.0, 1.0, 0.9, 0.75 } };
    var charges: [4][2]f64 = undefined;
    var steps: [3][2]f64 = undefined;
    var rates: [2][2]f64 = undefined;
    for (lanes, 0..) |times, lane| {
        for (0..4) |k| charges[k][lane] = times[k] * times[k] * times[k];
        for (0..3) |k| steps[k][lane] = times[k] - times[k + 1];
        for (0..2) |k| rates[k][lane] = 3 * times[k] * times[k];
    }
    const history: History = .{
        .charges = .{ &charges[0], &charges[1], &charges[2], &charges[3] },
        .rates = .{ &rates[0], &rates[1] },
        .steps = .{ &steps[0], &steps[1], &steps[2] },
        .lane_count = 2,
    };
    for ([_]exec.Width{ .w1, .w2 }) |width| {
        var bound: [2]f64 = undefined;
        bounds(.trapezoid, &.{ 2, 2 }, history, .{}, &bound, &pool, width);
        const verdicts = [2]Verdict{ judge(2, steps[0][0], bound[0], bound[0], false), judge(2, steps[0][1], bound[1], bound[1], false) };
        try testing.expect(verdicts[0].accept);
        try testing.expect(!verdicts[1].accept);
        try testing.expectApproxEqAbs(@as(f64, 0.2), verdicts[0].next, 1e-12);
        try testing.expectApproxEqAbs(@as(f64, 2.0079840637428568), verdicts[1].next, 1e-12);
    }
}

test "at order 1 the bound is backward Euler's from the second divided difference" {
    // Oracle: q = t^2 has second divided difference 1 on any grid; at t = 1, 0.5, 0.25
    // with reltol 1e-3 and q0 = 1: tol = max(1e-12 + 1e-3 * 2, 1e-3 / 0.5) = 1e-12 + 2e-3, so the
    // bound is 7 * (1e-12 + 2e-3) / (0.5 * 1), no square root. A NaN charge gives NaN.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const times = [4]f64{ 1, 0.5, 0.25, 0.125 };
    var charges: [4][2]f64 = undefined;
    for (0..4) |k| charges[k] = .{ times[k] * times[k], times[k] * times[k] };
    charges[2][1] = std.math.nan(f64);
    const steps = [3][2]f64{ .{ 0.5, 0.5 }, .{ 0.25, 0.25 }, .{ 0.125, 0.125 } };
    const rates = [2][2]f64{ .{ 2, 2 }, .{ 1, 1 } };
    var bound: [2]f64 = undefined;
    bounds(.trapezoid, &.{ 1, 1 }, .{
        .charges = .{ &charges[0], &charges[1], &charges[2], &charges[3] },
        .rates = .{ &rates[0], &rates[1] },
        .steps = .{ &steps[0], &steps[1], &steps[2] },
        .lane_count = 2,
    }, .{}, &bound, &pool, .w2);
    try testing.expectApproxEqRel(7 * (1e-12 + 2e-3) / 0.5, bound[0], 1e-12);
    try testing.expect(std.math.isNan(bound[1]));
}

test "dctran.c's rules: the first step, promotion, a Newton failure, a landing and the floor" {
    // Oracle: dctran.c's rules as the spice-engine skill transcribes them, worked by hand.
    // The first step repeats untested.
    try testing.expectEqual(Verdict{ .accept = true, .next = 1e-9, .order = 1 }, judge(1, 1e-9, 1e-12, 1e-12, true));
    // Order 1 with an order-2 bound of 3 h: promoted, next min(2 h, 3 h) = 2 h.
    try testing.expectEqual(Verdict{ .accept = true, .next = 2, .order = 2 }, judge(1, 1, 5, 3, false));
    // Order 1 with an order-2 bound of 1.04 h: stays at 1, but the next step is that bound.
    try testing.expectEqual(Verdict{ .accept = true, .next = 1.04, .order = 1 }, judge(1, 1, 5, 1.04, false));
    // A bound of 0.9 h exactly is a rejection (strict), at the bound.
    try testing.expectEqual(Verdict{ .accept = false, .next = 0.9, .order = 2 }, judge(2, 1, 0.9, 0, false));
    try testing.expectEqual(Verdict{ .accept = false, .next = 0.125, .order = 1 }, judge(2, 1, std.math.nan(f64), 0, false));
    try testing.expectEqual(Verdict{ .accept = false, .next = 0.125, .order = 1 }, afterFailure(1));
    const grid: Grid = .of(1e-9);
    try testing.expectEqual(@as(f64, 1e-20), grid.step_min);
    // tstep 1 ns, tstop 100 ns: min(1, 1) / 10 = 0.1 ns, under a tenth of the edge at 5 ns, then / 10.
    try testing.expectApproxEqRel(@as(f64, 1e-11), firstStep(1e-9, 100e-9, grid, 5e-9), 1e-15);
    // After a landing: a tenth of min(saved 4, gap 2).
    try testing.expectEqual(@as(f64, 0.2), afterLanding(1, 4, 2, .of(10)));
    try testing.expectEqual(@as(?f64, 1e-20), floor(1e-21, 1e-15, grid));
    try testing.expectEqual(@as(?f64, null), floor(1e-21, 1e-20, grid));
}
