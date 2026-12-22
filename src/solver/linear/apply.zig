//! Apply `A`: a sparsity pattern, its values for N lanes and a vector per
//! lane in; `y = A x` per lane out. The operator contract's first member,
//! the same for every linear operator because it reads the assembled
//! values and not a factor. Each row adds its terms in ascending column
//! order, so a lane's bytes do not depend on the width or the workers.
//! Cites: build brief 4.6 ("apply `A`"); docs/ARCHITECTURE.md section 6.6.
//!
//! Contents:
//! - `pub fn apply(pattern: Pattern, values: []const f64, x: []const f64, y: []f64, lane_count: u32, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn applyShared(pattern: Pattern, values: []const f64, x: []const f64, y: []f64, count: u32, pool: *exec.Pool, width: exec.Width) void`: one matrix, many vectors.
//! - `pub fn apply_matrix(...)`: the width-1 GPU entry, one thread per lane.
//! - `pub fn multiply(comptime F: type, column_starts: anytype, row_of: anytype, values: anytype, x: anytype, y: anytype, lane_count: usize, first: usize) void`: one group of lanes, the body `apply` and the GPU entry share.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const exec = @import("exec");
const groups = @import("../groups.zig");
const Pattern = core.pattern.Pattern;
const Lanes = core.lanes.Lanes;

/// Whether each lane has its own matrix or all share one.
const Ownership = enum { per_lane, shared };

/// Writes `y = A x` for every lane, where `A` is `pattern` with the slot
/// values `values[laneIndex(slot, lane, lane_count)]`, and `x` and `y` hold one
/// entry per unknown, lanes adjacent. `y` must not overlap `x`. Allocates nothing.
/// Asserts the sizes of the three planes.
pub fn apply(pattern: Pattern, values: []const f64, x: []const f64, y: []f64, lane_count: u32, pool: *exec.Pool, width: exec.Width) void {
    const n = pattern.unknownCount();
    assert(values.len == @as(usize, pattern.slotCount()) * lane_count);
    assert(x.len == @as(usize, n) * lane_count);
    assert(y.len == x.len);
    const Context = struct { pattern: Pattern, values: []const f64, x: []const f64, y: []f64, lane_count: u32 };
    const context: Context = .{ .pattern = pattern, .values = values, .x = x, .y = y, .lane_count = lane_count };
    groups.runChunks(pool, width, lane_count, &context, struct {
        fn chunk(comptime W: usize, shared: *const Context, first: usize, end: usize) void {
            multiplyChunk(W, .per_lane, shared.pattern, shared.values, shared.x, shared.y, shared.lane_count, first, end);
        }
    }.chunk);
}

/// Writes `y = A x` for each of `count` vectors and the one matrix whose
/// slot values `values` holds: `x` and `y` hold one entry per unknown,
/// vectors adjacent. `y` must not overlap `x`. A vector's bits are its own
/// product's. Allocates nothing. Asserts the sizes of the three planes.
pub fn applyShared(pattern: Pattern, values: []const f64, x: []const f64, y: []f64, count: u32, pool: *exec.Pool, width: exec.Width) void {
    const n = pattern.unknownCount();
    assert(values.len == pattern.slotCount());
    assert(x.len == @as(usize, n) * count);
    assert(y.len == x.len);
    const Context = struct { pattern: Pattern, values: []const f64, x: []const f64, y: []f64, count: u32 };
    const context: Context = .{ .pattern = pattern, .values = values, .x = x, .y = y, .count = count };
    groups.runChunks(pool, width, count, &context, struct {
        fn chunk(comptime W: usize, shared: *const Context, first: usize, end: usize) void {
            multiplyChunk(W, .shared, shared.pattern, shared.values, shared.x, shared.y, shared.count, first, end);
        }
    }.chunk);
}

/// The GPU entry of `apply`: one thread per lane, at width 1. `count` is
/// the lane count, `n` the unknown count.
pub fn apply_matrix(
    column_starts: exec.device.Global(u32),
    row_of: exec.device.Global(u32),
    values: exec.device.Global(f64),
    x: exec.device.Global(f64),
    y: exec.device.Global(f64),
    count: u64,
    n: u64,
) callconv(exec.device.entry_callconv) void {
    const lane = exec.device.globalIndex();
    if (lane >= count) return;
    multiply(Lanes(f64, 1), column_starts[0 .. n + 1], row_of, values, x, y, count, lane);
}

/// `y = A x` for lanes `first .. first + F.width`, column by column.
/// Asserts that the group lies inside the batch.
pub fn multiply(comptime F: type, column_starts: anytype, row_of: anytype, values: anytype, x: anytype, y: anytype, lane_count: usize, first: usize) void {
    assert(column_starts.len >= 1);
    assert(first + F.width <= lane_count);
    const n = column_starts.len - 1;
    for (0..n) |row| F.store(y, laneIndex(row, first, lane_count), F.splat(0));
    for (0..n) |column| {
        const xj = F.load(x, laneIndex(column, first, lane_count));
        for (column_starts[column]..column_starts[column + 1]) |slot| {
            const at = laneIndex(@as(usize, row_of[slot]), first, lane_count);
            F.store(y, at, F.load(y, at) + F.load(values, laneIndex(slot, first, lane_count)) * xj);
        }
    }
}

// ---- private ----

/// `multiply` for lanes `first .. end` in one pass over the pattern: every
/// slot's lanes together, `W` at a time and one at a time past the last
/// whole `W`, so a cache line of the values is read once and not once a
/// group (DECISIONS SO7).
fn multiplyChunk(comptime W: usize, comptime ownership: Ownership, pattern: Pattern, values: []const f64, x: []const f64, y: []f64, lane_count: usize, first: usize, end: usize) void {
    assert(first < end and end <= lane_count);
    const whole = first + (end - first) / W * W;
    const n = pattern.unknownCount();
    for (0..n) |row| @memset(y[laneIndex(row, first, lane_count)..][0 .. end - first], 0);
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        const row = pattern.row_of[slot].index();
        inline for (.{ W, 1 }, .{ false, true }) |step, tail| {
            const F = Lanes(f64, step);
            var lane = if (tail) whole else first;
            const stop = if (tail) end else whole;
            while (lane < stop) : (lane += step) {
                const at = laneIndex(row, lane, lane_count);
                const value = switch (ownership) {
                    .per_lane => F.load(values, laneIndex(slot, lane, lane_count)),
                    .shared => F.splat(values[slot]),
                };
                F.store(y, at, F.load(y, at) + value * F.load(x, laneIndex(column, lane, lane_count)));
            }
        }
    };
}

comptime {
    assert(@sizeOf(core.UnknownId) == @sizeOf(u32));
}

// ---- tests ----

test apply {
    // Oracle: the three rows written by hand from the five triples, per lane, in the
    // order a product is formed on paper; then the width-4 run equals the width-1 run
    // bitwise, the lane past the last group of four included.
    const gpa = std.testing.allocator;
    const a: core.UnknownId = .from(0);
    const b: core.UnknownId = .from(1);
    const c: core.UnknownId = .from(2);
    // Entries (a,a) (b,a) (c,b) (a,c) (c,c): in CSC order these are slots 0 to 4.
    var assembled = try core.pattern.build(gpa, 3, &.{ a, b, c, a, c }, &.{ a, a, b, c, c });
    defer assembled.deinit(gpa);
    const lane_count = 5;
    var pool: exec.Pool = try .init(gpa, std.testing.io, 2);
    defer pool.deinit(gpa);
    var values: [5 * lane_count]f64 = undefined;
    var x: [3 * lane_count]f64 = undefined;
    for (&values, 0..) |*value, index| value.* = @as(f64, @floatFromInt(index)) * 0.25 - 1;
    for (&x, 0..) |*value, index| value.* = 3 - @as(f64, @floatFromInt(index)) * 0.5;
    var wide: [3 * lane_count]f64 = undefined;
    var narrow: [3 * lane_count]f64 = undefined;
    apply(assembled.pattern, &values, &x, &wide, lane_count, &pool, .w4);
    apply(assembled.pattern, &values, &x, &narrow, lane_count, &pool, .w1);
    try std.testing.expectEqualSlices(u64, @as(*const [15]u64, @ptrCast(&narrow)), @as(*const [15]u64, @ptrCast(&wide)));
    for (0..lane_count) |lane| {
        const v = [5]f64{ values[laneIndex(0, lane, lane_count)], values[laneIndex(1, lane, lane_count)], values[laneIndex(2, lane, lane_count)], values[laneIndex(3, lane, lane_count)], values[laneIndex(4, lane, lane_count)] };
        const xa = x[lane];
        const xb = x[laneIndex(1, lane, lane_count)];
        const xc = x[laneIndex(2, lane, lane_count)];
        try std.testing.expectEqual(v[0] * xa + v[3] * xc, narrow[lane]);
        try std.testing.expectEqual(v[1] * xa, narrow[laneIndex(1, lane, lane_count)]);
        try std.testing.expectEqual(v[2] * xb + v[4] * xc, narrow[laneIndex(2, lane, lane_count)]);
    }
}

test "at every width and past a chunk each lane is the group body's, and one matrix for many vectors is its copies" {
    // Oracle: `multiply`, the body the GPU entry runs, one lane at a time at width 1; and
    // `apply` with the shared matrix copied into every lane. 71 lanes on a random pattern
    // of 12 unknowns, bit for bit, on one worker and two.
    const gpa = std.testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xab1e);
    const random = prng.random();
    const n = 12;
    const lanes = 71;
    var rows: [40]core.UnknownId = undefined;
    var columns: [40]core.UnknownId = undefined;
    for (&rows, &columns) |*row, *column| {
        row.* = .from(random.uintLessThan(u32, n));
        column.* = .from(random.uintLessThan(u32, n));
    }
    var assembled = try core.pattern.build(gpa, n, &rows, &columns);
    defer assembled.deinit(gpa);
    const pattern = assembled.pattern;
    const slots: usize = pattern.slotCount();
    const memory = try gpa.alloc(f64, 2 * slots * lanes + 3 * n * lanes);
    defer gpa.free(memory);
    for (memory) |*value| value.* = random.float(f64) - 0.5;
    const values = memory[0 .. slots * lanes];
    const copies = memory[slots * lanes ..][0 .. slots * lanes];
    const x = memory[2 * slots * lanes ..][0 .. n * lanes];
    const want = memory[2 * slots * lanes + n * lanes ..][0 .. n * lanes];
    const got = memory[2 * slots * lanes + 2 * n * lanes ..];
    for (0..slots) |slot| @memset(copies[slot * lanes ..][0..lanes], values[slot]);
    for ([_]u32{ 1, 2 }) |workers| {
        var pool: exec.Pool = try .init(gpa, std.testing.io, workers);
        defer pool.deinit(gpa);
        for (std.enums.values(exec.Width)) |width| {
            for ([_][]const f64{ values, copies }, 0..) |matrix, which| {
                for (0..lanes) |lane| multiply(Lanes(f64, 1), pattern.column_starts, @as([]const u32, @ptrCast(pattern.row_of)), matrix.ptr, x.ptr, want.ptr, lanes, lane);
                if (which == 0) apply(pattern, matrix, x, got, lanes, &pool, width) else applyShared(pattern, values[0..slots], x, got, lanes, &pool, width);
                try std.testing.expectEqualSlices(u64, @ptrCast(want), @ptrCast(got));
            }
        }
    }
}
