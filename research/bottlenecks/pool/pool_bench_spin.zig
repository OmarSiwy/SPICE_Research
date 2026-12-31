//! The thread pool's fixed cost with a spin before sleeping: `src/base/exec/pool.zig`
//! (copied beside this file by build_spin.sh) and a spin in nanoseconds (the
//! first argument) in; the wall time of one `Pool.run` with a given chunk
//! count, per-chunk work and serial work on the caller between runs (the
//! gap), on 1 and 2 workers, out, as TSV rows on standard output. Work and
//! gaps are dependent chains of multiply-adds, 1,000 steps about 1.5 us.
//! Cites: src/base/exec/pool.zig; docs/DECISIONS.md A2.

const std = @import("std");
const Pool = @import("pool.zig").Pool;

const repeats = 501;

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
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const spin = try std.fmt.parseInt(u64, args[1], 10);
    try out.print("spin_ns\tworkers\tchunks\tsteps_per_chunk\tgap_steps\tmedian_ns\tp10_ns\tp90_ns\n", .{});
    for ([_]u32{ 1, 2 }) |workers| {
        var pool: Pool = try .init(gpa, io, workers);
        defer pool.deinit(gpa);
        pool.spin_nanoseconds = spin;
        for ([_]u32{ 2, 16 }) |chunks| for ([_]u32{ 0, 1000 }) |steps| for ([_]u32{ 0, 1000, 10000, 100000 }) |gap| {
            var work: Work = .{ .steps = steps };
            var between: Work = .{ .steps = gap };
            var samples: [repeats]u64 = undefined;
            for (&samples) |*sample| {
                Work.chunk(&between, 0, 0);
                const start = std.Io.Timestamp.now(io, .awake);
                pool.run(chunks, &work, Work.chunk);
                const end = std.Io.Timestamp.now(io, .awake);
                sample.* = @intCast(end.nanoseconds - start.nanoseconds);
            }
            std.mem.doNotOptimizeAway(&work);
            std.mem.doNotOptimizeAway(&between);
            std.mem.sort(u64, &samples, {}, std.sort.asc(u64));
            try out.print("{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\t{d}\n", .{ spin, workers, chunks, steps, gap, samples[repeats / 2], samples[repeats / 10], samples[repeats * 9 / 10] });
        };
    }
    try out.flush();
}
