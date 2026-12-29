//! The team: a chunk count and a function in, that function run once per
//! chunk across a fixed set of workers out. The workers stay awake between
//! runs that follow each other closely (`flag.Patience`), so a run costs
//! about a barrier, and a run whose chunks are a whole analysis's lanes is
//! the one parallel region of that analysis: a chunk may be a range of
//! devices or a whole lane, whose owner meets the others through flags
//! (`flag.Flag`). Chunks are assigned to workers as contiguous blocks by a
//! pure function of the chunk count and the worker count, and the caller
//! folds per-chunk results in chunk order, so a run gives the same bytes for
//! 1 and N workers and a chunk's memory is touched by one worker.
//!
//! A run is one barrier in two halves. The caller, worker 0, writes the task
//! and releases it with one word a group of eight workers (a cache shared
//! on the parts we know); each worker with a block runs it and raises its
//! own flag; the first of each group gathers its group, and worker 0 the
//! groups. A worker without a block is neither waited for nor woken, and a
//! block whose worker has not come by the time the caller is done with its
//! own (the host runs something else on that core) the caller runs in its
//! place: it waits only for workers that entered.
//! Cites: build brief 4.3 ("A staging cell is written and reduced by one
//! worker") and 4.10 ("Thread nondeterminism"); round 5 `runtime` (R1, R9
//! and the two-level barrier, 0.90 us at 16 workers on real cores); ESpice
//! `src/core/par_eval.zig` and `par_lanes.zig` (only helpers that entered are
//! awaited, an epoch keeps stale runs out; docs/PROVENANCE.md). Gompute has
//! no thread pool.
//!
//! Contents:
//! - `pub const Block = struct`: a contiguous range of chunks.
//! - `pub const Pool = struct`
//!     - `pub const InitError`
//!     - `pub fn init(gpa: Allocator, io: std.Io, worker_count: u32) InitError!Pool`
//!     - `pub fn deinit(pool: *Pool, gpa: Allocator) void`
//!     - `pub fn first(pool: Pool, worker_count: u32) Pool`
//!     - `pub fn workerCount(pool: Pool) u32`
//!     - `pub fn near(pool: Pool) ?u32`
//!     - `pub fn awake(pool: Pool) bool`
//!     - `pub fn run(pool: *Pool, chunk_count: u32, context: anytype, comptime function: anytype) void`
//! - `pub fn blockOf(worker: u32, active: u32, chunk_count: u32) Block`: the chunks one worker runs.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const flags = @import("flag.zig");
const Flag = flags.Flag;

/// A contiguous range of chunks, `first` up to but not including `end`.
pub const Block = struct { first: u32, end: u32 };

/// A fixed set of workers. The thread that calls `run` is worker 0. One run
/// at a time: `run` is not reentrant and two threads must not call it on one
/// pool at once, except on a pool of one worker, which holds nothing between
/// calls and may serve any number of threads.
pub const Pool = struct {
    io: std.Io,
    /// The helper threads, workers 1 and up.
    threads: []std.Thread,
    shared: *Shared,

    /// Why `init` failed. Nothing is left running or allocated.
    pub const InitError = Allocator.Error || std.Thread.SpawnError;

    /// Starts `worker_count - 1` helper threads. Between runs they poll for
    /// a short while where the process may use a core for each worker, then
    /// sleep; with more workers than cores they sleep at once.
    /// Caller owns the pool and must `deinit` it with `gpa`. `io` must
    /// outlive the pool.
    /// Asserts that `worker_count` is between 1 and `workers_max`.
    pub fn init(gpa: Allocator, io: std.Io, worker_count: u32) InitError!Pool {
        assert(worker_count >= 1);
        assert(worker_count <= workers_max);
        const shared = try gpa.create(Shared);
        errdefer gpa.destroy(shared);
        shared.* = .{ .awake = worker_count == 1 or worker_count <= flags.coresAllowed(io) };
        if (worker_count > 1 and shared.awake) shared.near = flags.nearHere(io);
        shared.groups = try gpa.alloc(Group, @divCeil(worker_count, group_size));
        errdefer gpa.free(shared.groups);
        @memset(shared.groups, .{});
        shared.members = try gpa.alloc(Member, worker_count);
        errdefer gpa.free(shared.members);
        @memset(shared.members, .{});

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
        assert(!pool.shared.running);
        stopHelpers(pool.io, pool.shared, pool.threads);
        gpa.free(pool.threads);
        gpa.free(pool.shared.members);
        gpa.free(pool.shared.groups);
        gpa.destroy(pool.shared);
        pool.* = undefined;
    }

    /// The first `worker_count` workers of this pool as a pool of their own:
    /// its runs leave the others asleep. A view: it starts no thread, must
    /// not be deinitialised or outlive `pool`, and the two never run at once.
    /// Asserts that `pool` has that many workers.
    pub fn first(pool: Pool, worker_count: u32) Pool {
        assert(worker_count >= 1);
        assert(worker_count <= pool.workerCount());
        return .{ .io = pool.io, .threads = pool.threads[0 .. worker_count - 1], .shared = pool.shared };
    }

    /// Workers in this pool, the calling thread included.
    pub fn workerCount(pool: Pool) u32 {
        return @intCast(pool.threads.len + 1);
    }

    /// The cores that share a last-level cache, where there are several such
    /// caches: the helpers of a pool, or a view, of no more workers follow the
    /// caller from one to another (DECISIONS KR8). Null where nobody is kept anywhere.
    pub fn near(pool: Pool) ?u32 {
        return if (pool.shared.near) |known| known.cores else null;
    }

    /// Whether a worker may poll while it waits for another (`Flag.wait`):
    /// the process may use a core for each.
    pub fn awake(pool: Pool) bool {
        return pool.shared.awake;
    }

    /// Calls `function(context, chunk, worker)` once for every chunk in
    /// `0 .. chunk_count` and returns when all calls have returned. Worker
    /// `w` runs the chunks of `blockOf(w, active, chunk_count)` in ascending
    /// order, where `active` is the smaller of the worker count and the
    /// chunk count. `context` is a single-item pointer; calls for different
    /// chunks run concurrently, so `function` may write only memory that
    /// belongs to its chunk or to its worker, or that a flag hands over. One
    /// indirect call per worker per run; only workers with a chunk take part.
    /// Asserts that no other run is in progress.
    pub fn run(pool: *Pool, chunk_count: u32, context: anytype, comptime function: anytype) void {
        const Context = @TypeOf(context);
        comptime assert(@typeInfo(Context) == .pointer);
        // A run of one chunk, as every pass over a small circuit is, is a call where it stands.
        if (chunk_count <= 1) return for (0..chunk_count) |_| function(context, @as(u32, 0), @as(u32, 0));

        const task: Task = .{ .context = @ptrCast(@constCast(context)), .call = &struct {
            fn call(erased: *anyopaque, block: Block, worker: u32) void {
                const typed: Context = @ptrCast(@alignCast(erased));
                for (block.first..block.end) |chunk| function(typed, @as(u32, @intCast(chunk)), worker);
            }
        }.call };
        const active = @min(pool.workerCount(), chunk_count);
        if (active == 1) return task.call(task.context, blockOf(0, 1, chunk_count), 0);
        const shared = pool.shared;
        assert(!shared.running);
        shared.running = true;
        defer shared.running = false;
        if (shared.word.run % runs_a_look == 0 and pool.workerCount() <= pool.near() orelse 0) shared.follow(pool.io);
        shared.task = task;
        shared.chunk_count = chunk_count;
        shared.release(pool.io, active);
        task.call(task.context, blockOf(0, active, chunk_count), 0);
        // Down, so a group's members are seen to before its gatherer.
        var worker = active - 1;
        while (worker > 0) : (worker -= 1) {
            if (shared.members[worker].done.load() < shared.word.run) shared.take(pool.io, worker, shared.word, .caller);
        }
        shared.gather(pool.io, 0, active);
    }
};

/// The most workers a pool may have: what `Word.active` counts.
const workers_max = std.math.maxInt(u16);

/// Runs between two looks at where the caller is: a system call for some hundreds of microseconds of work.
const runs_a_look = 64;

/// Workers that share one release word and one gatherer: a core complex of
/// the EPYC parts, and what the barrier was measured with.
const group_size = 8;

/// The function of one run, with its context erased: one indirect call per
/// worker per run.
const Task = struct {
    /// Never const: a worker may write a field of its context, and Zig tells LLVM that nothing is written through a const
    /// parameter. In ReleaseFast the caller then took the field for what it had been (`Topology.buildOn`, 25 December 2026).
    context: *anyopaque,
    call: *const fn (context: *anyopaque, block: Block, worker: u32) void,
};

/// One release: which run it is and how many workers take part, in one
/// atomic word, so a worker without a block reads nothing else of the run.
const Word = packed struct(u64) { active: u16 = 0, run: u48 = 0 };

/// The release word of a group, alone on its cache lines.
const Group = struct { word: std.atomic.Value(u64) align(flags.line_pair) = .init(0) };

/// One worker's own words. A helper sleeps on `asleep`, so a release wakes
/// the helpers it needs and no other in their group.
const Member = struct {
    /// Raised by the worker when its block, and its group's, are done.
    done: Flag = .{},
    /// The last run whose block of this worker's a thread has taken: the
    /// worker itself, or the caller in its place.
    entered: std.atomic.Value(u64) align(flags.line_pair) = .init(0),
    asleep: std.atomic.Value(u32) align(flags.line_pair) = .init(0),
    /// The last `Shared.place` this helper moved to; its own.
    place: u32 = 0,
};

/// What the caller and the helpers share. `task`, `chunk_count`, `near`, `place` and `stop`
/// are written by the caller before it releases a run and read only by the
/// helpers that take part in it, whom the caller waits for before it writes again.
const Shared = struct {
    awake: bool,
    groups: []Group = &.{},
    /// One per worker.
    members: []Member = &.{},
    /// The last word released; the caller's own.
    word: Word = .{},
    running: bool = false,
    stop: bool = false,
    task: Task = undefined,
    chunk_count: u32 = 0,
    /// The cores beside the caller, and how many times helpers were sent there: at 0 they are free.
    near: ?flags.Near = null,
    place: u32 = 0,

    /// Looks where the caller runs, and sends the helpers there the first time and when that is another last-level cache.
    fn follow(shared: *Shared, io: std.Io) void {
        const known = if (shared.near) |*known| known else return;
        const processor = flags.processorNow() orelse return;
        if (known.processors[processor / @bitSizeOf(usize)] >> @intCast(processor % @bitSizeOf(usize)) & 1 == 0) {
            shared.near = flags.nearOf(io, processor) orelse return;
        } else if (shared.place != 0) return;
        shared.place += 1;
    }

    /// Moves helper `worker`, the calling thread, beside the caller if it was sent there and has not gone yet.
    fn join(shared: *Shared, worker: u32) void {
        const known = if (shared.near) |*known| known else return;
        const place = &shared.members[worker].place;
        if (worker >= known.cores or place.* == shared.place) return;
        place.* = shared.place;
        // Refused, it costs time and nothing else.
        std.os.linux.sched_setaffinity(0, &known.processors) catch {};
    }

    /// Starts a run of the workers `0 .. active`: a new word to each of
    /// their groups, and a wake to each that sleeps.
    fn release(shared: *Shared, io: std.Io, active: u32) void {
        assert(active >= 2);
        assert(active <= shared.members.len);
        shared.word = .{ .active = @intCast(active), .run = shared.word.run + 1 };
        for (shared.groups[0..@divCeil(active, group_size)]) |*group| group.word.store(@bitCast(shared.word), .seq_cst);
        // Stores and loads are in one total order with the helper's
        // (`helperMain`): it sees the word, or its sleep is seen here.
        for (shared.members[1..active]) |*member| {
            if (member.asleep.load(.seq_cst) == 0) continue;
            member.asleep.store(0, .seq_cst);
            io.futexWake(u32, &member.asleep.raw, 1);
        }
    }

    /// Runs `worker`'s block of the run `word` and reports it, unless another
    /// thread took it already. A thread that comes late, with a word from an
    /// earlier run, takes nothing: every block of that run was taken.
    fn take(shared: *Shared, io: std.Io, worker: u32, word: Word, by: enum { helper, caller }) void {
        const entered = &shared.members[worker].entered;
        const before = entered.load(.monotonic);
        if (before >= word.run) return;
        if (entered.cmpxchgStrong(before, word.run, .acquire, .monotonic) != null) return;
        // Entered, so the caller waits, and changes nothing that is read here.
        if (by == .helper) shared.join(worker);
        shared.task.call(shared.task.context, blockOf(worker, word.active, shared.chunk_count), worker);
        shared.gather(io, worker, word.active);
    }

    /// Worker `worker`'s end of the run of the workers `0 .. active`: the
    /// first of a group waits for its group, worker 0 then for the groups,
    /// and every other raises its flag.
    fn gather(shared: *Shared, io: std.Io, worker: u32, active: u32) void {
        assert(worker < active);
        const round: u64 = shared.word.run;
        if (worker % group_size == 0) {
            for (shared.members[worker + 1 .. @min(active, worker + group_size)]) |*member| member.done.wait(io, shared.awake, round);
        }
        if (worker != 0) return shared.members[worker].done.raise(io, round);
        var leader: u32 = group_size;
        while (leader < active) : (leader += group_size) shared.members[leader].done.wait(io, shared.awake, round);
    }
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
    assert(@sizeOf(Group) == flags.line_pair);
    assert(@sizeOf(Member) == 3 * flags.line_pair);
}

// ---- private ----

/// The life of helper `worker`: wait for a run it takes part in, run its
/// block, report it, repeat until told to stop.
fn helperMain(io: std.Io, shared: *Shared, worker: u32) void {
    assert(worker >= 1);
    const group = &shared.groups[worker / group_size];
    const asleep = &shared.members[worker].asleep;
    var seen: u64 = 0;
    while (true) {
        var patience: flags.Patience = .{};
        var word: Word = undefined;
        while (true) {
            const now = group.word.load(.acquire);
            word = @bitCast(now);
            if (now != seen) {
                seen = now;
                if (worker < word.active) break;
                continue;
            }
            if (patience.staysAwake(io, shared.awake)) continue;
            asleep.store(1, .seq_cst);
            if (group.word.load(.seq_cst) == seen) io.futexWaitUncancelable(u32, &asleep.raw, 1) else asleep.store(0, .seq_cst);
        }
        if (shared.stop) return;
        shared.take(io, worker, word, .helper);
    }
}

/// Tells `threads`, the first helpers, to stop and joins them in worker order.
fn stopHelpers(io: std.Io, shared: *Shared, threads: []const std.Thread) void {
    if (threads.len == 0) return;
    shared.stop = true;
    shared.release(io, @intCast(threads.len + 1));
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

test "a run wakes the helpers that have a chunk and no other" {
    // Oracle: the sleep word of a helper, which only a release that needs it clears. The
    // third worker sleeps through runs of two chunks and takes part in the first of three.
    const gpa = testing.allocator;
    var pool: Pool = try .init(gpa, testing.io, 3);
    defer pool.deinit(gpa);
    const asleep = &pool.shared.members[2].asleep;
    while (asleep.load(.seq_cst) == 0) std.Thread.yield() catch {};
    var visits: [3]u32 = @splat(0);
    const visit = struct {
        fn chunk(seen: *[3]u32, index: u32, _: u32) void {
            seen[index] += 1;
        }
    }.chunk;
    for (0..20) |_| {
        pool.run(2, &visits, visit);
        try testing.expectEqual(@as(u32, 1), asleep.load(.seq_cst));
    }
    pool.run(3, &visits, visit);
    try testing.expectEqualSlices(u32, &.{ 21, 21, 1 }, &visits);
    // The first two as a pool of their own: three chunks, and the third worker takes none.
    var two = pool.first(2);
    const before = pool.shared.members[2].entered.load(.seq_cst);
    two.run(3, &visits, visit);
    try testing.expectEqualSlices(u32, &.{ 22, 22, 2 }, &visits);
    try testing.expectEqual(before, pool.shared.members[2].entered.load(.seq_cst));
}

test "a helper that fits beside the caller goes where the caller's place is, each time it changes" {
    // Oracle: the kernel, asked by the helper where it runs. The places are single processors named by hand,
    // until a look (`runs_a_look`) finds the caller elsewhere and names its own.
    const gpa = testing.allocator;
    var pool: Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    var allowed: std.os.linux.cpu_set_t = @splat(0);
    _ = std.os.linux.sched_getaffinity(0, @sizeOf(std.os.linux.cpu_set_t), &allowed);
    const nowhere = std.math.maxInt(usize);
    for ([2]usize{ @ctz(allowed[0]), 63 - @clz(allowed[0]) }) |processor| {
        pool.shared.near = .{ .processors = @splat(0), .cores = 2 };
        pool.shared.near.?.processors[0] = @as(usize, 1) << @intCast(processor);
        pool.shared.place += 1;
        var seen: std.atomic.Value(usize) = .init(nowhere);
        pool.run(2, &seen, struct {
            fn chunk(at: *std.atomic.Value(usize), index: u32, _: u32) void {
                if (index == 1) return at.store(flags.processorNow() orelse nowhere, .release);
                // The caller waits inside its own block, so the helper runs its own: ten seconds, then the caller takes that too.
                const began: std.Io.Timestamp = .now(testing.io, .awake);
                while (at.load(.acquire) == nowhere and began.durationTo(.now(testing.io, .awake)).nanoseconds < 10 * std.time.ns_per_s) std.Thread.yield() catch {};
            }
        }.chunk);
        if (pool.shared.members[1].place != pool.shared.place) return error.HelperNeverCame;
        try testing.expect(pool.shared.near.?.processors[0] >> @intCast(seen.raw) & 1 == 1);
    }
}

test "the caller runs the blocks of helpers that never came" {
    // Oracle: a visit count per chunk, on a team of eleven whose ten helper threads do not
    // exist: a caller that waited for them would never return.
    const gpa = testing.allocator;
    var shared: Shared = .{ .awake = false, .groups = undefined, .members = undefined };
    shared.groups = try gpa.alloc(Group, 2);
    defer gpa.free(shared.groups);
    @memset(shared.groups, .{});
    shared.members = try gpa.alloc(Member, 11);
    defer gpa.free(shared.members);
    @memset(shared.members, .{});
    var absent: [10]std.Thread = undefined;
    var pool: Pool = .{ .io = testing.io, .threads = &absent, .shared = &shared };
    var visits: [30]u32 = @splat(0);
    for (0..3) |_| pool.run(30, &visits, struct {
        fn chunk(seen: *[30]u32, index: u32, _: u32) void {
            seen[index] += 1;
        }
    }.chunk);
    for (visits) |count| try testing.expectEqual(@as(u32, 3), count);
}

test "workers more than a group of eight meet in every run" {
    // Oracle: a count per chunk, each written by one worker without an atomic and summed
    // by the caller after each run: a run that returned early would miss an addition.
    const gpa = testing.allocator;
    var pool: Pool = try .init(gpa, testing.io, 19);
    defer pool.deinit(gpa);
    var counts: [19]u64 = @splat(0);
    for (1..200) |round| {
        const active: u32 = @intCast(1 + round * 7 % 19);
        pool.run(active, &counts, struct {
            fn chunk(each: *[19]u64, index: u32, _: u32) void {
                each[index] += 1;
            }
        }.chunk);
        var sum: u64 = 0;
        for (&counts) |*count| {
            sum += count.*;
            count.* = 0;
        }
        try testing.expectEqual(@as(u64, active), sum);
    }
}

test "a float sum folded in chunk order is the same bytes for every worker count" {
    // Oracle: the same reduction on a pool of one. Each chunk writes its own partial and
    // the caller folds the partials in ascending chunk order: the fixed-order join. The
    // values span 24 decades, so any other grouping of the additions changes the bits.
    const gpa = testing.allocator;
    var sum: FoldedSum = .{ .values = undefined, .partials = @splat(0) };
    var prng: std.Random.DefaultPrng = .init(0xf01d);
    const random = prng.random();
    for (&sum.values) |*value| {
        value.* = (random.float(f64) - 0.5) * std.math.pow(f64, 10, @floatFromInt(random.intRangeAtMost(i32, -12, 12)));
    }

    var single: Pool = try .init(gpa, testing.io, 1);
    defer single.deinit(gpa);
    const expected = sum.fold(&single);
    for ([_]u32{ 2, 3, 4 }) |worker_count| {
        var pool: Pool = try .init(gpa, testing.io, worker_count);
        defer pool.deinit(gpa);
        try testing.expectEqual(@as(u64, @bitCast(expected)), @as(u64, @bitCast(sum.fold(&pool))));
    }
}

/// A sum of 37 chunks of 11 values, reduced the way the pool's contract asks.
const FoldedSum = struct {
    values: [chunk_count * per_chunk]f64,
    partials: [chunk_count]f64,

    const chunk_count = 37;
    const per_chunk = 11;

    /// One partial per chunk on the pool, then the partials in ascending chunk order.
    fn fold(sum: *FoldedSum, pool: *Pool) f64 {
        pool.run(chunk_count, sum, struct {
            fn chunk(shared: *FoldedSum, index: u32, _: u32) void {
                var partial: f64 = 0;
                for (shared.values[index * per_chunk ..][0..per_chunk]) |value| partial += value;
                shared.partials[index] = partial;
            }
        }.chunk);
        var total: f64 = 0;
        for (sum.partials) |partial| total += partial;
        return total;
    }
};

test "Pool.init leaks nothing and leaves no thread when an allocation fails" {
    // Oracle: std.testing.checkAllAllocationFailures, which fails each allocation in turn.
    try testing.checkAllAllocationFailures(testing.allocator, initAndDeinit, .{});
}

fn initAndDeinit(gpa: Allocator) !void {
    var pool: Pool = try .init(gpa, testing.io, 3);
    defer pool.deinit(gpa);
}
