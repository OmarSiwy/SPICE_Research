//! Suite: a noise run names every noise source of its devices that it leaves
//! out (docs/DECISIONS.md NO1). A BSIM4 amplifier's output noise against
//! ngspice's own, whose flicker part the fixture has alone: what the core
//! lacks is that and nothing else, and the report names it.
//! Cites: `tests/fixtures/ngspice_noise.py` (the deck) through
//! `tests/fixtures/ngspice_noise.zon`; docs/DEVICE_INTERFACE.md section 7, V18.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const sched = @import("sched");
const plan = @import("plan");
const run = @import("run");
const analyses = @import("analyses");
const ground = core.circuit.ground;
const cards = @import("fixtures/models/circuits.zig").cards;
const fixture: Fixture = @import("fixtures/ngspice_noise.zon");
const noise = analyses.Module(.noise);

/// The shape of `fixtures/ngspice_noise.zon`: densities at the output, in volts per root hertz.
const Fixture = struct {
    version: []const u8,
    points: []const struct { hertz: f64, total: f64, flicker: f64 },
};

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// Newton solved as the fixture's was.
const solved: core.Accuracy = .{ .reltol = 1e-9, .abstol = 1e-18, .vntol = 1e-12, .itl1 = 1000 };

// ---- tests ----

test "a BSIM4 amplifier's noise is ngspice's without the flicker source its report names" {
    // Oracle: ngspice's density with its flicker part taken out of the square. The core's
    // resistor is at 300 K and ngspice's at 300.15, which moves the density 2.5e-4 of
    // itself; the bound is 1e-3. At 1 kHz the core is 33.6 times too low.
    const gpa = testing.allocator;
    const geometry: []const device.Parameter = &.{ .{ .name = "w", .value = 0.4e-6 }, .{ .name = "l", .value = 0.1e-6 }, .{ .name = "ad", .value = 0.1e-12 }, .{ .name = "as", .value = 0.1e-12 }, .{ .name = "pd", .value = 1.3e-6 }, .{ .name = "ps", .value = 1.3e-6 } };
    const card = try device.prepare(gpa, .bsim4va, cards.bsim4_nch.parameters, geometry);
    defer gpa.free(card);
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 2, .resistors = 1, .batches = 1 });
        errdefer b.deinit();
        const vdd = b.node("vdd");
        const gate = b.node("g");
        const out = b.node("out");
        b.voltageSource(vdd, ground, 1.2);
        b.voltageSource(gate, ground, 0.6);
        b.resistor(vdd, out, 10e3);
        const m1 = try device.productionCard(&b, .bsim4va, card, 1);
        try m1.instance(&b, &.{ out, gate, ground, ground }, &.{});
        break :built try b.finish();
    };
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 4);
    defer ledger.deinit(gpa);
    const row: noise.Params = .{ .output = .from(2), .source = .from(1), .sweep = .{ .scale = .decade, .points = 1, .start = 1, .stop = 1e9 } };
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = &.{ .{ .analysis = run.tagOf("noise"), .params = 0 }, .{ .analysis = run.tagOf("op"), .params = 0 } },
        .parameters = .{ .op = &.{.{}}, .noise = &.{row} },
        .accuracy = solved,
        .machine = &machine,
    });
    try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    const result = report.results[0];
    try testing.expectEqual(fixture.points.len, result.npoints);
    const stride = result.varnames.len;
    for (fixture.points, 0..) |point, index| {
        try testing.expectApproxEqRel(point.hertz, result.data[index * stride], 1e-9);
        const density = result.data[index * stride + 1];
        errdefer std.debug.print("{e} Hz: {e}, ngspice {e} of which flicker {e}\n", .{ point.hertz, density, point.total, point.flicker });
        // Far under the flicker, ngspice's two figures leave no digits of the rest.
        if (point.hertz >= 999) try testing.expectApproxEqRel(@sqrt(point.total * point.total - point.flicker * point.flicker), density, 1e-3);
        try testing.expect(density < point.total);
        if (index == 3) try testing.expectApproxEqRel(33.6, point.total / density, 2e-3);
    }

    const left_out = report.omitted_noise[0];
    try testing.expectEqual(1, left_out.len);
    try testing.expectEqualStrings("bsim4va", left_out[0].model);
    try testing.expectEqualStrings("flicker", left_out[0].source);
    try testing.expectEqual(0, left_out[0].batch);
    try testing.expectEqual(1, left_out[0].devices);
    // An operating point reads no noise, so it leaves none out.
    try testing.expectEqual(0, report.omitted_noise[1].len);
}
