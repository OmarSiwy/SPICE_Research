//! Suite: the card path's parts on the host. A group kernel run thread by
//! thread, a queue of them, and the window's kernels against the window's own
//! lanes: the same steps, and every node where the CPU has it.
//! Cites: `research/campaign/card/core/README.md` (the line).
//!
//! Contents: tests only. A group kernel shows `exec` its `name`, `Args`, `Own`, `Shared`, `size`, `phases` and `entry`.

const std = @import("std");
const testing = std.testing;
const exec = @import("exec");
const group = exec.group;

/// Sums each run of 16 elements up to its own place, by doubling.
const RunningSum = struct {
    pub const name = "running_sum_of_a_test";
    pub const Args = extern struct { in: exec.device.Global(f32), out: exec.device.Global(f32), most: exec.device.Global(f64), count: u32 };
    pub const Own = struct { sum: f32 };
    pub const Shared = struct { sums: [2][group.size]f32 };
    pub const size = group.size;
    pub const phases = .{ load, step(1, 0), step(2, 1), step(4, 0), step(8, 1), store };
    pub const entry = group.entryOf(@This());

    fn load(args: *const Args, at: group.At, own: *Own, shared: group.Pointer(Shared)) void {
        own.sum = if (at.element() < args.count) args.in[at.element()] else 0;
        shared.sums[0][at.thread] = own.sum;
    }

    fn step(comptime back: u32, comptime side: u1) fn (*const Args, group.At, *Own, group.Pointer(Shared)) void {
        return struct {
            fn phase(_: *const Args, at: group.At, own: *Own, shared: group.Pointer(Shared)) void {
                if (at.thread % 16 >= back) own.sum += shared.sums[side][at.thread - back];
                shared.sums[side ^ 1][at.thread] = own.sum;
            }
        }.phase;
    }

    fn store(args: *const Args, at: group.At, own: *Own, _: group.Pointer(Shared)) void {
        if (at.element() >= args.count) return;
        args.out[at.element()] = own.sum;
        group.raise(&args.most[0], own.sum);
        group.lower(&args.most[1], own.sum);
    }
};

test "the host's groups run every phase of every thread before the next" {
    // Oracle: running sums of 1, 2, 3, ... by Gauss: the k-th of each sixteen from `s` on is
    // k s + k (k - 1) / 2, exact in f32 here; their largest and smallest by the same formula.
    var in: [600]f32 = undefined;
    for (&in, 1..) |*value, k| value.* = @floatFromInt(k);
    var out: [600]f32 = @splat(-1);
    var most: [2]f64 = .{ 0, std.math.inf(f64) };
    group.run(RunningSum, 3, .{ .in = &in, .out = &out, .most = &most, .count = 600 });
    for (out, 0..) |got, i| {
        const first: f32 = @floatFromInt(i / 16 * 16 + 1);
        const k: f32 = @floatFromInt(i % 16 + 1);
        try testing.expectEqual(k * first + k * (k - 1) / 2, got);
    }
    // The last whole sixteen starts at 577: 16 * 577 + 120. The first value is 1.
    try testing.expectEqual([2]f64{ 9352, 1 }, most);
}

test "a maximum and a minimum take a value from any thread" {
    // Oracle: the definitions; a NaN is the most there is, and the least.
    var most: f64 = 0;
    var least: f64 = std.math.inf(f64);
    for ([_]f64{ 1, 3, 2 }) |value| group.raise(&most, value);
    for ([_]f64{ 5, 3, 4 }) |value| group.lower(&least, value);
    try testing.expectEqual(@as(f64, 3), most);
    try testing.expectEqual(@as(f64, 3), least);
    group.raise(&most, std.math.nan(f64));
    group.lower(&least, std.math.nan(f64));
    try testing.expectEqual(std.math.inf(f64), most);
    try testing.expectEqual(@as(f64, 0), least);
}

test "a queue on the host copies and runs what it is asked, in order" {
    // Oracle: by hand. One doubled by each of two launches is four.
    const Twice = struct {
        pub const name = "twice_of_a_test";
        pub const Args = extern struct { x: [*]f64, count: u32 };
        pub const Own = void;
        pub const Shared = void;
        pub const size = group.size;
        pub const phases = .{step};
        fn step(args: *const Args, place: group.At, _: *void, _: group.Pointer(void)) void {
            if (place.element() < args.count) args.x[place.element()] = 2 * args.x[place.element()];
        }
    };
    const Host = exec.Queue(.cpu, &.{Twice});
    var queue: Host = undefined;
    try queue.init(testing.allocator, 0);
    defer queue.deinit();
    const x = try queue.column(f64, 300);
    const near = try queue.staging(f64, 300);
    try testing.expectEqual(@as(f64, 0), x[299]);
    @memset(near, 1);
    try queue.upload(f64, x, near);
    var record: Host.Record = .{};
    const context: struct { *Host, [*]f64 } = .{ &queue, x };
    for (0..2) |_| try queue.replay(&record, context, struct {
        fn body(given: @TypeOf(context)) exec.Error!void {
            try given[0].launch(Twice, 2, .{ .x = given[1], .count = 300 });
        }
    }.body);
    try queue.download(f64, near, x);
    try queue.wait();
    queue.forget(&record);
    for (near) |value| try testing.expectEqual(@as(f64, 4), value);
}
