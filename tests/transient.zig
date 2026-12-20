//! Suite: the transient analysis through the spine. Closed forms (an RC
//! step, a ringing RLC), the observed order of each integrator inside the
//! loop, the research collection's hand-worked transient of the shared
//! example, charge conservation on a floating capacitor network,
//! breakpoints landed bit for bit, lanes against their runs alone and one
//! worker against several.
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

test "an RC driven by a ramp follows its closed form within its tolerance, tighter as reltol falls" {
    // Oracle: the closed form of `rampResponse`. ngspice's bound lets each step err by
    // trtol times reltol of the charge over the step (cktterr.c), which on this RC sums
    // to 10 to 80 reltol of the 1 V swing over the run (measured: 14, 32 and 80 at
    // reltol 1e-3, 1e-4 and 1e-5); the error at every accepted point must stay below
    // 100 reltol and fall with reltol.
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
        try testing.expect(worst < 100 * reltol);
        try testing.expect(worst < previous);
        previous = worst;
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
