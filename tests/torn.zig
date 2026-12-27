//! Suite: N2 and the solve forms through the spine, on the bench's SRAM-like
//! array (an RC supply mesh, word lines held by a source, bit lines with
//! coupling capacitors): the mesh blocks the classes find against a hand
//! count, a pinned N2 against the direct path within Newton's own test, N2
//! chosen unpinned once its trial measured g, against the same,
//! each lane of a sweep under N2 against its run alone and one worker
//! against several, and a pinned rounding-class
//! solve form against replay.
//! Cites: build brief 2.5 item 5, 4.2, 4.6 and decisions 6.1, 6.3 and
//! 6.12; docs/REQUESTS.md request 36.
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
const circuits = @import("circuits");
const op = @import("analyses").Module(.op);
const Circuit = core.circuit.Circuit;

/// A machine file with nothing measured: every choice not pinned is the incumbent's.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// The array the suite runs on: 8 rows by 12 columns.
const array: circuits.Array = .{ .rows = 8, .columns = 12 };

// ---- tests ----

fn session(gpa: Allocator, arena: Allocator, pool: *exec.Pool, circuit: *const Circuit, points: []const op.Params, overrides: plan.Overrides) !run.Report {
    const queries = try arena.alloc(core.Query, points.len);
    for (queries, 0..) |*query, index| query.* = .{ .analysis = run.tagOf("op"), .params = @intCast(index) };
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), @intCast(queries.len));
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, pool, &ledger, .{
        .circuit = circuit,
        .queries = queries,
        .parameters = .{ .op = points },
        .machine = &machine,
        .overrides = overrides,
    });
}

/// Every unknown of `actual` within Newton's own test of `expected`:
/// reltol of the larger plus vntol on a node, abstol on a current.
fn expectWithinNewton(circuit: *const Circuit, expected: []const f64, actual: []const f64) !void {
    const accuracy: core.Accuracy = .{};
    for (expected, actual, 0..) |e, a, unknown| {
        const floor = if (unknown < circuit.nodeCount()) accuracy.vntol else accuracy.abstol;
        try testing.expect(@abs(e - a) <= accuracy.reltol * @max(@abs(e), @abs(a)) + floor);
    }
}

test "the mesh blocks of the SRAM array are its supply mesh and its word lines, as counted by hand" {
    // Oracle: the generator's construction counted by hand. The supply mesh is
    // rows x columns points with the pad's source branch; the word lines are the
    // driver node, one tap per cell and the driver's source branch. The bit lines
    // reach a supply only through the precharge devices, which join nothing.
    const gpa = testing.allocator;
    var circuit = try circuits.sram(gpa, array);
    defer circuit.deinit();
    var blocks = try core.classes.meshBlocks(gpa, &circuit, plan.mesh_block_unknowns_min);
    defer blocks.deinit(gpa);
    const points = array.rows * array.columns;
    try testing.expectEqual(@as(u32, 2), blocks.count());
    try testing.expectEqual(@as(usize, points + 1), blocks.unknownsOf(0).len);
    try testing.expectEqual(@as(usize, points + 2), blocks.unknownsOf(1).len);
    for (0..points) |point| try testing.expectEqual(@as(u32, 0), blocks.block_of[point]);
}

test "a supply grid that is the whole circuit has an operating point, with nothing left to tear it from" {
    // Oracle: symmetry. A square grid of equal resistors with one corner at 1 V and the opposite
    // one at 0: turned round, it is the same grid with its supply reversed, so each node and the
    // one opposite add up to 1 V. Such a grid stopped on an assertion once it was large enough to be a mesh.
    const gpa = testing.allocator;
    const side = 24;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = side * side, .name_bytes = 8 * side * side, .voltage_sources = 1, .resistors = 2 * side * (side - 1) + 1 });
    errdefer b.deinit();
    var nodes: [side * side]core.circuit.NodeId = undefined;
    var name: [8]u8 = undefined;
    for (&nodes, 0..) |*node, k| node.* = b.node(try std.fmt.bufPrint(&name, "n{d}", .{k}));
    b.voltageSource(nodes[0], core.circuit.ground, 1);
    for (0..side) |row| for (0..side) |column| {
        const at = row * side + column;
        if (column + 1 < side) b.resistor(nodes[at], nodes[at + 1], 1);
        if (row + 1 < side) b.resistor(nodes[at], nodes[at + side], 1);
    };
    b.resistor(nodes[nodes.len - 1], core.circuit.ground, 1e-9);
    var circuit = try b.finish();
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const report = try session(gpa, arena.allocator(), &pool, &circuit, &.{.{}}, .{});
    try testing.expectEqual(.complete, report.statuses[0]);
    const volts = report.results[0].data;
    for (0..nodes.len / 2) |k| try testing.expectApproxEqAbs(1, volts[k] + volts[nodes.len - 1 - k], 1e-6);
}

test "a pinned N2 runs in the spine and lands within Newton's test of the direct path" {
    // Oracle: the same operating point by the direct path (sparse LU with replay,
    // the reference): every unknown within reltol plus vntol (abstol on a current),
    // the test Newton accepts by. Both floats of the mesh factor are tried. The plan
    // says it ran N2 at its class.
    const gpa = testing.allocator;
    var circuit = try circuits.sram(gpa, array);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const points = [_]op.Params{.{}};
    const direct = try session(gpa, arena.allocator(), &pool, &circuit, &points, .{ .linear = .sparse_lu });
    try testing.expect(direct.refusals[0] == null);
    for ([_]core.precision.Precision{ .single, .double }) |precision| {
        const torn = try session(gpa, arena.allocator(), &pool, &circuit, &points, .{ .linear = .torn_krylov, .preconditioner = precision });
        try testing.expect(torn.refusals[0] == null);
        try testing.expectEqual(plan.Linear.torn_krylov, torn.plans[0].?.what.linear);
        try testing.expectEqual(plan.Class.tolerance, torn.plans[0].?.classOf(.linear));
        try testing.expectEqual(precision, torn.plans[0].?.where.preconditioner);
        try expectWithinNewton(&circuit, direct.results[0].data, torn.results[0].data);
    }
}

test "unpinned, N2's trial lets the planner choose it on a thick array, within Newton's test of the direct path" {
    // Oracle: the same operating point by the direct path (sparse LU with replay, the
    // reference): every unknown within reltol plus vntol (abstol on a current), the test
    // Newton accepts by, which N2's stop test is built to stay within (DECISIONS TK4).
    // The 64 by 64 array's factor is thick enough for the 2g + 4 rule with the g its trial
    // measures at the symbolic step (DECISIONS OR4), and its mesh factor's estimate admits
    // single precision; the 8 by 12 array's is not, and keeps the direct path.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const points = [_]op.Params{.{}};
    var thick = try circuits.sram(gpa, .{ .rows = 64, .columns = 64 });
    defer thick.deinit();
    const direct = try session(gpa, arena.allocator(), &pool, &thick, &points, .{ .linear = .sparse_lu });
    const chosen = try session(gpa, arena.allocator(), &pool, &thick, &points, .{});
    try testing.expect(chosen.refusals[0] == null);
    try testing.expectEqual(plan.Linear.torn_krylov, chosen.plans[0].?.what.linear);
    try testing.expectEqual(plan.Reason.registered, chosen.plans[0].?.reasonOf(.linear));
    try testing.expectEqual(core.precision.Precision.single, chosen.plans[0].?.where.preconditioner);
    try testing.expectEqual(plan.Reason.condition_guard, chosen.plans[0].?.reasonOf(.preconditioner));
    try expectWithinNewton(&thick, direct.results[0].data, chosen.results[0].data);
    // It works on what the split leaves, as every other solver, and on the whole matrix where that is pinned.
    try testing.expectEqual(plan.Unknowns.reduced, chosen.plans[0].?.where.unknowns);
    const whole = try session(gpa, arena.allocator(), &pool, &thick, &points, .{ .linear = .torn_krylov, .unknowns = .whole });
    try testing.expectEqual(plan.Unknowns.whole, whole.plans[0].?.where.unknowns);
    try expectWithinNewton(&thick, direct.results[0].data, whole.results[0].data);

    var thin = try circuits.sram(gpa, array);
    defer thin.deinit();
    const kept = try session(gpa, arena.allocator(), &pool, &thin, &points, .{});
    try testing.expectEqual(plan.Linear.sparse_lu, kept.plans[0].?.what.linear);
    try testing.expectEqual(plan.Reason.features_do_not_admit, kept.plans[0].?.reasonOf(.linear));
}

test "a supply of thousandths of an ohm keeps no mesh from N2: its trial's count stands where only rounding is left" {
    // Oracle: the point of the direct path, as above. From zero to every supply's volts a row of hundreds of
    // siemens is rounded above its picoampere, so the trial's residual misses the run's test after as few steps as
    // on the mesh of half an ohm; that count is what the trial is for.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const points = [_]op.Params{.{}};
    var stiff = try circuits.sram(gpa, .{ .rows = 64, .columns = 64 });
    defer stiff.deinit();
    // The mesh's resistors are those between two of its points, the first nodes.
    for (stiff.resistors.a, stiff.resistors.b, @constCast(stiff.resistors.siemens)) |a, b, *siemens| {
        if (@max(a.index(), b.index()) < 64 * 64) siemens.* *= 100;
    }
    const direct = try session(gpa, arena.allocator(), &pool, &stiff, &points, .{ .linear = .sparse_lu });
    const chosen = try session(gpa, arena.allocator(), &pool, &stiff, &points, .{});
    try testing.expectEqual(plan.Linear.torn_krylov, chosen.plans[0].?.what.linear);
    try expectWithinNewton(&stiff, direct.results[0].data, chosen.results[0].data);
}

test "a small signal about a point N2 finds takes the direct path, which has the codes it needs" {
    // Oracle: the same session with every solver pinned to the direct path; the points differ by what Newton
    // accepts, a thousandth, so the volts of the small signal are held to a hundredth of the largest.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var thick = try circuits.sram(gpa, .{ .rows = 64, .columns = 64 });
    defer thick.deinit();
    var reports: [2]run.Report = undefined;
    for (&reports, [_]plan.Overrides{ .{ .linear = .sparse_lu }, .{} }) |*report, overrides| {
        var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), 8);
        defer ledger.deinit(gpa);
        report.* = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &thick,
            .queries = &.{ .{ .analysis = run.tagOf("op"), .params = 0 }, .{ .analysis = run.tagOf("ac"), .params = 0 } },
            .parameters = .{ .op = &.{.{}}, .ac = &.{.{ .source = .from(0), .sweep = .{ .scale = .linear, .points = 1, .start = 1e6, .stop = 1e6 } }} },
            .machine = &machine,
            .overrides = overrides,
        });
    }
    const direct, const chosen = reports;
    try testing.expectEqual(plan.Linear.torn_krylov, chosen.plans[0].?.what.linear);
    for (direct.statuses, chosen.statuses) |one, other| try testing.expect(one == .complete and other == .complete);
    try testing.expectEqual(plan.Linear.sparse_lu, chosen.plans[1].?.what.linear);
    const nodes = 2 * thick.nodeCount();
    var largest: f64 = 0;
    for (direct.results[1].data[2..][0..nodes]) |value| largest = @max(largest, @abs(value));
    try testing.expect(largest > 0);
    for (direct.results[1].data[2..][0..nodes], chosen.results[1].data[2..][0..nodes]) |one, other| try testing.expect(@abs(one - other) <= 1e-2 * largest);
}

test "under N2 each lane of a sweep equals its run alone, and one worker equals several, bitwise" {
    // Oracle: each sweep point run as a batch of one lane at width 1 on one worker:
    // a batch of five at width 4 on two workers must give every lane those bytes.
    // The lanes share the mesh's values (the supply only moves the sources), so
    // one mesh factor serves the batch.
    const gpa = testing.allocator;
    var circuit = try circuits.sram(gpa, array);
    defer circuit.deinit();
    var one: exec.Pool = try .init(gpa, testing.io, 1);
    defer one.deinit(gpa);
    var two: exec.Pool = try .init(gpa, testing.io, 2);
    defer two.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var points: [5]op.Params = undefined;
    for (&points, 0..) |*point, index| point.* = .{ .source = .from(0), .volts = 1.6 + 0.05 * @as(f64, @floatFromInt(index)) };
    const pin: plan.Overrides = .{ .linear = .torn_krylov, .preconditioner = .single };
    var wide = pin;
    wide.lane_width = .w4;
    const batch = try session(gpa, arena.allocator(), &two, &circuit, &points, wide);
    var narrow = pin;
    narrow.lane_width = .w1;
    for (points, 0..) |point, lane| {
        const alone = try session(gpa, arena.allocator(), &one, &circuit, &.{point}, narrow);
        try testing.expect(alone.refusals[0] == null);
        try testing.expectEqual(alone.iterations[0], batch.iterations[lane]);
        for (alone.results[0].data, batch.results[lane].data) |e, a| try testing.expectEqual(@as(u64, @bitCast(e)), @as(u64, @bitCast(a)));
    }
}

test "a pinned rounding-class solve form runs in the spine within Newton's test of replay" {
    // Oracle: the same operating point with replay, the exact form: both forms
    // reorder sums (rounding class), so the converged point moves by less than
    // Newton's own test. The plan holds the pinned form at its class.
    const gpa = testing.allocator;
    var circuit = try circuits.sram(gpa, array);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const points = [_]op.Params{.{}};
    const replay = try session(gpa, arena.allocator(), &pool, &circuit, &points, .{ .linear = .sparse_lu });
    for ([_]plan.SolveForm{ .inverted_blocks, .inverse_products }) |form| {
        const formed = try session(gpa, arena.allocator(), &pool, &circuit, &points, .{ .linear = .sparse_lu, .solve_form = form });
        try testing.expect(formed.refusals[0] == null);
        try testing.expectEqual(form, formed.plans[0].?.where.solve_form);
        try testing.expectEqual(plan.Class.rounding, formed.plans[0].?.classOf(.solve_form));
        try expectWithinNewton(&circuit, replay.results[0].data, formed.results[0].data);
    }
}
