//! Suite: the workers a transient tries for each region of its step
//! (`exec.trial`) move no bit. The spine runs a chain of BSIM4 inverters on
//! a clock that jumps at random, so that the trial's choices are chance, and
//! on the host's own; each run gives the bytes of one worker.
//! Cites: docs/DECISIONS.md KR6.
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
const cards = @import("bench_cards");
const tran = @import("analyses").Module(.tran);
const Circuit = core.circuit.Circuit;

/// A host with no card and no measured row: its transients try their workers.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// BSIM4 inverters behind a pulse train; at any time most of them rest.
const shape: circuits.CmosChain = .{ .stages = 12, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters };
const params: tran.Params = .{ .end = 1.2e-9, .print_step = 20e-12 };

/// A clock that goes forward by chance, for any number of readers.
const Chance = struct {
    nanoseconds: std.atomic.Value(u64) = .init(0),
    seed: u64,

    fn now(chance: ?*anyopaque, _: std.Io.Clock) std.Io.Timestamp {
        const clock: *Chance = @ptrCast(@alignCast(chance.?));
        const at = clock.nanoseconds.load(.monotonic);
        const jump = std.hash.int(at ^ clock.seed) % 100_000;
        return .{ .nanoseconds = clock.nanoseconds.fetchAdd(jump, .monotonic) };
    }
};

// ---- private ----

fn session(arena: Allocator, io: std.Io, circuit: *const Circuit, pins: plan.Overrides, workers: u32) !run.Report {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .tran = &.{params} },
        .machine = &machine,
        .overrides = pins,
    });
    try testing.expectEqual(null, report.refusals[0]);
    try testing.expectEqual(.complete, report.statuses[0]);
    return report;
}

test "whatever the trial of workers chooses, a transient's bytes, steps and iterations are one worker's" {
    // Oracle: the run with `threads = 1`, which tries nothing; the seeds must between them
    // choose one worker and all of them for each region, or the test proves nothing.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    for ([_]plan.Overrides{ .{}, .{ .bypass = .budget }, .{ .linear = .held_factor }, .{ .bypass = .budget, .linear = .held_factor } }) |pins| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var alone = pins;
        alone.threads = 1;
        const want = try session(arena.allocator(), testing.io, &circuit, alone, 3);
        try testing.expectEqual(0, want.workers[0].trials);
        try testing.expectEqual(plan.Reason.pinned, want.plans[0].?.reasonOf(.threads));
        // A pool of one has nothing to try, and its plan does not say that it did.
        const single = try session(arena.allocator(), testing.io, &circuit, pins, 1);
        try testing.expectEqual(0, single.workers[0].trials);
        try testing.expectEqual(plan.Reason.unmeasured_default, single.plans[0].?.reasonOf(.threads));
        var one: exec.trial.Regions = @splat(false);
        var all: exec.trial.Regions = @splat(false);
        for (0..9) |seed| {
            var chance: Chance = .{ .seed = seed *% 0x9e3779b97f4a7c15 };
            var vtable = testing.io.vtable.*;
            vtable.now = Chance.now;
            // The last run is by the host's own clock.
            const io: std.Io = if (seed == 8) testing.io else .{ .userdata = &chance, .vtable = &vtable };
            const got = try session(arena.allocator(), io, &circuit, pins, 3);
            try testing.expectEqual(plan.Reason.tried_in_run, got.plans[0].?.reasonOf(.threads));
            try testing.expect(got.workers[0].trials >= 1);
            for (got.workers[0].chosen, &one, &all) |chosen, *some_one, *some_all| if (chosen) {
                some_all.* = true;
            } else {
                some_one.* = true;
            };
            inline for (.{ "accepted", "rejected", "iterations", "evaluations" }) |count| try testing.expectEqual(@field(want.steps[0], count), @field(got.steps[0], count));
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(want.results[0].data), std.mem.sliceAsBytes(got.results[0].data));
        }
        const held = pins.linear == .held_factor;
        for (one, all, std.enums.values(exec.trial.Region)) |some_one, some_all, region| {
            try testing.expect(some_all);
            // The factor follows the solve, which is tried where its work is shared out.
            try testing.expectEqual((region != .solve and region != .factor) or held, some_one);
        }
    }
}
