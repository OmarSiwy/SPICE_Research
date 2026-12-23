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
//!     - `pub fn wait(flag: *Flag, io: std.Io, awake: bool, round: u64) void`
//! - `pub fn coresAllowed(io: std.Io) u32`: the cores this process may use.

const std = @import("std");
const assert = std.debug.assert;

/// Bytes no two threads' words share: two cache lines, since the hardware
/// fetches them in pairs.
pub const line_pair = 128;

/// One wait in progress.
pub const Patience = struct {
    polls: u32 = 0,
    since: std.Io.Timestamp = undefined,

    /// Polls between which a waiter only pauses: some 0.1 to 1.5 us.
    const pauses = 32;
    /// Polls between two looks at the clock.
    const polls_per_look = 64;
    /// How long a waiter gives its core away before it sleeps: past the
    /// longest serial stretch between two parallel ones of a time step, and
    /// far under a wasted second.
    const awake_nanoseconds = 1_000_000;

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
        if (patience.polls % polls_per_look == 0 and patience.since.durationTo(.now(io, .awake)).nanoseconds > awake_nanoseconds) return false;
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
        var patience: Patience = .{};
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

// ---- private ----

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

test coresAllowed {
    // Oracle: the kernel's format of `cpu.max`, by hand.
    try testing.expectEqual(@as(?u32, null), quotaCores("max 100000\n"));
    try testing.expectEqual(@as(?u32, 16), quotaCores("1600000 100000\n"));
    try testing.expectEqual(@as(?u32, 1), quotaCores("50000 100000\n"));
    try testing.expectEqual(@as(?u32, null), quotaCores(""));
    try testing.expect(coresAllowed(testing.io) >= 1);
}
