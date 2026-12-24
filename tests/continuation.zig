//! Suite: the operating point's continuation ladder, MOS limiting and
//! nodesets, through the spine and through `op.Batch`. The 200-stage chain
//! from a cold start (plain Newton runs out, gmin stepping carries it), a
//! circuit only source stepping carries, the fixed spice3 ladders, plain
//! Newton untouched where it converges, lanes that climb on their own,
//! nodesets that change the path and not the point, a latch that lands in
//! the state its nodesets select, the cost of nodesets, and the converge
//! region's count of the ladder's iterations.
//! Cites: ngspice `cktop.c`, `niiter.c` and `cktload.c` at 45.2; build
//! brief 4.6 (nodeset handling costs O(nodesets)), 4.10 (each lane equal to
//! its run alone; 1 and N workers) and 4.11 (counts are deterministic);
//! docs/DECISIONS.md C1 to C8; `fixtures/ladder.py` (closed forms checked
//! against ngspice 45.2) and `fixtures/generate.py` (the collection's
//! operating point).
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
const plan = @import("plan");
const run = @import("run");
const sched = @import("sched");
const circuits = @import("circuits");
const cases = @import("cases");
const bottleneck = @import("bottleneck");
const op = @import("analyses").Module(.op);
const technique = @import("techniques").Module(.charge_flux_mna);
const shared_example = @import("shared_example.zig");
const balance = @import("operating_point").balance;
const continuation = solver.nonlinear.continuation;
const homotopy = solver.nonlinear.homotopy;
const newton = solver.nonlinear.newton;
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;

/// The closed forms of the bench's cells, from `fixtures/ladder.py`.
const ladder_fixture: LadderFixture = @import("fixtures/ladder.zon");

/// The collection's operating points, from `fixtures/generate.py`.
const points_fixture: PointsFixture = @import("fixtures/operating_points.zon");

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// A chain's nodes: `vdd`, `in`, then each stage's output.
const first_output = 2;

/// The nodes of `trigger`, its supply and its input the first two.
const trigger_nodes = 7;
/// The starts of one batch.
const lanes_from = 4;

const LadderFixture = struct {
    ngspice_deviation_volts: f64,
    chains: []const struct { stages: u32, input_volts: f64, outputs: []const f64 },
    latch: struct { high: f64, low: f64, metastable: f64 },
};

const PointsFixture = struct {
    source: []const u8,
    models_sha256: []const u8,
    variants: []const struct {
        variant: shared_example.Variant,
        nodes: []const struct { name: []const u8, volts: f64 },
        inductor_current: ?f64,
    },
};

/// What the spine's symbolic step builds for one circuit, built here to
/// drive `op.Batch` directly.
const Topology = struct {
    layout: assembly.Layout,
    system: technique.System,
    symbolic: solver.linear.sparse_lu.Symbolic,

    fn init(gpa: Allocator, circuit: *const Circuit) !Topology {
        var layout: assembly.Layout = try .init(gpa, circuit);
        errdefer layout.deinit(gpa);
        var system = try technique.unknowns(gpa, circuit, layout);
        errdefer system.deinit();
        const symbolic: solver.linear.sparse_lu.Symbolic = try .init(gpa, system.conductance.pattern, .minimum_degree);
        return .{ .layout = layout, .system = system, .symbolic = symbolic };
    }

    fn deinit(topology: *Topology, gpa: Allocator) void {
        topology.symbolic.deinit(gpa);
        topology.system.deinit();
        topology.layout.deinit(gpa);
    }

    /// A batch's context at the default accuracy, at width 1.
    fn context(topology: *Topology, circuit: *const Circuit, pool: *exec.Pool, ledger: *probe.Ledger) op.Context(technique) {
        return .{
            .circuit = circuit,
            .layout = topology.layout,
            .system = &topology.system,
            .linear = .{ .member = .{ .sparse_lu = .{ .symbolic = &topology.symbolic } } },
            .accuracy = .{},
            .pool = pool,
            .width = .w1,
            .site = .{ .io = testing.io, .ledger = ledger, .worker = 0, .query = .from(0) },
        };
    }
};

// ---- private ----

/// A Schmitt trigger of two bipolars on 5 V at an input of 0.98 V, where it has one operating point.
fn trigger(gpa: Allocator) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 7, .name_bytes = 32, .resistors = 6, .voltage_sources = 2, .batches = 1 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    const s = b.node("s");
    const c1 = b.node("c1");
    const c2 = b.node("c2");
    const b2 = b.node("b2");
    const e = b.node("e");
    const b1 = b.node("b1");
    b.voltageSource(vdd, ground, 5);
    b.voltageSource(s, ground, 0.98);
    for ([_]struct { NodeId, NodeId, f64 }{ .{ vdd, c1, 2200 }, .{ vdd, c2, 1000 }, .{ c1, b2, 1000 }, .{ b2, ground, 10_000 }, .{ e, ground, 330 }, .{ s, b1, 1000 } }) |r| b.resistor(r[0], r[1], r[2]);
    const pair = try device.card(&b, .em1, .{ .bf = 80, .br = 1 }, 2);
    pair.instance(&b, .{ c1, b1, e }, .{ .is = 1e-15 });
    pair.instance(&b, .{ c2, b2, e }, .{ .is = 1e-15 });
    return b.finish();
}

/// `lanes_from` starts of `trigger`, node by node: its sources at their values, any other node anywhere from 0 to 5 V.
fn startAnywhere(gpa: Allocator, random: std.Random) ![]f64 {
    const starts = try gpa.alloc(f64, lanes_from * trigger_nodes);
    for (starts, 0..) |*volts, k| volts.* = switch (k % trigger_nodes) {
        0 => 5,
        1 => 0.98,
        else => 5 * random.float(f64),
    };
    return starts;
}

/// Newton from `starts`, `trigger_nodes` voltages a lane, each taken for the point its devices were last at.
fn solveFrom(gpa: Allocator, context: op.Context(technique), starts: []const f64) !op.Batch(technique) {
    const lanes: u32 = @intCast(starts.len / trigger_nodes);
    var batch: op.Batch(technique) = try .init(gpa, context, lanes);
    errdefer batch.deinit(gpa);
    const points: [lanes_from]op.Params = @splat(.{});
    try batch.prepare(gpa, context, points[0..lanes]);
    batch.stampStepSize(context);
    for (starts, 0..) |volts, k| batch.x[core.lanes.laneIndex(k % trigger_nodes, k / trigger_nodes, lanes)] = volts;
    assembly.seedLimits(context.circuit, context.layout, &batch.stage, batch.x, context.pool);
    while (batch.state.running()) try batch.iterate(gpa, context);
    return batch;
}

/// Runs one operating point per row of `points` on `circuit` and returns the report.
fn solve(gpa: Allocator, arena: Allocator, pool: *exec.Pool, circuit: *const Circuit, accuracy: core.Accuracy, points: []const op.Params, width: ?exec.Width) !run.Report {
    return solvePinned(gpa, arena, pool, circuit, accuracy, points, .{ .lane_width = width });
}

/// `solve` with every pin given.
fn solvePinned(gpa: Allocator, arena: Allocator, pool: *exec.Pool, circuit: *const Circuit, accuracy: core.Accuracy, points: []const op.Params, pins: plan.Overrides) !run.Report {
    const queries = try arena.alloc(core.Query, points.len);
    for (queries, 0..) |*query, index| query.* = .{ .analysis = run.tagOf("op"), .params = @intCast(index) };
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), @intCast(queries.len));
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, pool, &ledger, .{
        .circuit = circuit,
        .queries = queries,
        .parameters = .{ .op = points },
        .accuracy = accuracy,
        .machine = &machine,
        .overrides = pins,
    });
}

/// Fails unless every output of the chain in `values` is within the
/// acceptance test's own bound of `outputs`: the accepted point is the one
/// the last step was taken from, every unknown moved by at most
/// `reltol |v| + vntol` in that step, and Newton's step past it is smaller
/// still.
fn expectChain(accuracy: core.Accuracy, outputs: []const f64, values: []const f64) !void {
    for (outputs, values[first_output..][0..outputs.len]) |want, got| {
        try testing.expectApproxEqAbs(want, got, accuracy.reltol * @abs(want) + accuracy.vntol);
    }
}

/// Fails unless the shared example's unknowns in `values` are the
/// collection's within the acceptance test's bound.
fn expectReference(circuit: *const Circuit, accuracy: core.Accuracy, values: []const f64) !void {
    const expected = points_fixture.variants[0];
    try testing.expectEqual(shared_example.Variant.reference, expected.variant);
    for (expected.nodes) |node| {
        const index = for (0..circuit.nodeCount()) |at| {
            if (std.mem.eql(u8, circuit.nodeName(.from(at)), node.name)) break at;
        } else return error.NodeMissing;
        try testing.expectApproxEqAbs(node.volts, values[index], accuracy.reltol * @abs(node.volts) + accuracy.vntol);
    }
}

fn expectSameBits(expected: []const f64, actual: []const f64) !void {
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |e, a| try testing.expectEqual(@as(u64, @bitCast(e)), @as(u64, @bitCast(a)));
}

/// A cross-coupled pair of the bench's resistor-load inverters on 1.8 V,
/// equal in every element: nodes `vdd`, `q`, `qb`.
fn latch(gpa: Allocator) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 1, .batches = 2 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    const q = b.node("q");
    const q_bar = b.node("qb");
    b.voltageSource(vdd, ground, circuits.supply_volts);
    const loads = try device.card(&b, .rt, .{}, 2);
    const transistors = try device.card(&b, .sql, .{ .vth = 0.5, .lambda = 0.05 }, 2);
    loads.instance(&b, .{ vdd, q }, .{ .r0 = 20e3 });
    loads.instance(&b, .{ vdd, q_bar }, .{ .r0 = 20e3 });
    transistors.instance(&b, .{ q, q_bar, ground }, .{ .k = 1e-3 });
    transistors.instance(&b, .{ q_bar, q, ground }, .{ .k = 1e-3 });
    return b.finish();
}

/// Nodesets holding every output of a chain at `outputs`.
fn holdEvery(arena: Allocator, outputs: []const f64) ![]const op.Nodeset {
    const nodesets = try arena.alloc(op.Nodeset, outputs.len);
    for (nodesets, outputs, 0..) |*nodeset, volts, stage| nodeset.* = .{ .node = .from(first_output + stage), .volts = volts };
    return nodesets;
}


test "the 200-stage chain converges from a cold start: plain Newton runs out, gmin stepping carries it to the closed form" {
    // Oracle: each stage's output solved on its own from the last (`fixtures/ladder.py`,
    // a closed form to the last bit), which ngspice 45.2 reproduces with MOS level 1
    // within its own acceptance bound. Bound: the acceptance test's, reltol |v| + vntol.
    // Before the ladder the chain failed at its third iterate (known gap
    // `deep_chain_cold_start`).
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    const accuracy: core.Accuracy = .{};
    for (ladder_fixture.chains) |chain| {
        var circuit = try circuits.chain(gpa, .{ .stages = chain.stages, .input_volts = chain.input_volts });
        defer circuit.deinit();
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const report = try solve(gpa, arena.allocator(), &pool, &circuit, accuracy, &.{.{}}, null);
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        const record = report.continuation[0];
        try testing.expectEqual(@as(?continuation.Rung, .gmin), record.converged_on);
        try testing.expectEqual(@as(u32, accuracy.itl1), record.iterations.get(.plain));
        try testing.expectEqual(@as(u32, 0), record.iterations.get(.source));
        try expectChain(accuracy, chain.outputs, report.results[0].data);
    }
    // The bench's case is the chain at mid-rail, through its own session.
    const Case = cases.Module(.cold_op_deep_chain);
    var circuit = try Case.build(gpa, Case.size);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const session = try bottleneck.session(Case, arena.allocator(), &circuit, &bottleneck.machine);
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), @intCast(session.queries.len));
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, session);
    for (report.statuses, report.continuation) |status, record| {
        try testing.expectEqual(sched.Status.complete, status);
        try testing.expectEqual(@as(?continuation.Rung, .gmin), record.converged_on);
    }
}

test "a circuit no rung settles in three iterations needs source stepping, and reaches the collection's operating point" {
    // Oracle: the collection's operating point of the shared example (`fixtures/
    // generate.py`, `models.dcop`), within reltol |v| + vntol. With itl1 = itl2 = 3 plain
    // Newton and every gmin rung run out; Gillespie's sources-off start and small raises
    // each settle in three. With itl1 = 4, plain Newton settles from the junction start
    // (ngspice's `MODEINITJCT`: EM1 at its critical voltage, SQL at its threshold), where
    // from all zeros it took 8 iterations and gmin stepping carried it.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try shared_example.build(gpa, .reference);
    defer circuit.deinit();
    const Case = struct { accuracy: core.Accuracy, rung: continuation.Rung };
    const runs = [_]Case{
        .{ .accuracy = .{ .itl1 = 3, .itl2 = 3 }, .rung = .source },
        .{ .accuracy = .{ .itl1 = 4 }, .rung = .plain },
    };
    for (runs) |case| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const report = try solve(gpa, arena.allocator(), &pool, &circuit, case.accuracy, &.{.{}}, null);
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        const record = report.continuation[0];
        try testing.expectEqual(@as(?continuation.Rung, case.rung), record.converged_on);
        if (case.rung == .plain) {
            try testing.expect(record.iterations.get(.plain) <= case.accuracy.itl1);
            try testing.expectEqual(@as(u32, 0), record.iterations.get(.gmin));
        } else {
            try testing.expectEqual(@as(u32, case.accuracy.itl1), record.iterations.get(.plain));
            try testing.expect(record.iterations.get(.gmin) > 0);
        }
        try expectReference(&circuit, case.accuracy, report.results[0].data);
    }
}

test "the fixed spice3 ladders carry the chain and the shared example too" {
    // Oracle: the closed form of the chain and the collection's operating point, as
    // above. `gminsteps` above 1 is spice3's fixed gmin ladder; `srcsteps` above 1 its
    // fixed source ladder, here alone (`gminsteps` 0 skips gmin stepping) after plain
    // Newton runs out of its three iterations.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const chain = ladder_fixture.chains[2];
    var deep = try circuits.chain(gpa, .{ .stages = chain.stages, .input_volts = chain.input_volts });
    defer deep.deinit();
    const fixed_gmin: core.Accuracy = .{ .gminsteps = 8 };
    const stepped = try solve(gpa, arena.allocator(), &pool, &deep, fixed_gmin, &.{.{}}, null);
    try testing.expectEqual(@as(?continuation.Rung, .gmin), stepped.continuation[0].converged_on);
    try expectChain(fixed_gmin, chain.outputs, stepped.results[0].data);

    var circuit = try shared_example.build(gpa, .reference);
    defer circuit.deinit();
    const fixed_source: core.Accuracy = .{ .itl1 = 3, .gminsteps = 0, .srcsteps = 10 };
    const sourced = try solve(gpa, arena.allocator(), &pool, &circuit, fixed_source, &.{.{}}, null);
    try testing.expectEqual(@as(?continuation.Rung, .source), sourced.continuation[0].converged_on);
    try testing.expectEqual(@as(u32, 0), sourced.continuation[0].iterations.get(.gmin));
    try expectReference(&circuit, fixed_source, sourced.results[0].data);
}

test "where plain Newton converges the ladder never starts, and the point is plain Newton's bit for bit" {
    // Oracle: the spine as it stood before the ladder (commit 5da2219), written out here
    // stage by stage on the same planes with no ladder stage: linearise, assemble,
    // factor, solve, the lanes a limit hook moved, the acceptance test, the last step
    // taken as an operating point takes it (DECISIONS SC8). The ladder's
    // run must publish the same bits, its record plain Newton's iterations alone. Both
    // keep the whole matrix: without the fixed nodes the factor has another order (AS1).
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var reference = try shared_example.build(gpa, .reference);
    defer reference.deinit();
    var chain = try circuits.chain(gpa, .{ .stages = 50, .input_volts = 0.9 });
    defer chain.deinit();
    for ([_]*const Circuit{ &reference, &chain }) |circuit| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const report = try solvePinned(gpa, arena.allocator(), &pool, circuit, .{}, &.{.{}}, .{ .lane_width = .w1, .unknowns = .whole });
        const record = report.continuation[0];
        try testing.expectEqual(@as(?continuation.Rung, .plain), record.converged_on);
        try testing.expectEqual(@as(u64, record.iterations.get(.plain)), record.total());

        var topology: Topology = try .init(gpa, circuit);
        defer topology.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 1);
        defer ledger.deinit(gpa);
        const context = topology.context(circuit, &pool, &ledger);
        const accuracy = context.accuracy;
        const layout = topology.layout;
        const system = &topology.system;
        var batch: op.Batch(technique) = try .init(gpa, context, 1);
        defer batch.deinit(gpa);
        try batch.prepare(gpa, context, &.{.{}});
        batch.stampStepSize(context);
        const n = circuit.unknown_count;
        var options: newton.Options = .of(accuracy);
        options.keeps_last_step = true;
        var iterations: u16 = 0;
        while (batch.state.running()) : (iterations += 1) {
            try testing.expect(iterations < accuracy.itl1);
            assembly.linearize(.iteration, circuit, layout, &batch.stage, batch.x, &pool, .w1, context.site);
            technique.assemble(system, batch.stage, &batch.planes, batch.x[0..n], &pool, .w1, context.site);
            _ = try solver.linear.direct.factor(context.linear, &batch.numeric, .{ .jacobian = batch.planes.jacobian, .jacobian_step = batch.planes.conductance_step }, accuracy, gpa, &pool, .w1);
            batch.state.fail(batch.numeric.singular());
            for (batch.step, batch.planes.residual) |*entry, residual| entry.* = -residual;
            try solver.linear.direct.solve(context.linear, &batch.numeric, batch.step, gpa, &pool, .w1);
            assembly.limitedLanes(circuit, layout, batch.stage, batch.state.limited);
            newton.accept(&batch.state, batch.x[0..n], batch.step, system.voltage, options, &pool, .w1);
        }
        try testing.expectEqual(newton.Verdict.converged, batch.state.verdicts[0]);
        try testing.expectEqual(@as(u32, iterations), record.iterations.get(.plain));
        try expectSameBits(batch.x[0..n], report.results[0].data);
    }
}

test "lanes climb the ladder on their own: each lane equals its run alone, and one worker equals several, bitwise" {
    // Oracle: each point of a sweep of the 200-stage chain's input run as a batch of one
    // lane at width 1 on one worker. Two points also hold every output at its closed form
    // (`fixtures/ladder.py`), which plain Newton then settles; the others need gmin
    // stepping. The sweep as one batch at widths 4 and 2, on one worker and on three,
    // must reproduce every lane's unknowns, iterations and ladder record bit for bit.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try circuits.chain(gpa, .{ .stages = 200, .input_volts = 0 });
    defer circuit.deinit();
    var points: [ladder_fixture.chains.len]op.Params = undefined;
    for (&points, ladder_fixture.chains, 0..) |*point, chain, index| {
        const held = index % 2 == 1;
        point.* = .{ .source = .from(1), .volts = chain.input_volts, .nodesets = if (held) try holdEvery(arena.allocator(), chain.outputs) else &.{} };
    }
    var single: exec.Pool = try .init(gpa, testing.io, 1);
    defer single.deinit(gpa);
    var alone: [points.len]run.Report = undefined;
    for (&alone, 0..) |*report, index| {
        report.* = try solve(gpa, arena.allocator(), &single, &circuit, .{}, points[index..][0..1], .w1);
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        const rung: continuation.Rung = if (index % 2 == 1) .plain else .gmin;
        try testing.expectEqual(@as(?continuation.Rung, rung), report.continuation[0].converged_on);
        try expectChain(.{}, ladder_fixture.chains[index].outputs, report.results[0].data);
    }
    for ([_]u32{ 1, 3 }) |workers| for ([_]exec.Width{ .w4, .w2 }) |width| {
        var pool: exec.Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        const report = try solve(gpa, arena.allocator(), &pool, &circuit, .{}, &points, width);
        for (alone, 0..) |want, lane| {
            try testing.expectEqual(want.statuses[0], report.statuses[lane]);
            try testing.expectEqual(want.iterations[0], report.iterations[lane]);
            try testing.expectEqual(want.continuation[0], report.continuation[lane]);
            try expectSameBits(want.results[0].data, report.results[lane].data);
        }
    };
}

test "nodesets are held until the first solve passes, then released to the point the circuit has without them" {
    // Oracle: the closed form of the 50-stage chain (the first 50 stages of
    // `fixtures/ladder.py`'s chain at the same input), within reltol |v| + vntol, with and
    // without nodesets that hold every fifth output at a wrong value. While held, each
    // such node sits at its nodeset within what a 1e10 siemens hold leaves: the current
    // through it, under 1e-3 A here, over 1e10 S.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const chain = ladder_fixture.chains[2];
    const stages = 50;
    var circuit = try circuits.chain(gpa, .{ .stages = stages, .input_volts = chain.input_volts });
    defer circuit.deinit();
    var nodesets: [stages / 5]op.Nodeset = undefined;
    for (&nodesets, 0..) |*nodeset, index| nodeset.* = .{ .node = .from(first_output + 5 * index), .volts = 0.9 };
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const report = try solve(gpa, arena.allocator(), &pool, &circuit, .{}, &.{ .{}, .{ .nodesets = &nodesets } }, null);
    for (report.statuses, report.continuation, report.results) |status, record, result| {
        try testing.expectEqual(sched.Status.complete, status);
        try testing.expectEqual(@as(?continuation.Rung, .plain), record.converged_on);
        try expectChain(.{}, chain.outputs[0..stages], result.data);
    }

    var topology: Topology = try .init(gpa, &circuit);
    defer topology.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const context = topology.context(&circuit, &pool, &ledger);
    var batch: op.Batch(technique) = try .init(gpa, context, 1);
    defer batch.deinit(gpa);
    try batch.prepare(gpa, context, &.{.{ .nodesets = &nodesets }});
    batch.stampStepSize(context);
    var iterations: u32 = 0;
    while (batch.ladder.held[0]) : (iterations += 1) {
        try testing.expect(iterations < context.accuracy.itl1);
        try batch.iterate(gpa, context);
    }
    for (nodesets) |nodeset| try testing.expectApproxEqAbs(nodeset.volts, batch.x[nodeset.node.index()], 1e-3 / homotopy.hold_siemens);
}

test "a latch lands in the state its nodesets select" {
    // Oracle: the latch's three operating points in closed form (`fixtures/ladder.py`):
    // from zero the equal halves stay equal and land on the metastable point; a nodeset
    // of 1.8 V on one node selects the state where that node is high and the other sits
    // at one inverter's low output. ngspice 45.2 lands in the same states from the same
    // nodesets. Bound: the acceptance test's, reltol |v| + vntol.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try latch(gpa);
    defer circuit.deinit();
    const q: NodeId = .from(1);
    const q_bar: NodeId = .from(2);
    const states = ladder_fixture.latch;
    const Case = struct { nodesets: []const op.Nodeset, q: f64, q_bar: f64 };
    const runs = [_]Case{
        .{ .nodesets = &.{}, .q = states.metastable, .q_bar = states.metastable },
        .{ .nodesets = &.{.{ .node = q, .volts = 1.8 }}, .q = states.high, .q_bar = states.low },
        .{ .nodesets = &.{.{ .node = q_bar, .volts = 1.8 }}, .q = states.low, .q_bar = states.high },
    };
    var points: [runs.len]op.Params = undefined;
    for (&points, runs) |*point, case| point.* = .{ .nodesets = case.nodesets };
    const report = try solve(gpa, arena.allocator(), &pool, &circuit, .{}, &points, null);
    const accuracy: core.Accuracy = .{};
    for (runs, report.statuses, report.results) |case, status, result| {
        try testing.expectEqual(sched.Status.complete, status);
        try testing.expectApproxEqAbs(case.q, result.data[q.index()], accuracy.reltol * @abs(case.q) + accuracy.vntol);
        try testing.expectApproxEqAbs(case.q_bar, result.data[q_bar.index()], accuracy.reltol * @abs(case.q_bar) + accuracy.vntol);
    }
}

test "holding nodesets writes two entries per nodeset, whatever the circuit's size" {
    // Oracle: the planes themselves, compared bit for bit before and after one load of
    // the holds: the entries that changed are counted, not taken from the load. ngspice
    // walks every node for every nodeset on every load (37 of 39 s of one SRAM operating
    // point, round 4); here the count is two per nodeset on chains of 50 and 800 stages.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    for ([_]u32{ 50, 800 }) |stages| for ([_]u32{ 1, 4, 16, 50 }) |count| {
        var circuit = try circuits.chain(gpa, .{ .stages = stages, .input_volts = 0.9 });
        defer circuit.deinit();
        var topology: Topology = try .init(gpa, &circuit);
        defer topology.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 1);
        defer ledger.deinit(gpa);
        const context = topology.context(&circuit, &pool, &ledger);
        var batch: op.Batch(technique) = try .init(gpa, context, 1);
        defer batch.deinit(gpa);
        const nodesets = try gpa.alloc(op.Nodeset, count);
        defer gpa.free(nodesets);
        for (nodesets, 0..) |*nodeset, index| nodeset.* = .{ .node = .from(first_output + index), .volts = 0.5 };
        try batch.prepare(gpa, context, &.{.{ .nodesets = nodesets }});
        batch.stampStepSize(context);
        const n = circuit.unknown_count;
        assembly.linearize(.iteration, &circuit, topology.layout, &batch.stage, batch.x, &pool, .w1, context.site);
        technique.assemble(&topology.system, batch.stage, &batch.planes, batch.x[0..n], &pool, .w1, context.site);
        const jacobian = try gpa.dupe(f64, batch.planes.jacobian);
        defer gpa.free(jacobian);
        const residual = try gpa.dupe(f64, batch.planes.residual);
        defer gpa.free(residual);
        const planes: homotopy.Planes = .{ .lane_count = 1, .jacobian = batch.planes.jacobian, .residual = batch.planes.residual, .x = batch.x[0..n], .volts = batch.volts };
        const entries = homotopy.load(batch.targets, batch.holds, &batch.ladder, planes, &pool, .w1);
        var changed: u64 = 0;
        for (jacobian, batch.planes.jacobian) |before, after| changed += @intFromBool(@as(u64, @bitCast(before)) != @as(u64, @bitCast(after)));
        for (residual, batch.planes.residual) |before, after| changed += @intFromBool(@as(u64, @bitCast(before)) != @as(u64, @bitCast(after)));
        try testing.expectEqual(@as(u64, 2) * count, changed);
        try testing.expectEqual(changed, entries);
    };
}

test "from anywhere, Newton ends where the currents balance: each start gives the circuit's one operating point" {
    // Oracle: the trigger has one operating point at this input (ngspice 47 sweeps up and
    // down through the same values there), the one Newton reaches from zero. A start with
    // volts across a junction loses the nodes' common level in the matrix's last digits,
    // and ngspice's row test then passes a step of 100 V at 100 kV: without the check
    // about one start in twenty ends so. Some lane must have been refused on its way.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try trigger(gpa);
    defer circuit.deinit();
    var topology: Topology = try .init(gpa, &circuit);
    defer topology.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const context = topology.context(&circuit, &pool, &ledger);
    var cold: op.Batch(technique) = try .init(gpa, context, 1);
    defer cold.deinit(gpa);
    try cold.prepare(gpa, context, &.{.{}});
    cold.stampStepSize(context);
    try cold.solve(gpa, context);
    var prng: std.Random.DefaultPrng = .init(0xba1a);
    var refused: u32 = 0;
    for (0..100) |_| {
        const starts = try startAnywhere(gpa, prng.random());
        defer gpa.free(starts);
        var together = try solveFrom(gpa, context, starts);
        defer together.deinit(gpa);
        for (0..lanes_from) |lane| {
            try testing.expectEqual(newton.Verdict.converged, together.state.verdicts[lane]);
            refused += @intFromBool(together.ladder.records[lane].unbalanced != null);
            for (cold.x[0..trigger_nodes], 0..) |volts, node| {
                try testing.expectApproxEqAbs(volts, together.x[core.lanes.laneIndex(node, lane, lanes_from)], 2 * (context.accuracy.reltol * @abs(volts) + context.accuracy.vntol));
            }
        }
    }
    try testing.expect(refused > 0);
}

test "a lane looked at once more leaves the lanes beside it as they are alone, bit for bit" {
    // Oracle: each start of the test above solved as a batch of one lane.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try trigger(gpa);
    defer circuit.deinit();
    var topology: Topology = try .init(gpa, &circuit);
    defer topology.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const context = topology.context(&circuit, &pool, &ledger);
    var prng: std.Random.DefaultPrng = .init(0xba1a);
    for (0..100) |_| {
        const starts = try startAnywhere(gpa, prng.random());
        defer gpa.free(starts);
        var together = try solveFrom(gpa, context, starts);
        defer together.deinit(gpa);
        for (0..lanes_from) |lane| {
            var alone = try solveFrom(gpa, context, starts[lane * trigger_nodes ..][0..trigger_nodes]);
            defer alone.deinit(gpa);
            try testing.expectEqual(alone.ladder.records[0].total(), together.ladder.records[lane].total());
            for (alone.x[0..circuit.unknown_count], 0..) |value, unknown| {
                try testing.expectEqual(@as(u64, @bitCast(value)), @as(u64, @bitCast(together.x[core.lanes.laneIndex(unknown, lane, lanes_from)])));
            }
        }
    }
}

test "a point that does not balance names its row and the current that is missing there" {
    // Oracle: Ohm's law. With its base 0.1 V under the input the first transistor is off, and
    // all that meets at the base is the 1 kOhm to the input: 0.1 mA flows in and nothing out.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try trigger(gpa);
    defer circuit.deinit();
    var topology: Topology = try .init(gpa, &circuit);
    defer topology.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const context = topology.context(&circuit, &pool, &ledger);
    var batch: op.Batch(technique) = try .init(gpa, context, 1);
    defer batch.deinit(gpa);
    try batch.prepare(gpa, context, &.{.{}});
    batch.stampStepSize(context);
    try batch.solve(gpa, context);
    try testing.expectEqual(@as(?continuation.Missing, null), try balance.missing(gpa, context, &batch, 0));
    const base = 6;
    batch.x[base] = 0.88;
    assembly.linearize(.iteration, &circuit, topology.layout, &batch.stage, batch.x, &pool, .w1, context.site);
    technique.assemble(&topology.system, batch.stage, &batch.planes, batch.x[0..circuit.unknown_count], &pool, .w1, context.site);
    const missing = (try balance.missing(gpa, context, &batch, 0)).?;
    try testing.expectEqual(@as(u32, base), missing.unknown);
    try testing.expectApproxEqAbs(-1e-4, missing.amount, 1e-10);
}

test "the converge region counts every lane's iterations on every rung, the same on one worker and several" {
    // Oracle: the ladder records of the run, summed by hand; with the probe out every
    // count is zero. The sweep mixes lanes that plain Newton settles and lanes that climb
    // to gmin stepping, as the lanes test above does.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try circuits.chain(gpa, .{ .stages = 200, .input_volts = 0 });
    defer circuit.deinit();
    const chain = ladder_fixture.chains[1];
    const points = [_]op.Params{ .{}, .{ .source = .from(1), .volts = chain.input_volts, .nodesets = try holdEvery(arena.allocator(), chain.outputs) } };
    var reference: ?u64 = null;
    for ([_]u32{ 1, 3 }) |workers| {
        var pool: exec.Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, workers, points.len);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{ .{ .analysis = run.tagOf("op"), .params = 0 }, .{ .analysis = run.tagOf("op"), .params = 1 } },
            .parameters = .{ .op = &points },
            .machine = &machine,
        });
        var expected: u64 = 0;
        for (report.continuation) |record| expected += record.total();
        try testing.expect(report.continuation[0].converged_on == .gmin);
        try testing.expect(report.continuation[1].converged_on == .plain);
        var counted: u64 = 0;
        for (0..points.len) |query| counted += ledger.totals(.from(query), .converge).items;
        try testing.expectEqual(if (probe.enabled) expected else 0, counted);
        if (reference) |items| try testing.expectEqual(items, counted);
        reference = counted;
    }
}
