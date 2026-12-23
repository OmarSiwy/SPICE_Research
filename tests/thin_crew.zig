//! Suite: transients whose thin exact factor the workers of the run share
//! (`sparse_lu.lane_crew`), end to end: the bytes of one worker's run for any
//! number of them, the plan's choice by counts, and the pin that overrides
//! it or is refused by name.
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
fn solve(arena: Allocator, stages: u32, end: f64, pins: plan.Overrides, workers: u32) !run.Report {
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
        .overrides = pins,
    });
}

test "a transient whose workers share the thin factor publishes the bytes of one worker's" {
    // Oracle: the same run with the factor pinned to one worker, byte for byte, with its steps
    // and iterations, on one worker and on more than there are parts. 77 stages of ten
    // segments, 848 unknowns, are cut for four at most.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const want = try solve(arena.allocator(), 77, 1e-10, .{ .thin_factor = .alone }, 1);
    try testing.expectEqual(.complete, want.statuses[0]);
    try testing.expectEqual(plan.ThinFactor.alone, want.plans[0].?.where.thin_factor);
    try testing.expect(want.steps[0].accepted >= 5);
    for ([_]u32{ 1, 2, 3, 6 }) |workers| {
        const got = try solve(arena.allocator(), 77, 1e-10, .{ .thin_factor = .shared }, workers);
        try testing.expectEqual(.complete, got.statuses[0]);
        try testing.expectEqual(plan.Ordering.independent_sets, got.plans[0].?.where.ordering);
        try testing.expectEqual(plan.ThinFactor.shared, got.plans[0].?.where.thin_factor);
        try testing.expectEqual(plan.Class.exact, got.plans[0].?.classOf(.thin_factor));
        inline for (.{ "accepted", "rejected", "iterations" }) |count| try testing.expectEqual(@field(want.steps[0], count), @field(got.steps[0], count));
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(want.results[0].data), std.mem.sliceAsBytes(got.results[0].data));
    }
}

test "the thin factor is shared where its counts repay the meetings, and a pin that cannot hold is refused by name" {
    // Oracle: the rule by hand (docs/DECISIONS.md SO9). 848 unknowns take under three
    // microseconds, less than the meetings: alone. 4,400 take four times what two workers save
    // at least: shared by two, and alone where one worker is all there is. A window solves steps side by side,
    // and minimum degree's factor has no plan to share: both pins are refused.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const small = try solve(arena.allocator(), 77, 1e-11, .{}, 2);
    try testing.expectEqual(plan.ThinFactor.alone, small.plans[0].?.where.thin_factor);
    const large = try solve(arena.allocator(), 401, 1e-11, .{}, 2);
    try testing.expectEqual(plan.ThinFactor.shared, large.plans[0].?.where.thin_factor);
    try testing.expectEqual(plan.Reason.shares_shorter, large.plans[0].?.reasonOf(.thin_factor));
    const one = try solve(arena.allocator(), 401, 1e-11, .{}, 1);
    try testing.expectEqual(plan.ThinFactor.alone, one.plans[0].?.where.thin_factor);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(one.results[0].data), std.mem.sliceAsBytes(large.results[0].data));
    for ([_]plan.Overrides{ .{ .thin_factor = .shared, .window = 4 }, .{ .thin_factor = .shared, .ordering = .minimum_degree } }) |pins| {
        const refused = try solve(arena.allocator(), 77, 1e-11, pins, 2);
        const why = refused.refusals[0].?.pin;
        try testing.expectEqual(plan.Field.thin_factor, why.field);
        try testing.expectEqual(error.PinNotApplicable, why.cause);
    }
}
