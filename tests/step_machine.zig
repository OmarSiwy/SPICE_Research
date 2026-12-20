//! Suite: B5, the step machine (registered item 2), against the incumbent.
//! Its accuracy on a closed form and against the trapezoid's fixed steps;
//! steps, Newton iterations and factorisations at matched accuracy on round
//! 2's pulse-train decks; events located on the dense output against the
//! crossings of a tight reference, each event an accepted time; the audit.
//! Cites: build brief 2.5 item 2, 4.7, 4.10 (B5 against the trapezoid at
//! matched accuracy; located events against landed ones) and decision
//! 6.12; round 2 `RESEARCH-challengers-v2.md` B5 and A9 and
//! `x5_step_machine.py` (the decks, the level, the matched-accuracy method).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const sched = @import("sched");
const plan = @import("plan");
const run = @import("run");
const solver = @import("solver");
const analyses = @import("analyses");
const shared_example = @import("shared_example.zig");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;
const coefficients = solver.integrate.coefficients;
const tran = analyses.Module(.tran);

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// One transient run and the integrator the plan is pinned to.
const Run = struct {
    circuit: *const Circuit,
    transient: tran.Params,
    accuracy: core.Accuracy = .{},
    integrator: plan.Integrator,
};

/// What a run gave: its waveform, events and counts, in `arena`.
const Ran = struct { result: core.Result, steps: @import("registry").analysis.Steps, events: []const f64 };

/// One run on a work-precision curve: its error, steps and iterations.
const Point = struct { err: f64, steps: f64, iterations: f64 };

// ---- private ----

fn runOne(gpa: Allocator, arena: Allocator, pool: *exec.Pool, one: Run) !Ran {
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, pool, &ledger, .{
        .circuit = one.circuit,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .tran = &.{one.transient} },
        .accuracy = one.accuracy,
        .machine = &machine,
        .overrides = .{ .integrator = one.integrator },
    });
    try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    return .{ .result = report.results[0], .steps = report.steps[0], .events = report.events[0] };
}

fn time(result: core.Result, point: usize) f64 {
    return result.data[point * result.varnames.len];
}

fn sample(result: core.Result, point: usize, unknown: usize) f64 {
    return result.data[point * result.varnames.len + 1 + unknown];
}

/// The response of an RC of time constant `tau` to a ramp from 0 to 1 over
/// `rise` from t = 0, in closed form.
fn rampResponse(t: f64, tau: f64, rise: f64) f64 {
    const ramp = struct {
        fn at(since: f64, constant: f64, length: f64) f64 {
            return (since - constant * (1 - @exp(-since / constant))) / length;
        }
    };
    if (t <= 0) return 0;
    if (t <= rise) return ramp.at(t, tau, rise);
    return ramp.at(t, tau, rise) - ramp.at(t - rise, tau, rise);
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
        const w = coefficients.weights(if (k == 0) .backward_euler else .trapezoid, h, h);
        const history = w.previous * q_old + w.before * q_old + w.slope * rate_old;
        v = (1 - history) / (1 + w.current * tau);
        const q_new = tau * v;
        rate_old = coefficients.rate(Scalar, w, q_new, q_old, q_old, rate_old);
        q_old = q_new;
        worst = @max(worst, @abs(v - (1 - @exp(-@as(f64, @floatFromInt(k + 1)) * h / tau))));
    }
    return worst;
}

/// The smallest and largest error on a curve.
fn lowest(curve: []const Point) f64 {
    var least: f64 = std.math.inf(f64);
    for (curve) |point| least = @min(least, point.err);
    return least;
}

fn highest(curve: []const Point) f64 {
    var most: f64 = 0;
    for (curve) |point| most = @max(most, point.err);
    return most;
}

/// Steps and iterations at `level` on a curve, linear in log-log between
/// the two runs whose errors bracket it.
fn interpolate(curve: []const Point, level: f64) Point {
    for (curve) |a| for (curve) |b| {
        if (!(a.err >= level and b.err <= level and a.err > b.err)) continue;
        const fraction = @log(a.err / level) / @log(a.err / b.err);
        return .{
            .err = level,
            .steps = a.steps * std.math.pow(f64, b.steps / a.steps, fraction),
            .iterations = a.iterations * std.math.pow(f64, b.iterations / a.iterations, fraction),
        };
    };
    for (curve) |point| if (point.err == level) return point;
    unreachable;
}

/// The shared example driven by round 2's pulse train: 0.9 V to 1.1 V and
/// back, 1 us edges, `period` apart, the first rise at half a period.
fn pulseTrain(gpa: Allocator, period: f64) !Circuit {
    return shared_example.buildDriven(gpa, .reference, .{ .pulse = .{ .low = 0.9, .high = 1.1, .delay = period / 2, .rise = 1e-6, .fall = 1e-6, .width = period / 2 - 1e-6, .period = period } });
}

/// The largest difference in `unknown` between `run` and `reference` at
/// every time the reference also accepted (the edges both land on).
fn errorAtShared(ran: core.Result, reference: core.Result, unknown: usize) f64 {
    var worst: f64 = 0;
    var at: usize = 0;
    for (0..ran.npoints) |point| {
        const t = time(ran, point);
        while (at < reference.npoints and time(reference, at) < t) at += 1;
        if (at < reference.npoints and time(reference, at) == t) worst = @max(worst, @abs(sample(ran, point, unknown) - sample(reference, at, unknown)));
    }
    return worst;
}

// ---- tests ----

test "B5 follows an RC's closed form within 5 reltol, its audit finite, in fewer steps than a fixed trapezoid" {
    // Oracle: an RC whose source ramps from 0 to 1 V over 1 ns has its closed form
    // (`rampResponse`); B5's worst error over its points must be within 5 reltol of the
    // 1 V step, its audit finite, and a fixed-step trapezoid (the incumbent's formula,
    // `coefficients.zig`) must need at least as many steps to reach that error. This
    // was the known gap `step_machine`'s check, written before B5's body.
    const gpa = testing.allocator;
    const tau: f64 = 1e3 * 1e-9;
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .waveform_values = 4, .resistors = 1, .capacitors = 1 });
        errdefer b.deinit();
        const in = b.node("in");
        const out = b.node("out");
        b.voltageWaveform(in, ground, .{ .step = .{ .from = 0, .to = 1, .rise = 1e-9 } });
        b.resistor(in, out, 1e3);
        b.capacitor(out, ground, 1e-9);
        break :built try b.finish();
    };
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const ran = try runOne(gpa, arena.allocator(), &pool, .{ .circuit = &circuit, .transient = .{ .end = 5 * tau, .print_step = tau / 100 }, .integrator = .step_machine });
    try testing.expect(std.math.isFinite(ran.steps.audit));
    var worst: f64 = 0;
    for (0..ran.result.npoints) |point| worst = @max(worst, @abs(sample(ran.result, point, 1) - rampResponse(time(ran.result, point), tau, 1e-9)));
    try testing.expect(worst <= 5 * 1e-3);
    var steps: u32 = 4;
    while (steps < 1 << 20 and fixedTrapezoidWorst(steps, 5 * tau, tau) > worst) steps *= 2;
    try testing.expect(ran.result.npoints - 1 <= steps);
}

test "B5 against the incumbent at matched accuracy on round 2's pulse trains" {
    // Oracle: a reference run of the incumbent at reltol 1e-7; each integrator's error
    // is its largest difference in v(out) from the reference at the times both landed
    // on (the pulse's edges). Over reltol 1e-2 to 1e-4, interpolated in log-log at four
    // errors both reach (round 2's matched-accuracy method): round 2 measured 2.0 to
    // 2.6 times fewer steps for TR-BDF2 where the circuit settles between edges
    // (period 2 ms) and 1.5 to 1.75 where the LC rings through them (200 us), at 0.8
    // to 1.4 times the trapezoid's iterations: TR-BDF2 buys steps, not solves. B5 must
    // take fewer steps on both decks, and fewer than twice the iterations (two stage
    // solves a step, on fewer steps); each Newton iteration factors once, so
    // iterations are factorisations. The ratios it gives are printed for the record.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const out = 4;
    const tolerances = [_]f64{ 1e-2, 1e-3, 1e-4 };
    for ([_]f64{ 2e-3, 200e-6 }) |period| {
        var circuit = try pulseTrain(gpa, period);
        defer circuit.deinit();
        const transient: tran.Params = .{ .end = 4 * period, .print_step = period / 10 };
        const reference = try runOne(gpa, arena.allocator(), &pool, .{ .circuit = &circuit, .transient = transient, .accuracy = .{ .reltol = 1e-7 }, .integrator = .trapezoid_gear2 });
        var curves: [2][tolerances.len]Point = undefined;
        for (&curves, [_]plan.Integrator{ .trapezoid_gear2, .step_machine }) |*curve, integrator| {
            for (curve, tolerances) |*point, reltol| {
                const ran = try runOne(gpa, arena.allocator(), &pool, .{ .circuit = &circuit, .transient = transient, .accuracy = .{ .reltol = reltol }, .integrator = integrator });
                point.* = .{ .err = errorAtShared(ran.result, reference.result, out), .steps = @floatFromInt(ran.steps.accepted), .iterations = @floatFromInt(ran.steps.iterations) };
            }
        }
        const low = @max(lowest(&curves[0]), lowest(&curves[1]));
        const high = @min(highest(&curves[0]), highest(&curves[1]));
        try testing.expect(low < high);
        for (0..4) |k| {
            const level = low * std.math.pow(f64, high / low, @as(f64, @floatFromInt(k)) / 3);
            const trapezoid = interpolate(&curves[0], level);
            const machine_point = interpolate(&curves[1], level);
            std.debug.print("period {e} at error {e}: trapezoid {d:.0} steps {d:.0} iterations, B5 {d:.0} steps {d:.0} iterations: {d:.2}x fewer steps, {d:.2}x the iterations\n", .{ period, level, trapezoid.steps, trapezoid.iterations, machine_point.steps, machine_point.iterations, trapezoid.steps / machine_point.steps, machine_point.iterations / trapezoid.iterations });
            try testing.expect(machine_point.steps < trapezoid.steps);
            try testing.expect(machine_point.iterations < 2 * trapezoid.iterations);
        }
    }
}

test "events located on the dense output match a tight reference's crossings, each an accepted time" {
    // Oracle: the crossings of v(out) through the level midway between its operating
    // points at 0.9 V and 1.1 V in, found by the incumbent at reltol 1e-7 (round 2's
    // event deck, `x5_step_machine.py`). At reltol 1e-3 each integrator must find the
    // same number of events, each within 1 us (the edge) of the reference's, and every
    // event time must be one of the run's accepted times bit for bit: an event is a
    // step cut on its dense output, or a retry landed on it, never a time in between.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const period: f64 = 2e-3;
    var circuit = try pulseTrain(gpa, period);
    defer circuit.deinit();
    const out = 4;
    const levels = levels: {
        var ledger: probe.Ledger = try .init(gpa, 1, 2);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{ .{ .analysis = run.tagOf("op"), .params = 0 }, .{ .analysis = run.tagOf("op"), .params = 1 } },
            .parameters = .{ .op = &.{ .{ .source = .from(1), .volts = 0.9 }, .{ .source = .from(1), .volts = 1.1 } } },
            .machine = &machine,
        });
        break :levels [2]f64{ report.results[0].data[out], report.results[1].data[out] };
    };
    const crossings = [_]tran.Crossing{.{ .node = .from(out), .threshold = (levels[0] + levels[1]) / 2 }};
    const transient: tran.Params = .{ .end = 4 * period, .print_step = period / 10, .crossings = &crossings };
    const reference = try runOne(gpa, arena.allocator(), &pool, .{ .circuit = &circuit, .transient = transient, .accuracy = .{ .reltol = 1e-7 }, .integrator = .trapezoid_gear2 });
    // Edges at every half period from the first rise; the eighth falls at the end.
    try testing.expectEqual(@as(usize, 7), reference.events.len);
    for ([_]plan.Integrator{ .trapezoid_gear2, .step_machine }) |integrator| {
        const ran = try runOne(gpa, arena.allocator(), &pool, .{ .circuit = &circuit, .transient = transient, .accuracy = .{ .reltol = 1e-3 }, .integrator = integrator });
        try testing.expectEqual(reference.events.len, ran.events.len);
        try testing.expectEqual(@as(u32, @intCast(ran.events.len)), ran.steps.events);
        var worst: f64 = 0;
        for (ran.events, reference.events) |event, want| {
            worst = @max(worst, @abs(event - want));
            for (0..ran.result.npoints) |point| {
                if (time(ran.result, point) == event) break;
            } else return error.EventNotAnAcceptedTime;
        }
        std.debug.print("{s}: {d} events, worst {e} s, steps {any}\n", .{ @tagName(integrator), ran.events.len, worst, ran.steps });
        try testing.expect(worst < 1e-6);
    }
}
