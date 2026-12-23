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
const circuits = @import("circuits");
const cards = @import("bench_cards");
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
        .overrides = pins.onAll(pool.workerCount()),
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
    for (plain.limited, stage.limited) |want, got| try testing.expectEqual(want, got);
    for (bench.layout.offsets, bench.layout.staged) |offsets, staged| for (staged.outputs, 0..) |output, at| {
        // A plain stage leaves its charges at the limited point (`carryCharges`).
        if (output.plane == .q) continue;
        for (0..offsets.instance_count) |instance| {
            const cell = offsets.first_cell + at * offsets.instance_count + instance;
            try testing.expectApproxEqAbs(plain.cells[cell], stage.cells[cell], 1e-11 * @abs(plain.cells[cell]) + 1e-17);
        }
    };
    var limited: [2][1]bool = undefined;
    for (both, &limited) |each, *flags| assembly.limitedLanes(&circuit, bench.layout, each.*, flags);
    try testing.expectEqual(limited[0], limited[1]);
    try testing.expect(limited[0][0]);
    // The same iterate again and again: the limiter's points walk to it, and once all
    // transistors replay they stand at it, moved by none (the safety build's walk agrees).
    for (0..20) |_| {
        stage.kept.?.evaluations[0] = 0;
        linearize(&bench, &circuit, &stage, x, .w4);
        if (stage.kept.?.evaluations[0] == 0) break;
    } else return error.NeverSettled;
    assembly.limitedLanes(&circuit, bench.layout, stage, &limited[1]);
    try testing.expect(!limited[1][0]);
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

test "replay with ngspice's point or with the step machine is refused by name" {
    // Oracle: the rule was judged with the updated point and the trapezoid alone (DECISIONS RB3).
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    var linearised = params;
    linearised.published = .linearised;
    const point = try session(arena.allocator(), &circuit, linearised, .{ .bypass = .budget }, 1);
    try testing.expectEqual(run.Refusal{ .published = .linearised }, point.refusals[0].?);
    const stages = try session(arena.allocator(), &circuit, params, .{ .bypass = .budget, .integrator = .step_machine }, 1);
    try testing.expectEqual(plan.Field.bypass, stages.refusals[0].?.pin.field);
}

test "a session's rows say what replay was not judged with, and the planner then leaves it out" {
    // Oracle: DECISIONS RB5 by hand, on a circuit of 500 transistors under a contract that holds replay for proven:
    // the plan, the point and that nothing is refused, for one row and for a row beside one that asks otherwise.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var large = shape;
    large.stages = 250;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, large);
    defer circuit.deinit();
    var contract: plan.Contract = .{};
    contract.proven.insert(.replay_budget);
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
            .contract = contract,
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
        .contract = contract,
    });
    try testing.expectEqual(null, beside.refusal);
    for (beside.rows) |row| if (row.query.analysis == run.tagOf("tran")) try testing.expectEqual(plan.Bypass.none, row.plan.what.bypass);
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
