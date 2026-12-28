//! Items that do not read each other, handed to the workers of a pool one by
//! one: the instants of a noise in time, the sweeps of a batch. A context, a
//! count and what to do with one item in; every item done, each on a pool of
//! one, when it returns. What an item writes is its own, so its bytes do not
//! depend on who does it.
//! Cites: docs/DECISIONS.md P19 and P21.
//!
//! Contents:
//! - `pub fn each(gpa: Allocator, context: anytype, count: u32, job: anytype, comptime one: anytype) Allocator.Error!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const exec = @import("exec");

/// Calls `one(job, context, item)` for every item under `count`, the last
/// first: they cost the more the later they stand. With one worker, or for
/// one item, `context` is the caller's own; else its pool is the worker's
/// alone and its regions are charged to it. Errors: `OutOfMemory`, after
/// every item was tried.
pub fn each(gpa: Allocator, context: anytype, count: u32, job: anytype, comptime one: anytype) Allocator.Error!void {
    const workers = @min(count, context.pool.workerCount());
    if (workers <= 1) {
        for (0..count) |item| try one(job, context, item);
        return;
    }
    const Shared = struct {
        gpa: Allocator,
        context: @TypeOf(context),
        job: @TypeOf(job),
        /// The items nobody has taken: those under it.
        left: std.atomic.Value(u32),
        count: u32,
        failed: std.atomic.Value(bool) = .init(false),

        fn help(shared: *@This(), _: u32, worker: u32) void {
            shared.take(worker) catch shared.failed.store(true, .monotonic);
        }

        fn take(shared: *@This(), worker: u32) !void {
            var solo: exec.Pool = try .init(shared.gpa, shared.context.site.io, 1);
            defer solo.deinit(shared.gpa);
            var own = shared.context;
            own.pool = &solo;
            own.site.worker = worker;
            while (true) {
                const left = shared.left.fetchSub(1, .monotonic);
                if (left == 0 or left > shared.count) return;
                try one(shared.job, own, @as(usize, left - 1));
            }
        }
    };
    var shared: Shared = .{ .gpa = gpa, .context = context, .job = job, .left = .init(count), .count = count };
    context.pool.run(workers, &shared, Shared.help);
    if (shared.failed.load(.monotonic)) return error.OutOfMemory;
}
