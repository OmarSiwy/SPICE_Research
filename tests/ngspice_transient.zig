//! Suite: the transient against ngspice 47 on four decks a committed
//! generator writes (an RC pulse train, a rectifier with the hand-written
//! EM1, an inverter chain with the hand-written SQL, a CMOS chain of the
//! production BSIM4 against ngspice's own BSIM4), each a fixture with
//! its own tolerance (decision 6.12): capped at 2 ps against ngspice
//! capped; at the default step control no further from that reference
//! than ngspice is, on about as many points; and the RC deck's accepted
//! grid against ngspice's. All of that is ngspice mode (docs/DECISIONS.md
//! SC7): agreement with the point ngspice publishes finds bugs and measures
//! no accuracy. A run that publishes the updated point is judged on two
//! decks against ngspice's own steps solved fully, and against the truth.
//! Cites: `tests/fixtures/ngspice_transient.py` (the decks, the reference,
//! the reasons) through `tests/fixtures/ngspice_transient.zon`; build brief
//! decision 6.12 (a tolerance per fixture; ngspice is not a 1e-6 oracle).
//!
//! Contents: the tests, and `pub fn invertersOnPoints(gpa: Allocator) anyerror!void`, a known gap's check.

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
const registry = @import("registry");
const sky130 = @import("fixtures/sky130.zig");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;
const fixture: Fixture = @import("fixtures/ngspice_transient.zon");
const cards = @import("fixtures/models/circuits.zig").cards;
const Published = analyses.Module(.tran).Published;

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// One run of ngspice: its times and, per watched node, its values.
const Run = struct {
    times: []const f64,
    values: []const []const f64,
};

/// What a run that publishes the updated point is held to, at the default
/// step control: ngspice's steps with Newton solved 1e4 times tighter, per
/// node the truth and its slope at those times, and how far from the truth
/// ngspice's published points are.
const Updated = struct {
    solved_volts: f64,
    ngspice_error_volts: f64,
    solved: Run,
    truth: []const []const f64,
    slopes: []const []const f64,
};

/// How much further than ngspice an updated run may be from the truth, as a
/// share: on one deck Newton's part and the steps' part of ngspice's error may
/// cancel. Here its own solved steps are 0.25% and 0.6% further than its points.
const cancelling = 0.01;

/// One deck of the fixture: its tolerances (with their reason) on the
/// capped run and on the default run, ngspice's two runs, and for the RC
/// deck how far they lie from its closed form.
const Deck = struct {
    capped_volts: f64,
    default_volts: f64,
    reason: []const u8,
    print_step: f64,
    end: f64,
    closed_form_capped_volts: f64 = 0,
    closed_form_default_volts: f64 = 0,
    /// Every accepted point at least the generator's spacing apart.
    capped: Run,
    /// Every accepted point.
    default: Run,
    default_rejected: u32,
    default_iterations: u32,
    /// Every unknown at t = 0, of a run that solves no operating point.
    given: ?[]const f64 = null,
    /// The nodes the operating point it starts from holds, and at how many volts.
    held: []const struct { []const u8, f64 } = &.{},
    updated: ?Updated = null,
};

/// What one of the core's runs gave.
const Ran = struct { result: core.Result, steps: registry.analysis.Steps };

const Fixture = struct {
    version: []const u8,
    cap: f64,
    rc_pulse: Deck,
    rc_given: Deck,
    rc_held: Deck,
    sky130_cells: Deck,
    line_matched: Deck,
    line_open: Deck,
    line_shorted: Deck,
    line_ring: Deck,
    rectifier: Deck,
    inverter_chain: Deck,
    bsim4_chain: Deck,
    sky130_chain: Deck,
    sky130_drawn: Deck,
    mesfet_gate: Deck,
};

/// The inverter chain's length.
const stages = 5;

/// The nodes the inverter chain watches, in the fixture's order.
const chain_nodes: []const []const u8 = &.{ "v(o0)", "v(o1)", "v(o2)", "v(o3)", "v(o4)" };

/// The nodes the BSIM4 chain watches, in the fixture's order.
const bsim4_nodes: []const []const u8 = &.{ "v(s1)", "v(s2)", "v(s3)", "v(s4)", "v(s5)" };

/// The check of the known gap `settled_device_currents`. Oracle: the same
/// deck, point by point. ngspice iterates since release 47 until every device's own
/// current has settled too; after one iteration more on a level 1 MOS its step
/// is 0.07 ps shorter at 177 ps. With BSIM4 that test has not asked for one more yet.
pub fn invertersOnPoints(gpa: Allocator) anyerror!void {
    var circuit = try inverterChain(gpa);
    defer circuit.deinit();
    try checkDeck(gpa, &circuit, fixture.inverter_chain, chain_nodes, .same);
}

// ---- private ----

/// One run at `step_max` (0: ngspice's default) that publishes `published`: its waveform, in `arena`, and its counts.
fn runDeck(gpa: Allocator, arena: Allocator, pool: *exec.Pool, circuit: *const Circuit, deck: Deck, step_max: f64, published: Published) !Ran {
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), 2);
    defer ledger.deinit(gpa);
    const held = try arena.alloc(@import("operating_point").Nodeset, deck.held.len);
    for (held, deck.held) |*hold, asked| {
        const node = for (0..circuit.nodeCount()) |index| {
            if (std.mem.eql(u8, circuit.nodeName(.from(index)), asked[0][2 .. asked[0].len - 1])) break index;
        } else unreachable;
        hold.* = .{ .node = .from(node), .volts = asked[1] };
    }
    const report = try run.run(gpa, arena, testing.io, pool, &ledger, .{
        .circuit = circuit,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .op = &.{.{ .held = held }}, .tran = &.{.{ .end = deck.end, .print_step = deck.print_step, .step_max = step_max, .published = published, .start = if (deck.given) |values| .{ .initial = values } else .{ .operating_point = 0 } }} },
        .machine = &machine,
    });
    try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    try testing.expectEqual(0, report.undecided.cells); // no point here is balanced between two states; a cell held off its balance is held
    return .{ .result = report.results[0], .steps = report.steps[0] };
}

/// The column of `name` in a transient result.
fn column(result: core.Result, name: []const u8) usize {
    for (result.varnames, 0..) |varname, index| if (std.mem.eql(u8, varname, name)) return index;
    unreachable;
}

/// The piecewise-linear interpolant of column `index` of `result` at `at`.
fn interpolate(result: core.Result, index: usize, at: f64) f64 {
    const width = result.varnames.len;
    var low: usize = 0;
    var high: usize = result.npoints - 1;
    while (high - low > 1) {
        const middle = (low + high) / 2;
        if (result.data[middle * width] <= at) low = middle else high = middle;
    }
    const span = result.data[high * width] - result.data[low * width];
    const theta = if (span == 0) 0 else (at - result.data[low * width]) / span;
    const before = result.data[low * width + index];
    return before + theta * (result.data[high * width + index] - before);
}

/// The largest distance, over the times and nodes of `reference`, between
/// `result` interpolated linearly and the reference.
fn deviation(result: core.Result, reference: Run, nodes: []const []const u8) f64 {
    std.debug.assert(nodes.len == reference.values.len);
    var worst: f64 = 0;
    for (nodes, reference.values) |node, values| {
        const index = column(result, node);
        for (reference.times, values) |at, want| worst = @max(worst, @abs(interpolate(result, index, at) - want));
    }
    return worst;
}

/// The largest distance between `result` and `reference` point by point,
/// times and values, when both have the same accepted points; from given
/// values the reference leaves out time zero.
fn pointwise(result: core.Result, reference: Run, nodes: []const []const u8) struct { time: f64, volts: f64 } {
    const zero = result.npoints - reference.times.len;
    std.debug.assert(zero <= 1);
    const width = result.varnames.len;
    var worst_time: f64 = 0;
    var worst_volts: f64 = 0;
    for (reference.times, zero..) |at, point| worst_time = @max(worst_time, @abs(result.data[point * width] - at));
    for (nodes, reference.values) |node, values| {
        const index = column(result, node);
        for (values, zero..) |want, point| worst_volts = @max(worst_volts, @abs(result.data[point * width + index] - want));
    }
    return .{ .time = worst_time, .volts = worst_volts };
}

fn rcPulse(gpa: Allocator) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .waveform_values = 7, .resistors = 1, .capacitors = 1 });
    errdefer b.deinit();
    const in = b.node("in");
    const out = b.node("out");
    b.voltageWaveform(in, ground, .{ .pulse = .{ .low = 0, .high = 1, .delay = 1e-9, .rise = 0.1e-9, .fall = 0.1e-9, .width = 4.9e-9, .period = 10e-9 } });
    b.resistor(in, out, 1e3);
    b.capacitor(out, ground, 1e-12);
    return b.finish();
}

fn rectifier(gpa: Allocator) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .waveform_values = 6, .resistors = 1, .capacitors = 1, .batches = 1 });
    errdefer b.deinit();
    const in = b.node("in");
    const out = b.node("out");
    b.voltageWaveform(in, ground, .{ .sine = .{ .offset = 0, .amplitude = 2, .frequency = 1e9 } });
    const q1 = try device.card(&b, .em1, .{ .bf = 100, .br = 2 }, 1);
    q1.instance(&b, .{ in, in, out }, .{ .is = 1e-14 });
    b.capacitor(out, ground, 1e-12);
    b.resistor(out, ground, 1e3);
    return b.finish();
}

fn inverterChain(gpa: Allocator) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2 + stages, .name_bytes = 32, .voltage_sources = 2, .waveform_values = 8, .resistors = stages, .capacitors = stages, .batches = 1 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    const in = b.node("in");
    b.voltageSource(vdd, ground, 1.8);
    b.voltageWaveform(in, ground, .{ .pulse = .{ .low = 0, .high = 1.8, .delay = 0.1e-9, .rise = 50e-12, .fall = 50e-12, .width = 1.9e-9, .period = 4e-9 } });
    const mos = try device.card(&b, .sql, .{ .vth = 0.5, .lambda = 0.05 }, stages);
    var previous = in;
    for (0..stages) |stage| {
        var name: [2]u8 = .{ 'o', '0' + @as(u8, @intCast(stage)) };
        const out = b.node(&name);
        b.resistor(vdd, out, 20e3);
        mos.instance(&b, .{ out, previous, ground }, .{ .k = 1e-3 });
        b.capacitor(out, ground, 10e-15);
        previous = out;
    }
    return b.finish();
}

/// Five CMOS inverters of the production BSIM4 on the round-4 cards, as
/// the generator's `bsim4_chain` deck: each transistor its own geometry,
/// so one card (and one batch) per polarity.
fn bsim4Chain(gpa: Allocator) !Circuit {
    const geometry_n: []const device.Parameter = &.{ .{ .name = "w", .value = 0.4e-6 }, .{ .name = "l", .value = 0.1e-6 }, .{ .name = "ad", .value = 0.1e-12 }, .{ .name = "as", .value = 0.1e-12 }, .{ .name = "pd", .value = 1.3e-6 }, .{ .name = "ps", .value = 1.3e-6 } };
    const geometry_p: []const device.Parameter = &.{ .{ .name = "w", .value = 0.8e-6 }, .{ .name = "l", .value = 0.1e-6 }, .{ .name = "ad", .value = 0.2e-12 }, .{ .name = "as", .value = 0.2e-12 }, .{ .name = "pd", .value = 2.1e-6 }, .{ .name = "ps", .value = 2.1e-6 } };
    const n_card = try device.prepare(gpa, .bsim4va, cards.bsim4_nch.parameters, geometry_n);
    defer gpa.free(n_card);
    const p_card = try device.prepare(gpa, .bsim4va, cards.bsim4_pch.parameters, geometry_p);
    defer gpa.free(p_card);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2 + stages, .name_bytes = 32, .voltage_sources = 2, .waveform_values = 8, .batches = 2 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    const in = b.node("in");
    b.voltageSource(vdd, ground, 1.2);
    b.voltageWaveform(in, ground, .{ .pulse = .{ .low = 0, .high = 1.2, .delay = 0.1e-9, .rise = 50e-12, .fall = 50e-12, .width = 0.45e-9, .period = 1e-9 } });
    const downs = try device.productionCard(&b, .bsim4va, n_card, stages);
    const ups = try device.productionCard(&b, .bsim4va, p_card, stages);
    var previous = in;
    for (0..stages) |stage| {
        var name: [2]u8 = .{ 's', '1' + @as(u8, @intCast(stage)) };
        const out = b.node(&name);
        try downs.instance(&b, &.{ out, previous, ground, ground }, &.{});
        try ups.instance(&b, &.{ out, previous, vdd, vdd }, &.{});
        previous = out;
    }
    return b.finish();
}

/// The generator's `mesfet_gate`: a gate behind a capacitor, the drain behind a resistor.
fn mesfetGate(gpa: Allocator, kind: device.Kind) !Circuit {
    const card = try device.prepare(gpa, kind, &.{
        .{ .name = "vto", .value = -1.5 },    .{ .name = "beta", .value = 1e-2 },   .{ .name = "alpha", .value = 2 },
        .{ .name = "lambda", .value = 0.05 }, .{ .name = "cgs", .value = 3e-13 }, .{ .name = "cgd", .value = 5e-14 },
    }, &.{});
    defer gpa.free(card);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 5, .name_bytes = 16, .voltage_sources = 3, .waveform_values = 9, .resistors = 2, .capacitors = 2, .batches = 1 });
    errdefer b.deinit();
    const a = b.node("a");
    const gate = b.node("g");
    const bias = b.node("b");
    const supply = b.node("vdd");
    const drain = b.node("d");
    b.voltageWaveform(a, ground, .{ .pulse = .{ .low = -3, .high = 0, .delay = 0.5e-9, .rise = 50e-12, .fall = 50e-12, .width = 1e-9, .period = 3e-9 } });
    b.voltageSource(bias, ground, -1);
    b.voltageSource(supply, ground, 2);
    b.capacitor(a, gate, 1e-12);
    b.resistor(gate, bias, 10e3);
    b.resistor(supply, drain, 200);
    b.capacitor(drain, ground, 50e-15);
    const transistor = try device.productionCard(&b, kind, card, 1);
    try transistor.instance(&b, &.{ drain, gate, ground }, &.{});
    return b.finish();
}

/// Runs `deck` on `circuit` at the default control, publishing the updated
/// point, and checks it as `Updated` says: ngspice's solved steps, whose
/// times it must keep to 1e-4 print steps, the rest carried along the slope
/// (a step's length moves the solution too, by more than the slope says);
/// and the truth, no further than ngspice but for `cancelling`.
fn checkUpdated(gpa: Allocator, circuit: *const Circuit, deck: Deck, nodes: []const []const u8) !void {
    const wanted = deck.updated.?;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const ran = try runDeck(gpa, arena.allocator(), &pool, circuit, deck, 0, .updated);
    try testing.expectEqual(wanted.solved.times.len, ran.result.npoints);
    try testing.expectEqual(deck.default_rejected, ran.steps.rejected);
    const width = ran.result.varnames.len;
    var from_solved: f64 = 0;
    var from_truth: f64 = 0;
    for (nodes, wanted.solved.values, wanted.truth, wanted.slopes) |node, solved, truth, slopes| {
        const index = column(ran.result, node);
        for (wanted.solved.times, solved, truth, slopes, 0..) |at, at_solved, at_truth, slope, point| {
            const late = ran.result.data[point * width] - at;
            try testing.expect(@abs(late) <= 1e-4 * deck.print_step);
            const volts = ran.result.data[point * width + index] - slope * late;
            from_solved = @max(from_solved, @abs(volts - at_solved));
            from_truth = @max(from_truth, @abs(volts - at_truth));
        }
    }
    errdefer std.debug.print("{e} V from the solved steps (at most {e}), {e} V from the truth (ngspice {e})\n", .{ from_solved, wanted.solved_volts, from_truth, wanted.ngspice_error_volts });
    try testing.expect(from_solved <= wanted.solved_volts);
    try testing.expect(from_truth <= (1 + cancelling) * wanted.ngspice_error_volts);
}

/// Runs `deck` on `circuit` capped and at the default control and checks
/// both against ngspice's: the capped run within the deck's tolerance at
/// the reference's times; the default run on ngspice's points (times within
/// a thousandth of the print step), within the deck's tolerance at each,
/// with as many rejections and iterations within 1 percent, those counted that
/// a linear circuit leaves out: ngspice's confirming one of each
/// attempt whose factor stands (DECISIONS SC16). `counted` leaves
/// out where the default run's points lie and what they hold.
fn checkDeck(gpa: Allocator, circuit: *const Circuit, deck: Deck, nodes: []const []const u8, points: enum { same, counted }) !void {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const capped = try runDeck(gpa, arena.allocator(), &pool, circuit, deck, fixture.cap, .linearised);
    try testing.expect(deviation(capped.result, deck.capped, nodes) <= deck.capped_volts);
    const default = try runDeck(gpa, arena.allocator(), &pool, circuit, deck, 0, .linearised);
    try testing.expectEqual(deck.default.times.len + @intFromBool(deck.given != null), default.result.npoints);
    if (points == .same) {
        const same = pointwise(default.result, deck.default, nodes);
        try testing.expect(same.time <= 1e-3 * deck.print_step);
        try testing.expect(same.volts <= deck.default_volts);
    }
    try testing.expectEqual(deck.default_rejected, default.steps.rejected);
    const steps = default.steps;
    const left_out = if (circuit.isLinear()) steps.accepted + steps.rejected - steps.factors else 0;
    const iterations: f64 = @floatFromInt(steps.iterations + left_out);
    try testing.expect(@abs(iterations - @as(f64, @floatFromInt(deck.default_iterations))) <= 0.01 * iterations);
}

test "an RC pulse train: capped and at the default control, ngspice's points and values within the fixture's tolerances" {
    // Oracle: ngspice 47 on the same deck (tests/fixtures/ngspice_transient.py),
    // itself within `closed_form_*_volts` of the closed form.
    const gpa = testing.allocator;
    var circuit = try rcPulse(gpa);
    defer circuit.deinit();
    try checkDeck(gpa, &circuit, fixture.rc_pulse, &.{"v(out)"}, .same);
}

test "an RC from given values: capped and at the default control, ngspice's points and values, its corner at the first print step among them" {
    // Oracle: ngspice 47 on the same deck with `uic`: `dctran.c` sets a breakpoint at the
    // print step, 0.1 ns, where no source has a corner. A PLL in transistors is 463 mV off
    // without it and 14.65 with it (research/kinds/logs/first-print-corner.txt).
    const gpa = testing.allocator;
    var circuit = try rcPulse(gpa);
    defer circuit.deinit();
    try checkDeck(gpa, &circuit, fixture.rc_given, &.{"v(out)"}, .same);
}

test "an RC let go from 1 V: ngspice's points and values" {
    // Oracle: ngspice 47 on the same deck with `.ic` and no `uic`: 1e10 S hold the output while the operating
    // point is solved (`cktload.c`), and nothing does from the first step on.
    const gpa = testing.allocator;
    var circuit = try rcPulse(gpa);
    defer circuit.deinit();
    try checkDeck(gpa, &circuit, fixture.rc_held, &.{"v(out)"}, .same);
}

test "two memory cells of SkyWater's transistors as drawn, let go from either side of their balance, fall as ngspice's do" {
    // Oracle: ngspice 47's own C BSIM4 on the same deck with `.ic` and no `uic`.
    const gpa = testing.allocator;
    var circuit = try sky130.cells(gpa, 2);
    defer circuit.deinit();
    try checkDeck(gpa, &circuit, fixture.sky130_cells, &.{ "v(q0)", "v(b0)", "v(q1)", "v(b1)" }, .same);
}

test "a transient cancelled for its operating point says why the point was refused" {
    // Oracle: by hand: `in` is on a source at 0 V before its pulse, and the point is asked to hold it at 0.5.
    const gpa = testing.allocator;
    var circuit = try rcPulse(gpa);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .op = &.{.{ .held = &.{.{ .node = .from(0), .volts = 0.5 }} }}, .tran = &.{.{ .end = 1e-9, .print_step = 1e-10 }} },
        .machine = &machine,
    });
    try testing.expectEqual(sched.Status.cancelled, report.statuses[0]);
    try testing.expectEqual(0.5, report.refusals[0].?.held.asked);
}

test "a node to be held that something holds already is left out at the same volts, and refused at others with both" {
    // Oracle: by hand. ngspice 47 takes every one of these, and its source carries 1e10 S times the difference, 5e9 A for
    // half a volt. `a` is on a source of 1 V, `f` 0.5 V above it by another, `b` on `a` by a coil. A coil joins `c` and `d`,
    // which nothing holds: each has 1 kohm to ground, so that `c` held at 0.7 V sends 0.7 mA through the coil. `e` is twice `a`, by a controlled source.
    const gpa = testing.allocator;
    var circuit = built: {
        const card = try device.prepare(gpa, .vcvs, &.{.{ .name = "gain", .value = 2 }}, &.{});
        defer gpa.free(card);
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 6, .name_bytes = 6, .voltage_sources = 2, .resistors = 5, .batches = 2 });
        errdefer b.deinit();
        var nodes: [6]core.circuit.NodeId = undefined;
        for (&nodes, "abcdef") |*node, name| node.* = b.node(&.{name});
        b.voltageSource(nodes[0], ground, 1);
        b.voltageSource(nodes[5], nodes[0], 0.5);
        for (nodes[1..]) |node| b.resistor(node, ground, 1e3);
        const coils = try device.card(&b, .lrs, .{}, 2);
        coils.instance(&b, .{ nodes[0], nodes[1] }, .{ .l = 1e-9 });
        coils.instance(&b, .{ nodes[2], nodes[3] }, .{ .l = 1e-9 });
        const follower = try device.productionCard(&b, .vcvs, card, 1);
        try follower.instance(&b, &.{ nodes[4], ground, nodes[0], ground }, &.{});
        break :built try b.finish();
    };
    defer circuit.deinit();
    const Hold = @import("operating_point").Nodeset;
    const Clash = @import("operating_point").held.Clash;
    const Case = struct { held: []const Hold, clash: ?Clash = null, c: f64 = 0 };
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var plain: []const f64 = &.{};
    for ([_]Case{
        .{ .held = &.{} },
        .{ .held = &.{ .{ .node = .from(0), .volts = 1 }, .{ .node = .from(1), .volts = 1 }, .{ .node = .from(5), .volts = 1.5 } } },
        .{ .held = &.{.{ .node = .from(1), .volts = 0.2 }}, .clash = .{ .node = .from(1), .asked = 0.2, .stands = 1 } },
        .{ .held = &.{.{ .node = .from(5), .volts = 1 }}, .clash = .{ .node = .from(5), .asked = 1, .stands = 1.5 } },
        .{ .held = &.{.{ .node = .from(2), .volts = 0.7 }}, .c = 0.7 },
        .{ .held = &.{ .{ .node = .from(2), .volts = 0.7 }, .{ .node = .from(3), .volts = 0.7 } }, .c = 0.7 },
        .{ .held = &.{ .{ .node = .from(2), .volts = 0.7 }, .{ .node = .from(3), .volts = 0.1 } }, .clash = .{ .node = .from(3), .asked = 0.1, .stands = 0.7 } },
        .{ .held = &.{.{ .node = .from(4), .volts = 0.3 }}, .clash = .{ .node = .from(4), .asked = 0.3, .stands = std.math.nan(f64) } },
    }, 0..) |case, index| {
        errdefer std.debug.print("case {d}\n", .{index});
        var ledger: probe.Ledger = try .init(gpa, 1, 2);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{ .circuit = &circuit, .queries = &.{.{ .analysis = run.tagOf("op"), .params = 0 }}, .parameters = .{ .op = &.{.{ .held = case.held }} }, .machine = &machine });
        if (case.clash) |clash| {
            const found = report.refusals[0].?.held;
            try testing.expectEqual(clash.node, found.node);
            try testing.expectEqual(clash.asked, found.asked);
            try testing.expect(clash.stands == found.stands or std.math.isNan(clash.stands) and std.math.isNan(found.stands));
            continue;
        }
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        const volts = report.results[0].data;
        if (index == 0) plain = volts;
        // What stands already changes no bit of the point, a source's current among them.
        if (case.c == 0) try testing.expectEqualSlices(f64, plain, volts);
        try testing.expectApproxEqAbs(case.c, volts[2], 1e-9);
        try testing.expectApproxEqAbs(case.c, volts[3], 1e-9);
    }
}

test "lines without loss, matched, open, shorted and two in a ring: ngspice's values, on fewer points" {
    // Oracle: ngspice 47 on the same decks with steps of 2 ps, at its times: within 2 uV, with those steps and at the default control. There ngspice takes 115, 238,
    // 238 and 1,337 points and is 4.912 mV from its own fine run in the ring, for the edge of a small echo that rides on a larger one's changes the slope by too little
    // to be a corner to it.
    const gpa = testing.allocator;
    const nodes: []const []const u8 = &.{ "v(a)", "v(b)" };
    inline for (.{ "line_matched", "line_open", "line_shorted", "line_ring" }, .{ 50, 10, 10, 1e3 }, [_]@import("fixtures/lined.zig").End{ .{ .ohms = 50 }, .open, .shorted, .ring }) |name, source, end| {
        errdefer std.debug.print("{s}\n", .{name});
        const deck: Deck = @field(fixture, name);
        var circuit = try @import("fixtures/lined.zig").lined(gpa, source, end);
        defer circuit.deinit();
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        for ([2]f64{ fixture.cap, 0 }) |step_max| {
            const ran = try runDeck(gpa, arena.allocator(), &pool, &circuit, deck, step_max, .linearised);
            errdefer std.debug.print("{e} V, {d} points\n", .{ deviation(ran.result, deck.capped, nodes), ran.result.npoints });
            try testing.expect(deviation(ran.result, deck.capped, nodes) <= 2e-6);
            if (step_max == 0) try testing.expect(ran.result.npoints <= deck.default.times.len);
        }
    }
}

test "a rectifier with EM1: capped and at the default control, ngspice's points and values within the fixture's tolerances" {
    // Oracle: ngspice 47 on the same deck with its Gummel-Poon npn at EM1's parameters.
    const gpa = testing.allocator;
    var circuit = try rectifier(gpa);
    defer circuit.deinit();
    try checkDeck(gpa, &circuit, fixture.rectifier, &.{"v(out)"}, .same);
}

test "an inverter chain with SQL: capped, ngspice's values within the fixture's tolerance, and at the default control as many points" {
    // Oracle: ngspice 47 on the same deck with MOS level 1 at SQL's parameters. Where the points of the default run
    // lie is a known gap (`invertersOnPoints`): 942 iterations there, 938 here, and 940 in 45.2, which did not ask.
    const gpa = testing.allocator;
    var circuit = try inverterChain(gpa);
    defer circuit.deinit();
    try checkDeck(gpa, &circuit, fixture.inverter_chain, chain_nodes, .counted);
}

test "a BSIM4 CMOS chain: capped and at the default control, ngspice's own BSIM4's points and values within the fixture's tolerances" {
    // Oracle: ngspice 47's own C BSIM4 on the round-4 deck's cards; the
    // core runs the Verilog-A port of the same model through its library.
    const gpa = testing.allocator;
    var circuit = try bsim4Chain(gpa);
    defer circuit.deinit();
    try checkDeck(gpa, &circuit, fixture.bsim4_chain, bsim4_nodes, .same);
}

test "chains of SkyWater's own transistors, bare and as a layout has them, match ngspice's, point by point" {
    // Oracle: ngspice 47's own C BSIM4 on the kit's two cards (`fixtures/ngspice_transient.py`, decks
    // `sky130_chain` and `sky130_drawn`): its points, rejections and iterations, and its values within the deck's tolerance.
    const gpa = testing.allocator;
    for ([_]Deck{ fixture.sky130_chain, fixture.sky130_drawn }, [_]bool{ false, true }) |deck, drawn| {
        var circuit = try sky130.chain(gpa, 5, drawn);
        defer circuit.deinit();
        try checkDeck(gpa, &circuit, deck, chain_nodes, .same);
    }
}

test "a rectifier that publishes the updated point has ngspice's steps solved, and is no further from the truth" {
    // Oracle: ngspice 47 with Newton 1e4 times tighter on its own steps, and the same
    // simulator refined and extrapolated to a step of zero. The published points of ngspice's
    // default run are 1.4e-4 V from the first.
    const gpa = testing.allocator;
    var circuit = try rectifier(gpa);
    defer circuit.deinit();
    try checkUpdated(gpa, &circuit, fixture.rectifier, &.{"v(out)"});
}

test "a BSIM4 CMOS chain that publishes the updated point has ngspice's steps solved, and is no further from the truth" {
    // Oracle: as the rectifier's, with ngspice's own C BSIM4, whose published points are
    // 6.7e-4 V from its solved steps.
    const gpa = testing.allocator;
    var circuit = try bsim4Chain(gpa);
    defer circuit.deinit();
    try checkUpdated(gpa, &circuit, fixture.bsim4_chain, bsim4_nodes);
}

test "a MESFET's gate gives back the charge it took: behind a capacitor its bias stands where ngspice has it, period after period" {
    // Oracle: ngspice 47's own C (`mesload.c`) on the generator's deck, at 2 ps steps and at the default ones; its grid is not asked for, since here
    // a node's whole charge bounds the step and there each junction's (DECISIONS SC17). A capacitance times a rate in place of the charge was 0.05 and 0.26 V off.
    const kind = std.meta.stringToEnum(device.Kind, "mes") orelse return error.SkipZigTest;
    const gpa = testing.allocator;
    var circuit = try mesfetGate(gpa, kind);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const deck = fixture.mesfet_gate;
    for ([_]f64{ fixture.cap, 0 }, [_]Run{ deck.capped, deck.default }, [_]f64{ deck.capped_volts, deck.default_volts }) |step_max, reference, volts| {
        const ran = try runDeck(gpa, arena.allocator(), &pool, &circuit, deck, step_max, .linearised);
        const off = deviation(ran.result, reference, &.{ "v(g)", "v(d)" });
        errdefer std.debug.print("{e} V from ngspice at steps of {e} s at most\n", .{ off, step_max });
        try testing.expect(off <= volts);
    }
}
