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
//! - `pub fn gather(comptime T: type, values: []const T, at: *const [lanes_wide]u32) @Vector(lanes_wide, T)`
//! - `pub const Matrix = struct`: the places of `A` by slices, shared by every lane.
//!     - `pub fn init(arena: Allocator, row_starts: []const u32, columns: []const u32, slots: []const u32, spans: []const Span) Allocator.Error!Matrix`
//!     - `pub fn fill(matrix: *const Matrix, comptime T: type, plane: []const f64, lane: usize, lanes: usize, span: Span, out: []T) void`
//!     - `pub fn multiply(matrix: *const Matrix, comptime T: type, values: []const T, x: []const T, scale: []const T, span: Span, y: []T) void`
//! - `pub const Side = struct`: one triangular sweep.
//!     - `pub fn init(arena: Allocator, gpa: Allocator, n: u32, rows: []const u32, starts: []const u32, indices: []const u32, values: []const f32, direction: Direction) Allocator.Error!Side`
//!     - `pub fn sweep(side: *const Side, w: []f32) void`
//! - `pub const Direction = enum`: which end of the elimination a sweep starts from.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const builtin = @import("builtin");
const Span = @import("tree.zig").Span;

/// The rows of one slice.
pub const lanes_wide = 16;

/// Which end of the elimination a sweep starts from.
pub const Direction = enum { down, up };

/// The places of a matrix by slices of rows, and the slot of the assembled
/// plane each reads. Padding reads the vector's zero past the last unknown.
pub const Matrix = struct {
    n: u32,
    /// `lanes_wide` a slice; `n` for no row.
    rows: []const u32,
    /// The first place of each slice, and the number of places.
    starts: []const u32,
    /// Per place: the unknown read, and its slot.
    others: []const u32,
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
        const others = try arena.alloc(u32, starts[slice_count]);
        const read = try arena.alloc(u32, starts[slice_count]);
        for (0..slice_count) |slice| for (rows[slice * lanes_wide ..][0..lanes_wide], 0..) |row, l| {
            var place: usize = starts[slice] + l;
            var k: u32 = 0;
            while (place < starts[slice + 1]) : (place += lanes_wide) {
                const there = row < n and row_starts[row] + k < row_starts[row + 1];
                others[place] = if (there) columns[row_starts[row] + k] else n;
                // Times the vector's zero; a slot of the row's own, so that no other row's value is touched.
                read[place] = slots[if (there) row_starts[row] + k else if (row < n) row_starts[row] else 0];
                k += 1;
            }
        };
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
            while (place < end) : (place += lanes_wide) out[place..][0..lanes_wide].* = @as(@Vector(lanes_wide, T), @floatCast(gather(f64, plane, matrix.slots[place..][0..lanes_wide])));
            return;
        }
        for (out[place..end], matrix.slots[place..end]) |*value, slot| value.* = @floatCast(plane[slot * lanes + lane]);
    }

    /// `y = scale (A x)` at the rows `span`, `values` as `fill` gave them.
    /// Asserts vectors of at least one entry more than the unknowns.
    pub fn multiply(matrix: *const Matrix, comptime T: type, values: []const T, x: []const T, scale: []const T, span: Span, y: []T) void {
        assert(x.len > matrix.n and scale.len == x.len and y.len == x.len);
        assert(values.len == matrix.others.len);
        for (span.from / lanes_wide..@divCeil(span.to, lanes_wide)) |slice| {
            var sums: @Vector(lanes_wide, T) = @splat(0);
            var place: usize = matrix.starts[slice];
            while (place < matrix.starts[slice + 1]) : (place += lanes_wide) {
                sums += @as(@Vector(lanes_wide, T), values[place..][0..lanes_wide].*) * gather(T, x, matrix.others[place..][0..lanes_wide]);
            }
            const sum: [lanes_wide]T = sums;
            for (matrix.rows[slice * lanes_wide ..][0..lanes_wide], sum) |row, value| y[row] = value * scale[row];
        }
    }
};

/// One sweep of a triangular factor with a unit diagonal:
/// `w[i] -= sum of values[i][k] w[others[i][k]]`, level by level.
pub const Side = struct {
    slices: []const Slice,
    rows: []const u32,
    others: []const u32,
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
        const scratch = try gpa.alloc(u32, n + 2 * @as(usize, m));
        defer gpa.free(scratch);
        // One more than a row's level, 0 for a row that is not here.
        const level = scratch[0..n];
        const by_length = scratch[n..][0..m];
        const order = scratch[n + m ..];
        @memset(level, 0);
        var levels: u32 = 0;
        var longest: u32 = 0;
        for (0..m) |k| {
            const i = if (direction == .down) k else m - 1 - k;
            var above: u32 = 0;
            for (indices[starts[i]..starts[i + 1]]) |other| {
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
        // From here `counts[k]` is the end of level `k`.
        var slice_count: usize = 0;
        var places: usize = 0;
        var cursor: Cut = .{ .order = order, .starts = starts, .ends = counts[0..levels] };
        while (cursor.next()) |slice| {
            slice_count += 1;
            places = slice.at + @as(usize, slice.rows) * slice.length;
        }
        const slices = try arena.alloc(Slice, slice_count);
        const others = try arena.alloc(u32, places);
        const entries = try arena.alloc(f32, places);
        const taken = try arena.alloc(u32, m);
        for (taken, order) |*row, k| row.* = rows[k];
        cursor = .{ .order = order, .starts = starts, .ends = counts[0..levels] };
        for (slices) |*slice| {
            slice.* = cursor.next().?;
            for (order[slice.first..][0..slice.rows], 0..) |i, l| {
                var place: usize = slice.at + l;
                for (0..slice.length) |k| {
                    const entry = starts[i] + k;
                    const there = entry < starts[i + 1];
                    others[place] = if (there) indices[entry] else n;
                    entries[place] = if (there) values[entry] else 0;
                    place += slice.rows;
                }
            }
        }
        return .{ .slices = slices, .rows = taken, .others = others, .values = entries };
    }

    /// The sweep on `w` in place, which has an entry past the unknowns.
    pub fn sweep(side: *const Side, w: []f32) void {
        assert(w.len > side.rows.len);
        for (side.slices) |slice| {
            if (slice.length == 0) continue;
            const end = slice.at + @as(usize, slice.rows) * slice.length;
            var place: usize = slice.at;
            if (slice.rows == 1) {
                var sum = w[side.rows[slice.first]];
                while (place < end) : (place += 1) sum -= side.values[place] * w[side.others[place]];
                w[side.rows[slice.first]] = sum;
                continue;
            }
            const rows = side.rows[slice.first..][0..lanes_wide];
            var sums = gather(f32, w, rows);
            while (place < end) : (place += lanes_wide) {
                sums -= @as(@Vector(lanes_wide, f32), side.values[place..][0..lanes_wide].*) * gather(f32, w, side.others[place..][0..lanes_wide]);
            }
            const sum: [lanes_wide]f32 = sums;
            for (rows, sum) |row, value| w[row] = value;
        }
    }
};

/// The rows a matrix's slices are sorted within.
const window = 64;

/// One slice of a sweep: `rows` rows, `lanes_wide` or one, from `first` of
/// the row list, `length` entries a row from `at` on.
const Slice = struct { first: u32, rows: u32, length: u32, at: u32 };

/// Whether the target gathers, and the compiler's back end takes the instruction.
const gathers = builtin.zig_backend == .stage2_llvm and builtin.cpu.arch == .x86_64 and builtin.cpu.has(.x86, .avx2);

/// The slices of a sweep in order, from the rows by level and length.
const Cut = struct {
    order: []const u32,
    starts: []const u32,
    /// The end of each level in `order`.
    ends: []const u32,
    row: u32 = 0,
    level: usize = 0,
    at: u32 = 0,

    fn next(cut: *Cut) ?Slice {
        if (cut.row == cut.order.len) return null;
        while (cut.ends[cut.level] <= cut.row) cut.level += 1;
        const rows: u32 = if (cut.ends[cut.level] - cut.row >= lanes_wide) lanes_wide else 1;
        const longest = cut.order[cut.row];
        const slice: Slice = .{ .first = cut.row, .rows = rows, .length = cut.starts[longest + 1] - cut.starts[longest], .at = cut.at };
        cut.row += rows;
        cut.at += rows * slice.length;
        return slice;
    }
};

/// The sixteen entries of `values` that `at` names. Where the host has them
/// the loads are gathers: sixteen scalar loads into memory and wide loads
/// back wait for each other. Asserts nothing of `at`: every index of a
/// slice is one the format wrote.
pub inline fn gather(comptime T: type, values: []const T, at: *const [lanes_wide]u32) @Vector(lanes_wide, T) {
    if (comptime !gathers) {
        var read: [lanes_wide]T = undefined;
        for (&read, at) |*value, index| value.* = values[index];
        return read;
    }
    const half = lanes_wide / 2;
    if (T == f32) return std.simd.join(loadF32(values.ptr, at[0..half].*), loadF32(values.ptr, at[half..].*));
    comptime assert(T == f64);
    const quarter = lanes_wide / 4;
    return std.simd.join(
        std.simd.join(loadF64(values.ptr, at[0..quarter].*), loadF64(values.ptr, at[quarter..][0..quarter].*)),
        std.simd.join(loadF64(values.ptr, at[half..][0..quarter].*), loadF64(values.ptr, at[half + quarter ..][0..quarter].*)),
    );
}

// ---- private ----

inline fn loadF32(base: [*]const f32, at: @Vector(8, u32)) @Vector(8, f32) {
    var read: @Vector(8, f32) = undefined;
    var mask: @Vector(8, u32) = @splat(std.math.maxInt(u32));
    asm volatile ("vgatherdps %[mask], (%[base],%[at],4), %[read]"
        : [read] "=&x" (read),
          [mask] "+x" (mask),
        : [base] "r" (base),
          [at] "x" (at),
        : .{ .memory = true });
    return read;
}

inline fn loadF64(base: [*]const f64, at: @Vector(4, u32)) @Vector(4, f64) {
    var read: @Vector(4, f64) = undefined;
    var mask: @Vector(4, u64) = @splat(std.math.maxInt(u64));
    asm volatile ("vgatherdpd %[mask], (%[base],%[at],8), %[read]"
        : [read] "=&x" (read),
          [mask] "+x" (mask),
        : [base] "r" (base),
          [at] "x" (at),
        : .{ .memory = true });
    return read;
}
