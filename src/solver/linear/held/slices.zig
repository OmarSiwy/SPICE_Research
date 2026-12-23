//! Sparse rows taken sixteen at a time: rows whose entries lie side by
//! side, so that one gather reads an entry of each. Two shapes: a matrix for
//! `y = A x`, its rows sorted by length inside windows of 64 so that a slice
//! pads little; and one sweep of a triangular factor, its rows those of one
//! level of the elimination, which do not wait for each other. Rows with no
//! fifteen fellows in their level go alone: filling a slice up with empty
//! rows was slower by 3 to 40% (campaign `matrix`, second sitting). Vectors
//! have an entry past the unknowns, zero, which padding reads. A row's sum
//! does not depend on the slice it is in, so the rows may be shared out in any way.
//!
//! The width is the format's and not the caller's: every host takes the same
//! sums in the same order, so the answers do not depend on it. A multiply and
//! an add are two operations, never one fused.
//! Cites: `research/testbed/engine/sliced.hpp`; `research/campaign/matrix/REPORT.md`.
//!
//! Contents:
//! - `pub const lanes_wide`: the rows of a slice.
//! - `pub const Places = union(enum)`: indices, in two bytes where they fit.
//! - `pub inline fn gather(comptime T: type, comptime width: comptime_int, comptime I: type, values: []const T, at: *const [width]I) @Vector(width, T)`
//! - `pub const Matrix = struct`: the places of `A` by slices, shared by every lane.
//!     - `pub fn init(arena: Allocator, row_starts: []const u32, columns: []const u32, slots: []const u32, spans: []const Span) Allocator.Error!Matrix`
//!     - `pub fn fill(matrix: *const Matrix, comptime T: type, plane: []const f64, lane: usize, lanes: usize, span: Span, out: []T) void`
//!     - `pub fn multiply(matrix: *const Matrix, comptime T: type, values: []const T, x: []const T, scale: []const T, span: Span, y: []T) void`
//! - `pub const Side = struct`: one triangular sweep.
//!     - `pub fn init(arena: Allocator, gpa: Allocator, n: u32, rows: []const u32, starts: []const u32, indices: []const u32, values: []const f32, direction: Direction) Allocator.Error!Side`
//!     - `pub fn sweep(side: *const Side, w: []f32) void`, `pub fn replace(side: *const Side, w: []f32, aside: []f32) void`
//! - `pub const Direction = enum`: which end of the elimination a sweep starts from.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const builtin = @import("builtin");
const Span = @import("tree.zig").Span;

/// The rows of one slice.
pub const lanes_wide = 16;

/// Which end of the elimination a sweep starts from; `at_once` for rows that all read what was there before it.
pub const Direction = enum { down, up, at_once };

/// Indices of a vector's entries, in two bytes where every one fits, which
/// is up to 65,535 unknowns: a product takes an index and an entry, a
/// processor makes two or three loads a cycle, and four narrow indices are one load.
pub const Places = union(enum) {
    narrow: []u16,
    wide: []u32,

    fn init(arena: Allocator, count: usize, largest: u32) Allocator.Error!Places {
        return if (largest <= std.math.maxInt(u16)) .{ .narrow = try arena.alloc(u16, count) } else .{ .wide = try arena.alloc(u32, count) };
    }
};

/// The places of a matrix by slices of rows, and the slot of the assembled
/// plane each reads. Padding reads the vector's zero past the last unknown.
pub const Matrix = struct {
    n: u32,
    /// `lanes_wide` a slice; `n` for no row.
    rows: []const u32,
    /// The first place of each slice, and the number of places.
    starts: []const u32,
    /// Per place: the unknown read, and its slot.
    others: Places,
    slots: []const u32,

    /// The slices of the matrix whose row `i` holds `columns[k]` in slot
    /// `slots[k]` for `k` in `row_starts[i] .. row_starts[i + 1]`. No slice
    /// holds rows of two of `spans`, which cover the rows, each from a whole
    /// slice on. Lives in `arena`. Asserts a matrix with no empty row.
    pub fn init(arena: Allocator, row_starts: []const u32, columns: []const u32, slots: []const u32, spans: []const Span) Allocator.Error!Matrix {
        const n: u32 = @intCast(row_starts.len - 1);
        assert(n >= 1);
        const slice_count = @divCeil(n, lanes_wide);
        const rows = try arena.alloc(u32, slice_count * lanes_wide);
        for (rows, 0..) |*row, i| row.* = @min(n, @as(u32, @intCast(i)));
        const Longer = struct {
            fn than(starts: []const u32, a: u32, b: u32) bool {
                return starts[a + 1] - starts[a] > starts[b + 1] - starts[b];
            }
        };
        for (spans) |span| {
            assert(span.from % lanes_wide == 0 and (span.to % lanes_wide == 0 or span.to == n));
            var from = span.from;
            while (from < span.to) : (from += window) std.sort.block(u32, rows[from..@min(span.to, from + window)], row_starts, Longer.than);
        }
        const starts = try arena.alloc(u32, slice_count + 1);
        starts[0] = 0;
        for (0..slice_count) |slice| {
            var longest: u32 = 0;
            for (rows[slice * lanes_wide ..][0..lanes_wide]) |row| {
                if (row < n) longest = @max(longest, row_starts[row + 1] - row_starts[row]);
            }
            starts[slice + 1] = starts[slice] + longest * lanes_wide;
        }
        const others: Places = try .init(arena, starts[slice_count], n);
        const read = try arena.alloc(u32, starts[slice_count]);
        switch (others) {
            inline else => |into| for (0..slice_count) |slice| for (rows[slice * lanes_wide ..][0..lanes_wide], 0..) |row, l| {
                var place: usize = starts[slice] + l;
                var k: u32 = 0;
                while (place < starts[slice + 1]) : (place += lanes_wide) {
                    const there = row < n and row_starts[row] + k < row_starts[row + 1];
                    into[place] = @intCast(if (there) columns[row_starts[row] + k] else n);
                    // Times the vector's zero; a slot of the row's own, so that no other row's value is touched.
                    read[place] = slots[if (there) row_starts[row] + k else if (row < n) row_starts[row] else 0];
                    k += 1;
                }
            },
        }
        return .{ .n = n, .rows = rows, .starts = starts, .others = others, .slots = read };
    }

    /// Lane `lane` of `plane`, `lanes` adjacent lanes a slot, into `out` at
    /// the places of the rows `span`. Asserts that `out` holds every place.
    pub fn fill(matrix: *const Matrix, comptime T: type, plane: []const f64, lane: usize, lanes: usize, span: Span, out: []T) void {
        assert(out.len == matrix.slots.len);
        assert(lane < lanes);
        const end = matrix.starts[@divCeil(span.to, lanes_wide)];
        var place: usize = matrix.starts[span.from / lanes_wide];
        if (lanes == 1) {
            while (place < end) : (place += lanes_wide) out[place..][0..lanes_wide].* = @as(@Vector(lanes_wide, T), @floatCast(gather(f64, lanes_wide, u32, plane, matrix.slots[place..][0..lanes_wide])));
            return;
        }
        for (out[place..end], matrix.slots[place..end]) |*value, slot| value.* = @floatCast(plane[slot * lanes + lane]);
    }

    /// `y = scale (A x)` at the rows `span`, `values` as `fill` gave them.
    /// Asserts vectors of at least one entry more than the unknowns.
    pub fn multiply(matrix: *const Matrix, comptime T: type, values: []const T, x: []const T, scale: []const T, span: Span, y: []T) void {
        assert(x.len > matrix.n and scale.len == x.len and y.len == x.len);
        assert(values.len == matrix.slots.len);
        switch (matrix.others) {
            inline else => |others| for (span.from / lanes_wide..@divCeil(span.to, lanes_wide)) |slice| {
                var sums: @Vector(lanes_wide, T) = @splat(0);
                var place: usize = matrix.starts[slice];
                while (place < matrix.starts[slice + 1]) : (place += lanes_wide) {
                    sums += @as(@Vector(lanes_wide, T), values[place..][0..lanes_wide].*) * gather(T, lanes_wide, std.meta.Elem(@TypeOf(others)), x, others[place..][0..lanes_wide]);
                }
                const sum: [lanes_wide]T = sums;
                for (matrix.rows[slice * lanes_wide ..][0..lanes_wide], sum) |row, value| y[row] = value * scale[row];
            },
        }
    }
};

/// One sweep of a triangular factor with a unit diagonal:
/// `w[i] -= sum of values[i][k] w[others[i][k]]`, level by level.
pub const Side = struct {
    slices: []const Slice,
    rows: []const u32,
    others: Places,
    values: []const f32,

    /// The sweep of some rows of a triangle over `n` unknowns: `rows[k]`,
    /// ascending, holds `values[e]` at unknown `indices[e]` for `e` in
    /// `starts[k] .. starts[k + 1]`, all before it going `.down` and all after
    /// it going `.up`. What it reads of rows not among them is done before.
    /// Lives in `arena`, scratch in `gpa`. Everything is counted first and
    /// written once: this is done for every factor.
    pub fn init(arena: Allocator, gpa: Allocator, n: u32, rows: []const u32, starts: []const u32, indices: []const u32, values: []const f32, direction: Direction) Allocator.Error!Side {
        const m: u32 = @intCast(rows.len);
        assert(starts.len == rows.len + 1);
        const scratch = try gpa.alloc(u32, n + 4 * @as(usize, m) + 1);
        defer gpa.free(scratch);
        // One more than a row's level, 0 for a row that is not here.
        const level = scratch[0..n];
        const by_length = scratch[n..][0..m];
        const order = scratch[n + m ..][0..m];
        const widths = scratch[n + 2 * m ..][0..m];
        @memset(level, 0);
        var levels: u32 = 0;
        var longest: u32 = 0;
        for (0..m) |k| {
            const i = if (direction == .up) m - 1 - k else k;
            var above: u32 = 0;
            for (indices[starts[i]..starts[i + 1]]) |other| {
                if (direction == .at_once) break;
                assert(if (direction == .down) other < rows[i] else other > rows[i]);
                above = @max(above, level[other]);
            }
            level[rows[i]] = above + 1;
            levels = @max(levels, above + 1);
            longest = @max(longest, starts[i + 1] - starts[i]);
        }
        // By level, in a level by length, the longest first: two passes of counting, each keeping the order before it.
        const counts = try gpa.alloc(u32, @max(longest, levels) + 2);
        defer gpa.free(counts);
        @memset(counts, 0);
        for (0..m) |i| counts[longest - (starts[i + 1] - starts[i]) + 1] += 1;
        for (0..longest + 1) |k| counts[k + 1] += counts[k];
        for (0..m) |i| {
            const place = &counts[longest - (starts[i + 1] - starts[i])];
            by_length[place.*] = @intCast(i);
            place.* += 1;
        }
        @memset(counts, 0);
        for (rows) |row| counts[level[row]] += 1;
        for (0..levels) |k| counts[k + 1] += counts[k];
        for (by_length) |i| {
            const place = &counts[level[rows[i]] - 1];
            order[place.*] = i;
            place.* += 1;
        }
        // `counts[k]` is the end of level `k` now.
        cheapest(order, starts, counts[0..levels], widths, scratch[n + 3 * m ..]);
        var slice_count: usize = 0;
        var places: usize = 0;
        var cursor: Cut = .{ .order = order, .starts = starts, .widths = widths };
        while (cursor.next()) |slice| {
            slice_count += 1;
            places = slice.at + @as(usize, slice.rows) * slice.length;
        }
        const slices = try arena.alloc(Slice, slice_count);
        const others: Places = try .init(arena, places, n);
        const entries = try arena.alloc(f32, places);
        const taken = try arena.alloc(u32, m);
        for (taken, order) |*row, k| row.* = rows[k];
        cursor = .{ .order = order, .starts = starts, .widths = widths };
        for (slices) |*slice| slice.* = cursor.next().?;
        switch (others) {
            inline else => |into| for (slices) |slice| for (order[slice.first..][0..slice.rows], 0..) |i, l| {
                var place: usize = slice.at + l;
                for (0..slice.length) |k| {
                    const entry = starts[i] + k;
                    const there = entry < starts[i + 1];
                    into[place] = @intCast(if (there) indices[entry] else n);
                    entries[place] = if (there) values[entry] else 0;
                    place += slice.rows;
                }
            },
        }
        return .{ .slices = slices, .rows = taken, .others = others, .values = entries };
    }

    /// The sweep on `w` in place, which has an entry past the unknowns.
    pub fn sweep(side: *const Side, w: []f32) void {
        side.run(w, w);
    }

    /// The same sums, every one of `w` as it was before; the rows' entries of `aside` are scratch.
    pub fn replace(side: *const Side, w: []f32, aside: []f32) void {
        side.run(w, aside);
        for (side.rows) |row| w[row] = aside[row];
    }

    // ---- private ----

    fn run(side: *const Side, w: []f32, out: []f32) void {
        assert(w.len > side.rows.len);
        switch (side.others) {
            inline else => |others| side.runBy(std.meta.Elem(@TypeOf(others)), others, w, out),
        }
    }

    fn runBy(side: *const Side, comptime I: type, others: []const I, w: []f32, out: []f32) void {
        for (side.slices) |slice| {
            if (slice.length == 0 and w.ptr == out.ptr) continue;
            const end = slice.at + @as(usize, slice.rows) * slice.length;
            var place: usize = slice.at;
            if (slice.rows == 1) {
                var sum = w[side.rows[slice.first]];
                while (place < end) : (place += 1) sum -= side.values[place] * w[others[place]];
                out[side.rows[slice.first]] = sum;
                continue;
            }
            inline for (sweep_widths) |width| if (width > 1 and slice.rows == width) {
                const rows = side.rows[slice.first..][0..width];
                var sums = gather(f32, width, u32, w, rows);
                while (place < end) : (place += width) {
                    sums -= @as(@Vector(width, f32), side.values[place..][0..width].*) * gather(f32, width, I, w, others[place..][0..width]);
                }
                const sum: [width]f32 = sums;
                for (rows, sum) |row, value| out[row] = value;
            };
        }
    }
};

/// The rows a slice of a sweep may have, and what one costs in half cycles of a Zen 2, measured (docs/DECISIONS.md HF12):
/// its rows' own entries, each read and written alone, and every entry of its longest row.
const sweep_widths = [_]comptime_int{ lanes_wide, 8, 4, 1 };
const slice_price = [_]u32{ 82, 48, 30, 14 };
const entry_price = [_]u32{ 22, 11, 6, 3 };

/// The rows a matrix's slices are sorted within.
const window = 64;

/// One slice of a sweep: `rows` rows, `lanes_wide` or one, from `first` of
/// the row list, `length` entries a row from `at` on.
const Slice = struct { first: u32, rows: u32, length: u32, at: u32 };

/// Whether the target gathers faster than it loads, and the compiler's back end takes the instruction.
const gathers = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .x86_64 and builtin.cpu.hasAll(.x86, &.{ .avx2, .fast_gather });

/// The slices of a sweep in order, from the rows by level and length.
const Cut = struct {
    order: []const u32,
    starts: []const u32,
    /// By place in `order`: the rows of the slice that begins there (`cheapest`).
    widths: []const u32,
    row: u32 = 0,
    at: u32 = 0,

    fn next(cut: *Cut) ?Slice {
        if (cut.row == cut.order.len) return null;
        const rows = cut.widths[cut.row];
        const longest = cut.order[cut.row];
        const slice: Slice = .{ .first = cut.row, .rows = rows, .length = cut.starts[longest + 1] - cut.starts[longest], .at = cut.at };
        cut.row += rows;
        cut.at += rows * slice.length;
        return slice;
    }
};

/// The `width` entries of `values` that `at` names: gathers where the
/// processor's are fast, else a load an entry put together in registers.
/// AMD's gathers are microcode (Zen 2: some 16 cycles for eight `f32`, the
/// loads 6), and loads into memory with a wide load back wait for each other.
/// Asserts nothing of `at`: every index of a slice is one the format wrote.
pub inline fn gather(comptime T: type, comptime width: comptime_int, comptime I: type, values: []const T, at: *const [width]I) @Vector(width, T) {
    const whole = if (gathers) 32 / @sizeOf(T) else 8 / @sizeOf(I);
    if (width > whole) {
        const half = width / 2;
        return std.simd.join(gather(T, half, I, values, at[0..half]), gather(T, half, I, values, at[half..]));
    }
    if (gathers) return load(T, width, values.ptr, @as(@Vector(width, I), at.*));
    // The indices in one load, taken apart in registers.
    const indices: @Int(.unsigned, width * @bitSizeOf(I)) = @bitCast(at.*);
    var read: @Vector(width, T) = undefined;
    inline for (0..width) |k| read[k] = values.ptr[@as(I, @truncate(indices >> (k * @bitSizeOf(I))))];
    return read;
}

// ---- private ----

/// Cuts every level into slices the cheapest way: from its last row to its first, the width there with which that slice and
/// the best of the rest cost least. So a long row does not lengthen fifteen short ones beside it; no row's sum
/// depends on it. `cost` is scratch, a word a row and one more.
fn cheapest(order: []const u32, starts: []const u32, ends: []const u32, widths: []u32, cost: []u32) void {
    var first: usize = 0;
    for (ends) |end| {
        cost[end] = 0;
        var at: usize = end;
        while (at > first) {
            at -= 1;
            const length = starts[order[at] + 1] - starts[order[at]];
            cost[at] = std.math.maxInt(u32);
            inline for (sweep_widths, slice_price, entry_price) |width, own, entry| if (at + width <= end) {
                const whole = own + entry * length + cost[at + width];
                if (whole < cost[at]) {
                    cost[at] = whole;
                    widths[at] = width;
                }
            };
        }
        first = end;
    }
}

/// One gather: four or eight `f32`, or four `f64`.
inline fn load(comptime T: type, comptime width: comptime_int, base: [*]const T, at: @Vector(width, u32)) @Vector(width, T) {
    var read: @Vector(width, T) = undefined;
    var mask: @Vector(width, if (T == f32) u32 else u64) = @splat(std.math.maxInt(if (T == f32) u32 else u64));
    asm volatile (if (T == f32) "vgatherdps %[mask], (%[base],%[at],4), %[read]" else "vgatherdpd %[mask], (%[base],%[at],8), %[read]"
        : [read] "=&x" (read),
          [mask] "+x" (mask),
        : [base] "r" (base),
          [at] "x" (at),
        : .{ .memory = true });
    return read;
}
