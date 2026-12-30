//! The finite eigenvalues of sparse pencils, all or those nearest a point:
//! two matrices on one pattern each in; the `s` with `det(A + s B) = 0` out. A pencil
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
//! The dense blocks of all pencils go to the cores side by side; then the larger,
//! one after another, for each has work for every core. So a circuit of any size
//! is solved in one way.
//! Cites: Duff and Reid 1978 (the block triangular form); Golub and Van Loan,
//! 4th ed., 7.2 (a chain's sensitivity); docs/DECISIONS.md SS13, SS15, PZ1.
//!
//! Contents:
//! - `pub const Pencil = struct`: the matrices, by column.
//! - `pub const Settings = struct`: how many, nearest what.
//! - `pub const Error`: why no eigenvalues came out.
//! - `pub const Found`: the eigenvalues, how many are counted, and where the two differ.
//! - `pub fn nearest(gpa: Allocator, pencils: []const Pencil, settings: Settings, pool: *exec.Pool, width: exec.Width, found: []Error!Found) Allocator.Error!void`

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
    pattern: Pattern,
    a: []f64,
    b: []f64,
    blocks: core.classes.Blocks,
    /// Per unknown, its number within its block.
    place: []u32,
    /// A dense block's roots, in the stretch of its unknowns in `blocks.members`.
    roots: []Root,

    /// All of it in `arena`; `gpa` holds scratch.
    fn init(arena: Allocator, gpa: Allocator, pencil: Pencil) Error!Cut {
        const n = pencil.column_starts.len - 1;
        assert(pencil.rows.len == pencil.a.len and pencil.a.len == pencil.b.len);
        assert(pencil.rows.len == pencil.column_starts[n]);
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
        const place = try arena.alloc(u32, n);
        for (0..blocks.count()) |block| for (blocks.unknownsOf(@intCast(block)), 0..) |unknown, at| {
            place[unknown] = @intCast(at);
        };
        return .{ .pattern = pattern, .a = a[0..count], .b = b[0..count], .blocks = blocks, .place = place, .roots = try arena.alloc(Root, n) };
    }
};

/// A block that is solved dense, by its pencil and its number, and what came of it: null where the QR gave up, for the windows to look.
const Small = struct { cut: u32, block: u32, answer: Error!?Found = null };

/// What the workers share while they solve the small blocks.
const Work = struct {
    gpa: Allocator,
    cuts: []const Error!Cut,
    small: []Small,
    pivoting: sparse_lu.Pivoting,
    width: exec.Width,
    solo: *exec.Pool,

    fn one(work: *const Work, index: u32, _: u32) void {
        const small = &work.small[index];
        const cut = if (work.cuts[small.cut]) |*whole| whole else |_| unreachable; // one that failed has no blocks
        small.answer = if (denseBlock(work, cut, small.block)) |found| found else |err| if (err == error.NoConvergence) null else err;
    }
};

/// The largest block solved dense where not all of it is wanted: some 25 cubes of it, milliseconds' work.
const dense_max = 100;
/// The smallest block whose dense roots are held against the determinant: rounding moves five equal roots by `eps^(1/5)`, 7e-4, six by 2e-3.
const held_min = 6;

/// Writes into `found`, per pencil, the eigenvalues nearest `settings.around`, nearest first: `settings.wanted`,
/// one more where a conjugate pair would be cut, or all there are; or why there are none: `SingularPencil`,
/// `NoConvergence`, `OutOfMemory`. A value repeated counts as often as it is one. The caller owns them. Allocates
/// scratch from `gpa` and frees it; after an error of its own nothing is owned. Asserts the sizes and that something is wanted.
pub fn nearest(gpa: Allocator, pencils: []const Pencil, settings: Settings, pool: *exec.Pool, width: exec.Width, found: []Error!Found) Allocator.Error!void {
    assert(settings.wanted >= 1);
    assert(pencils.len == found.len);
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    const arena = memory.allocator();
    const cuts = try arena.alloc(Error!Cut, pencils.len);
    var small: std.ArrayList(Small) = .empty;
    for (cuts, pencils, 0..) |*into, pencil, which| {
        into.* = Cut.init(arena, gpa, pencil);
        const blocks = if (into.*) |whole| whole.blocks else |_| continue;
        for (0..blocks.count()) |block| {
            const n = blocks.unknownsOf(@intCast(block)).len;
            const most: usize = if (settings.wanted < n) dense_max else dense_eigen.unknowns_max;
            if (n > 1 and n <= most) try small.append(arena, .{ .cut = @intCast(which), .block = @intCast(block) });
        }
    }
    var solo = exec.Pool.init(gpa, pool.io, 1) catch return error.OutOfMemory;
    defer solo.deinit(gpa);
    const work: Work = .{ .gpa = gpa, .cuts = cuts, .small = small.items, .pivoting = settings.pivoting, .width = width, .solo = &solo };
    pool.run(@intCast(small.items.len), &work, Work.one);
    var rest: []const Small = small.items;
    for (cuts, found, 0..) |*cut, *into, which| {
        const own = for (rest, 0..) |one, at| {
            if (one.cut != which) break at;
        } else rest.len;
        into.* = if (cut.*) |*whole| gathered(gpa, whole, rest[0..own], settings, pool, width) else |err| err;
        rest = rest[own..];
    }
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

/// The roots of `cut` nearest the point, of its blocks in their order: one unknown's at sight, a small block's from `small`, a larger one's by windows.
fn gathered(gpa: Allocator, cut: *const Cut, small: []const Small, settings: Settings, pool: *exec.Pool, width: exec.Width) Error!Found {
    var roots: std.ArrayList(Root) = .empty;
    defer roots.deinit(gpa);
    var counted: ?usize = 0;
    var apart: ?[2]f64 = null;
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    var next: usize = 0;
    for (0..cut.blocks.count()) |block| {
        const unknowns = cut.blocks.unknownsOf(@intCast(block));
        if (unknowns.len == 1) {
            const before = roots.items.len;
            for (cut.pattern.column_starts[unknowns[0]]..cut.pattern.column_starts[unknowns[0] + 1]) |entry| {
                if (cut.pattern.row_of[entry].index() == unknowns[0] and cut.b[entry] != 0) try roots.append(gpa, .{ .s = .init(-cut.a[entry] / cut.b[entry], 0) });
            }
            if (counted) |*whole| whole.* += roots.items.len - before;
            continue;
        }
        const is_small = next < small.len and small[next].block == block;
        const dense: ?Found = if (is_small) try small[next].answer else null;
        next += @intFromBool(is_small);
        const seen = dense orelse windows: {
            _ = memory.reset(.retain_capacity);
            break :windows try sparseBlock(gpa, try blockOf(memory.allocator(), cut, @intCast(block), settings.around, settings.pivoting, width), settings, &roots, pool);
        };
        if (dense != null) try roots.appendSlice(gpa, seen.roots);
        counted = if (counted) |all| if (seen.counted) |own| all + own else null else null;
        if (seen.apart) |own| {
            const least, const most = apart orelse own;
            apart = .{ @min(least, own[0]), @max(most, own[1]) };
        }
    }
    assert(next == small.len);
    std.mem.sort(Root, roots.items, settings.around, nearer);
    var count: usize = @min(roots.items.len, settings.wanted);
    // A pair stands together, its lower half first.
    if (count < roots.items.len and roots.items[count - 1].s.im < 0 and roots.items[count].s.im == -roots.items[count - 1].s.im) count += 1;
    return .{ .roots = try gpa.dupe(Root, roots.items[0..count]), .counted = counted, .apart = apart };
}

/// Every finite eigenvalue of `block`, solved dense, in the block's stretch of `cut.roots`, and what the determinant says of them.
fn denseBlock(work: *const Work, cut: *const Cut, block: u32) Error!Found {
    const gpa = work.gpa;
    const unknowns = cut.blocks.unknownsOf(block);
    const n = unknowns.len;
    const planes = try gpa.alloc(f64, 2 * n * n);
    defer gpa.free(planes);
    @memset(planes, 0);
    for (unknowns, 0..) |unknown, column| for (cut.pattern.column_starts[unknown]..cut.pattern.column_starts[unknown + 1]) |entry| {
        const row = cut.pattern.row_of[entry].index();
        if (cut.blocks.block_of[row] != block) continue;
        planes[cut.place[row] * n + column] = cut.a[entry];
        planes[(n + cut.place[row]) * n + column] = cut.b[entry];
    };
    const roots = cut.roots[cut.blocks.starts[block]..][0..n];
    const count = dense_eigen.finite(gpa, planes[0 .. n * n], planes[n * n ..], n, roots) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.TooLarge => unreachable, // `nearest` sends none over its limit
        error.SingularPencil => return error.SingularPencil,
        error.NoConvergence => return error.NoConvergence,
    };
    if (n < held_min) return .{ .roots = roots[0..count], .counted = count };
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    const own = try blockOf(memory.allocator(), cut, block, 0, work.pivoting, work.width);
    // Where no circle counts, elimination alone stands for the list, which takes infinity out as no determinant does.
    const seen = held.against(gpa, own, roots[0..count], work.solo) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.SingularPencil => return .{ .roots = roots[0..count], .counted = count },
    };
    return .{ .roots = roots[0..count], .counted = seen.counted orelse count, .apart = seen.apart };
}

/// `block` alone, about the point `around`: `A + (around + t) B`, whose origin it is.
fn blockOf(arena: Allocator, cut: *const Cut, block: u32, around: f64, pivoting: sparse_lu.Pivoting, width: exec.Width) Allocator.Error!sparse_eigen.Block {
    const unknowns = cut.blocks.unknownsOf(block);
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
            rows[count] = cut.place[row];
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
