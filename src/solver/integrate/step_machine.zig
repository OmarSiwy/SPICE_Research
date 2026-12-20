//! B5, the step machine: registered item 2 of build brief 2.5, mode class.
//! Its parts, each on a contract of the time loop:
//! - TR-BDF2 steps (`stageWeights`): the trapezoid from `t` to `t + gamma
//!   h`, then Gear-2 over `(t, t + gamma h, t + h)`; with `gamma = 2 -
//!   sqrt 2` both stages weigh `C` by `(2 + sqrt 2) / h`. The estimate reads
//!   only the three rates inside the step (`bounds`), so a breakpoint costs
//!   no order drop and no cut (`clock.Grid.tr_bdf2`, `judge`).
//! - The integrator chosen by cost (`choose`): TR-BDF2 when a step's
//!   overhead `sigma` and a Newton iteration's cost `c` satisfy `sigma
//!   (N_trap - N_tb) > c (I_tb - I_trap)`; the planner admits B5 by the
//!   digital share, which sets `sigma`.
//! - Events on the dense output: a state event is located as a root of the
//!   accepted step's interpolant and checked by one device evaluation
//!   there; a check that passes cuts the step, one that fails rejects it
//!   and aims the next attempt at the event (decision 6.12, owner rule
//!   O-TI: there is no joint solve for the state and the crossing time).
//!   The transient analysis runs this for every integrator.
//! - The defect audit: the residual of the dense output at the two Gauss
//!   points of every accepted step, its charge carried across slabs in the
//!   per-row ledger (`defect.zig`), its worst published with the result.
//! Stage points read committed device state only; a stage never commits,
//! and a rejected step discards (`events.state`).
//!
//! Admitted (`plan.Item.step_machine`): a transient with a digital share
//! and no oscillator hint. Fallback: the trapezoid and Gear-2 on ngspice's
//! grid (`plan.Integrator.trapezoid_gear2`). Oracle (brief 4.10): B5
//! against the trapezoid at matched accuracy; for events, located against
//! landed (`tests/step_machine.zig`).
//!
//! Kill experiment (round 2 `RESEARCH-challengers-v2.md`, B5): ESpice's
//! `d2_plain` and `d2_twin` twins and the RC ladder; dead if the audit
//! misses the ladder failure, or if located events differ from landed ones
//! by more than the deck's tolerance.
//! Cites: build brief 2.5 item 2, 4.7, 4.10 and decision 6.12; Bank et al.,
//! IEEE Trans. ED 32 (1985) and Hosea and Shampine, Appl. Numer. Math. 20
//! (1996), through ESpice `development` `src/analysis/tran/trbdf2.zig` at
//! a5364cd (`gamma`, `err_k`, `estimate`, `stepBound`; docs/PROVENANCE.md);
//! round 2 `x5_step_machine.py` (the cost rule, the defect, the events).
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const gamma: f64`, `pub const error_constant: f64`
//! - `pub const Integrator = enum(u8)`: what the cost rule chooses between.
//! - `pub const Counts = struct`: steps and iterations of each integrator on one deck.
//! - `pub fn choose(overhead: f64, iteration: f64, counts: Counts) Integrator`
//! - `pub const Stage = struct`: the weights of one stage.
//! - `pub fn stageWeights(stage: u8, step: f64, first: bool) Stage`
//! - `pub fn judge(step: f64, bound: f64, first: bool) policy.Verdict`
//! - `pub fn bounds(history: Rates, accuracy: core.Accuracy, out: []f64, pool: *exec.Pool, width: exec.Width) void`
//! - `pub const Rates = struct`: what the estimate reads.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const coefficients = @import("coefficients.zig");
const policy = @import("policy.zig");
const groups = @import("../groups.zig");
const laneIndex = core.lanes.laneIndex;

/// The planner's tag for this item (`plan.Item`).
pub const item = .step_machine;
/// Its class (`plan.Class`): it changes the published time grid.
pub const class = .mode;
/// A transient's codes (A03's box): R1 and R2 for the charge-form residual
/// and both Jacobians, R4 for a consistent start.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .index_one });

/// The stage fraction: the trapezoid covers `gamma h`, Gear-2 the rest.
pub const gamma: f64 = 2.0 - std.math.sqrt2;

/// The local error constant: `LTE = error_constant h^3 q'''` (Hosea and Shampine).
pub const error_constant: f64 = (-3.0 * gamma * gamma + 4.0 * gamma - 2.0) / (12.0 * (2.0 - gamma));

/// The integrators the cost rule chooses between.
pub const Integrator = enum(u8) { trapezoid, tr_bdf2 };

/// Steps and Newton iterations of each integrator on one deck at one accuracy.
pub const Counts = struct { trapezoid_steps: f64, tr_bdf2_steps: f64, trapezoid_iterations: f64, tr_bdf2_iterations: f64 };

/// What a stage weighs: the companion weights on the step's start (the
/// last accepted point, its rate) and on its stage point.
pub const Stage = struct { weights: coefficients.Weights, on_stage: f64 };

/// What the estimate reads per row and lane: the charges at the step's
/// start and end, the rates at the start, the stage point and the end,
/// and each lane's step.
pub const Rates = struct {
    charge_start: []const f64,
    charge_end: []const f64,
    rate_start: []const f64,
    rate_stage: []const f64,
    rate_end: []const f64,
    steps: []const f64,
};

comptime {
    // Both stages weigh C alike: 2 / (gamma h) = (2 - gamma) / ((1 - gamma) h).
    assert(@abs(2.0 / gamma - (2.0 - gamma) / (1.0 - gamma)) < 1e-12);
    assert(error_constant < 0);
}

/// TR-BDF2 when a step's overhead `overhead` times the steps it saves
/// exceeds a Newton iteration's cost `iteration` times the iterations it
/// adds, both from `counts` at matched accuracy; the trapezoid otherwise
/// (round 2 B5). Asserts non-negative costs.
pub fn choose(overhead: f64, iteration: f64, counts: Counts) Integrator {
    assert(overhead >= 0);
    assert(iteration >= 0);
    const saved = overhead * (counts.trapezoid_steps - counts.tr_bdf2_steps);
    const added = iteration * (counts.tr_bdf2_iterations - counts.trapezoid_iterations);
    return if (saved > added) .tr_bdf2 else .trapezoid;
}

/// The weights of `stage` (0, the trapezoid to `gamma step`; 1, Gear-2 to
/// `step`) of a step of `step` seconds. The first step's first stage is
/// backward Euler: at t = 0 no rate is known for the trapezoid to read.
/// Asserts a stage of 0 or 1 and a positive step.
pub fn stageWeights(stage: u8, step: f64, first: bool) Stage {
    assert(stage <= 1);
    assert(step > 0);
    if (stage == 0) {
        const method: coefficients.Method = if (first) .backward_euler else .trapezoid;
        return .{ .weights = coefficients.weights(method, gamma * step, gamma * step), .on_stage = 0 };
    }
    // Gear-2 over (t, t + gamma h, t + h): its previous point is the stage
    // point and the one before it the step's start.
    const bdf2 = coefficients.weights(.gear2, (1 - gamma) * step, gamma * step);
    return .{ .weights = .{ .current = bdf2.current, .previous = bdf2.before, .before = 0, .slope = 0 }, .on_stage = bdf2.previous };
}

/// B5's verdict on a converged step of `step` seconds whose estimate
/// allows `bound`: the first step stands untested and repeats; otherwise it
/// stands when the bound reaches 0.9 of it, next `min(bound, 2 step)`, and
/// is taken again at the bound (an eighth on NaN) when not (ESpice
/// `trbdf2.step`). The order is 2 throughout. Asserts a positive step.
pub fn judge(step: f64, bound: f64, first: bool) policy.Verdict {
    assert(step > 0);
    if (first) return .{ .accept = true, .next = step, .order = 2 };
    if (std.math.isNan(bound)) return policy.afterFailure(step);
    if (!(bound >= 0.9 * step)) return .{ .accept = false, .next = bound, .order = 2 };
    return .{ .accept = true, .next = @min(bound, 2 * step), .order = 2 };
}

/// Writes each lane's bound from its step's three rates: per row the
/// embedded estimate in charge, `est = 2 k h (i_0 / gamma - i_g / (gamma
/// (1 - gamma)) + i_1 / (1 - gamma))` (the second divided difference of the
/// rate over (0, gamma, 1) h, so `k h^3 q''' + O(h^4)`), and
/// `h cbrt(trtol tol / max(abstol, |est| / h))` with ngspice's tolerance on
/// the end's and the start's rates and charges; the smallest over rows.
/// NaN for a lane where a value read is not finite. Allocates nothing.
/// Asserts planes of one length and one step per lane.
pub fn bounds(rates: Rates, accuracy: core.Accuracy, out: []f64, pool: *exec.Pool, width: exec.Width) void {
    const lanes: u32 = @intCast(out.len);
    assert(rates.steps.len == lanes);
    inline for (.{ "charge_start", "charge_end", "rate_start", "rate_stage", "rate_end" }) |field| {
        assert(@field(rates, field).len == rates.charge_start.len);
    }
    assert(rates.charge_start.len % lanes == 0);
    const Context = struct { rates: Rates, accuracy: core.Accuracy, out: []f64 };
    const context: Context = .{ .rates = rates, .accuracy = accuracy, .out = out };
    groups.run(pool, width, lanes, &context, struct {
        fn group(comptime F: type, shared: *const Context, first: usize) void {
            boundGroup(F, shared.rates, shared.accuracy, shared.out, first);
        }
    }.group);
}

// ---- private ----

/// `bounds` for the lanes `first .. first + F.width`, row by row.
fn boundGroup(comptime F: type, rates: Rates, accuracy: core.Accuracy, out: []f64, first: usize) void {
    const lanes = out.len;
    const step = F.load(rates.steps, first);
    const scale = F.splat(2 * error_constant) * step;
    const reltol = F.splat(accuracy.reltol);
    const abstol = F.splat(accuracy.abstol);
    var smallest = F.splat(std.math.inf(f64));
    var poison = F.splat(0);
    for (0..rates.charge_start.len / lanes) |row| {
        const at = laneIndex(row, first, lanes);
        const q0 = F.load(rates.charge_start, at);
        const q1 = F.load(rates.charge_end, at);
        const rate0 = F.load(rates.rate_start, at);
        const rate_g = F.load(rates.rate_stage, at);
        const rate1 = F.load(rates.rate_end, at);
        const estimate = scale * (F.splat(1 / gamma) * rate0 - F.splat(1 / (gamma * (1 - gamma))) * rate_g + F.splat(1 / (1 - gamma)) * rate1);
        const current_tolerance = abstol + reltol * @max(@abs(rate1), @abs(rate0));
        const charge_tolerance = reltol * @max(@max(@abs(q1), @abs(q0)), F.splat(accuracy.chgtol)) / step;
        const tolerance = @max(current_tolerance, charge_tolerance);
        const ratio = F.splat(accuracy.trtol) * tolerance / @max(abstol, @abs(estimate) / step);
        // `cbrt` per lane: no vector form; the bound is read once per step.
        var roots: [F.width]f64 = undefined;
        for (&roots, 0..) |*root, lane| root.* = std.math.cbrt(F.lane(ratio, lane));
        const bound = step * F.load(&roots, 0);
        poison += (q0 - q0) + (q1 - q1) + (rate0 - rate0) + (rate_g - rate_g) + (rate1 - rate1);
        poison += F.select(F.cmp(.eq, bound, bound), F.splat(0), bound);
        smallest = @min(smallest, bound);
    }
    F.store(out, first, F.select(F.cmp(.eq, poison, poison), smallest, F.splat(std.math.nan(f64))));
}

// ---- tests ----

const testing = std.testing;

test "both stages weigh C by (2 + sqrt 2) / h, and each is its method on its own step" {
    // Oracle: Bank et al.'s scaling, worked by hand: 2 / (gamma h) for the trapezoid over
    // gamma h, and Gear-2 over (1 - gamma) h after gamma h, whose weights for q_new, the
    // stage point and the start sum to zero.
    const h = 1e-9;
    const first = stageWeights(0, h, false);
    const second = stageWeights(1, h, false);
    try testing.expectApproxEqRel((2 + std.math.sqrt2) / h, first.weights.current, 1e-14);
    try testing.expectApproxEqRel((2 + std.math.sqrt2) / h, second.weights.current, 1e-14);
    try testing.expectEqual(@as(f64, -1), first.weights.slope);
    try testing.expectApproxEqAbs(@as(f64, 0), second.weights.current + second.weights.previous + second.on_stage, 1e-6 / h);
    // The first step's first stage is backward Euler over gamma h.
    try testing.expectApproxEqRel(1 / (gamma * h), stageWeights(0, h, true).weights.current, 1e-14);
}

test "the estimate is the error constant times h^3 q''' on a cubic charge" {
    // Oracle: q(t) = t^3 has q''' = 6, and its rate 3 t^2 is a quadratic, whose second
    // divided difference over (0, gamma, 1) h the estimate is: so est = 2 k h * h^2 *
    // 3 exactly, and with the charge tolerance binding, bound = h cbrt(trtol tol h / |est|).
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const t: f64 = 2;
    const h: f64 = 0.5;
    const q0 = t * t * t;
    const q1 = (t + h) * (t + h) * (t + h);
    const rate = struct {
        fn at(x: f64) f64 {
            return 3 * x * x;
        }
    };
    var out: [1]f64 = undefined;
    bounds(.{
        .charge_start = &.{q0},
        .charge_end = &.{q1},
        .rate_start = &.{rate.at(t)},
        .rate_stage = &.{rate.at(t + gamma * h)},
        .rate_end = &.{rate.at(t + h)},
        .steps = &.{h},
    }, .{}, &out, &pool, .w1);
    const estimate = @abs(2 * error_constant * h * h * h * 3);
    const tolerance = @max(1e-12 + 1e-3 * rate.at(t + h), 1e-3 * q1 / h);
    try testing.expectApproxEqRel(h * std.math.cbrt(7 * tolerance / (estimate / h)), out[0], 1e-12);
}

test "the cost rule picks TR-BDF2 when its saved steps outweigh its added iterations" {
    // Oracle: round 2's matched-accuracy counts, worked by hand. Edge-dominated: 2.3x
    // fewer steps at parity of iterations, so any overhead picks TR-BDF2. Analog-active:
    // (I_tb - I_trap) / (N_trap - N_tb) = 5, so an overhead of 4 iterations does not.
    try testing.expectEqual(Integrator.tr_bdf2, choose(0.1, 1, .{ .trapezoid_steps = 230, .tr_bdf2_steps = 100, .trapezoid_iterations = 700, .tr_bdf2_iterations = 700 }));
    try testing.expectEqual(Integrator.trapezoid, choose(4, 1, .{ .trapezoid_steps = 160, .tr_bdf2_steps = 100, .trapezoid_iterations = 500, .tr_bdf2_iterations = 800 }));
    try testing.expectEqual(Integrator.tr_bdf2, choose(6, 1, .{ .trapezoid_steps = 160, .tr_bdf2_steps = 100, .trapezoid_iterations = 500, .tr_bdf2_iterations = 800 }));
    try testing.expectEqual(Verdict{ .accept = true, .next = 2, .order = 2 }, judge(1, 3, false));
    try testing.expectEqual(Verdict{ .accept = false, .next = 0.8, .order = 2 }, judge(1, 0.8, false));
}

const Verdict = policy.Verdict;
