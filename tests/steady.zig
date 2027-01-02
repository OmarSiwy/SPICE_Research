//! Suite: the periodic steady state through the spine. Shooting on the
//! collection's driven circuit against its own shooting run and against
//! the core's long transient on the same grid; the Van der Pol oscillator's
//! period and amplitude against the collection; harmonic balance on the
//! diode bench and the shared circuit against the collection, and against
//! shooting; its factors by eights against one of all harmonics; lanes against their runs alone and one worker against several.
//! Cites: circuit-sim-by-hand `analyses/07-harmonic-balance.md` and
//! `08-shooting-pss-and-oscillators.md`, through `tests/fixtures/steady.zon`
//! (`tests/fixtures/steady.py`); build brief 4.10.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const plan = @import("plan");
const periodic = @import("periodic");
const small_signal = @import("small_signal");
const apply = @import("matrix").apply;
const sparse_lu = @import("sparse_lu");
const spectral = @import("steady").spectral;
const technique = @import("technique");
const Topology = @import("fixtures/topology.zig").Topology;
const run = @import("run");
const analyses = @import("analyses");
const shared_example = @import("shared_example.zig");
const bench = @import("fixtures/periodic.zig");
const fixture = bench.fixture;
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;
const op = analyses.Module(.op);
const tran = analyses.Module(.tran);
const pss = analyses.Module(.pss);

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// Newton far below the methods' own error: the comparisons see the method.
const tight: core.Accuracy = .{ .reltol = 1e-11, .vntol = 1e-14, .abstol = 1e-17, .itl4 = 50 };

/// The collection's unknowns `vd, ve, vo, iL` among the shared example's.
const collection_unknowns = [4]usize{ 2, 3, 4, 7 };

// ---- private ----

/// Runs one `pss` query per row (and the operating points they name) on
/// `steady`, and returns the report, which lives in `arena`.
fn runSteady(gpa: Allocator, arena: Allocator, pool: *exec.Pool, circuit: *const Circuit, rows: []const pss.Params, steady: plan.Steady, accuracy: core.Accuracy) !run.Report {
    const queries = try arena.alloc(core.Query, rows.len);
    for (queries, 0..) |*query, row| query.* = .{ .analysis = run.tagOf("pss"), .params = @intCast(row) };
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), @intCast(queries.len * 2));
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, pool, &ledger, .{
        .circuit = circuit,
        .queries = queries,
        .parameters = .{ .op = &.{.{}}, .pss = rows },
        .accuracy = accuracy,
        .machine = &machine,
        .overrides = .{ .steady = steady },
    });
}

/// Runs `queries` on `parameters` with `steady` pinned for the periodic
/// batches, and returns the report, which lives in `arena`.
fn runSession(gpa: Allocator, arena: Allocator, pool: *exec.Pool, circuit: *const Circuit, queries: []const core.Query, parameters: run.Parameters, steady: plan.Steady, accuracy: core.Accuracy) !run.Report {
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), @intCast(queries.len * 3));
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, pool, &ledger, .{
        .circuit = circuit,
        .queries = queries,
        .parameters = parameters,
        .accuracy = accuracy,
        .machine = &machine,
        .overrides = .{ .steady = steady },
    });
}

/// Nine nodes with a resistor and a capacitor to ground each, a ring of resistors from node to node and one of capacitors to the next but one.
fn rings(gpa: Allocator) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 9, .name_bytes = 9, .resistors = 18, .capacitors = 18 });
    errdefer b.deinit();
    var node: [9]core.circuit.NodeId = undefined;
    for (&node, "abcdefghi") |*id, name| id.* = b.node(&.{name});
    for (node, 0..) |id, k| for ([2]core.circuit.NodeId{ ground, node[(k + 1) % 9] }, [2]core.circuit.NodeId{ ground, node[(k + 2) % 9] }) |one, two| {
        b.resistor(id, one, 1);
        b.capacitor(id, two, 1);
    };
    return b.finish();
}

/// Unknown `unknown` at point `point` of a result over time.
fn sample(result: core.Result, point: usize, unknown: usize) f64 {
    return result.data[point * result.varnames.len + 1 + unknown];
}

/// The time constant of mode `mode` of `modes`: from a tenth of `period` up over `decades`, evenly by the logarithm.
fn constantOf(period: f64, mode: usize, modes: usize, decades: f64) f64 {
    return 0.1 * period * std.math.pow(f64, 10, decades * @as(f64, @floatFromInt(mode)) / @as(f64, @floatFromInt(modes - 1)));
}

fn time(result: core.Result, point: usize) f64 {
    return result.data[point * result.varnames.len];
}

/// The amplitudes `V0, |V1|, |V2|, |V3|` of `S` equally spaced samples of
/// unknown `unknown` (points `0 .. S-1` of `result`), by direct sums.
fn harmonics(result: core.Result, samples: usize, unknown: usize) [4]f64 {
    var out: [4]f64 = undefined;
    for (&out, 0..) |*amplitude, k| {
        var re: f64 = 0;
        var im: f64 = 0;
        for (0..samples) |n| {
            const angle = 2 * std.math.pi * @as(f64, @floatFromInt(k * n)) / @as(f64, @floatFromInt(samples));
            re += sample(result, n, unknown) * @cos(angle);
            im -= sample(result, n, unknown) * @sin(angle);
        }
        const magnitude = @sqrt(re * re + im * im) / @as(f64, @floatFromInt(samples));
        amplitude.* = if (k == 0) re / @as(f64, @floatFromInt(samples)) else 2 * magnitude;
    }
    return out;
}

test "shooting reaches the collection's driven orbit, point by point" {
    // Oracle: s06_pss.py's shooting run (100 steps, the first TR-BDF2 as the fixture's
    // generator writes it, the rest the script's trapezoid, Newton to 1e-13, the
    // monodromy by central differences), its converged orbit through the fixture. The
    // core shoots on every unknown from the operating point at t = 0 by products with the
    // period map; the orbit is the same discrete one, so the two agree to Newton's
    // tolerance: 1e-9 of each value plus 1e-12.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try bench.driven(gpa);
    defer circuit.deinit();
    const report = try runSteady(gpa, arena.allocator(), &pool, &circuit, &.{.{ .period = 1.0 / fixture.driven.hertz, .steps = fixture.driven.steps }}, .shooting, tight);
    try testing.expectEqual(.complete, report.statuses[0]);
    const result = report.results[0];
    try testing.expectEqual(fixture.driven.orbit.len, result.npoints);
    for (fixture.driven.orbit, 0..) |point, index| {
        try testing.expectApproxEqAbs(@as(f64, @floatFromInt(index)) / fixture.driven.hertz / @as(f64, @floatFromInt(fixture.driven.steps)), time(result, index), 1e-18);
        for (point, collection_unknowns) |value, unknown| {
            try testing.expectApproxEqAbs(value, sample(result, index, unknown), 1e-9 * @abs(value) + 1e-12);
        }
    }
    try testing.expect(report.iterations[0] <= 6);
}

test "shooting's orbit is the long transient's settled period, their distance falling as h^3" {
    // Oracle: the core's own transient on the shooting grid (the trapezoid at fixed
    // steps) run for 20 periods from the operating point, which settles at the
    // multiplier's 0.045 a period (A08 section 2) to far below the methods' error. The
    // transient marches on the trapezoid alone, the shooting opens each period with
    // TR-BDF2: the two take one step a period differently, each with a local error of
    // O(h^3), so their orbits differ by that much, an eighth at twice the steps (within
    // 10%), an order below the trapezoid's own O(h^2), and by under 1e-5 of the swing at 100.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try bench.driven(gpa);
    defer circuit.deinit();
    const period = 1.0 / fixture.driven.hertz;
    var distances: [2]f64 = undefined;
    for ([_]u32{ 100, 200 }, &distances) |steps, *distance| {
        const report = try runSteady(gpa, arena.allocator(), &pool, &circuit, &.{.{ .period = period, .steps = steps }}, .shooting, tight);
        try testing.expectEqual(.complete, report.statuses[0]);
        const orbit = report.results[0];
        const periods: u32 = 20;
        const queries = [_]core.Query{.{ .analysis = run.tagOf("tran"), .params = 0 }};
        var ledger: probe.Ledger = try .init(gpa, 1, 2);
        defer ledger.deinit(gpa);
        const marched = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &queries,
            .parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = @as(f64, @floatFromInt(periods)) * period, .print_step = period / @as(f64, @floatFromInt(steps)), .grid = .fixed }} },
            .accuracy = tight,
            .machine = &machine,
        });
        const settled = marched.results[0];
        try testing.expectEqual(periods * steps + 1, settled.npoints);
        distance.* = 0;
        const out = collection_unknowns[2];
        for (0..steps + 1) |point| {
            distance.* = @max(distance.*, @abs(sample(settled, (periods - 1) * steps + point, out) - sample(orbit, point, out)));
        }
    }
    try testing.expect(distances[0] < 1e-5 * 2 * fixture.driven.vo[1]);
    try testing.expectApproxEqRel(@as(f64, 8), distances[0] / distances[1], 0.1);
}

test "shooting converges at any step count with a capacitor across its source and modes far faster than the step" {
    // Oracle: the phasors of a linear circuit, worked by hand. V sin(wt) drives node a; C1
    // across it, R1 to node b with C2 to ground, then R2 to node c with C3, whose time
    // constant is 1e-13 s against steps of 1e-8 s. With b's admittance
    // Yb = jwC2 + 1 / (R2 + 1/(jwC3)): b = V / (1 + R1 Yb), c = b / (1 + jwR2C3) and the
    // source's current -(jwC1 V + (V - b) / R1). The trapezoid multiplies that current and
    // node c by -1 a step: at an even count its M - I is singular (the bug this pins).
    // Shooting on a linear circuit takes one update; the method's error is second order:
    // under twice (wh)^2 / 12 of the swing, and a quarter at twice the steps.
    const gpa = testing.allocator;
    const Complex = std.math.Complex(f64);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const period: f64 = 1e-6;
    const w = 2 * std.math.pi / period;
    const r1 = 1e3;
    const r2 = 1e3;
    const c = [3]f64{ 1e-12, 2e-10, 1e-16 };
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 3, .voltage_sources = 1, .waveform_values = 8, .resistors = 2, .capacitors = 3 });
        errdefer b.deinit();
        const nodes = [3]core.circuit.NodeId{ b.node("a"), b.node("b"), b.node("c") };
        b.voltageWaveform(nodes[0], ground, .{ .sine = .{ .offset = 0, .amplitude = 1, .frequency = 1 / period } });
        b.resistor(nodes[0], nodes[1], r1);
        b.resistor(nodes[1], nodes[2], r2);
        for (nodes, c) |node, farads| b.capacitor(node, ground, farads);
        break :built try b.finish();
    };
    defer circuit.deinit();

    const one: Complex = .init(1, 0);
    const last = one.add(.init(0, w * r2 * c[2])); // 1 + jw R2 C3
    const load = Complex.init(0, w * c[1]).add(Complex.init(0, w * c[2]).div(last));
    const middle = one.div(one.add(load.mul(.init(r1, 0))));
    const current = Complex.init(0, w * c[0]).add(one.sub(middle).div(.init(r1, 0)));
    const phasors = [4]Complex{ one, middle, middle.div(last), current.neg() };

    var errors: [4][4]f64 = undefined;
    for ([_]u32{ 100, 101, 200, 400 }, &errors) |steps, *worst| {
        const report = try runSteady(gpa, arena.allocator(), &pool, &circuit, &.{.{ .period = period, .steps = steps }}, .shooting, tight);
        try testing.expectEqual(.complete, report.statuses[0]);
        try testing.expect(report.iterations[0] <= 3);
        const angle = w * period / @as(f64, @floatFromInt(steps));
        for (phasors, worst, 0..) |phasor, *most, unknown| {
            most.* = 0;
            for (0..steps + 1) |step| {
                const at = angle * @as(f64, @floatFromInt(step));
                const want = phasor.re * @sin(at) + phasor.im * @cos(at);
                most.* = @max(most.*, @abs(sample(report.results[0], step, unknown) - want));
            }
            try testing.expect(most.* <= angle * angle / 6 * phasor.magnitude() + 1e-15);
        }
    }
    for (1..4) |unknown| {
        try testing.expectApproxEqRel(errors[0][unknown], errors[1][unknown], 0.05);
        try testing.expectApproxEqRel(@as(f64, 4), errors[0][unknown] / errors[2][unknown], 0.05);
        try testing.expectApproxEqRel(@as(f64, 4), errors[2][unknown] / errors[3][unknown], 0.05);
    }
}

test "shooting's update solves a linear circuit with hundreds of slow modes, and one of over 2,000 unknowns" {
    // Oracle: by hand, one RC a mode behind the source `sin(wt)`: `v = sin(wt - atan(x)) / sqrt(1 + x^2)`, `x = wRC`; to
    // the square of a step in radians, and 1e-6 of the source for the opening step's own sum of it. Newton is exact on
    // a linear circuit: one update, what its last product left, and a period that confirms it. The first circuit's time constants go from a tenth
    // of the period to 10,000 of them, so that hardly a mode is gone after one and none is like another: an update cut
    // off after 64 products took 83. The second has more unknowns than the dense update took.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const period: f64 = 1e-6;
    for ([_]usize{ 250, 2100 }, [_]f64{ 5, 0 }, [_]u32{ 64, 16 }) |modes, decades, steps| {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = @intCast(modes + 1), .name_bytes = @intCast(8 * modes), .voltage_sources = 1, .waveform_values = 8, .resistors = @intCast(modes), .capacitors = @intCast(modes) });
        const input = b.node("in");
        b.voltageWaveform(input, ground, .{ .sine = .{ .offset = 0, .amplitude = 1, .frequency = 1 / period } });
        for (0..modes) |mode| {
            var name: [8]u8 = undefined;
            const node = b.node(try std.fmt.bufPrint(&name, "a{d}", .{mode}));
            b.resistor(input, node, 1e3);
            b.capacitor(node, ground, constantOf(period, mode, modes, decades) / 1e3);
        }
        var circuit = try b.finish();
        defer circuit.deinit();
        const report = try runSteady(gpa, arena.allocator(), &pool, &circuit, &.{.{ .period = period, .steps = steps }}, .shooting, .{});
        try testing.expectEqual(.complete, report.statuses[0]);
        try testing.expect(report.iterations[0] <= 3);
        const angle = 2 * std.math.pi / @as(f64, @floatFromInt(steps));
        for (0..modes) |mode| for ([_]usize{ 0, steps / 3 }) |step| {
            const x = 2 * std.math.pi / period * constantOf(period, mode, modes, decades);
            const size = 1 / @sqrt(1 + x * x);
            const want = size * @sin(angle * @as(f64, @floatFromInt(step)) - std.math.atan(x));
            try testing.expectApproxEqAbs(want, sample(report.results[0], step, 1 + mode), angle * angle * size + 1e-6);
        };
    }
}

test "the oscillator's period and amplitude by shooting are the collection's, the error falling as h^2" {
    // Oracle: s06_pss.py's oscillator (RK4 at 2,000 steps, accurate far below the
    // trapezoid's own error) through the fixture: period 62.871113 us, amplitude
    // 0.9994976 V. The trapezoid's frequency error on a near-sine orbit is
    // (w h)^2 / 12, 3.3e-6 at 1,000 steps a period: the period within 1e-5 relative,
    // the amplitude within 1e-5; and the error at 500 steps is four times that at
    // 1,000 (second order), within 5%.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try bench.oscillator(gpa);
    defer circuit.deinit();
    const o = fixture.oscillator;
    var errors: [2]f64 = undefined;
    for ([_]u32{ 500, 1000 }, &errors) |steps, *err| {
        const report = try runSteady(gpa, arena.allocator(), &pool, &circuit, &.{.{
            .period = o.guess_period,
            .steps = steps,
            .start = .{ .initial = &.{ o.guess_volts, 0 } },
            .oscillator = .{ .entry = .from(1), .level = 0 },
        }}, .shooting, tight);
        try testing.expectEqual(.complete, report.statuses[0]);
        const result = report.results[0];
        const period = time(result, result.npoints - 1);
        err.* = period / o.period - 1;
        try testing.expectApproxEqAbs(@as(f64, 0), err.*, 1e-5 * (@as(f64, 1000) / @as(f64, @floatFromInt(steps))) * (@as(f64, 1000) / @as(f64, @floatFromInt(steps))));
        try testing.expectApproxEqRel(o.volts, sample(result, 0, 0), 1e-5);
        try testing.expectApproxEqAbs(@as(f64, 0), sample(result, 0, 1), 1e-15);
    }
    try testing.expectApproxEqRel(@as(f64, 4), errors[0] / errors[1], 0.05);
}

test "harmonic balance on the diode bench is the collection's at K = 3 and K = 10" {
    // Oracle: s05_hb.py's `hb_diode` (the same collocation equations, dense Newton to
    // 1e-13) through the fixture: every sample at K = 3, and V0 and the first three
    // amplitudes at K = 10 (where harmonic balance meets a long transient to six
    // digits, A07 section 2). Both converge far below the models' agreement, so 1e-9.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try bench.diodeBench(gpa);
    defer circuit.deinit();
    const d = fixture.diode;
    const report = try runSteady(gpa, arena.allocator(), &pool, &circuit, &.{ .{ .period = 1.0 / d.hertz, .harmonics = 3 }, .{ .period = 1.0 / d.hertz, .harmonics = 10 } }, .harmonic_balance, tight);
    for (report.statuses) |status| try testing.expectEqual(.complete, status);
    const node_a = 1;
    for (d.k3.samples, 0..) |want, index| try testing.expectApproxEqAbs(want, sample(report.results[0], index, node_a), 1e-9);
    try testing.expectApproxEqAbs(d.k3.samples[0], sample(report.results[0], d.k3.samples.len, node_a), 1e-9);
    for ([2]core.Result{ report.results[0], report.results[1] }, [2][4]f64{ d.k3.harmonics, d.k10.harmonics }, [2]usize{ 7, 21 }) |result, want, samples| {
        const got = harmonics(result, samples, node_a);
        for (want, got) |a, b| try testing.expectApproxEqAbs(a, b, 1e-9);
    }
}

test "harmonic balance on the shared circuit is the collection's, and the settled transient's" {
    // Oracle: s05b.py's `hb_full(8, A = 0.1)` through the fixture, every sample of every
    // unknown to 1e-9; and its `ref(0.1)`, the trapezoid at 1,000 steps a period run 30
    // periods, whose V0 and first two amplitudes harmonic balance meets to the
    // reference's own accuracy (1e-6, A07 section 3).
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try bench.driven(gpa);
    defer circuit.deinit();
    const h = fixture.harmonic_balance;
    const report = try runSteady(gpa, arena.allocator(), &pool, &circuit, &.{.{ .period = 1.0 / fixture.driven.hertz, .harmonics = h.harmonics }}, .harmonic_balance, tight);
    try testing.expectEqual(.complete, report.statuses[0]);
    const result = report.results[0];
    for (h.samples, 0..) |point, index| for (point, collection_unknowns) |want, unknown| {
        try testing.expectApproxEqAbs(want, sample(result, index, unknown), 1e-9 * @abs(want) + 1e-12);
    };
    const got = harmonics(result, h.samples.len, 4);
    for (fixture.settled.vo[0..3], got[0..3]) |want, value| try testing.expectApproxEqAbs(want, value, 1e-6);
}

test "harmonics in eights have the bytes of one factor of them all, keep their planes while the pivots stay, and go to the workers" {
    // Oracle: `sparse_lu` on all 21 harmonics as the lanes of one factor, made anew for each matrix, and `apply` for the
    // product by rows. Four matrices are drawn: the second and the fourth are the ones before but for up to 0.3 of an entry, and in the last two the entries
    // lie ten decades apart, so that harmonics leave the order for pivots of their own. A round of the pool is counted where the three factors are made and where they solve.
    const gpa = testing.allocator;
    var circuit = try rings(gpa);
    defer circuit.deinit();
    var topology: Topology = try .init(gpa, &circuit);
    defer topology.deinit(gpa);
    const patterns = .{ topology.system.conductance.pattern, topology.system.capacitance.pattern };
    const n: usize = circuit.unknown_count;
    const samples = 41;
    const lanes = samples / 2 + 1;
    const cut: spectral.Cut = .{ .harmonics = lanes };
    const g_slots: usize = patterns[0].slotCount();
    const c_slots: usize = patterns[1].slotCount();
    const memory = try gpa.alloc(f64, spectral.Roots.size(samples) + (4 * n + g_slots) * samples + g_slots + c_slots + 2 * (2 * n + g_slots) * lanes);
    defer gpa.free(memory);
    var rest = memory;
    const roots: spectral.Roots = .{ .samples = samples, .table = core.take(&rest, spectral.Roots.size(samples)) };
    roots.fill();
    const in, const out, const want, const got = .{ core.take(&rest, n * samples), core.take(&rest, n * samples), core.take(&rest, n * samples), core.take(&rest, n * samples) };
    const values = core.take(&rest, g_slots * samples);
    const siemens, const farads = .{ core.take(&rest, g_slots), core.take(&rest, c_slots) };
    const bins: sparse_lu.Split([]f64) = .{ .re = core.take(&rest, n * lanes), .im = core.take(&rest, n * lanes) };
    const whole: sparse_lu.Split([]f64) = .{ .re = core.take(&rest, n * lanes), .im = core.take(&rest, n * lanes) };
    const matrices: sparse_lu.Split([]f64) = .{ .re = core.take(&rest, g_slots * lanes), .im = core.take(&rest, g_slots * lanes) };
    for ([_]u32{ 1, 3 }) |workers| {
        var prng: std.Random.DefaultPrng = .init(0xe1);
        const random = prng.random();
        var pool: exec.Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, workers, 1);
        defer ledger.deinit(gpa);
        const context = topology.context(&circuit, &pool, &ledger);
        var eights: periodic.Eights = try .init(gpa, testing.io, n, lanes);
        defer eights.deinit(gpa);
        var planes: [*]const f64 = undefined;
        var left: u32 = 0;
        for (0..4) |matrix| {
            for ([2][]f64{ siemens, farads }) |plane| for (plane) |*value| {
                const size = std.math.pow(f64, 10, if (matrix < 2) 0 else 10 * random.float(f64) - 5);
                value.* = if (matrix % 2 == 1) value.* * (1 + 0.3 * random.float(f64)) else random.floatNorm(f64) * size;
            };
            const points: small_signal.admittance.Points = .{ .point_count = 1, .conductance_slots = @intCast(g_slots), .conductance = siemens, .capacitance = farads, .capacitance_slots = topology.system.capacitance_slots };
            const before = pool.shared.word.run;
            _ = try eights.factor(gpa, context, &topology.symbolic, points, 0.7);
            for (in) |*value| value.* = random.floatNorm(f64);
            eights.answer(context, roots, in, out);
            try testing.expectEqual(before + @as(u64, if (workers > 1) 2 else 0), pool.shared.word.run);

            var order: small_signal.Order = try .init(gpa, &topology.symbolic, siemens, 0, 1, context.accuracy, &pool);
            defer order.deinit(gpa);
            var all: sparse_lu.ComplexNumeric = try .init(gpa, lanes);
            defer all.deinit(gpa);
            var omega: [lanes]f64 = undefined;
            for (&omega, 0..) |*w, k| w.* = @as(f64, @floatFromInt(k)) * 0.7;
            small_signal.admittance.fill(points, &@as([lanes]u32, @splat(0)), &omega, matrices);
            _ = try sparse_lu.factor(order.symbolic(), &all, .{ .re = matrices.re, .im = matrices.im }, .of(context.accuracy), gpa, &pool, .w1);
            left += @intCast(all.own.items.len + @intFromBool(all.seat == .owned));
            spectral.forwardReal(&pool, roots, in, bins);
            for (0..n) |entry| for (0..lanes) |k| {
                const from = cut.at(n, entry, k / spectral.eight) + k % spectral.eight;
                whole.re[entry * lanes + k], whole.im[entry * lanes + k] = .{ bins.re[from], bins.im[from] };
            };
            sparse_lu.solve(&all, whole, &pool, .w1);
            for (0..n) |entry| for (0..lanes) |k| {
                const to = cut.at(n, entry, k / spectral.eight) + k % spectral.eight;
                bins.re[to], bins.im[to] = .{ whole.re[entry * lanes + k], whole.im[entry * lanes + k] };
            };
            spectral.inverseReal(&pool, roots, .{ .re = bins.re, .im = bins.im }, want);
            try testing.expectEqualSlices(u64, @ptrCast(want), @ptrCast(out));
            if (matrix == 1) try testing.expectEqual(planes, eights.factors[2].lower.re.ptr);
            planes = eights.factors[2].lower.re.ptr;
        }
        try testing.expect(left > 0);
    }
    var prng: std.Random.DefaultPrng = .init(0xe2);
    for (memory) |*value| value.* = prng.random().floatNorm(f64);
    var alone: exec.Pool = try .init(gpa, testing.io, 1);
    defer alone.deinit(gpa);
    inline for (patterns) |pattern| {
        var rows: periodic.Rows = try .init(gpa, pattern);
        defer rows.deinit(gpa);
        const slots = values[0 .. pattern.slotCount() * samples];
        apply(pattern, slots, in, want, samples, &alone, .w1);
        for (0..n) |row| rows.times(row, slots, in, got[row * samples ..][0..samples]);
        try testing.expectEqualSlices(u64, @ptrCast(want), @ptrCast(got));
    }
}

test "a run's next point is foretold by as many of its points as would have foretold the last" {
    // Oracle: by hand. Six points give the next one of any polynomial of degree five, to rounding; behind a jump that no
    // polynomial saw coming the last point is as good as any. Nine unknowns are a vector and one.
    const n = 9;
    const accuracy: core.Accuracy = .{};
    const voltage: [n]bool = @splat(true);
    var points: [8 * n]f64 = undefined;
    const polynomial = struct {
        fn at(t: f64, unknown: f64) f64 {
            return 0.5 + unknown * t - 0.3 * t * t + 0.01 * unknown * t * t * t - 1e-3 * t * t * t * t * t;
        }
    }.at;
    for (&points, 0..) |*value, k| value.* = polynomial(@floatFromInt(k / n), @floatFromInt(k % n));
    var next: [n]f64 = undefined;
    periodic.ahead.guess(points[0 .. 7 * n], &voltage, accuracy, &next);
    for (next, points[7 * n ..]) |got, want| try testing.expectApproxEqAbs(want, got, 1e-10);
    @memset(points[0 .. 6 * n], 1);
    @memset(points[6 * n ..], 1);
    points[6 * n + 8] = 3;
    periodic.ahead.guess(points[0 .. 7 * n], &voltage, accuracy, &next);
    try testing.expectEqualSlices(f64, points[6 * n ..][0..n], &next);
}

test "a period that foretells its steps ends where one from the last points does, with hardly more than an evaluation a step" {
    // Oracle: the same flow without the guess, to what Newton may leave of a point; it takes two evaluations a step at least, for the first
    // iteration of a solve from the last point never ends it.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try bench.driven(gpa);
    defer circuit.deinit();
    var topology: Topology = try .init(gpa, &circuit);
    defer topology.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const context = topology.context(&circuit, &pool, &ledger);
    const n: usize = circuit.unknown_count;
    const steps = 66;
    const start = try gpa.alloc(f64, n);
    defer gpa.free(start);
    @memset(start, 0);
    var flows: [2]periodic.Flow(technique) = undefined;
    for (&flows, [_]bool{ false, true }) |*flow, foretells| {
        flow.* = try .init(gpa, context, 1, steps, false, .{});
        flow.foretells = foretells;
        // The start of the second period: the first is the circuit's way from zero.
        try flow.period(gpa, context, start, &.{1.0 / fixture.driven.hertz});
        if (!foretells) {
            @memcpy(start, flow.point(steps));
            try flow.period(gpa, context, start, &.{1.0 / fixture.driven.hertz});
        }
        try testing.expect(!flow.failed[0]);
    }
    defer for (&flows) |*flow| flow.deinit(gpa);
    try testing.expect(flows[0].iterations[0] >= 2 * steps);
    try testing.expect(flows[1].iterations[0] <= steps * 6 / 5);
    for (0..steps + 1) |step| for (flows[0].point(step), flows[1].point(step), topology.system.voltage) |want, got, volts| {
        try testing.expectApproxEqAbs(want, got, 2 * (context.accuracy.reltol * @abs(want) + if (volts) context.accuracy.vntol else context.accuracy.abstol));
    };
}

test "harmonic balance of a rectifier takes the march in, and half the steps; a smooth circuit takes none" {
    // Oracle: the Krylov steps of the mean alone, on record in `tests/periodic_truth.zig` since before the march (P18): 215
    // on the rectifier, whose diode turns off within the period, and 39 on the driven stage, whose rounds end within twelve.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var rectifier = try bench.rectifier(gpa);
    defer rectifier.deinit();
    const hard = try runSteady(gpa, arena.allocator(), &pool, &rectifier, &.{.{ .period = 1e-9, .harmonics = 30 }}, .harmonic_balance, .{});
    try testing.expectEqual(.complete, hard.statuses[0]);
    try testing.expect(hard.steps[0].iterations <= 215 / 2);
    var driven = try bench.driven(gpa);
    defer driven.deinit();
    const smooth = try runSteady(gpa, arena.allocator(), &pool, &driven, &.{.{ .period = 1.0 / fixture.driven.hertz, .harmonics = 8 }}, .harmonic_balance, .{});
    try testing.expectEqual(@as(u32, 39), smooth.steps[0].iterations);
}

test "a period that harmonic balance found says whether it was compared with one in time, or that no step of that was solved" {
    // Oracle: by hand. One Newton iteration a step never passes the test of the step before it, so the run in time ends at its first
    // step, and the balance, which has a limit of its own, does not mind: its bytes are those beside a run that is solved.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try bench.driven(gpa);
    defer circuit.deinit();
    var reports: [2]run.Report = undefined;
    for (&reports, [_]u16{ 50, 1 }) |*report, itl4| {
        report.* = try runSteady(gpa, arena.allocator(), &pool, &circuit, &.{.{ .period = 1.0 / fixture.driven.hertz, .harmonics = 12 }}, .harmonic_balance, .{ .itl4 = itl4 });
        try testing.expectEqual(.complete, report.statuses[0]);
    }
    try testing.expect(!reports[0].strayed[0].?.unsolved);
    try testing.expect(reports[1].strayed[0].?.unsolved);
    try testing.expectEqualSlices(f64, reports[0].results[0].data, reports[1].results[0].data);
}

test "harmonic balance agrees with shooting on the same circuit, driven and autonomous" {
    // Oracle: the other solver. Shooting at 1,000 trapezoid steps a period carries the
    // trapezoid's error, (w h)^2 / 12 = 3.3e-6 of the fundamental's phase, a few 1e-6
    // of each amplitude; harmonic balance at K = 12 carries spectral truncation only
    // (A07 section 3: under 1e-6 at K = 8). So V0, |V1| and |V2| of vo within 1e-5;
    // the oscillator's period at K = 12 against shooting at 1,000 steps within its
    // 3.3e-6, and its period and amplitude against the collection's RK4 within 1e-8
    // (at K = 8 the collocation's aliasing leaves the amplitude 3e-7 off).
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try bench.driven(gpa);
    defer circuit.deinit();
    const period = 1.0 / fixture.driven.hertz;
    const shot = try runSteady(gpa, arena.allocator(), &pool, &circuit, &.{.{ .period = period, .steps = 1000 }}, .shooting, tight);
    const balanced = try runSteady(gpa, arena.allocator(), &pool, &circuit, &.{.{ .period = period, .harmonics = 12 }}, .harmonic_balance, tight);
    const by_shooting = harmonics(shot.results[0], 1000, 4);
    const by_balance = harmonics(balanced.results[0], 25, 4);
    for (by_shooting[0..3], by_balance[0..3]) |a, b| try testing.expectApproxEqAbs(a, b, 1e-5);

    var tank = try bench.oscillator(gpa);
    defer tank.deinit();
    const o = fixture.oscillator;
    const row: pss.Params = .{ .period = o.guess_period, .steps = 1000, .harmonics = 12, .start = .{ .initial = &.{ o.guess_volts, 0 } }, .oscillator = .{ .entry = .from(1), .level = 0 } };
    const shot_tank = try runSteady(gpa, arena.allocator(), &pool, &tank, &.{row}, .shooting, tight);
    const balanced_tank = try runSteady(gpa, arena.allocator(), &pool, &tank, &.{row}, .harmonic_balance, tight);
    try testing.expectEqual(.complete, balanced_tank.statuses[0]);
    const shot_period = time(shot_tank.results[0], shot_tank.results[0].npoints - 1);
    const balanced_period = time(balanced_tank.results[0], balanced_tank.results[0].npoints - 1);
    try testing.expectApproxEqRel(shot_period, balanced_period, 5e-6);
    try testing.expectApproxEqRel(o.period, balanced_period, 1e-8);
    try testing.expectApproxEqRel(o.volts, sample(balanced_tank.results[0], 0, 0), 1e-8);
}

test "lanes of a periodic batch equal their runs alone, and one worker equals three" {
    // Oracle: each lane run as the only row of its session, bitwise; and the same
    // session on a pool of one worker against three, bitwise. The two lanes hold the
    // supply at 5 V and 4.9 V, so they differ; each solver is checked. 21 harmonics are three factors of a balance.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var one: exec.Pool = try .init(gpa, testing.io, 1);
    defer one.deinit(gpa);
    var three: exec.Pool = try .init(gpa, testing.io, 3);
    defer three.deinit(gpa);
    var circuit = try bench.driven(gpa);
    defer circuit.deinit();
    const period = 1.0 / fixture.driven.hertz;
    const rows = [_]pss.Params{ .{ .period = period, .steps = 50, .harmonics = 20 }, .{ .period = period, .steps = 50, .harmonics = 20, .source = .from(0), .volts = 4.9 } };
    for ([_]plan.Steady{ .shooting, .harmonic_balance }) |steady| {
        const together = try runSteady(gpa, arena.allocator(), &one, &circuit, &rows, steady, .{});
        const workers = try runSteady(gpa, arena.allocator(), &three, &circuit, &rows, steady, .{});
        try testing.expect(!std.mem.eql(f64, together.results[0].data, together.results[1].data));
        for (rows, 0..) |row, lane| {
            const alone = try runSteady(gpa, arena.allocator(), &one, &circuit, &.{row}, steady, .{});
            try testing.expectEqual(.complete, together.statuses[lane]);
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(alone.results[0].data), std.mem.sliceAsBytes(together.results[lane].data));
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(together.results[lane].data), std.mem.sliceAsBytes(workers.results[lane].data));
        }
    }
}

test "lanes of a shooting batch that settle after different iterations equal their runs alone" {
    // Oracle: each lane run as the only row of its session, bitwise. Twelve supplies from
    // 0.3 to 5 V put the transistor in every region, so a step's Newton takes other counts in
    // the lanes: one that has settled must keep the factor it settled on, which carries the
    // moves of its start, while the others iterate. At a loose, the usual and a tight tolerance,
    // since a loose one leaves the last factor furthest from the settled point.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var one: exec.Pool = try .init(gpa, testing.io, 1);
    defer one.deinit(gpa);
    var circuit = try bench.driven(gpa);
    defer circuit.deinit();
    var rows: [12]pss.Params = undefined;
    for (&rows, 0..) |*row, lane| row.* = .{ .period = 1.0 / fixture.driven.hertz, .steps = 50, .source = .from(0), .volts = 0.3 + 4.7 / 11.0 * @as(f64, @floatFromInt(lane)) };
    for ([_]core.Accuracy{ .{ .reltol = 1e-2, .vntol = 1e-3, .itl4 = 50 }, .{ .itl4 = 50 }, tight }) |accuracy| {
        const together = try runSteady(gpa, arena.allocator(), &one, &circuit, &rows, .shooting, accuracy);
        var least: u16 = std.math.maxInt(u16);
        var most: u16 = 0;
        var moved: u32 = 0;
        var complete: u32 = 0;
        for (rows, 0..) |row, lane| {
            const alone = try runSteady(gpa, arena.allocator(), &one, &circuit, &.{row}, .shooting, accuracy);
            least = @min(least, alone.iterations[0]);
            most = @max(most, alone.iterations[0]);
            try testing.expectEqual(alone.statuses[0], together.statuses[lane]);
            complete += @intFromBool(alone.statuses[0] == .complete);
            const same = std.mem.eql(u8, std.mem.sliceAsBytes(alone.results[0].data), std.mem.sliceAsBytes(together.results[lane].data));
            if (same and alone.iterations[0] == together.iterations[lane]) continue;
            moved += 1;
            for (alone.results[0].data, together.results[lane].data, 0..) |want, got, at| if (want != got) {
                std.debug.print("reltol {e}, {d} V: value {d} is {e} alone and {e} in the batch; iterations {d} and {d}\n", .{ accuracy.reltol, row.volts, at, want, got, alone.iterations[0], together.iterations[lane] });
                break;
            };
        }
        try testing.expect(least != most);
        if (complete < 8) std.debug.print("reltol {e}: {d} of 12 complete\n", .{ accuracy.reltol, complete });
        try testing.expect(complete >= 8);
        try testing.expectEqual(@as(u32, 0), moved);
    }
}

test "PAC's sidebands are the collection's on the harmonic-balance orbit, and the two-tone transient's" {
    // Oracle: s05b.py's `pac(0.1, 8)` (the conversion matrix on the same 17 samples,
    // solved dense) through the fixture: vo's gain to sidebands -2 .. 2 at 1 kHz, to
    // 1e-9 of the largest; and its two-tone transient (`brute`, 24,000 trapezoid
    // steps, a 1 mV tone) within its own error, the trapezoid's (w h)^2 / 12 = 2e-5 at
    // 400 steps a pump period of the 4.05 direct gain: 1e-4 absolute on every sideband
    // (A09 section 2: "five digits").
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try bench.driven(gpa);
    defer circuit.deinit();
    const p = fixture.pac;
    const queries = [_]core.Query{.{ .analysis = run.tagOf("pac"), .params = 0 }};
    const report = try runSession(gpa, arena.allocator(), &pool, &circuit, &queries, .{
        .op = &.{.{}},
        .pss = &.{.{ .period = 1.0 / fixture.driven.hertz, .harmonics = p.harmonics }},
        .pac = &.{.{ .source = .from(1), .sweep = .{ .scale = .linear, .points = 1, .start = p.hertz, .stop = p.hertz } }},
    }, .harmonic_balance, tight);
    try testing.expectEqual(.complete, report.statuses[0]);
    const result = report.results[0];
    try testing.expectEqual(@as(usize, 5), result.npoints);
    const stride = 2 * result.varnames.len;
    for (p.sidebands, p.brute, 0..) |want, brute, k| {
        const row = result.data[k * stride ..][0..stride];
        try testing.expectApproxEqAbs(p.hertz + (@as(f64, @floatFromInt(k)) - 2) * fixture.driven.hertz, row[0], 1e-6);
        const re = row[2 * (1 + 4)];
        const im = row[2 * (1 + 4) + 1];
        try testing.expectApproxEqAbs(want[0], re, 1e-9 * 4.05);
        try testing.expectApproxEqAbs(want[1], im, 1e-9 * 4.05);
        try testing.expectApproxEqAbs(brute, std.math.hypot(re, im), 1e-4);
    }
}

test "a sweep about a period has its frequencies' own answers, and the same bytes on three workers" {
    // Oracle: each frequency asked alone, which is solved from nothing: 1e-10 of the largest sideband, and of the noise, for
    // both stop at 1e-12 of an answer. Four decades about a rectifier into a line, ten frequencies a decade: the ends, two that are
    // solved in later rounds and two that are looked up in what the others found. Looked up without a look at what is left, they
    // are 1e-3 off.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    // A line of twelve sections behind the diode: with a state or two the first round alone would span every answer.
    const sections = 12;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 1 + sections, .name_bytes = 64, .voltage_sources = 1, .waveform_values = 6, .resistors = sections, .capacitors = sections, .batches = 1 });
    const input = b.node("in");
    var node = b.node("n0");
    const hertz: f64 = 1e9;
    b.voltageWaveform(input, ground, .{ .sine = .{ .offset = 0.5, .amplitude = 1, .frequency = hertz } });
    const q1 = try device.card(&b, .em1, .{ .bf = 100, .br = 2 }, 1);
    q1.instance(&b, .{ input, input, node }, .{ .is = 1e-14 });
    for (1..sections) |section| {
        var name: [4]u8 = undefined;
        const next = b.node(try std.fmt.bufPrint(&name, "n{d}", .{section}));
        b.capacitor(node, ground, 0.5e-12);
        b.resistor(node, next, 100 * @as(f64, @floatFromInt(section)));
        node = next;
    }
    b.capacitor(node, ground, 1e-12);
    b.resistor(node, ground, 10e3);
    var circuit = try b.finish();
    defer circuit.deinit();
    const band: @FieldType(analyses.Module(.pac).Params, "sweep") = .{ .scale = .decade, .points = 10, .start = hertz / 1000, .stop = 10 * hertz };
    const alone = [_]u32{ 0, 3, 11, 26, 39, 40 };
    var signals: [1 + alone.len]analyses.Module(.pac).Params = undefined;
    var noises: [1 + alone.len]analyses.Module(.pnoise).Params = undefined;
    var queries: [2 * (1 + alone.len)]core.Query = undefined;
    for (&signals, &noises, 0..) |*signal, *noise, at| {
        const f = if (at == 0) 0 else band.frequency(alone[at - 1]);
        const sweep = if (at == 0) band else @TypeOf(band){ .scale = .linear, .points = 1, .start = f, .stop = f };
        signal.* = .{ .source = .from(0), .sweep = sweep };
        noise.* = .{ .output = .from(1), .sweep = sweep };
        queries[2 * at] = .{ .analysis = run.tagOf("pac"), .params = @intCast(at) };
        queries[2 * at + 1] = .{ .analysis = run.tagOf("pnoise"), .params = @intCast(at) };
    }
    var reports: [2]run.Report = undefined;
    for (&reports, [_]u32{ 1, 3 }) |*report, workers| {
        var pool: exec.Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, workers, 3 * queries.len);
        defer ledger.deinit(gpa);
        report.* = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &queries,
            .parameters = .{ .op = &.{.{}}, .pss = &.{.{ .period = 1 / hertz, .harmonics = 30 }}, .pac = &signals, .pnoise = &noises },
            .machine = &machine,
            .overrides = .{ .steady = .harmonic_balance },
        });
        for (report.statuses) |status| try testing.expectEqual(.complete, status);
    }
    for (reports[0].results, reports[1].results) |one, three| try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(one.data), std.mem.sliceAsBytes(three.data));
    for (0..2) |kind| {
        const whole = reports[0].results[kind].data;
        const width = whole.len / 41;
        for (alone, 1..) |index, at| {
            const want = reports[0].results[2 * at + kind].data;
            const got = whole[index * width ..][0..width];
            var largest: f64 = 0;
            // What stands beside a frequency is not an answer.
            const first: usize = if (kind == 0) 2 else 1;
            for (want[first..]) |value| largest = @max(largest, if (@abs(value) < 100) @abs(value) else 0);
            for (want, got) |w, g| try testing.expectApproxEqAbs(w, g, if (@abs(w) < 100) 1e-10 * largest else 1e-9 * @abs(w));
        }
    }
}

test "what a period and a small signal about it have no room for is refused, and the most they have is run" {
    // Oracle: by hand, `spectral.samples_max` samples of a period, two for a harmonic and one for the mean, and as many
    // sidebands on each side as harmonics. The most of each comes to its end.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try bench.driven(gpa);
    defer circuit.deinit();
    const Asked = struct { harmonics: u16 = 8, steps: u32 = 40, sidebands: u16 = 1, steady: plan.Steady = .harmonic_balance, refused: ?run.Refusal = null };
    for ([_]Asked{
        .{ .harmonics = 200 },
        .{ .harmonics = 201, .refused = .{ .excess = .{ .what = .harmonics, .asked = 201, .most = 200 } } },
        .{ .harmonics = 8, .sidebands = 8 },
        .{ .harmonics = 8, .sidebands = 9, .refused = .{ .excess = .{ .what = .sidebands, .asked = 9, .most = 8 } } },
        .{ .steady = .shooting, .steps = 401 },
        .{ .steady = .shooting, .steps = 402, .refused = .{ .excess = .{ .what = .samples, .asked = 402, .most = 401 } } },
    }) |asked| {
        errdefer std.debug.print("{any}\n", .{asked});
        const sweep: @FieldType(@typeInfo(@FieldType(run.Parameters, "pac")).pointer.child, "sweep") = .{ .scale = .linear, .points = 1, .start = 1e3, .stop = 1e3 };
        const queries = [_]core.Query{ .{ .analysis = run.tagOf("pac"), .params = 0 }, .{ .analysis = run.tagOf("pnoise"), .params = 0 } };
        const report = try runSession(gpa, arena.allocator(), &pool, &circuit, &queries, .{
            .op = &.{.{}},
            .pss = &.{.{ .period = 1.0 / fixture.driven.hertz, .harmonics = asked.harmonics, .steps = asked.steps }},
            .pac = &.{.{ .source = .from(1), .sweep = sweep, .sidebands = asked.sidebands }},
            .pnoise = &.{.{ .output = .from(4), .sweep = sweep }},
        }, asked.steady, .{});
        try testing.expectEqualDeep(asked.refused, report.refusals[0]);
        try testing.expectEqual(asked.refused == null, report.statuses[0] == .complete);
        // A noise has no sidebands to ask for too many of.
        const noise_runs = asked.refused == null or asked.sidebands == 9;
        try testing.expectEqual(noise_runs, report.statuses[1] == .complete);
    }
}

test "PNOISE on the pumped circuit is the collection's 20.9988 nV/rtHz, and the stationary noise without the pump" {
    // Oracle: s08_sup.py's `pnoise(0.1, 8)` through the fixture, the figure round 3
    // confirmed by two independent routes (a 147-lane sideband-injection transient
    // and a paired noise Monte Carlo, `timescales` 3.4): the output density at 1 kHz
    // to 1e-8 relative (both are the same collocation on 17 samples). With the pump at
    // 1e-6 V the result is the stationary noise analysis's (`pnoise(1e-6, 8)`, A05's
    // 20.745 nV/rtHz), checked against the core's own `noise` too, to 1e-6.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const q = fixture.pnoise;
    const amplitudes = [2]f64{ fixture.driven.amplitude, 1e-6 };
    const wants = [2]f64{ q.total, q.stationary };
    for (amplitudes, wants) |amplitude, want| {
        var circuit = try shared_example.buildDriven(gpa, .reference, .{ .sine = .{ .offset = 1, .amplitude = amplitude, .frequency = fixture.driven.hertz, .phase = 90 } });
        defer circuit.deinit();
        const queries = [_]core.Query{ .{ .analysis = run.tagOf("pnoise"), .params = 0 }, .{ .analysis = run.tagOf("noise"), .params = 0 } };
        const report = try runSession(gpa, arena.allocator(), &pool, &circuit, &queries, .{
            .op = &.{.{}},
            .pss = &.{.{ .period = 1.0 / fixture.driven.hertz, .harmonics = q.harmonics }},
            .pnoise = &.{.{ .output = .from(4), .sweep = .{ .scale = .linear, .points = 1, .start = q.hertz, .stop = q.hertz } }},
            .noise = &.{.{ .output = .from(4), .source = .from(1), .sweep = .{ .scale = .linear, .points = 1, .start = q.hertz, .stop = q.hertz } }},
        }, .harmonic_balance, tight);
        try testing.expectEqual(.complete, report.statuses[0]);
        const density = report.results[0].data[1];
        try testing.expectApproxEqRel(want, density * density, 1e-8);
        if (amplitude < 1e-3) try testing.expectApproxEqRel(report.results[1].data[1], density, 1e-6);
    }
}

test "equal points put among a transient's steps, and those cut in two" {
    // Oracle: by hand, at four equal parts: the short steps behind a corner stay, those as long as a part go for the equal points, and one that would leave a sliver beside
    // such a point goes too. A step takes its order from the one it lies in.
    const gpa = testing.allocator;
    var steps: periodic.stepped.Steps = .{};
    defer steps.deinit(gpa);
    try steps.places.appendSlice(gpa, &.{ 0, 0.02, 0.04, 0.3, 0.49, 0.5005, 0.51, 0.76, 1 });
    try steps.opening.appendSlice(gpa, &.{ false, true, false, true, false, false, true, false, false });
    try steps.land(gpa, 4);
    try testing.expectEqualSlices(f64, &.{ 0, 0.02, 0.04, 0.25, 0.49, 0.5, 0.51, 0.75, 1 }, steps.places.items);
    try testing.expectEqualSlices(bool, &.{ false, true, false, true, false, false, true, false, false }, steps.opening.items);
    var halves = try steps.halved(gpa);
    defer halves.deinit(gpa);
    try testing.expectEqual(17, halves.places.items.len);
    try testing.expectEqualSlices(f64, &.{ 0, 0.01, 0.02, 0.03, 0.04 }, halves.places.items[0..5]);
    try testing.expectEqualSlices(bool, &.{ false, true, true, false, false }, halves.opening.items[0..5]);
}

test "a push has a way back where a transistor hears what it drives, and none where transistors lead one way from mesh to mesh" {
    // Oracle: by hand. Three nodes, each with a conductance and a capacitance to ground; a conductance `g` from node a to node b stands as -g at both places and on
    // both diagonals, a transistor of `gm` that hears a and drives b as gm at (b, a) alone, and its own capacitance as -c at both, not the same. A coil's current is
    // no node's, and nothing is known of it.
    const gpa = testing.allocator;
    const Way = struct { kind: enum { wire, transistor, plate }, from: usize, into: usize, value: f64 };
    const cases = [_]struct { ways: []const Way, own: f64 = 1, coil: bool = false, returns: bool }{
        .{ .ways = &.{}, .returns = false },
        .{ .ways = &.{ .{ .kind = .transistor, .from = 0, .into = 1, .value = 9 }, .{ .kind = .transistor, .from = 1, .into = 2, .value = -9 } }, .returns = false },
        .{ .ways = &.{ .{ .kind = .transistor, .from = 0, .into = 1, .value = 9 }, .{ .kind = .wire, .from = 1, .into = 2, .value = 3 } }, .returns = false },
        // By a wire to what it hears, by a plate, by another transistor and by two.
        .{ .ways = &.{ .{ .kind = .transistor, .from = 0, .into = 1, .value = 9 }, .{ .kind = .wire, .from = 1, .into = 2, .value = 3 }, .{ .kind = .wire, .from = 2, .into = 0, .value = 3 } }, .returns = true },
        .{ .ways = &.{ .{ .kind = .transistor, .from = 0, .into = 1, .value = 9 }, .{ .kind = .plate, .from = 1, .into = 2, .value = 3 }, .{ .kind = .plate, .from = 2, .into = 0, .value = 3 } }, .returns = true },
        .{ .ways = &.{ .{ .kind = .transistor, .from = 0, .into = 1, .value = 9 }, .{ .kind = .transistor, .from = 1, .into = 0, .value = 9 } }, .returns = true },
        .{ .ways = &.{ .{ .kind = .transistor, .from = 0, .into = 1, .value = 9 }, .{ .kind = .transistor, .from = 1, .into = 2, .value = 9 }, .{ .kind = .transistor, .from = 2, .into = 0, .value = 9 } }, .returns = true },
        // A resistor across the transistor itself; a conductance below zero, by itself and as a wire; a coil.
        .{ .ways = &.{ .{ .kind = .transistor, .from = 0, .into = 1, .value = 9 }, .{ .kind = .wire, .from = 0, .into = 1, .value = 3 } }, .returns = true },
        .{ .ways = &.{}, .own = -1, .returns = true },
        .{ .ways = &.{.{ .kind = .wire, .from = 0, .into = 1, .value = -0.5 }}, .returns = true },
        .{ .ways = &.{}, .coil = true, .returns = true },
    };
    for (cases, 0..) |case, number| {
        errdefer std.debug.print("case {d}\n", .{number});
        var g: [9]f64 = @splat(0);
        var c: [9]f64 = @splat(0);
        for (0..3) |node| g[4 * node], c[4 * node] = .{ if (node == 2) case.own else 1, 1 };
        for (case.ways) |way| {
            // By column: what `into` hears of `from`, and the other way.
            const there, const back = .{ 3 * way.from + way.into, 3 * way.into + way.from };
            switch (way.kind) {
                .transistor => {
                    g[there] += way.value;
                    c[there] -= 0.2;
                    c[back] -= 0.1;
                    c[4 * way.from] += 0.2;
                    c[4 * way.into] += 0.2;
                },
                .wire, .plate => {
                    const values = if (way.kind == .wire) &g else &c;
                    for ([_]usize{ there, back }) |place| values[place] -= way.value;
                    for ([_]usize{ way.from, way.into }) |node| values[4 * node] += way.value;
                },
            }
        }
        const rows = [_]core.UnknownId{ .from(0), .from(1), .from(2), .from(0), .from(1), .from(2), .from(0), .from(1), .from(2) };
        const system: struct {
            unknown_count: u32 = 3,
            voltage: []const bool,
            conductance: struct { pattern: core.pattern.Pattern },
            capacitance_slots: []const u32 = &.{ 0, 1, 2, 3, 4, 5, 6, 7, 8 },
            source_rows: []const u32 = &.{},
            delays: []const u8 = &.{},
        } = .{ .voltage = &.{ true, true, !case.coil }, .conductance = .{ .pattern = .{ .column_starts = &.{ 0, 3, 6, 9 }, .row_of = &rows } } };
        try testing.expectEqual(case.returns, try periodic.oneway.returns(gpa, system, .{ &g, &c }));
    }
}
