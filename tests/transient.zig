//! Suite: the transient analysis through the spine. Closed forms (an RC
//! step, a ringing RLC), the observed order of each integrator inside the
//! loop, the research collection's hand-worked transient of the shared
//! example, charge conservation on a floating capacitor network,
//! breakpoints landed bit for bit, crossings located as events, lanes
//! against their runs alone and one worker against several.
//! Cites: circuit-sim-by-hand `analyses/03-transient.md` sections 2 and 3
//! and `scripts/models.py` (`tran`), through `tests/fixtures/transient.zon`;
//! ngspice `dctran.c` through the `spice-engine` skill, step 4; build brief
//! 4.7 and 4.10.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const sched = @import("sched");
const plan = @import("plan");
const run = @import("run");
const integrate = @import("integrate");
const analyses = @import("analyses");
const shared_example = @import("shared_example.zig");
const fixture = @import("fixtures/transient.zon");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;
const op = analyses.Module(.op);
const tran = analyses.Module(.tran);

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// A session of transients: each lane's operating point first, then its transient.
const Session = struct {
    circuit: *const Circuit,
    points: []const op.Params = &.{.{}},
    transients: []const tran.Params,
    accuracy: core.Accuracy = .{},
    overrides: plan.Overrides = .{},
};

// ---- private ----

/// Runs one query per transient row (and the operating points they name)
/// and returns the report, which lives in `arena`.
fn runTransients(gpa: Allocator, arena: Allocator, pool: *exec.Pool, session: Session) !run.Report {
    const queries = try arena.alloc(core.Query, session.transients.len);
    for (queries, 0..) |*query, row| query.* = .{ .analysis = run.tagOf("tran"), .params = @intCast(row) };
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), @intCast(queries.len * 2));
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, pool, &ledger, .{
        .circuit = session.circuit,
        .queries = queries,
        .parameters = .{ .op = session.points, .tran = session.transients },
        .accuracy = session.accuracy,
        .machine = &machine,
        .overrides = session.overrides,
    });
}

/// `value` of unknown `unknown` at point `point` of a transient result.
fn sample(result: core.Result, point: usize, unknown: usize) f64 {
    return result.data[point * result.varnames.len + 1 + unknown];
}

fn time(result: core.Result, point: usize) f64 {
    return result.data[point * result.varnames.len];
}

/// A source at `in` ramping from 0 to 1 V over `rise` after `delay`, R from
/// `in` to `out` and C from `out` to ground. Nodes: `in`, `out`.
fn rcCircuit(gpa: Allocator, resistance: f64, capacitance: f64, delay: f64, rise: f64) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .waveform_values = 4, .resistors = 1, .capacitors = 1 });
    errdefer b.deinit();
    const in = b.node("in");
    const out = b.node("out");
    b.voltageWaveform(in, ground, .{ .step = .{ .from = 0, .to = 1, .delay = delay, .rise = rise } });
    b.resistor(in, out, resistance);
    b.capacitor(out, ground, capacitance);
    return b.finish();
}

/// The closed-form response of an RC of time constant `tau` to a ramp from
/// 0 to 1 over `rise` starting at `delay`: the unit ramp's response
/// `(s - tau (1 - exp(-s / tau))) / rise`, minus itself delayed by `rise`.
fn rampResponse(t: f64, tau: f64, delay: f64, rise: f64) f64 {
    const s = t - delay;
    if (s <= 0) return 0;
    const ramp = struct {
        fn at(since: f64, constant: f64, length: f64) f64 {
            return (since - constant * (1 - @exp(-since / constant))) / length;
        }
    };
    if (s <= rise) return ramp.at(s, tau, rise);
    return ramp.at(s, tau, rise) - ramp.at(s - rise, tau, rise);
}

/// A tank: `top` to ground through a capacitor and through an LRS coil.
/// Unknowns: `top`, then the coil's current.
fn tankCircuit(gpa: Allocator, inductance: f64, series: f64, capacitance: f64) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 1, .name_bytes = 4, .capacitors = 1, .batches = 1 });
    errdefer b.deinit();
    const top = b.node("top");
    b.capacitor(top, ground, capacitance);
    const coil = try device.card(&b, .lrs, .{}, 1);
    coil.instance(&b, .{ top, ground }, .{ .l = inductance, .rs = series });
    return b.finish();
}

test "an RC driven by a ramp follows its closed form within its tolerance, tighter as reltol falls" {
    // Oracle: the closed form of `rampResponse`. ngspice's charge tolerance is reltol q /
    // h (cktterr.c), so its bound makes h^3 proportional to reltol and the trapezoid's
    // error, of order h^2, goes as reltol^(2/3): the worst error over the accepted
    // points must lie between 0.7 and 3 times reltol^(2/3) of the 1 V swing (measured
    // 1.4 to 1.8) and fall with reltol.
    const gpa = testing.allocator;
    const tau = 1e3 * 1e-9;
    const delay = 1e-6;
    const rise = 1e-8;
    var circuit = try rcCircuit(gpa, 1e3, 1e-9, delay, rise);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var previous: f64 = std.math.inf(f64);
    for ([_]f64{ 1e-3, 1e-4, 1e-5 }) |reltol| {
        const report = try runTransients(gpa, arena.allocator(), &pool, .{
            .circuit = &circuit,
            .transients = &.{.{ .end = 6e-6, .print_step = 1e-7, .step_max = 1e-6 }},
            .accuracy = .{ .reltol = reltol },
        });
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        const result = report.results[0];
        var worst: f64 = 0;
        for (0..result.npoints) |point| {
            const t = time(result, point);
            const exact = rampResponse(t, tau, delay, rise);
            worst = @max(worst, @abs(sample(result, point, 1) - exact));
        }
        // The same law as the ringing RLC's below: 1.4 to 1.8 times reltol^(2/3), measured.
        try testing.expect(worst < 3 * std.math.pow(f64, reltol, 2.0 / 3.0));
        try testing.expect(worst > 0.7 * std.math.pow(f64, reltol, 2.0 / 3.0));
        try testing.expect(worst < previous);
        previous = worst;
    }
}

test "a linear transient refactors exactly when its step weight changes and solves again only then, whatever its models are, and one with a nonlinear device every iteration" {
    // Oracle: the loop's own record of the step weight changing, the attempts that
    // restamped the companion (`Steps.restamps`), a comparison of other code; and its
    // Newton iterations. The RC's matrix is `G + w C`: its factor stands within an attempt
    // and across attempts of one step size (the step held at `step_max` once the ramp
    // has passed), so it refactors once per restamp and far less often than it iterates.
    // Linear algebra gives the count of its solves: one lands on an attempt's solution, and
    // a second tells of the factor, so each new factor has one (DECISIONS SC16).
    // So is the matrix of a tank whose coil is a model of constant partials, alone and
    // behind a controlled source, a production model: `i = gm v` has no other slope. A
    // cubic conductance across the tank moves its matrix with the iterate, so that one
    // refactors every iteration. The results stay within the closed forms' tolerance
    // of the tests beside this one (not repeated here).
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();

    var rc = try rcCircuit(gpa, 1e3, 1e-9, 1e-6, 1e-8);
    defer rc.deinit();
    const linear = try runTransients(gpa, arena.allocator(), &pool, .{
        .circuit = &rc,
        .transients = &.{.{ .end = 20e-6, .print_step = 1e-7, .step_max = 2e-7 }},
    });
    try testing.expectEqual(sched.Status.complete, linear.statuses[0]);
    const held = linear.steps[0];
    try testing.expectEqual(held.restamps, held.factors);
    try testing.expect(held.restamps >= 1);
    try testing.expect(2 * held.factors < held.iterations);
    try testing.expectEqual(held.accepted + held.rejected + held.factors, held.iterations);

    for ([_]?device.Kind{ null, .vccs, .cubic }) |beside| {
        var tank = built: {
            var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 1, .name_bytes = 4, .capacitors = 1, .batches = 2 });
            errdefer b.deinit();
            const top = b.node("top");
            b.capacitor(top, ground, 1e-9);
            const coil = try device.card(&b, .lrs, .{}, 1);
            coil.instance(&b, .{ top, ground }, .{ .l = 1e-6, .rs = 0.1 });
            if (beside == .cubic) {
                const active = try device.card(&b, .cubic, .{}, 1);
                active.instance(&b, .{ top, ground }, .{ .g1 = 1e-3, .g3 = 1e-3 });
            } else if (beside == .vccs) {
                const words = try device.prepare(gpa, .vccs, &.{.{ .name = "gain", .value = 1e-3 }}, &.{});
                defer gpa.free(words);
                const load = try device.productionCard(&b, .vccs, words, 1);
                try load.instance(&b, &.{ top, ground, top, ground }, &.{});
            }
            break :built try b.finish();
        };
        defer tank.deinit();
        const report = try runTransients(gpa, arena.allocator(), &pool, .{
            .circuit = &tank,
            .transients = &.{.{ .end = 1e-6, .print_step = 1e-9, .step_max = 5e-8, .start = .{ .initial = &.{ 1, 0 } } }},
        });
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        const steps = report.steps[0];
        try testing.expectEqual(if (beside == .cubic) steps.iterations else steps.restamps, steps.factors);
        try testing.expectEqual(beside == .cubic, steps.factors == steps.iterations);
    }
}

test "the shared example's first ten steps are the collection's hand-worked runs, for each method" {
    // Oracle: tests/fixtures/transient.zon, written by the collection's own
    // `models.tran` (BE, TR and Gear-2 at h = 2 us, the input ramping 1.0 to 1.1 V over
    // the first 2 us, Newton to 1e-13). Both sides converge Newton far below the
    // methods' own error, so they agree to 1e-9 of each value plus 1e-12, and the
    // methods differ from each other by 1e-3 to 1e-2: the comparison sees the method.
    const gpa = testing.allocator;
    var circuit = try shared_example.buildDriven(gpa, .reference, .{ .step = .{ .from = 1.0, .to = 1.1, .rise = 2e-6 } });
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const unknowns = [4]usize{ 2, 3, 4, 7 };
    const tight: core.Accuracy = .{ .reltol = 1e-11, .vntol = 1e-14, .abstol = 1e-17, .itl4 = 50 };
    const runs = .{ .{ .backward_euler, fixture.backward_euler }, .{ .trapezoid, fixture.trapezoid }, .{ .gear2, fixture.gear2 } };
    inline for (runs) |entry| {
        const report = try runTransients(gpa, arena.allocator(), &pool, .{
            .circuit = &circuit,
            .transients = &.{.{ .end = 10 * fixture.step, .print_step = fixture.step, .grid = .fixed, .method = entry[0] }},
            .accuracy = tight,
        });
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        const result = report.results[0];
        try testing.expectEqual(@as(usize, 11), result.npoints);
        inline for (entry[1], 0..) |expected, point| {
            try testing.expectApproxEqAbs(@as(f64, @floatFromInt(point)) * fixture.step, time(result, point), 1e-18);
            inline for (expected, unknowns) |value, unknown| {
                try testing.expectApproxEqAbs(value, sample(result, point, unknown), 1e-9 * @abs(value) + 1e-12);
            }
        }
    }
}

test "a ringing RLC started from initial values follows its closed form, tighter as reltol falls" {
    // Oracle: the series RLC from v(0) = 1 V, i(0) = 0 (ngspice's `uic`) rings as
    // v(t) = exp(-a t) (cos w t + (a / w) sin w t), a = R / 2L, w = sqrt(1 / LC - a^2).
    // Five periods; the worst error over the accepted points must follow ngspice's
    // control law, 30 to 80 times reltol^(2/3) of the 1 V amplitude, and fall with reltol.
    const gpa = testing.allocator;
    const inductance: f64 = 1e-6;
    const series: f64 = 1.0;
    const capacitance: f64 = 1e-9;
    var circuit = try tankCircuit(gpa, inductance, series, capacitance);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const decay = series / (2 * inductance);
    const frequency = @sqrt(1 / (inductance * capacitance) - decay * decay);
    var previous: f64 = std.math.inf(f64);
    for ([_]f64{ 1e-4, 1e-5, 1e-6, 1e-7 }) |reltol| {
        const report = try runTransients(gpa, arena.allocator(), &pool, .{
            .circuit = &circuit,
            .transients = &.{.{ .end = 1e-6, .print_step = 1e-9, .step_max = 5e-8, .start = .{ .initial = &.{ 1, 0 } } }},
            .accuracy = .{ .reltol = reltol },
        });
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        const result = report.results[0];
        var worst: f64 = 0;
        for (0..result.npoints) |point| {
            const t = time(result, point);
            const exact = @exp(-decay * t) * (@cos(frequency * t) + decay / frequency * @sin(frequency * t));
            worst = @max(worst, @abs(sample(result, point, 0) - exact));
        }
        // ngspice's bound makes h^3 proportional to reltol (its charge tolerance is
        // reltol q / h) and the trapezoid's phase error grows as h^2, so the error
        // goes as reltol^(2/3): measured 55 times it at 1e-4 to 1e-7.
        try testing.expect(worst < 80 * std.math.pow(f64, reltol, 2.0 / 3.0));
        try testing.expect(worst > 30 * std.math.pow(f64, reltol, 2.0 / 3.0));
        try testing.expect(worst < previous);
        previous = worst;
    }
}

test "observed order inside the loop: 1 for backward Euler, 2 for the trapezoid and Gear-2" {
    // Oracle: an RC (tau = 1 us) driven by sin(w t) with w tau = 1 from rest has the
    // closed form v(t) = (sin w t - cos w t + exp(-t / tau)) / 2. On fixed grids of 100,
    // 200 and 400 steps to 4 us the error at the end falls as h^p; log2 of successive
    // ratios is p within the band finite steps leave.
    const gpa = testing.allocator;
    const tau: f64 = 1e-6;
    const omega = 1 / tau;
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .waveform_values = 6, .resistors = 1, .capacitors = 1 });
        errdefer b.deinit();
        const in = b.node("in");
        const out = b.node("out");
        b.voltageWaveform(in, ground, .{ .sine = .{ .offset = 0, .amplitude = 1, .frequency = omega / (2 * std.math.pi) } });
        b.resistor(in, out, 1e3);
        b.capacitor(out, ground, 1e-9);
        break :built try b.finish();
    };
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const end = 4e-6;
    const exact = (@sin(omega * end) - @cos(omega * end) + @exp(-end / tau)) / 2;
    const tight: core.Accuracy = .{ .reltol = 1e-11, .vntol = 1e-14, .abstol = 1e-17, .itl4 = 50 };
    for ([_]struct { method: integrate.coefficients.Method, order: f64 }{
        .{ .method = .backward_euler, .order = 1 },
        .{ .method = .trapezoid, .order = 2 },
        .{ .method = .gear2, .order = 2 },
    }) |case| {
        var errors: [3]f64 = undefined;
        for (&errors, [_]f64{ 100, 200, 400 }) |*err, steps| {
            const report = try runTransients(gpa, arena.allocator(), &pool, .{
                .circuit = &circuit,
                .transients = &.{.{ .end = end, .print_step = end / steps, .grid = .fixed, .method = case.method }},
                .accuracy = tight,
            });
            const result = report.results[0];
            try testing.expectEqual(@as(usize, @intFromFloat(steps + 1)), result.npoints);
            err.* = @abs(sample(result, result.npoints - 1, 1) - exact);
        }
        for ([_]f64{ std.math.log2(errors[0] / errors[1]), std.math.log2(errors[1] / errors[2]) }) |observed| {
            try testing.expect(observed > case.order - 0.1);
            try testing.expect(observed < case.order + 0.1);
        }
    }
}

test "the charge of every node of a floating island stays as it started, at every accepted step" {
    // Oracle: Kirchhoff on the island. Nodes `a` and `b` connect to the rest only through
    // capacitors (a linear one from the driven node, a CNL between them, a linear one
    // to ground), so no current enters either row and each row's charge, computed
    // here from the node voltages by the capacitors' own laws (the collection's
    // `qC` for the CNL), must stay at its start. The integrator works on charges, so
    // only Newton's acceptance can move them, by at most a row's capacitance times
    // the step it accepts per time step: with Newton at 1e-12, that is 1e-11 of the
    // charges on the row over the run, where a capacitance-based companion `C(v) dv`
    // would leak the CNL's curvature every step. A fixed grid of 150 trapezoid steps,
    // so no truncation bound asks for steps that tolerance cannot follow.
    const gpa = testing.allocator;
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 1, .waveform_values = 6, .capacitors = 2, .batches = 1 });
        errdefer b.deinit();
        const s = b.node("s");
        const a = b.node("a");
        const node_b = b.node("b");
        b.voltageWaveform(s, ground, .{ .sine = .{ .offset = 0, .amplitude = 2, .frequency = 1e6 } });
        b.capacitor(s, a, 1e-12);
        const cnl = try device.card(&b, .cnl, .{ .a = 0.1 }, 1);
        cnl.instance(&b, .{ a, node_b }, .{ .c0 = 1e-12 });
        b.capacitor(node_b, ground, 2e-12);
        break :built try b.finish();
    };
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    // Unknowns: s, a, b, then the source's branch.
    const report = try runTransients(gpa, arena.allocator(), &pool, .{
        .circuit = &circuit,
        .transients = &.{.{ .end = 3e-6, .print_step = 2e-8, .grid = .fixed, .start = .{ .initial = &.{ 0, 0.3, 0.1, 0 } } }},
        .accuracy = .{ .reltol = 1e-12, .vntol = 1e-15, .abstol = 1e-15, .itl4 = 50 },
    });
    try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    const result = report.results[0];
    const law = struct {
        fn nonlinear(v: f64) f64 {
            return 1e-12 * (v + 0.5 * 0.1 * v * v);
        }
        fn rows(vs: f64, va: f64, vb: f64) [2]f64 {
            return .{ 1e-12 * (va - vs) + nonlinear(va - vb), -nonlinear(va - vb) + 2e-12 * vb };
        }
    };
    const start = law.rows(0, 0.3, 0.1);
    // The most Newton's acceptance leaves in one step: the row's capacitance (at most
    // 3 pF with the CNL at its widest) times the largest step it accepts, reltol of the
    // largest voltage (2.5 V) plus vntol.
    const newton_bound = 3e-12 * (1e-12 * 2.5 + 1e-15);
    var swing: f64 = 0;
    for (0..result.npoints) |point| {
        const now = law.rows(sample(result, point, 0), sample(result, point, 1), sample(result, point, 2));
        swing = @max(swing, @abs(sample(result, point, 0)));
        for (now, start) |charge, initial| try testing.expectApproxEqAbs(initial, charge, newton_bound * @as(f64, @floatFromInt(point)));
    }
    // The drive swung the island through volts: the test saw charge move between capacitors.
    try testing.expect(swing > 1.5);
    try testing.expect(result.npoints > 50);
}

test "on our grid a step that goes on is one solve where its point is the updated one, and no other is" {
    // Oracle: the counts. ngspice never accepts a first iteration (`niconv.c`), so every step takes two and more; a varactor that a sine moves by a hundredth of itself a step
    // is solved by the first (docs/DECISIONS.md SC30), but for the two steps behind the start. Not where the point before the update is published, which after one iteration is
    // the guess, nor on ngspice's grid, nor in the steps in which a watched node crosses its level, twice a period. The answers part by less than Newton's own tolerance.
    const gpa = testing.allocator;
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 4, .voltage_sources = 1, .waveform_values = 6, .resistors = 1, .batches = 1 });
        errdefer b.deinit();
        const s = b.node("s");
        const a = b.node("a");
        b.voltageWaveform(s, ground, .{ .sine = .{ .offset = 2, .amplitude = 1, .frequency = 1e6 } });
        b.resistor(s, a, 1e3);
        const cnl = try device.card(&b, .cnl, .{ .a = 0.1 }, 1);
        cnl.instance(&b, .{ a, ground }, .{ .c0 = 1e-12 });
        break :built try b.finish();
    };
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const common: tran.Params = .{ .end = 5e-6, .print_step = 2e-9, .grid = .own, .published = .updated };
    var rows: [4]tran.Params = @splat(common);
    rows[1].published = .linearised;
    rows[2].grid = .ngspice;
    const level: tran.Crossing = .{ .node = .from(1), .threshold = 2 };
    rows[3].crossings = &.{level};
    var counts: [4]f64 = undefined;
    var more: [4]u64 = undefined; // iterations beyond one a step
    var ends: [4]f64 = undefined;
    for (rows, &counts, &more, &ends) |row, *count, *beyond, *end| {
        const report = try runTransients(gpa, arena.allocator(), &pool, .{ .circuit = &circuit, .transients = &.{row} });
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        const steps = report.steps[0];
        const tries: u64 = steps.accepted + steps.rejected;
        count.* = @as(f64, @floatFromInt(steps.iterations)) / @as(f64, @floatFromInt(tries));
        beyond.* = steps.iterations - tries;
        end.* = sample(report.results[0], report.results[0].npoints - 1, 1);
    }
    try testing.expect(counts[0] < 1.05);
    try testing.expect(counts[1] >= 2 and counts[2] >= 2);
    try testing.expect(counts[3] < 1.2);
    // Nine crossings lie inside the run, and each costs the step across it and the two behind it.
    try testing.expect(more[3] >= more[0] + 9 * 3);
    for (ends[1..]) |end| try testing.expectApproxEqAbs(ends[0], end, 1e-3 * ends[0] + 1e-6);
}

test "every breakpoint of a pulse train is an accepted time, bit for bit" {
    // Oracle: the pulse's corners as ngspice's PULSE defines them, (delay + k period) +
    // {0, rise, rise + width, rise + width + fall}, listed here; each must appear among
    // the accepted times bit for bit, so a step that lands on an edge ends on it and
    // not an ulp beside it. The longest step is a whole period, so steps grow far from
    // the edges and land on them from afar.
    const gpa = testing.allocator;
    const delay = 1.3e-7;
    const rise = 1.1e-8;
    const width = 3.7e-7;
    const fall = 2.3e-8;
    const period = 9.1e-7;
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .waveform_values = 7, .resistors = 1, .capacitors = 1 });
        errdefer b.deinit();
        const in = b.node("in");
        const out = b.node("out");
        b.voltageWaveform(in, ground, .{ .pulse = .{ .low = 0, .high = 1, .delay = delay, .rise = rise, .fall = fall, .width = width, .period = period } });
        b.resistor(in, out, 1e3);
        b.capacitor(out, ground, 1e-10);
        break :built try b.finish();
    };
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const end = 3 * period;
    const report = try runTransients(gpa, arena.allocator(), &pool, .{
        .circuit = &circuit,
        .transients = &.{.{ .end = end, .print_step = 1e-9, .step_max = period }},
    });
    const result = report.results[0];
    var found: u32 = 0;
    for (0..3) |k| for ([_]f64{ 0, rise, rise + width, rise + width + fall }) |edge| {
        const corner = delay + @as(f64, @floatFromInt(k)) * period + edge;
        for (0..result.npoints) |point| {
            if (time(result, point) == corner) {
                found += 1;
                break;
            }
        } else return error.BreakpointMissed;
    };
    try testing.expectEqual(@as(u32, 12), found);
    try testing.expectEqual(end, time(result, result.npoints - 1));
}

test "a step looks for its next breakpoint from the last one passed, and lands on every one" {
    // Oracle: the definition, by a count over the whole list: `passed` is the place of the last breakpoint at or before the
    // time, 0 for none. Two hundred breakpoints at drawn distances, steps that stand, that Newton refuses and that the error does.
    const clock = @import("integrate").clock;
    var prng: std.Random.DefaultPrng = .init(0xb4ea);
    const random = prng.random();
    var breakpoints: [200]f64 = undefined;
    var last: f64 = 0;
    for (&breakpoints) |*one| {
        last += 1e-9 + 1e-6 * random.float(f64);
        one.* = last;
    }
    const lane: clock.Lane = .{ .end = last, .print_step = last / 100, .grid = .of(last / 50), .kind = .ngspice, .method = .trapezoid };
    var state: clock.State = .init(lane, breakpoints[0]);
    var landed: usize = 0;
    for (0..20_000) |_| {
        if (state.status != .running) break;
        state, _ = clock.propose(lane, &breakpoints, state);
        const lands = state.lands;
        const share: f64 = if (random.uintLessThan(u8, 8) == 0) 0.5 else 2;
        state, const result = clock.verdict(lane, &breakpoints, state, .{ .converged = random.uintLessThan(u8, 32) != 0, .bound = share * state.step, .promoted = share * state.step });
        if (result == .accepted) landed += @intFromBool(lands);
        var reached: usize = 0;
        for (breakpoints) |one| reached += @intFromBool(one <= state.time);
        try testing.expectEqual(reached -| 1, state.passed);
    }
    try testing.expectEqual(clock.Status.done, state.status);
    try testing.expectEqual(breakpoints.len, landed);
}

test "events located on the dense output match a tight run's crossings, each an accepted time" {
    // Oracle: the crossings of v(out) through the level midway between its operating
    // points at 0.9 V and 1.1 V in, found at reltol 1e-7 (round 2's event deck,
    // `x5_step_machine.py`). At reltol 1e-3 there must be the same number of events,
    // each within 1 us (the edge) of those, and every event time must be one of the
    // run's accepted times bit for bit: an event is a step cut on its dense output,
    // or a retry landed on it, never a time in between.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const period: f64 = 2e-3;
    // 0.9 V to 1.1 V and back, 1 us edges, the first rise at half a period.
    var circuit = try shared_example.buildDriven(gpa, .reference, .{ .pulse = .{ .low = 0.9, .high = 1.1, .delay = period / 2, .rise = 1e-6, .fall = 1e-6, .width = period / 2 - 1e-6, .period = period } });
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
    const tight = try runTransients(gpa, arena.allocator(), &pool, .{ .circuit = &circuit, .transients = &.{transient}, .accuracy = .{ .reltol = 1e-7 } });
    const ran = try runTransients(gpa, arena.allocator(), &pool, .{ .circuit = &circuit, .transients = &.{transient}, .accuracy = .{ .reltol = 1e-3 } });
    // Edges at every half period from the first rise; the eighth falls at the end.
    try testing.expectEqual(@as(usize, 7), tight.events[0].len);
    try testing.expectEqual(tight.events[0].len, ran.events[0].len);
    try testing.expectEqual(@as(u32, @intCast(ran.events[0].len)), ran.steps[0].events);
    for (ran.events[0], tight.events[0]) |event, want| {
        try testing.expect(@abs(event - want) < 1e-6);
        for (0..ran.results[0].npoints) |point| {
            if (time(ran.results[0], point) == event) break;
        } else return error.EventNotAnAcceptedTime;
    }
}

test "each lane of a transient sweep equals its run alone, and one worker equals several, bitwise" {
    // Oracle: each sweep point run alone as a batch of one lane at width 1 on one
    // worker. The sweep (the supply at four values, each lane its own print step, the
    // input a pulse train) as one
    // lane batch at widths 4 and 2, its models at 8 and 1, on one worker and on three, must give every lane's
    // waveform, step counts and iterations bit for bit: lanes step on their own grids.
    const gpa = testing.allocator;
    var circuit = try shared_example.buildDriven(gpa, .reference, .{ .pulse = .{ .low = 0.9, .high = 1.1, .delay = 2e-6, .rise = 1e-6, .fall = 1e-6, .width = 10e-6, .period = 40e-6 } });
    defer circuit.deinit();
    var points: [4]op.Params = undefined;
    var transients: [4]tran.Params = undefined;
    for (&points, &transients, 0..) |*point, *transient, index| {
        point.* = .{ .source = .from(0), .volts = 5.0 - 0.2 * @as(f64, @floatFromInt(index)) };
        // Each lane its own print step, so each starts and grows on its own grid.
        const print_step = 1e-7 * (1 + 0.37 * @as(f64, @floatFromInt(index)));
        transient.* = .{ .end = 60e-6, .print_step = print_step, .start = .{ .operating_point = @intCast(index) }, .source = .from(0), .volts = point.volts };
    }
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var single: exec.Pool = try .init(gpa, testing.io, 1);
    defer single.deinit(gpa);
    var alone: [4]run.Report = undefined;
    for (&alone, 0..) |*report, index| {
        report.* = try runTransients(gpa, arena.allocator(), &single, .{
            .circuit = &circuit,
            .points = points[index..][0..1],
            .transients = &.{blk: {
                var one = transients[index];
                one.start = .{ .operating_point = 0 };
                break :blk one;
            }},
            .overrides = .{ .lane_width = .w1 },
        });
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    }
    // The lanes do not share a grid: their second accepted times differ.
    try testing.expect(time(alone[0].results[0], 2) != time(alone[3].results[0], 2));
    for ([_]u32{ 1, 3 }) |workers| for ([_]exec.Width{ .w4, .w2 }) |width| {
        var pool: exec.Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        const report = try runTransients(gpa, arena.allocator(), &pool, .{
            .circuit = &circuit,
            .points = &points,
            .transients = &transients,
            // The models at the other width: neither is the other's.
            .overrides = .{ .lane_width = width, .model_width = if (width == .w4) .w8 else .w1 },
        });
        for (report.results, report.steps, alone) |result, steps, want| {
            try testing.expectEqualSlices(u8, std.mem.asBytes(&want.steps[0]), std.mem.asBytes(&steps));
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(want.results[0].data), std.mem.sliceAsBytes(result.data));
        }
    };
}
