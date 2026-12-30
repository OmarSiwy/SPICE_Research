//! Suite: P4, the wave-order operating-point start (registered item 7). A
//! circuit in; the operating point Newton reaches from P4's pass out,
//! against the collection's operating point and against Newton from zero,
//! each within the unchanged acceptance test; and the waves a chain cuts into.
//! Cites: build brief 2.5 item 7 and 4.10 (P4's oracle: the unchanged
//! acceptance test); circuit-sim-by-hand `00-shared-example.md` sections 1
//! and 4 (through `fixtures/operating_points.zon`); round 3
//! `prelayout/REPORT.md`, P4.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const plan = @import("plan");
const run = @import("run");
const solver = @import("solver");
const assembly = @import("assembly");
const device = @import("device");
const op = @import("analyses").Module(.op);
const technique = @import("technique");
const circuits = @import("circuits");
const cards = @import("bench_cards");
const shared_example = @import("shared_example.zig");
const Circuit = core.circuit.Circuit;

/// The collection's operating points, from `fixtures/generate.py`.
const fixture: Fixture = @import("fixtures/operating_points.zon");

const Fixture = struct {
    source: []const u8,
    models_sha256: []const u8,
    variants: []const struct {
        variant: shared_example.Variant,
        nodes: []const struct { name: []const u8, volts: f64 },
        inductor_current: ?f64,
    },
};

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// The bench's two cards with the tunnelling of their gates switched on; `pigcd` as published cards give it.
const leaking = [_]device.Parameter{ .{ .name = "igcmod", .value = 1 }, .{ .name = "pigcd", .value = 1 } };
const leaking_cards = [_][]const device.Parameter{ cards.bsim4_nch.parameters ++ leaking, cards.bsim4_pch.parameters ++ leaking };

/// What hangs beside a chain of leaking gates.
const Beside = enum {
    nothing,
    /// A transistor of each card whose drains hang on the last stage and whose gates on nothing: node `g`.
    idle,
    /// Two inverters, one's output the other's input: nodes `q` and `b`.
    crossed,
    /// The same, the second's output `f` through a transistor that is always on to `q`: no two of its nodes steer each other.
    through,
};

/// An allocator that hands out memory whose every `f64` is NaN, so that a value read
/// before it is written shows in the answer.
const Poisoned = struct {
    child: Allocator,

    fn allocator(poisoned: *Poisoned) Allocator {
        return .{ .ptr = poisoned, .vtable = &.{ .alloc = alloc, .resize = Allocator.noResize, .remap = Allocator.noRemap, .free = free } };
    }

    fn alloc(context: *anyopaque, len: usize, alignment: std.mem.Alignment, return_address: usize) ?[*]u8 {
        const poisoned: *Poisoned = @ptrCast(@alignCast(context));
        const memory = poisoned.child.rawAlloc(len, alignment, return_address) orelse return null;
        @memset(memory[0..len], 0xff);
        return memory;
    }

    fn free(context: *anyopaque, memory: []u8, alignment: std.mem.Alignment, return_address: usize) void {
        const poisoned: *Poisoned = @ptrCast(@alignCast(context));
        poisoned.child.rawFree(memory, alignment, return_address);
    }
};

// ---- private ----

/// One operating point of `circuit` through the spine under `overrides`.
fn operatingPoint(gpa: Allocator, arena: Allocator, circuit: *const Circuit, overrides: plan.Overrides) !run.Report {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = &.{.{ .analysis = run.tagOf("op"), .params = 0 }},
        .parameters = .{ .op = &.{.{}} },
        .accuracy = .{},
        .machine = &machine,
        .overrides = overrides,
    });
}

/// Fails unless every unknown of `actual` is within ngspice's bound of `expected`
/// (`reltol` relative plus `vntol` on a voltage, `abstol` on a current), at twice
/// the bound, since both points are Newton's within it.
fn expectWithinAcceptance(circuit: *const Circuit, expected: []const f64, actual: []const f64) !void {
    const accuracy: core.Accuracy = .{};
    for (expected, actual, 0..) |a, b, unknown| {
        const floor = if (unknown < circuit.nodeCount()) accuracy.vntol else accuracy.abstol;
        const bound = 2 * (accuracy.reltol * @max(@abs(a), @abs(b)) + floor);
        if (!(@abs(a - b) <= bound)) {
            std.debug.print("unknown {d}: {e} against {e}\n", .{ unknown, b, a });
            return error.PointMoved;
        }
    }
}

/// What P4's pass did on `circuit`'s operating point, one lane.
fn censusOf(gpa: Allocator, circuit: *const Circuit) !op.Census {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    var system = try technique.unknowns(gpa, circuit, layout);
    defer system.deinit();
    var symbolic: solver.linear.sparse_lu.Symbolic = try .init(gpa, system.conductance.pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    const context: op.Context(technique) = .{
        .circuit = circuit,
        .layout = layout,
        .system = &system,
        .linear = .{ .member = .{ .sparse_lu = .{ .symbolic = &symbolic } } },
        .accuracy = .{},
        .pool = &pool,
        .width = .w1,
        .site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) },
        .initialiser = .wave_order,
    };
    var batch: op.Batch(technique) = try .init(gpa, context, 1);
    defer batch.deinit(gpa);
    try batch.prepare(gpa, context, &.{.{}});
    batch.stampStepSize(context);
    try batch.solve(gpa, context);
    try testing.expectEqual(solver.nonlinear.newton.Verdict.converged, batch.state.verdicts[0]);
    return batch.census;
}

/// A chain of `stages` inverters of `leaking_cards`, its input at ground, and `beside` it; a cell's `q` hangs on the last stage's node through a
/// transistor whose gate stands on the second's and is shut, so that by the leaks all is one component. Nodes: `vdd`, `in`, the stages', then what stands beside.
fn leakingChain(gpa: Allocator, stages: u32, beside: Beside) !Circuit {
    const ground = core.circuit.ground;
    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 5 + stages, .name_bytes = 8 + 4 * stages, .voltage_sources = 2, .batches = 2 });
    errdefer builder.deinit();
    const supply = builder.node("vdd");
    builder.voltageSource(supply, ground, 1.2);
    builder.voltageSource(builder.node("in"), ground, 0);
    var name: [4]u8 = undefined;
    for (0..stages) |stage| _ = builder.node(try std.fmt.bufPrint(&name, "o{d}", .{stage}));
    const last: core.circuit.NodeId = .from(1 + stages);
    var cell: [3]core.circuit.NodeId = undefined;
    for (&cell, [_][]const u8{ "q", "b", "f" }, 0..) |*node, label, index| {
        const wanted: usize = switch (beside) {
            .nothing => 0,
            .idle => 1,
            .crossed => 2,
            .through => 3,
        };
        if (index < wanted) node.* = builder.node(label);
    }
    for (leaking_cards, [_]f64{ 0.4e-6, 0.8e-6 }, [_]core.circuit.NodeId{ ground, supply }, [_]bool{ true, false }) |parameters, width, rail, is_n| {
        const prepared = try device.prepare(gpa, .bsim4va, parameters, &.{ .{ .name = "w", .value = width }, .{ .name = "l", .value = 0.1e-6 } });
        defer gpa.free(prepared);
        const transistors = try device.productionCard(&builder, .bsim4va, prepared, stages + @as(u32, switch (beside) {
            .nothing => 0,
            .idle => 1,
            .crossed => if (is_n) 3 else 2,
            .through => if (is_n) 4 else 3,
        }));
        for (0..stages) |stage| try transistors.instance(&builder, &.{ .from(2 + stage), .from(1 + stage), rail, rail }, &.{});
        switch (beside) {
            .nothing => {},
            .idle => try transistors.instance(&builder, &.{ last, cell[0], rail, rail }, &.{}),
            .crossed, .through => {
                const back = if (beside == .crossed) cell[0] else cell[2];
                try transistors.instance(&builder, &.{ cell[1], cell[0], rail, rail }, &.{});
                try transistors.instance(&builder, &.{ back, cell[1], rail, rail }, &.{});
                if (is_n) try transistors.instance(&builder, &.{ last, .from(3), cell[0], ground }, &.{});
                if (beside == .through) try transistors.instance(&builder, &.{ cell[0], if (is_n) supply else ground, cell[2], rail }, &.{});
            },
        }
    }
    return builder.finish();
}

/// The operating points of `points` on `circuit` as the lanes of one batch, its start with or without `unties`: the unknowns lane by lane, how
/// many cells of each stand between two states, and what became of the ties. Caller frees `x` and `cells`.
fn untied(gpa: Allocator, circuit: *const Circuit, points: []const op.Params, unties: bool) !struct { x: []f64, cells: []u32, iterations: u64 } {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    var system = try technique.unknowns(gpa, circuit, layout);
    defer system.deinit();
    var symbolic: solver.linear.sparse_lu.Symbolic = try .init(gpa, system.conductance.pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    const context: op.Context(technique) = .{
        .circuit = circuit,
        .layout = layout,
        .system = &system,
        .linear = .{ .member = .{ .sparse_lu = .{ .symbolic = &symbolic } } },
        .accuracy = .{},
        .pool = &pool,
        .width = .w1,
        .site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) },
        .initialiser = .wave_order,
        .unties = unties,
    };
    var batch: op.Batch(technique) = try .init(gpa, context, @intCast(points.len));
    defer batch.deinit(gpa);
    try batch.prepare(gpa, context, points);
    batch.stampStepSize(context);
    try batch.solve(gpa, context);
    const x = try gpa.alloc(f64, circuit.unknown_count * points.len);
    errdefer gpa.free(x);
    for (0..points.len) |lane| for (x[lane * circuit.unknown_count ..][0..circuit.unknown_count], 0..) |*value, unknown| {
        value.* = batch.x[core.lanes.laneIndex(unknown, lane, @intCast(points.len))];
    };
    const cells = try gpa.alloc(u32, points.len);
    var iterations: u64 = 0;
    for (cells, batch.ladder.records) |*count, record| {
        count.* = record.undecided.cells;
        iterations += record.total();
    }
    return .{ .x = x, .cells = cells, .iterations = iterations };
}

/// One nMOS, its gate at 0.8 V, 10 kohm from the 1.2 V supply to its drain. Nodes: `vdd`, `g`, `out`.
fn commonSource(gpa: Allocator) !Circuit {
    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 7, .voltage_sources = 2, .resistors = 1, .batches = 1 });
    errdefer builder.deinit();
    const prepared = try device.prepare(gpa, .bsim4va, cards.bsim4_nch.parameters, &.{ .{ .name = "w", .value = 0.4e-6 }, .{ .name = "l", .value = 0.1e-6 } });
    defer gpa.free(prepared);
    const transistors = try device.productionCard(&builder, .bsim4va, prepared, 1);
    const supply = builder.node("vdd");
    const gate = builder.node("g");
    const drain = builder.node("out");
    builder.voltageSource(supply, core.circuit.ground, 1.2);
    builder.voltageSource(gate, core.circuit.ground, 0.8);
    builder.resistor(supply, drain, 10e3);
    try transistors.instance(&builder, &.{ drain, gate, core.circuit.ground, core.circuit.ground }, &.{});
    return builder.finish();
}

test "the wave-order start reaches the collection's operating point of the shared example" {
    // Oracle: the collection's operating point (`scripts/models.py`, through
    // `fixtures/operating_points.zon`), within the unchanged acceptance test's bound:
    // P4 changes Newton's path, never what it accepts.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try shared_example.build(gpa, .reference);
    defer circuit.deinit();
    const report = try operatingPoint(gpa, arena.allocator(), &circuit, .{ .initialiser = .wave_order });
    try testing.expectEqual(.complete, report.statuses[0]);
    const expected = fixture.variants[0];
    try testing.expectEqual(shared_example.Variant.reference, expected.variant);
    const accuracy: core.Accuracy = .{};
    const values = report.results[0].data;
    for (expected.nodes, 0..) |node, unknown| {
        try testing.expect(@abs(values[unknown] - node.volts) <= accuracy.reltol * @abs(node.volts) + accuracy.vntol);
    }
}

test "on chains the wave-order start reaches Newton's point from zero in fewer Newton iterations" {
    // Oracle: the operating point plain Newton and the ladder reach from zero, within
    // the acceptance test (both are Newton's points within it); the Newton iterations
    // after P4's pass counted against the incumbent's. A BSIM4 chain of the bench's
    // cards and the square-law chain with its input at mid-rail (the bench's cold
    // starts, shortened).
    const gpa = testing.allocator;
    var bsim4 = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 12, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer bsim4.deinit();
    var square = try circuits.chain(gpa, .{ .stages = 40, .input_volts = circuits.supply_volts / 2 });
    defer square.deinit();
    for ([_]*const Circuit{ &bsim4, &square }) |circuit| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const zero = try operatingPoint(gpa, arena.allocator(), circuit, .{ .initialiser = .continuation });
        const waved = try operatingPoint(gpa, arena.allocator(), circuit, .{ .initialiser = .wave_order });
        try testing.expectEqual(.complete, zero.statuses[0]);
        try testing.expectEqual(.complete, waved.statuses[0]);
        try expectWithinAcceptance(circuit, zero.results[0].data, waved.results[0].data);
        try testing.expect(waved.iterations[0] < zero.iterations[0]);
    }
}

test "a chain cuts into one wave per stage with the rails torn" {
    // Oracle: by hand. The bench's BSIM4 chain of S stages: the supply and input
    // nodes read nothing once matched to their branch rows, each stage's output reads
    // the one before, and each branch current reads what hangs on its node, so the
    // largest component is one unknown and there are more waves than stages; the two
    // branch currents, read by nothing, are left to Newton. (A graph with no zero-free
    // diagonal has no waves: `wave_order.zig`'s test.)
    const gpa = testing.allocator;
    const stages = 6;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = stages, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    const census = try censusOf(gpa, &circuit);
    try testing.expectEqual(@as(u32, 1), census.largest);
    try testing.expect(census.waves > stages);
    try testing.expectEqual(@as(u32, 2), census.left);
}

test "gates that leak tie no stage to the next where they would make one component of a chain, whatever hangs on nothing beside it" {
    // Oracle: by hand, as above. With `igcmod` a gate draws some 1e-10 A, which its drain's voltage moves: every
    // stage's node reads the next one's, and a chain past 64 stages is one component, which has no start. The
    // leak is under 1e-5 of the stage's current, so the order is that of a chain without it; the point is the one
    // the ladder reaches from zero. A chain under 64 stages is solved whole, as ever. A gate that nothing drives
    // has its own leak alone: it is one more component, left to Newton, and takes the start from nobody.
    const gpa = testing.allocator;
    for ([_]u32{ 70, 70, 20 }, [_]Beside{ .nothing, .idle, .nothing }, [_]u32{ 1, 1, 20 }) |stages, beside, largest| {
        var chain = try leakingChain(gpa, stages, beside);
        defer chain.deinit();
        const census = try censusOf(gpa, &chain);
        try testing.expectEqual(largest, census.largest);
        try testing.expectEqual(@as(u32, 2), census.left);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const zero = try operatingPoint(gpa, arena.allocator(), &chain, .{ .initialiser = .continuation });
        const waved = try operatingPoint(gpa, arena.allocator(), &chain, .{ .initialiser = .wave_order });
        try testing.expectEqual(.complete, waved.statuses[0]);
        try testing.expect(waved.iterations[0] <= @as(u32, if (beside == .nothing) 3 else 10) and waved.iterations[0] < zero.iterations[0]);
        try expectWithinAcceptance(&chain, zero.results[0].data, waved.results[0].data);
    }
}

test "a cell that no nodeset names has the point it has with every tie in the order, and one that is named stands where the deck says" {
    // Oracle: the same solve told to keep the ties, bit for bit, which is what the circuit had before gates' leaks were left out of the order
    // (DECISIONS ST15); and the nodesets themselves. A cell of two nodes is seen before the start, one closed through a transistor at the point.
    // Two lanes of which one names a side have each its own run's bits.
    const gpa = testing.allocator;
    const stages = 70;
    const q: core.circuit.NodeId = .from(2 + stages);
    const b: core.circuit.NodeId = .from(3 + stages);
    for ([_]Beside{ .crossed, .through }) |beside| {
        var circuit = try leakingChain(gpa, stages, beside);
        defer circuit.deinit();
        const asked = [_]op.Params{ .{}, .{ .nodesets = &.{ .{ .node = q, .volts = 1.2 }, .{ .node = b, .volts = 0 } } }, .{ .nodesets = &.{ .{ .node = q, .volts = 0 }, .{ .node = b, .volts = 1.2 } } } };
        var alone: [asked.len][]f64 = undefined;
        for (&alone, 0..) |*x, index| {
            const freed = try untied(gpa, &circuit, asked[index..][0..1], true);
            defer gpa.free(freed.cells);
            x.* = freed.x;
            const kept = try untied(gpa, &circuit, asked[index..][0..1], false);
            defer gpa.free(kept.cells);
            defer gpa.free(kept.x);
            if (index == 0) {
                try testing.expectEqualSlices(u64, @ptrCast(kept.x), @ptrCast(freed.x));
                try testing.expectEqualSlices(u32, kept.cells, freed.cells);
                // Two nodes are seen beforehand; of three the start comes to the middle, and is given up there.
                try testing.expectEqual(beside == .through, freed.iterations > kept.iterations);
                continue;
            }
            try testing.expect(freed.iterations < 10 and kept.iterations > 100);
            try testing.expectEqual(@as(u32, 0), freed.cells[0]);
            for (asked[index].nodesets) |set| try testing.expectEqual(set.volts > 0.6, freed.x[set.node.index()] > 0.6);
        }
        defer for (alone) |x| gpa.free(x);
        const together = try untied(gpa, &circuit, &asked, true);
        defer gpa.free(together.cells);
        defer gpa.free(together.x);
        for (alone, 0..) |x, lane| try testing.expectEqualSlices(u64, @ptrCast(x), @ptrCast(together.x[lane * x.len ..][0..x.len]));
    }
}

test "on supply meshes that drop, the torn start reaches Newton's point from zero in at most five iterations" {
    // Oracle: the operating point the ladder reaches from zero on the whole mesh, within the
    // acceptance test; and the plan's line for the torn start, 5 Newton iterations. Every
    // point of the two 6 by 6 meshes (0.5 ohm a segment) is loaded: with 100 ohm a point the
    // far corner sits over 100 mV under the source, checked on the ladder's own answer. A
    // node of each mesh is a source's, the other 35 are torn.
    const gpa = testing.allocator;
    for ([_]f64{ 0, 0.55 }) |input_volts| for ([_]?f64{ null, 100 }) |load_ohms| {
        var circuit = try circuits.cmosGrid(gpa, .bsim4va, .{ .rows = 6, .stages = 6, .segments = 2, .input_volts = input_volts, .load_ohms = load_ohms, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
        defer circuit.deinit();
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const zero = try operatingPoint(gpa, arena.allocator(), &circuit, .{ .initialiser = .continuation });
        const torn = try operatingPoint(gpa, arena.allocator(), &circuit, .{ .initialiser = .wave_order });
        try testing.expectEqual(.complete, zero.statuses[0]);
        try testing.expectEqual(.complete, torn.statuses[0]);
        try expectWithinAcceptance(&circuit, zero.results[0].data, torn.results[0].data);
        try testing.expect(torn.iterations[0] <= 5);
        if (load_ohms != null) try testing.expect(circuits.supply_volts - zero.results[0].data[35] > 0.1);
        const census = try censusOf(gpa, &circuit);
        try testing.expectEqual(@as(u32, 2 * 35), census.torn);
    };
}

test "a node a transistor drives through its load resistor is not torn from the supply" {
    // Oracle: by hand. A common-source stage, its gate at 0.8 V, 10 kohm from the supply to
    // its drain: the transistor's transconductance (some 0.4 mS at 0.4 um by 0.1 um) times
    // the load is over 1, so the supply does not hold the drain; its point is the ladder's,
    // some 33 uA through the load, over 0.2 V under the supply.
    const gpa = testing.allocator;
    var circuit = try commonSource(gpa);
    defer circuit.deinit();
    const census = try censusOf(gpa, &circuit);
    try testing.expectEqual(@as(u32, 0), census.torn);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const zero = try operatingPoint(gpa, arena.allocator(), &circuit, .{ .initialiser = .continuation });
    const waved = try operatingPoint(gpa, arena.allocator(), &circuit, .{ .initialiser = .wave_order });
    try expectWithinAcceptance(&circuit, zero.results[0].data, waved.results[0].data);
    try testing.expect(zero.results[0].data[2] < 1.0);
}

test "a session whose operating point takes the wave-order start runs what depends on it, and a pinned start reaches the operating point alone" {
    // Oracle: the same session under the continuation start, both points taken to 1e-9
    // of a volt: the transfer function and the sensitivities agree within 1e-5 of the
    // largest of their row, and the transient runs. None of the three
    // starts from anything but the solved point, so the plan names no start for them.
    // The planner chooses P4 for this chain by itself (its evaluations are dear enough).
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 4, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const output: core.UnknownId = .from(5);
    const starts = [_]?plan.Initialiser{ .continuation, null, .wave_order };
    var reports: [starts.len]run.Report = undefined;
    for (starts, &reports) |start, *report| {
        var ledger: probe.Ledger = try .init(gpa, 1, 8);
        defer ledger.deinit(gpa);
        report.* = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{
                .{ .analysis = run.tagOf("op"), .params = 0 },
                .{ .analysis = run.tagOf("tf"), .params = 0 },
                .{ .analysis = run.tagOf("sens"), .params = 0 },
                .{ .analysis = run.tagOf("tran"), .params = 0 },
            },
            .parameters = .{
                .op = &.{.{}},
                .tf = &.{.{ .output = output, .source = .from(1) }},
                .sens = &.{.{ .output = output }},
                .tran = &.{.{ .end = 1e-11, .print_step = 1e-12 }},
            },
            .accuracy = .{ .reltol = 1e-9, .vntol = 1e-12, .abstol = 1e-15 },
            .machine = &machine,
            .overrides = .{ .initialiser = start },
        });
        for (report.statuses, report.refusals) |status, refusal| {
            try testing.expectEqual(@as(?run.Refusal, null), refusal);
            try testing.expectEqual(.complete, status);
        }
        try testing.expectEqual(start orelse .wave_order, report.plans[0].?.what.initialiser);
        for (report.plans[1..]) |other| try testing.expectEqual(plan.Initialiser.none, other.?.what.initialiser);
    }
    for (reports[1..]) |report| for ([_]usize{ 1, 2 }) |query| {
        const want = reports[0].results[query].data;
        try testing.expectEqual(want.len, report.results[query].data.len);
        var size: f64 = 0;
        for (want) |value| if (std.math.isFinite(value)) {
            size = @max(size, @abs(value));
        };
        for (want, report.results[query].data) |a, b| if (std.math.isFinite(a)) try testing.expectApproxEqAbs(a, b, 1e-5 * size);
    };
}

test "where no ideal source holds a rail, the start falls back to the ladder's point within ten iterations of it" {
    // Oracle: the rail by hand, and the ladder's point within the acceptance test. The 36
    // loads of 10 kohm are 277.8 ohm between the rails. Follower: V = 1.8 - 0.5 -
    // sqrt(2 V / 277.8), 1.207 V. Regulator: its gate x = V + 0.5 + sqrt(2 V / 277.8), and
    // (2.5 - x) / 10k = 1.43e-4 (V - 0.5)^2: 1.202 V. Inductor: a short, 1.2 V. Sink:
    // 3.5 mA through the loads, 1.2 - 0.972 V under the supply on the other mesh. The
    // meshes drop under 5 mV and the stages leak under 1 uA each. Ten iterations are
    // `itl4`, what a start that does not converge costs (DECISIONS ST2). A coil is a wire at
    // rest, so behind one the start is what it is behind the source itself (DECISIONS ST4).
    const gpa = testing.allocator;
    const Case = struct { feed: circuits.Feed, node: usize, volts: f64 };
    for ([_]Case{
        .{ .feed = .follower, .node = 0, .volts = 1.207 },
        .{ .feed = .regulator, .node = 0, .volts = 1.202 },
        .{ .feed = .inductor, .node = 0, .volts = 1.2 },
        .{ .feed = .sink, .node = 36, .volts = 0.228 },
    }) |case| for ([_]f64{ 0, 0.55 }) |input_volts| {
        var circuit = try circuits.cmosGrid(gpa, .bsim4va, .{ .rows = 6, .stages = 6, .segments = 2, .input_volts = input_volts, .load_ohms = 10e3, .feed = case.feed, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
        defer circuit.deinit();
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const zero = try operatingPoint(gpa, arena.allocator(), &circuit, .{ .initialiser = .continuation });
        const waved = try operatingPoint(gpa, arena.allocator(), &circuit, .{ .initialiser = .wave_order });
        errdefer std.debug.print("{t} at {d} V: {d} iterations from zero, {d} after the pass, rail {d}\n", .{ case.feed, input_volts, zero.iterations[0], waved.iterations[0], waved.results[0].data[case.node] });
        try testing.expectEqual(.complete, zero.statuses[0]);
        try testing.expectEqual(.complete, waved.statuses[0]);
        try testing.expectApproxEqAbs(case.volts, waved.results[0].data[case.node], 10e-3);
        try expectWithinAcceptance(&circuit, zero.results[0].data, waved.results[0].data);
        try testing.expect(waved.iterations[0] <= zero.iterations[0] + 10);
        if (case.feed == .inductor) try testing.expect(waved.iterations[0] <= 4);
    };
}

test "a coil that is no supply's costs the start no iteration over Newton from zero, and no other point" {
    // Oracle: Newton from zero, whose start knows nothing of coils. A converter with 1.2 V of supply, a 10 ohm load behind
    // its coil and its upper switch on, off, or half on with the lower; and a cross-coupled pair on two coils behind 50 ohm.
    const gpa = testing.allocator;
    for (0..4) |which| {
        var circuit = built: {
            const n = try device.prepare(gpa, .bsim4va, cards.bsim4_nch.parameters, &.{ .{ .name = "w", .value = 10e-6 }, .{ .name = "l", .value = 0.1e-6 } });
            defer gpa.free(n);
            const p = try device.prepare(gpa, .bsim4va, cards.bsim4_pch.parameters, &.{ .{ .name = "w", .value = 200e-6 }, .{ .name = "l", .value = 0.1e-6 } });
            defer gpa.free(p);
            var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 5, .name_bytes = 5, .voltage_sources = 2, .resistors = 2, .batches = 3 });
            errdefer b.deinit();
            const supply = b.node("d");
            const gate = b.node("g");
            const left = b.node("l");
            const right = b.node("r");
            b.voltageSource(supply, core.circuit.ground, 1.2);
            b.voltageSource(gate, core.circuit.ground, ([_]f64{ 0, 1.2, 0.6, 0 })[which]);
            const pair: u32 = if (which < 3) 1 else 2;
            const pulls = try device.productionCard(&b, .bsim4va, n, pair);
            const coils = try device.card(&b, .lrs, .{}, pair);
            if (which < 3) {
                const switches = try device.productionCard(&b, .bsim4va, p, 1);
                try switches.instance(&b, &.{ left, gate, supply, supply }, &.{});
                try pulls.instance(&b, &.{ left, gate, core.circuit.ground, core.circuit.ground }, &.{});
                coils.instance(&b, .{ left, right }, .{ .l = 1e-6 });
                b.resistor(right, core.circuit.ground, 10);
            } else {
                const middle = b.node("m");
                b.resistor(supply, middle, 50);
                coils.instance(&b, .{ middle, left }, .{ .l = 1e-9 });
                coils.instance(&b, .{ middle, right }, .{ .l = 1e-9 });
                try pulls.instance(&b, &.{ left, right, core.circuit.ground, core.circuit.ground }, &.{});
                try pulls.instance(&b, &.{ right, left, core.circuit.ground, core.circuit.ground }, &.{});
            }
            break :built try b.finish();
        };
        defer circuit.deinit();
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const zero = try operatingPoint(gpa, arena.allocator(), &circuit, .{ .initialiser = .continuation });
        const waved = try operatingPoint(gpa, arena.allocator(), &circuit, .{ .initialiser = .wave_order });
        errdefer std.debug.print("circuit {d}: {d} iterations from zero, {d} after the pass\n", .{ which, zero.iterations[0], waved.iterations[0] });
        try testing.expectEqual(.complete, zero.statuses[0]);
        try testing.expectEqual(.complete, waved.statuses[0]);
        try expectWithinAcceptance(&circuit, zero.results[0].data, waved.results[0].data);
        try testing.expect(waved.iterations[0] <= zero.iterations[0]);
    }
}

test "the memo solves each distinct stage of a chain once and copies the rest" {
    // Oracle: by hand. An inverter chain at 0 V has two stages within `vntol`, whatever its
    // length: the one whose input is low and the one whose input is high (a low output is
    // some nanovolts, under the floor); round 5's prototype (`r5/small/op.c`) finds the
    // same on these cards. The answer is the ladder's.
    const gpa = testing.allocator;
    const stages = 30;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = stages, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    const census = try censusOf(gpa, &circuit);
    try testing.expectEqual(@as(u32, stages - 2), census.copied);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const zero = try operatingPoint(gpa, arena.allocator(), &circuit, .{ .initialiser = .continuation });
    const waved = try operatingPoint(gpa, arena.allocator(), &circuit, .{ .initialiser = .wave_order });
    try expectWithinAcceptance(&circuit, zero.results[0].data, waved.results[0].data);
    try testing.expectEqual(@as(u16, 2), waved.iterations[0]);
}

test "the memo copies only between components of the same equations" {
    // Oracle: by hand. Three dividers on one supply, no source nearest enough to hold their
    // middles (half a row's conductance goes each way): two of 1 and 1 kohm, one of 2 and
    // 2 kohm. The second is the first's equations and copies it; the third, whose boundary
    // is the same supply, is not and must be solved.
    const gpa = testing.allocator;
    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 4, .voltage_sources = 1, .resistors = 6 });
    const supply = builder.node("s");
    builder.voltageSource(supply, core.circuit.ground, 1.2);
    for ([_][]const u8{ "a", "b", "c" }, [_]f64{ 1e3, 1e3, 2e3 }) |name, ohms| {
        const middle = builder.node(name);
        builder.resistor(supply, middle, ohms);
        builder.resistor(middle, core.circuit.ground, ohms);
    }
    var circuit = builder.finish() catch |failure| {
        builder.deinit();
        return failure;
    };
    defer circuit.deinit();
    const census = try censusOf(gpa, &circuit);
    try testing.expectEqual(@as(u32, 1), census.copied);
}

test "a sweep's segments start alike from the graph they share, and its hard points from P4's start" {
    // Oracle: the cold sweep, each point on the ladder from zero, within the acceptance test
    // twice over; and the iterations by hand. A P4 start takes 2. A warm point takes 2 at
    // least and `itl4` (10) at most before it falls to P4's start, so 8 points in two
    // segments take at most 2 * 2 + 6 * (10 + 2), where one lost start climbs the ladder's
    // 50 and more. The sweep crosses the chain's switching point, 0.571 V (point 30 of 64 in
    // `research/vs-ngspice`'s `dc_sweep_64`, which took 98 iterations before).
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 50, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const step = 1.2 / 63.0;
    var reports: [2]run.Report = undefined;
    for ([_]plan.Sweep{ .cold, .warm }, &reports) |sweep, *report| {
        // ReleaseFast leaves what Debug fills: NaN stands for whatever a page held.
        var poisoned: Poisoned = .{ .child = gpa };
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 2);
        defer ledger.deinit(gpa);
        report.* = try run.run(poisoned.allocator(), arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{.{ .analysis = run.tagOf("dc"), .params = 0 }},
            .parameters = .{ .dc = &.{.{ .swept = .{ .source = .from(1) }, .start = 26 * step, .stop = 33 * step, .step = step }} },
            .accuracy = .{},
            .machine = &machine,
            .overrides = .{ .sweep = sweep, .initialiser = if (sweep == .cold) .continuation else .wave_order },
        });
        try testing.expectEqual(.complete, report.statuses[0]);
    }
    const stride = circuit.unknown_count + 1;
    try testing.expectEqual(8 * @as(usize, stride), reports[0].results[0].data.len);
    for (0..8) |point| {
        try expectWithinAcceptance(&circuit, reports[0].results[0].data[point * stride + 1 ..][0 .. stride - 1], reports[1].results[0].data[point * stride + 1 ..][0 .. stride - 1]);
    }
    try testing.expect(reports[1].iterations[0] <= 2 * 2 + 6 * (10 + 2));
}
