//! The integrators' coefficient tables. A method, the step and the step
//! before it in; the weights that turn a charge history into `dq/dt` at the
//! new point out, with the method's order and error constant, which are all
//! a time-grid policy reads of an integrator (`policy.zig`). Devices give
//! charges `q(x)`, never `C dv/dt`, so charge is conserved by construction:
//! `dq/dt(t_new) = current q_new + previous q_old + before q_older +
//! slope dq/dt(t_old)`. Backward Euler opens a run and follows every
//! breakpoint; the trapezoid is ngspice's with its `xmu`; Gear-2 is the
//! variable-step BDF2.
//! Cites: ngspice `nicomcof.c` through the `spice-engine` skill's
//! NUMERICS.md ("Companion coefficients", "Local truncation error"); ESpice
//! `development` `src/analysis/tran/integrator.zig` (`coeffs`, `lteCoeff`)
//! at a5364cd (docs/PROVENANCE.md); Nagel 1975 eq. 6.40 (the trapezoid's
//! truncation error).
//!
//! Contents:
//! - `pub const Method = enum(u8)`: backward Euler, the trapezoid, Gear-2.
//!     - `pub fn order(method: Method) u8`
//!     - `pub fn errorConstant(method: Method) f64`
//! - `pub const Weights = struct`: the four weights of one step.
//! - `pub const undamped: f64`: the trapezoid's own share of the rate before.
//! - `pub fn weights(method: Method, damping: f64, step: f64, step_before: f64) Weights`

const std = @import("std");
const assert = std.debug.assert;

/// An integration method of the incumbent combination (build brief 3).
pub const Method = enum(u8) {
    backward_euler,
    trapezoid,
    gear2,

    /// The method's order of accuracy.
    pub fn order(method: Method) u8 {
        return switch (method) {
            .backward_euler => 1,
            .trapezoid, .gear2 => 2,
        };
    }

    /// `C` of the local truncation error `C h^(p+1) q^(p+1)` in the charge
    /// of one step, as ngspice truncates it (`trapCoeff`, `gearCoeff`), not
    /// the exact 1/2, 1/12 and 2/9: ESpice measured that the 4e-11 relative
    /// gap moves LTE-chosen steps off ngspice's grid.
    pub fn errorConstant(method: Method) f64 {
        return switch (method) {
            .backward_euler => 0.5,
            .trapezoid => 0.08333333333,
            .gear2 => 0.2222222222,
        };
    }
};

/// The weights of one step: `dq/dt(t_new) = current q_new + previous q_old
/// + before q_older + slope dq/dt(t_old)`. `current` is also the weight of
/// `C` in the Newton matrix `G + current C`.
pub const Weights = struct {
    current: f64,
    previous: f64,
    before: f64,
    slope: f64,
};

/// The share of a trapezoid's step that goes by the rate before it: ngspice's `xmu`. Under it a ringing from step to step shrinks by
/// `damping / (1 - damping)` each time; at 0 the weights are backward Euler's.
pub const undamped = 0.5;

/// The weights of a step of `step` seconds that follows one of
/// `step_before` seconds (read by Gear-2 only), the trapezoid's with `damping`. Asserts positive steps and a damping up to `undamped`.
pub fn weights(method: Method, damping: f64, step: f64, step_before: f64) Weights {
    assert(damping >= 0 and damping <= undamped);
    assert(step > 0);
    assert(step_before > 0);
    const result: Weights = switch (method) {
        .backward_euler => .{ .current = 1 / step, .previous = -1 / step, .before = 0, .slope = 0 },
        .trapezoid => .{ .current = 1 / step / (1 - damping), .previous = -1 / step / (1 - damping), .before = 0, .slope = -damping / (1 - damping) },
        .gear2 => gear: {
            const ratio = step / step_before;
            const current = (1 + 2 * ratio) / ((1 + ratio) * step);
            const before = ratio * ratio / ((1 + ratio) * step);
            break :gear .{ .current = current, .previous = -current - before, .before = before, .slope = 0 };
        },
    };
    // A constant charge has no rate: the charge weights sum to zero.
    assert(@abs(result.current + result.previous + result.before) <= 4 * std.math.floatEps(f64) * result.current);
    return result;
}

comptime {
    // Four weights, read once per step by every row: one cache line's half.
    assert(@sizeOf(Weights) == 4 * @sizeOf(f64));
}

// ---- tests ----

const testing = std.testing;

/// `dq/dt` at a step's new point by its weights.
fn rate(w: Weights, q_new: f64, q_old: f64, q_older: f64, rate_old: f64) f64 {
    return w.current * q_new + w.previous * q_old + w.before * q_older + w.slope * rate_old;
}

/// One step of the scalar test equation `dq/dt = g(t)` from exact history:
/// the charge the method gives at `t + h`, for the error-constant test.
fn oneStep(method: Method, h: f64, q_old: f64, q_older: f64, g_new: f64, g_old: f64) f64 {
    const w = weights(method, undamped, h, h);
    // current q_new + previous q_old + before q_older + slope g_old = g_new.
    return (g_new - w.previous * q_old - w.before * q_older - w.slope * g_old) / w.current;
}

test "each method's one-step charge error is its error constant times h^(p+1) times q^(p+1)" {
    // Oracle: q(t) = t^(p+1), whose (p+1)-th derivative is (p+1)! everywhere, so the
    // local truncation error of one step from exact history is exactly
    // C h^(p+1) (p+1)! (Nagel eq. 6.40 for the trapezoid). Measured from the weights
    // alone and compared with ngspice's truncated constants at their 1e-9 accuracy.
    const h = 1e-2;
    const t: f64 = 0.3;
    for (std.enums.values(Method)) |method| {
        const p: f64 = @floatFromInt(method.order());
        const exponent = p + 1;
        const q = struct {
            fn at(x: f64, e: f64) f64 {
                return std.math.pow(f64, x, e);
            }
            fn rateAt(x: f64, e: f64) f64 {
                return e * std.math.pow(f64, x, e - 1);
            }
        };
        const got = oneStep(method, h, q.at(t, exponent), q.at(t - h, exponent), q.rateAt(t + h, exponent), q.rateAt(t, exponent));
        const factorial: f64 = if (method.order() == 1) 2 else 6;
        const measured = @abs(got - q.at(t + h, exponent)) / (std.math.pow(f64, h, exponent) * factorial);
        try testing.expectApproxEqRel(method.errorConstant(), measured, 1e-6);
    }
}

/// The voltage of `C dv/dt + v / R = 0` from `v(0) = 1` at `end`, integrated
/// in charge form with `method` over `steps` steps, alternating `stretch`
/// times and `2 - stretch` times the mean step. The first step is backward
/// Euler, as after a breakpoint.
fn rcDecay(method: Method, steps: u32, end: f64, stretch: f64) f64 {
    const resistance: f64 = 2e3;
    const capacitance: f64 = 1e-6;
    const mean = end / @as(f64, @floatFromInt(steps));
    var v: f64 = 1;
    var q_old: f64 = capacitance * v;
    var q_older: f64 = q_old;
    var rate_old: f64 = -v / resistance;
    var step_before: f64 = mean;
    for (0..steps) |k| {
        const step = mean * if (k % 2 == 0) stretch else 2 - stretch;
        const w = weights(if (k == 0) .backward_euler else method, undamped, step, step_before);
        // v / R + rate = 0 with rate = current C v + history.
        const history = w.previous * q_old + w.before * q_older + w.slope * rate_old;
        v = -history / (1 / resistance + w.current * capacitance);
        const q_new = capacitance * v;
        rate_old = rate(w, q_new, q_old, q_older, rate_old);
        q_older = q_old;
        q_old = q_new;
        step_before = step;
    }
    return v;
}

/// The capacitor voltage of a series RLC ringing down from `v(0) = 1`,
/// `i(0) = 0`, at `end`, integrated in charge form over `steps` equal steps.
/// Unknowns `x = (v, i)`, charges `q = (C v, L i)`, currents
/// `f = (-i, v + R i)`; each step solves its 2x2 system by Cramer's rule.
fn rlcRing(method: Method, steps: u32, end: f64) f64 {
    const resistance: f64 = 2.0;
    const inductance: f64 = 1e-3;
    const capacitance: f64 = 1e-6;
    const h = end / @as(f64, @floatFromInt(steps));
    var x = [2]f64{ 1, 0 };
    var q_old = [2]f64{ capacitance, 0 };
    var q_older = q_old;
    var rate_old = [2]f64{ x[1], -(x[0] + resistance * x[1]) };
    for (0..steps) |k| {
        const w = weights(if (k == 0) .backward_euler else method, undamped, h, h);
        var history: [2]f64 = undefined;
        for (&history, q_old, q_older, rate_old) |*row, old, older, slope| row.* = w.previous * old + w.before * older + w.slope * slope;
        // [current C, -1; 1, current L + R] x = -history.
        const a = [2][2]f64{ .{ w.current * capacitance, -1 }, .{ 1, w.current * inductance + resistance } };
        const det = a[0][0] * a[1][1] - a[0][1] * a[1][0];
        x = .{ (-history[0] * a[1][1] + history[1] * a[0][1]) / det, (-history[1] * a[0][0] + history[0] * a[1][0]) / det };
        const q_new = [2]f64{ capacitance * x[0], inductance * x[1] };
        for (&rate_old, q_new, q_old, q_older) |*slope, new, old, older| slope.* = rate(w, new, old, older, slope.*);
        q_older = q_old;
        q_old = q_new;
    }
    return x[0];
}

/// log2 of the error ratio between `steps` and `2 * steps` steps: the order the method shows.
fn observedOrder(exact: f64, coarse: f64, fine: f64) f64 {
    return std.math.log2(@abs(coarse - exact) / @abs(fine - exact));
}

test "observed order on an RC decay: 2 for the trapezoid and Gear-2 on even and uneven grids" {
    // Oracle: the closed form v(t) = exp(-t / RC); the order is read from the errors at
    // 200, 400 and 800 steps. The asymptotic order is 2 for both methods; the band
    // [1.9, 2.1] is what the finite steps leave of it.
    const end = 4e-3;
    const exact = @exp(-end / (2e3 * 1e-6));
    for ([_]Method{ .trapezoid, .gear2 }) |method| {
        for ([_]f64{ 1, 1.2 }) |stretch| {
            const orders = [2]f64{
                observedOrder(exact, rcDecay(method, 200, end, stretch), rcDecay(method, 400, end, stretch)),
                observedOrder(exact, rcDecay(method, 400, end, stretch), rcDecay(method, 800, end, stretch)),
            };
            for (orders) |order| {
                try testing.expect(order > 1.9);
                try testing.expect(order < 2.1);
            }
        }
    }
    // Backward Euler alone shows order 1: the opening step is not what the test measures.
    const euler = observedOrder(exact, rcDecay(.backward_euler, 400, end, 1), rcDecay(.backward_euler, 800, end, 1));
    try testing.expect(euler > 0.95);
    try testing.expect(euler < 1.05);
}

test "observed order on a ringing RLC: 2 for the trapezoid and Gear-2" {
    // Oracle: the closed form of the underdamped series RLC with v(0) = 1, i(0) = 0:
    // v(t) = exp(-a t) (cos(w t) + (a / w) sin(w t)), a = R / 2L, w = sqrt(1 / LC - a^2).
    const end: f64 = 1e-3;
    const decay: f64 = 2.0 / (2 * 1e-3);
    const frequency = @sqrt(1.0 / (1e-3 * 1e-6) - decay * decay);
    const exact = @exp(-decay * end) * (@cos(frequency * end) + decay / frequency * @sin(frequency * end));
    for ([_]Method{ .trapezoid, .gear2 }) |method| {
        const order = observedOrder(exact, rlcRing(method, 4_000, end), rlcRing(method, 8_000, end));
        try testing.expect(order > 1.9);
        try testing.expect(order < 2.1);
    }
}
