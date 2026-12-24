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
const plan = @import("plan");
const run = @import("run");
const tran = @import("analyses").Module(.tran);
const direct = solver.linear.direct;
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;

const ground = core.circuit.ground;

/// The two transistors of the kit's inverter: their width, length, junctions, no squares of diffusion and no noise
/// asked, which leaves three inner nodes and is a kernel's shape.
const nfet = sized(1e-6, 0.265e-12, 2.53e-6);
const pfet = sized(2e-6, 0.53e-12, 4.53e-6);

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

fn sized(comptime width: f64, comptime area: f64, comptime perimeter: f64) [9]device.Parameter {
    return .{
        .{ .name = "w", .value = width },      .{ .name = "l", .value = 0.15e-6 },
        .{ .name = "ad", .value = area },      .{ .name = "as", .value = area },
        .{ .name = "pd", .value = perimeter }, .{ .name = "ps", .value = perimeter },
        .{ .name = "nrd", .value = 0 },        .{ .name = "nrs", .value = 0 },
        .{ .name = "tnoimod", .value = 0 },
    };
}

/// `stages` inverters in a row on a 1.8 V supply, 2 fF at each output, a pulse at the input.
fn chain(gpa: Allocator, stages: u32) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = stages + 2, .name_bytes = 8 * (stages + 2), .voltage_sources = 2, .waveform_values = 7, .capacitors = stages, .batches = 2 });
    errdefer b.deinit();
    const pull_down = try device.prepare(gpa, .bsim4va, cards.sky130_nfet_01v8.parameters, &nfet);
    defer gpa.free(pull_down);
    const pull_up = try device.prepare(gpa, .bsim4va, cards.sky130_pfet_01v8.parameters, &pfet);
    defer gpa.free(pull_up);
    const downs = try device.productionCard(&b, .bsim4va, pull_down, stages);
    const ups = try device.productionCard(&b, .bsim4va, pull_up, stages);
    const vdd = b.node("vdd");
    var gate = b.node("in");
    b.voltageSource(vdd, ground, 1.8);
    b.voltageWaveform(gate, ground, .{ .pulse = .{ .low = 0, .high = 1.8, .delay = 0.1e-9, .rise = 50e-12, .fall = 50e-12, .width = 0.45e-9, .period = 1e-9 } });
    var buffer: [8]u8 = undefined;
    for (0..stages) |stage| {
        const out = b.node(std.fmt.bufPrint(&buffer, "o{}", .{stage}) catch unreachable);
        try downs.instance(&b, &.{ out, gate, ground, ground }, &.{});
        try ups.instance(&b, &.{ out, gate, vdd, vdd }, &.{});
        b.capacitor(out, ground, 2e-15);
        gate = out;
    }
    return b.finish();
}

test "a Newton step with the inner nodes taken out inside each transistor is the expanded matrix's, at rest and in a step of time" {
    // Oracle: the same devices linearised at the same volts, solved as one matrix with every
    // node in it. Volts at random in the supply's range, a past at random of the size of the
    // charges, two lanes of different weights; sources at their value and off it.
    const gpa = testing.allocator;
    var random_state: std.Random.DefaultPrng = .init(0xd1);
    const random = random_state.random();
    var circuit = try chain(gpa, 5);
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
    for (drawn[n * lanes ..]) |*past| past.* = 1e-3 * (random.float(f64) - 0.5);
    for ([2]bool{ false, true }, &steps) |closing, *of| {
        var layout: assembly.Layout = try .init(gpa, &circuit);
        defer layout.deinit(gpa);
        if (closing) {
            try layout.closeInner(&circuit);
            for (0..2) |batch| try testing.expectEqual(3, layout.closedOf(batch).?.shape.node_count);
        }
        var system = try technique.systemOf(gpa, &circuit, layout, .{ .reduced = true });
        defer system.deinit();
        const split = &system.reduced.?.split;
        try testing.expectEqual(n - 4 - if (closing) @as(usize, 30) else 0, split.unknowns.len);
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
                    technique.assembleTransient(&system, stage, &planes, x[0 .. n * lanes], .{ .weights = &weights, .jacobian_step = jacobian_step, .history = drawn[n * lanes ..] }, &pool, .w4, site);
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

test "a transistor whose every terminal is on a source keeps its inner nodes in the matrix" {
    // Oracle: the same operating point with the whole matrix pinned. Its inner nodes taken out too, nothing would be left to solve.
    const gpa = testing.allocator;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 2, .voltage_sources = 2, .batches = 1 });
    errdefer b.deinit();
    const card = try device.prepare(gpa, .bsim4va, cards.sky130_nfet_01v8.parameters, &nfet);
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
    var circuit = try chain(gpa, 5);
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

test "replay on transistors closed over their inner nodes stays within ngspice's tolerance of evaluating all, and has one worker's bytes" {
    // Oracle: the same run with every transistor evaluated, both published past Newton's last update. The two take the same
    // steps here, so their points compare one by one; a share of `reltol` is what the rule may add.
    const gpa = testing.allocator;
    var circuit = try chain(gpa, 40);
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

test "a start given by its nodes alone puts the inner nodes where they rest" {
    // Oracle: the operating point the nodes are taken from, which has the inner nodes too. The run given all of it and
    // the run given the nodes with zeros for the rest take the same steps to the same answers.
    const gpa = testing.allocator;
    var circuit = try chain(gpa, 5);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var tight: [2]run.Report = undefined;
    const point = try solve(arena.allocator(), &circuit, op_and_tran[0..1], .{ .end = 1, .print_step = 1 }, .{}, 1);
    const given = try arena.allocator().dupe(f64, point.results[0].data[0..circuit.unknown_count]);
    for (&tight, [2]bool{ false, true }) |*report, nodes_alone| {
        const start = try arena.allocator().dupe(f64, given);
        if (nodes_alone) @memset(start[circuit.batches[0].internal(0, 0).index()..], 0);
        report.* = try solve(arena.allocator(), &circuit, op_and_tran[1..2], .{ .end = 1e-9, .print_step = 20e-12, .start = .{ .initial = start } }, .{}, 1);
        try testing.expectEqual(.complete, report.statuses[0]);
    }
    try testing.expectEqual(tight[0].steps[0].accepted, tight[1].steps[0].accepted);
    try expectNear(tight[0].results[0], tight[1].results[0], 1e-3);
}
