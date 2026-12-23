//! Suite: how far harmonic balance and shooting are from the truth at the
//! default tolerances, on five circuits, against how far they were while
//! they dropped the last updates they had computed (docs/DECISIONS.md SC10).
//! The truth is harmonic balance with more harmonics, solved fully; fewer
//! harmonics and the long transient settled at a tight tolerance and
//! extrapolated to a step of zero say how sure it is.
//! Cites: `tests/fixtures/periodic.zig` (the circuits); build brief 4.10.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const plan = @import("plan");
const run = @import("run");
const solver = @import("solver");
const analyses = @import("analyses");
const bench = @import("fixtures/periodic.zig");
const Circuit = core.circuit.Circuit;
const Moved = solver.steady.shooting.Moved;
const pss = analyses.Module(.pss);

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// Newton far below every method's own error.
const solved: core.Accuracy = .{ .reltol = 1e-11, .vntol = 1e-14, .abstol = 1e-17, .itl4 = 50 };

/// What one solver did at the default tolerances before SC10, at commit c28e0dd.
const Before = struct {
    /// The worst distance of a node voltage from the truth, in volts, and
    /// from the same grid or harmonics solved fully.
    from_truth: f64,
    from_solved: f64,
    iterations: u32,
    /// Newton iterations of the time steps, or GMRES iterations.
    inner: u32,
};

/// The share of `from_solved` that may be left: an update later the error is of second order.
const left = 0.1;

/// How much further from the truth than before a run may be, as a share: Newton's
/// part and the steps' part of the error may cancel, and did on the rectifier's
/// shooting, 0.64% further now with nothing of Newton's part left.
const cancelling = 0.01;

/// One circuit: its period (an oscillator's guess), how many of its unknowns are node
/// voltages, the steps and harmonics a user asks for, the harmonics of its truth, how
/// sure that is in volts, and the periods a transient settles in.
const Case = struct {
    name: []const u8,
    build: *const fn (Allocator) anyerror!Circuit,
    period: f64,
    nodes: usize,
    steps: u32,
    harmonics: u16,
    exact: u16,
    doubt: f64,
    settle: u32,
    start: pss.Start = .{ .operating_point = 0 },
    oscillator: ?pss.Oscillator = null,
    moved: ?Moved = null,
    balance: Before,
    shooting: Before,
};

const cases = [_]Case{
    .{
        .name = "driven", .build = bench.driven, .period = 1.0 / bench.fixture.driven.hertz, .nodes = 5,
        .steps = 100, .harmonics = 8, .exact = 24, .doubt = 3e-9, .settle = 20,
        .balance = .{ .from_truth = 1.1792e-5, .from_solved = 3.9598e-6, .iterations = 5, .inner = 39 },
        .shooting = .{ .from_truth = 1.25063e-3, .from_solved = 1.21906e-3, .iterations = 2, .inner = 406 },
    },
    .{
        .name = "diode", .build = bench.diodeBench, .period = 1.0 / bench.fixture.diode.hertz, .nodes = 2,
        .steps = 100, .harmonics = 10, .exact = 40, .doubt = 3e-10, .settle = 40,
        .balance = .{ .from_truth = 7.8694e-5, .from_solved = 7.8865e-5, .iterations = 5, .inner = 27 },
        .shooting = .{ .from_truth = 1.02515e-4, .from_solved = 1.16240e-4, .iterations = 2, .inner = 406 },
    },
    .{
        .name = "rectifier", .build = bench.rectifier, .period = 1e-9, .nodes = 2,
        .steps = 200, .harmonics = 30, .exact = 150, .doubt = 2.8e-7, .settle = 150,
        .balance = .{ .from_truth = 1.30819e-3, .from_solved = 1.549e-12, .iterations = 17, .inner = 215 },
        .shooting = .{ .from_truth = 4.62591e-4, .from_solved = 6.3278e-6, .iterations = 2, .inner = 914 },
    },
    .{
        .name = "clipper", .build = bench.clipper, .period = 1e-8, .nodes = 3,
        .steps = 200, .harmonics = 30, .exact = 150, .doubt = 3.3e-4, .settle = 4,
        .balance = .{ .from_truth = 5.62297e-3, .from_solved = 1.7131e-7, .iterations = 6, .inner = 87 },
        .shooting = .{ .from_truth = 1.06655e-3, .from_solved = 9.3474e-4, .iterations = 2, .inner = 828 },
    },
    .{
        .name = "oscillator", .build = bench.oscillator, .period = bench.fixture.oscillator.guess_period, .nodes = 1,
        .steps = 500, .harmonics = 8, .exact = 24, .doubt = 3e-12, .settle = 0, .start = .{ .initial = &.{ bench.fixture.oscillator.guess_volts, 0 } }, .oscillator = .{ .entry = .from(1), .level = 0 },
        .balance = .{ .from_truth = 5.86461e-4, .from_solved = 5.86637e-4, .iterations = 4, .inner = 30 },
        .shooting = .{ .from_truth = 8.4926e-5, .from_solved = 8.5695e-5, .iterations = 4, .inner = 4008 },
    },
};

// ---- private ----

/// One periodic steady state of `circuit`.
fn steadyState(gpa: Allocator, arena: Allocator, circuit: *const Circuit, case: Case, steady: plan.Steady, steps: u32, harmonics: u16, accuracy: core.Accuracy) !run.Report {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = &.{.{ .analysis = run.tagOf("pss"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .pss = &.{.{ .period = case.period, .steps = steps, .harmonics = harmonics, .start = case.start, .oscillator = case.oscillator, .moved = case.moved }} },
        .accuracy = accuracy,
        .machine = &machine,
        .overrides = .{ .steady = steady },
    });
    try testing.expectEqual(.complete, report.statuses[0]);
    return report;
}

fn periodOf(result: core.Result) f64 {
    return result.data[(result.npoints - 1) * result.varnames.len];
}

/// Unknown `unknown` of a harmonic balance's samples at `phase` of its
/// period: the trigonometric polynomial through them.
fn at(exact: core.Result, unknown: usize, phase: f64) f64 {
    const samples = exact.npoints - 1;
    const count: f64 = @floatFromInt(samples);
    var sum: f64 = 0;
    for (0..samples) |index| {
        const angle = std.math.pi * (phase - @as(f64, @floatFromInt(index)) / count);
        const value = exact.data[index * exact.varnames.len + 1 + unknown];
        const s = @sin(angle);
        if (@abs(s) < 1e-13) return value;
        sum += value * @sin(count * angle) / (count * s);
    }
    return sum;
}

/// The largest distance of a run's node voltages from `exact`, over its points.
fn distance(result: core.Result, exact: core.Result, nodes: usize) f64 {
    const stride = result.varnames.len;
    var worst: f64 = 0;
    for (0..result.npoints) |point| {
        const phase = @as(f64, @floatFromInt(point)) / @as(f64, @floatFromInt(result.npoints - 1));
        for (0..nodes) |node| worst = @max(worst, @abs(result.data[point * stride + 1 + node] - at(exact, node, phase)));
    }
    return worst;
}

/// The last period of a transient at `steps` a period, settled `case.settle` periods.
fn settled(gpa: Allocator, arena: Allocator, circuit: *const Circuit, case: Case, steps: u32) !core.Result {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = case.period * @as(f64, @floatFromInt(case.settle)), .print_step = case.period / @as(f64, @floatFromInt(steps)), .grid = .fixed }} },
        .accuracy = solved,
        .machine = &machine,
    });
    try testing.expectEqual(.complete, report.statuses[0]);
    var last = report.results[0];
    // Rounding may leave a sliver of a step before the end.
    try testing.expect(last.npoints - (case.settle * steps + 1) <= 1);
    last.data = last.data[(case.settle - 1) * steps * last.varnames.len ..];
    last.npoints = steps + 1;
    return last;
}

// ---- tests ----

test "the truth of every periodic case: fewer harmonics and the settled transient agree with it within its doubt" {
    // Oracle: two other routes to the same orbit. Harmonic balance on three quarters of
    // the harmonics; and the core's transient at 400 and 800 fixed steps a period, run
    // until the start is forgotten, whose second-order error extrapolates away. An
    // oscillator's transient has no fixed phase: `tests/steady.zig` holds it to the
    // collection's own run.
    const gpa = testing.allocator;
    for (cases) |case| {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var circuit = try case.build(gpa);
        defer circuit.deinit();
        const exact = (try steadyState(gpa, arena, &circuit, case, .harmonic_balance, case.steps, case.exact, solved)).results[0];
        const fewer = (try steadyState(gpa, arena, &circuit, case, .harmonic_balance, case.steps, case.exact * 3 / 4, solved)).results[0];
        var worst = distance(fewer, exact, case.nodes);
        if (case.settle > 0) {
            const coarse = try settled(gpa, arena, &circuit, case, 400);
            const fine = try settled(gpa, arena, &circuit, case, 800);
            const stride = coarse.varnames.len;
            for (0..401) |point| for (0..case.nodes) |node| {
                const half = fine.data[2 * point * stride + 1 + node];
                const limit = half + (half - coarse.data[point * stride + 1 + node]) / 3;
                worst = @max(worst, @abs(limit - at(exact, node, @as(f64, @floatFromInt(point)) / 400)));
            };
        }
        errdefer std.debug.print("{s}: {e} V (doubt {e})\n", .{ case.name, worst, case.doubt });
        try testing.expect(worst <= case.doubt);
    }
}

test "harmonic balance and shooting at the default tolerances are no further from the truth than before they kept their last updates" {
    // Oracle: the truth; the same grid or harmonics solved fully; and `Before`, the
    // figures of the code that dropped the updates, which this one must keep the
    // iterations of. An update later Newton's part is of second order: under a tenth.
    const gpa = testing.allocator;
    for (cases) |case| {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var circuit = try case.build(gpa);
        defer circuit.deinit();
        const exact = (try steadyState(gpa, arena, &circuit, case, .harmonic_balance, case.steps, case.exact, solved)).results[0];
        for ([_]plan.Steady{ .harmonic_balance, .shooting }, [_]Before{ case.balance, case.shooting }) |steady, before| {
            const full = (try steadyState(gpa, arena, &circuit, case, steady, case.steps, case.harmonics, solved)).results[0];
            const report = try steadyState(gpa, arena, &circuit, case, steady, case.steps, case.harmonics, .{});
            const result = report.results[0];
            var from_solved: f64 = 0;
            for (0..full.npoints) |point| for (0..case.nodes) |node| {
                const index = point * full.varnames.len + 1 + node;
                from_solved = @max(from_solved, @abs(full.data[index] - result.data[index]));
            };
            const from_truth = distance(result, exact, case.nodes);
            errdefer std.debug.print("{s}, {t}: {e} V from the truth (before {e}), {e} V from the solved grid (before {e}), {d} and {d} iterations\n", .{ case.name, steady, from_truth, before.from_truth, from_solved, before.from_solved, report.iterations[0], report.steps[0].iterations });
            try testing.expect(from_truth <= (1 + cancelling) * before.from_truth + case.doubt);
            try testing.expect(from_solved <= left * before.from_solved);
            try testing.expect(report.iterations[0] <= before.iterations);
            try testing.expect(report.steps[0].iterations <= before.inner);
        }
    }
}

test "an orbit moved along its kept sensitivities and one run again from its moved start are equally near the solved one" {
    // Oracle: the same grid solved fully, and `Before`: each way must leave under a tenth
    // of what the dropped update left. Left to itself, a circuit this small keeps its
    // sensitivities. The second way costs one more period and says so. The oscillator's
    // period moves too.
    const gpa = testing.allocator;
    for ([_]usize{ 0, cases.len - 1 }) |index| {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var case = cases[index];
        var circuit = try case.build(gpa);
        defer circuit.deinit();
        const full = (try steadyState(gpa, arena, &circuit, case, .shooting, case.steps, case.harmonics, solved)).results[0];
        const free = try steadyState(gpa, arena, &circuit, case, .shooting, case.steps, case.harmonics, .{});
        try testing.expectEqual(Moved.by_sensitivities, free.steps[0].moved.?);
        for ([_]Moved{ .by_sensitivities, .by_period }) |way| {
            case.moved = way;
            const report = try steadyState(gpa, arena, &circuit, case, .shooting, case.steps, case.harmonics, .{});
            const result = report.results[0];
            try testing.expectEqual(way, report.steps[0].moved.?);
            try testing.expectEqual(free.iterations[0], report.iterations[0]);
            try testing.expectEqual(free.steps[0].accepted + if (way == .by_period) case.steps else 0, report.steps[0].accepted);
            if (way == .by_sensitivities) try testing.expectEqualSlices(u64, @ptrCast(free.results[0].data), @ptrCast(result.data));
            var worst: f64 = 0;
            for (0..full.npoints) |point| for (0..case.nodes) |node| {
                const at_node = point * full.varnames.len + 1 + node;
                worst = @max(worst, @abs(full.data[at_node] - result.data[at_node]));
            };
            errdefer std.debug.print("{s}, {t}: {e} V from the solved grid\n", .{ case.name, way, worst });
            try testing.expect(worst <= left * case.shooting.from_solved);
            try testing.expectApproxEqRel(periodOf(full), periodOf(result), 1e-9);
        }
    }
}

test "an oscillator's harmonic balance starts where its phase condition puts it, whatever the harmonics" {
    // Oracle: the pinned current's level, zero, and the same harmonics solved fully. The
    // phase row's own residual left out of Newton's right-hand side, the pin drifts by 6e-6
    // to 2e-5 A and the whole orbit is 0.6 to 1.7 mV late, under a test that passes (SC11).
    const gpa = testing.allocator;
    const case = cases[cases.len - 1];
    var circuit = try case.build(gpa);
    defer circuit.deinit();
    for ([_]u16{ 8, 12, 24 }) |harmonics| {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const full = (try steadyState(gpa, arena, &circuit, case, .harmonic_balance, case.steps, harmonics, solved)).results[0];
        const result = (try steadyState(gpa, arena, &circuit, case, .harmonic_balance, case.steps, harmonics, .{})).results[0];
        const pin = result.data[1 + case.oscillator.?.entry.index()];
        const late = distance(result, full, case.nodes);
        errdefer std.debug.print("{d} harmonics: {e} V from the solved orbit, the pin at {e} A\n", .{ harmonics, late, pin });
        try testing.expect(late <= 1e-6);
        try testing.expect(@abs(pin) <= 1e-9);
    }
}
