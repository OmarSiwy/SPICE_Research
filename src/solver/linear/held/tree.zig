//! The unknowns of one topology cut into parts that never meet in the held
//! factor, and above every two of them the few that both lead to, up to one
//! top: a thinned factor's pattern in, a tree of row ranges and an
//! elimination order that keeps every node of it together out. A worker owns
//! whole parts and, of every node above them, a share of the rows; in the
//! sweeps and the factor a node is one worker's and waits for its two
//! branches alone.
//!
//! The tree is made once, from the circuit, and never from the number of
//! workers: every sum of the iteration is made part by part in one order, so
//! its bits are the same on one worker and on many. A later factor (another
//! length of step) may join two branches; such an entry is left out of it,
//! as small ones are.
//! Cites: `research/testbed/engine/parts.hpp` (the tree, whole lines, the
//! shares); Pothen and Sun, "A mapping algorithm for parallel sparse
//! Cholesky factorization", SIAM J. Sci. Comput. 14(5), 1993; docs/DECISIONS.md HF6.
//!
//! Contents:
//! - `pub const line`: every node but the top begins and ends at a multiple of it.
//! - `pub const Span = struct`: a range of rows.
//! - `pub const Read = struct`: the matrix by rows.
//! - `pub const Node = struct`: one node.
//! - `pub const Tree = struct`: the parts, the nodes above them, and who owns which rows.
//!     - `pub fn single(arena: Allocator, n: u32) Allocator.Error!Tree`
//!     - `pub fn cut(arena: Allocator, gpa: Allocator, starts: []const u32, rows: []const u32, extra: []const f64, read: Read, parts: u32, order: []u32) Allocator.Error!Tree`
//!     - `pub fn bare(arena: Allocator, parts: u32) Allocator.Error!Tree`
//!     - `pub fn above(tree: *const Tree, a: u32, b: u32) bool`
//!     - `pub fn spansOf(tree: *const Tree, part: u32) []const Span`
//! - `pub fn partsOf(n: u32) u32`: how many parts a matrix of `n` unknowns gets.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const etree = @import("../sparse_lu/etree.zig");
const Heap = @import("heap.zig").Heap;
const none = etree.none;

/// Every node but the top begins and ends at a multiple of this: a slice's
/// rows, and a cache line of `f32`, belong to one node.
pub const line = 16;

/// Rows `from .. to`.
pub const Span = struct { from: u32, to: u32 };

/// The matrix by rows, as far as it says who reads whom: row `i` reads the
/// unknowns `columns[starts[i] .. starts[i + 1]]`.
pub const Read = struct { starts: []const u32, columns: []const u32 };

/// One node: its rows, the parts under it, and its neighbours in the tree.
pub const Node = struct {
    rows: Span = .{ .from = 0, .to = 0 },
    /// The parts `lo .. hi` lie under it; a part has itself.
    lo: u32,
    hi: u32,
    parent: u32 = none,
    children: ?[2]u32 = null,
};

/// The parts, `nodes[0 .. parts]`, then the nodes above them, each after
/// its branches; the top is the last. Rows follow the nodes.
pub const Tree = struct {
    parts: u32,
    nodes: []const Node,
    /// Per row: its node.
    node_of: []const u32,
    /// Part `p`'s rows, in `span_starts[p] .. span_starts[p + 1]`: its own, then its share of each node above.
    spans: []const Span,
    span_starts: []const u32,

    /// The tree of one part. Lives in `arena`.
    pub fn single(arena: Allocator, n: u32) Allocator.Error!Tree {
        const nodes = try arena.alloc(Node, 1);
        nodes[0] = .{ .rows = .{ .from = 0, .to = n }, .lo = 0, .hi = 1 };
        const node_of = try arena.alloc(u32, n);
        @memset(node_of, 0);
        return finish(arena, 1, nodes, node_of);
    }

    /// Cuts the unknowns of a factor whose column `j` holds the rows
    /// `rows[starts[j] .. starts[j + 1]]`, all after `j`, into `parts` parts,
    /// `extra[j]` being the work of a row outside the sweeps in entries and
    /// `read` the matrix. The rows of a part that others read come as late in
    /// it as they may, the ones read from farthest last: they then lie side by side,
    /// and a worker on another core fetches few lines.
    /// Writes into `order` the old place of each new one. The result lives
    /// in `arena`, scratch in `gpa`. Asserts a power of two of parts.
    pub fn cut(arena: Allocator, gpa: Allocator, starts: []const u32, rows: []const u32, extra: []const f64, read: Read, parts: u32, order: []u32) Allocator.Error!Tree {
        const n = starts.len - 1;
        assert(extra.len == n and order.len == n and read.starts.len == n + 1);
        assert(n < 1 << row_bits);
        const nodes = try nodesOver(arena, parts);
        var forest: Forest = try .init(gpa, starts, rows, extra);
        defer forest.deinit(gpa);
        const node_of_old = try gpa.alloc(u32, n);
        defer gpa.free(node_of_old);
        @memset(node_of_old, 0);
        const roots = try forest.roots(gpa);
        defer gpa.free(roots);
        try split(gpa, &forest, nodes, @intCast(nodes.len - 1), roots, node_of_old);

        // Whole lines: the last rows of a node lead to the nodes above it alone, so they may join the next.
        const counts = try gpa.alloc(u32, nodes.len);
        defer gpa.free(counts);
        @memset(counts, 0);
        for (node_of_old) |node| counts[node] += 1;
        for (0..nodes.len - 1) |node| {
            var over = counts[node] % line;
            counts[node] -= over;
            counts[nodes[node].parent] += over;
            var row = n;
            while (over > 0) {
                row -= 1;
                if (node_of_old[row] != node) continue;
                node_of_old[row] = nodes[node].parent;
                over -= 1;
            }
        }
        var from: u32 = 0;
        for (nodes, counts) |*node, *count| {
            node.rows = .{ .from = from, .to = from + count.* };
            from += count.*;
            count.* = node.rows.from;
        }
        const node_of = try arena.alloc(u32, n);
        for (nodes, 0..) |node, index| @memset(node_of[node.rows.from..node.rows.to], @intCast(index));
        try arrange(gpa, &forest, nodes, node_of_old, starts, rows, read, counts, order);
        return finish(arena, parts, nodes, node_of);
    }

    /// The tree over `parts` parts without a row in it: who waits for whom.
    /// Lives in `arena`. Asserts a power of two.
    pub fn bare(arena: Allocator, parts: u32) Allocator.Error!Tree {
        return finish(arena, parts, try nodesOver(arena, parts), &.{});
    }

    /// Whether node `a` is `b` or lies over it.
    pub fn above(tree: *const Tree, a: u32, b: u32) bool {
        return tree.nodes[a].lo <= tree.nodes[b].lo and tree.nodes[a].hi >= tree.nodes[b].hi;
    }

    /// The rows part `part` owns outside the sweeps.
    pub fn spansOf(tree: *const Tree, part: u32) []const Span {
        return tree.spans[tree.span_starts[part]..tree.span_starts[part + 1]];
    }

    // ---- private ----

    fn nodesOver(arena: Allocator, parts: u32) Allocator.Error![]Node {
        assert(std.math.isPowerOfTwo(parts));
        const nodes = try arena.alloc(Node, 2 * parts - 1);
        for (nodes[0..parts], 0..) |*node, part| node.* = .{ .lo = @intCast(part), .hi = @intCast(part + 1) };
        var below: u32 = 0;
        var width = parts;
        var at = parts;
        while (width > 1) : (width /= 2) {
            for (0..width / 2) |pair| {
                const children: [2]u32 = .{ @intCast(below + 2 * pair), @intCast(below + 2 * pair + 1) };
                nodes[at] = .{ .lo = nodes[children[0]].lo, .hi = nodes[children[1]].hi, .children = children };
                for (children) |child| nodes[child].parent = at;
                at += 1;
            }
            below += width;
        }
        return nodes;
    }

    fn finish(arena: Allocator, parts: u32, nodes: []const Node, node_of: []const u32) Allocator.Error!Tree {
        const starts = try arena.alloc(u32, parts + 1);
        var spans: std.ArrayList(Span) = .empty;
        starts[0] = 0;
        for (0..parts) |part| {
            var node: u32 = @intCast(part);
            while (node != none) : (node = nodes[node].parent) {
                const of = nodes[node];
                const share: Span = .{ .from = shareOf(of, @intCast(part - of.lo)), .to = shareOf(of, @intCast(part - of.lo + 1)) };
                if (share.from < share.to) try spans.append(arena, share);
            }
            starts[part + 1] = @intCast(spans.items.len);
        }
        return .{ .parts = parts, .nodes = nodes, .node_of = node_of, .spans = spans.items, .span_starts = starts };
    }

    /// Where the share of the `k`th part under `node` begins, at a whole
    /// line. A small node is shared by some of its parts, evenly spread.
    fn shareOf(node: Node, k: u32) u32 {
        const parts = node.hi - node.lo;
        if (k == parts) return node.rows.to;
        const size: u64 = node.rows.to - node.rows.from;
        const shares = std.math.clamp(size / share_rows, 1, parts);
        return node.rows.from + @as(u32, @intCast(size * (k * shares / parts) / shares)) / line * line;
    }
};

const part_unknowns = 200;

const parts_max = 16;
/// Of a key in `arrange`, the bits that hold the row; the height goes above them.
const row_bits = 28;

/// The least rows of a node above the parts that are worth a part's own loop.
const share_rows = 64;

/// Subtrees lighter than this share of a part are packed as dust while a cut is looked for.
const dust_share = 1.0 / 16.0;

/// How even two halves are tried: the most the heavier may have of both, each a longer way down than the one before.
const evenness = [_]f64{ 0.75, 0.6, 0.52 };

/// The elimination tree of the thinned pattern, with the work under each step.
const Forest = struct {
    parent: []u32,
    /// The children of step `j`: `first[j]`, then `next`.
    first: []u32,
    next: []u32,
    work: []f64,
    under: []f64,

    fn init(gpa: Allocator, starts: []const u32, rows: []const u32, extra: []const f64) Allocator.Error!Forest {
        const n = extra.len;
        const words = try gpa.alloc(u32, 3 * n);
        errdefer gpa.free(words);
        const reals = try gpa.alloc(f64, 2 * n);
        errdefer gpa.free(reals);
        const forest: Forest = .{ .parent = words[0..n], .first = words[n..][0..n], .next = words[2 * n ..], .work = reals[0..n], .under = reals[n..] };
        const same = try gpa.alloc(u32, n);
        defer gpa.free(same);
        for (same, 0..) |*step, at| step.* = @intCast(at);
        try etree.parents(gpa, starts, rows, same, forest.parent);
        @memset(forest.first, none);
        for (forest.work, forest.under, extra, 0..) |*work, *under, more, j| {
            work.* = more + 2 * @as(f64, @floatFromInt(starts[j + 1] - starts[j]));
            under.* = work.*;
        }
        // Down, so that children are listed in ascending order; a parent is a later step, so sums go up.
        var j = n;
        while (j > 0) {
            j -= 1;
            const up = forest.parent[j];
            if (up == none) continue;
            forest.next[j] = forest.first[up];
            forest.first[up] = @intCast(j);
        }
        for (forest.parent, 0..) |up, step| if (up != none) {
            forest.under[up] += forest.under[step];
        };
        return forest;
    }

    fn deinit(forest: *Forest, gpa: Allocator) void {
        gpa.free(forest.parent.ptr[0 .. 3 * forest.parent.len]);
        gpa.free(forest.work.ptr[0 .. 2 * forest.work.len]);
        forest.* = undefined;
    }

    /// Heaviest first, as every list of subtrees here.
    fn roots(forest: *const Forest, gpa: Allocator) Allocator.Error![]u32 {
        var list: std.ArrayList(u32) = .empty;
        errdefer list.deinit(gpa);
        for (forest.parent, 0..) |up, step| if (up == none) try list.append(gpa, @intCast(step));
        std.sort.pdq(u32, list.items, forest, Forest.heavier);
        return list.toOwnedSlice(gpa);
    }

    /// Heavier subtrees first, the earlier step of two alike.
    fn heavier(forest: *const Forest, a: u32, b: u32) bool {
        return if (forest.under[a] == forest.under[b]) a < b else forest.under[a] > forest.under[b];
    }
};

/// The steps taken off a set of subtrees, and what is left of it, packed in two.
const Halves = struct {
    top: std.ArrayList(u32) = .empty,
    half: [2]std.ArrayList(u32) = @splat(.empty),

    fn deinit(halves: *Halves, gpa: Allocator) void {
        halves.top.deinit(gpa);
        for (&halves.half) |*list| list.deinit(gpa);
        halves.* = undefined;
    }
};

/// A step's place among subtrees listed heaviest first.
const Place = struct {
    forest: *const Forest,
    step: u32,

    fn order(place: Place, other: u32) std.math.Order {
        return if (place.forest.heavier(place.step, other)) .lt else .gt;
    }
};

/// The parts of a matrix of `n` unknowns: one for `part_unknowns`, a power of two, at most `parts_max`.
pub fn partsOf(n: u32) u32 {
    return std.math.floorPowerOfTwo(u32, std.math.clamp(n / part_unknowns, 1, parts_max));
}

// ---- private ----

/// Writes the rows into `order` node by node from `cursors` on, a row after
/// all that the thinned factor eliminates before it, and among those that are
/// ready the one first that is read from the least far.
fn arrange(gpa: Allocator, forest: *const Forest, nodes: []const Node, node_of: []const u32, starts: []const u32, rows: []const u32, read: Read, cursors: []u32, order: []u32) Allocator.Error!void {
    const n = node_of.len;
    const words = try gpa.alloc(u32, 2 * n);
    defer gpa.free(words);
    // How far away the farthest reader of a row is: 0 for its own node, else the height of the node over both.
    const far = words[0..n];
    @memset(far, 0);
    for (0..n) |row| for (read.columns[read.starts[row]..read.starts[row + 1]]) |column| {
        far[column] = @max(far[column], heightOver(nodes, node_of[row], node_of[column]));
    };
    for (0..n) |column| for (rows[starts[column]..starts[column + 1]]) |row| {
        far[column] = @max(far[column], heightOver(nodes, node_of[row], node_of[column]));
    };
    const pending = words[n..];
    @memset(pending, 0);
    for (forest.parent, 0..) |up, row| if (up != none and node_of[up] == node_of[row]) {
        pending[up] += 1;
    };
    var ready: Heap = .{};
    defer ready.items.deinit(gpa);
    // A node's first ready rows are found by one pass over all of them.
    const first = try gpa.alloc(u32, nodes.len + 1);
    defer gpa.free(first);
    @memset(first, 0);
    for (node_of, pending) |node, waits| first[node + 1] += @intFromBool(waits == 0);
    for (0..nodes.len) |node| first[node + 1] += first[node];
    const begin = try gpa.alloc(u32, first[nodes.len]);
    defer gpa.free(begin);
    const places = try gpa.dupe(u32, first[0..nodes.len]);
    defer gpa.free(places);
    for (node_of, pending, 0..) |node, waits, row| if (waits == 0) {
        begin[places[node]] = @intCast(row);
        places[node] += 1;
    };
    for (0..nodes.len) |node| {
        for (begin[first[node]..first[node + 1]]) |row| try ready.push(gpa, far[row] << row_bits | row);
        while (ready.pop()) |key| {
            const row = key & (1 << row_bits) - 1;
            order[cursors[node]] = row;
            cursors[node] += 1;
            const up = forest.parent[row];
            if (up == none or node_of[up] != node) continue;
            pending[up] -= 1;
            if (pending[up] == 0) try ready.push(gpa, far[up] << row_bits | up);
        }
        assert(cursors[node] == nodes[node].rows.to);
    }
}

/// The height of the lowest node over both `a` and `b`, 0 where they are one.
fn heightOver(nodes: []const Node, a: u32, b: u32) u32 {
    if (a == b) return 0;
    var up = a;
    while (nodes[up].lo > nodes[b].lo or nodes[up].hi < nodes[b].hi) up = nodes[up].parent;
    return 1 + std.math.log2_int(u32, nodes[up].hi - nodes[up].lo);
}

/// Puts the subtrees `roots` under node `node`, cut in the way whose longest path is the shortest.
fn split(gpa: Allocator, forest: *const Forest, nodes: []const Node, node: u32, roots: []const u32, node_of: []u32) Allocator.Error!void {
    const children = nodes[node].children orelse {
        for (roots) |root| mark(forest, root, node, node_of);
        return;
    };
    const parts = nodes[node].hi - nodes[node].lo;
    var best: Halves = .{};
    defer best.deinit(gpa);
    _ = try longestPath(gpa, forest, roots, parts, &best);
    for (best.top.items) |step| node_of[step] = node;
    for (children, &best.half) |child, *list| try split(gpa, forest, nodes, child, list.items, node_of);
}

/// The work on the longest path through `roots` cut into `parts` parts, each
/// node one worker's: of the ways tried at every node of the tree the best,
/// written to `best`. The roots of the heaviest subtrees come off one after
/// another; tried are the first places where the heavier of two packed halves has no
/// more than each of `evenness` of what is left.
fn longestPath(gpa: Allocator, forest: *const Forest, roots: []const u32, parts: u32, best: ?*Halves) Allocator.Error!f64 {
    var whole: f64 = 0;
    for (roots) |root| whole += forest.under[root];
    if (parts == 1 or roots.len == 0) return whole;
    const least_heavy = whole * dust_share / @as(f64, @floatFromInt(parts));
    // The subtrees that count, heaviest first; the rest, as dust, fill the lighter half up.
    var heavy: std.ArrayList(u32) = .empty;
    defer heavy.deinit(gpa);
    var dust: std.ArrayList(u32) = .empty;
    defer dust.deinit(gpa);
    for (roots) |root| try (if (forest.under[root] > least_heavy) &heavy else &dust).append(gpa, root);
    var taken: std.ArrayList(u32) = .empty;
    defer taken.deinit(gpa);
    var top: f64 = 0;
    var least = std.math.inf(f64);
    for (evenness) |share| {
        const before = taken.items.len;
        while (heavy.items.len > 0) {
            var load: [2]f64 = @splat(0);
            for (heavy.items) |root| load[@intFromBool(load[1] < load[0])] += forest.under[root];
            if (@max(load[0], load[1]) <= share * (whole - top)) break;
            const root = heavy.orderedRemove(0);
            try taken.append(gpa, root);
            top += forest.work[root];
            var child = forest.first[root];
            while (child != none) : (child = forest.next[child]) {
                if (forest.under[child] <= least_heavy) {
                    try dust.append(gpa, child);
                    continue;
                }
                const place = std.sort.upperBound(u32, heavy.items, Place{ .forest = forest, .step = child }, Place.order);
                try heavy.insert(gpa, place, child);
            }
        }
        if (top + (whole - top) / @as(f64, @floatFromInt(parts)) >= least) break;
        if (taken.items.len == before and least < std.math.inf(f64)) continue;
        std.sort.pdq(u32, dust.items, forest, Forest.heavier);
        var tried = try halvesOf(gpa, forest, taken.items, .{ heavy.items, dust.items });
        var further: f64 = 0;
        errdefer tried.deinit(gpa);
        for (&tried.half) |*list| further = @max(further, try longestPath(gpa, forest, list.items, parts / 2, null));
        if (top + further < least) {
            least = top + further;
            if (best) |kept| std.mem.swap(Halves, kept, &tried);
        }
        tried.deinit(gpa);
    }
    return least;
}

/// The steps `taken`, and the subtrees `left` without them, the first list's before the second's, packed in two.
fn halvesOf(gpa: Allocator, forest: *const Forest, taken: []const u32, left: [2][]const u32) Allocator.Error!Halves {
    var made: Halves = .{};
    errdefer made.deinit(gpa);
    try made.top.appendSlice(gpa, taken);
    var load: [2]f64 = @splat(0);
    for (left) |roots| for (roots) |root| {
        const side = @intFromBool(load[1] < load[0]);
        load[side] += forest.under[root];
        try made.half[side].append(gpa, root);
    };
    return made;
}

/// Gives every step of the subtree of `root` to `node`, without recursion: down to a first child, else on to the next.
fn mark(forest: *const Forest, root: u32, node: u32, node_of: []u32) void {
    var step = root;
    while (true) {
        node_of[step] = node;
        if (forest.first[step] != none) {
            step = forest.first[step];
            continue;
        }
        while (step != root and forest.next[step] == none) step = forest.parent[step];
        if (step == root) return;
        step = forest.next[step];
    }
}
