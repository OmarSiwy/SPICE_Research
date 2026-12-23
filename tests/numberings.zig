//! Suite: the sparse factor under other numberings of the unknowns, as
//! other node declaration orders give them. A circuit's Newton system in;
//! the same system renumbered at random out, whose symbolic step must cost
//! what the first one's does and whose solution must be the same one,
//! relabelled. A supply mesh with cells (thick) and a chain through RC
//! wires (thin), the comparison's `op_mesh_1k` and `tran_post_200` in
//! structure, the mesh smaller.
//! Cites: research round 5, `check/REPORT.md` sections 1 and 2 (a mesh's
//! factor cost moved 28x with the order its nodes were declared in, and a
//! prototype of the lane factor answered wrongly on 5 of 9 shuffled
//! numberings); docs/DECISIONS.md SO1.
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
const analyses = @import("analyses");
const technique = @import("techniques").Module(.charge_flux_mna);
const circuits = @import("circuits");
const cards = @import("bench_cards");
const Circuit = core.circuit.Circuit;
const Pattern = core.pattern.Pattern;
const sparse_lu = solver.linear.sparse_lu;
const direct = solver.linear.direct;
const laneIndex = core.lanes.laneIndex;

/// Random numberings each circuit is tried under, beside its own.
const numbering_count = 100;
/// The most a numbering may cost over another, in multiply-add pairs.
const cost_ratio_max = 1.3;

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// One Newton system: its pattern, its slot values and its right-hand side.
const System = struct {
    pattern: Pattern,
    values: []const f64,
    rhs: []const f64,
};

// ---- private ----

/// `outer` with unknown `u` called `number[u]`, from `arena`.
fn renumbered(arena: Allocator, outer: System, number: []const u32) !System {
    const n = outer.pattern.unknownCount();
    const slots = outer.pattern.slotCount();
    const rows = try arena.alloc(core.UnknownId, slots);
    const columns = try arena.alloc(core.UnknownId, slots);
    for (0..n) |column| for (outer.pattern.column_starts[column]..outer.pattern.column_starts[column + 1]) |slot| {
        rows[slot] = .from(number[outer.pattern.row_of[slot].index()]);
        columns[slot] = .from(number[column]);
    };
    // One contribution a slot, so a contribution's cell is its slot.
    const built = try core.pattern.build(arena, n, rows, columns);
    const values = try arena.alloc(f64, slots);
    for (built.slot_map.cell_of, outer.values) |cell, value| values[cell.index()] = value;
    const rhs = try arena.alloc(f64, n);
    for (outer.rhs, number) |value, to| rhs[to] = value;
    return .{ .pattern = built.pattern, .values = values, .rhs = rhs };
}

/// The Newton system of `circuit` 50 mV about its operating point (an
/// iterate on the way there, so transistors are on, off and in between), in
/// a transient step of weight `weight` (zero for an operating point), from
/// `arena`.
fn newtonSystem(arena: Allocator, circuit: *const Circuit, random: std.Random, weight: f64) !System {
    var pool: exec.Pool = try .init(arena, testing.io, 1);
    defer pool.deinit(arena);
    var ledger: probe.Ledger = try .init(arena, 1, 2);
    const point = try run.run(testing.allocator, arena, testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = &.{.{ .analysis = run.tagOf("op"), .params = 0 }},
        .parameters = .{ .op = &.{.{}} },
        .accuracy = .{},
        .machine = &machine,
    });
    try testing.expectEqual(.complete, point.statuses[0]);
    const site: assembly.Site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) };
    const layout: assembly.Layout = try .init(arena, circuit);
    const system = try technique.unknowns(arena, circuit, layout);
    const n: usize = system.unknown_count;
    var stage: assembly.Stage = try .init(arena, circuit, layout, 1, .none);
    var planes: technique.Planes = try .init(arena, &system, 1);
    const x = try arena.alloc(f64, n + 1);
    @memcpy(x[0..n], point.results[0].data[0..n]);
    x[n] = 0;
    for (x[0..circuit.nodeCount()]) |*volts| volts.* += 0.1 * (random.float(f64) - 0.5);
    assembly.seedLimits(circuit, layout, &stage, x, &pool);
    assembly.linearize(.step_size, circuit, layout, &stage, x, &pool, .w1, site);
    technique.stampLinear(&system, circuit, stage, &planes, circuit.voltage_sources.volts, &pool, .w1, site);
    assembly.linearize(.iteration, circuit, layout, &stage, x, &pool, .w1, site);
    const jacobian_step = try arena.alloc(f64, planes.jacobian.len);
    technique.stampCompanion(&system, &planes, &.{weight}, jacobian_step, &pool, .w1);
    const history = try arena.alloc(f64, n);
    @memset(history, 0);
    technique.assembleTransient(&system, stage, &planes, x[0..n], .{ .weights = &.{weight}, .jacobian_step = jacobian_step, .history = history }, &pool, .w1, site);
    const rhs = try arena.alloc(f64, n);
    for (rhs, planes.residual[0..n]) |*value, residual| value.* = -residual;
    return .{ .pattern = system.conductance.pattern, .values = planes.jacobian, .rhs = rhs };
}

/// Factors and solves `system` twice (the first factor may move pivots, the
/// second replays them) in the order the symbolic step chose, into `x`;
/// returns the symbolic step's pairs.
fn solved(gpa: Allocator, system: System, x: []f64) !u64 {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var symbolic: sparse_lu.Symbolic = try .init(gpa, system.pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    var numeric: sparse_lu.Numeric = try .init(gpa, 1);
    defer numeric.deinit(gpa);
    for (0..2) |_| _ = try sparse_lu.factor(&symbolic, &numeric, system.values, .of(.{}), gpa, &pool, .w1);
    try testing.expect(!numeric.singular[0]);
    @memcpy(x, system.rhs);
    sparse_lu.solve(&numeric, x, &pool, .w1);
    return symbolic.counts.pairs;
}

/// Solves `system` through the lane factor's own order and groups into `x`;
/// returns its operations.
fn solvedInLanes(gpa: Allocator, system: System, x: []f64) !u64 {
    var plan_made: sparse_lu.row_lanes.Plan(sparse_lu.row_lanes.host_width) = try .init(gpa, system.pattern);
    defer plan_made.deinit(gpa);
    var numeric: sparse_lu.row_lanes.Numeric(sparse_lu.row_lanes.host_width) = try .init(gpa, &plan_made);
    defer numeric.deinit(gpa);
    const accuracy: core.Accuracy = .{};
    try testing.expect(numeric.factor(&plan_made, system.values, accuracy.pivtol));
    @memcpy(x, system.rhs);
    numeric.solve(&plan_made, x);
    return plan_made.counts.operations;
}

/// Fails unless `x` satisfies `system` row by row to a thousandth of
/// ngspice's own bound (`reltol` of the row's terms plus `abstol`): the
/// residual recomputed from the slots, with no factor in it. It holds
/// however ill the system is conditioned.
fn expectSatisfied(system: System, x: []const f64, scratch: []f64) !void {
    const n = x.len;
    const residual = scratch[0..n];
    const terms = scratch[n .. 2 * n];
    for (residual, terms, system.rhs) |*left, *sum, b| {
        left.* = b;
        sum.* = @abs(b);
    }
    for (0..n) |column| for (system.pattern.column_starts[column]..system.pattern.column_starts[column + 1]) |slot| {
        const row = system.pattern.row_of[slot].index();
        residual[row] -= system.values[slot] * x[column];
        terms[row] += @abs(system.values[slot] * x[column]);
    };
    const accuracy: core.Accuracy = .{};
    for (residual, terms, 0..) |left, sum, row| {
        if (@abs(left) <= 1e-3 * (accuracy.reltol * sum + accuracy.abstol)) continue;
        std.debug.print("row {d}: residual {e} of terms {e}\n", .{ row, left, sum });
        return error.WrongAnswer;
    }
}

/// Fails unless `circuit`'s system, solved by `solve`, at step weight `weight` costs the same
/// within `cost_ratio_max` under every numbering, every solution satisfies
/// it, and, where the step's charges keep it well conditioned (`weight`
/// not zero), every solution is the first within ngspice's own bound
/// (`reltol` relative plus `vntol` on a voltage, `abstol` on a current).
fn expectNumberingFree(gpa: Allocator, circuit: *const Circuit, weight: f64, seed: u64, solve: *const fn (Allocator, System, []f64) anyerror!u64) !void {
    var prng: std.Random.DefaultPrng = .init(seed);
    const random = prng.random();
    var kept: std.heap.ArenaAllocator = .init(gpa);
    defer kept.deinit();
    const own = try newtonSystem(kept.allocator(), circuit, random, weight);
    const n = own.pattern.unknownCount();
    const number = try kept.allocator().alloc(u32, n);
    const expected = try kept.allocator().alloc(f64, n);
    const x = try kept.allocator().alloc(f64, n);
    const scratch = try kept.allocator().alloc(f64, 2 * n);
    var least = try solve(gpa, own, expected);
    var most = least;
    try expectSatisfied(own, expected, scratch);
    for (number, 0..) |*to, from| to.* = @intCast(from);
    const accuracy: core.Accuracy = .{};
    for (0..numbering_count) |_| {
        random.shuffle(u32, number);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const system = try renumbered(arena.allocator(), own, number);
        const pairs = try solve(gpa, system, x);
        least = @min(least, pairs);
        most = @max(most, pairs);
        try expectSatisfied(system, x, scratch);
        if (weight != 0) for (expected, number, 0..) |want, to, unknown| {
            const floor = if (unknown < circuit.nodeCount()) accuracy.vntol else accuracy.abstol;
            if (@abs(x[to] - want) <= accuracy.reltol * @max(@abs(x[to]), @abs(want)) + floor) continue;
            std.debug.print("unknown {d}: {e} against {e}\n", .{ unknown, x[to], want });
            return error.AnswerMoved;
        };
    }
    if (@as(f64, @floatFromInt(most)) <= cost_ratio_max * @as(f64, @floatFromInt(least))) return;
    std.debug.print("from {d} to {d} pairs over {d} numberings\n", .{ least, most, numbering_count });
    return error.CostMoved;
}

/// A transient and a warm DC sweep of `circuit` through the spine under
/// `overrides`, on `workers` workers.
fn stepped(arena: Allocator, circuit: *const Circuit, workers: u32, overrides: plan.Overrides) !run.Report {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, 3);
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = &.{ .{ .analysis = run.tagOf("tran"), .params = 0 }, .{ .analysis = run.tagOf("dc"), .params = 0 } },
        .parameters = .{
            .op = &.{.{}},
            .tran = &.{.{ .end = 1e-10, .print_step = 1e-12 }},
            .dc = &.{.{ .swept = .{ .source = .from(0) }, .start = 1.0, .stop = 1.2, .step = 0.2 / 32.0 }},
        },
        .accuracy = .{},
        .machine = &machine,
        .overrides = overrides,
    });
}

/// A transient of `circuit` at each of `supplies`, volts on its first
/// source, each from its own operating point, through the spine.
fn supplied(arena: Allocator, circuit: *const Circuit, workers: u32, width: exec.Width, supplies: []const f64) !run.Report {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    const count: u32 = @intCast(supplies.len);
    var ledger: probe.Ledger = try .init(gpa, workers, 2 * count);
    defer ledger.deinit(gpa);
    const queries = try arena.alloc(core.Query, count);
    const points = try arena.alloc(analyses.Module(.op).Params, count);
    const transients = try arena.alloc(analyses.Module(.tran).Params, count);
    for (queries, points, transients, supplies, 0..) |*query, *point, *transient, volts, row| {
        query.* = .{ .analysis = run.tagOf("tran"), .params = @intCast(row) };
        point.* = .{ .source = .from(0), .volts = volts };
        transient.* = .{ .end = 1e-10, .print_step = 1e-12, .start = .{ .operating_point = @intCast(row) }, .source = .from(0), .volts = volts };
    }
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = queries,
        .parameters = .{ .op = points, .tran = transients },
        .accuracy = .{},
        .machine = &machine,
        .overrides = .{ .lane_width = width },
    });
}

test "a supply mesh with cells costs the same and answers the same under 100 numberings of its unknowns" {
    // Oracle: renumbering is a similarity: the solution is the first one's, relabelled,
    // and the cost of a good order does not know the labels. An operating point's system,
    // whose nodes may hang on two transistors that are nearly off, is held to its residual; a 1 ns step's to its solution too.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosGrid(gpa, .bsim4va, .{ .rows = 12, .stages = 12, .segments = 4, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    for ([_]f64{ 0, 1e9 }) |weight| try expectNumberingFree(gpa, &circuit, weight, 0x5ee1, solved);
}

test "a chain through RC wires in a transient step costs the same and answers the same under 100 numberings of its unknowns" {
    // Oracle: as above, on the thin structure and with the charges' weight of a 1 ps step.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 100, .segments = 10, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    try expectNumberingFree(gpa, &circuit, 2e12, 0x7a41, solved);
}

test "thin circuits in lanes cost the same and answer the same under 100 numberings of their unknowns" {
    // Oracle: as above, through the lane factor (`sparse_lu.row_lanes`), whose rows are
    // laid out by level and shape: a level rule that misses a row reads it before it is
    // solved, and the residual shows it. The chain through RC wires in a 1 ps step, and
    // the bare chain at its operating point, 54 unknowns, where groups are short.
    const gpa = testing.allocator;
    var wired = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 100, .segments = 10, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer wired.deinit();
    try expectNumberingFree(gpa, &wired, 2e12, 0x7a41, solvedInLanes);
    var bare = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 50, .segments = 0, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer bare.deinit();
    for ([_]f64{ 0, 2e12 }) |weight| try expectNumberingFree(gpa, &bare, weight, 0x54, solvedInLanes);
}

test "a thin circuit's transient and warm sweep run in lanes, with the answers of the general factor and the bytes of one worker" {
    // Oracle: the same session with minimum degree pinned, which is the reference factor:
    // the same Newton iterations and accepted steps, every value within ngspice's bound
    // (both runs' matrices are the same to rounding, and Newton accepts by that bound). One
    // worker's bytes for two workers (decision O-WW).
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 50, .segments = 0, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const laned = try stepped(arena.allocator(), &circuit, 1, .{});
    const general = try stepped(arena.allocator(), &circuit, 1, .{ .ordering = .minimum_degree });
    const pair = try stepped(arena.allocator(), &circuit, 2, .{});
    const accuracy: core.Accuracy = .{};
    for (0..2) |query| {
        try testing.expectEqual(.complete, laned.statuses[query]);
        try testing.expectEqual(plan.Ordering.independent_sets, laned.plans[query].?.where.ordering);
        try testing.expectEqual(plan.Reason.rows_alike, laned.plans[query].?.reasonOf(.ordering));
        try testing.expectEqual(plan.Ordering.minimum_degree, general.plans[query].?.where.ordering);
        try testing.expectEqual(general.iterations[query], laned.iterations[query]);
        inline for (.{ "accepted", "rejected", "iterations" }) |count| try testing.expectEqual(@field(general.steps[query], count), @field(laned.steps[query], count));
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(laned.results[query].data), std.mem.sliceAsBytes(pair.results[query].data));
        for (laned.results[query].data, general.results[query].data) |got, want| {
            try testing.expect(@abs(got - want) <= accuracy.reltol * @abs(want) + accuracy.vntol);
        }
    }
}

test "a lane of a batch on the matrix of RC wires has the bits of its run alone, a refused lane too" {
    // Oracle: each lane factored and solved as a batch of one, through the same calls, bit
    // for bit, over two rounds, since a refused lane keeps its general factor's pivots.
    // Four and eleven points of a chain of 100 stages through 10-segment wires in a 1 ps
    // step, 1,094 unknowns, every slot moved by up to a tenth. Lane 2 has a wire node whose diagonal
    // entry is gone, found by trying nodes until the lane order refuses it: that lane alone
    // must take the general factor, and its solution must satisfy its rows.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 100, .segments = 10, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var prng: std.Random.DefaultPrng = .init(0xa10e);
    const random = prng.random();
    const system = try newtonSystem(arena, &circuit, random, 2e12);
    const n = system.pattern.unknownCount();
    const slots = system.pattern.slotCount();
    var symbolic: sparse_lu.Symbolic = try .init(gpa, system.pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    var laid: sparse_lu.row_lanes.Plan(sparse_lu.row_lanes.host_width) = try .init(gpa, system.pattern);
    defer laid.deinit(gpa);
    var order: sparse_lu.row_lanes.Order = try .init(gpa, system.pattern);
    defer order.deinit();
    // One lane alone takes the layout for its workers, a batch the whole plan.
    var shared: [2]sparse_lu.row_lanes.Plan(sparse_lu.row_lanes.host_width) = undefined;
    for (&shared, [_]u32{ 2, 3 }) |*one, units| one.* = try .of(gpa, &order, units);
    defer for (&shared) |*one| one.deinit(gpa);
    const member: direct.Symbolic = .{ .member = .{ .sparse_lu = .{ .symbolic = &symbolic, .lanes = .{ .whole = &laid, .shared = &shared } } } };
    const accuracy: core.Accuracy = .{};

    var trial: sparse_lu.row_lanes.Numeric(sparse_lu.row_lanes.host_width) = try .init(gpa, &laid);
    defer trial.deinit(gpa);
    const holed = try arena.dupe(f64, system.values);
    const gone = for (0..n) |column| {
        const slot = for (system.pattern.column_starts[column]..system.pattern.column_starts[column + 1]) |slot| {
            if (system.pattern.row_of[slot].index() == column) break slot;
        } else continue;
        holed[slot] = 0;
        if (!trial.factor(&laid, holed, accuracy.pivtol)) break slot;
        holed[slot] = system.values[slot];
    } else return error.NothingRefused;

    for ([_]u32{ 4, 11 }) |lane_count| for ([_]u32{ 1, 3 }) |workers| for (std.enums.values(exec.Width)) |width| {
        var pool: exec.Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        var many: direct.Numeric = try .init(gpa, member, lane_count);
        defer many.deinit(gpa);
        const alone = try arena.alloc(direct.Numeric, lane_count);
        for (alone) |*one| one.* = try .init(gpa, member, 1);
        defer for (alone) |*one| one.deinit(gpa);
        const values = try arena.alloc(f64, slots * lane_count);
        const rhs = try arena.alloc(f64, n * lane_count);
        const own = try arena.alloc(f64, slots);
        const x = try arena.alloc(f64, n);
        const scratch = try arena.alloc(f64, 2 * n);
        for (0..2) |_| {
            for (0..lane_count) |lane| {
                for (system.values, 0..) |value, slot| values[laneIndex(slot, lane, lane_count)] = value * (1 + 0.1 * random.float(f64));
                for (system.rhs, 0..) |value, row| rhs[laneIndex(row, lane, lane_count)] = value * (1 + random.float(f64));
            }
            values[laneIndex(gone, 2, lane_count)] = 0;
            const sides = try arena.dupe(f64, rhs);
            _ = try direct.factor(member, &many, .{ .jacobian = values, .jacobian_step = &.{} }, accuracy, gpa, &pool, width);
            try direct.solve(member, &many, rhs, gpa, &pool, width);
            for (alone, 0..) |*one, lane| {
                for (own, 0..) |*value, slot| value.* = values[laneIndex(slot, lane, lane_count)];
                for (x, 0..) |*value, row| value.* = sides[laneIndex(row, lane, lane_count)];
                const side = try arena.dupe(f64, x);
                _ = try direct.factor(member, one, .{ .jacobian = own, .jacobian_step = &.{} }, accuracy, gpa, &pool, .w1);
                try direct.solve(member, one, x, gpa, &pool, .w1);
                try testing.expectEqual(lane == 2, one.member.sparse_lu.lanes.?.refused[0]);
                try testing.expectEqual(lane == 2, many.member.sparse_lu.lanes.?.refused[lane]);
                try testing.expect(!many.singular()[lane] and !one.singular()[0]);
                try testing.expectEqual(@as(u64, @bitCast(one.growth()[0])), @as(u64, @bitCast(many.growth()[lane])));
                for (x, 0..) |want, row| try testing.expectEqual(@as(u64, @bitCast(want)), @as(u64, @bitCast(rhs[laneIndex(row, lane, lane_count)])));
                try expectSatisfied(.{ .pattern = system.pattern, .values = own, .rhs = side }, x, scratch);
            }
        }
    };
}

test "each lane of a supply sweep of a thin circuit's transient has the bytes of its run alone" {
    // Oracle: each supply's transient alone, one worker, width 1, bit for bit, with its
    // step record; the batch of four at widths 8 and 2, on one worker and on three. The
    // chain has 1,094 unknowns, far over the lane factor's floor (SO6), and both runs must
    // be on its order: the lane count chooses no order (SO7). tests/transient.zig holds
    // the same on a circuit under the floor. The start is the planner's own, the wave order,
    // whose point depends on its lane alone (ST11).
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 100, .segments = 10, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const supplies = [_]f64{ 1.2, 1.1, 0.9, 0.3 };
    var alone: [supplies.len]run.Report = undefined;
    for (&alone, supplies) |*report, volts| report.* = try supplied(arena, &circuit, 1, .w1, &.{volts});
    for ([_]u32{ 1, 3 }) |workers| for ([_]exec.Width{ .w8, .w2 }) |width| {
        const batch = try supplied(arena, &circuit, workers, width, &supplies);
        for (alone, batch.results, batch.steps, batch.statuses, batch.plans) |one, result, steps, status, placed| {
            try testing.expectEqual(.complete, status);
            try testing.expectEqual(.complete, one.statuses[0]);
            try testing.expectEqual(plan.Ordering.independent_sets, placed.?.where.ordering);
            try testing.expectEqual(plan.Ordering.independent_sets, one.plans[0].?.where.ordering);
            try testing.expectEqualSlices(u8, std.mem.asBytes(&one.steps[0]), std.mem.asBytes(&steps));
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(one.results[0].data), std.mem.sliceAsBytes(result.data));
        }
    };
}
