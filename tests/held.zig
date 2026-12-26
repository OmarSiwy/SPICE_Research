//! Suite: transients behind a held factor (`solver.linear.held`), end to
//! end, against the same run with an exact factor every iteration: the same
//! steps and iterations, the answers within the linear stop, on production
//! transistors, on supply meshes with coupled wires, on models without a
//! charge, in a window of steps and over many lanes, each of which is its
//! run alone; and where it does not apply, by name.
//! Cites: docs/DECISIONS.md HF1 to HF5.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const plan = @import("plan");
const run = @import("run");
const registry = @import("registry");
const circuits = @import("circuits");
const cards = @import("bench_cards");
const op = @import("analyses").Module(.op);
const tran = @import("analyses").Module(.tran);
const Circuit = core.circuit.Circuit;

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

const one_tran = [_]core.Query{.{ .analysis = run.tagOf("tran"), .params = 0 }};

// ---- private ----

fn solve(arena: Allocator, circuit: *const Circuit, queries: []const core.Query, parameters: run.Parameters, pins: plan.Overrides, contract: plan.Contract, workers: u32) !run.Report {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, @intCast(2 * queries.len));
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = queries,
        .parameters = parameters,
        .machine = &machine,
        .contract = contract,
        .overrides = pins,
    });
}

/// Runs one transient behind a held factor and with exact ones. Fails unless
/// both completed with the same steps, the first with at most `more` iterations beside the second's, and every value of the
/// first lies within `share` of its column's greatest of the second's.
/// Returns what the held solves did.
fn expectSame(arena: Allocator, circuit: *const Circuit, params: tran.Params, pins: plan.Overrides, share: f64, more: u64) !registry.analysis.Krylov {
    var held = pins;
    held.linear = .held_factor;
    var exact = pins;
    exact.linear = .sparse_lu;
    const parameters: run.Parameters = .{ .op = &.{.{}}, .tran = &.{params} };
    const got = try solve(arena, circuit, &one_tran, parameters, held, .{}, 1);
    const want = try solve(arena, circuit, &one_tran, parameters, exact, .{}, 1);
    try testing.expectEqual(null, got.refusals[0]);
    try testing.expectEqual(plan.Linear.held_factor, got.plans[0].?.what.linear);
    try testing.expectEqual(plan.Linear.sparse_lu, want.plans[0].?.what.linear);
    try testing.expectEqual(.complete, got.statuses[0]);
    try testing.expectEqual(.complete, want.statuses[0]);
    try testing.expectEqual(want.steps[0].accepted, got.steps[0].accepted);
    try testing.expectEqual(want.steps[0].rejected, got.steps[0].rejected);
    try testing.expect(got.steps[0].iterations >= want.steps[0].iterations and got.steps[0].iterations <= want.steps[0].iterations + more);
    const stride = want.results[0].varnames.len;
    try testing.expectEqual(want.results[0].data.len, got.results[0].data.len);
    for (0..stride) |column| {
        var greatest: f64 = 0;
        var row = column;
        while (row < want.results[0].data.len) : (row += stride) greatest = @max(greatest, @abs(want.results[0].data[row]));
        row = column;
        while (row < want.results[0].data.len) : (row += stride) try testing.expectApproxEqAbs(want.results[0].data[row], got.results[0].data[row], share * greatest + 1e-9);
    }
    return got.krylov[0];
}

/// `nodes` nodes in a line of resistors behind a pulse, each with a
/// capacitor to ground, `chords` to nodes drawn at random, and one
/// square-law transistor: few entries that fill in to a thick factor. With
/// `currents` an ammeter behind the pulse, one between two nodes and a
/// coil; or two ammeters across one pair of nodes, whose currents no equation tells apart; or three lines of 4 ps,
/// one from the pulse itself and one whose ends share a node. `linear` is `taken` without the transistor.
/// Or `controlled`: a voltage of twice one node's behind a resistance on another, and twice the current of a capacitor hung on a third into a fourth.
fn tangle(gpa: Allocator, nodes: u32, chords: u32, currents: enum { none, taken, looped, linear, controlled, lined }) !Circuit {
    const taken = currents == .taken or currents == .linear;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = nodes + 4, .name_bytes = 8 * nodes, .voltage_sources = 3, .waveform_values = 7, .resistors = nodes + 1, .capacitors = nodes * (1 + chords) + 1, .batches = 3 });
    errdefer b.deinit();
    const ids = try gpa.alloc(core.circuit.NodeId, nodes);
    defer gpa.free(ids);
    const in = b.node("in");
    b.voltageWaveform(in, core.circuit.ground, .{ .pulse = .{ .low = 0, .high = 1, .delay = 5e-12, .rise = 5e-12, .fall = 5e-12, .width = 1, .period = 2 } });
    var name: [8]u8 = undefined;
    for (ids, 0..) |*id, index| id.* = b.node(std.fmt.bufPrint(&name, "n{d}", .{index}) catch unreachable);
    var prng: std.Random.DefaultPrng = .init(0x7a9);
    const fed = if (taken) b.node("fed") else in;
    if (taken) b.voltageSource(in, fed, 0);
    if (taken or currents == .looped) b.voltageSource(ids[7], ids[90], 0);
    if (currents == .looped) b.voltageSource(ids[7], ids[90], 0);
    if (taken) (try device.card(&b, .lrs, .{}, 1)).instance(&b, .{ ids[20], ids[200] }, .{ .l = 1e-9, .rs = 0.5 });
    if (currents == .lined) {
        const lines = try device.card(&b, .line, .{}, 3);
        lines.instance(&b, .{ ids[40], ids[60], ids[300], ids[60] }, .{ .seconds = 4e-12 });
        for ([2]core.circuit.NodeId{ ids[20], in }, [2]core.circuit.NodeId{ ids[200], ids[30] }) |near, far| lines.instance(&b, .{ near, core.circuit.ground, far, core.circuit.ground }, .{ .seconds = 4e-12 });
    }
    for (ids, 0..) |id, index| {
        b.resistor(if (index == 0) fed else ids[index - 1], id, 100);
        b.capacitor(id, core.circuit.ground, 1e-15);
        for (0..chords) |_| {
            const other = prng.random().uintLessThan(u32, nodes);
            if (other != index) b.capacitor(id, ids[other], 0.2e-15);
        }
    }
    if (currents == .controlled) {
        const gain = [_]device.Parameter{.{ .name = "gain", .value = 2 }};
        const twice = b.node("twice");
        const hung = b.node("hung");
        inline for (.{ .vcvs, .cccs }, .{ [_]core.circuit.NodeId{ twice, core.circuit.ground, ids[50], core.circuit.ground }, [_]core.circuit.NodeId{ ids[130], core.circuit.ground, ids[60], hung } }) |kind, ends| {
            const card = try device.prepare(gpa, kind, &gain, &.{});
            defer gpa.free(card);
            try (try device.productionCard(&b, kind, card, 1)).instance(&b, &ends, &.{});
        }
        b.resistor(twice, ids[120], 100);
        b.capacitor(hung, core.circuit.ground, 1e-15);
    }
    if (currents == .linear) return b.finish();
    const m = try device.card(&b, .sql, .{ .vth = 0.4, .lambda = 0.05 }, 1);
    m.instance(&b, .{ ids[nodes / 2], ids[0], core.circuit.ground }, .{ .k = 1e-4 });
    return b.finish();
}

test "a transient behind a held factor takes the exact one's steps to its answers" {
    // Oracle: the same run with sparse LU pinned: steps, rejections and iterations equal,
    // answers within 1e-5 of each column's greatest, a hundredth of Newton's `reltol`. BSIM4 on
    // ideal rails, the same with a drain and a source node inside every transistor, BSIM4 on two resistive meshes with coupled wires, and a ring of square-law
    // devices, whose only charges are its wires'. A held factor serves many iterations, or the run was not one.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var chain = try circuits.cmosChain(testing.allocator, .bsim4va, .{ .stages = 12, .segments = 2, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer chain.deinit();
    const inside = [_]device.Parameter{ .{ .name = "rdsmod", .value = 1 }, .{ .name = "rsh", .value = 5 }, .{ .name = "nrd", .value = 1 }, .{ .name = "nrs", .value = 1 } };
    var resistive = try circuits.cmosChain(testing.allocator, .bsim4va, .{ .stages = 12, .segments = 2, .pulse = true, .n = &(cards.bsim4_nch.parameters[0..].* ++ inside), .p = &(cards.bsim4_pch.parameters[0..].* ++ inside) });
    defer resistive.deinit();
    try testing.expect(resistive.unknown_count == chain.unknown_count + 2 * 24);
    var grid = try circuits.cmosGrid(testing.allocator, .bsim4va, .{ .rows = 4, .stages = 4, .segments = 2, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer grid.deinit();
    var ring = try circuits.ring(testing.allocator, .{ .stages = 7, .segments = 2 });
    defer ring.deinit();
    const start = try circuits.kicked(testing.allocator, .{ .stages = 7, .segments = 2 }, 0.1);
    defer testing.allocator.free(start);
    const Case = struct { circuit: *const Circuit, params: tran.Params, factors_max: u64 };
    for ([_]Case{
        .{ .circuit = &chain, .params = .{ .end = 1.2e-9, .print_step = 10e-12 }, .factors_max = 30 },
        .{ .circuit = &resistive, .params = .{ .end = 1.2e-9, .print_step = 10e-12 }, .factors_max = 30 },
        .{ .circuit = &grid, .params = .{ .end = 1.2e-9, .print_step = 10e-12 }, .factors_max = 30 },
        .{ .circuit = &chain, .params = .{ .end = 1.2e-9, .print_step = 10e-12, .method = .gear2 }, .factors_max = 60 },
        .{ .circuit = &ring, .params = .{ .end = 5e-9, .print_step = 50e-12, .start = .{ .initial = start } }, .factors_max = 60 },
    }) |case| {
        const did = try expectSame(arena.allocator(), case.circuit, case.params, .{}, 1e-5, 0);
        try testing.expect(did.solves > 100);
        try testing.expect(did.held_factors >= 1);
        try testing.expect(did.held_factors + did.own_factors <= case.factors_max);
        try testing.expectEqual(@as(u64, 0), did.chosen_exact);
    }
}

test "a window of steps behind held factors publishes the same on one worker and on three" {
    // Oracle: the run on one worker, bit for bit, and the exact factor's window, step for
    // step. Every lane of the window learns from its own solves, whoever runs it.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var chain = try circuits.cmosChain(testing.allocator, .bsim4va, .{ .stages = 7, .segments = 2, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer chain.deinit();
    const params: tran.Params = .{ .end = 1.2e-9, .print_step = 20e-12, .published = .updated };
    _ = try expectSame(arena.allocator(), &chain, params, .{ .window = 4 }, 1e-5, 0);
    const parameters: run.Parameters = .{ .op = &.{.{}}, .tran = &.{params} };
    const pins: plan.Overrides = .{ .window = 4, .linear = .held_factor };
    const one = try solve(arena.allocator(), &chain, &one_tran, parameters, pins, .{}, 1);
    const three = try solve(arena.allocator(), &chain, &one_tran, parameters, pins, .{}, 3);
    try testing.expectEqual(@as(u32, 4), one.plans[0].?.where.window);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(one.results[0].data), std.mem.sliceAsBytes(three.results[0].data));
}

test "each lane of a supply sweep behind held factors has the bytes of its run alone" {
    // Oracle: each supply's transient alone at width 1 on one worker, bit for bit, with its
    // step record. A lane goes on being factored while others iterate; what it learns must
    // not say how long they did.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var chain = try circuits.cmosChain(testing.allocator, .bsim4va, .{ .stages = 6, .segments = 2, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer chain.deinit();
    const supplies = [_]f64{ 1.2, 1.0, 0.8, 0.4, 1.3 };
    var queries: [supplies.len]core.Query = undefined;
    var points: [supplies.len]op.Params = undefined;
    var transients: [supplies.len]tran.Params = undefined;
    var alone: [supplies.len]run.Report = undefined;
    for (supplies, &queries, &points, &transients, &alone, 0..) |volts, *query, *point, *transient, *report, row| {
        query.* = .{ .analysis = run.tagOf("tran"), .params = @intCast(row) };
        point.* = .{ .source = .from(0), .volts = volts };
        transient.* = .{ .end = 0.6e-9, .print_step = 10e-12, .source = .from(0), .volts = volts };
        report.* = try solve(arena.allocator(), &chain, &one_tran, .{ .op = &.{point.*}, .tran = &.{transient.*} }, .{ .linear = .held_factor, .lane_width = .w1 }, .{}, 1);
        transient.start = .{ .operating_point = @intCast(row) };
    }
    for ([_]u32{ 1, 3 }) |workers| for ([_]exec.Width{ .w2, .w8 }) |width| {
        const batch = try solve(arena.allocator(), &chain, &queries, .{ .op = &points, .tran = &transients }, .{ .linear = .held_factor, .lane_width = width }, .{}, workers);
        for (alone, batch.results, batch.steps, batch.statuses, batch.plans) |one, result, steps, status, placed| {
            try testing.expectEqual(.complete, status);
            try testing.expectEqual(plan.Linear.held_factor, placed.?.what.linear);
            try testing.expectEqualSlices(u8, std.mem.asBytes(&one.steps[0]), std.mem.asBytes(&steps));
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(one.results[0].data), std.mem.sliceAsBytes(result.data));
        }
    };
}

test "a coil and two ammeters leave a circuit its held factor, and two sources across one pair of nodes are named" {
    // Oracle: the same run with sparse LU pinned, every current's column included, as in the first
    // test; and by hand: the second of three sources' currents, or the third, which close a loop, is
    // the unknown the report names, since no solver takes either out. The circuit is all but
    // linear, so an exact step ends with its second iteration; behind the held factor the ammeters'
    // currents, tested on a picoampere, may ask for a third now and then.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try tangle(testing.allocator, 400, 3, .taken);
    defer circuit.deinit();
    const params: tran.Params = .{ .end = 40e-12, .print_step = 2e-12 };
    const did = try expectSame(arena.allocator(), &circuit, params, .{}, 1e-5, 4);
    try testing.expectEqual(@as(u64, 0), did.fallbacks + did.chosen_exact);
    const parameters: run.Parameters = .{ .op = &.{.{}}, .tran = &.{params} };
    const chosen = try solve(arena.allocator(), &circuit, &one_tran, parameters, .{}, .{}, 1);
    try testing.expectEqual(plan.Linear.held_factor, chosen.plans[0].?.what.linear);
    try testing.expectEqual(null, chosen.held_refused);
    var looped = try tangle(testing.allocator, 400, 3, .looped);
    defer looped.deinit();
    const refused = try solve(arena.allocator(), &looped, &one_tran, parameters, .{}, .{}, 1);
    try testing.expect(refused.statuses[0] != .complete);
    const first = looped.voltage_sources.first_branch.index();
    try testing.expect(refused.held_refused.?.index() == first + 1 or refused.held_refused.?.index() == first + 2);
    var buffer: [64]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try run.writeCurrent(&writer, &looped, .from(first + 2));
    try testing.expectEqualStrings("i(v2) source n7 n90", writer.buffered());
    writer = .fixed(&buffer);
    try run.writeCurrent(&writer, &circuit, .from(circuit.unknown_count - 1));
    try testing.expectEqualStrings("i(batch0.0.0) lrs n20 n200", writer.buffered());
}

test "lines without loss leave a circuit its held factor, one straight at a source and one with a node at both ends" {
    // Oracle: the same run with sparse LU pinned, as in the first test. In time an end's equation reads its own volts and current alone.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try tangle(testing.allocator, 400, 3, .lined);
    defer circuit.deinit();
    const did = try expectSame(arena.allocator(), &circuit, .{ .end = 40e-12, .print_step = 2e-12 }, .{}, 1e-5, 4);
    try testing.expect(did.solves > 20);
    try testing.expectEqual(@as(u64, 0), did.fallbacks + did.chosen_exact);
}

test "a voltage and a current that others control leave a circuit its held factor" {
    // Oracle: the exact runs, as above, and the planner's own choice of the held factor, which such a source refused to the whole circuit.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try tangle(testing.allocator, 400, 3, .controlled);
    defer circuit.deinit();
    const params: tran.Params = .{ .end = 40e-12, .print_step = 2e-12 };
    const did = try expectSame(arena.allocator(), &circuit, params, .{}, 1e-5, 4);
    try testing.expectEqual(@as(u64, 0), did.fallbacks + did.chosen_exact);
    const chosen = try solve(arena.allocator(), &circuit, &one_tran, .{ .op = &.{.{}}, .tran = &.{params} }, .{}, .{}, 1);
    try testing.expectEqual(plan.Linear.held_factor, chosen.plans[0].?.what.linear);
    try testing.expectEqual(null, chosen.held_refused);
}

test "a linear circuit behind a held factor is solved once a step, to the exact factor's answers" {
    // Oracle: its counts, one solve for each step tried and none to test a factor, since the held solve tests each of its
    // answers on the matrix; and the same run with sparse LU pinned, steps equal, answers within 1e-5 of each column's greatest.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try tangle(testing.allocator, 300, 4, .linear);
    defer circuit.deinit();
    const parameters: run.Parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 0.4e-9, .print_step = 4e-12 }} };
    const got = try solve(arena.allocator(), &circuit, &one_tran, parameters, .{ .linear = .held_factor }, .{}, 1);
    const want = try solve(arena.allocator(), &circuit, &one_tran, parameters, .{ .linear = .sparse_lu }, .{}, 1);
    const steps = got.steps[0];
    try testing.expect(steps.accepted > 50 and steps.restamps > 5);
    try testing.expectEqual(steps.accepted + steps.rejected, steps.iterations);
    try testing.expectEqual(@as(u64, steps.iterations), got.krylov[0].solves);
    try testing.expectEqual(want.steps[0].accepted, steps.accepted);
    const stride = want.results[0].varnames.len;
    for (0..stride) |column| {
        var greatest: f64 = 0;
        for (0..want.results[0].npoints) |point| greatest = @max(greatest, @abs(want.results[0].data[point * stride + column]));
        for (0..want.results[0].npoints) |point| try testing.expectApproxEqAbs(want.results[0].data[point * stride + column], got.results[0].data[point * stride + column], 1e-5 * greatest + 1e-9);
    }
}

test "a linear circuit with a coil leaves given volts behind a held factor as behind the exact one" {
    // Oracle: the same run with sparse LU pinned: its steps, and answers within 1e-5 of each column's greatest. The first step from given volts has to
    // balance as well (DECISIONS C12), which the shortcut of one solve a step judged by the volts it left: from any but zero no step was ever accepted.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try tangle(testing.allocator, 300, 4, .linear);
    defer circuit.deinit();
    const start = try arena.allocator().alloc(f64, circuit.unknown_count);
    @memset(start, 0);
    start[150] = 0.5;
    const parameters: run.Parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 0.4e-9, .print_step = 4e-12, .start = .{ .initial = start } }} };
    const want = try solve(arena.allocator(), &circuit, &one_tran, parameters, .{ .linear = .sparse_lu }, .{}, 1);
    try testing.expectEqual(.complete, want.statuses[0]);
    const stride = want.results[0].varnames.len;
    // Pinned, and as the planner chooses for a deck that asks for nothing.
    for ([_]plan.Overrides{ .{ .linear = .held_factor }, .{} }) |pins| {
        const got = try solve(arena.allocator(), &circuit, &one_tran, parameters, pins, .{}, 1);
        try testing.expectEqual(plan.Linear.held_factor, got.plans[0].?.what.linear);
        try testing.expectEqual(.complete, got.statuses[0]);
        // One solve more than steps, in the first; every later step is solved once.
        try testing.expectEqual(got.steps[0].accepted + got.steps[0].rejected + 1, got.steps[0].iterations);
        try testing.expectEqual(want.steps[0].accepted, got.steps[0].accepted);
        for (0..stride) |column| {
            var greatest: f64 = 0;
            for (0..want.results[0].npoints) |point| greatest = @max(greatest, @abs(want.results[0].data[point * stride + column]));
            for (0..want.results[0].npoints) |point| try testing.expectApproxEqAbs(want.results[0].data[point * stride + column], got.results[0].data[point * stride + column], 1e-5 * greatest + 1e-9);
        }
    }
}

test "the planner holds a thick matrix's factor unasked, a pin undoes it, and a report replays" {
    // Oracle: `plan.holding`'s prices: 400 nodes with 3 random couplings each fill in to a
    // factor of over a million pairs, 250 us and more an iteration against some 70 for the held one;
    // a chain of 12 stages has a thin factor and keeps it. The same bytes on three workers,
    // and with the reported choices as pins.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var thick = try tangle(testing.allocator, 400, 3, .none);
    defer thick.deinit();
    const parameters: run.Parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 40e-12, .print_step = 2e-12 }} };
    const chosen = try solve(arena.allocator(), &thick, &one_tran, parameters, .{}, .{}, 1);
    try testing.expectEqual(.complete, chosen.statuses[0]);
    try testing.expectEqual(plan.Linear.held_factor, chosen.plans[0].?.what.linear);
    try testing.expectEqual(plan.Reason.registered, chosen.plans[0].?.reasonOf(.linear));
    try testing.expect(chosen.krylov[0].held_factors >= 1);
    for ([_]plan.Overrides{ .{}, .{ .linear = .held_factor } }) |pins| {
        const again = try solve(arena.allocator(), &thick, &one_tran, parameters, pins, .{}, 3);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(chosen.results[0].data), std.mem.sliceAsBytes(again.results[0].data));
    }
    const undone = try solve(arena.allocator(), &thick, &one_tran, parameters, .{ .linear = .sparse_lu }, .{}, 1);
    try testing.expectEqual(plan.Linear.sparse_lu, undone.plans[0].?.what.linear);
    var chain = try circuits.cmosChain(testing.allocator, .bsim4va, .{ .stages = 12, .segments = 2, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer chain.deinit();
    const thin = try solve(arena.allocator(), &chain, &one_tran, parameters, .{}, .{}, 1);
    try testing.expectEqual(plan.Linear.sparse_lu, thin.plans[0].?.what.linear);
}

test "a held factor pinned where there is none is refused by name, and reaches a transient alone" {
    // Oracle: the rules by hand. The reference contract holds exact choices only, so nothing
    // is built for the pin; a session that reads the whole matrix has every source's branch
    // in it, and those are taken out before a held solve as an ammeter's is. The operating point of
    // the same session keeps the exact factor, whatever the pin.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var chain = try circuits.cmosChain(testing.allocator, .bsim4va, .{ .stages = 4, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer chain.deinit();
    const parameters: run.Parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 0.3e-9, .print_step = 10e-12 }}, .ac = &.{.{ .source = .from(1), .sweep = .{ .points = 2, .start = 1e6, .stop = 1e8 } }} };
    const both = [_]core.Query{ .{ .analysis = run.tagOf("op"), .params = 0 }, .{ .analysis = run.tagOf("tran"), .params = 0 } };
    const pins: plan.Overrides = .{ .linear = .held_factor };
    const taken = try solve(arena.allocator(), &chain, &both, parameters, pins, .{}, 1);
    try testing.expectEqual(plan.Linear.sparse_lu, taken.plans[0].?.what.linear);
    try testing.expectEqual(plan.Linear.held_factor, taken.plans[1].?.what.linear);
    const forbidden = try solve(arena.allocator(), &chain, &both, parameters, pins, .reference, 1);
    try testing.expectEqual(run.Refusal{ .pin = .{ .field = .linear, .cause = error.PinForbidden } }, forbidden.refusals[1].?);
    const beside_ac = [_]core.Query{ .{ .analysis = run.tagOf("ac"), .params = 0 }, .{ .analysis = run.tagOf("tran"), .params = 0 } };
    const whole = try solve(arena.allocator(), &chain, &beside_ac, parameters, pins, .{}, 1);
    try testing.expectEqual(null, whole.refusals[0]);
    try testing.expectEqual(plan.Linear.held_factor, whole.plans[1].?.what.linear);
    const alone = taken.results[1].data;
    for (whole.results[1].data, alone) |value, want| try testing.expectApproxEqAbs(want, value, 1e-5 * 1.2);
}
