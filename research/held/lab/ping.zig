const std = @import("std");
const exec = @import("exec");
const Line = struct { value: [16]f32 align(64) };
const rounds = 20000;
const Test = struct {
    io: std.Io,
    awake: bool,
    flags: [2]exec.Flag = @splat(.{}),
    lines: []Line,
    count: usize = 0,
    ns: i96 = 0,
    sum: [2]f32 = @splat(0),
    fn run(t: *Test, side: u32, _: u32) void {
        const from = std.Io.Timestamp.now(t.io, .awake).nanoseconds;
        const own = t.lines[side * 4096 ..][0..4096];
        const other = t.lines[(1 - side) * 4096 ..][0..4096];
        for (1..rounds + 1) |round| {
            for (own[0..t.count]) |*line| line.value[0] = @floatFromInt(round);
            t.flags[side].raise(t.io, t.flags[side].load() + 1);
            t.flags[1 - side].wait(t.io, t.awake, t.flags[side].load());
            // Taken scattered, as the product reads them.
            var s: f32 = 0;
            for (0..t.count) |k| s += other[(k * 37) % t.count].value[0];
            t.sum[side] += s;
        }
        if (side == 0) t.ns = std.Io.Timestamp.now(t.io, .awake).nanoseconds - from;
    }
};
pub fn main(init: std.process.Init) !void {
    const gpa = std.heap.smp_allocator;
    var pool: exec.Pool = try .init(gpa, init.io, 2);
    defer pool.deinit(gpa);
    var t: Test = .{ .io = init.io, .awake = pool.awake(), .lines = try gpa.alloc(Line, 8192) };
    @memset(t.lines, .{ .value = @splat(0) });
    for ([_]usize{ 0, 1, 7, 31, 101, 199, 401 }) |count| {
        t.count = count;
        pool.run(2, &t, Test.run);
        pool.run(2, &t, Test.run);
        std.debug.print("ping lines {d}: {d} ns a round\n", .{ count, @divTrunc(t.ns, rounds) });
    }
}
