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
const Side = @import("slices.zig").Side;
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
    /// Entries both ways.
    entries: u32,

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
        return .{ .arena = arena, .down = down, .up = up, .heights = &.{}, .entries = @intCast(lower.others.items.len + upper.others.items.len) };
    }

    /// The sweeps of `set`, `columns` holding every node of it and under it.
    /// Caller owns the result and must `deinit` it.
    pub fn init(gpa: Allocator, n: u32, tree: *const Tree, set: *const Set, columns: []const Columns) Allocator.Error!Sides {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const words = try gpa.alloc(u32, 2 * @as(usize, n) + 1);
        defer gpa.free(words);
        var draft: Draft = .{ .gpa = gpa, .memory = arena.allocator(), .n = n, .tree = tree, .set = set, .columns = columns, .place = words[0..n], .cursors = words[n..] };
        @memset(draft.place, no_row);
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
        return .{ .arena = arena, .down = down, .up = up, .heights = heights.items, .entries = draft.entries };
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
    set: *const Set,
    columns: []const Columns,
    /// Per row: its place among the rows of the side in the making.
    place: []u32,
    cursors: []u32,
    entries: u32 = 0,

    /// The way down for the rows of `nodes`: the columns that hold an entry in them, ascending.
    fn reading(draft: *Draft, nodes: []const u32, taken: Taken) Allocator.Error!Side {
        const rows = try draft.rowsOf(nodes);
        defer draft.gpa.free(rows);
        defer for (rows) |row| {
            draft.place[row] = no_row;
        };
        const starts = try draft.gpa.alloc(u32, rows.len + 1);
        defer draft.gpa.free(starts);
        @memset(starts, 0);
        draft.visit(nodes, taken, starts, struct {
            fn count(all: []u32, own: u32, _: u32, _: f32) void {
                all[own + 1] += 1;
            }
        }.count);
        for (0..rows.len) |k| starts[k + 1] += starts[k];
        const others = try draft.gpa.alloc(u32, starts[rows.len]);
        defer draft.gpa.free(others);
        const values = try draft.gpa.alloc(f32, starts[rows.len]);
        defer draft.gpa.free(values);
        @memcpy(draft.cursors[0..rows.len], starts[0..rows.len]);
        const Lists = struct {
            cursors: []u32,
            others: []u32,
            values: []f32,

            fn put(lists: @This(), own: u32, column: u32, value: f32) void {
                lists.others[lists.cursors[own]] = column;
                lists.values[lists.cursors[own]] = value;
                lists.cursors[own] += 1;
            }
        };
        draft.visit(nodes, taken, Lists{ .cursors = draft.cursors, .others = others, .values = values }, Lists.put);
        return draft.side(rows, starts, others, values, taken, .down);
    }

    /// The way up for the rows of `nodes`: their own columns as they are.
    fn read(draft: *Draft, nodes: []const u32, taken: Taken) Allocator.Error!Side {
        const gpa = draft.gpa;
        const rows = try draft.rowsOf(nodes);
        defer gpa.free(rows);
        defer for (rows) |row| {
            draft.place[row] = no_row;
        };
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
        return draft.side(rows, lists.starts.items, lists.others.items, lists.values.items, taken, .up);
    }

    fn side(draft: *Draft, rows: []const u32, starts: []const u32, others: []const u32, values: []const f32, taken: Taken, direction: @import("slices.zig").Direction) Allocator.Error!Side {
        draft.entries += @intCast(others.len);
        return .init(draft.memory, draft.gpa, draft.n, rows, starts, others, values, if (taken == .inverse) .at_once else direction);
    }

    /// The rows of `nodes`, ascending, each with its place noted. Caller frees them.
    fn rowsOf(draft: *Draft, nodes: []const u32) Allocator.Error![]u32 {
        var count: usize = 0;
        for (nodes) |node| count += draft.tree.nodes[node].rows.to - draft.tree.nodes[node].rows.from;
        const rows = try draft.gpa.alloc(u32, count);
        var at: u32 = 0;
        for (nodes) |node| for (draft.tree.nodes[node].rows.from..draft.tree.nodes[node].rows.to) |row| {
            rows[at] = @intCast(row);
            draft.place[row] = at;
            at += 1;
        };
        return rows;
    }

    fn listOf(draft: *const Draft, node: u32, taken: Taken) *const Rows {
        return if (taken == .inverse) draft.columns[node].inverse else draft.columns[node].own;
    }

    /// Calls `each(context, place, column, value)` for every entry the way
    /// down takes in the rows that have a place, by ascending columns.
    fn visit(draft: *const Draft, nodes: []const u32, taken: Taken, context: anytype, comptime each: anytype) void {
        if (nodes.len == 0) return;
        const last = nodes[nodes.len - 1];
        for (0..last + 1) |index| {
            const node: u32 = @intCast(index);
            const of = draft.tree.nodes[node];
            if (of.lo < draft.set.lo or of.hi > draft.set.hi) continue;
            const own = draft.place[@min(of.rows.from, draft.n - 1)] != no_row and of.rows.from < of.rows.to;
            // Only a node of these reads its own columns, and only it its inverse.
            if (taken == .others and own or taken == .inverse and !own) continue;
            const list = draft.listOf(node, taken);
            for (of.rows.from..of.rows.to, 0..) |column, j| {
                for (list.others.items[list.starts.items[j]..list.starts.items[j + 1]], list.values.items[list.starts.items[j]..list.starts.items[j + 1]]) |other, value| {
                    const row = if (taken == .inverse) of.rows.from + other else other;
                    const place = draft.place[row];
                    if (place != no_row) each(context, place, @intCast(column), value);
                }
            }
        }
    }
};

// ---- private ----

fn heightOf(tree: *const Tree, node: u32) u32 {
    return tree.nodes[node].hi - tree.nodes[node].lo;
}
