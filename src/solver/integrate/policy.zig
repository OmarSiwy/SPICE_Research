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
//! (docs/DECISIONS.md T3).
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
//! - `pub const look_every`: how many accepted steps pass between two looks at the way covered.
//! - `pub const Grid = struct`: the run's constants of ngspice's grid.
//!     - `pub fn of(step_max: f64) Grid`
//! - `pub fn bounds(method: coefficients.Method, orders: []const u8, history: History, accuracy: core.Accuracy, out: []f64, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn judge(order: u8, step: f64, bound: f64, promoted: f64, first: bool) Verdict`
//! - `pub fn afterFailure(step: f64) Verdict`
//! - `pub fn stepMax(asked: f64, print_step: f64, end: f64) f64`
//! - `pub fn firstStep(print_step: f64, end: f64, grid: Grid, first_breakpoint: f64) f64`
//! - `pub fn afterLanding(next: f64, saved: f64, gap: f64, grid: Grid) f64`
//! - `pub fn isSteppable(step_max: f64, end: f64) bool`
//! - `pub fn creeps(way: f64, grid: Grid) bool`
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

/// Accepted steps between two looks at how far a run has come (`creeps`).
pub const look_every = 10_000;

/// The constants of ngspice's grid for one run, from its largest step.
pub const Grid = struct {
    /// The longest step, in seconds (`tmax`).
    step_max: f64,
    /// The shortest step a run may take (`delmin`, `1e-11 tmax`).
    step_min: f64,
    /// The rest before a breakpoint that a step is stretched over (`CKTminBreak`, ten `delmin`).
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

/// Stretches that one lane's rows are bounded in, at most.
const stretches_max = 64;

/// What `boundGroup` allows its products for their roundings, of what they
/// were formed from: 32 units in the last place of one.
const slack = 32 * std.math.floatEps(f64) / 2;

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
    if (lanes == 1) return boundsAlone(context, pool, width);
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
/// (`dctran.c`, the first time through its breakpoint branch); but not under twice
/// the shortest step, unless a tenth of the way is, as behind any breakpoint (`afterLanding`). Asserts
/// positive times.
pub fn firstStep(print_step: f64, end: f64, grid: Grid, first_breakpoint: f64) f64 {
    assert(print_step > 0);
    assert(end > 0);
    assert(first_breakpoint > 0);
    const step = @min(@min(print_step, end / 100) / 10, grid.step_max, 0.1 * first_breakpoint) / 10;
    assert(step > 0);
    return @max(step, @min(2 * grid.step_min, 0.1 * first_breakpoint));
}

/// The next step after a step that landed on a breakpoint: order 1, and at
/// most a tenth of the smaller of `saved` (the step proposed before it was
/// clipped onto the breakpoint) and `gap` (the time to the next one), but
/// not under twice the shortest step (`dctran.c`) unless the tenth of `gap` is: a source is a straight line up to there, and of all it
/// brings this step alone takes the end value for the whole (DECISIONS SC23). Asserts positive steps.
pub fn afterLanding(next: f64, saved: f64, gap: f64, grid: Grid) f64 {
    assert(next > 0);
    assert(saved > 0);
    assert(gap > 0);
    return @max(@min(next, 0.1 * @min(saved, gap)), @min(2 * grid.step_min, 0.1 * gap));
}

/// Whether a run to `end` can be stepped through at a longest step of `step_max`: such a step still moves the time at the
/// end, and the shortest step that goes with it is a normal number. Not whether the shortest one moves it: in a run of 1 s at
/// steps of 1 us it does not, and never needs to (DECISIONS SC21).
pub fn isSteppable(step_max: f64, end: f64) bool {
    return step_max > 0 and end + step_max > end and std.math.isNormal(1e-11 * step_max);
}

/// Whether a run that came `way` seconds in `look_every` accepted steps finds no answer where it is and ends as if at its shortest
/// step. Its steps then come to less than 1e-18 s each, where nothing in a circuit moves, and to less than a millionth of the longest,
/// for a run of scaled units may be that short itself; or in a run so long that its shortest step is not far below that, to
/// about that one. Not to more of them: in a run of 1 s 20 are what fast logic takes (DECISIONS SC19).
pub fn creeps(way: f64, grid: Grid) bool {
    return way < look_every * @max(@min(1e-18, 1e-6 * grid.step_max), 1.1 * grid.step_min);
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

/// `bounds` of a batch of one lane: its rows go through whole vectors, and
/// in stretches across the pool. The smallest bound is that of the smallest
/// of every stretch and vector, in any order.
fn boundsAlone(asked: Asked, pool: *exec.Pool, width: exec.Width) void {
    const rows = asked.history.charges[0].len;
    const Context = struct { asked: Asked, stretch: usize, found: [stretches_max][2]f64 };
    var context: Context = .{ .asked = asked, .stretch = @max(exec.chunk_len, std.mem.alignForward(usize, @divCeil(rows, stretches_max), exec.chunk_len)), .found = undefined };
    const count: u32 = @intCast(@divCeil(rows, context.stretch));
    assert(count <= stretches_max);
    switch (width.built()) {
        inline else => |w| pool.run(count, &context, struct {
            fn chunk(shared: *Context, index: u32, _: u32) void {
                const W = comptime w.lanes();
                const first = index * shared.stretch;
                const end = @min(shared.asked.history.charges[0].len, first + shared.stretch);
                const wide_end = first + (end - first) / W * W;
                const wide = boundGroup(elements.Group(W, .entries), shared.asked, 0, first, wide_end, .{ std.math.inf(f64), 0 });
                const smallest, const poison = if (W == 1) wide else .{ @reduce(.Min, wide[0]), @reduce(.Add, wide[1]) };
                shared.found[index] = boundGroup(elements.Group(1, .entries), shared.asked, 0, wide_end, end, .{ smallest, poison });
            }
        }.chunk),
    }
    var found: [2]f64 = .{ std.math.inf(f64), 0 };
    for (context.found[0..count]) |one| found = .{ @min(found[0], one[0]), found[1] + one[1] };
    finish(Lanes(f64, 1), asked, 0, found);
}

/// The smallest `del` of `bounds` before its root over the rows `from ..
/// to`, for the lanes a vector of `G` starts at `first`, and a value that is
/// NaN once any value read is NaN or infinite: `@min` would drop a NaN.
/// `found` starts both in every element.
///
/// Only the smallest is wanted and nearly every row's bound is far over it,
/// so a vector's divisions are done only where one of its rows may go under
/// the smallest so far. That is asked by products with the steps' inverses:
/// a difference so formed lies within `slack` of the sum of what it was
/// formed from of the divided one, some 12 roundings where it allows 32, and a tolerance
/// within `slack` of itself; the question is false on a NaN and near overflow, which are divided.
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
    const one = F.splat(1);
    const inverse: [3]F.V = .{ one / h0, one / h1, one / h2 };
    const inverse01 = one / sum01;
    const inverse12 = one / sum12;
    const inverse012 = one / sum012;
    var row = from;
    while (row < to) : (row += G.step) {
        const at = laneIndex(row, first, lanes);
        const q0 = F.load(history.charges[0], at);
        const q1 = F.load(history.charges[1], at);
        const q2 = F.load(history.charges[2], at);
        const q3 = F.load(history.charges[3], at);
        poison += (q0 - q0) + (q1 - q1) + (q2 - q2) + (q3 - q3);
        const charge = reltol * @max(@max(@abs(q0), @abs(q1)), F.splat(accuracy.chgtol));
        const near0 = (q0 - q1) * inverse[0];
        const near1 = (q1 - q2) * inverse[1];
        const near2 = (q2 - q3) * inverse[2];
        const rate0 = if (history.rates) |rates| F.load(rates[0], at) else near0;
        const rate1 = if (history.rates) |rates| F.load(rates[1], at) else near1;
        poison += (rate0 - rate0) + (rate1 - rate1);
        const near_second = (near0 - near1) * inverse01;
        const near_third = (near_second - (near1 - near2) * inverse12) * inverse012;
        const sum_second = (@abs(near0) + @abs(near1)) * inverse01;
        const sum_third = (sum_second + (@abs(near1) + @abs(near2)) * inverse12) * inverse012;
        const sum = F.select(second, sum_third, sum_second);
        const most = @abs(F.select(second, near_third, near_second)) + F.splat(slack) * sum;
        const least = F.splat(accuracy.trtol * (1 - slack)) * @max(abstol + reltol * @max(@abs(rate0), @abs(rate1)), charge * inverse[0]);
        const over = F.both(F.cmp(.gt, least, smallest * @max(abstol, constant * most)), F.cmp(.lt, sum, F.splat(1e290)));
        if (F.all(over)) continue;

        const newest_difference = (q0 - q1) / h0;
        const first_difference = (q1 - q2) / h1;
        const rates: [2]F.V = if (history.rates != null) .{ rate0, rate1 } else .{ newest_difference, first_difference };
        const tolerance = @max(abstol + reltol * @max(@abs(rates[0]), @abs(rates[1])), charge / h0);
        const second_difference = (newest_difference - first_difference) / sum01;
        const third_difference = (second_difference - (first_difference - (q2 - q3) / h2) / sum12) / sum012;
        const difference = F.select(second, third_difference, second_difference);
        const bound = F.splat(accuracy.trtol) * tolerance / @max(abstol, constant * @abs(difference));
        poison += F.select(F.cmp(.eq, bound, bound), F.splat(0), bound);
        smallest = @min(smallest, bound);
        // One lane's rows are held to the smallest of them all.
        if (G.step > 1) smallest = F.splat(@reduce(.Min, smallest));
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

test "a run is refused where its longest step is no number beside its end, and no ordinary one is" {
    // Oracle: by hand, the table of docs/DECISIONS.md SC21: numbers next to 1 lie 2.2e-16 apart, and the least normal one is 2.2e-308.
    for ([_]struct { f64, f64, f64, bool }{
        .{ 1e-9, 1e-300, 0, false },    .{ 1e-300, 1e-6, 0, false }, .{ 1e-9, 1e-6, 1e-300, false },   .{ 1e-9, 1, 1e-17, false },
        .{ 1e-6, 1, 1e-6, true },       .{ 1e-9, 1e-3, 1e-9, true }, .{ 1e-9, 1.000001, 1e-9, true },
        .{ 1e-22, 4e-18, 1e-22, true }, .{ 1e-21, 2e-17, 0, true },  .{ 5e-19, 2e-14, 5e-19, true },
    }) |case| {
        const print_step, const end, const asked, const expected = case;
        errdefer std.debug.print("{e} {e} {e}\n", .{ print_step, end, asked });
        try testing.expectEqual(expected, isSteppable(stepMax(asked, print_step, end), end));
    }
}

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

/// `cktterr.c` on one charge of one lane, division by division: its `del` before the root.
fn plainBound(history: History, order: u8, accuracy: core.Accuracy, at: usize, lane: usize) f64 {
    var h: [3]f64 = undefined;
    for (&h, history.steps) |*step, column| step.* = column[lane];
    var q: [4]f64 = undefined;
    for (&q, history.charges) |*value, plane| value.* = plane[at];
    const first = [3]f64{ (q[0] - q[1]) / h[0], (q[1] - q[2]) / h[1], (q[2] - q[3]) / h[2] };
    const second = [2]f64{ (first[0] - first[1]) / (h[0] + h[1]), (first[1] - first[2]) / (h[1] + h[2]) };
    const third = (second[0] - second[1]) / ((h[1] + h[2]) + h[0]);
    const rates = if (history.rates) |known| [2]f64{ known[0][at], known[1][at] } else first[0..2].*;
    const tolerance = @max(accuracy.abstol + accuracy.reltol * @max(@abs(rates[0]), @abs(rates[1])), accuracy.reltol * @max(@max(@abs(q[0]), @abs(q[1])), accuracy.chgtol) / h[0]);
    const constant = if (order == 2) coefficients.Method.errorConstant(.trapezoid) else coefficients.Method.errorConstant(.backward_euler);
    return accuracy.trtol * tolerance / @max(accuracy.abstol, constant * @abs(if (order == 2) third else second[0]));
}

test "the smallest bound has the bits of every row divided out, whatever the lanes, the width and the workers" {
    // Oracle: a reference implementation of the formula, one row at a time, the smallest
    // kept. Charges of 1e-18 to 1e-12 C that hardly move, so that the differences cancel to
    // rounding, among some that do; steps of unequal lengths; lengths around a vector and over
    // several stretches; rows alike in all but the last bits of their rates, so that a screen
    // that allows too little for rounding drops the smallest; one NaN and one infinity in turn.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xb0);
    const random = prng.random();
    for ([_]u32{ 1, 3 }) |lanes| for ([_]usize{ 1, 7, 8, 1000, 3 * exec.chunk_len + 5 }) |rows| for (0..20) |round| {
        const count = rows * lanes;
        const memory = try gpa.alloc(f64, 6 * count);
        defer gpa.free(memory);
        var steps: [3][3]f64 = undefined;
        for (&steps) |*column| for (column) |*step| {
            step.* = 1e-12 * (0.1 + random.float(f64));
        };
        const alike = round >= 6;
        var curve: [4]f64 = undefined;
        for (&curve) |*charge| charge.* = 1e-15 * random.float(f64);
        for (0..rows) |row| for (0..lanes) |lane| {
            const at = laneIndex(row, lane, lanes);
            const size = std.math.pow(f64, 10, -18 + 6 * random.float(f64));
            const moves: f64 = if (random.uintLessThan(u8, 8) == 0) 1e-2 else 1e-15;
            for (0..4) |k| memory[k * count + at] = if (alike) curve[k] else size * (1 + moves * random.float(f64));
            for (4..6) |k| memory[k * count + at] = if (alike) 1 + std.math.floatEps(f64) * @as(f64, @floatFromInt(random.uintLessThan(u8, 16))) else 1e12 * size * moves * random.float(f64);
        };
        if (round == 4) memory[random.uintLessThan(usize, 6 * count)] = std.math.nan(f64);
        if (round == 5) memory[random.uintLessThan(usize, 6 * count)] = -std.math.inf(f64);
        const history: History = .{
            .charges = .{ memory[0..count], memory[count..][0..count], memory[2 * count ..][0..count], memory[3 * count ..][0..count] },
            .rates = if (alike or round % 2 == 0) .{ memory[4 * count ..][0..count], memory[5 * count ..][0..count] } else null,
            .steps = .{ steps[0][0..lanes], steps[1][0..lanes], steps[2][0..lanes] },
            .lane_count = lanes,
        };
        const orders = [3]u8{ if (round % 3 == 0) 1 else 2, 2, 1 };
        var want: [3]f64 = @splat(std.math.inf(f64));
        for (0..lanes) |lane| {
            var lost = false;
            for (0..rows) |row| {
                const at = laneIndex(row, lane, lanes);
                const bound = plainBound(history, orders[lane], .{}, at, lane);
                for (0..if (history.rates == null) 4 else 6) |k| lost = lost or !std.math.isFinite(memory[k * count + at]);
                lost = lost or std.math.isNan(bound);
                want[lane] = @min(want[lane], bound);
            }
            if (orders[lane] == 2) want[lane] = @sqrt(want[lane]);
            if (lost) want[lane] = std.math.nan(f64);
        }
        for ([_]u32{ 1, 3 }) |workers| for (std.enums.values(exec.Width)) |width| {
            var pool: exec.Pool = try .init(gpa, testing.io, workers);
            defer pool.deinit(gpa);
            var got: [3]f64 = undefined;
            bounds(.trapezoid, orders[0..lanes], history, .{}, got[0..lanes], &pool, width);
            for (want[0..lanes], got[0..lanes]) |expected, found| {
                if (std.math.isNan(expected)) try testing.expect(std.math.isNan(found)) else try testing.expectEqual(@as(u64, @bitCast(expected)), @as(u64, @bitCast(found)));
            }
        };
    };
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
    // Twice the shortest step of 1e-10 s, but a tenth of the way to a corner nearer than twenty of those.
    try testing.expectApproxEqRel(@as(f64, 2e-10), afterLanding(1, 1e-12, 1e-8, .of(10)), 1e-12);
    try testing.expectApproxEqRel(@as(f64, 1e-11), afterLanding(1, 1e-12, 1e-10, .of(10)), 1e-12);
    try testing.expectEqual(@as(?f64, 1e-20), floor(1e-21, 1e-15, grid));
    try testing.expectEqual(@as(?f64, null), floor(1e-21, 1e-20, grid));
}
