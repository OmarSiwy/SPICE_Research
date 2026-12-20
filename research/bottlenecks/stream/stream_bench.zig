//! Memory rates of this host, one thread: arrays of 2^k f64 in (from L1 to
//! well past the last-level cache a VM shows); per size the copy rate
//! (`b[i] = a[i]`) and the triad rate (`c[i] = a[i] + s * b[i]`) in GB/s,
//! and the latency of a dependent random gather (one load whose address is
//! the last load's value) in ns, out, as TSV rows. Bytes counted: 16 per
//! copy element, 24 per triad element.
//! Cites: McCalpin's STREAM (copy and triad); the pointer chase is the usual
//! latency probe.

const std = @import("std");

const repeats = 9;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    var buffer: [4096]u8 = undefined;
    var writer = std.Io.File.stdout().writer(io, &buffer);
    const out = &writer.interface;
    try out.print("bytes_per_array\tcopy_gbps\ttriad_gbps\tchase_ns\n", .{});
    const largest = 1 << 25; // 256 MiB per array
    const a = try gpa.alloc(f64, largest);
    const b = try gpa.alloc(f64, largest);
    const c = try gpa.alloc(f64, largest);
    const next = try gpa.alloc(u32, largest);
    for (a, b, c, 0..) |*x, *y, *z, i| {
        x.* = @floatFromInt(i);
        y.* = 1;
        z.* = 0;
    }
    var prng: std.Random.DefaultPrng = .init(7);
    var shift: u5 = 9;
    while (shift <= 25) : (shift += 2) {
        const n = @as(usize, 1) << shift;
        const copy = best(io, n, a, b, c, .copy);
        const triad = best(io, n, a, b, c, .triad);
        // A single cycle through n slots in random order (Sattolo's shuffle).
        for (next[0..n], 0..) |*slot, i| slot.* = @intCast(i);
        var i: usize = n - 1;
        while (i > 0) : (i -= 1) {
            const j = prng.random().uintLessThan(usize, i);
            std.mem.swap(u32, &next[i], &next[j]);
        }
        const steps = @max(n, 1 << 20);
        const start = std.Io.Timestamp.now(io, .awake);
        var at: u32 = 0;
        for (0..steps) |_| at = next[at];
        std.mem.doNotOptimizeAway(at);
        const chase = @as(f64, @floatFromInt(std.Io.Timestamp.now(io, .awake).nanoseconds - start.nanoseconds)) / @as(f64, @floatFromInt(steps));
        try out.print("{d}\t{d:.1}\t{d:.1}\t{d:.2}\n", .{ n * 8, 16.0 * @as(f64, @floatFromInt(n)) / copy, 24.0 * @as(f64, @floatFromInt(n)) / triad, chase });
    }
    try out.flush();
}

const Kernel = enum { copy, triad };

/// The fastest of `repeats` passes of `kernel` over `n` elements, in ns.
fn best(io: std.Io, n: usize, a: []f64, b: []f64, c: []f64, comptime kernel: Kernel) f64 {
    var fastest: f64 = std.math.inf(f64);
    for (0..repeats) |_| {
        const start = std.Io.Timestamp.now(io, .awake);
        switch (kernel) {
            .copy => @memcpy(b[0..n], a[0..n]),
            .triad => for (c[0..n], a[0..n], b[0..n]) |*z, x, y| {
                z.* = x + 3.0 * y;
            },
        }
        std.mem.doNotOptimizeAway(b.ptr);
        std.mem.doNotOptimizeAway(c.ptr);
        const took = @as(f64, @floatFromInt(std.Io.Timestamp.now(io, .awake).nanoseconds - start.nanoseconds));
        fastest = @min(fastest, took);
    }
    return fastest;
}
