//! The thread pool: a chunk count and a function in, that function run once
//! per chunk across a fixed set of workers out. Chunks are assigned to
//! workers as contiguous blocks by a pure function of the chunk count and
//! the worker count, and the caller folds per-chunk results in chunk order,
//! so a run gives the same bytes for 1 and N workers and a chunk's memory is
//! touched by one worker.
//! Cites: build brief 4.3 ("A staging cell is written and reduced by one
//! worker") and 4.10 ("Thread nondeterminism"). Gompute has no thread pool.
//!
//! Contents:
//! - `pub const Block = struct`: a contiguous range of chunks.
//! - `pub const Pool = struct`
//!     - `pub const InitError`
//!     - `pub fn init(gpa: Allocator, io: std.Io, worker_count: u32) InitError!Pool`
//!     - `pub fn deinit(pool: *Pool, gpa: Allocator) void`
//!     - `pub fn workerCount(pool: Pool) u32`
//!     - `pub fn run(pool: *Pool, chunk_count: u32, context: anytype, comptime function: anytype) void`
//! - `pub fn blockOf(worker: u32, active: u32, chunk_count: u32) Block`: the chunks one worker runs.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

/// A contiguous range of chunks, `first` up to but not including `end`.
pub const Block = struct { first: u32, end: u32 };

/// A fixed set of workers. The thread that calls `run` is worker 0; the
/// others are threads parked between runs. One run at a time: `run` is not
/// reentrant and two threads must not call it on one pool at once.
pub const Pool = struct {
    io: std.Io,
    /// The helper threads, workers 1 and up.
    threads: []std.Thread,
    shared: *Shared,

    /// Why `init` failed. Nothing is left running or allocated.
    pub const InitError = Allocator.Error || std.Thread.SpawnError;

    /// Starts `worker_count - 1` helper threads and parks them.
    /// Caller owns the pool and must `deinit` it with `gpa`. `io` must
    /// outlive the pool.
    /// Asserts that `worker_count >= 1`.
    pub fn init(gpa: Allocator, io: std.Io, worker_count: u32) InitError!Pool {
        assert(worker_count >= 1);
        const shared = try gpa.create(Shared);
        errdefer gpa.destroy(shared);
        shared.* = .{};

        const threads = try gpa.alloc(std.Thread, worker_count - 1);
        errdefer gpa.free(threads);

        var started: u32 = 0;
        errdefer stopHelpers(io, shared, threads[0..started]);
        for (threads, 1..) |*thread, worker| {
            thread.* = try std.Thread.spawn(.{}, helperMain, .{ io, shared, @as(u32, @intCast(worker)) });
            started += 1;
        }
        assert(started == worker_count - 1);
        return .{ .io = io, .threads = threads, .shared = shared };
    }

    /// Stops and joins every helper thread, in worker order, and frees the pool.
    /// Asserts that no run is in progress.
    pub fn deinit(pool: *Pool, gpa: Allocator) void {
        assert(pool.shared.pending.load(.acquire) == 0);
        stopHelpers(pool.io, pool.shared, pool.threads);
        gpa.free(pool.threads);
        gpa.destroy(pool.shared);
        pool.* = undefined;
    }

    /// Workers in this pool, the calling thread included.
    pub fn workerCount(pool: Pool) u32 {
        return @intCast(pool.threads.len + 1);
    }

    /// Calls `function(context, chunk, worker)` once for every chunk in
    /// `0 .. chunk_count` and returns when all calls have returned. Worker
    /// `w` runs the chunks of `blockOf(w, active, chunk_count)` in ascending
    /// order, where `active` is the smaller of the worker count and the
    /// chunk count. `context` is a single-item pointer; calls for different
    /// chunks run concurrently, so `function` may write only memory that
    /// belongs to its chunk or to its worker. One indirect call per worker
    /// per run; the helpers are woken only when more than one chunk exists.
    /// Asserts that no other run is in progress.
    pub fn run(pool: *Pool, chunk_count: u32, context: anytype, comptime function: anytype) void {
        const Context = @TypeOf(context);
        comptime assert(@typeInfo(Context) == .pointer);
        const shared = pool.shared;
        assert(shared.pending.load(.acquire) == 0);
        if (chunk_count == 0) return;

        const task: Task = .{ .context = @ptrCast(context), .call = &struct {
            fn call(erased: *const anyopaque, block: Block, worker: u32) void {
                const typed: Context = @ptrCast(@alignCast(@constCast(erased)));
                for (block.first..block.end) |chunk| function(typed, @as(u32, @intCast(chunk)), worker);
            }
        }.call };
        const active = @min(pool.workerCount(), chunk_count);
        if (active == 1) return task.call(task.context, blockOf(0, 1, chunk_count), 0);

        const helper_count: u32 = @intCast(pool.threads.len);
        shared.task = task;
        shared.chunk_count = chunk_count;
        shared.active = active;
        shared.pending.store(helper_count, .release);
        _ = shared.generation.fetchAdd(1, .release);
        pool.io.futexWake(u32, &shared.generation.raw, helper_count);

        task.call(task.context, blockOf(0, active, chunk_count), 0);

        // Every helper acknowledges every run, so none can carry a stale
        // generation into the next one.
        var left = shared.pending.load(.acquire);
        while (left != 0) : (left = shared.pending.load(.acquire)) {
            pool.io.futexWaitUncancelable(u32, &shared.pending.raw, left);
        }
        assert(shared.pending.load(.acquire) == 0);
    }
};

/// The function of one run, with its context erased: one indirect call per
/// worker per run.
const Task = struct {
    context: *const anyopaque,
    call: *const fn (context: *const anyopaque, block: Block, worker: u32) void,
};

/// What the caller and the helpers share. `task`, `chunk_count`, `active`
/// and `stop` are written by the caller before it bumps `generation` and read
/// by a helper after it sees the bump.
const Shared = struct {
    /// Bumped once per run and once at shutdown; helpers sleep on it.
    generation: std.atomic.Value(u32) = .init(0),
    /// Helpers that have not yet acknowledged the current run; the caller sleeps on it.
    pending: std.atomic.Value(u32) = .init(0),
    task: Task = undefined,
    chunk_count: u32 = 0,
    active: u32 = 0,
    stop: bool = false,
};

/// The chunks worker `worker` runs when `chunk_count` chunks are split among
/// `active` workers: block sizes differ by at most one, and the blocks tile
/// `0 .. chunk_count` in worker order.
/// Asserts that `worker < active`.
pub fn blockOf(worker: u32, active: u32, chunk_count: u32) Block {
    assert(worker < active);
    const first = @as(u64, worker) * chunk_count / active;
    const end = (@as(u64, worker) + 1) * chunk_count / active;
    assert(first <= end);
    assert(end <= chunk_count);
    return .{ .first = @intCast(first), .end = @intCast(end) };
}

comptime {
    assert(@sizeOf(Block) == 8);
}

// ---- private ----

/// The life of helper `worker`: sleep until the generation moves, run this
/// worker's block if it has one, acknowledge, repeat until told to stop.
fn helperMain(io: std.Io, shared: *Shared, worker: u32) void {
    assert(worker >= 1);
    var seen: u32 = 0;
    while (true) {
        var generation = shared.generation.load(.acquire);
        while (generation == seen) : (generation = shared.generation.load(.acquire)) {
            io.futexWaitUncancelable(u32, &shared.generation.raw, seen);
        }
        seen = generation;
        if (shared.stop) return;
        if (worker < shared.active) {
            shared.task.call(shared.task.context, blockOf(worker, shared.active, shared.chunk_count), worker);
        }
        if (shared.pending.fetchSub(1, .release) == 1) io.futexWake(u32, &shared.pending.raw, 1);
    }
}

/// Tells `threads` to stop and joins them in worker order.
fn stopHelpers(io: std.Io, shared: *Shared, threads: []const std.Thread) void {
    shared.stop = true;
    _ = shared.generation.fetchAdd(1, .release);
    io.futexWake(u32, &shared.generation.raw, std.math.maxInt(u32));
    for (threads) |thread| thread.join();
}

// ---- tests ----

const testing = std.testing;

test blockOf {
    // Oracle: counting. For every split the blocks must tile 0 .. chunk_count in worker
    // order with sizes that differ by at most one.
    for (1..9) |active| for (0..40) |chunk_count| {
        var next: u32 = 0;
        var smallest: u32 = std.math.maxInt(u32);
        var largest: u32 = 0;
        for (0..active) |worker| {
            const block = blockOf(@intCast(worker), @intCast(active), @intCast(chunk_count));
            try testing.expectEqual(next, block.first);
            next = block.end;
            smallest = @min(smallest, block.end - block.first);
            largest = @max(largest, block.end - block.first);
        }
        try testing.expectEqual(@as(u32, @intCast(chunk_count)), next);
        try testing.expect(largest - smallest <= 1);
    };
}

test "Pool.run runs every chunk once, on contiguous blocks of workers, run after run" {
    // Oracle: a visit count per chunk (all ones) and the worker recorded per chunk
    // (non-decreasing, starting at 0, below the worker count). Repeating with changing
    // chunk counts catches a helper that carries one run's state into the next.
    const gpa = testing.allocator;
    const chunks_max = 23;
    const Record = struct { visits: [chunks_max]u32, worker_of: [chunks_max]u32 };
    for ([_]u32{ 1, 2, 3, 4 }) |worker_count| {
        var pool: Pool = try .init(gpa, testing.io, worker_count);
        defer pool.deinit(gpa);
        try testing.expectEqual(worker_count, pool.workerCount());
        for (0..60) |round| {
            const chunk_count: u32 = @intCast((round * 7) % (chunks_max + 1));
            var record: Record = .{ .visits = @splat(0), .worker_of = @splat(0) };
            pool.run(chunk_count, &record, struct {
                fn chunk(r: *Record, index: u32, worker: u32) void {
                    r.visits[index] += 1;
                    r.worker_of[index] = worker;
                }
            }.chunk);
            for (0..chunks_max) |index| {
                try testing.expectEqual(@as(u32, @intFromBool(index < chunk_count)), record.visits[index]);
            }
            for (0..chunk_count) |index| {
                try testing.expect(record.worker_of[index] < worker_count);
                if (index == 0) try testing.expectEqual(@as(u32, 0), record.worker_of[0]);
                if (index > 0) try testing.expect(record.worker_of[index] >= record.worker_of[index - 1]);
            }
        }
    }
}

test "Pool.init leaks nothing and leaves no thread when an allocation fails" {
    // Oracle: std.testing.checkAllAllocationFailures, which fails each allocation in turn.
    try testing.checkAllAllocationFailures(testing.allocator, initAndDeinit, .{});
}

fn initAndDeinit(gpa: Allocator) !void {
    var pool: Pool = try .init(gpa, testing.io, 3);
    defer pool.deinit(gpa);
}
