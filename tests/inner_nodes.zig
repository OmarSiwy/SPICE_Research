//! Suite: a transistor's inner nodes taken out of the Newton matrix inside
//! it (`Layout.closeInner`), on inverters of SkyWater's own cards, whose body
//! network leaves three nodes in each: one Newton step, then whole
//! operating points and transients, against the matrix that has them.
//! Cites: docs/DECISIONS.md DN1.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const sparse_lu = @import("sparse_lu");
const device = @import("device");
const assembly = @import("assembly");
const technique = @import("technique");
const cards = @import("model_cards");
const sky130 = @import("fixtures/sky130.zig");
const chain = sky130.chain;
const plan = @import("plan");
const run = @import("run");
const tran = @import("analyses").Module(.tran);
const linear = @import("linear");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;

const ground = core.circuit.ground;

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

const op_and_tran = [_]core.Query{ .{ .analysis = run.tagOf("op"), .params = 0 }, .{ .analysis = run.tagOf("tran"), .params = 0 } };

// ---- private ----

/// A run of `queries` on `circuit`; the report lives in `arena`.
fn solve(arena: Allocator, circuit: *const Circuit, queries: []const core.Query, asked: tran.Params, pins: plan.Overrides, workers: u32) !run.Report {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, 4);
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .queries = queries, .parameters = .{ .op = &.{.{}}, .tran = &.{asked} }, .machine = &machine, .overrides = pins });
}

/// `alike` bipolars of one card in a row and `lone` of another, each a switch with 1 k at its collector and 5 k at its base; the test skips without the model.
fn bipolars(gpa: Allocator, alike: u32, lone: u32) !Circuit {
    const stages = alike + lone;
    const kind = std.meta.stringToEnum(device.Kind, "gummel_poon") orelse return error.SkipZigTest;
    const card = try device.prepare(gpa, kind, &.{ .{ .name = "bf", .value = 100 }, .{ .name = "is", .value = 1e-16 }, .{ .name = "rb", .value = 50 }, .{ .name = "rc", .value = 5 }, .{ .name = "re", .value = 1 }, .{ .name = "cje", .value = 1e-13 }, .{ .name = "cjc", .value = 5e-14 }, .{ .name = "tf", .value = 1e-11 } }, &.{});
    defer gpa.free(card);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2 * stages + 2, .name_bytes = 16 * (stages + 1), .voltage_sources = 2, .waveform_values = 7, .resistors = 2 * stages, .capacitors = stages, .batches = 2 });
    errdefer b.deinit();
    const supply = b.node("vcc");
    var drive = b.node("in");
    b.voltageSource(supply, ground, 3);
    b.voltageWaveform(drive, ground, .{ .pulse = .{ .low = 0, .high = 3, .delay = 0.2e-9, .rise = 50e-12, .fall = 50e-12, .width = 2e-9, .period = 5e-9 } });
    var buffer: [8]u8 = undefined;
    for ([2]u32{ alike, lone }, [2]u32{ 0, alike }) |count, first| if (count > 0) {
        const batch = try device.productionCard(&b, kind, card, count);
        for (first..first + count) |stage| {
            const base = b.node(std.fmt.bufPrint(&buffer, "b{}", .{stage}) catch unreachable);
            const collector = b.node(std.fmt.bufPrint(&buffer, "c{}", .{stage}) catch unreachable);
            b.resistor(drive, base, 5e3);
            b.resistor(supply, collector, 1e3);
            b.capacitor(collector, ground, 5e-14);
            try batch.instance(&b, &.{ collector, base, ground, ground }, &.{});
            drive = collector;
        }
    };
    return b.finish();
}

/// Fails unless each value of `got` is within `share` of its column's greatest in `want`, and a floor.
fn expectNear(want: core.Result, got: core.Result, share: f64) !void {
    try testing.expectEqual(want.data.len, got.data.len);
    const stride = want.varnames.len;
    for (want.varnames, 0..) |name, column| {
        var greatest: f64 = 1e-6;
        var at = column;
        while (at < want.data.len) : (at += stride) greatest = @max(greatest, @abs(want.data[at]));
        at = column;
        while (at < want.data.len) : (at += stride) if (@abs(want.data[at] - got.data[at]) > share * greatest) {
            std.debug.print("{s}, point {d}: {e} expected, {e}\n", .{ name, at / stride, want.data[at], got.data[at] });
            return error.AnswersDiffer;
        };
    }
}

test "a Newton step with the inner nodes taken out inside each transistor is the expanded matrix's, at rest and in a step of time" {
    // Oracle: the same devices linearised at the same volts, solved as one matrix with every
    // node in it. Volts at random in the supply's range, a past at random of the size of the
    // charges, two lanes of different weights; sources at their value and off it.
    const gpa = testing.allocator;
    var random_state: std.Random.DefaultPrng = .init(0xd1);
    const random = random_state.random();
    for ([_]bool{ false, true }) |drawn_out| {
        var circuit = try chain(gpa, 5, drawn_out);
        defer circuit.deinit();
        var pool: exec.Pool = try .init(gpa, testing.io, 2);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 2, 1);
        defer ledger.deinit(gpa);
        const site: assembly.Site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) };
        const lanes = 2;
        var steps: [2][2][2][]f64 = undefined;
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const n: usize = circuit.unknown_count;
        const drawn = try arena.allocator().alloc(f64, 2 * n * lanes);
        for (drawn[0 .. n * lanes]) |*volt| volt.* = 1.8 * random.float(f64);
        // An end of some 0.2 ohms is within a millivolt of its terminal, or it carries amperes, whose rounding is what the step would show.
        if (drawn_out) for (circuit.batches) |batch| for (0..batch.instance_count) |instance| for ([2]u8{ 0, 2 }, [2]u8{ 4, 5 }) |terminal, end| {
            const outer = batch.unknownOf(terminal, @intCast(instance));
            for (0..lanes) |lane| drawn[laneIndex(batch.unknownOf(end, @intCast(instance)).index(), lane, lanes)] = 1e-3 * random.float(f64) + if (outer == .none) 0 else drawn[laneIndex(outer.index(), lane, lanes)];
        };
        for (drawn[n * lanes ..]) |*past| past.* = 1e-3 * (random.float(f64) - 0.5);
        for ([2]bool{ false, true }, &steps) |closing, *of| {
            var layout: assembly.Layout = try .init(gpa, &circuit);
            defer layout.deinit(gpa);
            if (closing) {
                try layout.closeInner(&circuit, true);
                for (0..2) |batch| try testing.expectEqual(@as(u8, if (drawn_out) 5 else 3), layout.closedOf(batch).?.shape.node_count);
            }
            var system = try technique.systemOf(gpa, &circuit, layout, .{ .reduced = true });
            defer system.deinit();
            const split = &system.reduced.?.split;
            try testing.expectEqual(n - 4 - if (!closing) 0 else @as(usize, if (drawn_out) 50 else 30), split.unknowns.len);
            var symbolic: sparse_lu.Symbolic = try .init(gpa, split.pattern, .minimum_degree);
            defer symbolic.deinit(gpa);
            const member: linear.Symbolic = .{ .member = .{ .sparse_lu = .{ .symbolic = &symbolic } }, .split = split };
            var numeric: linear.Numeric = try .init(gpa, member, lanes);
            defer numeric.deinit(gpa);
            var stage: assembly.Stage = try .init(gpa, &circuit, layout, lanes, .none);
            defer stage.deinit(gpa);
            var planes: technique.Planes = try .init(gpa, &system, lanes);
            defer planes.deinit(gpa);
            planes.form = .reduced_with_columns;
            const x = try arena.allocator().alloc(f64, (n + 1) * lanes);
            @memcpy(x[0 .. n * lanes], drawn[0 .. n * lanes]);
            @memset(x[n * lanes ..], 0);
            const volts = [_]f64{ 1.8, 1.8, 0.4, 0.4 };
            technique.stampLinear(&system, &circuit, stage, &planes, &volts, &pool, .w4, site);
            const weights = [lanes]f64{ 1e9, 3e11 };
            const jacobian_step = try arena.allocator().alloc(f64, planes.conductance_step.len);
            technique.stampCompanion(&system, &planes, &weights, jacobian_step, &pool, .w4);
            for (of, 0..) |*at, held| {
                if (held == 1) for (split.sources) |source| for (0..lanes) |lane| {
                    x[laneIndex(source.node, lane, lanes)] = -planes.offset[laneIndex(source.branch, lane, lanes)];
                };
                assembly.seedLimits(&circuit, layout, &stage, x, &pool);
                assembly.linearize(.iteration, &circuit, layout, &stage, x, &pool, .w4, site);
                for (at, [2]bool{ false, true }) |*step, moving| {
                    step.* = try arena.allocator().alloc(f64, (n + 1) * lanes);
                    @memset(step.*, 0);
                    if (moving) {
                        technique.assembleTransient(&system, &stage, &planes, x[0 .. n * lanes], .{ .weights = &weights, .jacobian_step = jacobian_step, .history = drawn[n * lanes ..] }, &pool, .w4, site);
                    } else technique.assemble(&system, stage, &planes, x[0 .. n * lanes], &pool, .w4, site);
                    _ = try linear.factor(member, &numeric, .{ .jacobian = planes.jacobian, .jacobian_step = if (moving) jacobian_step else planes.conductance_step, .iterate = x[0 .. n * lanes], .devices = stage.padded() }, .{}, gpa, &pool, .w4);
                    try linear.step(member, &numeric, planes.residual, step.*[0 .. n * lanes], gpa, &pool, .w4);
                }
            }
        }
        for (steps[0], steps[1], 0..) |expanded, closed, held| for (expanded, closed, 0..) |want, got, moving| for (want, got, 0..) |expected, value, at| {
            errdefer std.debug.print("held {} moving {} unknown {} of {} lane {}: {} against {}\n", .{ held, moving, at / lanes, n, at % lanes, value, expected });
            try testing.expectApproxEqAbs(expected, value, 1e-9 * @max(1, @abs(expected)));
        };
    }
}

test "a transistor whose every terminal is on a source keeps its inner nodes in the matrix" {
    // Oracle: the same operating point with the whole matrix pinned. Its inner nodes taken out too, nothing would be left to solve.
    const gpa = testing.allocator;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 2, .voltage_sources = 2, .batches = 1 });
    errdefer b.deinit();
    const card = try device.prepare(gpa, .bsim4va, cards.sky130_nfet_01v8.parameters, &sky130.nfet(false));
    defer gpa.free(card);
    const transistors = try device.productionCard(&b, .bsim4va, card, 1);
    const drain = b.node("d");
    const gate = b.node("g");
    b.voltageSource(drain, ground, 1.8);
    b.voltageSource(gate, ground, 0.9);
    try transistors.instance(&b, &.{ drain, gate, ground, ground }, &.{});
    var circuit = try b.finish();
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const want = try solve(arena.allocator(), &circuit, op_and_tran[0..1], .{ .end = 1, .print_step = 1 }, .{ .unknowns = .whole }, 1);
    const got = try solve(arena.allocator(), &circuit, op_and_tran[0..1], .{ .end = 1, .print_step = 1 }, .{}, 1);
    try testing.expectEqual(.complete, got.statuses[0]);
    try testing.expectEqual(want.iterations[0], got.iterations[0]);
    try expectNear(want.results[0], got.results[0], 1e-9);
}

test "a run with the inner nodes taken out has the steps, the iterations and the answers of the run that solves for them, and one worker's bytes" {
    // Oracle: the same run with the whole matrix pinned: an operating point, then a pulse through five
    // inverters. No transistor sleeps in either. What is left between them is rounding, through some fifty steps.
    const gpa = testing.allocator;
    for ([_]bool{ false, true }) |drawn_out| {
        var circuit = try chain(gpa, 5, drawn_out);
        defer circuit.deinit();
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const asked: tran.Params = .{ .end = 1e-9, .print_step = 20e-12 };
        const want = try solve(arena.allocator(), &circuit, &op_and_tran, asked, .{ .unknowns = .whole, .bypass = .none }, 1);
        const got = try solve(arena.allocator(), &circuit, &op_and_tran, asked, .{ .bypass = .none }, 1);
        const crew = try solve(arena.allocator(), &circuit, &op_and_tran, asked, .{ .bypass = .none }, 3);
        for (0..2) |query| {
            try testing.expectEqual(.complete, want.statuses[query]);
            try testing.expectEqual(.complete, got.statuses[query]);
            try testing.expectEqual(plan.Unknowns.reduced, got.plans[query].?.where.unknowns);
            try testing.expectEqual(want.iterations[query], got.iterations[query]);
            try testing.expectEqual(want.steps[query].accepted, got.steps[query].accepted);
            try expectNear(want.results[query], got.results[query], 1e-6);
            try testing.expectEqualSlices(u64, @ptrCast(got.results[query].data), @ptrCast(crew.results[query].data));
        }
    }
}

test "replay on transistors closed over their inner nodes stays within ngspice's tolerance of evaluating all, and has one worker's bytes" {
    // Oracle: the same run with every transistor evaluated, both published past Newton's last update. The two take the same
    // steps here, so their points compare one by one; a share of `reltol` is what the rule may add.
    const gpa = testing.allocator;
    for ([_]bool{ false, true }) |drawn_out| {
        var circuit = try chain(gpa, 40, drawn_out);
        defer circuit.deinit();
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const asked: tran.Params = .{ .end = 1e-9, .print_step = 20e-12, .published = .updated };
        const every = try solve(arena.allocator(), &circuit, &op_and_tran, asked, .{ .bypass = .none }, 1);
        const replayed = try solve(arena.allocator(), &circuit, &op_and_tran, asked, .{ .bypass = .budget }, 1);
        const crew = try solve(arena.allocator(), &circuit, &op_and_tran, asked, .{ .bypass = .budget }, 3);
        try testing.expectEqual(.complete, replayed.statuses[1]);
        try testing.expectEqual(every.steps[1].accepted, replayed.steps[1].accepted);
        try expectNear(every.results[1], replayed.results[1], 1e-3);
        // Some slept: their lines are not the evaluations' last bits.
        try testing.expect(!std.mem.eql(u8, std.mem.sliceAsBytes(every.results[1].data), std.mem.sliceAsBytes(replayed.results[1].data)));
        try testing.expectEqualSlices(u64, @ptrCast(replayed.results[1].data), @ptrCast(crew.results[1].data));
    }
}

test "a start given by its nodes alone puts the inner nodes behind their terminals, closed over or in the matrix" {
    // Oracle: the operating point the nodes are taken from, which has the inner nodes too, at their terminals' volts but
    // for what a leak drops: no current flows in a chain at rest. The run given all of it and the run given the nodes with zeros for the rest take the same steps to the same answers.
    const gpa = testing.allocator;
    const Case = enum { closed, drawn_out, whole };
    for (std.enums.values(Case)) |case| {
        errdefer std.debug.print("{t}\n", .{case});
        var circuit = try chain(gpa, 5, case == .drawn_out);
        defer circuit.deinit();
        const pins: plan.Overrides = if (case == .whole) .{ .unknowns = .whole } else .{};
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var tight: [2]run.Report = undefined;
        const point = try solve(arena.allocator(), &circuit, op_and_tran[0..1], .{ .end = 1, .print_step = 1 }, .{}, 1);
        const given = try arena.allocator().dupe(f64, point.results[0].data[0..circuit.unknown_count]);
        for (&tight, [2]bool{ false, true }) |*report, nodes_alone| {
            const start = try arena.allocator().dupe(f64, given);
            if (nodes_alone) @memset(start[circuit.batches[0].internal(0, 0).index()..], 0);
            report.* = try solve(arena.allocator(), &circuit, op_and_tran[1..2], .{ .end = 1e-9, .print_step = 20e-12, .start = .{ .initial = start } }, pins, 1);
            try testing.expectEqual(.complete, report.statuses[0]);
        }
        try testing.expectEqual(tight[0].steps[0].accepted, tight[1].steps[0].accepted);
        try expectNear(tight[0].results[0], tight[1].results[0], 1e-3);
    }
}

test "every inner node of every model starts at the terminal it lies behind, or at zero" {
    // Oracle: the models themselves: with every resistance at zero a card collapses a node into the terminal it
    // lies behind (`mergesOf` of a card of defaults). Where that names none, the source of the model, by hand, and why is said at the row.
    const gpa = testing.allocator;
    const P = device.Parameter;
    const ends = [_]P{ .{ .name = "rd", .value = 50 }, .{ .name = "rs", .value = 50 } };
    const sheet = [_]P{.{ .name = "rsh", .value = 70 }};
    const squares = [_]P{ .{ .name = "nrd", .value = 1 }, .{ .name = "nrs", .value = 1 } };
    const psp = [_]P{ .{ .name = "rgo", .value = 10 }, .{ .name = "rsh", .value = 70 }, .{ .name = "rbulko", .value = 50 }, .{ .name = "rwello", .value = 50 }, .{ .name = "rjunso", .value = 50 }, .{ .name = "rjundo", .value = 50 } };
    // Per inner node, in the order of the model's unknowns and without its branch currents, the terminal's number, or `-` for one that starts at zero.
    // Those at the end are no nodes of the model but what its compiler solves for beside them, a charge's rate for one: how many is the compiler's to say.
    const Case = struct { kind: []const u8, card: []const P, geometry: []const P = &.{}, starts: []const u8 };
    const cases = [_]Case{
        .{ .kind = "mos1", .card = &ends, .starts = "02" },
        .{ .kind = "mos2", .card = &ends, .starts = "02" },
        .{ .kind = "mos3", .card = &ends, .starts = "02" },
        .{ .kind = "mos6", .card = &ends, .starts = "02" },
        .{ .kind = "mos9", .card = &ends, .starts = "02" },
        .{ .kind = "bsim1", .card = &sheet, .geometry = &squares, .starts = "02" },
        .{ .kind = "bsim2", .card = &sheet, .geometry = &squares, .starts = "02---" }, // the rates of three charges
        .{ .kind = "bsim3", .card = &sheet, .geometry = &squares, .starts = "02" },
        // Behind its four terminals six nodes; then the noise's, two charges that lag and the rates of both, which lie behind nothing.
        .{ .kind = "hisim2_va", .card = &.{ .{ .name = "corsrd", .value = -1 }, .{ .name = "rsh", .value = 70 }, .{ .name = "corg", .value = 1 }, .{ .name = "rshg", .value = 10 }, .{ .name = "corbnet", .value = 1 }, .{ .name = "conqs", .value = 1 } }, .geometry = &squares, .starts = "012333-----" },
        .{ .kind = "b3soidd", .card = &sheet, .geometry = &squares, .starts = "02-" }, // the body floats
        .{ .kind = "b3soifd", .card = &sheet, .geometry = &squares, .starts = "02" },
        .{ .kind = "bsim4va", .card = &.{ .{ .name = "rsh", .value = 70 }, .{ .name = "rgatemod", .value = 3 }, .{ .name = "rshg", .value = 10 }, .{ .name = "rbodymod", .value = 1 } }, .geometry = &squares, .starts = "0211333" },
        .{ .kind = "bsimcmg", .card = &.{ .{ .name = "rgatemod", .value = 1 }, .{ .name = "rdsmod", .value = 1 } }, .starts = "021" },
        // The noise's node, which only a noise current reaches; so has `l_utsoi`.
        .{ .kind = "psp103", .card = &psp, .geometry = &squares, .starts = "-1203333" },
        .{ .kind = "psp103t", .card = &psp, .geometry = &squares, .starts = "-1203333" },
        .{ .kind = "psp104", .card = &psp, .geometry = &squares, .starts = "-1203333" },
        .{ .kind = "psp104t", .card = &psp, .geometry = &squares, .starts = "-1203333" },
        // Behind them the charge at nine points of the channel, which starts at none.
        .{ .kind = "psp103_nqs", .card = &psp, .geometry = &squares, .starts = "-1203333" },
        .{ .kind = "psp104_nqs", .card = &psp, .geometry = &squares, .starts = "-1203333" },
        .{ .kind = "l_utsoi", .card = &.{ .{ .name = "rg", .value = 10 }, .{ .name = "rse", .value = 70 }, .{ .name = "rde", .value = 70 }, .{ .name = "rwell", .value = 50 } }, .starts = "-2031" },
        .{ .kind = "jfet", .card = &ends, .starts = "02" },
        .{ .kind = "jfet2", .card = &ends, .starts = "02---" }, // the filters of its traps and of its heat, which hold their distance from rest
        .{ .kind = "mes", .card = &ends, .starts = "02" },
        .{ .kind = "hfet2", .card = &ends, .starts = "02" },
        .{ .kind = "hfet1", .card = &(ends ++ .{P{ .name = "rg", .value = 10 }}), .starts = "021" },
        .{ .kind = "mesa", .card = &(ends ++ .{ P{ .name = "rg", .value = 10 }, P{ .name = "ri", .value = 5 }, P{ .name = "rf", .value = 5 } }), .starts = "02102" },
        .{ .kind = "vdmos", .card = &.{ .{ .name = "rd", .value = 0.1 }, .{ .name = "rs", .value = 0.1 }, .{ .name = "rg", .value = 10 }, .{ .name = "rb", .value = 0.1 } }, .starts = "0122" },
        .{ .kind = "diode", .card = &.{.{ .name = "rs", .value = 10 }}, .starts = "0" },
        .{ .kind = "diode_cmc", .card = &.{.{ .name = "rsbot", .value = 1e-10 }}, .starts = "1---" }, // its stored charges
        .{ .kind = "gummel_poon", .card = &.{ .{ .name = "rb", .value = 100 }, .{ .name = "rc", .value = 50 }, .{ .name = "re", .value = 1 }, .{ .name = "tf", .value = 1e-11 }, .{ .name = "ptf", .value = 30 } }, .starts = "01233" },
        // It collapses none of its resistances. The parasitic base lies behind the collector's; the last two are the excess phase.
        .{ .kind = "vbic13_4t", .card = &.{ .{ .name = "rcx", .value = 10 }, .{ .name = "rci", .value = 60 }, .{ .name = "rbx", .value = 10 }, .{ .name = "rbi", .value = 40 }, .{ .name = "re", .value = 2 }, .{ .name = "rs", .value = 20 }, .{ .name = "rbp", .value = 40 } }, .starts = "0011203--" },
        // The networks of the transit time and of the noise.
        .{ .kind = "hicumL0", .card = &.{ .{ .name = "rbx", .value = 10 }, .{ .name = "rbi0", .value = 20 }, .{ .name = "rcx", .value = 10 }, .{ .name = "re", .value = 5 } }, .starts = "012---" },
        .{ .kind = "hicumL2_va", .card = &.{ .{ .name = "rbx", .value = 10 }, .{ .name = "rbi0", .value = 20 }, .{ .name = "rcx", .value = 10 }, .{ .name = "re", .value = 5 }, .{ .name = "rsu", .value = 100 } }, .starts = "02113-----" },
        // Their defaults are resistances already. An ESD device's second heat node lies behind a heat resistance from its heat terminal.
        .{ .kind = "mextram", .card = &.{}, .starts = "21100-" },
        .{ .kind = "mextram_t", .card = &.{}, .starts = "21100--" },
        .{ .kind = "asmesd", .card = &.{}, .starts = "0123--" },
        .{ .kind = "asmesd_dio", .card = &.{}, .starts = "012-" },
        // Two resistances from the gate, one from `bi`, which is a terminal; the last is the node of its time constant, tied to nothing.
        .{ .kind = "mosvar", .card = &.{}, .starts = "001-" },
        // They lie behind `n1` and `n2`, but its contacts are branches with a current of their own, and no conductance stands between
        // the two ends of one. ngspice 45 starts them at zero too: under `uic` the first current of a card of ours is its own to nine digits.
        .{ .kind = "r3_cmc", .card = &.{.{ .name = "rc", .value = 20 }}, .geometry = &.{ .{ .name = "c1", .value = 1 }, .{ .name = "c2", .value = 1 } }, .starts = "--" },
    };
    var wrong: usize = 0;
    for (std.enums.values(device.Kind)) |kind| {
        if (device.handWrittenOf(kind) != null or device.modelOfKernel(kind) != kind) continue;
        const record = device.layoutOf(kind);
        if (record.constant or record.unknown_count == record.terminal_count + @popCount(record.flows)) continue;
        errdefer std.debug.print("{s}\n", .{record.name});
        const case = for (cases) |case| {
            if (std.mem.eql(u8, case.kind, @tagName(kind))) break case;
        } else {
            std.debug.print("{t} has inner nodes and no row here\n", .{kind});
            wrong += 1;
            continue;
        };
        const plain = try device.prepare(gpa, kind, &.{}, &.{});
        defer gpa.free(plain);
        var buffer: [device.contract.unknowns_max]u8 = undefined;
        const collapsed = device.mergesOf(kind, plain, buffer[0..record.unknown_count]).roots;
        const card = try device.prepare(gpa, kind, case.card, case.geometry);
        defer gpa.free(card);
        var circuit = built: {
            var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 8, .name_bytes = 64, .batches = 1 });
            errdefer b.deinit();
            var nodes: [8]core.circuit.NodeId = undefined;
            for (nodes[0..record.terminal_count], 0..) |*node, terminal| node.* = b.node(&.{'0' + @as(u8, @intCast(terminal))});
            const batch = try device.productionCard(&b, kind, card, 1);
            batch.tie(nodes[0..record.terminal_count]);
            try batch.instance(&b, nodes[0..record.terminal_count], &.{});
            break :built try b.finish();
        };
        defer circuit.deinit();
        var layout: assembly.Layout = try .init(gpa, &circuit);
        defer layout.deinit(gpa);
        var stage: assembly.Stage = try .init(gpa, &circuit, layout, 1, .none);
        defer stage.deinit(gpa);
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 1);
        defer ledger.deinit(gpa);
        const x = try gpa.alloc(f64, layout.entry_count);
        defer gpa.free(x);
        @memset(x, 0);
        try testing.expect(assembly.seed_inner.ask(&circuit, layout, &stage, x, &pool, .w1, .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) }));
        const own = circuit.batches[0];
        try testing.expectEqual(kind, device.kindOf(own)); // no kernel, whose unknowns have numbers of their own
        for (0..record.terminal_count) |terminal| {
            const unknown = own.unknownOf(@intCast(terminal), 0);
            if (unknown != .none) x[unknown.index()] = @floatFromInt(terminal + 1);
        }
        assembly.seed_inner.seed(&circuit, layout, &stage, x, true, &.{});
        var starts: [device.contract.unknowns_max]u8 = undefined;
        var count: usize = 0;
        for (0..own.internal_count) |node| if (own.ownsInternal(@intCast(node)) and record.flows >> @intCast(own.terminal_count + node) & 1 == 0) {
            const volts = x[own.internal(@intCast(node), 0).index()];
            starts[count] = if (volts == 0) '-' else '0' + @as(u8, @intFromFloat(volts)) - 1;
            const root = collapsed[own.terminal_count + node];
            if (root < own.terminal_count and starts[count] != '0' + root) {
                std.debug.print("{t}: inner node {d} starts at {c}, and collapses into {d}\n", .{ kind, node, starts[count], root });
                wrong += 1;
            }
            count += 1;
        };
        if (!std.mem.eql(u8, std.mem.trimEnd(u8, case.starts, "-"), std.mem.trimEnd(u8, starts[0..count], "-"))) {
            std.debug.print("{t}: starts {s}, expected {s}\n", .{ kind, starts[0..count], case.starts });
            wrong += 1;
        }
    }
    try testing.expectEqual(0, wrong);
}

test "one bipolar and two keep their inner nodes in the matrix, three and eight are closed over them, also beside a lone one, with the answers of the matrix that has them" {
    // Oracle: the clock (DECISIONS DN4) for which are closed: four are side by side, so one and two pay for four. For the
    // answers the run with the whole matrix pinned, whose nodes all stay.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([_]u32{ 0, 2, 3, 8 }, [_]u32{ 1, 0, 0, 1 }) |alike, lone| {
        var circuit = try bipolars(gpa, alike, lone);
        defer circuit.deinit();
        var layout: assembly.Layout = try .init(gpa, &circuit);
        defer layout.deinit(gpa);
        try layout.closeInner(&circuit, true);
        for (circuit.batches, 0..) |batch, index| try testing.expectEqual(batch.instance_count > 2, layout.closedOf(index) != null);
        const asked: tran.Params = .{ .end = 4e-9, .print_step = 50e-12 };
        const want = try solve(arena.allocator(), &circuit, &op_and_tran, asked, .{ .unknowns = .whole }, 1);
        const got = try solve(arena.allocator(), &circuit, &op_and_tran, asked, .{}, 1);
        for (0..2) |query| {
            try testing.expectEqual(want.iterations[query], got.iterations[query]);
            try expectNear(want.results[query], got.results[query], 1e-6);
        }
    }
}

test "in a circuit that replays, transistors with a width each of their own replay too" {
    // Oracle: the evaluations a run counts. A layout gives nearly every transistor a geometry of its own, which is a batch
    // of its own: were a lone one left open, none would replay. The pulse passes a few of the 250 inverters
    // in its nanosecond, and the others sleep.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try sky130.ownWidths(gpa, 250);
    defer circuit.deinit();
    const report = try solve(arena.allocator(), &circuit, op_and_tran[1..], .{ .end = 1e-9, .print_step = 20e-12 }, .{}, 1);
    try testing.expectEqual(plan.Bypass.budget, report.plans[0].?.what.bypass);
    try testing.expect(report.steps[0].evaluations < 500 * @as(u64, report.steps[0].iterations) / 2);
}

test "SkyWater's own transistors have kernels, which replay" {
    // Oracle: the call every circuit is built with, which takes the first kernel whose shape admits the card. A card
    // without one is right all the same and takes thirty times as long, so nothing else would tell.
    const gpa = testing.allocator;
    for ([_]bool{ false, true }) |drawn_out| {
        var circuit = try chain(gpa, 1, drawn_out);
        defer circuit.deinit();
        for (circuit.batches) |batch| {
            try testing.expect(std.mem.startsWith(u8, @tagName(device.kindOf(batch)), "bsim4va_sky130_"));
            // The four terminals and the three nodes of the body network, as drawn the two ends too, none for noise nobody asks for.
            try testing.expectEqual(@as(u8, if (drawn_out) 9 else 7), device.layoutOf(device.kindOf(batch)).unknown_count);
            try testing.expect(assembly.canReplay(batch));
        }
    }
}

test "a step is bound by the charges ngspice tests, whether the source stands behind a resistance or not" {
    // Oracle: `b4trunc.c`: `qb`, `qg` and `qd`, and with a body network `qbs` and `qbd`; never the source's, which
    // holds what the others lack. Two transistors.
    const gpa = testing.allocator;
    for ([_]bool{ false, true }) |drawn_out| {
        var circuit = try chain(gpa, 1, drawn_out);
        defer circuit.deinit();
        var layout: assembly.Layout = try .init(gpa, &circuit);
        defer layout.deinit(gpa);
        var charges: assembly.StepCharges = try .init(gpa, &circuit, layout, 1);
        defer charges.deinit(gpa);
        try testing.expectEqual(2 * 5, charges.device_count);
    }
}

test "the charges of a gate that bound a step have the overlaps in them, at every level of Meyer's transistor" {
    // Oracle: `mos1load.c`, `mos2load.c`, `mos3load.c`, `mos6load.c` and `mos9load.c`, which add the overlaps to Meyer's capacitances before they sum
    // `qgs` and `qgd`, and `mos1trun.c` and its like, which test those. By hand: at a gate 1 V under its source and 1.5 V under its drain the channel is
    // off and Meyer's two are none, so C W V is all: 1 nF/m on 10 um is 10 fF, at the drain twice that.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    for ([_][]const u8{ "mos1", "mos2", "mos3", "mos6", "mos9" }) |name| {
        const kind = std.meta.stringToEnum(device.Kind, name) orelse continue;
        errdefer std.debug.print("{s}\n", .{name});
        const card = try device.prepare(gpa, kind, &.{ .{ .name = "vto", .value = 1 }, .{ .name = "tox", .value = 1e-7 }, .{ .name = "cgso", .value = 1e-9 }, .{ .name = "cgdo", .value = 2e-9 } }, &.{ .{ .name = "w", .value = 1e-5 }, .{ .name = "l", .value = 1e-6 } });
        defer gpa.free(card);
        var circuit = built: {
            var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 4, .batches = 1 });
            errdefer b.deinit();
            const batch = try device.productionCard(&b, kind, card, 1);
            try batch.instance(&b, &.{ b.node("d"), b.node("g"), b.node("s"), b.node("b") }, &.{});
            break :built try b.finish();
        };
        defer circuit.deinit();
        var layout: assembly.Layout = try .init(gpa, &circuit);
        defer layout.deinit(gpa);
        var stage: assembly.Stage = try .init(gpa, &circuit, layout, 1, .none);
        defer stage.deinit(gpa);
        var charges: assembly.StepCharges = try .init(gpa, &circuit, layout, 1);
        defer charges.deinit(gpa);
        const x = [_]f64{ 0.5, -1, 0, 0, 0 };
        const site: assembly.Site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) };
        assembly.seedLimits(&circuit, layout, &stage, &x, &pool);
        assembly.linearize(.iteration, &circuit, layout, &stage, &x, &pool, .w1, site);
        assembly.look(&circuit, layout, &stage, &x, &pool, .w1, site);
        charges.start(&circuit, &stage, &x, &pool, .w1);
        try testing.expectApproxEqRel(-1e-14, charges.past.at[1][0], 1e-9);
        try testing.expectApproxEqRel(-3e-14, charges.past.at[1][1], 1e-9);
    }
}
