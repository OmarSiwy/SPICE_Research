//! Suite: a lane's wave-order start depends on that lane alone (the
//! architecture's rule that a lane equals its run alone). Operating points
//! of one circuit solved alone and as the lanes of one batch, at every
//! width and at 1 and 3 workers, bit against bit.
//! Cites: docs/DECISIONS.md ST11; build brief 4.10 (determinism is a test).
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
const operating_point = @import("operating_point");
const circuits = @import("circuits");
const cards = @import("bench_cards");
const Circuit = core.circuit.Circuit;
const Point = operating_point.Point;

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

// ---- private ----

/// The operating points `points` of `circuit` in one session, from P4's start.
fn solved(gpa: Allocator, arena: Allocator, circuit: *const Circuit, points: []const Point, workers: u32, width: exec.Width) !run.Report {
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, @intCast(points.len));
    defer ledger.deinit(gpa);
    const queries = try arena.alloc(core.Query, points.len);
    for (queries, 0..) |*query, row| query.* = .{ .analysis = run.tagOf("op"), .params = @intCast(row) };
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = queries,
        .parameters = .{ .op = points },
        .accuracy = .{},
        .machine = &machine,
        .overrides = (plan.Overrides{ .initialiser = .wave_order, .lane_width = width }).onAll(pool.workerCount()),
    });
}

/// Fails unless each of `points`, solved beside the others at every width and
/// at 1 and 3 workers, has the bits and the iterations it has alone.
fn expectLanesAlone(circuit: *const Circuit, points: []const Point) !void {
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const alone = try arena.allocator().alloc(run.Report, points.len);
    for (points, alone) |point, *report| {
        report.* = try solved(gpa, arena.allocator(), circuit, &.{point}, 1, .w1);
        try testing.expectEqual(.complete, report.statuses[0]);
    }
    for (std.enums.values(exec.Width)) |width| for ([_]u32{ 1, 3 }) |workers| {
        const together = try solved(gpa, arena.allocator(), circuit, points, workers, width);
        for (alone, 0..) |one, lane| {
            errdefer std.debug.print("lane {d}, {t}, {d} workers\n", .{ lane, width, workers });
            try testing.expectEqualSlices(u64, @ptrCast(one.results[0].data), @ptrCast(together.results[lane].data));
            try testing.expectEqual(one.iterations[0], together.iterations[lane]);
        }
    };
}

/// Three supplies on voltage source `source`.
fn supplies(source: u32) [3]Point {
    var points: [3]Point = undefined;
    for (&points, [_]f64{ 0.9, 1.2, 1.05 }) |*point, volts| point.* = .{ .source = .from(source), .volts = volts };
    return points;
}

test "three supplies of a BSIM4 chain start together as they start alone" {
    // Oracle: each supply's own run, one lane at width 1 on one worker, bitwise. The
    // input at 0.55 V puts stages in their transition, where lanes settle after
    // different counts.
    var circuit = try circuits.cmosChain(testing.allocator, .bsim4va, .{ .stages = 12, .input_volts = 0.55, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    try expectLanesAlone(&circuit, &supplies(0));
}

test "three supplies of a BSIM4 chain with RC wires start together as they start alone" {
    // Oracle: each supply's own run, as above. Each stage's component holds its wire, so
    // the dense steps and the memo's boundaries are wider than one unknown.
    var circuit = try circuits.cmosChain(testing.allocator, .bsim4va, .{ .stages = 12, .segments = 3, .input_volts = 0.55, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    try expectLanesAlone(&circuit, &supplies(0));
}

test "three supplies of a BSIM4 grid on resistive meshes start together as they start alone" {
    // Oracle: each supply's own run, as above. The meshes are torn, and the rule that
    // tears them reads a probe: it may not read the other lanes'. Source 1 feeds the
    // supply mesh (`circuits.Feed.source`).
    var circuit = try circuits.cmosGrid(testing.allocator, .bsim4va, .{ .rows = 4, .stages = 4, .segments = 2, .input_volts = 0.55, .load_ohms = 1e3, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    try expectLanesAlone(&circuit, &supplies(1));
}

test "a lane with its own device beside lanes without starts as it starts alone" {
    // Oracle: each point's own run, as above. The memo does not speak for a lane whose
    // transistor differs from the circuit's; the lanes beside it keep theirs. At 0 V in,
    // the stages alternate between two levels and the memo copies most of them; at
    // mid-rail each stage differs.
    for ([_]f64{ 0, circuits.supply_volts / 2 }) |input_volts| {
        var circuit = try circuits.chain(testing.allocator, .{ .stages = 12, .input_volts = input_volts });
        defer circuit.deinit();
        const transistors: core.circuit.BatchId = .from(1);
        try testing.expectEqual(@as(usize, 12), circuit.batches[1].instance_count);
        try expectLanesAlone(&circuit, &.{ .{}, .{ .field = .{ .batch = transistors, .field = 0, .instance = 4, .value = 1e-4 } }, .{ .source = .from(0), .volts = 0.7 } });
    }
}
