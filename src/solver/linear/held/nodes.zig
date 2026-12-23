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
const thinned = @import("thinned.zig");
const Crew = crews.Crew;
const Worker = crews.Worker;
const Shares = crews.Shares;
const Rows = thinned.Rows;
const Sides = thinned.Sides;
const Sweeps = thinned.Sweeps;
const Side = @import("slices.zig").Side;
const Structure = @import("structure.zig").Structure;
const Tree = @import("tree.zig").Tree;

/// The end of a list, or no step.
const none = std.math.maxInt(u32);

/// One node's columns, and what it owes the nodes above it: a column for
/// every row of theirs, the nearest node's first.
const Piece = struct {
    columns: Rows = .{},
    owed_starts: std.ArrayList(u32) = .empty,
    owed_rows: std.ArrayList(u32) = .empty,
    owed: std.ArrayList(f64) = .empty,
    owed_diagonal: std.ArrayList(f64) = .empty,
    products: u64 = 0,
    state: enum { none, made, no_pivot, out_of_memory } = .none,

    fn deinit(piece: *Piece, gpa: Allocator) void {
        piece.columns.deinit(gpa);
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
    sides: []Sides,
    inverse: []f32,
    crew: *Crew,
    last: Worker = undefined,

    fn work(making: *Making, index: u32, _: u32) void {
        var worker: Worker = .of(making.crew, index);
        worker.walk(making.shares, .up, making, visit);
        if (index == 0) making.last = worker;
    }

    fn visit(making: *Making, index: u32) void {
        const set = &making.shares.sets[index];
        for (set.nodes) |node| make(making.gpa, making.structure, making.values, making.cut, making.pieces, making.inverse, node) catch {
            making.pieces[node].state = .out_of_memory;
        };
        const last = &making.pieces[set.nodes[set.nodes.len - 1]];
        if (last.state != .made) return;
        sidesOf(making, set, &making.sides[index]) catch {
            last.state = .out_of_memory;
        };
    }
};

/// The working column: `dense` where `mark` bears its number.
const Column = struct {
    gpa: Allocator,
    mark: []u32,
    dense: []f64,
    touched: std.ArrayList(u32) = .empty,
    column: u32 = none,

    fn start(working: *Column, column: u32) void {
        working.column = column;
        working.touched.clearRetainingCapacity();
    }

    fn add(working: *Column, row: u32, value: f64) Allocator.Error!void {
        if (working.mark[row] != working.column) {
            working.mark[row] = working.column;
            working.dense[row] = 0;
            try working.touched.append(working.gpa, row);
        }
        working.dense[row] += value;
    }

    /// Adds what `branches` owe the column at `place` of theirs. Returns the diagonal's.
    fn owing(working: *Column, branches: []const *const Piece, place: usize) Allocator.Error!f64 {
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
    fn pull(working: *Column, columns: *const Rows, pivots: []const f64, first: []u32, next: []u32, at: []u32, j: u32, products: *u64) Allocator.Error!f64 {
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

/// The nodes of a set and under it, ascending.
const Under = struct {
    tree: *const Tree,
    set: *const crews.Set,
    last: u32,
    at: u32 = 0,

    fn next(under: *Under) ?u32 {
        while (under.at <= under.last) {
            const node = under.at;
            under.at += 1;
            const of = under.tree.nodes[node];
            if (of.lo >= under.set.lo and of.hi <= under.set.hi) return node;
        }
        return null;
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
    for (sides) |*own| own.* = .{ .arena = .init(gpa), .down = undefined, .up = undefined };
    errdefer for (sides) |*own| own.arena.deinit();
    const pieces = try gpa.alloc(Piece, structure.tree.nodes.len);
    defer gpa.free(pieces);
    @memset(pieces, .{});
    defer for (pieces) |*piece| piece.deinit(gpa);
    var making: Making = .{ .gpa = gpa, .structure = structure, .values = values, .cut = cut, .pieces = pieces, .shares = &shares, .sides = sides, .inverse = inverse, .crew = crew };
    if (crew.size == 1) making.work(0, 0) else pool.run(crew.size, &making, Making.work);
    crew.end(&making.last);
    var entries: usize = 0;
    var products: u64 = 0;
    var good = true;
    for (pieces) |*piece| {
        if (piece.state == .out_of_memory) return error.OutOfMemory;
        good = good and piece.state == .made;
        entries += 2 * piece.columns.others.items.len;
        products += piece.products;
    }
    if (!good) {
        for (sides) |*own| own.arena.deinit();
        arena.deinit();
        return null;
    }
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
    try make(gpa, structure, values, cut, &pieces, inverse, 0);
    if (pieces[0].state == .made) return pieces[0].columns;
    pieces[0].deinit(gpa);
    return null;
}

// ---- private ----

/// The columns of node `node` and what it owes, its branches being done;
/// not `made` where one of theirs is not, or a pivot is not positive.
fn make(gpa: Allocator, structure: *const Structure, values: []const f64, cut: f64, pieces: []Piece, inverse: []f32, node: u32) Allocator.Error!void {
    const tree = &structure.tree;
    const n: usize = structure.n;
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
    const words = try gpa.alloc(u32, 3 * n + (hi - lo));
    defer gpa.free(words);
    // Column `k` of L waits in the list of the row it meets next; `at[k]` is its place there.
    const first = words[0..n];
    const next = words[n..][0 .. hi - lo];
    const at = words[n + (hi - lo) ..][0..n];
    const mark = words[2 * n + (hi - lo) ..];
    @memset(first, none);
    @memset(mark, none);
    const reals = try gpa.alloc(f64, n + (hi - lo));
    defer gpa.free(reals);
    const dense = reals[0..n];
    const pivots = reals[n..];
    var working: Column = .{ .gpa = gpa, .mark = mark, .dense = dense };
    defer working.touched.deinit(gpa);
    for (lo..hi) |j| {
        working.start(@intCast(j));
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
    // What is owed: the same sums for every row above, kept whole.
    var place: usize = hi - lo;
    var up = of.parent;
    if (up != none) try piece.owed_starts.append(gpa, 0);
    while (up != none) : (up = tree.nodes[up].parent) {
        for (tree.nodes[up].rows.from..tree.nodes[up].rows.to) |j| {
            working.start(@intCast(j));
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

/// The two sweeps of `set`, every node of it and under it being made.
fn sidesOf(making: *const Making, set: *const crews.Set, sides: *Sides) Allocator.Error!void {
    const gpa = making.gpa;
    const tree = &making.structure.tree;
    const n: usize = making.structure.n;
    const m: usize = set.row_count;
    const words = try gpa.alloc(u32, n + 3 * m + 2);
    defer gpa.free(words);
    // A row's place in the set, `none` for a row that is not in it.
    const place = words[0..n];
    const rows = words[n..][0..m];
    const by_row = words[n + m ..][0 .. m + 1];
    const cursors = words[n + 2 * m + 1 ..];
    @memset(place, none);
    var upper: Rows = .{};
    defer upper.deinit(gpa);
    var count: usize = 0;
    for (set.nodes) |node| count += making.pieces[node].columns.others.items.len;
    upper = try .init(gpa, m, count);
    var at: u32 = 0;
    for (set.nodes) |node| {
        const columns = &making.pieces[node].columns;
        const base: u32 = @intCast(upper.others.items.len);
        upper.others.appendSliceAssumeCapacity(columns.others.items);
        upper.values.appendSliceAssumeCapacity(columns.values.items);
        for (tree.nodes[node].rows.from..tree.nodes[node].rows.to, columns.starts.items[1..]) |row, end| {
            place[row] = at;
            rows[at] = @intCast(row);
            at += 1;
            upper.starts.appendAssumeCapacity(base + end);
        }
    }
    assert(at == m);
    // By rows: every column of a node of the set or under it, in ascending order.
    @memset(by_row, 0);
    const last = set.nodes[set.nodes.len - 1];
    var under: Under = .{ .tree = tree, .set = set, .last = last };
    while (under.next()) |node| for (making.pieces[node].columns.others.items) |row| {
        if (place[row] != none) by_row[place[row] + 1] += 1;
    };
    for (0..m) |k| by_row[k + 1] += by_row[k];
    @memcpy(cursors[0..m], by_row[0..m]);
    const others = try gpa.alloc(u32, by_row[m]);
    defer gpa.free(others);
    const values = try gpa.alloc(f32, by_row[m]);
    defer gpa.free(values);
    under = .{ .tree = tree, .set = set, .last = last };
    while (under.next()) |node| {
        const columns = &making.pieces[node].columns;
        for (0..tree.nodes[node].rows.to - tree.nodes[node].rows.from) |j| for (columns.starts.items[j]..columns.starts.items[j + 1]) |k| {
            const own = place[columns.others.items[k]];
            if (own == none) continue;
            others[cursors[own]] = @intCast(tree.nodes[node].rows.from + j);
            values[cursors[own]] = columns.values.items[k];
            cursors[own] += 1;
        };
    }
    const memory = sides.arena.allocator();
    sides.down = try .init(memory, gpa, @intCast(n), rows, by_row, others, values, .down);
    sides.up = try .init(memory, gpa, @intCast(n), rows, upper.starts.items, upper.others.items, upper.values.items, .up);
}

/// Puts column `k`, whose entries from `from` to `end` are still to be met, into the list of the next row it meets.
fn wait(first: []u32, next: []u32, at: []u32, others: []const u32, k: u32, from: u32, end: u32) void {
    if (from == end) return;
    const row = others[from];
    at[k] = from;
    next[k] = first[row];
    first[row] = k;
}
