//! Apply `A`: a sparsity pattern, its values for N lanes and a vector per
//! lane in; `y = A x` per lane out. The operator contract's first member,
//! the same for every linear operator because it reads the assembled
//! values and not a factor. Each row adds its terms in ascending column
//! order, so a lane's bytes do not depend on the width or the workers.
//! Cites: build brief 4.6 ("apply `A`"); docs/ARCHITECTURE.md section 6.6.
//!
//! Contents:
//! - `pub fn apply(pattern: Pattern, values: []const f64, x: []const f64, y: []f64, lane_count: u32, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn applyAt(subset: Subset, values: []const f64, x: []const f64, y: []f64, lane_count: u32, pool: *exec.Pool, width: exec.Width) void`: the part of `A` on some slots.
//! - `pub fn apply_matrix(...)`: the width-1 GPU entry, one thread per lane.
//! - `pub fn multiply(comptime F: type, column_starts: anytype, row_of: anytype, values: anytype, x: anytype, y: anytype, lane_count: usize, first: usize) void`: one group of lanes, the body `apply` and the GPU entry share.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const exec = @import("exec");
const groups = @import("../groups.zig");
const Pattern = core.pattern.Pattern;
const Subset = core.pattern.Subset;
const Lanes = core.lanes.Lanes;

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
    groups.run(pool, width, lane_count, &context, struct {
        fn group(comptime F: type, shared: *const Context, first: usize) void {
            const rows: []const u32 = @ptrCast(shared.pattern.row_of);
            multiply(F, shared.pattern.column_starts, rows, shared.values.ptr, shared.x.ptr, shared.y.ptr, shared.lane_count, first);
        }
    }.group);
}

/// `apply` where only the slots of `subset` are not zero: `values` holds
/// every slot of the outer pattern, and the bits are `apply`'s for finite
/// `x`, since a row's sum starts at zero and adding a zero to it changes
/// nothing. Allocates nothing. Asserts the sizes of `x` and `y`.
pub fn applyAt(subset: Subset, values: []const f64, x: []const f64, y: []f64, lane_count: u32, pool: *exec.Pool, width: exec.Width) void {
    const pattern = subset.pattern;
    assert(x.len == @as(usize, pattern.unknownCount()) * lane_count);
    assert(y.len == x.len);
    const Context = struct { subset: Subset, values: []const f64, x: []const f64, y: []f64, lane_count: u32 };
    const context: Context = .{ .subset = subset, .values = values, .x = x, .y = y, .lane_count = lane_count };
    groups.run(pool, width, lane_count, &context, struct {
        fn group(comptime F: type, shared: *const Context, first: usize) void {
            const part = shared.subset.pattern;
            const lanes = shared.lane_count;
            for (0..part.unknownCount()) |row| F.store(shared.y, laneIndex(row, first, lanes), F.splat(0));
            for (0..part.unknownCount()) |column| {
                const begin = part.column_starts[column];
                const end = part.column_starts[column + 1];
                if (begin == end) continue;
                const xj = F.load(shared.x, laneIndex(column, first, lanes));
                for (part.row_of[begin..end], shared.subset.outer_slots[begin..end]) |row, slot| {
                    const at = laneIndex(row.index(), first, lanes);
                    F.store(shared.y, at, F.load(shared.y, at) + F.load(shared.values, laneIndex(slot, first, lanes)) * xj);
                }
            }
        }
    }.group);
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
