//! Suite: a BSIM3SOI-DD transistor whose body floats, at SPICE's options
//! (docs/DECISIONS.md K26): its operating point, its response and a transient
//! against ngspice, the operating point by its own residual, the name of the
//! unknown taken under `pivtol`, and one answer whatever solver is asked. It
//! skips in a build without the model (`-Dmodels=...,b3soidd`).
//! Cites: `fixtures/soi_body.py` (ngspice, solved); docs/DECISIONS.md K26.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const solver = @import("solver");
const assembly = @import("assembly");
const techniques = @import("techniques");
const operating_point = @import("operating_point");
const sched = @import("sched");
const plan = @import("plan");
const run = @import("run");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;
const technique = techniques.Module(.charge_flux_mna);

/// ngspice's answers.
const fixture: Fixture = @import("fixtures/soi_body.zon");

/// Their shape.
const Fixture = struct {
    point: f64,
    response: []const struct { hertz: f64, volts: f64, radians: f64 },
    wave: []const struct { seconds: f64, volts: f64 },
};

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// The output node.
const output = 2;

// ---- private ----

/// The fixture's deck: nodes `vdd`, `g` and `out`, the gate's source second.
fn build(gpa: Allocator) !Circuit {
    const kind = std.meta.stringToEnum(device.Kind, "b3soidd") orelse return error.SkipZigTest;
    const card = try device.prepare(gpa, kind, &.{ .{ .name = "tox", .value = 5e-9 }, .{ .name = "tsi", .value = 1e-7 }, .{ .name = "tbox", .value = 1e-7 }, .{ .name = "vth0", .value = 0.4 }, .{ .name = "u0", .value = 400 }, .{ .name = "rsh", .value = 200 }, .{ .name = "w", .value = 4e-6 }, .{ .name = "l", .value = 0.4e-6 } }, &.{});
    defer gpa.free(card);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 2, .waveform_values = 7, .resistors = 1, .capacitors = 1, .batches = 1 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    const gate = b.node("g");
    const out = b.node("out");
    b.voltageSource(vdd, ground, 1.5);
    b.voltageWaveform(gate, ground, .{ .pulse = .{ .low = 0.8, .high = 0.2, .delay = 200e-12, .rise = 100e-12, .fall = 100e-12, .width = 1e-9 } });
    b.resistor(vdd, out, 2e3);
    b.capacitor(out, ground, 20e-15);
    const batch = try device.productionCard(&b, kind, card, 1);
    try batch.instance(&b, &.{ out, gate, ground, ground }, &.{});
    return b.finish();
}

fn session(gpa: Allocator, arena: Allocator, circuit: *const Circuit, queries: []const core.Query, parameters: run.Parameters, overrides: plan.Overrides) !run.Report {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 4);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .queries = queries, .parameters = parameters, .machine = &machine, .overrides = overrides });
    for (report.statuses, report.refusals) |status, refusal| {
        try testing.expectEqual(null, refusal);
        try testing.expectEqual(sched.Status.complete, status);
    }
    return report;
}

// ---- tests ----

test "a floating body's operating point and response are ngspice's within 0.1% at SPICE's options, and the unknown under pivtol is named" {
    // Oracle: ngspice, Newton solved a thousand times tighter (the fixture). The unknown
    // is no node of the netlist: it is the transistor's own body.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try build(gpa);
    defer circuit.deinit();
    const report = try session(gpa, arena.allocator(), &circuit, &.{ .{ .analysis = run.tagOf("op"), .params = 0 }, .{ .analysis = run.tagOf("ac"), .params = 0 } }, .{
        .op = &.{.{}},
        .ac = &.{.{ .source = .from(1), .sweep = .{ .scale = .decade, .points = 1, .start = 1e6, .stop = 1e11 } }},
    }, .{});
    const point = report.results[0].data;
    try testing.expectApproxEqRel(fixture.point, point[output], 1e-3);
    for (report.small_pivots) |named| try testing.expect(named.?.index() >= circuit.nodeCount());
    const wave = report.results[1];
    const stride = 2 * wave.varnames.len;
    for (fixture.response, 0..) |want, row| {
        const value = wave.data[row * stride ..][2 * (1 + output) ..][0..2];
        errdefer std.debug.print("at {e} Hz: {e} at {e}, ngspice {e} at {e}\n", .{ want.hertz, std.math.hypot(value[0], value[1]), std.math.atan2(value[1], value[0]), want.volts, want.radians });
        const far = std.math.hypot(value[0] - want.volts * @cos(want.radians), value[1] - want.volts * @sin(want.radians));
        try testing.expect(far <= 1e-3 * want.volts);
    }
}

test "every row of that operating point balances to a millionth of its own currents, the body's of 1e-16 S too" {
    // Oracle: Kirchhoff's law: the residual at the published point, evaluated afresh, against
    // the sum of the magnitudes of the row's own terms, `|J| |x|`, not against `abstol`,
    // which is ten thousand times the body's whole current.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try build(gpa);
    defer circuit.deinit();
    const report = try session(gpa, arena.allocator(), &circuit, &.{.{ .analysis = run.tagOf("op"), .params = 0 }}, .{ .op = &.{.{}} }, .{});
    const x = report.results[0].data;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    var layout: assembly.Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var system = try technique.unknowns(gpa, &circuit, layout);
    defer system.deinit();
    const pattern = system.conductance.pattern;
    var symbolic: solver.linear.sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    const context: operating_point.Context(technique) = .{
        .circuit = &circuit,
        .layout = layout,
        .system = &system,
        .linear = .{ .member = .{ .sparse_lu = .{ .symbolic = &symbolic } } },
        .accuracy = .{},
        .pool = &pool,
        .width = .w1,
        .site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) },
    };
    var batch: operating_point.Batch(technique) = try .init(gpa, context, 1);
    defer batch.deinit(gpa);
    try batch.prepare(gpa, context, &.{.{}});
    batch.stampStepSize(context);
    @memcpy(batch.x[0..x.len], x);
    assembly.seedLimits(&circuit, layout, &batch.stage, batch.x, &pool);
    assembly.linearize(.iteration, &circuit, layout, &batch.stage, batch.x, &pool, .w1, context.site);
    technique.assemble(&system, batch.stage, &batch.planes, batch.x[0..x.len], &pool, .w1, context.site);
    const terms = try gpa.alloc(f64, x.len);
    defer gpa.free(terms);
    @memset(terms, 0);
    for (0..x.len) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        terms[pattern.row_of[slot].index()] += @abs(batch.planes.jacobian[slot] * x[column]);
    };
    var least = std.math.inf(f64);
    for (terms, batch.planes.residual[0..x.len], 0..) |sum, residual, row| {
        errdefer std.debug.print("row {d}: {e} of {e}\n", .{ row, residual, sum });
        try testing.expect(@abs(residual) <= 1e-6 * sum);
        least = @min(least, sum);
    }
    try testing.expect(least < 1e-13);
}

test "its transient at SPICE's options is ngspice's within a thousandth of the swing, by the sparse, the dense and the held factor" {
    // Oracle: ngspice at steps of 1 ps with Newton solved (the fixture); each solver pinned.
    const gpa = testing.allocator;
    for ([_]plan.Overrides{ .{}, .{ .unknowns = .whole }, .{ .linear = .dense_lu }, .{ .linear = .held_factor } }) |overrides| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var circuit = try build(gpa);
        defer circuit.deinit();
        const report = try session(gpa, arena.allocator(), &circuit, &.{.{ .analysis = run.tagOf("tran"), .params = 0 }}, .{ .op = &.{.{}}, .tran = &.{.{ .end = 2.5e-9, .print_step = 2e-12 }} }, overrides);
        try testing.expect(report.small_pivots[0] != null);
        const wave = report.results[0];
        const stride = wave.varnames.len;
        for (fixture.wave) |want| {
            const at = for (0..wave.npoints) |row| {
                if (wave.data[row * stride] >= want.seconds) break row;
            } else return error.Short;
            const after = wave.data[at * stride ..][0..stride];
            const before = if (at == 0) after else wave.data[(at - 1) * stride ..][0..stride];
            const along = if (at == 0) 0 else (want.seconds - before[0]) / (after[0] - before[0]);
            const got = before[1 + output] + along * (after[1 + output] - before[1 + output]);
            errdefer std.debug.print("at {e} s: {e}, ngspice {e}; {any}\n", .{ want.seconds, got, want.volts, overrides.linear });
            try testing.expectApproxEqAbs(want.volts, got, 1e-3 * 0.16);
        }
    }
}
