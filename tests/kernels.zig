//! Suite: the execution layer on a transcendental kernel body. Host columns
//! in, the claims of `exec.map` checked out: every width equals width 1 bit
//! for bit, every worker count gives the same bytes, a lane never leaks into
//! its neighbour, and, where a CUDA device opens, the emitted GPU image
//! equals the host.
//! Cites: build brief 4.10 (the oracle table); the `zig` skill's
//! simd-first.md, "The differential test".
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const exec = @import("exec");
const kernel = @import("kernel");

const K = kernel.exponential;
const params: K.Params = .{ .thermal_voltage = 0.025852, .slope = 1e-12, .limit = 0.8 };
const wide_widths = [_]exec.Width{ .w2, .w4, .w8 };

/// The columns of one run: two inputs, the output under test and the oracle's output.
const Columns = struct {
    voltage: []f64,
    scale: []f64,
    current: []f64,
    oracle: []f64,

    /// Fills the inputs from `seed`: voltages in -1 V to 1.8 V with a special
    /// value in every seventh element, scales around 1e-14 A.
    fn init(gpa: std.mem.Allocator, length: usize, seed: u64) !Columns {
        const specials = [_]f64{
            std.math.nan(f64), std.math.inf(f64), -std.math.inf(f64), 0.0, -0.0, 4.9e-324, 1e300, -1e300,
        };
        const voltage = try gpa.alloc(f64, length);
        errdefer gpa.free(voltage);
        const scale = try gpa.alloc(f64, length);
        errdefer gpa.free(scale);
        const current = try gpa.alloc(f64, length + 1);
        errdefer gpa.free(current);
        const oracle = try gpa.alloc(f64, length);
        errdefer gpa.free(oracle);

        var prng: std.Random.DefaultPrng = .init(seed);
        const random = prng.random();
        for (voltage, scale, 0..) |*v, *s, element| {
            v.* = if (element % 7 == 3) specials[element / 7 % specials.len] else random.float(f64) * 2.8 - 1.0;
            s.* = 1e-14 * (1 + random.float(f64));
        }
        @memset(current, -1);
        @memset(oracle, -2);
        return .{ .voltage = voltage, .scale = scale, .current = current[0..length], .oracle = oracle };
    }

    fn deinit(columns: *Columns, gpa: std.mem.Allocator) void {
        gpa.free(columns.voltage);
        gpa.free(columns.scale);
        gpa.free(columns.current.ptr[0 .. columns.current.len + 1]);
        gpa.free(columns.oracle);
    }

    /// The arguments of a run over all of the inputs into `output`.
    fn args(columns: Columns, output: []f64) exec.HostArgs(K) {
        return .{ .inputs = .{ columns.voltage, columns.scale }, .outputs = .{output}, .params = params };
    }
};

// ---- private ----

/// Fails unless `actual` holds the same bit patterns as `expected`, NaN payloads included.
fn expectSameBits(expected: []const f64, actual: []const f64) !void {
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual, 0..) |e, a, element| {
        if (@as(u64, @bitCast(e)) == @as(u64, @bitCast(a))) continue;
        std.debug.print("element {d}: expected {x}, found {x}\n", .{ element, @as(u64, @bitCast(e)), @as(u64, @bitCast(a)) });
        return error.TestExpectedEqual;
    }
}

test "every width equals the width-1 instantiation bit for bit, at every length and offset" {
    // Oracle: the width-1 instantiation of the same body on one thread. Lengths run from 0
    // past three times the widest width; offsets shift the start; the inputs carry NaN,
    // both infinities, both zeros, a subnormal and a huge value.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const length_max = 3 * 8 + 5;
    var columns: Columns = try .init(gpa, length_max + 3, 0x5eed);
    defer columns.deinit(gpa);

    for (0..length_max + 1) |length| for (0..4) |offset| {
        const voltage = columns.voltage[offset..][0..length];
        const scale = columns.scale[offset..][0..length];
        exec.map(K, &pool, .w1, .{ .inputs = .{ voltage, scale }, .outputs = .{columns.oracle[0..length]}, .params = params });
        for (wide_widths) |width| {
            @memset(columns.current, -1);
            exec.map(K, &pool, width, .{ .inputs = .{ voltage, scale }, .outputs = .{columns.current[0..length]}, .params = params });
            try expectSameBits(columns.oracle[0..length], columns.current[0..length]);
            try testing.expectEqual(@as(f64, -1), columns.current[length]);
        }
    };
}

test "every width equals width 1 across chunk boundaries" {
    // Oracle: the width-1 instantiation on one thread. The length spans three whole chunks
    // and a ragged tail, so every chunk seam and the scalar tail are exercised.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const length = 3 * exec.chunk_len + 5;
    var columns: Columns = try .init(gpa, length, 0xc0ffee);
    defer columns.deinit(gpa);

    exec.map(K, &pool, .w1, columns.args(columns.oracle));
    for (wide_widths) |width| {
        exec.map(K, &pool, width, columns.args(columns.current));
        try expectSameBits(columns.oracle, columns.current);
    }
}

test "one thread and N threads give the same bytes" {
    // Oracle: the same run on a pool of one worker. Five chunks and a tail, so with 2, 3
    // and 4 workers every worker owns at least one chunk.
    const gpa = testing.allocator;
    const length = 5 * exec.chunk_len + 77;
    var columns: Columns = try .init(gpa, length, 0xbead);
    defer columns.deinit(gpa);
    {
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        exec.map(K, &pool, exec.width_suggested, columns.args(columns.oracle));
    }
    for ([_]u32{ 2, 3, 4 }) |worker_count| {
        var pool: exec.Pool = try .init(gpa, testing.io, worker_count);
        defer pool.deinit(gpa);
        @memset(columns.current, -1);
        exec.map(K, &pool, exec.width_suggested, columns.args(columns.current));
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(columns.oracle), std.mem.sliceAsBytes(columns.current));
    }
}

test "a lane does not leak into its neighbour, a NaN lane included" {
    // Oracle: each lane run alone, at width 1 on one thread, from a gathered copy of its
    // own inputs. Lane 2 is all NaN and lane 4 all infinite; their neighbours must not move.
    const gpa = testing.allocator;
    const lane_count = 5;
    const entry_count = 2 * exec.chunk_len / lane_count + 3;
    var plane: Columns = try .init(gpa, entry_count * lane_count, 0x1a9e);
    defer plane.deinit(gpa);
    for (0..entry_count) |entry| {
        plane.voltage[core.lanes.laneIndex(entry, 2, lane_count)] = std.math.nan(f64);
        plane.voltage[core.lanes.laneIndex(entry, 4, lane_count)] = std.math.inf(f64);
    }
    var alone: Columns = try .init(gpa, entry_count, 0);
    defer alone.deinit(gpa);

    for ([_]u32{ 1, 3 }) |worker_count| {
        var pool: exec.Pool = try .init(gpa, testing.io, worker_count);
        defer pool.deinit(gpa);
        for (wide_widths) |width| {
            exec.map(K, &pool, width, plane.args(plane.current));
            for (0..lane_count) |lane| {
                for (0..entry_count) |entry| {
                    alone.voltage[entry] = plane.voltage[core.lanes.laneIndex(entry, lane, lane_count)];
                    alone.scale[entry] = plane.scale[core.lanes.laneIndex(entry, lane, lane_count)];
                }
                var single: exec.Pool = try .init(gpa, testing.io, 1);
                defer single.deinit(gpa);
                exec.map(K, &single, .w1, alone.args(alone.oracle));
                for (0..entry_count) |entry| {
                    const batched = plane.current[core.lanes.laneIndex(entry, lane, lane_count)];
                    try testing.expectEqual(@as(u64, @bitCast(alone.oracle[entry])), @as(u64, @bitCast(batched)));
                }
                if (lane == 2) for (alone.oracle) |value| try testing.expect(std.math.isNan(value));
            }
        }
    }
}

test "the body gives the hand-worked value" {
    // Oracle: worked by hand. At voltage 0 the exponential is 1, so the current is
    // scale * 0 + slope * 0 = 0; at the limit with thermal_voltage = limit it is scale * (e - 1) + slope * limit.
    const F = core.lanes.Lanes(f64, 1);
    const unit: K.Params = .{ .thermal_voltage = 0.5, .slope = 2, .limit = 0.5 };
    try testing.expectEqual(@as(f64, 0), K.body(F, .{ 0, 3 }, unit)[0]);
    try testing.expectApproxEqRel(3 * (std.math.e - 1.0) + 2 * 0.5, K.body(F, .{ 0.5, 3 }, unit)[0], 1e-15);
    try testing.expectApproxEqRel(3 * (std.math.e - 1.0) + 2 * 9.0, K.body(F, .{ 9, 3 }, unit)[0], 1e-15);
}

test "gpu oracle: the emitted kernel equals the host bit for bit where a CUDA device opens" {
    // Oracle: the width-1 host run. KNOWN GAP (docs/ARCHITECTURE.md section 11): no card
    // has run this image. Without a CUDA device there is nothing to compare, and the test
    // only proves the launch path compiles.
    if (!exec.capability(.cuda).available()) return;
    const gpa = testing.allocator;
    const length = 3 * exec.device.block_size + 7;
    var columns: Columns = try .init(gpa, length, 0x9d0c);
    defer columns.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    exec.map(K, &pool, .w1, columns.args(columns.oracle));

    var launch: exec.Launch(K, .cuda) = try .init(0);
    defer launch.deinit();
    var voltage = try launch.alloc(length);
    defer voltage.free();
    var scale = try launch.alloc(length);
    defer scale.free();
    var current = try launch.alloc(length);
    defer current.free();
    try voltage.upload(columns.voltage);
    try scale.upload(columns.scale);
    try launch.run(.{ .inputs = .{ &voltage, &scale }, .outputs = .{&current}, .params = params });
    try launch.synchronize();
    try current.download(columns.current);
    try expectSameBits(columns.oracle, columns.current);
}
