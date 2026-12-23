//! Suite: a transient whose thin exact factor the workers of the run share
//! (`sparse_lu.lane_crew`), end to end: the bytes of one worker's run for any
//! number of them.
//! Cites: docs/DECISIONS.md SO9.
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
const tran = @import("analyses").Module(.tran);

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

const one_tran = [_]core.Query{.{ .analysis = run.tagOf("tran"), .params = 0 }};

// ---- private ----

/// One transient of a kicked ring of `stages` inverters, each wire ten segments long, on `workers` workers.
fn solve(arena: Allocator, stages: u32, end: f64, workers: u32) !run.Report {
    const gpa = testing.allocator;
    var ring = try circuits.ring(gpa, .{ .stages = stages, .segments = 10 });
    defer ring.deinit();
    const start = try circuits.kicked(arena, .{ .stages = stages, .segments = 10 }, circuits.supply_volts);
    const params: tran.Params = .{ .end = end, .print_step = 10e-12, .start = .{ .initial = start } };
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, 2);
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = &ring,
        .queries = &one_tran,
        .parameters = .{ .op = &.{.{}}, .tran = &.{params} },
        .machine = &machine,
    });
}

test "a transient whose workers share the thin factor publishes the bytes of one worker's" {
    // Oracle: the same run on one worker, which shares nothing, byte for byte, with its steps and iterations. 401
    // stages of ten segments, 4,400 unknowns, take some 40,000 operations a round: shared by two and
    // by four (`run.admission.lanesOf`).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const want = try solve(arena.allocator(), 401, 3e-11, 1);
    try testing.expectEqual(.complete, want.statuses[0]);
    try testing.expectEqual(plan.Ordering.independent_sets, want.plans[0].?.where.ordering);
    for ([_]u32{ 2, 3, 4 }) |workers| {
        const got = try solve(arena.allocator(), 401, 3e-11, workers);
        inline for (.{ "accepted", "rejected", "iterations" }) |count| try testing.expectEqual(@field(want.steps[0], count), @field(got.steps[0], count));
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(want.results[0].data), std.mem.sliceAsBytes(got.results[0].data));
    }
}
