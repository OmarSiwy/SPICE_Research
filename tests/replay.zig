//! Suite: replay on a budget (`ce-budget`, `plan.Bypass.budget`). The
//! device stage: a kept model read at another point, and that nothing moves
//! its reference; the spine: a chain of BSIM4 inverters against the loop
//! that evaluates every transistor, its added error, its bytes over
//! workers, and what is refused by name.
//! Cites: docs/DECISIONS.md RB1 to RB4;
//! docs/research/verdicts/04a-steps-and-skipping.md, `ce-budget`.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const assembly = @import("assembly");
const plan = @import("plan");
const run = @import("run");
const budget = @import("solver").nonlinear.budget;
const circuits = @import("circuits");
const cards = @import("bench_cards");
const technique = @import("technique");
const laneIndex = core.lanes.laneIndex;
const tran = @import("analyses").Module(.tran);
const fixture = @import("fixtures/time_window.zig");
const Circuit = core.circuit.Circuit;

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// BSIM4 inverters behind a pulse train; at any time most of them rest.
const shape: circuits.CmosChain = .{ .stages = 12, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters };
const params: tran.Params = .{ .end = 1.2e-9, .print_step = 20e-12 };

// ---- private ----

/// `asked` on `circuit` through the spine under `pins`; the report lives in `arena`.
fn session(arena: Allocator, circuit: *const Circuit, asked: tran.Params, pins: plan.Overrides, workers: u32) !run.Report {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, 2);
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .tran = &.{asked} },
        .machine = &machine,
        .overrides = pins,
    });
}

/// A stage of `bench` that replays, on the bench's pool.
fn replayingStage(gpa: Allocator, bench: *fixture.Bench, circuit: *const Circuit) !assembly.Stage {
    var stage: assembly.Stage = try .init(gpa, circuit, bench.layout, 1, .budget);
    errdefer stage.deinit(gpa);
    try stage.replay(gpa, circuit, bench.layout, .of(.{}, params.end), 1);
    return stage;
}

fn linearize(bench: *fixture.Bench, circuit: *const Circuit, stage: *assembly.Stage, x: []const f64, width: exec.Width) void {
    assembly.linearize(.iteration, circuit, bench.layout, stage, x, &bench.pool, width, .{ .io = testing.io, .ledger = &bench.ledger, .worker = 0, .query = .from(0) });
}

/// Every plane entry between the rails, ground at zero.
fn somewhere(x: []f64, random: std.Random) void {
    for (x) |*value| value.* = 1.1 * random.float(f64);
    x[x.len - 1] = 0;
}

/// The residual `got` against `want`, of the rows' own terms: to a few roundings of the terms summed.
fn expectSameRows(system: *const technique.System, stage: assembly.Stage, weights: []const f64, want: []const f64, got: []const f64) !void {
    const lanes = weights.len;
    for (0..system.unknown_count) |row| for (0..lanes) |lane| {
        var size: f64 = 0;
        for ([2]@TypeOf(system.currents.iteration){ system.currents.iteration, system.charges.iteration }, [2]f64{ 1, weights[lane] }) |map, weight| {
            for (map.terms[map.segment_starts[row]..map.segment_starts[row + 1]]) |term| size += @abs(weight * stage.cells[laneIndex(term.cell, lane, lanes)]);
        }
        const at = laneIndex(row, lane, lanes);
        try testing.expectApproxEqAbs(want[at], got[at], 1e-14 * size);
    };
}

/// Every slot of the Newton matrix `planes` holds against the sum of its transistors' partials, term by term: to a
/// few roundings of the largest number summed.
fn expectPartialsSummed(bench: *fixture.Bench, stage: assembly.Stage, planes: technique.Planes, weights: []const f64) !void {
    const lanes = weights.len;
    const system = &bench.system;
    for (0..system.conductance.pattern.slotCount()) |slot| for (0..lanes) |lane| {
        var sum: f64 = planes.conductance_step[laneIndex(slot, lane, lanes)];
        var largest = @abs(sum);
        const segment = std.mem.findScalar(u32, system.jacobian.slots, @intCast(slot));
        if (segment) |at| for ([2]@TypeOf(system.jacobian.conductance){ system.jacobian.conductance, system.jacobian.capacitance }, [2]f64{ 1, weights[lane] }) |map, weight| {
            for (map.terms[map.segment_starts[at]..map.segment_starts[at + 1]]) |term| {
                const value = weight * stage.cells[laneIndex(term.cell, lane, lanes)];
                sum += if (term.negate) -value else value;
                largest = @max(largest, @abs(value));
            }
        };
        try testing.expectApproxEqAbs(sum, planes.jacobian[laneIndex(slot, lane, lanes)], 1e-14 * largest);
    };
}

/// Every number of `alone`, a plane of one lane, against lane `lane` of `among`, bit for bit.
fn expectLane(comptime T: type, alone: []const T, among: []const T, lane: usize) !void {
    const lanes = among.len / alone.len;
    for (alone, 0..) |want, at| {
        const got = among[laneIndex(at, lane, lanes)];
        try testing.expectEqualSlices(u8, std.mem.asBytes(&want), std.mem.asBytes(&got));
    }
}

test "a kept transistor's cells are its last evaluation's linear model at the iterate, and moving its charges leaves the model" {
    // Oracle: a stage without replay evaluated at the first point, its currents and charges
    // moved to the second along its partials by plain sums over the layout's own list of what
    // each output is; then the same call again after `moveCharges`, bit for bit.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    var bench: fixture.Bench = try .init(gpa, testing.io, &circuit);
    defer bench.deinit(gpa);
    var plain: assembly.Stage = try .init(gpa, &circuit, bench.layout, 1, .none);
    defer plain.deinit(gpa);
    const x = try gpa.alloc(f64, bench.layout.entry_count);
    defer gpa.free(x);
    const step = try gpa.alloc(f64, x.len);
    defer gpa.free(step);
    const first = try gpa.alloc(f64, plain.cells.len);
    defer gpa.free(first);
    var random_state: std.Random.DefaultPrng = .init(7);
    const random = random_state.random();
    for ([_]exec.Width{ .w1, .w4, .w8 }) |width| {
        var stage = try replayingStage(gpa, &bench, &circuit);
        defer stage.deinit(gpa);
        somewhere(x, random);
        for ([_]*assembly.Stage{ &plain, &stage }) |each| {
            assembly.seedLimits(&circuit, bench.layout, each, x, &bench.pool);
            linearize(&bench, &circuit, each, x, width);
        }
        try testing.expectEqual(2 * shape.stages, stage.kept.?.evaluations[0]);
        // Under `vntol`, where every kept model serves; the references move too.
        for (step) |*by| by.* = 0.9e-6 * (random.float(f64) - 0.5);
        step[step.len - 1] = 0;
        for (x, step) |*value, by| value.* += by;
        stage.kept.?.evaluations[0] = 0;
        linearize(&bench, &circuit, &stage, x, width);
        try testing.expectEqual(0, stage.kept.?.evaluations[0]);
        for (circuit.batches, bench.layout.offsets, bench.layout.staged) |batch, offsets, staged| {
            const count = batch.instance_count;
            const entries = bench.layout.entries[offsets.first_unknown..];
            for (staged.outputs, 0..) |output, at| for (0..count) |instance| {
                const cell = offsets.first_cell + at * count + instance;
                var expected = plain.cells[cell];
                for (staged.outputs, 0..) |partial, other| {
                    const along = (output.plane == .f and partial.plane == .g) or (output.plane == .q and partial.plane == .c);
                    if (!along or partial.row != output.row) continue;
                    // The source is BSIM4's third terminal, the reference of the others.
                    expected += plain.cells[offsets.first_cell + other * count + instance] * (step[entries[partial.column * count + instance]] - step[entries[2 * count + instance]]);
                }
                try testing.expectApproxEqAbs(expected, stage.cells[cell], 1e-12 * @abs(expected) + 1e-18);
            };
        }
        @memcpy(first, stage.cells);
        assembly.moveCharges(&circuit, bench.layout, &stage, step, &bench.pool, width);
        try testing.expect(!std.mem.eql(u8, std.mem.sliceAsBytes(first), std.mem.sliceAsBytes(stage.cells)));
        linearize(&bench, &circuit, &stage, x, width);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(first), std.mem.sliceAsBytes(stage.cells));
    }
}

test "only the transistors whose terminals left the budget are evaluated, limited against their last iterate" {
    // Oracle: a second stage that evaluates everything along the same iterates: its limited
    // points to the bit, its currents within the shift's rounding, its limited lanes; the
    // count is the transistors that touch the moved node.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    var bench: fixture.Bench = try .init(gpa, testing.io, &circuit);
    defer bench.deinit(gpa);
    var stage = try replayingStage(gpa, &bench, &circuit);
    defer stage.deinit(gpa);
    var plain: assembly.Stage = try .init(gpa, &circuit, bench.layout, 1, .none);
    defer plain.deinit(gpa);
    const x = try gpa.alloc(f64, bench.layout.entry_count);
    defer gpa.free(x);
    var random_state: std.Random.DefaultPrng = .init(9);
    somewhere(x, random_state.random());
    const both = [_]*assembly.Stage{ &plain, &stage };
    for (both) |each| assembly.seedLimits(&circuit, bench.layout, each, x, &bench.pool);
    for (both) |each| linearize(&bench, &circuit, each, x, .w4);
    const moved = bench.layout.entries[0];
    var touched: u64 = 0;
    for (circuit.batches, bench.layout.offsets) |batch, offsets| for (0..batch.instance_count) |instance| {
        touched += for (0..4) |unknown| {
            if (bench.layout.entries[offsets.first_unknown + unknown * batch.instance_count + instance] == moved) break 1;
        } else 0;
    };
    try testing.expect(touched > 0 and touched < 2 * shape.stages);
    x[moved] += 1;
    stage.kept.?.evaluations[0] = 0;
    for (both) |each| linearize(&bench, &circuit, each, x, .w4);
    try testing.expectEqual(touched, stage.kept.?.evaluations[0]);
    // The previous point of one that no limiter moved is the iterate, which no column holds for it.
    const kept = &stage.kept.?;
    var moved_ones: [2]u32 = .{ 0, 0 };
    for (circuit.batches, bench.layout.offsets, kept.first) |batch, offsets, first| for (0..batch.instance_count) |instance| {
        const is_moved = kept.moved[0][(first + instance) / 64] >> @intCast((first + instance) % 64) & 1 != 0;
        moved_ones[@intFromBool(is_moved)] += 1;
        for (0..4) |unknown| {
            const at = offsets.first_unknown + unknown * batch.instance_count + instance;
            try testing.expectEqual(plain.limited[at], if (is_moved) stage.limited[at] else kept.last[bench.layout.entries[at]]);
        }
    };
    try testing.expect(moved_ones[0] > 0 and moved_ones[1] > 0);
    for (bench.layout.offsets, bench.layout.staged) |offsets, staged| for (staged.outputs, 0..) |output, at| {
        // A plain stage leaves its charges at the limited point (`carryCharges`).
        if (output.plane == .q) continue;
        for (0..offsets.instance_count) |instance| {
            const cell = offsets.first_cell + at * offsets.instance_count + instance;
            try testing.expectApproxEqAbs(plain.cells[cell], stage.cells[cell], 1e-11 * @abs(plain.cells[cell]) + 1e-17);
        }
    };
    var limited: [2][1]bool = undefined;
    for (both, &limited) |each, *flags| assembly.limitedLanes(&circuit, bench.layout, each, flags);
    try testing.expectEqual(limited[0], limited[1]);
    try testing.expect(limited[0][0]);
    // The same iterate again and again: the limiter's points walk to it, and once all
    // transistors replay they stand at it, moved by none (the safety build's walk agrees).
    for (0..20) |_| {
        stage.kept.?.evaluations[0] = 0;
        linearize(&bench, &circuit, &stage, x, .w4);
        if (stage.kept.?.evaluations[0] == 0) break;
    } else return error.NeverSettled;
    assembly.limitedLanes(&circuit, bench.layout, &stage, &limited[1]);
    try testing.expect(!limited[1][0]);
}

test "a transistor's own block is its partials' sum, and its rows' entries its currents and charges, whoever formed it, at every width, worker count and lane count" {
    // Oracle: the pull maps of the partials themselves, summed one term at a time, and the rows of a
    // stage that stages currents and charges. Along a walk in which some transistors wake and some
    // do not, the weight kept from one iterate to the next and then moved, the blocks and lines that
    // stood are, bit for bit, those formed afresh.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    var bench: fixture.Bench = try .init(gpa, testing.io, &circuit);
    defer bench.deinit(gpa);
    try testing.expectEqual(circuit.batches.len, bench.layout.blocked.len);
    var replaying = try technique.systemOf(gpa, &circuit, bench.layout, .{ .blocks = .always });
    defer replaying.deinit();
    const blocked = &replaying.replayed.?;
    try testing.expect(3 * blocked.matrix.first.terms.len < bench.system.jacobian.conductance.terms.len + bench.system.jacobian.capacitance.terms.len);
    try testing.expect(blocked.rows.first.terms.len < replaying.whole.rows.first.terms.len + replaying.whole.rows.second.terms.len);
    try testing.expectEqual(0, blocked.matrix.second.terms.len + blocked.rows.second.terms.len);
    const n: usize = circuit.unknown_count;
    const site: assembly.Site = .{ .io = testing.io, .ledger = &bench.ledger, .worker = 0, .query = .from(0) };
    for ([_]u32{ 1, 3 }) |lanes| {
        const x = try gpa.alloc(f64, (n + 1) * lanes);
        defer gpa.free(x);
        const history = try gpa.alloc(f64, 2 * n * lanes);
        defer gpa.free(history);
        @memset(history, 0);
        const residual = history[n * lanes ..];
        var first: ?[]f64 = null;
        defer if (first) |values| gpa.free(values);
        for (std.enums.values(exec.Width)) |width| for ([_]u32{ 1, 3 }) |workers| {
            var pool: exec.Pool = try .init(gpa, testing.io, workers);
            defer pool.deinit(gpa);
            // One told the weights; one told them too, its blocks all formed anew every time; one that forms none.
            var stages: [3]assembly.Stage = undefined;
            for (&stages, 0..) |*each, made| {
                errdefer for (stages[0..made]) |*before| before.deinit(gpa);
                each.* = try .init(gpa, &circuit, bench.layout, lanes, .budget);
                errdefer each.deinit(gpa);
                try each.replay(gpa, &circuit, bench.layout, .of(.{}, params.end), workers);
            }
            defer for (&stages) |*each| each.deinit(gpa);
            const stage, const anew, const plain = .{ &stages[0], &stages[1], &stages[2] };
            var planes: technique.Planes = try .init(gpa, &bench.system, lanes);
            defer planes.deinit(gpa);
            @memset(planes.memory, 0);
            const again = try gpa.alloc(f64, planes.jacobian.len);
            defer gpa.free(again);
            var random_state: std.Random.DefaultPrng = .init(11);
            const random = random_state.random();
            for (x) |*value| value.* = 1.1 * random.float(f64);
            @memset(x[n * lanes ..], 0);
            for (&stages) |*each| assembly.seedLimits(&circuit, bench.layout, each, x, &pool);
            var weights = [3]f64{ 1e10, 3e10, 2e11 };
            for (0..6) |round| {
                if (round == 3) weights[lanes - 1] *= 1.5;
                if (round > 0) x[random.uintLessThan(usize, n * lanes)] += 0.3;
                @memset(stage.kept.?.evaluations, 0);
                for ([_]*assembly.Stage{ stage, anew }) |each| each.expect(weights[0..lanes], &.{});
                @memset(anew.block_weights, std.math.nan(f64));
                for (&stages) |*each| assembly.linearize(.iteration, &circuit, bench.layout, each, x, &pool, width, site);
                if (round > 0) try testing.expect(std.mem.min(u64, stage.kept.?.evaluations) < 2 * shape.stages);
                const companion: technique.Companion = .{ .weights = weights[0..lanes], .jacobian_step = planes.conductance_step, .history = history[0 .. n * lanes] };
                technique.assembleTransient(&replaying, plain, &planes, x[0 .. n * lanes], companion, &pool, width, site);
                @memcpy(residual, planes.residual);
                @memset(planes.jacobian, std.math.nan(f64));
                technique.assembleTransient(&replaying, stage, &planes, x[0 .. n * lanes], companion, &pool, width, site);
                try expectPartialsSummed(&bench, plain.*, planes, weights[0..lanes]);
                try expectSameRows(&bench.system, plain.*, weights[0..lanes], residual, planes.residual);
                @memcpy(again, planes.jacobian);
                @memcpy(residual, planes.residual);
                technique.assembleTransient(&replaying, anew, &planes, x[0 .. n * lanes], companion, &pool, width, site);
                try testing.expectEqualSlices(u64, @ptrCast(again), @ptrCast(planes.jacobian));
                try testing.expectEqualSlices(u64, @ptrCast(residual), @ptrCast(planes.residual));
            }
            if (first) |values| try testing.expectEqualSlices(u64, @ptrCast(values), @ptrCast(planes.memory)) else first = try gpa.dupe(f64, planes.memory);
            // At rest the blocks, which hold charges, are not read: told so, the stage stages its currents again.
            stage.expect(&.{}, &.{});
            assembly.linearize(.iteration, &circuit, bench.layout, stage, x, &pool, width, site);
            technique.assemble(&bench.system, stage.*, &planes, x[0 .. n * lanes], &pool, width, site);
            @memcpy(again, planes.jacobian);
            technique.assemble(&replaying, stage.*, &planes, x[0 .. n * lanes], &pool, width, site);
            try testing.expectEqualSlices(u64, @ptrCast(again), @ptrCast(planes.jacobian));
        };
    }
}

test "transistors carried whole to their evaluation, all their neighbours awake, have the bytes each has carried alone" {
    // Oracle: the same transistors in one lane of eight whose other seven stand still, so that of any eight side by side at most
    // one is awake and each is carried by its number. Everything replay keeps and the assembly reads, along a walk that
    // wakes all of them, some and none, told the step's weight and not told.
    const gpa = testing.allocator;
    const lanes = 8;
    const lane = 3;
    // A batch of 72 a kind: a whole pack, and eight behind it.
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 72, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    var bench: fixture.Bench = try .init(gpa, testing.io, &circuit);
    defer bench.deinit(gpa);
    var stages: [2]assembly.Stage = undefined;
    for (&stages, [2]u32{ 1, lanes }, 0..) |*stage, count, made| {
        errdefer for (stages[0..made]) |*before| before.deinit(gpa);
        stage.* = try .init(gpa, &circuit, bench.layout, count, .budget);
        errdefer stage.deinit(gpa);
        try stage.replay(gpa, &circuit, bench.layout, .of(.{}, params.end), 1);
    }
    defer for (&stages) |*stage| stage.deinit(gpa);
    const alone = &stages[0];
    const among = &stages[1];
    const x = try gpa.alloc(f64, bench.layout.entry_count);
    defer gpa.free(x);
    const beside = try gpa.alloc(f64, x.len * lanes);
    defer gpa.free(beside);
    var random_state: std.Random.DefaultPrng = .init(17);
    const random = random_state.random();
    somewhere(x, random);
    for (x, 0..) |value, at| @memset(beside[at * lanes ..][0..lanes], value);
    for (&stages, [2][]const f64{ x, beside }) |*stage, plane| assembly.seedLimits(&circuit, bench.layout, stage, plane, &bench.pool);
    const weights: [lanes]f64 = @splat(3e10);
    var carried_whole: u32 = 0;
    for (0..48) |round| {
        // The first rounds let the limiters come to rest in every lane; then all nodes move, a few, none.
        const moves: f64 = if (round < 16) 0 else switch (round % 4) {
            0 => 1,
            1 => 0.05,
            else => 0,
        };
        for (x[0 .. x.len - 1]) |*value| {
            if (random.float(f64) < moves) value.* = 1.1 * random.float(f64);
        }
        // Then the gates and the drains of a whole pack, some of the eight behind it asleep.
        if (round >= 16 and round % 4 == 2) for (circuit.batches, bench.layout.offsets) |batch, offsets| for (0..2) |terminal| {
            for (bench.layout.entries[offsets.first_unknown + terminal * batch.instance_count ..][0..66]) |at| x[at] = 1.1 * random.float(f64);
        };
        for (x, 0..) |value, at| beside[laneIndex(at, lane, lanes)] = value;
        for (&stages, [2][]const f64{ x, beside }) |*stage, plane| {
            stage.expect(if (round % 8 < 6) weights[0..stage.lane_count] else &.{}, &.{});
            linearize(&bench, &circuit, stage, plane, .w4);
        }
        if (round >= 16) {
            const kept = &alone.kept.?;
            for (kept.packs[0..kept.collect()]) |of| carried_whole += @intFromBool(of.whole);
            for (among.kept.?.standing) |of| for (of) |which| try testing.expect(which & ~@as(u64, 0x0101010101010101 << lane) == 0);
        }
        try expectLane(f64, alone.cells, among.cells, lane);
        try expectLane(f64, alone.pulled, among.pulled, lane);
        try expectLane(f64, alone.limited, among.limited, lane);
        try expectLane(f64, alone.kept.?.hot, among.kept.?.hot, lane);
        try expectLane(@typeInfo(@TypeOf(alone.kept.?.shown)).pointer.child, alone.kept.?.shown, among.kept.?.shown, lane);
        try testing.expectEqual(alone.moved_lanes[0], among.moved_lanes[lane]);
    }
    // Both kinds, at each of the sixteen rounds in which all nodes moved or those of a whole pack.
    try testing.expect(carried_whole >= 32);
}

test "a linear element's share of the matrix, laid out as it is read, is that of the plane it comes from, however the plane or the matrix changed in between" {
    // Oracle: the same system with its tables listed, which names every slot of the plane and writes every slot at every assembly. The step's
    // weight kept and moved, an assembly at rest between two steps, a source that moves; the matrix whole and without the nodes that sources fix.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 72, .segments = 2, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    var bench: fixture.Bench = try .init(gpa, testing.io, &circuit);
    defer bench.deinit(gpa);
    const site: assembly.Site = .{ .io = testing.io, .ledger = &bench.ledger, .worker = 0, .query = .from(0) };
    const n: usize = circuit.unknown_count;
    for ([_]u32{ 1, 3 }) |lanes| for ([_]bool{ false, true }) |reduced| for ([_]u32{ 1, 3 }) |workers| {
        var pool: exec.Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const memory = arena.allocator();
        var stage: assembly.Stage = try .init(gpa, &circuit, bench.layout, lanes, .budget);
        defer stage.deinit(gpa);
        try stage.replay(gpa, &circuit, bench.layout, .of(.{}, params.end), workers);
        var systems: [2]technique.System = undefined;
        var planes: [2]technique.Planes = undefined;
        for (&systems, &planes, [2]technique.Laying{ .grouped, .listed }) |*system, *own, laying| {
            system.* = try technique.systemOf(memory, &circuit, bench.layout, .{ .blocks = .always, .reduced = reduced, .laying = laying });
            own.* = try .init(memory, system, lanes);
            @memset(own.memory, 0);
            var random_state: std.Random.DefaultPrng = .init(31);
            const random = random_state.random();
            for (system.stepped.outer_slots) |slot| for (0..lanes) |lane| {
                own.conductance_step[laneIndex(slot, lane, lanes)] = 1e-3 * random.float(f64);
            };
            for (system.capacitance.linear_slots) |slot| for (0..lanes) |lane| {
                own.capacitance_step[laneIndex(slot, lane, lanes)] = 1e-14 * random.float(f64);
            };
        }
        for (planes[0].laid, planes[1].laid) |laid, none| try testing.expect(laid.len > 0 and none.len == 0);
        const steps = [2][]f64{ try memory.alloc(f64, planes[0].jacobian.len), try memory.alloc(f64, planes[0].jacobian.len) };
        const x = try memory.alloc(f64, (n + 1) * lanes);
        var random_state: std.Random.DefaultPrng = .init(37);
        const random = random_state.random();
        for (x) |*value| value.* = 1.1 * random.float(f64);
        @memset(x[n * lanes ..], 0);
        const history = try memory.alloc(f64, n * lanes);
        for (history) |*value| value.* = 1e-6 * random.float(f64);
        assembly.seedLimits(&circuit, bench.layout, &stage, x, &pool);
        var weights: [3]f64 = .{ 1e10, 3e10, 2e11 };
        for ([_]enum { step, longer, rest }{ .longer, .step, .step, .longer, .step, .rest, .step, .step }) |now| {
            for (x[0 .. n * lanes]) |*value| value.* += 1e-3 * random.float(f64);
            if (now == .longer) {
                for (&weights) |*weight| weight.* *= 0.7;
                for (&systems, &planes, steps) |*system, *own, step| technique.stampCompanion(system, own, weights[0..lanes], step, &pool, .w4);
            }
            stage.expect(if (now == .rest) &.{} else weights[0..lanes], if (now == .rest) &.{} else history);
            assembly.linearize(.iteration, &circuit, bench.layout, &stage, x, &pool, .w4, site);
            // The oracle takes nothing for written.
            planes[1].laid_stands = false;
            for (&systems, &planes, steps) |*system, *own, step| if (now == .rest)
                technique.assemble(system, stage, own, x[0 .. n * lanes], &pool, .w4, site)
            else
                technique.assembleTransient(system, &stage, own, x[0 .. n * lanes], .{ .weights = weights[0..lanes], .jacobian_step = step, .history = history }, &pool, .w4, site);
            inline for (.{ "jacobian", "residual", "charge" }) |name| try testing.expectEqualSlices(u64, @ptrCast(@field(planes[1], name)), @ptrCast(@field(planes[0], name)));
        }
    };
}

test "what an evaluation teaches comes from it and the one before" {
    // Oracle: the rule's own body at width one, along three evaluations whose points and partials are those of a stage that
    // evaluates everything; a terminal that the circuit's own table ties to ground has no bound on its volts there, and a node that stands at zero volts has its own.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    var bench: fixture.Bench = try .init(gpa, testing.io, &circuit);
    defer bench.deinit(gpa);
    var stage = try replayingStage(gpa, &bench, &circuit);
    defer stage.deinit(gpa);
    var plain: assembly.Stage = try .init(gpa, &circuit, bench.layout, 1, .none);
    defer plain.deinit(gpa);
    const x = try gpa.alloc(f64, bench.layout.entry_count);
    defer gpa.free(x);
    var random_state: std.Random.DefaultPrng = .init(23);
    const random = random_state.random();
    somewhere(x, random);
    for ([_]*assembly.Stage{ &plain, &stage }) |each| assembly.seedLimits(&circuit, bench.layout, each, x, &bench.pool);
    const kept = &stage.kept.?;
    const Past = struct { known: budget.Known(f64), at: [budget.directions]f64, partials: budget.Partials(f64), weight: [budget.directions]f64 };
    const past = try gpa.alloc(Past, kept.count);
    defer gpa.free(past);
    // As a run begins: evaluated nowhere, nothing known, no direction measured.
    for (past) |*of| of.* = .{ .known = .{ .current = @splat(@splat(0)), .charge = @splat(@splat(0)), .travelled = @splat(budget.unknown_travel) }, .at = @splat(1e30), .partials = .{ .g = @splat(@splat(0)), .c = @splat(@splat(0)) }, .weight = undefined };
    for (0..3) |round| {
        if (round > 0) for (x[0 .. x.len - 1]) |*value| {
            value.* += 0.03 + 0.02 * random.float(f64) * @as(f64, if (random.boolean()) 1 else -1);
        };
        // The output of the third stage, a drain and the next one's gate.
        if (round == 2) x[bench.layout.entries[bench.layout.offsets[0].first_unknown + 2]] = 0;
        for ([_]*assembly.Stage{ &plain, &stage }) |each| linearize(&bench, &circuit, each, x, .w4);
        for (circuit.batches, bench.layout.offsets, kept.shapes, kept.first) |batch, offsets, places, first| for (0..batch.instance_count) |instance| {
            const of = &past[first + instance];
            var volts: [budget.rows]f64 = undefined;
            for (&volts, places.unknown[0..budget.rows]) |*volt, unknown| volt.* = plain.limited[offsets.first_unknown + unknown * batch.instance_count + instance];
            var move: [budget.directions]f64 = undefined;
            for (&move, &of.at, volts[0..budget.directions]) |*by, *at, volt| {
                by.* = volt - volts[budget.directions] - at.*;
                at.* = volt - volts[budget.directions];
            }
            for (volts[0..], places.unknown[0..budget.rows]) |*volt, unknown| {
                if (batch.terminal(unknown)[instance] == core.circuit.ground) volt.* = std.math.inf(f64);
            }
            var now: budget.Partials(f64) = undefined;
            for ([2]*[budget.directions][budget.directions]f64{ &now.g, &now.c }, [2]*const @TypeOf(places.conductance){ &places.conductance, &places.capacitance }) |plane, outputs| {
                for (plane, outputs[0..budget.directions]) |*row, which| for (row, which[0..budget.directions]) |*value, output| {
                    // One the card makes zero has no output.
                    value.* = if (output == @TypeOf(places).absent) 0 else plain.cells[offsets.first_cell + output * batch.instance_count + instance];
                };
            }
            of.weight = budget.learn(core.lanes.Lanes(f64, 1), kept.rule.?, &of.known, move, volts, now, of.partials);
            // What is kept of it is in single precision.
            for ([2]*[budget.directions][budget.rows]f64{ &of.known.current, &of.known.charge }) |curvature| for (curvature) |*along| for (along) |*value| {
                value.* = @as(f32, @floatCast(value.*));
            };
            of.partials = now;
        };
        for (past, 0..) |of, element| {
            inline for (0..budget.directions) |k| {
                try testing.expectEqual(of.weight[k], kept.column(.of("weight", k))[element]);
                try testing.expectEqual(of.known.travelled[k], kept.column(.of("travelled", k))[element]);
            }
        }
    }
}

test "a chain with replay takes the loop's steps with fewer evaluations, inside the accuracy rule, on any workers" {
    // Oracle: the loop publishing the same point, for its steps; the grid solved again to
    // convergence, against the larger of ngspice's own distance on it and 1 uV; one worker's bytes.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    var updated = params;
    updated.published = .updated;
    const loop = try session(arena.allocator(), &circuit, updated, .{ .window = 1 }, 1);
    const ngspice = try session(arena.allocator(), &circuit, params, .{ .window = 1 }, 1);
    const replay = try session(arena.allocator(), &circuit, params, .{ .window = 1, .bypass = .budget }, 1);
    try testing.expectEqual(.complete, replay.statuses[0]);
    try testing.expectEqual(.updated, replay.published[0].?);
    try testing.expectEqual(plan.Bypass.budget, replay.plans[0].?.what.bypass);
    try testing.expectEqual(loop.steps[0].accepted, replay.steps[0].accepted);
    try testing.expectEqual(loop.steps[0].rejected, replay.steps[0].rejected);
    try testing.expectEqual(@as(u64, loop.steps[0].iterations) * 2 * shape.stages, loop.steps[0].evaluations);
    try testing.expect(replay.steps[0].evaluations < loop.steps[0].evaluations);
    try testing.expect(replay.steps[0].evaluations > 0);
    const own = try fixture.certify(gpa, testing.io, &circuit, params, ngspice.results[0].data, .distance_only);
    const added = try fixture.certify(gpa, testing.io, &circuit, params, replay.results[0].data, .distance_only);
    try testing.expect(added.added <= @max(own.added, 1e-6));
    for ([_]u32{ 2, 3 }) |workers| {
        const many = try session(arena.allocator(), &circuit, params, .{ .window = 1, .bypass = .budget }, workers);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(replay.results[0].data), std.mem.sliceAsBytes(many.results[0].data));
        try testing.expectEqual(replay.steps[0].evaluations, many.steps[0].evaluations);
    }
}

test "replay with ngspice's point is refused by name" {
    // Oracle: the rule was judged with the updated point alone (DECISIONS RB3).
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    var linearised = params;
    linearised.published = .linearised;
    const point = try session(arena.allocator(), &circuit, linearised, .{ .bypass = .budget }, 1);
    try testing.expectEqual(run.Refusal{ .published = .linearised }, point.refusals[0].?);
}

test "a session's rows say what replay was not judged with, and the planner then leaves it out" {
    // Oracle: DECISIONS RB5 by hand, on a circuit of 500 transistors:
    // the plan, the point and that nothing is refused, for one row and for a row beside one that asks otherwise.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var large = shape;
    large.stages = 250;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, large);
    defer circuit.deinit();
    const crossing: tran.Crossing = .{ .node = .from(0), .threshold = 0.5 };
    var rows: [6]tran.Params = @splat(params);
    rows[1].published = .linearised;
    rows[2].grid = .fixed;
    rows[3].method = .gear2;
    rows[4].crossings = &.{crossing};
    rows[5].published = .updated;
    const expected = [_]struct { plan.Bypass, ?plan.Reason }{ .{ .budget, .registered }, .{ .none, .ngspice_point_asked }, .{ .none, .replay_not_judged }, .{ .none, .replay_not_judged }, .{ .none, .replay_not_judged }, .{ .budget, .registered } };
    for (rows, expected) |row, want| {
        const seen = try run.preview(gpa, arena.allocator(), testing.io, .{
            .circuit = &circuit,
            .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
            .parameters = .{ .op = &.{.{}}, .tran = &.{row} },
            .machine = &machine,
        });
        try testing.expectEqual(null, seen.refusal);
        const planned = for (seen.rows) |each| {
            if (each.query.analysis == run.tagOf("tran")) break each.plan;
        } else return error.NotPlanned;
        try testing.expectEqual(want[0], planned.what.bypass);
        try testing.expectEqual(want[1].?, planned.reasonOf(.bypass));
    }
    const beside = try run.preview(gpa, arena.allocator(), testing.io, .{
        .circuit = &circuit,
        .queries = &.{ .{ .analysis = run.tagOf("tran"), .params = 0 }, .{ .analysis = run.tagOf("tran"), .params = 1 } },
        .parameters = .{ .op = &.{.{}}, .tran = rows[0..2] },
        .machine = &machine,
    });
    try testing.expectEqual(null, beside.refusal);
    for (beside.rows) |row| if (row.query.analysis == run.tagOf("tran")) try testing.expectEqual(plan.Bypass.none, row.plan.what.bypass);
    // The noise of a transient reads the run's points, and is as near a refined run's with replay as without (research/tnoise_replay, TN1).
    const read = try run.preview(gpa, arena.allocator(), testing.io, .{
        .circuit = &circuit,
        .queries = &.{.{ .analysis = run.tagOf("tnoise"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .tran = rows[0..1], .tnoise = &.{.{ .output = .from(1), .instants = &.{1e-9} }} },
        .machine = &machine,
    });
    try testing.expectEqual(null, read.refusal);
    for (read.rows) |row| if (row.query.analysis == run.tagOf("tran")) {
        try testing.expectEqual(plan.Bypass.budget, row.plan.what.bypass);
        try testing.expectEqual(plan.Reason.registered, row.plan.reasonOf(.bypass));
    };
}

test "beside a model that keeps state the transistors replay, and it counts its clock's edges as without" {
    // Oracle: the clock by hand and the loop that evaluates every transistor. The input rises at 0.1 and 1.1 ns, so the
    // first divider's output is high from the one to the other and the second's from the first; 500 transistors
    // may replay whatever else their circuit holds (DECISIONS RB9), and the two loops take the same steps.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var large = shape;
    large.stages = 250;
    large.dividers = 2;
    var many = try circuits.cmosChain(gpa, .bsim4va, large);
    defer many.deinit();
    const seen = try run.preview(gpa, arena.allocator(), testing.io, .{
        .circuit = &many,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .tran = &.{params} },
        .machine = &machine,
    });
    for (seen.rows) |row| if (row.query.analysis == run.tagOf("tran")) try testing.expectEqual(plan.Bypass.budget, row.plan.what.bypass);

    var few = shape;
    few.dividers = 2;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, few);
    defer circuit.deinit();
    var updated = params;
    updated.published = .updated;
    const whole = try session(arena.allocator(), &circuit, updated, .{ .bypass = .none }, 1);
    const replayed = try session(arena.allocator(), &circuit, updated, .{ .bypass = .budget }, 1);
    try testing.expectEqual(whole.steps[0].accepted, replayed.steps[0].accepted);
    try testing.expectEqual(whole.steps[0].rejected, replayed.steps[0].rejected);
    try testing.expect(replayed.steps[0].evaluations < whole.steps[0].evaluations);
    // Both dividers are evaluated at every iteration.
    try testing.expect(replayed.steps[0].evaluations >= 2 * @as(u64, replayed.steps[0].iterations));
    for ([_]core.Result{ whole.results[0], replayed.results[0] }) |result| for ([_][]const u8{ "v(d0)", "v(d1)" }, [_]f64{ 0, circuits.cmos_supply_volts }) |name, last| {
        const index = for (result.varnames, 0..) |each, at| {
            if (std.mem.eql(u8, each, name)) break at;
        } else return error.NoSuchNode;
        var highest: f64 = 0;
        for (0..result.npoints) |point| highest = @max(highest, result.data[point * result.varnames.len + index]);
        try testing.expectApproxEqAbs(circuits.cmos_supply_volts, highest, 1e-3);
        try testing.expectApproxEqAbs(last, result.data[(result.npoints - 1) * result.varnames.len + index], 1e-3);
    };
}

test "a lane that replays beside others has the bytes it has alone" {
    // Oracle: each lane's row in a session of its own.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    var rows: [3]tran.Params = @splat(params);
    for (&rows, [_]f64{ 1.0, 0.95, 1.05 }) |*row, volts| {
        row.source = .from(0);
        row.volts = volts;
    }
    const pins: plan.Overrides = .{ .window = 1, .bypass = .budget };
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 6);
    defer ledger.deinit(gpa);
    const op: [3]@typeInfo(@FieldType(run.Parameters, "op")).pointer.child = .{ .{ .source = .from(0), .volts = 1.0 }, .{ .source = .from(0), .volts = 0.95 }, .{ .source = .from(0), .volts = 1.05 } };
    for (&rows, 0..) |*row, index| row.start = .{ .operating_point = @intCast(index) };
    const tag = run.tagOf("tran");
    const together = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = &.{ .{ .analysis = tag, .params = 0 }, .{ .analysis = tag, .params = 1 }, .{ .analysis = tag, .params = 2 } },
        .parameters = .{ .op = &op, .tran = &rows },
        .machine = &machine,
        .overrides = pins,
    });
    for (0..rows.len) |index| {
        const alone = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{.{ .analysis = tag, .params = @intCast(index) }},
            .parameters = .{ .op = &op, .tran = &rows },
            .machine = &machine,
            .overrides = pins,
        });
        try testing.expectEqual(.complete, together.statuses[index]);
        try testing.expectEqual(alone.steps[0].evaluations, together.steps[index].evaluations);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(alone.results[0].data), std.mem.sliceAsBytes(together.results[index].data));
    }
}
