//! The finite eigenvalues of a sparse pencil, all or those nearest a point:
//! two matrices on one pattern in; the `s` with `det(A + s B) = 0` out. The pencil
//! is first cut into the blocks its pattern allows: rows matched to columns,
//! then the strongly connected components, whose eigenvalues are the whole's.
//! This is not for speed alone. A transfer function that falls as `s^-k` has a
//! chain of `k` at infinity, and equal stages in a row have one pole `k`
//! times; either comes out of rounding as a ring of `eps^(1/k)`, values that
//! are none. Such chains run from block to block, and a block alone has not
//! got them. A block of one is `-a / b`; one of up to
//! `dense_eigen.unknowns_max` is solved dense, or of up to `dense_max` where
//! not all of it is wanted, and from `held_min` on held against its determinant
//! (`sparse_eigen/held.zig`); a larger one by windows of its sparse factor
//! (`sparse_eigen.zig`), which counts its roots and tells how many are missing.
//! Cites: Duff and Reid 1978 (the block triangular form); Golub and Van Loan,
//! 4th ed., 7.2 (a chain's sensitivity); docs/DECISIONS.md SS13, SS15, PZ1.
//!
//! Contents:
//! - `pub const Pencil = struct`: the matrices, by column.
//! - `pub const Settings = struct`: how many, nearest what.
//! - `pub const Error`: why no eigenvalues came out.
//! - `pub const Found`: the eigenvalues, how many are counted, and where the two differ.
//! - `pub fn nearest(gpa: Allocator, pencil: Pencil, settings: Settings, pool: *exec.Pool, width: exec.Width) Error!Found`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const dense_eigen = @import("dense_eigen.zig");
const sparse_eigen = @import("sparse_eigen.zig");
const held = @import("sparse_eigen/held.zig");
const sparse_lu = @import("sparse_lu/root.zig");
const Pattern = core.pattern.Pattern;
const Root = dense_eigen.Root;

/// `A + s B`, by column: entry `k` of column `c`, in `column_starts[c] ..
/// column_starts[c + 1]`, stands in row `rows[k]`. An entry that is zero in
/// both matrices is none.
pub const Pencil = struct {
    column_starts: []const u32,
    rows: []const u32,
    a: []const f64,
    b: []const f64,
};

/// How many eigenvalues are wanted, nearest what, and how a pivot is tested.
pub const Settings = struct {
    wanted: u32,
    around: f64 = 0,
    pivoting: sparse_lu.Pivoting,
};

/// Why no eigenvalues came out.
pub const Error = Allocator.Error || error{
    /// The determinant is zero for every `s`.
    SingularPencil,
    /// The dense iteration did not settle.
    NoConvergence,
};

/// The eigenvalues, how many there are where all are asked for, and where the two differ.
pub const Found = sparse_eigen.Found;

/// The pencil's structure without its empty entries, its rows renamed to
/// the column each is matched to, and its blocks.
const Cut = struct {
    memory: std.heap.ArenaAllocator,
    pattern: Pattern,
    a: []f64,
    b: []f64,
    blocks: core.classes.Blocks,

    fn init(gpa: Allocator, pencil: Pencil) Error!Cut {
        var memory: std.heap.ArenaAllocator = .init(gpa);
        errdefer memory.deinit();
        const arena = memory.allocator();
        const n = pencil.column_starts.len - 1;
        const starts = try arena.alloc(u32, n + 1);
        const rows = try arena.alloc(u32, pencil.rows.len);
        const a = try arena.alloc(f64, pencil.rows.len);
        const b = try arena.alloc(f64, pencil.rows.len);
        var count: u32 = 0;
        for (0..n) |column| {
            starts[column] = count;
            for (pencil.column_starts[column]..pencil.column_starts[column + 1]) |entry| {
                if (pencil.a[entry] == 0 and pencil.b[entry] == 0) continue;
                rows[count] = pencil.rows[entry];
                a[count] = pencil.a[entry];
                b[count] = pencil.b[entry];
                count += 1;
            }
        }
        starts[n] = count;
        const row_of_column = try arena.alloc(u32, n);
        try matched(gpa, starts, rows[0..count], row_of_column);
        const column_of_row = try arena.alloc(u32, n);
        for (row_of_column, 0..) |row, column| column_of_row[row] = @intCast(column);
        for (rows[0..count]) |*row| row.* = column_of_row[row.*];
        for (0..n) |column| sortColumn(rows[starts[column]..starts[column + 1]], a[starts[column]..starts[column + 1]], b[starts[column]..starts[column + 1]]);
        const pattern: Pattern = .{ .column_starts = starts, .row_of = @ptrCast(rows[0..count]) };
        const blocks = try core.classes.stronglyConnected(arena, pattern);
        return .{ .memory = memory, .pattern = pattern, .a = a[0..count], .b = b[0..count], .blocks = blocks };
    }

    fn deinit(cut: *Cut) void {
        cut.memory.deinit();
    }
};

/// The largest block solved dense where not all of it is wanted: some 25 cubes of it, milliseconds' work.
const dense_max = 100;
/// The smallest block whose dense roots are held against the determinant: rounding moves five equal roots by `eps^(1/5)`, 7e-4, six by 2e-3.
const held_min = 6;

/// The eigenvalues nearest `settings.around`, nearest first: `settings.wanted`,
/// one more where a conjugate pair would be cut, or all there are. A value
/// repeated counts as often as it is one. The caller owns them. Allocates
/// scratch from `gpa` and frees it. Errors: `SingularPencil`,
/// `NoConvergence`, `OutOfMemory`. Asserts the sizes and that something is wanted.
pub fn nearest(gpa: Allocator, pencil: Pencil, settings: Settings, pool: *exec.Pool, width: exec.Width) Error!Found {
    assert(settings.wanted >= 1);
    assert(pencil.rows.len == pencil.a.len and pencil.a.len == pencil.b.len);
    assert(pencil.rows.len == pencil.column_starts[pencil.column_starts.len - 1]);
    var cut: Cut = try .init(gpa, pencil);
    defer cut.deinit();
    var found: std.ArrayList(Root) = .empty;
    defer found.deinit(gpa);
    var counted: ?usize = 0;
    var apart: ?[2]f64 = null;
    const place = try gpa.alloc(u32, cut.pattern.unknownCount());
    defer gpa.free(place);
    var blocks_memory: std.heap.ArenaAllocator = .init(gpa);
    defer blocks_memory.deinit();
    for (0..cut.blocks.count()) |block| {
        const unknowns = cut.blocks.unknownsOf(@intCast(block));
        for (unknowns, 0..) |unknown, at| place[unknown] = @intCast(at);
        const before = found.items.len;
        if (unknowns.len == 1) {
            for (cut.pattern.column_starts[unknowns[0]]..cut.pattern.column_starts[unknowns[0] + 1]) |entry| {
                if (cut.pattern.row_of[entry].index() == unknowns[0] and cut.b[entry] != 0) try found.append(gpa, .{ .s = .init(-cut.a[entry] / cut.b[entry], 0) });
            }
            if (counted) |*whole| whole.* += found.items.len - before;
            continue;
        }
        _ = blocks_memory.reset(.retain_capacity);
        const is_small = unknowns.len <= @as(usize, if (settings.wanted < unknowns.len) dense_max else dense_eigen.unknowns_max);
        // Where the dense QR gives up the windows give what they find.
        const is_dense = is_small and if (denseBlock(gpa, cut, unknowns, @intCast(block), place, &found)) true else |err| if (err == error.NoConvergence) false else return err;
        const own_block = try blockOf(blocks_memory.allocator(), cut, unknowns, @intCast(block), place, if (is_dense) 0 else settings.around, settings.pivoting, width);
        const seen: Found = if (is_dense) try heldBlock(gpa, own_block, found.items[before..], pool) else try sparseBlock(gpa, own_block, settings, &found, pool);
        counted = if (counted) |all| if (seen.counted) |own| all + own else null else null;
        if (seen.apart) |own| {
            const least, const most = apart orelse own;
            apart = .{ @min(least, own[0]), @max(most, own[1]) };
        }
    }
    std.mem.sort(Root, found.items, settings.around, nearer);
    var count: usize = @min(found.items.len, settings.wanted);
    // A pair stands together, its lower half first.
    if (count < found.items.len and found.items[count - 1].s.im < 0 and found.items[count].s.im == -found.items[count - 1].s.im) count += 1;
    return .{ .roots = try gpa.dupe(Root, found.items[0..count]), .counted = counted, .apart = apart };
}

// ---- private ----

/// The matching, its error by this file's name.
fn matched(gpa: Allocator, starts: []const u32, rows: []const u32, row_of_column: []u32) Error!void {
    sparse_lu.transversal.match(gpa, starts, rows, row_of_column) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => return error.SingularPencil,
    };
}

/// Sorts one column's entries by row, by insertion: a column is short.
fn sortColumn(rows: []u32, a: []f64, b: []f64) void {
    for (1..@max(rows.len, 1)) |end| {
        var at = end;
        while (at > 0 and rows[at - 1] > rows[at]) : (at -= 1) {
            std.mem.swap(u32, &rows[at - 1], &rows[at]);
            std.mem.swap(f64, &a[at - 1], &a[at]);
            std.mem.swap(f64, &b[at - 1], &b[at]);
        }
    }
}

/// Appends every finite eigenvalue of `block`, solved dense.
fn denseBlock(gpa: Allocator, cut: Cut, unknowns: []const u32, block: u32, place: []const u32, found: *std.ArrayList(Root)) Error!void {
    const n = unknowns.len;
    const planes = try gpa.alloc(f64, 2 * n * n);
    defer gpa.free(planes);
    @memset(planes, 0);
    for (unknowns, 0..) |unknown, column| for (cut.pattern.column_starts[unknown]..cut.pattern.column_starts[unknown + 1]) |entry| {
        const row = cut.pattern.row_of[entry].index();
        if (cut.blocks.block_of[row] != block) continue;
        planes[place[row] * n + column] = cut.a[entry];
        planes[(n + place[row]) * n + column] = cut.b[entry];
    };
    try found.ensureUnusedCapacity(gpa, n);
    const count = dense_eigen.finite(gpa, planes[0 .. n * n], planes[n * n ..], n, found.unusedCapacitySlice()[0..n]) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.TooLarge => unreachable, // `nearest` sends none over its limit
        error.SingularPencil => return error.SingularPencil,
        error.NoConvergence => return error.NoConvergence,
    };
    found.items.len += count;
}

/// What the determinant says of `roots`, all that the dense path gives of `block`.
fn heldBlock(gpa: Allocator, block: sparse_eigen.Block, roots: []const Root, pool: *exec.Pool) Allocator.Error!Found {
    const sure: Found = .{ .roots = &.{}, .counted = roots.len };
    if (block.pattern.unknownCount() < held_min) return sure;
    // Where no circle counts, elimination alone stands for the list, which takes infinity out as no determinant does.
    const seen = held.against(gpa, block, roots, pool) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.SingularPencil => return sure,
    };
    return .{ .roots = &.{}, .counted = seen.counted orelse roots.len, .apart = seen.apart };
}

/// `block` alone, about the point `around`: `A + (around + t) B`, whose origin it is.
fn blockOf(arena: Allocator, cut: Cut, unknowns: []const u32, block: u32, place: []const u32, around: f64, pivoting: sparse_lu.Pivoting, width: exec.Width) Allocator.Error!sparse_eigen.Block {
    const n = unknowns.len;
    var most: usize = 0;
    for (unknowns) |unknown| most += cut.pattern.column_starts[unknown + 1] - cut.pattern.column_starts[unknown];
    const starts = try arena.alloc(u32, n + 1);
    const rows = try arena.alloc(u32, most);
    const a = try arena.alloc(f64, most);
    const b = try arena.alloc(f64, most);
    var count: u32 = 0;
    for (unknowns, 0..) |unknown, column| {
        starts[column] = count;
        for (cut.pattern.column_starts[unknown]..cut.pattern.column_starts[unknown + 1]) |entry| {
            const row = cut.pattern.row_of[entry].index();
            if (cut.blocks.block_of[row] != block) continue;
            rows[count] = place[row];
            a[count] = cut.a[entry] + around * cut.b[entry];
            b[count] = cut.b[entry];
            count += 1;
        }
        sortColumn(rows[starts[column]..count], a[starts[column]..count], b[starts[column]..count]);
    }
    starts[n] = count;
    return .{ .pattern = .{ .column_starts = starts, .row_of = @ptrCast(rows[0..count]) }, .a = a[0..count], .b = b[0..count], .pivoting = pivoting, .width = width };
}

/// Appends the eigenvalues of `block`, all or as many as are wanted nearest the point, and tells what was counted; its own list is freed.
fn sparseBlock(gpa: Allocator, block: sparse_eigen.Block, settings: Settings, found: *std.ArrayList(Root), pool: *exec.Pool) Error!Found {
    const seen = try sparse_eigen.every(gpa, block, settings.wanted, pool);
    defer gpa.free(seen.roots);
    for (seen.roots) |root| try found.append(gpa, .{ .s = root.s.add(.init(settings.around, 0)), .doubtful = root.doubtful });
    return .{ .roots = &.{}, .counted = seen.counted, .apart = seen.apart };
}

/// Nearer to `around` first; a pair's halves together, the lower first.
fn nearer(around: f64, x: Root, y: Root) bool {
    const p = std.math.hypot(x.s.re - around, x.s.im);
    const q = std.math.hypot(y.s.re - around, y.s.im);
    if (p != q) return p < q;
    if (x.s.re != y.s.re) return x.s.re < y.s.re;
    return x.s.im < y.s.im;
}
