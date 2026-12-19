//! Known-gap checks of the time loop: B5 (registered item 2), A6 (item 3),
//! S4 (item 8) and ngspice's time-grid policy. Each check is the test that
//! will hold once its body lands, against a closed form or an independent
//! recursion; while a body is a stub the check fails with its error.
//! Cites: build brief 2.5 items 2, 3 and 8, 4.6, 4.7 and 4.10; ngspice
//! `cktterr.c` through the `spice-engine` skill's NUMERICS.md.
//!
//! Contents:
//! - `pub fn stepMachine(gpa: Allocator) anyerror!void`
//! - `pub fn adjointNoise(gpa: Allocator) anyerror!void`
//! - `pub fn warpedEnvelope(gpa: Allocator) anyerror!void`
//! - `pub fn gridPolicy(gpa: Allocator) anyerror!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const solver = @import("solver");
const integrate = solver.integrate;
const ground = core.circuit.ground;

/// Oracle (brief 4.10, B5 against the trapezoid at matched accuracy): an RC
/// whose source steps from 0 to 1 V at t = 0, `v(t) = 1 - exp(-t / RC)`.
/// B5's worst error over its points must be within 5 reltol of the step's
/// 1 V, its audit finite, and a fixed-step trapezoid (the incumbent's
/// formula, `coefficients.zig`) must need at least as many steps to reach
/// the same worst error.
pub fn stepMachine(gpa: Allocator) anyerror!void {
    const resistance: f64 = 1e3;
    const capacitance: f64 = 1e-9;
    const tau = resistance * capacitance;
    var circuit = try rcCircuit(gpa, resistance, capacitance);
    defer circuit.deinit();
    const out = core.circuit.Circuit.unknownOf(.from(1)).index();
    const points_max = 4_096;
    const times = try gpa.alloc(f64, points_max);
    defer gpa.free(times);
    const values = try gpa.alloc(f64, points_max * circuit.unknown_count);
    defer gpa.free(values);
    var trace: integrate.step_machine.Trace = .{ .times = times, .values = values };
    const accuracy: core.Accuracy = .{};
    try integrate.step_machine.run(gpa, &circuit, .{ .source = 0, .volts = 1, .end = 5 * tau }, accuracy, &trace);
    if (trace.point_count < 2) return error.NoPoints;
    if (!std.math.isFinite(trace.audit)) return error.AuditNotFinite;
    var worst: f64 = 0;
    for (0..trace.point_count) |point| {
        const exact = 1 - @exp(-times[point] / tau);
        worst = @max(worst, @abs(values[point * circuit.unknown_count + out] - exact));
    }
    if (worst > 5 * accuracy.reltol) return error.ErrorAboveTolerance;
    // At most 2^20 steps: a trapezoid that needs more has lost already.
    var steps: u32 = 4;
    while (steps < 1 << 20 and fixedTrapezoidWorst(steps, 5 * tau, tau) > worst) steps *= 2;
    if (trace.point_count - 1 > steps) return error.MoreStepsThanTrapezoid;
}

/// Oracle (brief 4.10, A6 against the covariance recursion): two nodes,
/// `G` not symmetric (a one-way transconductance from node 0 to node 1),
/// two noise currents (node 0 to ground, node 0 to node 1), backward Euler
/// over 200 steps of 1 ns. The forward recursion `P_n = A^-1 ((C/h)
/// P_(n-1) (C/h)^T + sum_k b_k b_k^T S_k / (2h)) A^-T` from `P_0 = 0`
/// gives the variance of node 1 at the last step and each source's share;
/// A6's backward sweep must equal both to 1e-12.
pub fn adjointNoise(gpa: Allocator) anyerror!void {
    const h: f64 = 1e-9;
    const steps = 200;
    const g = [2][2]f64{ .{ 1.5e-3, -0.5e-3 }, .{ 2.5e-3, 1.0e-3 } };
    const c = [2]f64{ 1e-12, 2e-12 };
    const densities = [2]f64{ 1.6e-23, 4e-24 };
    const incidence = [2][2]f64{ .{ 1, 0 }, .{ 1, -1 } };
    var assembly = try densePattern(gpa);
    defer assembly.deinit(gpa);
    const pattern = assembly.pattern;
    var store: integrate.trajectory.Store = try .init(gpa, .{ .steps_max = steps, .slot_count = 4, .source_count = 2, .lane_count = 1 });
    defer store.deinit(gpa);
    var conductance: [4]f64 = undefined;
    var charge: [4]f64 = undefined;
    for (0..2) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        const row = pattern.row_of[slot].index();
        conductance[slot] = g[row][column];
        charge[slot] = if (row == column) c[row] else 0;
    };
    for (0..steps) |step| {
        try store.record(&.{true}, &.{@as(f64, @floatFromInt(step + 1)) * h}, &.{h}, &conductance, &charge, &densities);
    }
    var variances: [1]f64 = undefined;
    var contributions: [2]f64 = undefined;
    try integrate.adjoint_noise.variance(gpa, pattern, &store, .backward_euler, &.{
        .{ .row = .from(0), .return_row = .none },
        .{ .row = .from(0), .return_row = .from(1) },
    }, .{ .output = .from(1), .step = .from(steps - 1) }, &variances, &contributions);

    var total: f64 = 0;
    for (0..2) |source| {
        // The forward covariance recursion with this source alone.
        var p: [2][2]f64 = @splat(@splat(0));
        const a = [2][2]f64{ .{ g[0][0] + c[0] / h, g[0][1] }, .{ g[1][0], g[1][1] + c[1] / h } };
        for (0..steps) |_| {
            var inner: [2][2]f64 = undefined;
            for (0..2) |i| for (0..2) |j| {
                inner[i][j] = (c[i] / h) * p[i][j] * (c[j] / h) + incidence[source][i] * incidence[source][j] * densities[source] / (2 * h);
            };
            p = sandwich(a, inner);
        }
        if (@abs(contributions[source] - p[1][1]) > 1e-12 * p[1][1]) return error.ContributionMoved;
        total += p[1][1];
    }
    if (@abs(variances[0] - total) > 1e-12 * total) return error.VarianceMoved;
}

/// Oracle: a lossy LC tank (L = 1 uH with 0.1 ohm in series, C = 1 nF)
/// started at 1 V rings at `wd = sqrt(1 / LC - a^2)` with its amplitude
/// falling as `exp(-a t)`, `a = r / 2L`, in closed form. At every slow
/// point the envelope's frequency must be `wd` to 1e-3 and the amplitude
/// of the fundamental of the tank voltage `exp(-a t)` to 1e-2.
pub fn warpedEnvelope(gpa: Allocator) anyerror!void {
    const inductance: f64 = 1e-6;
    const series: f64 = 0.1;
    const capacitance: f64 = 1e-9;
    var circuit = try tankCircuit(gpa, inductance, series, capacitance);
    defer circuit.deinit();
    const node = core.circuit.Circuit.unknownOf(.from(0)).index();
    const harmonics = 3;
    const width = 2 * harmonics + 1;
    const points_max = 64;
    const slow_times = try gpa.alloc(f64, points_max);
    defer gpa.free(slow_times);
    const frequencies = try gpa.alloc(f64, points_max);
    defer gpa.free(frequencies);
    const coefficients = try gpa.alloc(f64, points_max * circuit.unknown_count * width);
    defer gpa.free(coefficients);
    var envelope: integrate.warped_envelope.Envelope = .{ .slow_times = slow_times, .frequencies = frequencies, .harmonics = coefficients };
    const start = try gpa.alloc(f64, circuit.unknown_count);
    defer gpa.free(start);
    @memset(start, 0);
    start[node] = 1;
    const decay = series / (2 * inductance);
    const ringing = @sqrt(1 / (inductance * capacitance) - decay * decay);
    try integrate.warped_envelope.run(gpa, &circuit, start, .{
        .harmonics = harmonics,
        .slow_step = 1e-6,
        .slow_end = 20e-6,
        .phase_entry = .from(node),
        .frequency_guess = 3e7,
    }, &envelope);
    if (envelope.point_count < 2) return error.NoEnvelope;
    for (0..envelope.point_count) |point| {
        if (@abs(frequencies[point] - ringing) > 1e-3 * ringing) return error.FrequencyMoved;
        const fundamental = coefficients[(point * circuit.unknown_count + node) * width ..][1..3];
        const amplitude = std.math.hypot(fundamental[0], fundamental[1]);
        const expected = @exp(-decay * slow_times[point]);
        if (@abs(amplitude - expected) > 1e-2 * expected) return error.AmplitudeMoved;
    }
}

/// Oracle: a spec example worked by hand from ngspice's formula (the
/// `spice-engine` skill, NUMERICS.md). One charge state on two lanes, the
/// trapezoid, `q = t^3`, whose third divided difference is 1 on any grid.
/// Lane 0 at t = 1.0, 0.9, 0.75, 0.5: tol = max(1e-12 + 1e-3 * 3, 1e-3 * 1
/// / 0.1) = 0.01, bound sqrt(7 * 0.01 / 0.08333333333) = 0.91651..., above
/// 0.9 h = 0.09, so accepted with next step min(2h, bound) = 0.2. Lane 1 at
/// t = 4, 1, 0.9, 0.75: tol = 1e-12 + 1e-3 * 48, bound 2.00798... below
/// 0.9 h = 2.7, so rejected with next step the bound.
pub fn gridPolicy(gpa: Allocator) anyerror!void {
    _ = gpa;
    const lanes = [2][4]f64{ .{ 1.0, 0.9, 0.75, 0.5 }, .{ 4.0, 1.0, 0.9, 0.75 } };
    var charges: [4][2]f64 = undefined;
    var steps: [3][2]f64 = undefined;
    var rates: [2][2]f64 = undefined;
    for (lanes, 0..) |times, lane| {
        for (0..4) |k| charges[k][lane] = times[k] * times[k] * times[k];
        for (0..3) |k| steps[k][lane] = times[k] - times[k + 1];
        for (0..2) |k| rates[k][lane] = 3 * times[k] * times[k];
    }
    var verdicts: [2]integrate.policy.Verdict = undefined;
    try integrate.policy.judge(.trapezoid, .{
        .charges = .{ &charges[0], &charges[1], &charges[2], &charges[3] },
        .rates = .{ &rates[0], &rates[1] },
        .steps = .{ &steps[0], &steps[1], &steps[2] },
        .lane_count = 2,
    }, .{}, &verdicts);
    if (!verdicts[0].accept or verdicts[1].accept) return error.WrongVerdict;
    if (@abs(verdicts[0].next - 0.2) > 1e-12) return error.WrongNextStep;
    if (@abs(verdicts[1].next - 2.0079840637428568) > 1e-12) return error.WrongNextStep;
}

// ---- private ----

/// A source at node `in` (0 V at its operating point), R from `in` to
/// `out`, C from `out` to ground. Nodes in creation order: `in`, `out`.
fn rcCircuit(gpa: Allocator, resistance: f64, capacitance: f64) !core.circuit.Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .resistors = 1, .capacitors = 1 });
    errdefer b.deinit();
    const in = b.node("in");
    const out = b.node("out");
    b.voltageSource(in, ground, 0);
    b.resistor(in, out, resistance);
    b.capacitor(out, ground, capacitance);
    return b.finish();
}

/// A capacitor from `top` to ground in parallel with an LRS coil.
fn tankCircuit(gpa: Allocator, inductance: f64, series: f64, capacitance: f64) !core.circuit.Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 1, .name_bytes = 4, .capacitors = 1, .batches = 1 });
    errdefer b.deinit();
    const top = b.node("top");
    b.capacitor(top, ground, capacitance);
    const coil = try device.card(&b, .lrs, .{}, 1);
    coil.instance(&b, .{ top, ground }, .{ .l = inductance, .rs = series });
    return b.finish();
}

/// The worst error over the grid of `C dv/dt + (v - 1) / R = 0` from
/// `v(0) = 0` integrated by the trapezoid in `steps` equal steps to `end`,
/// the first step backward Euler, as after a breakpoint.
fn fixedTrapezoidWorst(steps: u32, end: f64, tau: f64) f64 {
    const Scalar = core.lanes.Lanes(f64, 1);
    const h = end / @as(f64, @floatFromInt(steps));
    // In units where R = 1 and C = tau: q = tau v, current v - 1.
    var v: f64 = 0;
    var q_old: f64 = 0;
    var rate_old: f64 = 1;
    var worst: f64 = 0;
    for (0..steps) |k| {
        const w = integrate.coefficients.weights(if (k == 0) .backward_euler else .trapezoid, h, h);
        const history = w.previous * q_old + w.before * q_old + w.slope * rate_old;
        v = (1 - history) / (1 + w.current * tau);
        const q_new = tau * v;
        rate_old = integrate.coefficients.rate(Scalar, w, q_new, q_old, q_old, rate_old);
        q_old = q_new;
        worst = @max(worst, @abs(v - (1 - @exp(-@as(f64, @floatFromInt(k + 1)) * h / tau))));
    }
    return worst;
}

/// `a^-1 m a^-T` for 2 by 2 matrices.
fn sandwich(a: [2][2]f64, m: [2][2]f64) [2][2]f64 {
    const det = a[0][0] * a[1][1] - a[0][1] * a[1][0];
    const inverse = [2][2]f64{ .{ a[1][1] / det, -a[0][1] / det }, .{ -a[1][0] / det, a[0][0] / det } };
    var left: [2][2]f64 = undefined;
    for (0..2) |i| for (0..2) |j| {
        left[i][j] = inverse[i][0] * m[0][j] + inverse[i][1] * m[1][j];
    };
    var result: [2][2]f64 = undefined;
    for (0..2) |i| for (0..2) |j| {
        result[i][j] = left[i][0] * inverse[j][0] + left[i][1] * inverse[j][1];
    };
    return result;
}

/// The full pattern of a 2 by 2 matrix.
fn densePattern(gpa: Allocator) !core.pattern.Assembly {
    return core.pattern.build(gpa, 2, &.{ .from(0), .from(1), .from(0), .from(1) }, &.{ .from(0), .from(0), .from(1), .from(1) });
}
