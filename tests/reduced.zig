//! Suite: the Newton matrix without the nodes ideal sources fix, end to
//! end. Every kind of source and every analysis that takes the reduced
//! matrix against the same run with the whole matrix pinned: the same
//! iterations and steps, the same answers and source currents; where the
//! session keeps the whole matrix, the reason and the whole run's bits.
//! Cites: docs/DECISIONS.md AS1; research round 5 `small/REPORT.md` S3.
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
const plan = @import("plan");
const registry = @import("registry");
const run = @import("run");
const circuits = @import("circuits");
const cards = @import("bench_cards");
const shared_example = @import("shared_example.zig");
const op = @import("analyses").Module(.op);
const dc = @import("analyses").Module(.dc);
const tran = @import("analyses").Module(.tran);
const digital = circuits.digital;
const Rung = solver.nonlinear.continuation.Rung;
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// How far two runs that differ by rounding may stand apart: a share of the
/// column's greatest value, a thousandth of Newton's `reltol`, and a floor.
const share = 1e-6;
const floor = 1e-12;

/// What a run is asked beside its circuit.
const Asked = struct {
    queries: []const core.Query,
    parameters: run.Parameters,
    accuracy: core.Accuracy = .{},
    contract: plan.Contract = .{},
    pins: plan.Overrides = .{},
    workers: u32 = 1,
};

/// The rows of `sources` that a test sweeps or overrides, in table order.
const supply = 0;
const input = 1;
const negative = 2;
const floating = 3;

const one_op = [_]core.Query{.{ .analysis = run.tagOf("op"), .params = 0 }};
const one_dc = [_]core.Query{.{ .analysis = run.tagOf("dc"), .params = 0 }};
const one_tran = [_]core.Query{.{ .analysis = run.tagOf("tran"), .params = 0 }};

// ---- private ----

/// One circuit with a source of every kind: a supply, a pulse, one with its
/// minus on the node, one from the supply to a node, one between two nodes
/// no source holds; resistors, capacitors and a transistor between held
/// nodes and free ones, and a capacitor between two held nodes.
fn everySource(gpa: Allocator) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 7, .name_bytes = 32, .voltage_sources = 5, .waveform_values = 7, .resistors = 5, .capacitors = 5, .batches = 1 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    const in = b.node("in");
    const neg = b.node("neg");
    const mid = b.node("mid");
    const left = b.node("left");
    const right = b.node("right");
    const out = b.node("out");
    b.voltageSource(vdd, ground, 1.8);
    b.voltageWaveform(in, ground, .{ .pulse = .{ .low = 0.2, .high = 1.1, .delay = 1e-9, .rise = 1e-10, .fall = 2e-10, .width = 3e-9, .period = 8e-9 } });
    b.voltageSource(ground, neg, 0.5);
    b.voltageSource(mid, vdd, -0.3);
    b.voltageSource(left, right, 0.2);
    b.resistor(mid, left, 1e3);
    b.resistor(right, out, 2e3);
    b.resistor(out, neg, 5e3);
    b.resistor(vdd, out, 10e3);
    b.resistor(in, right, 20e3);
    b.capacitor(out, ground, 1e-12);
    b.capacitor(in, out, 0.2e-12);
    b.capacitor(out, vdd, 0.1e-12);
    b.capacitor(vdd, neg, 1e-12);
    b.capacitor(in, ground, 1e-12);
    const m = try device.card(&b, .sql, .{ .vth = 0.5, .lambda = 0.05 }, 1);
    m.instance(&b, .{ out, in, neg }, .{ .k = 5e-4 });
    return b.finish();
}

fn bsimChain(gpa: Allocator, stages: u32) !Circuit {
    return circuits.cmosChain(gpa, .bsim4va, .{ .stages = stages, .segments = 2, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
}

/// A run of `asked` on `circuit`; the report lives in `arena`.
fn solve(arena: Allocator, circuit: *const Circuit, asked: Asked) !run.Report {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, asked.workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, asked.workers, @intCast(2 * asked.queries.len));
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = asked.queries,
        .parameters = asked.parameters,
        .accuracy = asked.accuracy,
        .machine = &machine,
        .contract = asked.contract,
        .overrides = asked.pins,
    });
}

/// `asked` with the unknowns pinned.
fn pinned(asked: Asked, unknowns: plan.Unknowns) Asked {
    var changed = asked;
    changed.pins.unknowns = unknowns;
    return changed;
}

/// Runs `asked` as the planner has it and with the whole matrix. Fails
/// unless the first took the fixed nodes out, both completed, and each query
/// has the same iterations, ladder, step record and shape, its values
/// within `share` and `floor`. Returns the reduced run.
fn expectSame(arena: Allocator, circuit: *const Circuit, asked: Asked) !run.Report {
    const reduced = try solve(arena, circuit, asked);
    const whole = try solve(arena, circuit, pinned(asked, .whole));
    for (0..asked.queries.len) |query| {
        try testing.expectEqual(null, reduced.refusals[query]);
        try testing.expectEqual(plan.Unknowns.reduced, reduced.plans[query].?.where.unknowns);
        try testing.expectEqual(plan.Reason.sources_fix_nodes, reduced.plans[query].?.reasonOf(.unknowns));
        try testing.expectEqual(plan.Unknowns.whole, whole.plans[query].?.where.unknowns);
        try testing.expectEqual(.complete, whole.statuses[query]);
        try testing.expectEqual(.complete, reduced.statuses[query]);
        try testing.expectEqual(whole.iterations[query], reduced.iterations[query]);
        try testing.expectEqual(whole.continuation[query], reduced.continuation[query]);
        try expectSteps(whole.steps[query], reduced.steps[query], sameTimes(whole.results[query], reduced.results[query]));
        try expectNear(whole.results[query], reduced.results[query]);
    }
    return reduced;
}

/// Whether both runs have their points at the same numbers. A step the error bounds is worked out from what was solved and moves by a
/// rounding with it, and so does an event, which is a root of it, and every point after either.
fn sameTimes(want: core.Result, got: core.Result) bool {
    const stride = want.varnames.len;
    if (want.data.len != got.data.len or stride == 0) return false;
    var row: usize = 0;
    while (row < want.data.len) : (row += stride) if (want.data[row] != got.data[row]) return false;
    return true;
}

/// Fails unless two step records count the same. How many steps are the same number as the one before (`restamps`) is
/// compared only where the points are at the `same_times`. What still holds the two runs together is every other count,
/// steps taken and sent back, iterations, factors and events among them, and
/// `expectNear`: the same number of points, and every value at each of them.
fn expectSteps(want: registry.analysis.Steps, got: registry.analysis.Steps, same_times: bool) !void {
    var counted = got;
    if (!same_times) counted.restamps = want.restamps;
    try testing.expectEqualSlices(u8, std.mem.asBytes(&want), std.mem.asBytes(&counted));
}

/// Fails unless `got` has `want`'s points, each value within `share` of its
/// column's greatest and `floor`.
fn expectNear(want: core.Result, got: core.Result) !void {
    try testing.expectEqual(want.data.len, got.data.len);
    const stride = want.varnames.len;
    for (want.varnames, 0..) |name, column| {
        var greatest: f64 = 0;
        var row = column;
        while (row < want.data.len) : (row += stride) greatest = @max(greatest, @abs(want.data[row]));
        row = column;
        while (row < want.data.len) : (row += stride) {
            if (@abs(want.data[row] - got.data[row]) <= share * greatest + floor) continue;
            std.debug.print("{s}, point {d}: {e} whole, {e} reduced\n", .{ name, row / stride, want.data[row], got.data[row] });
            return error.AnswersDiffer;
        }
    }
}

/// Fails unless `asked` keeps the whole matrix for `reason` and gives the
/// bytes of the run that pins it.
fn expectWhole(arena: Allocator, circuit: *const Circuit, asked: Asked, reason: plan.Reason) !void {
    const kept = try solve(arena, circuit, asked);
    const whole = try solve(arena, circuit, pinned(asked, .whole));
    for (kept.plans, kept.results, whole.results, kept.statuses) |placed, result, want, status| {
        try testing.expectEqual(plan.Unknowns.whole, placed.?.where.unknowns);
        try testing.expectEqual(reason, placed.?.reasonOf(.unknowns));
        try testing.expectEqual(.complete, status);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(want.data), std.mem.sliceAsBytes(result.data));
    }
}

test "every kind of source: the operating point, and a sweep of each, without the fixed nodes and with them" {
    // Oracle: the same run with the whole matrix pinned. The supply, the negative one and
    // the input are eliminated and swept; the floating source stands on a node that is.
    // The source currents by Ohm's law beside it: the held values, and the supply's
    // current as the sum of what leaves its node through R4 and the floating source.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try everySource(testing.allocator);
    defer circuit.deinit();
    const point = try expectSame(arena.allocator(), &circuit, .{ .queries = &one_op, .parameters = .{ .op = &.{.{}} } });
    const x = point.results[0].data;
    const branches = circuit.nodeCount();
    try testing.expectEqual(@as(f64, 1.8), x[0]);
    try testing.expectEqual(@as(f64, -0.5), x[2]);
    try testing.expectApproxEqAbs(-((x[0] - x[6]) / 10e3 - x[branches + floating]), x[branches + supply], 1e-12);
    for ([_]dc.Params{
        .{ .swept = .{ .source = .from(supply) }, .start = 1.0, .stop = 2.0, .step = 0.125 },
        .{ .swept = .{ .source = .from(input) }, .start = 0, .stop = 1.5, .step = 0.125 },
        .{ .swept = .{ .source = .from(negative) }, .start = 0.75, .stop = 0, .step = -0.125 },
        .{ .swept = .{ .source = .from(floating) }, .start = -0.5, .stop = 0.5, .step = 0.125 },
    }) |sweep| for ([_]?plan.Sweep{ null, .cold, .warm }) |order| {
        _ = try expectSame(arena.allocator(), &circuit, .{ .queries = &one_dc, .parameters = .{ .dc = &.{sweep} }, .pins = .{ .sweep = order } });
    };
}

test "a linear circuit's sources between nodes are taken out too: on fixed nodes, in a chain and in a tree, their currents read back" {
    // Oracle: the same run with the whole matrix pinned, whose factor meets every source as
    // a row; and Ohm's law in the first arm. 1 V behind 1 k, an ammeter of 0 V, 1 k, a
    // source of 0.25 V and 1 k to ground: 0.25 mA. The third arm is a tree, one node with three
    // sources; the second hangs on the supply, and a fourth source on it.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 13, .name_bytes = 32, .voltage_sources = 8, .waveform_values = 7, .resistors = 13, .capacitors = 4 });
        errdefer b.deinit();
        var nodes: [13]NodeId = undefined;
        for (&nodes, 0..) |*node, k| node.* = b.node(&.{'a' + @as(u8, @intCast(k))});
        b.voltageSource(nodes[0], ground, 1);
        b.resistor(nodes[0], nodes[1], 1e3);
        b.voltageSource(nodes[1], nodes[2], 0);
        b.resistor(nodes[2], nodes[3], 1e3);
        b.voltageSource(nodes[3], nodes[4], 0.25);
        b.resistor(nodes[4], ground, 1e3);
        b.voltageSource(nodes[5], nodes[0], -0.5);
        b.resistor(nodes[5], ground, 2e3);
        b.voltageWaveform(nodes[6], nodes[5], .{ .pulse = .{ .low = 0, .high = 0.4, .delay = 1e-9, .rise = 1e-10, .fall = 1e-10, .width = 2e-9, .period = 8e-9 } });
        b.resistor(nodes[6], nodes[7], 5e2);
        for ([_]usize{ 8, 9, 10 }, [_]f64{ 0, 0.1, -0.2 }) |leaf, volts| {
            b.voltageSource(nodes[7], nodes[leaf], volts);
            b.resistor(nodes[leaf], ground, 1e3 * @as(f64, @floatFromInt(leaf)));
            b.capacitor(nodes[leaf], nodes[leaf + 1], 1e-13);
        }
        b.resistor(nodes[11], nodes[8], 3e3);
        b.resistor(nodes[11], nodes[12], 1e3);
        b.resistor(nodes[12], ground, 1e3);
        b.resistor(nodes[12], nodes[2], 1e6);
        b.capacitor(nodes[2], ground, 1e-12);
        b.resistor(nodes[10], nodes[12], 4e3);
        break :built try b.finish();
    };
    defer circuit.deinit();
    const point = try expectSame(arena.allocator(), &circuit, .{ .queries = &one_op, .parameters = .{ .op = &.{.{}} } });
    try testing.expectApproxEqRel(@as(f64, 0.25e-3), point.results[0].data[circuit.nodeCount() + 1], 2e-3);
    for (0..8) |source| for ([_]?plan.Sweep{ .cold, .warm }) |order| {
        _ = try expectSame(arena.allocator(), &circuit, .{ .queries = &one_dc, .parameters = .{ .dc = &.{.{ .swept = .{ .source = .from(source) }, .start = -0.5, .stop = 0.5, .step = 0.125 }} }, .pins = .{ .sweep = order } });
    };
    const report = try expectSame(arena.allocator(), &circuit, .{ .queries = &one_tran, .parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 16e-9, .print_step = 1e-10 }} } });
    try testing.expect(report.steps[0].accepted > 50);
}

test "the dense member solves the same system without the fixed nodes" {
    // Oracle: the same run with the whole matrix pinned. The split is `direct`'s and not
    // the sparse member's, so dense LU sees the remaining matrix alone.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try everySource(testing.allocator);
    defer circuit.deinit();
    const parameters: run.Parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 4e-9, .print_step = 1e-10 }} };
    for ([_][]const core.Query{ &one_op, &one_tran }) |queries| {
        const report = try expectSame(arena.allocator(), &circuit, .{ .queries = queries, .parameters = parameters, .pins = .{ .linear = .dense_lu } });
        try testing.expectEqual(plan.Linear.dense_lu, report.plans[0].?.what.linear);
    }
}

test "every kind of source through a transient: a pulse on a fixed node, breakpoints, each method and grid, a supply held elsewhere" {
    // Oracle: the same run with the whole matrix pinned: the same steps, iterations and
    // factors, and the currents of the sources whose rows are read and not factored.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try everySource(testing.allocator);
    defer circuit.deinit();
    for ([_]tran.Params{
        .{ .end = 16e-9, .print_step = 1e-10 },
        .{ .end = 16e-9, .print_step = 1e-10, .method = .gear2 },
        .{ .end = 10e-9, .print_step = 5e-11, .grid = .fixed, .method = .backward_euler },
        .{ .end = 16e-9, .print_step = 1e-10, .source = .from(supply), .volts = 1.5 },
        .{ .end = 16e-9, .print_step = 1e-10, .crossings = &.{.{ .node = .from(6), .threshold = 0.6 }} },
    }) |params| {
        const report = try expectSame(arena.allocator(), &circuit, .{ .queries = &one_tran, .parameters = .{ .op = &.{.{ .source = params.source, .volts = params.volts }}, .tran = &.{params} } });
        try testing.expect(report.steps[0].accepted > 50);
    }
}

test "the continuation ladder and nodesets, on fixed nodes and beside them" {
    // Oracle: the same run with the whole matrix pinned, rung by rung. A chain of 200 that
    // gmin stepping carries, the shared example at three iterations a solve that only
    // source stepping does (every source then moves, so the columns are pulled), and
    // nodesets on a free node, on a supply and against it.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var chain = try circuits.chain(testing.allocator, .{ .stages = 200, .input_volts = 0.9 });
    defer chain.deinit();
    const deep = try expectSame(arena.allocator(), &chain, .{ .queries = &one_op, .parameters = .{ .op = &.{.{}} } });
    try testing.expectEqual(@as(?Rung, .gmin), deep.continuation[0].converged_on);
    var example = try shared_example.build(testing.allocator, .reference);
    defer example.deinit();
    const stepped = try expectSame(arena.allocator(), &example, .{ .queries = &one_op, .parameters = .{ .op = &.{.{}} }, .accuracy = .{ .itl1 = 3, .itl2 = 3 } });
    try testing.expectEqual(@as(?Rung, .source), stepped.continuation[0].converged_on);
    var circuit = try everySource(testing.allocator);
    defer circuit.deinit();
    for ([_][]const op.Nodeset{
        &.{.{ .node = .from(6), .volts = 0.7 }},
        &.{.{ .node = .from(supply), .volts = 1.8 }},
        &.{ .{ .node = .from(supply), .volts = 0.4 }, .{ .node = .from(6), .volts = 0.7 }, .{ .node = .from(3), .volts = 0.1 } },
    }) |nodesets| _ = try expectSame(arena.allocator(), &circuit, .{ .queries = &one_op, .parameters = .{ .op = &.{.{ .nodesets = nodesets }} } });
}

test "a production model's chain, one step at a time and in a window of steps" {
    // Oracle: the same run with the whole matrix pinned. The chain limits, stores charge
    // in its transistors and has its rail on an eliminated node; the window assembles and
    // factors several steps at once, on one worker and on three.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try bsimChain(testing.allocator, 6);
    defer circuit.deinit();
    const parameters: run.Parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 1.2e-9, .print_step = 10e-12, .published = .updated }} };
    for ([_]u32{ 1, 4 }) |window| for ([_]u32{ 1, 3 }) |workers| {
        const report = try expectSame(arena.allocator(), &circuit, .{ .queries = &one_tran, .parameters = parameters, .pins = .{ .window = window }, .workers = workers });
        try testing.expectEqual(window, report.plans[0].?.where.window);
        try testing.expect(report.steps[0].accepted > 50);
    };
}

test "a digital boundary behind a fixed clock counts at the same steps" {
    // Oracle: the same run with the whole matrix pinned. The clock is an eliminated node
    // that a bridge reads, and the run watches it: every flip is an event on it.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try digital.ripple(testing.allocator, .{ .flip_flops = 3 });
    defer circuit.deinit();
    var watched: [3]tran.Crossing = undefined;
    for (&watched, 0..) |*crossing, stage| crossing.* = .{ .node = digital.clockPin(&circuit, @intCast(stage)), .threshold = digital.watch_volts };
    const parameters: run.Parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 5 * digital.clock_period, .print_step = 5e-11, .step_max = 5e-11, .crossings = &watched }} };
    const report = try expectSame(arena.allocator(), &circuit, .{ .queries = &one_tran, .parameters = parameters, .accuracy = .{ .itl4 = 50 } });
    try testing.expect(report.events[0].len >= 5);
}

test "each lane of a supply sweep has the bytes of its run alone, at every width and worker count" {
    // Oracle: each supply's transient alone at width 1 on one worker, bit for bit, with
    // its step record. Every lane of the batch reads the eliminated supply's own value.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try everySource(testing.allocator);
    defer circuit.deinit();
    const supplies = [_]f64{ 1.8, 1.5, 1.2, 2.0, 0.9 };
    var queries: [supplies.len]core.Query = undefined;
    var points: [supplies.len]op.Params = undefined;
    var transients: [supplies.len]tran.Params = undefined;
    var alone: [supplies.len]run.Report = undefined;
    for (supplies, &queries, &points, &transients, &alone, 0..) |volts, *query, *point, *transient, *report, row| {
        query.* = .{ .analysis = run.tagOf("tran"), .params = @intCast(row) };
        point.* = .{ .source = .from(supply), .volts = volts };
        transient.* = .{ .end = 6e-9, .print_step = 1e-10, .source = .from(supply), .volts = volts };
        report.* = try solve(arena.allocator(), &circuit, .{ .queries = &one_tran, .parameters = .{ .op = &.{point.*}, .tran = &.{transient.*} }, .pins = .{ .lane_width = .w1 } });
        transient.start = .{ .operating_point = @intCast(row) };
    }
    for ([_]u32{ 1, 3 }) |workers| for (std.enums.values(exec.Width)) |width| {
        const batch = try solve(arena.allocator(), &circuit, .{ .queries = &queries, .parameters = .{ .op = &points, .tran = &transients }, .pins = .{ .lane_width = width }, .workers = workers });
        for (alone, batch.results, batch.steps, batch.plans, batch.statuses) |one, result, steps, placed, status| {
            try testing.expectEqual(.complete, status);
            try testing.expectEqual(plan.Unknowns.reduced, placed.?.where.unknowns);
            try testing.expectEqual(plan.Unknowns.reduced, one.plans[0].?.where.unknowns);
            try testing.expectEqualSlices(u8, std.mem.asBytes(&one.steps[0]), std.mem.asBytes(&steps));
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(one.results[0].data), std.mem.sliceAsBytes(result.data));
        }
    };
}

test "a session that reads the whole matrix, forbids rounding or may tear a mesh keeps it, by name and bit for bit" {
    // Oracle: the run that pins the whole matrix, bit for bit, and the plan's reason. An AC
    // sweep factors G + jwC itself; the reference contract holds exact choices only; the
    // grid's two meshes of 144 points are over the 64 that N2 tears. A pin of the reduced
    // matrix is refused in each, and taken on the grid once the direct solver is pinned.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try everySource(testing.allocator);
    defer circuit.deinit();
    var grid = try circuits.cmosGrid(testing.allocator, .bsim4va, .{ .rows = 12, .stages = 12, .segments = 1, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer grid.deinit();
    const both = [_]core.Query{ .{ .analysis = run.tagOf("op"), .params = 0 }, .{ .analysis = run.tagOf("ac"), .params = 0 }, .{ .analysis = run.tagOf("tran"), .params = 0 } };
    const small: Asked = .{ .queries = &both, .parameters = .{
        .op = &.{.{}},
        .tran = &.{.{ .end = 4e-9, .print_step = 1e-10 }},
        .ac = &.{.{ .source = .from(input), .sweep = .{ .points = 5, .start = 1e6, .stop = 1e10 } }},
    } };
    const Case = struct { circuit: *const Circuit, asked: Asked, reason: plan.Reason, cause: plan.Error };
    for ([_]Case{
        .{ .circuit = &circuit, .asked = small, .reason = .matrix_read_whole, .cause = error.PinNotApplicable },
        .{ .circuit = &circuit, .asked = .{ .queries = &one_op, .parameters = .{ .op = &.{.{}} }, .contract = .reference }, .reason = .contract_forbids, .cause = error.PinForbidden },
        .{ .circuit = &grid, .asked = .{ .queries = &one_op, .parameters = .{ .op = &.{.{}} } }, .reason = .mesh_may_tear, .cause = error.PinNotApplicable },
    }) |case| {
        try expectWhole(arena.allocator(), case.circuit, case.asked, case.reason);
        const refused = try solve(arena.allocator(), case.circuit, pinned(case.asked, .reduced));
        // The operating point is refused, and with it, unplanned, what starts from it.
        for (refused.refusals, refused.plans, refused.statuses) |refusal, placed, status| {
            if (refusal) |cause| try testing.expectEqual(run.Refusal{ .pin = .{ .field = .unknowns, .cause = case.cause } }, cause);
            try testing.expectEqual(null, placed);
            try testing.expect(status != .complete);
        }
        try testing.expect(refused.refusals[0] != null);
    }
    _ = try expectSame(arena.allocator(), &grid, .{ .queries = &one_op, .parameters = .{ .op = &.{.{}} }, .pins = .{ .linear = .sparse_lu } });
}

test "two sources on one node and sources in a loop are singular with the fixed nodes and without them" {
    // Oracle: by hand. Two sources on one node give two equal rows, and three around a loop
    // three rows in two columns: no matrix of either form has a zero-free diagonal, and the
    // run says so and does not divide. A circuit of held nodes alone has nothing to factor
    // without them, so it keeps the whole matrix.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Shape = enum { twice, loop, held_alone };
    for ([_]Shape{ .twice, .loop, .held_alone }) |shape| {
        var b: core.circuit.Builder = try .init(testing.allocator, .{ .nodes = 3, .name_bytes = 3, .voltage_sources = 3, .resistors = 2 });
        errdefer b.deinit();
        const p = b.node("p");
        const q = b.node("q");
        b.voltageSource(p, ground, 1);
        b.resistor(p, q, 1e3);
        switch (shape) {
            .twice => b.voltageSource(p, ground, 2),
            .loop, .held_alone => b.voltageSource(q, ground, 2),
        }
        if (shape == .loop) b.voltageSource(p, q, 1);
        if (shape != .held_alone) b.resistor(b.node("r"), q, 1e3);
        var circuit = try b.finish();
        defer circuit.deinit();
        for ([_]?plan.Unknowns{ null, .whole }) |unknowns| {
            const report = try solve(arena.allocator(), &circuit, .{ .queries = &one_op, .parameters = .{ .op = &.{.{}} }, .pins = .{ .unknowns = unknowns } });
            if (shape == .held_alone) {
                try testing.expectEqual(plan.Unknowns.whole, report.plans[0].?.where.unknowns);
                try testing.expectEqualSlices(f64, &.{ 1, 2, 1.0 / 1e3, -1.0 / 1e3 }, report.results[0].data);
            } else try testing.expectEqual(run.Refusal.structurally_singular, report.refusals[0].?);
        }
    }
}
