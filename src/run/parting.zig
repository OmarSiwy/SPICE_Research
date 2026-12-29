//! In what ways the equal parts of a folded circuit may part from each other: the whole circuit, the small one and who stands for whom in; per look
//! which unknowns of the small circuit move while all others rest, and whether the looks and the small circuit together have every way the whole one can move, out.
//! A push of the small circuit moves all equal parts alike. One that moves them against each other leaves what they share at rest, for what they push into it
//! sums to nothing. So with every node of a class of one at rest, then with those of the next size of class too, and so on, the whole circuit falls into
//! pieces, and a piece moves there as the small circuit does with the same nodes at rest. Such a push is one of the whole circuit only where shares of it,
//! one a piece, can cancel at every resting node: where two pieces hang on the same resting nodes by the same elements, or where there are more pieces than
//! sums to cancel. On a grid of lines the first holds nowhere, and what the lines tie together is then not looked at. Nor is it covered: each look
//! counts the ways it stands for, and all of them are to make up the unknowns of the whole circuit.
//! Cites: Golubitsky and Stewart, The Symmetry Perspective, 2002, chapter 1 (a balance that breaks its symmetry); docs/DECISIONS.md P25, FO1.
//!
//! Contents:
//! - `pub fn of(gpa: Allocator, memory: Allocator, whole: *const Circuit, stands: []const u32, unknown_of: []const u32) Allocator.Error!Parting`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const symmetry = @import("symmetry.zig");
const Circuit = core.circuit.Circuit;
const Parting = core.circuit.Parting;
const mix = symmetry.mix;

/// The most looks: a size of class each. Circuits of blocks in blocks have two to six.
const looks_max = 8;

/// No class.
const none = std.math.maxInt(u32);

/// A piece of the whole circuit with some nodes at rest, or a sum to cancel: what the equal elements of a kind of piece push into one resting node.
const Piece = struct {
    /// The least class in it: two pieces that share one class share all.
    kind: u32,
    /// What it is made of and what it hangs on.
    seat: u64,

    fn isLess(_: void, a: Piece, b: Piece) bool {
        return if (a.kind != b.kind) a.kind < b.kind else a.seat < b.seat;
    }
};

/// The whole circuit in pieces. At first every node rests and an element is a piece; a node that is let go joins the elements at it.
const Pieces = struct {
    graph: symmetry.Graph,
    /// Per vertex the first of its class, itself a vertex.
    class_of: []const u32,
    /// Whether a source against ground says what the node does, whatever is pushed into it; ground itself.
    is_fixed: []const bool,
    moves: []bool,
    root: []u32,
    /// At each root its piece; `kind` is `none` where nothing in it has an unknown.
    piece: []Piece,

    fn rootOf(pieces: *Pieces, vertex: u32) u32 {
        const root = pieces.root;
        var at = vertex;
        while (root[at] != at) {
            root[at] = root[root[at]];
            at = root[at];
        }
        return at;
    }

    /// Lets `node` go.
    fn free(pieces: *Pieces, node: u32) void {
        pieces.moves[node] = true;
        pieces.piece[node] = .{ .kind = pieces.class_of[node], .seat = mix(pieces.class_of[node]) };
        for (pieces.graph.at(node), pieces.graph.labels(node)) |element, label| {
            const one, const other = .{ pieces.rootOf(node), pieces.rootOf(element) };
            const from, const into = .{ @max(one, other), @min(one, other) };
            if (from != into) {
                pieces.root[from] = into;
                pieces.piece[into].kind = @min(pieces.piece[into].kind, pieces.piece[from].kind);
                pieces.piece[into].seat +%= pieces.piece[from].seat;
            }
            // It no longer hangs on this node.
            if (!pieces.is_fixed[node]) pieces.piece[into].seat -%= sumOf(pieces.class_of[element], label, node);
        }
    }
};

/// The looks at `whole`, folded by `stands` (`symmetry.of`: per element the row of the first of its class in its own table, per node the first of its own)
/// into the circuit whose unknowns `unknown_of` names. What it returns lives in `memory`; `gpa` holds the scratch. Errors: `OutOfMemory`. Asserts the sizes.
pub fn of(gpa: Allocator, memory: Allocator, whole: *const Circuit, stands: []const u32, unknown_of: []const u32) Allocator.Error!Parting {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const scratch = arena.allocator();
    const nodes = whole.nodeCount();
    assert(stands.len == core.quotient.elementCount(whole) + nodes);
    assert(unknown_of.len == @as(usize, whole.unknown_count) + 1);
    const graph: symmetry.Graph = try .init(scratch, try symmetry.columnsOf(scratch, whole), nodes, stands.len - nodes);
    const vertices = graph.vertices();
    const class_of = try scratch.alloc(u32, vertices);
    classesOf(whole, stands, nodes, class_of);
    const owner = try scratch.alloc(u32, whole.unknown_count);
    ownersOf(whole, nodes, owner);
    var pieces = try begun(scratch, whole, graph, class_of, owner);
    // Per unknown of the small circuit one that it stands for.
    const one_of = try scratch.alloc(u32, unknown_of[whole.unknown_count]);
    for (owner, unknown_of[0..owner.len]) |vertex, unknown| one_of[unknown] = vertex;

    // The circuit's own ways to move: one a class of unknowns.
    var leaders: std.ArrayList(u32) = .empty;
    for (owner) |vertex| if (class_of[vertex] == vertex) try leaders.append(scratch, vertex);
    var covered: u64 = leaders.items.len;
    const sizes = try sizesOf(scratch, class_of[0..nodes]);
    // Per class the unknowns of the kind that it was last the least of: a kind that no node has joined was looked at before.
    const seen = try scratch.alloc(u32, vertices);
    @memset(seen, 0);
    const width = try scratch.alloc(u32, vertices);
    @memset(width, 0);
    var looks: std.ArrayList([]const bool) = .empty;
    var resting = sizes.members;
    for (0..looks_max) |look| {
        if (look > 0) {
            // The largest classes that still rest are let go.
            if (resting.len == 0) break;
            const largest = sizes.count[class_of[resting[0]]];
            while (resting.len > 0 and sizes.count[class_of[resting[0]]] == largest) : (resting = resting[1..]) pieces.free(resting[0]);
            if (resting.len == 0) break; // nothing rests: the circuit itself
        }
        for (leaders.items) |vertex| if (vertex > nodes or pieces.moves[vertex]) {
            width[pieces.piece[pieces.rootOf(vertex)].kind] += 1;
        };
        const ways = try waysOf(scratch, &pieces);
        const free = try memory.alloc(bool, one_of.len);
        var any = false;
        for (free, one_of) |*moves, vertex| {
            moves.* = false;
            if (vertex < nodes and !pieces.moves[vertex]) continue;
            const kind = pieces.piece[pieces.rootOf(vertex)].kind;
            moves.* = ways[kind] > 0 and seen[kind] != width[kind];
            any = any or moves.*;
        }
        for (leaders.items) |vertex| if (vertex > nodes or pieces.moves[vertex]) {
            const kind = pieces.piece[pieces.rootOf(vertex)].kind;
            if (width[kind] > 0 and seen[kind] != width[kind]) covered += @as(u64, ways[kind]) * width[kind];
            if (width[kind] > 0) seen[kind] = width[kind];
            width[kind] = 0;
        };
        if (any) try looks.append(memory, free);
    }
    return .{ .looks = looks.items, .covers = covered == whole.unknown_count };
}

// ---- private ----

/// Every node at rest and every element a piece of its own.
fn begun(scratch: Allocator, whole: *const Circuit, graph: symmetry.Graph, class_of: []const u32, owner: []const u32) Allocator.Error!Pieces {
    const nodes = graph.nodes;
    const vertices = graph.vertices();
    const is_fixed = try scratch.alloc(bool, @as(usize, nodes) + 1);
    @memset(is_fixed, false);
    is_fixed[nodes] = true;
    for (whole.voltage_sources.plus, whole.voltage_sources.minus) |plus, minus| {
        if (plus == .none) is_fixed[minus.index()] = true else if (minus == .none) is_fixed[plus.index()] = true;
    }
    const moves = try scratch.alloc(bool, @as(usize, nodes) + 1);
    @memset(moves, false);
    const root = try scratch.alloc(u32, vertices);
    const piece = try scratch.alloc(Piece, vertices);
    for (root, piece, 0..) |*first, *own, vertex| {
        first.* = @intCast(vertex);
        own.* = .{ .kind = none, .seat = 0 };
        if (graph.isElement(@intCast(vertex))) {
            own.seat = mix(class_of[vertex]);
            for (graph.at(vertex), graph.labels(vertex)) |node, label| if (!is_fixed[node]) {
                own.seat +%= sumOf(class_of[vertex], label, node);
            };
        }
    }
    for (owner) |vertex| if (vertex > nodes) {
        piece[vertex].kind = class_of[vertex];
    };
    return .{ .graph = graph, .class_of = class_of, .is_fixed = is_fixed, .moves = moves, .root = root, .piece = piece };
}

/// Per vertex of the graph the first of its class, itself a vertex.
fn classesOf(whole: *const Circuit, stands: []const u32, nodes: u32, class_of: []u32) void {
    const count = stands.len - nodes;
    @memcpy(class_of[0..nodes], stands[count..]);
    class_of[nodes] = nodes;
    var before: u32 = 0;
    const tables = [_]usize{ whole.voltage_sources.volts.len, whole.resistors.a.len, whole.grounded_capacitors.node.len, whole.coupling_capacitors.a.len };
    for (0..tables.len + whole.batches.len) |table| {
        const rows: u32 = @intCast(if (table < tables.len) tables[table] else whole.batches[table - tables.len].instance_count);
        for (class_of[nodes + 1 + before ..][0..rows], stands[before..][0..rows]) |*class, first| class.* = nodes + 1 + before + first;
        before += rows;
    }
}

/// Per unknown of `whole` the node it is, or the element whose current or inner node it is.
fn ownersOf(whole: *const Circuit, nodes: u32, owner: []u32) void {
    for (owner[0..nodes], 0..) |*of_node, node| of_node.* = @intCast(node);
    const sources = whole.voltage_sources;
    if (sources.first_branch != .none) for (owner[sources.first_branch.index()..][0..sources.volts.len], nodes + 1..) |*of_branch, vertex| {
        of_branch.* = @intCast(vertex);
    };
    var first = nodes + 1 + core.quotient.elementCount(whole);
    for (whole.batches) |batch| first -= batch.instance_count;
    for (whole.batches) |batch| {
        for (0..batch.internal_count) |internal| if (batch.instance_count > 0 and batch.ownsInternal(@intCast(internal))) {
            for (owner[batch.internal(@intCast(internal), 0).index()..][0..batch.instance_count], first..) |*of_inner, vertex| of_inner.* = @intCast(vertex);
        };
        first += batch.instance_count;
    }
}

/// Per class of nodes how many it has, and the nodes by that, the largest classes first.
fn sizesOf(scratch: Allocator, class_of: []const u32) Allocator.Error!struct { count: []const u32, members: []const u32 } {
    const count = try scratch.alloc(u32, class_of.len);
    @memset(count, 0);
    for (class_of) |class| count[class] += 1;
    // Counted out by size: `from[n]` is where the nodes of classes of `n` begin.
    const from = try scratch.alloc(u32, class_of.len + 1);
    @memset(from, 0);
    for (class_of) |class| from[count[class]] += 1;
    var before: u32 = 0;
    var size = from.len;
    while (size > 0) {
        size -= 1;
        const own = from[size];
        from[size] = before;
        before += own;
    }
    const members = try scratch.alloc(u32, class_of.len);
    for (class_of, 0..) |class, node| {
        members[from[count[class]]] = @intCast(node);
        from[count[class]] += 1;
    }
    return .{ .count = count, .members = members };
}

/// What an element of class `class` pushes by its terminal `label` into the resting `node`.
fn sumOf(class: u32, label: u8, node: u32) u64 {
    return mix((@as(u64, class) << 32 | node) +% mix(@as(u64, label) + 1));
}

/// Per kind of piece how many ways its pieces can move against each other with nothing left at any resting node: each but the first of those on one seat,
/// or the pieces less the sums that are to cancel, whichever is more.
fn waysOf(scratch: Allocator, pieces: *Pieces) Allocator.Error![]u32 {
    const graph = pieces.graph;
    const ways = try scratch.alloc(u32, pieces.root.len);
    @memset(ways, 0);
    var sorted: std.ArrayList(Piece) = .empty;
    for (pieces.piece, pieces.root, 0..) |piece, root, vertex| if (root == vertex and piece.kind != none) try sorted.append(scratch, piece);
    std.mem.sortUnstable(Piece, sorted.items, {}, Piece.isLess);
    var is_even = true;
    for (sorted.items[0..sorted.items.len -| 1], sorted.items[@min(1, sorted.items.len)..]) |before, piece| if (before.kind == piece.kind) {
        ways[piece.kind] += @intFromBool(before.seat == piece.seat);
        is_even = is_even and before.seat == piece.seat;
    };
    // Where all pieces of a kind have one seat, there is one sum too many and no need to count them.
    if (is_even) return ways;
    const left = try scratch.alloc(u32, ways.len);
    @memset(left, 0);
    for (sorted.items) |piece| left[piece.kind] += 1;
    sorted.clearRetainingCapacity();
    for (graph.nodes + 1..graph.vertices()) |element| {
        const kind = pieces.piece[pieces.rootOf(@intCast(element))].kind;
        if (kind == none) continue;
        for (graph.at(element), graph.labels(element)) |node, label| if (!pieces.moves[node] and !pieces.is_fixed[node]) {
            try sorted.append(scratch, .{ .kind = kind, .seat = sumOf(pieces.class_of[element], label, node) });
        };
    }
    std.mem.sortUnstable(Piece, sorted.items, {}, Piece.isLess);
    for (sorted.items, 0..) |sum, at| {
        if (at == 0 or Piece.isLess({}, sorted.items[at - 1], sum)) left[sum.kind] -|= 1;
    }
    for (ways, left) |*own, more| own.* = @max(own.*, more);
    return ways;
}
