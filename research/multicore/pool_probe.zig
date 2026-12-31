//! The thread pool's fixed costs on separate cores: `src/base/exec/pool.zig`
//! (copied beside this file by `remote.sh`) in; per worker count and per
//! gap of serial work on the caller between runs, the wall time of one
//! `Pool.run` of one empty chunk per worker (fork and join), the time from
//! the caller's entry into `run` to the first and the last helper starting
//! its chunk (wake), and from the last chunk's end to `run` returning
//! (join), as TSV rows on standard output. Medians and the 10th and 90th
//! percentiles of `repeats` runs. The process is pinned by its caller
//! (`taskset`), so the pool's workers share the cores it is given.
//! Adapted from research/bottlenecks/pool/pool_bench.zig.
//!
//! Usage: `pool-probe <workers>...`

const std = @import("std");
const assert = std.debug.assert;
const Pool = @import("pool.zig").Pool;

const repeats = 2001;
/// Serial work on the caller between two runs, in nanoseconds: back to back,
/// then gaps long enough for a helper to sleep deeper.
const gaps = [_]u64{ 0, 10_000, 100_000, 1_000_000 };
const workers_max = 64;

/// One worker's timestamps, on a cache line of its own.
const Slot = struct {
    start: i96 align(64) = 0,
    end: i96 = 0,
};

const Probe = struct {
    io: std.Io,
    slots: [workers_max]Slot = @splat(.{}),

    fn chunk(probe: *Probe, index: u32, _: u32) void {
        const slot = &probe.slots[index];
        slot.start = std.Io.Timestamp.now(probe.io, .awake).nanoseconds;
        slot.end = std.Io.Timestamp.now(probe.io, .awake).nanoseconds;
    }
};

const Percentiles = struct { median: u64, p10: u64, p90: u64 };

fn percentiles(samples: []u64) Percentiles {
    assert(samples.len >= 10);
    std.mem.sort(u64, samples, {}, std.sort.asc(u64));
    return .{ .median = samples[samples.len / 2], .p10 = samples[samples.len / 10], .p90 = samples[samples.len * 9 / 10] };
}

/// Spins on the clock for `nanoseconds`: the caller's serial work.
fn spin(io: std.Io, nanoseconds: u64) void {
    if (nanoseconds == 0) return;
    const start = std.Io.Timestamp.now(io, .awake).nanoseconds;
    var guard: u64 = 0;
    while (std.Io.Timestamp.now(io, .awake).nanoseconds - start < nanoseconds) : (guard += 1) {
        assert(guard < 1 << 40);
    }
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    var buffer: [4096]u8 = undefined;
    var writer = std.Io.File.stdout().writer(io, &buffer);
    const out = &writer.interface;
    try out.print("workers\tgap_ns\trun_median_ns\trun_p10_ns\trun_p90_ns\twake_first_median_ns\twake_last_median_ns\twake_last_p90_ns\tjoin_median_ns\n", .{});
    const run_ns = try gpa.alloc(u64, repeats);
    defer gpa.free(run_ns);
    const first_ns = try gpa.alloc(u64, repeats);
    defer gpa.free(first_ns);
    const last_ns = try gpa.alloc(u64, repeats);
    defer gpa.free(last_ns);
    const join_ns = try gpa.alloc(u64, repeats);
    defer gpa.free(join_ns);
    for (arguments[1..]) |argument| {
        const workers = try std.fmt.parseInt(u32, argument, 10);
        assert(workers >= 1 and workers <= workers_max);
        var pool: Pool = try .init(gpa, io, workers);
        defer pool.deinit(gpa);
        var probe: Probe = .{ .io = io };
        for (gaps) |gap| {
            pool.run(workers, &probe, Probe.chunk);
            for (0..repeats) |index| {
                spin(io, gap);
                const entered = std.Io.Timestamp.now(io, .awake).nanoseconds;
                pool.run(workers, &probe, Probe.chunk);
                const returned = std.Io.Timestamp.now(io, .awake).nanoseconds;
                var first: i96 = std.math.maxInt(i96);
                var last: i96 = 0;
                var finished: i96 = 0;
                for (probe.slots[1..workers]) |slot| {
                    first = @min(first, slot.start);
                    last = @max(last, slot.start);
                    finished = @max(finished, slot.end);
                }
                finished = @max(finished, probe.slots[0].end);
                run_ns[index] = @intCast(returned - entered);
                first_ns[index] = if (workers > 1) @intCast(@max(first - entered, 0)) else 0;
                last_ns[index] = if (workers > 1) @intCast(@max(last - entered, 0)) else 0;
                join_ns[index] = @intCast(@max(returned - finished, 0));
            }
            const run = percentiles(run_ns);
            const first = percentiles(first_ns);
            const last = percentiles(last_ns);
            const join = percentiles(join_ns);
            try out.print("{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\n", .{ workers, gap, run.median, run.p10, run.p90, first.median, last.median, last.p90, join.median });
            try out.flush();
        }
    }
    try out.flush();
}
