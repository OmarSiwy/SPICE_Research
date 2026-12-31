//! The thread pool's fixed cost: `src/base/exec/pool.zig` (copied beside this
//! file by build.sh) in; the wall time of one `Pool.run` with a given chunk
//! count and per-chunk work, on 1 and 2 workers, out, as TSV rows on
//! standard output. A run with one chunk never wakes a helper; with two or
//! more it pays one futex wake and one wait. The per-chunk work is a
//! dependent chain of multiply-adds of a known length, timed alone first.
//! Cites: src/base/exec/pool.zig; docs/REVIEW.md N6 (one futex wake and sleep per run).

const std = @import("std");
const Pool = @import("pool.zig").Pool;

const repeats = 2001;

const Work = struct {
    steps: u32,
    sink: [64]f64 = @splat(1),

    fn chunk(work: *const Work, index: u32, _: u32) void {
        const self: *Work = @constCast(work);
        var x: f64 = self.sink[index % 64];
        for (0..work.steps) |_| x = x * 0.999999 + 1e-9;
        self.sink[index % 64] = x;
    }
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    var buffer: [4096]u8 = undefined;
    var writer = std.Io.File.stdout().writer(io, &buffer);
    const out = &writer.interface;
    try out.print("workers\tchunks\tsteps_per_chunk\tmedian_ns\tp10_ns\tp90_ns\n", .{});
    for ([_]u32{ 1, 2 }) |workers| {
        var pool: Pool = try .init(gpa, io, workers);
        defer pool.deinit(gpa);
        for ([_]u32{ 1, 2, 4, 16 }) |chunks| for ([_]u32{ 0, 1000, 10000 }) |steps| {
            var work: Work = .{ .steps = steps };
            var samples: [repeats]u64 = undefined;
            for (&samples) |*sample| {
                const start = std.Io.Timestamp.now(io, .awake);
                pool.run(chunks, &work, Work.chunk);
                const end = std.Io.Timestamp.now(io, .awake);
                sample.* = @intCast(end.nanoseconds - start.nanoseconds);
            }
            std.mem.doNotOptimizeAway(&work);
            std.mem.sort(u64, &samples, {}, std.sort.asc(u64));
            try out.print("{d}\t{d}\t{d}\t{d}\t{d}\t{d}\n", .{ workers, chunks, steps, samples[repeats / 2], samples[repeats / 10], samples[repeats * 9 / 10] });
        };
    }
    try out.flush();
}
