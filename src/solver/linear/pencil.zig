//! The finite eigenvalues of a sparse pencil nearest a point: two matrices on
//! one pattern in; the `s` with `det(A + s B) = 0` nearest it out. The pencil
//! is first cut into the blocks its pattern allows: rows matched to columns,
//! then the strongly connected components, whose eigenvalues are the whole's.
//! This is not for speed alone. A transfer function that falls as `s^-k` has a
//! chain of `k` at infinity, and equal stages in a row have one pole `k`
//! times; either comes out of rounding as a ring of `eps^(1/k)`, values that
//! are none. Such chains run from block to block, and a block alone has not
//! got them. A block of one is `-a / b`; one of up to `dense_max`, or whose
//! every value is wanted, is solved dense (`dense_eigen.zig`); a larger one by
//! its nearest (`sparse_eigen.zig`).
//! A chain inside a large block is still possible, so every value from one is
//! tested: Newton on the block's own resolvent, a complex factor a step, must settle
//! beside it. One it takes away is no eigenvalue, and then no answer is given.
//! Cites: Duff and Reid 1978 (the block triangular form); Golub and Van Loan,
//! 4th ed., 7.2 (a chain's sensitivity); docs/DECISIONS.md SS13, SS15.
//!
//! Contents:
//! - `pub const Pencil = struct`: the matrices, by column.
//! - `pub const Settings = struct`: how many, nearest what.
//! - `pub const Error`: why no eigenvalues came out.
//! - `pub fn nearest(gpa: Allocator, pencil: Pencil, settings: Settings, pool: *exec.Pool, width: exec.Width) Error![]dense_eigen.Root`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const dense_eigen = @import("dense_eigen.zig");
const sparse_eigen = @import("sparse_eigen.zig");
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
    /// An iteration did not settle, or what it settled on is no eigenvalue.
    NoConvergence,
};

/// A complex number.
const Complex = std.math.Complex(f64);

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

/// How far Newton may take a value a large block gave before it settles, over
/// its distance from the point: SPICE's `reltol`. Four equal stages come out of
/// rounding a hundred thousandth from their pole; the ring that a chain of a
/// hundred opens to is a tenth away from it, and Newton leaves it step by step.
const moved_max = 1e-3;
/// A step this small has settled, in the same measure.
const settled_max = 1e-6;
/// How much farther than its nearest a shift sees: half of where `sparse_eigen` takes the rest for infinity's.
const sight = 0.5 / sparse_eigen.infinite_share;
/// The shifts tried for as many as are wanted: twenty decades of them.
const shifts_max = 4;
/// Newton's steps: towards `k` poles that rounding cannot tell apart each takes a `k`th of the way.
const steps_max = 40;

/// The eigenvalues nearest `settings.around`, nearest first: `settings.wanted`,
/// one more where a conjugate pair would be cut, or all there are. A value
/// repeated counts as often as it is one. The caller owns them. Allocates
/// scratch from `gpa` and frees it. Errors: `SingularPencil`,
/// `NoConvergence`, `OutOfMemory`. Asserts the sizes and that something is wanted.
pub fn nearest(gpa: Allocator, pencil: Pencil, settings: Settings, pool: *exec.Pool, width: exec.Width) Error![]Root {
    assert(settings.wanted >= 1);
    assert(pencil.rows.len == pencil.a.len and pencil.a.len == pencil.b.len);
    assert(pencil.rows.len == pencil.column_starts[pencil.column_starts.len - 1]);
    var cut: Cut = try .init(gpa, pencil);
    defer cut.deinit();
    var found: std.ArrayList(Root) = .empty;
    defer found.deinit(gpa);
    const place = try gpa.alloc(u32, cut.pattern.unknownCount());
    defer gpa.free(place);
    for (0..cut.blocks.count()) |block| {
        const unknowns = cut.blocks.unknownsOf(@intCast(block));
        for (unknowns, 0..) |unknown, at| place[unknown] = @intCast(at);
        if (unknowns.len == 1) {
            for (cut.pattern.column_starts[unknowns[0]]..cut.pattern.column_starts[unknowns[0] + 1]) |entry| {
                if (cut.pattern.row_of[entry].index() == unknowns[0] and cut.b[entry] != 0) try found.append(gpa, .{ .s = .init(-cut.a[entry] / cut.b[entry], 0) });
            }
        } else if (unknowns.len <= @as(usize, if (settings.wanted < unknowns.len) dense_max else dense_eigen.unknowns_max)) {
            try denseBlock(gpa, cut, unknowns, @intCast(block), place, &found);
        } else try sparseBlock(gpa, cut, unknowns, @intCast(block), place, settings, &found, pool, width);
    }
    std.mem.sort(Root, found.items, settings.around, nearer);
    var count: usize = @min(found.items.len, settings.wanted);
    // A pair stands together, its lower half first.
    if (count < found.items.len and found.items[count - 1].s.im < 0 and found.items[count].s.im == -found.items[count - 1].s.im) count += 1;
    return gpa.dupe(Root, found.items[0..count]);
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

/// Appends the eigenvalues of `block` nearest the point, as many as are wanted, each tested.
fn sparseBlock(gpa: Allocator, cut: Cut, unknowns: []const u32, block: u32, place: []const u32, settings: Settings, found: *std.ArrayList(Root), pool: *exec.Pool, width: exec.Width) Error!void {
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    const arena = memory.allocator();
    const n = unknowns.len;
    var most: usize = 0;
    for (unknowns) |unknown| most += cut.pattern.column_starts[unknown + 1] - cut.pattern.column_starts[unknown];
    const starts = try arena.alloc(u32, n + 1);
    const rows = try arena.alloc(u32, most);
    const a = try arena.alloc(f64, most);
    const b = try arena.alloc(f64, most);
    var count: u32 = 0;
    // The rates at which the matrices weigh alike: what "a little beside" is measured by.
    var sizes: [2]f64 = .{ 0, 0 };
    for (unknowns, 0..) |unknown, column| {
        starts[column] = count;
        for (cut.pattern.column_starts[unknown]..cut.pattern.column_starts[unknown + 1]) |entry| {
            const row = cut.pattern.row_of[entry].index();
            if (cut.blocks.block_of[row] != block) continue;
            rows[count] = place[row];
            a[count] = cut.a[entry];
            b[count] = cut.b[entry];
            sizes[0] += @abs(a[count]);
            sizes[1] += @abs(b[count]);
            count += 1;
        }
        sortColumn(rows[starts[column]..count], a[starts[column]..count], b[starts[column]..count]);
    }
    starts[n] = count;
    if (sizes[1] == 0) return; // no charge in it: nothing finite
    const pattern: Pattern = .{ .column_starts = starts, .row_of = @ptrCast(rows[0..count]) };
    var symbolic = sparse_lu.Symbolic.init(gpa, pattern, .minimum_degree) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => unreachable, // its diagonal is the matching
    };
    defer symbolic.deinit(gpa);
    var numeric: sparse_lu.Numeric = try .init(gpa, 1);
    defer numeric.deinit(gpa);
    const shifted = try arena.alloc(f64, count);
    const out = try arena.alloc(Complex, 2 * @as(usize, settings.wanted) + 1);
    // Every eigenvalue nearer to the point than `reached` is found. Where a shift sees too few, the next stands off by a tenth of that:
    // the near ones are then all about as far, and it sees `sight` times farther.
    var reached: f64 = 0;
    var given: u32 = 0;
    for (0..shifts_max) |turn| {
        // The point itself, unless an eigenvalue stands on it.
        const shift = for ([_]f64{ 0, 1e-9, -3e-7, 1.7e-4 }) |beside| {
            const shift = settings.around + reached / 10 + beside * (@abs(settings.around) + (if (turn == 0) sizes[0] / sizes[1] else reached));
            for (shifted, a[0..count], b[0..count]) |*value, x, y| value.* = x + shift * y;
            _ = try sparse_lu.factor(&symbolic, &numeric, shifted, settings.pivoting, gpa, pool, width);
            if (!numeric.singular[0]) break shift;
        } else return if (turn == 0) error.SingularPencil;
        const known = given;
        const asked = settings.wanted + known;
        const number = try sparse_eigen.nearest(gpa, .{ .factor = &numeric, .shift = shift, .pattern = pattern, .values = b[0..count] }, .{ .wanted = asked }, out, pool, width);
        if (number == 0) return;
        if (!try stand(gpa, &symbolic, pattern, a[0..count], b[0..count], shift, settings.pivoting, out[0..number], pool, width)) return if (turn == 0) error.NoConvergence;
        const farthest = if (number < asked) sight * out[0].sub(.init(shift, 0)).magnitude() else out[number - 1].sub(.init(shift, 0)).magnitude();
        const seen = farthest - @abs(shift - settings.around);
        for (out[0..number]) |s| {
            const distance = s.sub(.init(settings.around, 0)).magnitude();
            // The ones known come again, and past what is seen there may be nearer ones that are not.
            if (turn > 0 and (distance <= reached or distance > seen)) continue;
            try found.append(gpa, .{ .s = s });
            given += 1;
        }
        if (given >= settings.wanted or !(seen > reached)) return;
        reached = seen;
    }
}

/// Whether each of `values` is an eigenvalue: Newton on `1 / (l' (A + s B)^-1 r)`,
/// `l` and `r` fixed vectors of chance, settles within `moved_max` of its
/// distance from `shift`. Of a pair one half is tested.
fn stand(gpa: Allocator, symbolic: *const sparse_lu.Symbolic, pattern: Pattern, a: []const f64, b: []const f64, shift: f64, pivoting: sparse_lu.Pivoting, values: []const Complex, pool: *exec.Pool, width: exec.Width) Allocator.Error!bool {
    const n = pattern.unknownCount();
    var numeric: sparse_lu.ComplexNumeric = try .init(gpa, 1);
    defer numeric.deinit(gpa);
    const matrix = try sparse_lu.allocatePlane(gpa, .complex, a.len);
    defer sparse_lu.freePlane(gpa, matrix);
    const x = try sparse_lu.allocatePlane(gpa, .complex, n);
    defer sparse_lu.freePlane(gpa, x);
    const product = try sparse_lu.allocatePlane(gpa, .complex, n);
    defer sparse_lu.freePlane(gpa, product);
    const chance = try gpa.alloc(f64, 2 * @as(usize, n));
    defer gpa.free(chance);
    var generator: std.Random.DefaultPrng = .init(0x1ef7);
    for (chance) |*value| value.* = generator.random().floatNorm(f64);
    const left = chance[0..n];
    const right = chance[n..];
    for (values) |s| {
        if (s.im < 0) continue;
        const distance = s.sub(.init(shift, 0)).magnitude();
        var at = s;
        for (0..steps_max) |_| {
            for (matrix.re, matrix.im, a, b) |*re, *im, p, q| {
                re.* = p + at.re * q;
                im.* = at.im * q;
            }
            _ = try sparse_lu.factor(symbolic, &numeric, .{ .re = matrix.re, .im = matrix.im }, pivoting, gpa, pool, width);
            if (numeric.singular[0]) break; // singular to rounding there: it stands
            @memcpy(x.re, right);
            @memset(x.im, 0);
            sparse_lu.solve(&numeric, x, pool, width);
            const resolvent = dot(left, x);
            @memset(product.re, 0);
            @memset(product.im, 0);
            for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                product.re[pattern.row_of[slot].index()] += b[slot] * x.re[column];
                product.im[pattern.row_of[slot].index()] += b[slot] * x.im[column];
            };
            sparse_lu.solve(&numeric, product, pool, width);
            const step = resolvent.div(dot(left, product));
            at = at.sub(step);
            if (!(at.sub(s).magnitude() <= moved_max * distance)) return false;
            if (step.magnitude() <= settled_max * distance) break;
        } else return false;
    }
    return true;
}

/// `l' x`, `x` a complex plane.
fn dot(left: []const f64, x: anytype) Complex {
    return .init(sparse_eigen.inner(left, x.re), sparse_eigen.inner(left, x.im));
}

/// Nearer to `around` first; a pair's halves together, the lower first.
fn nearer(around: f64, x: Root, y: Root) bool {
    const p = std.math.hypot(x.s.re - around, x.s.im);
    const q = std.math.hypot(y.s.re - around, y.s.im);
    if (p != q) return p < q;
    if (x.s.re != y.s.re) return x.s.re < y.s.re;
    return x.s.im < y.s.im;
}
