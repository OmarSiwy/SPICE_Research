//! Running a schedule: a schedule, a pool and the caller's batch function
//! in; one outcome per lane out. Waves run in order; the batches of a wave
//! run at once across the pool. A lane is cancelled when one of its own
//! prerequisites did not complete, and for no other reason: a lane that
//! fails leaves its batch-mates and their dependents alone.
//! Cites: build brief 4.8 ("independent rows run in parallel", "One job and
//! N jobs give the same bytes"); ESpice `session_sched.zig` (`settle`,
//! `settlePeers`, `follow`) and `15-design-sweeps.md` section 7, rules 2 to 4
//! (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const Status = enum(u8)`: the outcome of one lane.
//! - `pub fn run(schedule: *const Schedule, pool: *exec.Pool, outcomes: []Status, context: anytype, comptime runBatch: anytype) void`

const std = @import("std");
const assert = std.debug.assert;
const exec = @import("exec");
const scheduling = @import("schedule.zig");
const Schedule = scheduling.Schedule;
const Batch = scheduling.Batch;

/// The outcome of one lane.
pub const Status = enum(u8) {
    /// Not run yet. No lane is left pending when `run` returns.
    pending,
    /// The lane ran and published its result.
    complete,
    /// The lane ran and did not converge or could not start.
    failed,
    /// A prerequisite of the lane did not complete, so it never ran.
    cancelled,
};

/// Runs every batch of `schedule` and fills `outcomes`, one per lane in
/// execution order (`outcomes[schedule.laneOf(query)]` is the outcome of
/// `query`).
///
/// `runBatch(context, batch, lane_outcomes, worker)` is called once per
/// batch, from worker `worker` of `pool`. `lane_outcomes[i]` belongs to
/// `batch.lanes[i]`: on entry it is `.pending` (run the lane) or
/// `.cancelled` (skip it), and the function must leave every pending one
/// `.complete` or `.failed`. Batches of one wave run concurrently, so the
/// function may write only `lane_outcomes` and memory that belongs to its
/// batch's rows or to its worker; it may read anything an earlier wave wrote.
/// Under that rule the bytes it writes do not depend on the worker count.
///
/// Asserts that `outcomes` has one element per row of the schedule, and
/// that `runBatch` left no lane pending.
pub fn run(schedule: *const Schedule, pool: *exec.Pool, outcomes: []Status, context: anytype, comptime runBatch: anytype) void {
    assert(outcomes.len == schedule.queryCount());
    @memset(outcomes, .pending);

    const Wave = struct {
        schedule: *const Schedule,
        first_batch: u32,
        outcomes: []Status,
        context: @TypeOf(context),

        fn runChunk(wave: *const @This(), chunk: u32, worker: u32) void {
            const index = wave.first_batch + chunk;
            const batch: Batch = wave.schedule.batch(.from(index));
            const first_lane = wave.schedule.batch_starts[index];
            runBatch(wave.context, batch, wave.outcomes[first_lane..][0..batch.lanes.len], worker);
        }
    };

    for (0..schedule.waveCount()) |wave_index| {
        const block = schedule.wave(@intCast(wave_index));
        const first_lane = schedule.batch_starts[block.first];
        const end_lane = schedule.batch_starts[block.end];

        // Every prerequisite sits in an earlier wave, so its outcome is final.
        for (schedule.lanes[first_lane..end_lane], outcomes[first_lane..end_lane]) |lane, *outcome| {
            for (schedule.prerequisitesOf(lane)) |needed| {
                const needed_outcome = outcomes[schedule.laneOf(needed)];
                assert(needed_outcome != .pending);
                if (needed_outcome != .complete) outcome.* = .cancelled;
            }
        }

        const wave: Wave = .{ .schedule = schedule, .first_batch = block.first, .outcomes = outcomes, .context = context };
        pool.run(block.end - block.first, &wave, Wave.runChunk);
        for (outcomes[first_lane..end_lane]) |outcome| assert(outcome != .pending);
    }
}

// ---- tests ----

const Requests = @import("requests.zig").Requests;

test run {
    // Oracle: a hand-worked session. Row 1 needs row 0; row 2 stands alone. With every
    // lane completing, the batch function must see row 0 before row 1 and all three
    // outcomes must be complete.
    const gpa = std.testing.allocator;
    var requests: Requests = try .init(gpa, .{ .queries_max = 3, .edges_max = 1 });
    defer requests.deinit(gpa);
    const first = requests.request(.{ .query = .{ .analysis = 0, .params = 0 } });
    const second = requests.request(.{ .query = .{ .analysis = 0, .params = 1 } });
    _ = requests.request(.{ .query = .{ .analysis = 0, .params = 2 } });
    requests.depend(first, second);
    var schedule: Schedule = try .build(gpa, &requests, .{ .forms_lane_batches = &.{false} });
    defer schedule.deinit();
    var pool: exec.Pool = try .init(gpa, std.testing.io, 2);
    defer pool.deinit(gpa);

    const Seen = struct {
        order: [3]u32 = @splat(std.math.maxInt(u32)),

        fn runBatch(seen: *@This(), batch: Batch, lane_outcomes: []Status, worker: u32) void {
            _ = worker;
            for (batch.lanes, lane_outcomes) |lane, *outcome| {
                // The wave is the only clock a batch function may read: row 1 sees row 0 done.
                seen.order[lane.index()] = if (lane.index() == 1) seen.order[0] + 1 else 0;
                outcome.* = .complete;
            }
        }
    };
    var seen: Seen = .{};
    var outcomes: [3]Status = undefined;
    run(&schedule, &pool, &outcomes, &seen, Seen.runBatch);

    try std.testing.expectEqualSlices(u32, &.{ 0, 1, 0 }, &seen.order);
    try std.testing.expectEqualSlices(Status, &.{ .complete, .complete, .complete }, &outcomes);
}
