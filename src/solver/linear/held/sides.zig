//! One worker's part of the two sweeps of a held factor: the columns of a
//! set of the tree's nodes in, slices of rows for the way down L and the way
//! up out. The rows of parts are swept level by level. In a node above the
//! parts nearly every row waits for the one before it, and a chain of rows
//! sixteen wide is one row wide; so such a node takes what it reads of
//! others first, all its rows at once, and then the thinned inverse of its
//! own triangle, all at once again (Alvarado and Schreiber's product form,
//! for the nodes where the chain is). Nodes of one height above the parts do
//! not read each other and go together.
//!
//! What a row sums and in which order depends on its node alone, never on
//! the set, so the crew's size moves no bit.
//! Cites: Alvarado and Schreiber, SIAM J. Sci. Comput. 14(2), 1993;
//! docs/DECISIONS.md HF7.
//!
//! Contents:
//! - `pub const Columns = struct`: what a node's factor left.
//! - `pub const Sides = struct`: the two sweeps of one set.
//!     - `pub fn whole(gpa: Allocator, n: u32, lower: *const Rows, upper: *const Rows) Allocator.Error!Sides`
//!     - `pub fn init(gpa: Allocator, n: u32, tree: *const Tree, set: *const Set, columns: []const Columns) Allocator.Error!Sides`
//!     - `pub fn deinit(sides: *Sides) void`
//!     - `pub fn rise(sides: *const Sides, w: []f32, aside: []f32) void`, `pub fn fall(sides: *const Sides, w: []f32, aside: []f32) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Set = @import("crew.zig").Set;
const slices = @import("slices.zig");
const Side = slices.Side;
const Direction = slices.Direction;
const Rows = @import("rows.zig").Rows;
const Tree = @import("tree.zig").Tree;

/// A node's columns of L below the diagonal, by step, and for a node above
/// the parts those of its own triangle's inverse, by place, with the sign turned.
pub const Columns = struct { own: *const Rows, inverse: *const Rows };

/// The two sweeps of one set, in an arena of their own.
pub const Sides = struct {
    arena: std.heap.ArenaAllocator,
    /// The rows of parts, by levels.
    down: Side,
    up: Side,
    /// The nodes above parts, by height, the lowest first.
    heights: []const Height,

    /// Both sweeps of a whole triangle pair, `lower` by rows and `upper` by
    /// rows, as one set. Caller owns the result and must `deinit` it.
    pub fn whole(gpa: Allocator, n: u32, lower: *const Rows, upper: *const Rows) Allocator.Error!Sides {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const rows = try gpa.alloc(u32, n);
        defer gpa.free(rows);
        for (rows, 0..) |*row, k| row.* = @intCast(k);
        const down: Side = try .init(arena.allocator(), gpa, n, rows, lower.starts.items, lower.others.items, lower.values.items, .down);
        const up: Side = try .init(arena.allocator(), gpa, n, rows, upper.starts.items, upper.others.items, upper.values.items, .up);
        return .{ .arena = arena, .down = down, .up = up, .heights = &.{} };
    }

    /// The sweeps of `set`, `columns` holding every node of it and under it.
    /// Caller owns the result and must `deinit` it.
    pub fn init(gpa: Allocator, n: u32, tree: *const Tree, set: *const Set, columns: []const Columns) Allocator.Error!Sides {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        var draft: Draft = try .init(gpa, arena.allocator(), n, tree, set, columns);
        defer draft.deinit();
        // Nodes ascend by height: the parts, then those over two, over four and on.
        var from: usize = 0;
        while (from < set.nodes.len and set.nodes[from] < tree.parts) from += 1;
        const parts = set.nodes[0..from];
        const down = try draft.reading(parts, .below);
        const up = try draft.read(parts, .below);
        var heights: std.ArrayList(Height) = .empty;
        while (from < set.nodes.len) {
            var end = from + 1;
            while (end < set.nodes.len and heightOf(tree, set.nodes[end]) == heightOf(tree, set.nodes[from])) end += 1;
            const nodes = set.nodes[from..end];
            try heights.append(arena.allocator(), .{
                .across_down = try draft.reading(nodes, .others),
                .within_down = try draft.reading(nodes, .inverse),
                .across_up = try draft.read(nodes, .others),
                .within_up = try draft.read(nodes, .inverse),
            });
            from = end;
        }
        // Last: the arena is copied into the result, so nothing may allocate after it.
        return .{ .arena = arena, .down = down, .up = up, .heights = heights.items };
    }

    /// Frees the sweeps.
    pub fn deinit(sides: *Sides) void {
        sides.arena.deinit();
        sides.* = undefined;
    }

    /// The way down L for the set's rows of `w`, in place. `aside` is scratch
    /// for as many entries as `w`; the set's own rows of it are written.
    pub fn rise(sides: *const Sides, w: []f32, aside: []f32) void {
        sides.down.sweep(w);
        for (sides.heights) |*height| {
            height.across_down.sweep(w);
            height.within_down.replace(w, aside);
        }
    }

    /// The way up, after `rise` and the pivots.
    pub fn fall(sides: *const Sides, w: []f32, aside: []f32) void {
        var k = sides.heights.len;
        while (k > 0) {
            k -= 1;
            sides.heights[k].across_up.sweep(w);
            sides.heights[k].within_up.replace(w, aside);
        }
        sides.up.sweep(w);
    }
};

/// The nodes of one height: what their rows read of others, and their inverses.
const Height = struct { across_down: Side, within_down: Side, across_up: Side, within_up: Side };

const no_row = std.math.maxInt(u32);

/// Which entries of a node's columns a side takes: all, those in rows of other nodes, or the inverse's.
const Taken = enum { below, others, inverse };

/// The sides of one set in the making.
const Draft = struct {
    gpa: Allocator,
    memory: Allocator,
    n: u32,
    tree: *const Tree,
    columns: []const Columns,
    words: []u32,
    /// The set's rows, node by node, and per row its place among them.
    rows: []u32,
    place: []u32,
    /// By place: where a row's entries of L begin, by ascending columns.
    starts: []u32,
    cursors: []u32,
    others: []u32,
    values: []f32,

    /// Turns the columns of the set's nodes and those under it to rows, the set's.
    fn init(gpa: Allocator, memory: Allocator, n: u32, tree: *const Tree, set: *const Set, columns: []const Columns) Allocator.Error!Draft {
        const m: usize = set.row_count;
        const words = try gpa.alloc(u32, n + 3 * m + 1);
        errdefer gpa.free(words);
        var draft: Draft = .{ .gpa = gpa, .memory = memory, .n = n, .tree = tree, .columns = columns, .words = words, .place = words[0..n], .rows = words[n..][0..m], .starts = words[n + m ..][0 .. m + 1], .cursors = words[n + 2 * m + 1 ..], .others = &.{}, .values = &.{} };
        @memset(draft.place, no_row);
        var at: u32 = 0;
        for (set.nodes) |node| for (tree.nodes[node].rows.from..tree.nodes[node].rows.to) |row| {
            draft.rows[at] = @intCast(row);
            draft.place[row] = at;
            at += 1;
        };
        @memset(draft.starts, 0);
        for (tree.nodes, columns) |node, list| {
            if (node.lo < set.lo or node.hi > set.hi) continue;
            for (list.own.others.items) |row| if (draft.place[row] != no_row) {
                draft.starts[draft.place[row] + 1] += 1;
            };
        }
        for (0..m) |k| draft.starts[k + 1] += draft.starts[k];
        @memcpy(draft.cursors, draft.starts[0..m]);
        draft.others = try gpa.alloc(u32, draft.starts[m]);
        errdefer gpa.free(draft.others);
        draft.values = try gpa.alloc(f32, draft.starts[m]);
        for (tree.nodes, columns) |node, list| {
            if (node.lo < set.lo or node.hi > set.hi) continue;
            for (node.rows.from..node.rows.to, 0..) |column, j| for (list.own.starts.items[j]..list.own.starts.items[j + 1]) |k| {
                const own = draft.place[list.own.others.items[k]];
                if (own == no_row) continue;
                draft.others[draft.cursors[own]] = @intCast(column);
                draft.values[draft.cursors[own]] = list.own.values.items[k];
                draft.cursors[own] += 1;
            };
        }
        return draft;
    }

    fn deinit(draft: *Draft) void {
        draft.gpa.free(draft.words);
        draft.gpa.free(draft.others);
        draft.gpa.free(draft.values);
        draft.* = undefined;
    }

    /// The way down for the rows of `nodes`, which follow each other in the set.
    fn reading(draft: *const Draft, nodes: []const u32, taken: Taken) Allocator.Error!Side {
        const rows = draft.rowsOf(nodes);
        const from = if (rows.len == 0) 0 else draft.place[rows[0]];
        if (taken == .below) return .init(draft.memory, draft.gpa, draft.n, rows, draft.starts[from..][0 .. rows.len + 1], draft.others, draft.values, .down);
        if (taken == .inverse) return draft.turned(nodes, rows);
        // A row's entries in its own node's columns come last.
        var lists: Rows = try .init(draft.gpa, rows.len, draft.starts[from + rows.len] - draft.starts[from]);
        defer lists.deinit(draft.gpa);
        for (rows, from..) |row, own| {
            const first = draft.tree.nodes[draft.tree.node_of[row]].rows.from;
            for (draft.others[draft.starts[own]..draft.starts[own + 1]], draft.values[draft.starts[own]..draft.starts[own + 1]]) |column, value| {
                if (column >= first) break;
                try lists.add(draft.gpa, column, value);
            }
            lists.end();
        }
        return draft.side(rows, &lists, .down);
    }

    /// The inverses of `nodes`, given by columns, by rows.
    fn turned(draft: *const Draft, nodes: []const u32, rows: []const u32) Allocator.Error!Side {
        const gpa = draft.gpa;
        var count: usize = 0;
        for (nodes) |node| count += draft.columns[node].inverse.others.items.len;
        var lists: Rows = try .init(gpa, rows.len, count);
        defer lists.deinit(gpa);
        for (nodes) |node| {
            const inverse = draft.columns[node].inverse;
            const span = draft.tree.nodes[node].rows;
            const m = span.to - span.from;
            const base = lists.others.items.len;
            lists.others.items.len += inverse.others.items.len;
            lists.values.items.len += inverse.others.items.len;
            const cursors = draft.cursors[0..m];
            @memset(cursors, 0);
            for (inverse.others.items) |row| cursors[row] += 1;
            var at: u32 = @intCast(base);
            for (cursors) |*cursor| {
                const own = cursor.*;
                cursor.* = at;
                at += own;
                lists.starts.appendAssumeCapacity(at);
            }
            for (0..m) |j| for (inverse.others.items[inverse.starts.items[j]..inverse.starts.items[j + 1]], inverse.values.items[inverse.starts.items[j]..inverse.starts.items[j + 1]]) |row, value| {
                lists.others.items[cursors[row]] = @intCast(span.from + j);
                lists.values.items[cursors[row]] = value;
                cursors[row] += 1;
            };
        }
        return draft.side(rows, &lists, .at_once);
    }

    /// The way up for the rows of `nodes`: their own columns as they are.
    fn read(draft: *const Draft, nodes: []const u32, taken: Taken) Allocator.Error!Side {
        const gpa = draft.gpa;
        const rows = draft.rowsOf(nodes);
        var count: usize = 0;
        for (nodes) |node| count += draft.listOf(node, taken).others.items.len;
        var lists: Rows = try .init(gpa, rows.len, count);
        defer lists.deinit(gpa);
        for (nodes) |node| {
            const span = draft.tree.nodes[node].rows;
            const from = draft.listOf(node, taken);
            for (0..span.to - span.from) |j| {
                for (from.others.items[from.starts.items[j]..from.starts.items[j + 1]], from.values.items[from.starts.items[j]..from.starts.items[j + 1]]) |other, value| {
                    const row = if (taken == .inverse) span.from + other else other;
                    if (taken == .others and row < span.to) continue;
                    try lists.add(gpa, row, value);
                }
                lists.end();
            }
        }
        return draft.side(rows, &lists, if (taken == .inverse) .at_once else .up);
    }

    fn side(draft: *const Draft, rows: []const u32, lists: *const Rows, direction: Direction) Allocator.Error!Side {
        return .init(draft.memory, draft.gpa, draft.n, rows, lists.starts.items, lists.others.items, lists.values.items, direction);
    }

    fn rowsOf(draft: *const Draft, nodes: []const u32) []const u32 {
        var count: usize = 0;
        var first: ?u32 = null;
        for (nodes) |node| {
            const span = draft.tree.nodes[node].rows;
            if (first == null and span.from < span.to) first = draft.place[span.from];
            count += span.to - span.from;
        }
        return draft.rows[first orelse 0 ..][0..count];
    }

    fn listOf(draft: *const Draft, node: u32, taken: Taken) *const Rows {
        return if (taken == .inverse) draft.columns[node].inverse else draft.columns[node].own;
    }
};

// ---- private ----

fn heightOf(tree: *const Tree, node: u32) u32 {
    return tree.nodes[node].hi - tree.nodes[node].lo;
}
