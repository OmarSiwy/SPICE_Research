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
const solver = @import("solver");
const device = @import("device");
const assembly = @import("assembly");
const technique = @import("techniques").Module(.charge_flux_mna);
const cards = @import("model_cards");
const sky130 = @import("fixtures/sky130.zig");
const chain = sky130.chain;
const plan = @import("plan");
const run = @import("run");
const tran = @import("analyses").Module(.tran);
const direct = solver.linear.direct;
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
            var symbolic: solver.linear.sparse_lu.Symbolic = try .init(gpa, split.pattern, .minimum_degree);
            defer symbolic.deinit(gpa);
            const member: direct.Symbolic = .{ .member = .{ .sparse_lu = .{ .symbolic = &symbolic } }, .split = split };
            var numeric: direct.Numeric = try .init(gpa, member, lanes);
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
                    _ = try direct.factor(member, &numeric, .{ .jacobian = planes.jacobian, .jacobian_step = if (moving) jacobian_step else planes.conductance_step, .iterate = x[0 .. n * lanes], .devices = stage.padded() }, .{}, gpa, &pool, .w4);
                    try direct.step(member, &numeric, planes.residual, step.*[0 .. n * lanes], gpa, &pool, .w4);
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

test "a start given by its nodes alone puts the inner nodes where they rest, closed over or in the matrix" {
    // Oracle: the operating point the nodes are taken from, which has the inner nodes too. The run given all of it and
    // the run given the nodes with zeros for the rest take the same steps to the same answers.
    const gpa = testing.allocator;
    const Case = enum { closed, drawn_out, whole, bipolars };
    for (std.enums.values(Case)) |case| {
        if (case == .bipolars and !@hasField(device.Kind, "gummel_poon")) continue; // `-Dmodels=all` has it
        var circuit = if (case == .bipolars) try bipolars(gpa, 2, 1) else try chain(gpa, 5, case == .drawn_out);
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
