//! Suite: how far harmonic balance and shooting are from the truth at the
//! default tolerances, on five circuits (docs/DECISIONS.md SC9).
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
const analyses = @import("analyses");
const bench = @import("fixtures/periodic.zig");
const Circuit = core.circuit.Circuit;
const pss = analyses.Module(.pss);

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// Newton far below every method's own error.
const solved: core.Accuracy = .{ .reltol = 1e-11, .vntol = 1e-14, .abstol = 1e-17, .itl4 = 50 };

/// One circuit: its period (an oscillator's guess), how many of its unknowns are node
/// voltages, the steps and harmonics a user asks for, and the harmonics of its truth.
const Case = struct {
    name: []const u8,
    build: *const fn (Allocator) anyerror!Circuit,
    period: f64,
    nodes: usize,
    steps: u32,
    harmonics: u16,
    exact: u16,
    settle: u32,
    start: pss.Start = .{ .operating_point = 0 },
    oscillator: ?pss.Oscillator = null,
};

const cases = [_]Case{
    .{ .name = "driven", .build = bench.driven, .period = 1.0 / bench.fixture.driven.hertz, .nodes = 5, .steps = 100, .harmonics = 8, .exact = 24, .settle = 20 },
    .{ .name = "diode", .build = bench.diodeBench, .period = 1.0 / bench.fixture.diode.hertz, .nodes = 2, .steps = 100, .harmonics = 10, .exact = 40, .settle = 40 },
    .{ .name = "rectifier", .build = bench.rectifier, .period = 1e-9, .nodes = 2, .steps = 200, .harmonics = 30, .exact = 150, .settle = 150 },
    .{ .name = "clipper", .build = bench.clipper, .period = 1e-8, .nodes = 3, .steps = 200, .harmonics = 30, .exact = 150, .settle = 4 },
    .{ .name = "oscillator", .build = bench.oscillator, .period = bench.fixture.oscillator.guess_period, .nodes = 1, .steps = 500, .harmonics = 8, .exact = 24, .settle = 0, .start = .{ .initial = &.{ bench.fixture.oscillator.guess_volts, 0 } }, .oscillator = .{ .entry = .from(1), .level = 0 } },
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
        .parameters = .{ .op = &.{.{}}, .pss = &.{.{ .period = case.period, .steps = steps, .harmonics = harmonics, .start = case.start, .oscillator = case.oscillator }} },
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

test "MEASURE" {
    const gpa = testing.allocator;
    for (cases) |case| {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var circuit = try case.build(gpa);
        defer circuit.deinit();
        const exact = (try steadyState(gpa, arena, &circuit, case, .harmonic_balance, case.steps, case.exact, solved)).results[0];
        const less = (try steadyState(gpa, arena, &circuit, case, .harmonic_balance, case.steps, case.exact * 3 / 4, solved)).results[0];
        std.debug.print("ROW {s}: truth, fewer harmonics {e}, period {e}\n", .{ case.name, distance(less, exact, case.nodes), periodOf(less) / periodOf(exact) - 1 });
        if (case.settle > 0) {
            var runs: [2]core.Result = undefined;
            for (&runs, [_]u32{ 400, 800 }) |*result, steps| result.* = try settled(gpa, arena, &circuit, case, steps);
            var worst: f64 = 0;
            for (0..401) |point| for (0..case.nodes) |node| {
                const coarse = runs[0].data[point * runs[0].varnames.len + 1 + node];
                const fine = runs[1].data[2 * point * runs[1].varnames.len + 1 + node];
                worst = @max(worst, @abs(fine + (fine - coarse) / 3 - at(exact, node, @as(f64, @floatFromInt(point)) / 400)));
            };
            std.debug.print("ROW {s}: transient at 400 steps {e}, 800 {e}, extrapolated {e}\n", .{ case.name, distance(runs[0], exact, case.nodes), distance(runs[1], exact, case.nodes), worst });
        }
        for ([_]plan.Steady{ .harmonic_balance, .shooting }) |steady| {
            const same = (try steadyState(gpa, arena, &circuit, case, steady, case.steps, case.harmonics, solved)).results[0];
            var near = case;
            near.start = .{ .initial = same.data[1..same.varnames.len] };
            near.period = periodOf(same);
            for ([_]Case{ case, near, case }, [_]core.Accuracy{ .{}, .{}, solved }, [_][]const u8{ "default", "default from the solved start", "solved" }) |from, accuracy, label| {
                const report = try steadyState(gpa, arena, &circuit, from, steady, case.steps, case.harmonics, accuracy);
                var apart: f64 = 0;
                for (0..same.npoints) |point| for (0..case.nodes) |node| {
                    const index = point * same.varnames.len + 1 + node;
                    apart = @max(apart, @abs(same.data[index] - report.results[0].data[index]));
                };
                std.debug.print("ROW {s} {t} {s}: from the solved grid {e}, period {e}\n", .{ case.name, steady, label, apart, periodOf(report.results[0]) / periodOf(same) - 1 });
                std.debug.print("ROW {s} {t} {s}: from truth {e}, period {e}, iterations {d}, inner {d}\n", .{ case.name, steady, label, distance(report.results[0], exact, case.nodes), periodOf(report.results[0]) / periodOf(exact) - 1, report.iterations[0], report.steps[0].iterations });
            }
        }
    }
    return error.Shown;
}
