//! The thinned `L D L'` of a symmetric matrix of branches, made node by node
//! of the structure's tree: the matrix's values in, the sweeps out. No entry
//! off the matrix's diagonal is above zero and no row's sum below it, so the factor exists
//! whatever is left out (Meijerink and van der Vorst, 1977). Left-looking: a
//! column takes the updates of the earlier ones that meet its row, of its
//! own node and of those under it, in f64 in a working column of its own. An
//! entry that would join two branches is left out, as small ones are. A worker does
//! its own nodes and waits for the branches of the ones above, so the factor
//! does not depend on how many workers there are.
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
/// The least that is carried on to the later rows of its column.
const cut_carried = 1e-4;

/// One node's columns, and which of them and of those under it the nodes above still need.
const Piece = struct {
    columns: Rows = .{},
    /// The thinned inverse of a node's own triangle, by columns of places in it, its sign turned; of a part none.
    inverse: Rows = .{},
    /// The columns of the node and under it that still meet a row above it, in the order they came to.
    waiting: std.ArrayList(u32) = .empty,
    products: u64 = 0,
    state: enum { none, made, no_pivot, out_of_memory } = .none,

    fn deinit(piece: *Piece, gpa: Allocator) void {
        piece.columns.deinit(gpa);
        piece.inverse.deinit(gpa);
        piece.waiting.deinit(gpa);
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
    queue: *const Queue,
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
            const made = if (working.scratch) |scratch| make(making.gpa, scratch, making.queue, making.structure, making.values, making.cut, making.pieces, making.inverse, node) else error.OutOfMemory;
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

/// Every column's place in the updates to come. A column waits in the list
/// of the row it meets next while that row's node is in the making, else in its
/// node's `waiting`; only the worker of that node touches it.
const Queue = struct {
    words: []u32,
    first: []u32,
    next: []u32,
    at: []u32,
    pivots: []f64,

    fn init(gpa: Allocator, n: usize) Allocator.Error!Queue {
        const words = try gpa.alloc(u32, 3 * n);
        errdefer gpa.free(words);
        @memset(words[0..n], none);
        return .{ .words = words, .first = words[0..n], .next = words[n..][0..n], .at = words[2 * n ..], .pivots = try gpa.alloc(f64, n) };
    }

    fn deinit(queue: *Queue, gpa: Allocator) void {
        gpa.free(queue.words);
        gpa.free(queue.pivots);
        queue.* = undefined;
    }
};

/// The working column of one worker: `dense` where `mark` bears its row.
const Scratch = struct {
    gpa: Allocator,
    mark: []u32,
    dense: []f64,
    touched: std.ArrayList(u32) = .empty,

    fn init(gpa: Allocator, n: usize) Allocator.Error!Scratch {
        const mark = try gpa.alloc(u32, n);
        errdefer gpa.free(mark);
        @memset(mark, none);
        return .{ .gpa = gpa, .mark = mark, .dense = try gpa.alloc(f64, n) };
    }

    fn deinit(working: *Scratch) void {
        working.touched.deinit(working.gpa);
        working.gpa.free(working.mark);
        working.gpa.free(working.dense);
        working.* = undefined;
    }

    /// Adds `value` at row `row` of column `column`.
    fn add(working: *Scratch, column: u32, row: u32, value: f64) Allocator.Error!void {
        if (working.mark[row] != column) {
            working.mark[row] = column;
            working.dense[row] = 0;
            try working.touched.append(working.gpa, row);
        }
        working.dense[row] += value;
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
    var queue: Queue = try .init(gpa, n);
    defer queue.deinit(gpa);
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
    var making: Making = .{ .gpa = gpa, .structure = structure, .values = values, .cut = cut, .pieces = pieces, .queue = &queue, .shares = &shares, .columns = columns, .sides = sides, .laid = laid, .inverse = inverse, .crew = crew };
    if (crew.size == 1) making.work(0, 0) else pool.run(crew.size, &making, Making.work);
    crew.end(&making.last);
    var entries: usize = 0;
    var products: u64 = 0;
    var good = true;
    for (pieces) |*piece| {
        if (piece.state == .out_of_memory) return error.OutOfMemory;
        good = good and piece.state == .made;
        products += piece.products;
        entries += 2 * piece.columns.others.items.len;
    }
    if (!good) {
        for (sides, laid) |*own, there| if (there) own.deinit();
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
    var scratch: Scratch = try .init(gpa, structure.n);
    defer scratch.deinit();
    var queue: Queue = try .init(gpa, structure.n);
    defer queue.deinit(gpa);
    try make(gpa, &scratch, &queue, structure, values, cut, &pieces, inverse, 0);
    if (pieces[0].state == .made) return pieces[0].columns;
    pieces[0].deinit(gpa);
    return null;
}

// ---- private ----

/// The columns of node `node`, its branches being done; not `made` where
/// one of theirs is not, or a pivot is not positive.
fn make(gpa: Allocator, scratch: *Scratch, queue: *const Queue, structure: *const Structure, values: []const f64, cut: f64, pieces: []Piece, inverse: []f32, node: u32) Allocator.Error!void {
    const tree = &structure.tree;
    const of = tree.nodes[node];
    const lo = of.rows.from;
    const hi = of.rows.to;
    const piece = &pieces[node];
    if (of.children) |children| for (children) |child| {
        if (pieces[child].state != .made) return;
        for (pieces[child].waiting.items) |k| try wait(gpa, queue, tree, pieces, node, k, queue.at[k]);
    };
    piece.columns = try .init(gpa, hi - lo, 2 * @as(usize, structure.lower_starts[hi] - structure.lower_starts[lo]));
    const columns = &piece.columns;
    for (lo..hi) |step| {
        const j: u32 = @intCast(step);
        scratch.touched.clearRetainingCapacity();
        var pivot = values[structure.diagonal[j]];
        for (structure.lower_rows[structure.lower_starts[j]..structure.lower_starts[j + 1]], structure.lower_slots[structure.lower_starts[j]..structure.lower_starts[j + 1]]) |i, slot| {
            if (i < hi or tree.above(tree.node_of[i], node)) try scratch.add(j, i, values[slot]);
        }
        var k = queue.first[j];
        while (k != none) {
            const after = queue.next[k];
            const from = queue.at[k];
            const list = &pieces[tree.node_of[k]].columns;
            const end = list.starts.items[k - tree.nodes[tree.node_of[k]].rows.from + 1];
            const scaled = @as(f64, list.values.items[from]) * queue.pivots[k];
            pivot -= scaled * list.values.items[from];
            for (list.others.items[from + 1 .. end], list.values.items[from + 1 .. end]) |i, value| try scratch.add(j, i, -scaled * value);
            piece.products += end - from;
            try wait(gpa, queue, tree, pieces, node, k, from + 1);
            k = after;
        }
        if (!(pivot > 0) or !std.math.isFinite(pivot)) {
            piece.state = .no_pivot;
            return;
        }
        queue.pivots[j] = pivot;
        inverse[j] = @floatCast(1 / pivot);
        // Few of the rows touched stay, so they are chosen before they are sorted.
        var kept: usize = 0;
        for (scratch.touched.items) |i| {
            const size = @abs(scratch.dense[i]);
            if (size < cut * pivot or size == 0) continue;
            scratch.touched.items[kept] = i;
            kept += 1;
        }
        std.sort.pdq(u32, scratch.touched.items[0..kept], {}, std.sort.asc(u32));
        const start: u32 = @intCast(columns.others.items.len);
        for (scratch.touched.items[0..kept]) |i| try columns.add(gpa, i, scratch.dense[i] / pivot);
        columns.end();
        try wait(gpa, queue, tree, pieces, node, j, start);
    }
    if (node >= tree.parts) try invert(gpa, piece, lo, hi);
    piece.state = .made;
}

/// The inverse of the node's own unit triangle, a column at a time by the
/// columns of the triangle. An entry under `cut_inverse` is left out, one
/// under `cut_carried` not carried on to later rows either: most of a
/// column is nearly nothing, and carrying it on was most of the making.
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
            if (@abs(x[k]) < cut_carried) continue;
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

/// Column `k`, whose entries from `from` on are still to be met, waits for
/// the next row it meets: in that row's list where it is one of `node`'s, else with the node.
fn wait(gpa: Allocator, queue: *const Queue, tree: *const Tree, pieces: []Piece, node: u32, k: u32, from: u32) Allocator.Error!void {
    const own = tree.node_of[k];
    const list = &pieces[own].columns;
    if (from == list.starts.items[k - tree.nodes[own].rows.from + 1]) return;
    queue.at[k] = from;
    const row = list.others.items[from];
    if (row >= tree.nodes[node].rows.to) return pieces[node].waiting.append(gpa, k);
    queue.next[k] = queue.first[row];
    queue.first[row] = k;
}
