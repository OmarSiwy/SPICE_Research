//! Suite: which iterations device limiting refuses. A Newton step is
//! refused where a limiter moved a device's branch voltage, and nowhere
//! else (docs/DECISIONS.md SC4, SC6): a device evaluated again at its own
//! point is never refused, a clamped junction always is, and a transient
//! whose rails no source holds takes ngspice's steps.
//! Cites: ngspice `devsup.c` (`DEVpnjlim`, `DEVfetlim`, `DEVlimvds`);
//! VAMS 9.17.3 (at convergence `$limit` returns its access function).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const assembly = @import("assembly");
const plan = @import("plan");
const run = @import("run");
const circuits = @import("circuits");
const cards = @import("bench_cards");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// The production models that limit, each with a card of its own polarity.
const limiting = [_]struct { kind: device.Kind, card: []const device.Parameter }{
    .{ .kind = .bsim4va, .card = cards.bsim4_nch.parameters },
    .{ .kind = .bsim4va, .card = cards.bsim4_pch.parameters },
    .{ .kind = .mos1, .card = &.{} },
    .{ .kind = .diode, .card = &.{} },
};

/// Bias points of one device, one a lane.
const points = 256;

// ---- private ----

/// One device of `kind`, every terminal on a node of its own.
fn single(gpa: Allocator, kind: device.Kind, parameters: []const device.Parameter) !Circuit {
    const terminals = device.layoutOf(kind).terminal_count;
    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 4, .batches = 1 });
    errdefer builder.deinit();
    const nodes = [_]core.circuit.NodeId{ builder.node("a"), builder.node("b"), builder.node("c"), builder.node("d") };
    const values = try device.prepare(gpa, kind, parameters, &.{});
    defer gpa.free(values);
    const card = try device.productionCard(&builder, kind, values, 1);
    try card.instance(&builder, nodes[0..terminals], &.{});
    return builder.finish();
}

/// Which lanes a device of `circuit` refuses at the unknowns `x`, one
/// point a lane, last evaluated at `previous`, `width` lanes at a time.
fn refused(gpa: Allocator, circuit: *const Circuit, previous: []const f64, x: []const f64, width: exec.Width, flags: []bool) !void {
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    try testing.expectEqual(@as(usize, layout.entry_count) * flags.len, x.len);
    var stage: assembly.Stage = try .init(gpa, circuit, layout, @intCast(flags.len), .none);
    defer stage.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    assembly.seedLimits(circuit, layout, &stage, previous, &pool);
    assembly.linearize(.iteration, circuit, layout, &stage, x, &pool, width, .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) });
    assembly.limitedLanes(circuit, layout, &stage, flags);
}

test "a diode stands where its slope foretold it for a millivolt, and not for more" {
    // Oracle: the diode law, by hand. At 0.6 V a default diode carries 1e-14 A exp(0.6 / Vt), 0.12 mA. A step of u thermal voltages leaves it
    // exp(u) - 1 - u of that off its line, which is a thousandth of the new current at u = 0.0448, 1.16 mV at 27 degrees.
    const gpa = testing.allocator;
    var circuit = try single(gpa, .diode, &.{});
    defer circuit.deinit();
    var layout: assembly.Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    const steps = [_]f64{ 0, 1e-5, 1.1e-3, 1.2e-3, 26e-3, -1.1e-3, -1.2e-3, std.math.nan(f64) };
    const stands = [_]bool{ true, true, true, false, false, true, false, false };
    var stage: assembly.Stage = try .init(gpa, &circuit, layout, steps.len, .none);
    defer stage.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const site: assembly.Site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) };
    const x = try gpa.alloc(f64, @as(usize, layout.entry_count) * steps.len);
    defer gpa.free(x);
    @memset(x, 0);
    @memset(x[0..steps.len], 0.6);
    const voltage = try gpa.alloc(bool, layout.entry_count - 1);
    defer gpa.free(voltage);
    @memset(voltage, true);
    assembly.seedLimits(&circuit, layout, &stage, x, &pool);
    assembly.linearize(.iteration, &circuit, layout, &stage, x, &pool, .w1, site);
    // Nothing is foretold before anything was kept.
    try testing.expect(!stage.foretold.holds(&circuit, layout, &stage, x, voltage, .{}, 0));
    try stage.foretold.keep(gpa, &stage, x);
    for (steps, x[0..steps.len]) |step, *volts| volts.* += step;
    assembly.linearize(.iteration, &circuit, layout, &stage, x, &pool, .w1, site);
    for (stands, 0..) |stood, lane| {
        errdefer std.debug.print("a step of {e} V\n", .{steps[lane]});
        try testing.expectEqual(stood, stage.foretold.holds(&circuit, layout, &stage, x, voltage, .{}, lane));
    }
}

test "a device evaluated again at its own point is not refused, whichever way it conducts" {
    // Oracle: ngspice's three limiters return the new voltage where it equals the old one,
    // so none moves anything; read from `devsup.c`, not from the models. The points are
    // random, so no terminal is a rounder number than a rail that drops leaves it.
    const gpa = testing.allocator;
    var random: std.Random.DefaultPrng = .init(38);
    for (limiting) |model| {
        try testing.expect(device.layoutOf(model.kind).limits);
        var circuit = try single(gpa, model.kind, model.card);
        defer circuit.deinit();
        const x = try gpa.alloc(f64, (circuit.unknown_count + 1) * points);
        defer gpa.free(x);
        for (x) |*value| value.* = -0.2 + 1.6 * random.random().float(f64);
        @memset(x[x.len - points ..], 0);
        for (std.enums.values(exec.Width)) |width| {
            var flags: [points]bool = undefined;
            try refused(gpa, &circuit, x, x, width, &flags);
            for (flags, 0..) |flag, lane| if (flag) {
                std.debug.print("{t}, {t}: point {d} is refused\n", .{ model.kind, width, lane });
                return error.UnmovedRefused;
            };
        }
    }
}

test "a clamped bulk junction and an iterate that is not a number are refused" {
    // Oracle: `DEVpnjlim` by hand. A junction that goes from 0 to 3 V, far over its critical
    // voltage, is cut to a few tenths. The channel's own voltages do not change, so the bulk
    // is the one terminal that moves. Lane 1 holds still, lane 2 is NaN.
    const gpa = testing.allocator;
    for ([_][]const device.Parameter{ cards.bsim4_nch.parameters, cards.bsim4_pch.parameters }, [_]f64{ 1, -1 }) |card, sign| {
        var circuit = try single(gpa, .bsim4va, card);
        defer circuit.deinit();
        const lanes = 3;
        const previous = try gpa.alloc(f64, (circuit.unknown_count + 1) * lanes);
        defer gpa.free(previous);
        @memset(previous, 0);
        for ([_]f64{ 0.3, 0.7, 0.1, 0 }, 0..) |volts, terminal| {
            for (0..lanes) |lane| previous[laneIndex(terminal, lane, lanes)] = sign * volts;
        }
        const x = try gpa.dupe(f64, previous);
        defer gpa.free(x);
        x[laneIndex(3, 0, lanes)] = sign * 3;
        x[laneIndex(1, 2, lanes)] = std.math.nan(f64);
        for (std.enums.values(exec.Width)) |width| {
            var flags: [lanes]bool = undefined;
            try refused(gpa, &circuit, previous, x, width, &flags);
            try testing.expectEqual([lanes]bool{ true, false, true }, flags);
        }
    }
}

test "a transient on a resistive supply mesh takes ngspice's steps" {
    // Oracle: stock ngspice 47 on the same deck, and 45.2: 120 points with the first, no step
    // rejected, 284 iterations. The deck is `mesh_16` of `research/vs-ngspice/compare.py`
    // with transistors of a width and a length alone, as `cmosGrid` makes them; with its
    // junction areas ngspice takes 278. No source holds the rails, so a transistor that
    // conducts backwards has no terminal at a round number.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosGrid(gpa, .bsim4va, .{ .rows = 4, .stages = 4, .segments = 2, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 1e-9, .print_step = 10e-12, .published = .linearised }} },
        .machine = &machine,
        // ngspice solves exactly; the planner would hold this mesh's factor, and take 283.
        .overrides = .{ .linear = .sparse_lu },
    });
    try testing.expectEqual(.complete, report.statuses[0]);
    try testing.expectEqual(@as(u32, 119), report.steps[0].accepted);
    try testing.expectEqual(@as(u32, 0), report.steps[0].rejected);
    try testing.expectEqual(@as(u32, 284), report.steps[0].iterations);
}
