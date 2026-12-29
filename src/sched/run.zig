//! Running a schedule: a schedule, a pool and the caller's function in;
//! every batch run, and one outcome per lane out. Waves run in order. The
//! batches of one wave run at once, one per worker, when there are at least
//! as many as workers; otherwise one after another, each with the whole
//! pool for its own kernels, so a single large batch still uses every core.
//! A lane is cancelled when one of its own prerequisites did not complete,
//! and for no other reason: a lane that fails leaves its batch-mates and
//! their dependents alone.
//! Cites: build brief 4.8 ("Shared prerequisites ... run once",
//! "independent rows run in parallel", "One job and N jobs give the same
//! bytes"); ESpice `session_sched.zig` (`settle`, `settlePeers`, `follow`)
//! and `15-design-sweeps.md` section 7, rules 1 to 4 (docs/PROVENANCE.md).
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

/// Runs the schedule and fills `outcomes`, one per lane in execution order
/// (`outcomes[schedule.laneOf(query)]` is the outcome of `query`).
///
/// `runBatch(context, batch, lane_outcomes, worker, whole_pool)` is called
/// once per batch.
/// `lane_outcomes[i]` belongs to `batch.lanes[i]`: on entry it is
/// `.pending` (run the lane) or `.cancelled` (skip it), and the function
/// must leave every pending one `.complete` or `.failed`; it may write only
/// `lane_outcomes` and memory that belongs to its batch's rows or to its
/// worker, and may read anything an earlier wave wrote. `whole_pool` is
/// `pool` when the batch has it to itself (worker 0 runs it outside any
/// `pool.run`), and null when batches run at once, this one on worker
/// `worker` alone. Under those rules, and with the pool's fixed-order
/// folds, the bytes written do not depend on the worker count.
///
/// Asserts that `outcomes` has one element per row of the schedule, and
/// that `runBatch` left no lane pending.
pub fn run(
    schedule: *const Schedule,
    pool: *exec.Pool,
    outcomes: []Status,
    context: anytype,
    comptime runBatch: anytype,
) void {
    assert(outcomes.len == schedule.queryCount());
    @memset(outcomes, .pending);

    const Steps = struct {
        schedule: *const Schedule,
        outcomes: []Status,
        context: @TypeOf(context),
        first_batch: u32,

        fn batch(steps: *const @This(), index: u32, worker: u32, whole_pool: ?*exec.Pool) void {
            const id = steps.first_batch + index;
            const view: Batch = steps.schedule.batch(.from(id));
            const first_lane = steps.schedule.batch_starts[id];
            runBatch(steps.context, view, steps.outcomes[first_lane..][0..view.lanes.len], worker, whole_pool);
        }
    };

    for (0..schedule.waveCount()) |wave_index| {
        const block = schedule.wave(@intCast(wave_index));
        const first_lane = schedule.batch_starts[block.first];
        const end_lane = schedule.batch_starts[block.end];
        assert(block.end > block.first);

        // Every prerequisite sits in an earlier wave, so its outcome is final.
        for (schedule.lanes[first_lane..end_lane], outcomes[first_lane..end_lane]) |lane, *outcome| {
            for (schedule.prerequisitesOf(lane)) |needed| {
                const needed_outcome = outcomes[schedule.laneOf(needed)];
                assert(needed_outcome != .pending);
                if (needed_outcome != .complete) outcome.* = .cancelled;
            }
        }

        const steps: Steps = .{
            .schedule = schedule,
            .outcomes = outcomes,
            .context = context,
            .first_batch = block.first,
        };
        spread(pool, block.end - block.first, &steps, Steps.batch);
        if (std.debug.runtime_safety) for (outcomes[first_lane..end_lane]) |outcome| assert(outcome != .pending);
    }
}

// ---- private ----

/// Calls `step(context, index, worker, whole_pool)` for every index below
/// `count`: at once across the pool, one per worker and with no pool, when
/// there are at least as many steps as workers; otherwise one after another
/// on the calling thread, each with the whole pool.
fn spread(pool: *exec.Pool, count: u32, context: anytype, comptime step: anytype) void {
    const Context = @TypeOf(context);
    comptime assert(@typeInfo(Context) == .pointer);
    // Side by side they took as long on an op-amp, whose transient is nine tenths, and 1.19 times as long on a clock tree (four cores, 29 December 2026).
    if (count < pool.workerCount()) {
        for (0..count) |index| step(context, @intCast(index), 0, pool);
        return;
    }
    assert(count >= 1);
    pool.run(count, context, struct {
        fn one(steps: Context, index: u32, worker: u32) void {
            step(steps, index, worker, null);
        }
    }.one);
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
    const first = requests.request(.{ .analysis = 0, .params = 0 });
    const second = requests.request(.{ .analysis = 0, .params = 1 });
    _ = requests.request(.{ .analysis = 0, .params = 2 });
    requests.depend(first, second);
    var schedule: Schedule = try .build(gpa, &requests, .{ .analysis_count = 1, .lanes_max = 1 });
    defer schedule.deinit();
    var pool: exec.Pool = try .init(gpa, std.testing.io, 2);
    defer pool.deinit(gpa);

    const Seen = struct {
        order: [3]u32 = @splat(std.math.maxInt(u32)),

        fn runBatch(seen: *@This(), batch: Batch, lane_outcomes: []Status, worker: u32, whole_pool: ?*exec.Pool) void {
            _ = worker;
            _ = whole_pool;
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
