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

/// The most looks: a size of class each. Circuits of blocks in blocks have two or three.
const looks_max = 8;

/// No class.
const none = std.math.maxInt(u32);

/// A piece of the whole circuit with some nodes at rest.
const Piece = struct {
    /// The least class in it: two pieces that share one class share all.
    kind: u32,
    /// What it is made of and what it hangs on.
    seat: u64,

    fn isLess(_: void, a: Piece, b: Piece) bool {
        return if (a.kind != b.kind) a.kind < b.kind else a.seat < b.seat;
    }
};

/// A sum to cancel: what the equal elements of one kind of piece push into one resting node.
const Sum = Piece;

/// Which nodes stand still in a look: ground, and those of a class of `most` or fewer.
const Rests = struct {
    size: []const u32,
    class_of: []const u32,
    nodes: u32,
    most: u32,

    fn are(rests: Rests, vertex: u32) bool {
        return vertex == rests.nodes or vertex < rests.nodes and rests.size[rests.class_of[vertex]] <= rests.most;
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
    const size = try scratch.alloc(u32, vertices);
    classesOf(whole, stands, nodes, class_of, size);
    const owner = try scratch.alloc(u32, whole.unknown_count);
    ownersOf(whole, nodes, owner);
    const has_own = try scratch.alloc(bool, vertices);
    @memset(has_own, false);
    for (owner) |vertex| has_own[vertex] = true;
    // A source against ground says what its node does, whatever is pushed into it.
    const is_fixed = try scratch.alloc(bool, @as(usize, nodes) + 1);
    @memset(is_fixed, false);
    is_fixed[nodes] = true;
    for (whole.voltage_sources.plus, whole.voltage_sources.minus) |plus, minus| {
        if (plus == .none) is_fixed[minus.index()] = true else if (minus == .none) is_fixed[plus.index()] = true;
    }

    var covered: u64 = 0;
    for (owner) |vertex| covered += @intFromBool(class_of[vertex] == vertex);
    const root = try scratch.alloc(u32, vertices);
    const pieces = try scratch.alloc(Piece, vertices);
    // Per class the unknowns of the kind that it was last the least of: a kind that loses no node is the one that was looked at.
    const seen = try scratch.alloc(u32, vertices);
    @memset(seen, 0);
    const width = try scratch.alloc(u32, vertices);
    var looks: std.ArrayList([]const bool) = .empty;
    var resting: u32 = 0;
    while (nextSize(size[0..nodes], class_of, resting)) |larger| {
        if (looks.items.len == looks_max) break;
        resting = larger;
        const rests: Rests = .{ .size = size, .class_of = class_of, .nodes = nodes, .most = resting };
        join(graph, rests, root);
        // The least class of each piece, and what it hangs on.
        for (pieces) |*piece| piece.* = .{ .kind = none, .seat = 0 };
        for (0..vertices) |vertex| {
            if (vertex == nodes or rests.are(@intCast(vertex))) continue;
            if (graph.isElement(@intCast(vertex)) and !has_own[vertex] and root[vertex] == vertex and isAlone(graph, rests, @intCast(vertex))) continue;
            const piece = &pieces[root[vertex]];
            piece.kind = @min(piece.kind, class_of[vertex]);
            piece.seat +%= mix(class_of[vertex]);
            if (graph.isElement(@intCast(vertex))) for (graph.at(vertex), graph.labels(vertex)) |node, label| {
                if (rests.are(node) and !is_fixed[node]) piece.seat +%= sumOf(class_of[vertex], label, node);
            };
        }
        @memset(width, 0);
        for (owner) |vertex| if (class_of[vertex] == vertex and !rests.are(vertex)) {
            width[pieces[root[vertex]].kind] += 1;
        };
        const moves = try waysOf(scratch, graph, rests, is_fixed, class_of, root, pieces);
        const free = try memory.alloc(bool, unknown_of[whole.unknown_count]);
        @memset(free, false);
        var any = false;
        for (width, seen, moves, 0..) |unknowns, *last, ways, kind| if (unknowns > 0) {
            if (last.* == unknowns) moves[kind] = 0 else covered += @as(u64, ways) * unknowns;
            last.* = unknowns;
            any = any or moves[kind] > 0;
        };
        if (!any) continue;
        for (owner, unknown_of[0..owner.len]) |vertex, unknown| {
            if (!rests.are(vertex) and moves[pieces[root[vertex]].kind] > 0) free[unknown] = true;
        }
        try looks.append(memory, free);
    }
    return .{ .looks = looks.items, .covers = covered == whole.unknown_count };
}

// ---- private ----

/// Per vertex of the graph the first of its class, itself a vertex, and at that one how many the class has.
fn classesOf(whole: *const Circuit, stands: []const u32, nodes: u32, class_of: []u32, size: []u32) void {
    const count = stands.len - nodes;
    for (class_of[0..nodes], stands[count..]) |*class, first| class.* = first;
    class_of[nodes] = nodes;
    var before: u32 = 0;
    const tables = [_]usize{ whole.voltage_sources.volts.len, whole.resistors.a.len, whole.grounded_capacitors.node.len, whole.coupling_capacitors.a.len };
    for (0..tables.len + whole.batches.len) |table| {
        const rows: u32 = @intCast(if (table < tables.len) tables[table] else whole.batches[table - tables.len].instance_count);
        for (class_of[nodes + 1 + before ..][0..rows], stands[before..][0..rows]) |*class, first| class.* = nodes + 1 + before + first;
        before += rows;
    }
    @memset(size, 0);
    for (class_of) |class| size[class] += 1;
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

/// The least size of a class of nodes over `after`, or null.
fn nextSize(size: []const u32, class_of: []const u32, after: u32) ?u32 {
    var next: u32 = none;
    for (size, 0..) |count, node| if (class_of[node] == node and count > after) {
        next = @min(next, count);
    };
    return if (next == none) null else next;
}

/// Per vertex the first of its piece: elements and moving nodes that hang together without the resting ones.
fn join(graph: symmetry.Graph, rests: Rests, root: []u32) void {
    for (root, 0..) |*of_vertex, vertex| of_vertex.* = @intCast(vertex);
    for (graph.nodes + 1..root.len) |element| for (graph.at(element)) |node| {
        if (rests.are(node)) continue;
        const one, const other = .{ rootOf(root, @intCast(element)), rootOf(root, node) };
        root[@max(one, other)] = @min(one, other);
    };
    for (0..root.len) |vertex| root[vertex] = rootOf(root, @intCast(vertex));
}

fn rootOf(root: []u32, vertex: u32) u32 {
    var at = vertex;
    while (root[at] != at) {
        root[at] = root[root[at]];
        at = root[at];
    }
    return at;
}

/// Whether every terminal of `element` rests.
fn isAlone(graph: symmetry.Graph, rests: Rests, element: u32) bool {
    return for (graph.at(element)) |node| {
        if (!rests.are(node)) break false;
    } else true;
}

/// What an element of class `class` pushes by its terminal `label` into the resting `node`.
fn sumOf(class: u32, label: u8, node: u32) u64 {
    return mix(mix(mix(@as(u64, class) + 1) +% label) +% node);
}

/// Per kind of piece how many ways its pieces can move against each other with nothing left at any resting node: each but the first of those on one seat,
/// or the pieces less the sums that are to cancel, whichever is more.
fn waysOf(scratch: Allocator, graph: symmetry.Graph, rests: Rests, is_fixed: []const bool, class_of: []const u32, root: []const u32, pieces: []const Piece) Allocator.Error![]u32 {
    const ways = try scratch.alloc(u32, pieces.len);
    @memset(ways, 0);
    const count = try scratch.alloc(u32, pieces.len);
    @memset(count, 0);
    var sorted: std.ArrayList(Piece) = try .initCapacity(scratch, pieces.len);
    for (pieces) |piece| if (piece.kind != none) sorted.appendAssumeCapacity(piece);
    std.mem.sortUnstable(Piece, sorted.items, {}, Piece.isLess);
    var is_even = true;
    for (sorted.items, 0..) |piece, at| {
        count[piece.kind] += 1;
        const before = if (at == 0) null else sorted.items[at - 1];
        if (before != null and before.?.kind == piece.kind) if (before.?.seat == piece.seat) {
            ways[piece.kind] += 1;
        } else {
            is_even = false;
        };
    }
    // Where all pieces of a kind have one seat, there is one sum too many and no need to count them.
    if (is_even) return ways;
    var sums: std.ArrayList(Sum) = .empty;
    for (graph.nodes + 1..root.len) |element| for (graph.at(element), graph.labels(element)) |node, label| {
        const kind = pieces[root[element]].kind;
        if (kind != none and rests.are(node) and !is_fixed[node]) try sums.append(scratch, .{ .kind = kind, .seat = sumOf(class_of[element], label, node) });
    };
    std.mem.sortUnstable(Sum, sums.items, {}, Sum.isLess);
    for (sums.items, 0..) |sum, at| {
        if (at == 0 or sum.kind != sums.items[at - 1].kind or sum.seat != sums.items[at - 1].seat) count[sum.kind] -|= 1;
    }
    for (ways, count) |*own, left| own.* = @max(own.*, left);
    return ways;
}
