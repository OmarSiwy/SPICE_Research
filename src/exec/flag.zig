//! Meeting points between threads: a round number raised by one thread and
//! awaited by others, and how a waiter waits. A waiter polls with a pause
//! for the length of a short hand-off, then gives its core away between
//! polls, then sleeps on a futex; on a host with fewer cores than threads
//! it sleeps at once, since the thread it waits for may need its core. A
//! flag fills a pair of cache lines, so raising one never slows a waiter on
//! another. What a thread wrote before it raised a flag is seen by every
//! thread that awaited the raise.
//! Cites: round 5 `runtime` (R9, section 3 question 4: the waits measured,
//! 0.90 us a barrier at 16 workers on real cores, 8 to 40 ms for a spin
//! that never yields where threads outnumber cores).
//!
//! Contents:
//! - `pub const line_pair`: bytes no two threads' words share.
//! - `pub const Patience = struct`: one wait in progress.
//!     - `pub fn staysAwake(patience: *Patience, io: std.Io, awake: bool) bool`
//! - `pub const Flag = struct`: a round number one thread raises and others await.
//!     - `pub fn load(flag: *const Flag) u64`
//!     - `pub fn raise(flag: *Flag, io: std.Io, round: u64) void`
//!     - `pub fn wait(flag: *Flag, io: std.Io, awake: bool, round: u64) void`, `pub fn waitAtWork(flag: *Flag, io: std.Io, awake: bool, round: u64) void`
//! - `pub const Near = struct`: cores that share a last-level cache.
//! - `pub fn coresAllowed(io: std.Io) u32`: the cores this process may use.
//! - `pub fn processorNow() ?usize`: where the calling thread runs.
//! - `pub fn nearOf(io: std.Io, processor: usize) ?Near`: the cores beside a processor, where threads may be kept to them.
//! - `pub fn nearHere(io: std.Io) ?Near`: the cores beside the calling thread's.

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const linux = std.os.linux;

/// Bytes no two threads' words share: two cache lines, since the hardware
/// fetches them in pairs.
pub const line_pair = 128;

/// One wait in progress.
pub const Patience = struct {
    polls: u32 = 0,
    since: std.Io.Timestamp = undefined,
    /// How long the waiter gives its core away before it sleeps.
    awake_nanoseconds: u32 = idle_nanoseconds,

    /// Polls between which a waiter only pauses: some 0.1 to 1.5 us.
    const pauses = 32;
    /// Polls between two looks at the clock.
    const polls_per_look = 64;
    /// Past the longest serial stretch between two parallel ones of a time
    /// step, and far under a wasted second.
    const idle_nanoseconds = 1_000_000;
    /// For one who is at work: several times the longest that one worker of a held solve was seen to work alone.
    const at_work_nanoseconds = 20_000_000;

    /// Whether the waiter should poll again now (true), after a pause or a
    /// yield, or sleep (false). With `awake` false it sleeps from the start.
    pub fn staysAwake(patience: *Patience, io: std.Io, awake: bool) bool {
        if (!awake) return false;
        patience.polls +%= 1;
        if (patience.polls <= pauses) {
            std.atomic.spinLoopHint();
            return true;
        }
        if (patience.polls == pauses + 1) patience.since = .now(io, .awake);
        if (patience.polls % polls_per_look == 0 and patience.since.durationTo(.now(io, .awake)).nanoseconds > patience.awake_nanoseconds) return false;
        // A host that cannot yield leaves the pause.
        std.Thread.yield() catch std.atomic.spinLoopHint();
        return true;
    }
};

/// A round number one thread raises and any number await. Rounds only grow.
pub const Flag = struct {
    round: std.atomic.Value(u64) align(line_pair) = .init(0),
    /// Waiters asleep, or about to be.
    sleepers: std.atomic.Value(u32) = .init(0),
    /// What they sleep on: moved by a raise that finds one.
    bell: std.atomic.Value(u32) = .init(0),

    /// The last round raised, with everything its raiser wrote before.
    pub fn load(flag: *const Flag) u64 {
        return flag.round.load(.acquire);
    }

    /// Raises the flag to `round` and wakes its sleepers. One thread at a
    /// time may raise a flag. Asserts that the round moves forward.
    pub fn raise(flag: *Flag, io: std.Io, round: u64) void {
        assert(round > flag.round.load(.monotonic));
        // Both this store and the sleeper's count are in one total order, so
        // a sleeper either sees the new round or is seen here.
        flag.round.store(round, .seq_cst);
        if (flag.sleepers.load(.seq_cst) == 0) return;
        _ = flag.bell.fetchAdd(1, .seq_cst);
        io.futexWake(u32, &flag.bell.raw, std.math.maxInt(u32));
    }

    /// Returns once the flag stands at `round` or past it. `awake` is
    /// whether the waiter may poll (`Pool.awake`).
    pub fn wait(flag: *Flag, io: std.Io, awake: bool, round: u64) void {
        flag.waitFor(io, awake, round, .{});
    }

    /// The same where whoever raises it is known to be at work on it: a waiter that slept would come late to the next loop.
    pub fn waitAtWork(flag: *Flag, io: std.Io, awake: bool, round: u64) void {
        flag.waitFor(io, awake, round, .{ .awake_nanoseconds = Patience.at_work_nanoseconds });
    }

    fn waitFor(flag: *Flag, io: std.Io, awake: bool, round: u64, first: Patience) void {
        var patience = first;
        while (true) {
            if (flag.load() >= round) return;
            if (patience.staysAwake(io, awake)) continue;
            _ = flag.sleepers.fetchAdd(1, .seq_cst);
            const heard = flag.bell.load(.seq_cst);
            if (flag.round.load(.seq_cst) < round) io.futexWaitUncancelable(u32, &flag.bell.raw, heard);
            _ = flag.sleepers.fetchSub(1, .release);
        }
    }
};

/// Cores that share a last-level cache: their processors, and how many cores they are, two threads of one counted once.
pub const Near = struct { processors: linux.cpu_set_t, cores: u32 };

comptime {
    assert(@sizeOf(Flag) == line_pair);
}

/// The cores this process may use at once: its affinity mask, cut by the
/// quota of its control group where one is set. 1 when neither can be read.
pub fn coresAllowed(io: std.Io) u32 {
    const masked: u32 = @intCast(@max(1, std.Thread.getCpuCount() catch 1));
    var buffer: [64]u8 = undefined;
    const text = std.Io.Dir.cwd().readFile(io, "/sys/fs/cgroup/cpu.max", &buffer) catch return masked;
    return @min(masked, quotaCores(text) orelse masked);
}

/// The processor the calling thread runs on at this moment, or null where the system does not say. One system call.
pub fn processorNow() ?usize {
    if (builtin.os.tag != .linux) return null;
    var processor: usize = 0;
    return if (linux.errno(linux.getcpu(&processor, null)) == .SUCCESS) processor else null;
}

/// The cores that share the last-level cache of `processor`. Null where the
/// system does not say, where that is every core there is, and where the calling
/// thread may not use every processor: who chose its processors chose the places too.
pub fn nearOf(io: std.Io, processor: usize) ?Near {
    var allowed: linux.cpu_set_t = @splat(0);
    _ = linux.sched_getaffinity(0, @sizeOf(linux.cpu_set_t), &allowed);
    const online = listed(io, "online", .{}) orelse return null;
    const sharing = listed(io, "cpu{d}/cache/index3/shared_cpu_list", .{processor}) orelse return null;
    const siblings = listed(io, "cpu{d}/topology/thread_siblings_list", .{processor}) orelse return null;
    if (!std.mem.eql(usize, &allowed, &online) or std.mem.eql(usize, &sharing, &online)) return null;
    return .{ .processors = sharing, .cores = linux.CPU_COUNT(sharing) / @max(1, linux.CPU_COUNT(siblings)) };
}

/// `nearOf` the processor that the calling thread runs on now; null where the system does not say which.
pub fn nearHere(io: std.Io) ?Near {
    return nearOf(io, processorNow() orelse return null);
}

// ---- private ----

/// The set that a file of the kernel's about its processors lists.
fn listed(io: std.Io, comptime name: []const u8, arguments: anytype) ?linux.cpu_set_t {
    var path: [96]u8 = undefined;
    var text: [1024]u8 = undefined;
    const file = std.fmt.bufPrint(&path, "/sys/devices/system/cpu/" ++ name, arguments) catch return null;
    return processorsOf(std.Io.Dir.cwd().readFile(io, file, &text) catch return null);
}

/// The set of a list as the kernel writes one, "0-3,16-19", or null for what is none.
fn processorsOf(list: []const u8) ?linux.cpu_set_t {
    var set: linux.cpu_set_t = @splat(0);
    var ranges = std.mem.tokenizeAny(u8, list, ",\n");
    while (ranges.next()) |range| {
        var ends = std.mem.splitScalar(u8, range, '-');
        const first = std.fmt.parseInt(usize, ends.first(), 10) catch return null;
        const last = if (ends.next()) |text| std.fmt.parseInt(usize, text, 10) catch return null else first;
        if (last >= @bitSizeOf(linux.cpu_set_t)) return null;
        for (first..last + 1) |processor| set[processor / @bitSizeOf(usize)] |= @as(usize, 1) << @intCast(processor % @bitSizeOf(usize));
    }
    return set;
}

/// The whole cores of a `cpu.max` line, "<microseconds or max> <period>",
/// at least 1, or null when it sets none.
fn quotaCores(text: []const u8) ?u32 {
    var fields = std.mem.tokenizeAny(u8, text, " \n");
    const quota = std.fmt.parseInt(u64, fields.next() orelse return null, 10) catch return null;
    const period = std.fmt.parseInt(u64, fields.next() orelse return null, 10) catch return null;
    if (period == 0) return null;
    return @intCast(std.math.clamp(quota / period, 1, std.math.maxInt(u32)));
}

// ---- tests ----

const testing = std.testing;

test Flag {
    // Oracle: the protocol. Two threads hand a counter to each other round by round, each
    // adding to it only on its turn without an atomic: any missed or early hand-off loses
    // an addition or stops the run. Both ways of waiting.
    for ([_]bool{ true, false }) |awake| {
        const Pair = struct {
            flags: [2]Flag = @splat(.{}),
            sum: u64 = 0,
            awake: bool,

            const rounds = 1000;

            fn play(pair: *@This(), side: u1) void {
                for (1..rounds + 1) |round| {
                    // Side 0 opens each round; side 1 answers it.
                    if (side == 0) pair.flags[1].wait(testing.io, pair.awake, round - 1) else pair.flags[0].wait(testing.io, pair.awake, round);
                    pair.sum += @as(u64, side) + 1;
                    pair.flags[side].raise(testing.io, round);
                }
            }
        };
        var pair: Pair = .{ .awake = awake };
        const other = try std.Thread.spawn(.{}, Pair.play, .{ &pair, 1 });
        pair.play(0);
        other.join();
        try testing.expectEqual(@as(u64, 3 * Pair.rounds), pair.sum);
    }
}

test Patience {
    // Oracle: the two limits. A wait two milliseconds old is over where nobody may come, and goes on where the other is at work.
    const now: std.Io.Timestamp = .now(testing.io, .awake);
    const old: std.Io.Timestamp = .{ .nanoseconds = now.nanoseconds - 2_000_000 };
    for ([_]u32{ Patience.idle_nanoseconds, Patience.at_work_nanoseconds }, [_]bool{ false, true }) |limit, stays| {
        var patience: Patience = .{ .polls = 2 * Patience.polls_per_look - 1, .since = old, .awake_nanoseconds = limit };
        try testing.expectEqual(stays, patience.staysAwake(testing.io, true));
    }
}

test processorsOf {
    // Oracle: the kernel's format of a list of processors, by hand.
    const set = processorsOf("0-3,16-19,65\n").?;
    try testing.expectEqual([2]usize{ 0xf000f, 2 }, set[0..2].*);
    try testing.expectEqual(null, processorsOf("0-x"));
}

test coresAllowed {
    // Oracle: the kernel's format of `cpu.max`, by hand.
    try testing.expectEqual(@as(?u32, null), quotaCores("max 100000\n"));
    try testing.expectEqual(@as(?u32, 16), quotaCores("1600000 100000\n"));
    try testing.expectEqual(@as(?u32, 1), quotaCores("50000 100000\n"));
    try testing.expectEqual(@as(?u32, null), quotaCores(""));
    try testing.expect(coresAllowed(testing.io) >= 1);
}
