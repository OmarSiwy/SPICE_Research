//! The thinned `L D L'` of a symmetric matrix of branches, made node by node
//! of the structure's tree: the matrix's values in, the sweeps out. No entry
//! off the matrix's diagonal is above zero and no row's sum below it, so the factor exists
//! whatever is left out (Meijerink and van der Vorst, 1977). A node's columns
//! take what its branches owe them and what its own earlier ones do, and it
//! owes the nodes above it the rest. An entry that would join two branches is
//! left out, as small ones are. A worker does its own nodes and waits for the
//! branches of the ones above, so the factor does not depend on how many
//! workers there are. Left-looking, in f64 in a working column of its own.
//! Cites: `research/testbed/engine/held_linear.hpp` (`PartFactor`);
//! docs/DECISIONS.md HF2 and HF6.
//!
//! Contents:
//! - `pub fn symmetric(gpa: Allocator, structure: *const Structure, values: []const f64, cut: f64, pool: *exec.Pool, crew: *Crew) Allocator.Error!?Sweeps`
//! - `pub fn columnsOf(gpa: Allocator, structure: *const Structure, values: []const f64, cut: f64) Allocator.Error!?Rows`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const crews = @import("crew.zig");
const Crew = crews.Crew;
const Worker = crews.Worker;
const Shares = crews.Shares;
const Sweeps = @import("thinned.zig").Sweeps;
const Rows = @import("rows.zig").Rows;
const Columns = @import("sides.zig").Columns;
const Sides = @import("sides.zig").Sides;
const Structure = @import("structure.zig").Structure;
const Tree = @import("tree.zig").Tree;

/// The end of a list, or no step.
const none = std.math.maxInt(u32);

/// The least entry of a node's inverse that is kept.
const cut_inverse = 3e-3;

/// One node's columns, and what it owes the nodes above it: a column for
/// every row of theirs, the nearest node's first.
const Piece = struct {
    columns: Rows = .{},
    /// The thinned inverse of a node's own triangle, by columns of places in it, its sign turned; of a part none.
    inverse: Rows = .{},
    owed_starts: std.ArrayList(u32) = .empty,
    owed_rows: std.ArrayList(u32) = .empty,
    owed: std.ArrayList(f64) = .empty,
    owed_diagonal: std.ArrayList(f64) = .empty,
    products: u64 = 0,
    state: enum { none, made, no_pivot, out_of_memory } = .none,

    fn deinit(piece: *Piece, gpa: Allocator) void {
        piece.columns.deinit(gpa);
        piece.inverse.deinit(gpa);
        piece.owed_starts.deinit(gpa);
        piece.owed_rows.deinit(gpa);
        piece.owed.deinit(gpa);
        piece.owed_diagonal.deinit(gpa);
        piece.* = undefined;
    }
};

/// One factor in the making, shared by its workers.
const Making = struct {
    gpa: Allocator,
    structure: *const Structure,
    values: []const f64,
    cut: f64,
    pieces: []Piece,
    shares: *const Shares,
    /// Per node: where its columns lie, once it is made.
    columns: []const Columns,
    sides: []Sides,
    /// Per set: whether its sides are there.
    laid: []bool,
    inverse: []f32,
    crew: *Crew,
    last: Worker = undefined,

    fn work(making: *Making, index: u32, _: u32) void {
        var worker: Worker = .of(making.crew, index);
        // Without its scratch a worker still walks, since others wait for its sets: every one of them then fails.
        var scratch: ?Scratch = Scratch.init(making.gpa, making.structure.n) catch null;
        defer if (scratch) |*own| own.deinit();
        const working: Working = .{ .making = making, .scratch = if (scratch) |*own| own else null };
        worker.walk(making.shares, .up, &working, Working.visit);
        if (index == 0) making.last = worker;
    }
};

/// One worker's walk.
const Working = struct {
    making: *Making,
    scratch: ?*Scratch,

    fn visit(working: *const Working, index: u32) void {
        const making = working.making;
        const set = &making.shares.sets[index];
        for (set.nodes) |node| {
            const made = if (working.scratch) |scratch| make(making.gpa, scratch, making.structure, making.values, making.cut, making.pieces, making.inverse, node) else error.OutOfMemory;
            made catch {
                making.pieces[node].state = .out_of_memory;
            };
        }
        const last = &making.pieces[set.nodes[set.nodes.len - 1]];
        if (last.state != .made) return;
        making.sides[index] = Sides.init(making.gpa, making.structure.n, &making.structure.tree, set, making.columns) catch {
            last.state = .out_of_memory;
            return;
        };
        making.laid[index] = true;
    }
};

/// One worker's working memory for its nodes. The working column is `dense`
/// where `mark` bears its number, which no other column of the worker's had.
const Scratch = struct {
    gpa: Allocator,
    words: []u32,
    reals: []f64,
    first: []u32,
    next: []u32,
    at: []u32,
    mark: []u32,
    dense: []f64,
    pivots: []f64,
    touched: std.ArrayList(u32) = .empty,
    column: u32 = 0,

    fn init(gpa: Allocator, n: usize) Allocator.Error!Scratch {
        const words = try gpa.alloc(u32, 4 * n);
        errdefer gpa.free(words);
        const reals = try gpa.alloc(f64, 2 * n);
        @memset(words[3 * n ..], 0);
        return .{ .gpa = gpa, .words = words, .reals = reals, .first = words[0..n], .next = words[n..][0..n], .at = words[2 * n ..][0..n], .mark = words[3 * n ..], .dense = reals[0..n], .pivots = reals[n..] };
    }

    fn deinit(working: *Scratch) void {
        working.touched.deinit(working.gpa);
        working.gpa.free(working.words);
        working.gpa.free(working.reals);
        working.* = undefined;
    }

    fn start(working: *Scratch) void {
        working.column += 1;
        working.touched.clearRetainingCapacity();
    }

    fn add(working: *Scratch, row: u32, value: f64) Allocator.Error!void {
        if (working.mark[row] != working.column) {
            working.mark[row] = working.column;
            working.dense[row] = 0;
            try working.touched.append(working.gpa, row);
        }
        working.dense[row] += value;
    }

    /// Adds what `branches` owe the column at `place` of theirs. Returns the diagonal's.
    fn owing(working: *Scratch, branches: []const *const Piece, place: usize) Allocator.Error!f64 {
        var diagonal: f64 = 0;
        for (branches) |branch| {
            diagonal += branch.owed_diagonal.items[place];
            const from = branch.owed_starts.items[place];
            const end = branch.owed_starts.items[place + 1];
            for (branch.owed_rows.items[from..end], branch.owed.items[from..end]) |row, value| try working.add(row, value);
        }
        return diagonal;
    }

    /// Adds the updates of the node's own columns that wait for row `j`, and sends them on. Returns the diagonal's.
    fn pull(working: *Scratch, columns: *const Rows, pivots: []const f64, first: []u32, next: []u32, at: []u32, j: u32, products: *u64) Allocator.Error!f64 {
        var diagonal: f64 = 0;
        var k = first[j];
        while (k != none) {
            const after = next[k];
            const from = at[k];
            const end = columns.starts.items[k + 1];
            const scaled = @as(f64, columns.values.items[from]) * pivots[k];
            diagonal -= scaled * columns.values.items[from];
            for (columns.others.items[from + 1 .. end], columns.values.items[from + 1 .. end]) |i, value| try working.add(i, -scaled * value);
            products.* += end - from;
            wait(first, next, at, columns.others.items, k, from + 1, end);
            k = after;
        }
        return diagonal;
    }
};

/// The thinned factor of the symmetric matrix whose lower triangle and
/// diagonal `values`, one a slot of the pattern, holds at `structure`'s
/// slots; null where a pivot is not positive. Left-looking, by columns: an
/// entry of L under `cut` is left out as soon as its column is made. Made by
/// `crew.size` workers of `pool`, each a unit of the tree, for as many.
/// Caller owns the result and must `deinit` it. Errors: `OutOfMemory`.
pub fn symmetric(gpa: Allocator, structure: *const Structure, values: []const f64, cut: f64, pool: *exec.Pool, crew: *Crew) Allocator.Error!?Sweeps {
    const n = structure.n;
    assert(values.len == structure.slot_count);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const memory = arena.allocator();
    const shares: Shares = try .init(memory, &structure.tree, crew.size);
    const inverse = try memory.alloc(f32, n);
    const sides = try memory.alloc(Sides, shares.sets.len);
    const laid = try gpa.alloc(bool, sides.len);
    defer gpa.free(laid);
    @memset(laid, false);
    errdefer for (sides, laid) |*own, there| if (there) own.deinit();
    const pieces = try gpa.alloc(Piece, structure.tree.nodes.len);
    defer gpa.free(pieces);
    @memset(pieces, .{});
    defer for (pieces) |*piece| piece.deinit(gpa);
    const columns = try gpa.alloc(Columns, pieces.len);
    defer gpa.free(columns);
    for (columns, pieces) |*own, *piece| own.* = .{ .own = &piece.columns, .inverse = &piece.inverse };
    var making: Making = .{ .gpa = gpa, .structure = structure, .values = values, .cut = cut, .pieces = pieces, .shares = &shares, .columns = columns, .sides = sides, .laid = laid, .inverse = inverse, .crew = crew };
    if (crew.size == 1) making.work(0, 0) else pool.run(crew.size, &making, Making.work);
    crew.end(&making.last);
    var entries: usize = 0;
    var products: u64 = 0;
    var good = true;
    for (pieces) |*piece| {
        if (piece.state == .out_of_memory) return error.OutOfMemory;
        good = good and piece.state == .made;
        products += piece.products;
    }
    if (!good) {
        for (sides, laid) |*own, there| if (there) own.deinit();
        arena.deinit();
        return null;
    }
    for (sides) |*own| entries += own.entries;
    // Last: the arena is copied into the result, so nothing may allocate after it.
    return .{ .arena = arena, .shares = shares, .sides = sides, .inverse = inverse, .entries = @intCast(entries), .products = products };
}

/// The same factor's columns of L, on a structure that is one part: what a
/// tree is cut by. Null where a pivot is not positive. Caller owns the
/// result and must `deinit` it with `gpa`. Asserts one part.
pub fn columnsOf(gpa: Allocator, structure: *const Structure, values: []const f64, cut: f64) Allocator.Error!?Rows {
    assert(structure.tree.parts == 1);
    const inverse = try gpa.alloc(f32, structure.n);
    defer gpa.free(inverse);
    var pieces = [1]Piece{.{}};
    errdefer pieces[0].deinit(gpa);
    var scratch: Scratch = try .init(gpa, structure.n);
    defer scratch.deinit();
    try make(gpa, &scratch, structure, values, cut, &pieces, inverse, 0);
    if (pieces[0].state == .made) return pieces[0].columns;
    pieces[0].deinit(gpa);
    return null;
}

// ---- private ----

/// The columns of node `node` and what it owes, its branches being done;
/// not `made` where one of theirs is not, or a pivot is not positive.
fn make(gpa: Allocator, scratch: *Scratch, structure: *const Structure, values: []const f64, cut: f64, pieces: []Piece, inverse: []f32, node: u32) Allocator.Error!void {
    const tree = &structure.tree;
    const of = tree.nodes[node];
    const lo = of.rows.from;
    const hi = of.rows.to;
    const piece = &pieces[node];
    var branches: [2]*const Piece = undefined;
    const branch_count: usize = if (of.children == null) 0 else 2;
    if (of.children) |children| for (children, &branches) |child, *branch| {
        branch.* = &pieces[child];
        if (branch.*.state != .made) return;
    };
    piece.columns = try .init(gpa, hi - lo, 2 * @as(usize, structure.lower_starts[hi] - structure.lower_starts[lo]));
    const columns = &piece.columns;
    // Column `k` of L waits in the list of the row it meets next; `at[k]` is its place there.
    const first = scratch.first;
    const next = scratch.next[0 .. hi - lo];
    const at = scratch.at[0 .. hi - lo];
    const pivots = scratch.pivots[0 .. hi - lo];
    const dense = scratch.dense;
    const working = scratch;
    var over = node;
    while (over != none) : (over = tree.nodes[over].parent) @memset(first[tree.nodes[over].rows.from..tree.nodes[over].rows.to], none);
    for (lo..hi) |j| {
        working.start();
        var pivot = values[structure.diagonal[j]];
        for (structure.lower_rows[structure.lower_starts[j]..structure.lower_starts[j + 1]], structure.lower_slots[structure.lower_starts[j]..structure.lower_starts[j + 1]]) |i, slot| {
            if (i < hi or tree.above(tree.node_of[i], node)) try working.add(i, values[slot]);
        }
        pivot += try working.owing(branches[0..branch_count], j - lo);
        pivot += try working.pull(columns, pivots, first, next, at, @intCast(j), &piece.products);
        if (!(pivot > 0) or !std.math.isFinite(pivot)) {
            piece.state = .no_pivot;
            return;
        }
        pivots[j - lo] = pivot;
        inverse[j] = @floatCast(1 / pivot);
        std.sort.pdq(u32, working.touched.items, {}, std.sort.asc(u32));
        const start: u32 = @intCast(columns.others.items.len);
        for (working.touched.items) |i| {
            const entry = dense[i] / pivot;
            if (@abs(entry) >= cut and entry != 0) try columns.add(gpa, i, entry);
        }
        columns.end();
        wait(first, next, at, columns.others.items, @intCast(j - lo), start, @intCast(columns.others.items.len));
    }
    if (node >= tree.parts) try invert(gpa, piece, lo, hi);
    // What is owed: the same sums for every row above, kept whole.
    var place: usize = hi - lo;
    var up = of.parent;
    if (up != none) try piece.owed_starts.append(gpa, 0);
    while (up != none) : (up = tree.nodes[up].parent) {
        for (tree.nodes[up].rows.from..tree.nodes[up].rows.to) |j| {
            working.start();
            var diagonal = try working.owing(branches[0..branch_count], place);
            diagonal += try working.pull(columns, pivots, first, next, at, @intCast(j), &piece.products);
            try piece.owed_diagonal.append(gpa, diagonal);
            for (working.touched.items) |i| {
                try piece.owed_rows.append(gpa, i);
                try piece.owed.append(gpa, dense[i]);
            }
            try piece.owed_starts.append(gpa, @intCast(piece.owed_rows.items.len));
            place += 1;
        }
    }
    piece.state = .made;
}

/// The inverse of the node's own unit triangle, a column at a time by the
/// columns of the triangle; an entry under `cut_inverse` is left out, the sums are made with it.
fn invert(gpa: Allocator, piece: *Piece, lo: u32, hi: u32) Allocator.Error!void {
    const m = hi - lo;
    const columns = &piece.columns;
    piece.inverse = try .init(gpa, m, columns.others.items.len);
    const x = try gpa.alloc(f64, m);
    defer gpa.free(x);
    for (0..m) |j| {
        @memset(x[j..], 0);
        x[j] = 1;
        for (j..m) |k| {
            if (x[k] == 0) continue;
            const from = columns.starts.items[k];
            const end = columns.starts.items[k + 1];
            for (columns.others.items[from..end], columns.values.items[from..end]) |row, value| {
                // The node's own rows come first.
                if (row >= hi) break;
                x[row - lo] -= x[k] * value;
            }
            piece.products += end - from;
        }
        for (x[j + 1 ..], j + 1..) |value, k| if (@abs(value) >= cut_inverse) try piece.inverse.add(gpa, @intCast(k), -value);
        piece.inverse.end();
    }
}

/// Puts column `k`, whose entries from `from` to `end` are still to be met, into the list of the next row it meets.
fn wait(first: []u32, next: []u32, at: []u32, others: []const u32, k: u32, from: u32, end: u32) void {
    if (from == end) return;
    const row = others[from];
    at[k] = from;
    next[k] = first[row];
    first[row] = k;
}
