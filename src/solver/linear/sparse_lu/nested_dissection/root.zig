//! Nested dissection, registered item 1 of build brief 2.5 (exact class):
//! the pattern of a matrix with a zero-free diagonal in, a fill-reducing
//! elimination order out (`elimination[k]` is the column eliminated at step
//! `k`), computed on the symmetrised graph A + A^T. Recursive bisection by
//! vertex separators (`bisect.zig`, multilevel); each part is ordered
//! before its separator; parts of at most `leaf_size` vertices, and parts
//! no bisection splits well, are ordered by minimum degree; a disconnected
//! part splits into its components; rows dense enough to join every front
//! (a circuit's supply rails) leave the graph and go last, as minimum
//! degree's do. Symbolic work: it runs once per topology and every lane
//! shares it. The ordering moves the factor's fill, depth and front widths,
//! never the solution beyond the factor's own rounding; the planner takes
//! it only where its counts beat minimum degree's (`plan.place`).
//!
//! Evidence: 0.38 to 0.55 of minimum degree's flops on six sky130 designs
//! of 73k to 795k unknowns under METIS's multilevel dissection (round 4
//! `bigdesigns`). This partitioner reaches 1.04 to 1.36 of minimum degree's
//! pairs on six of those designs' patterns and 0.84 to 1.28 on the bench's
//! arrays and grids, with 1.3 to 440 times fewer levels (docs/DECISIONS.md
//! K12); the level-structure bisection alone (ESpice's) found a separator
//! of 829 vertices where 128 cut the bench's thick array.
//! Kill experiment: dead if its flops are not below minimum degree's on a
//! thick block; met on the 192 by 192 array and on grids from k = 256, not
//! on the real designs (docs/BENCH.md section 14).
//! Cites: Karypis and Kumar, SIAM J. Sci. Comput. 20(1), 1998, 7 (parts,
//! then the separator); ported from ESpice `development` `src/solver/nd.zig`
//! at a5364cd (the symmetrised graph, the parts stack, components, dense
//! rows, leaves by minimum degree; docs/PROVENANCE.md); build brief 2.2
//! ("a multilevel partitioner reopens it"), 2.5 item 1 and 4.6.
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const leaf_size: u32`: parts of at most this many vertices go to minimum degree.
//! - `pub fn order(gpa: Allocator, column_starts: []const u32, rows: []const u32, elimination: []u32) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const minimum_degree = @import("../minimum_degree.zig");
const bisection = @import("bisect.zig");
const Graph = bisection.Graph;
const side_a = bisection.side_a;
const side_b = bisection.side_b;
const in_separator = bisection.in_separator;

/// The planner's tag for this item (`plan.Item`).
pub const item = .nested_dissection;
/// Its class (`plan.Class`): the same solution, another order of elimination.
pub const class = .exact;
/// An ordering reads the pattern alone.
pub const requires: core.requirements.Set = .empty;

/// Parts of at most this many vertices are ordered by minimum degree.
pub const leaf_size: u32 = 128;

/// No vertex.
const none: u32 = std.math.maxInt(u32);
/// A vertex outside the part being split or ordered.
const outside: u32 = 3;

/// The global tables: the symmetrised pattern, which part each vertex is
/// in, and the scratch of the leaves.
const State = struct {
    column_starts: []const u32,
    rows: []const u32,
    /// A + A^T without the diagonal and with each edge once.
    adjacency_starts: []u32,
    adjacency: []u32,
    /// `side_a` for a vertex of the part being split or ordered, `outside` otherwise.
    side: []u32,
    /// A vertex's index in the part being split or ordered.
    local: []u32,
    queue: []u32,
    /// A leaf's own pattern, for minimum degree.
    leaf_starts: []u32,
    leaf_rows: []u32,
    gpa: Allocator,
    /// The graphs of one bisection; reset after each.
    arena: *std.heap.ArenaAllocator,

    fn degree(state: *const State, vertex: u32) u32 {
        return state.adjacency_starts[vertex + 1] - state.adjacency_starts[vertex];
    }

    fn neighbours(state: *const State, vertex: u32) []const u32 {
        return state.adjacency[state.adjacency_starts[vertex]..state.adjacency_starts[vertex + 1]];
    }

    /// Builds A + A^T without the diagonal and with each edge once.
    fn symmetrise(state: *State, n: u32) void {
        const starts = state.column_starts;
        @memset(state.adjacency_starts, 0);
        for (0..n) |column| for (state.rows[starts[column]..starts[column + 1]]) |row| if (row != column) {
            state.adjacency_starts[column + 1] += 1;
            state.adjacency_starts[row + 1] += 1;
        };
        for (1..n + 1) |at| state.adjacency_starts[at] += state.adjacency_starts[at - 1];
        const cursor = state.queue;
        @memcpy(cursor, state.adjacency_starts[0..n]);
        for (0..n) |column| for (state.rows[starts[column]..starts[column + 1]]) |row| if (row != column) {
            state.adjacency[cursor[column]] = row;
            cursor[column] += 1;
            state.adjacency[cursor[row]] = @intCast(column);
            cursor[row] += 1;
        };
        // Drop repeats in place: writes never pass reads.
        const kept_for = state.local;
        var written: u32 = 0;
        var start: u32 = 0;
        for (0..n) |vertex| {
            const end = state.adjacency_starts[vertex + 1];
            state.adjacency_starts[vertex] = written;
            for (start..end) |at| {
                const other = state.adjacency[at];
                if (kept_for[other] == vertex) continue;
                kept_for[other] = @intCast(vertex);
                state.adjacency[written] = other;
                written += 1;
            }
            start = end;
        }
        state.adjacency_starts[n] = written;
        @memset(kept_for, none);
    }

    /// Orders `part` (its vertices are not `outside`) by minimum degree on its sub-pattern of A.
    fn orderLeaf(state: *State, part: []u32) Allocator.Error!void {
        const size: u32 = @intCast(part.len);
        if (size == 1) return;
        for (part, 0..) |vertex, index| state.local[vertex] = @intCast(index);
        defer for (part) |vertex| {
            state.local[vertex] = none;
        };
        var written: u32 = 0;
        state.leaf_starts[0] = 0;
        for (part, 0..) |vertex, index| {
            for (state.rows[state.column_starts[vertex]..state.column_starts[vertex + 1]]) |row| if (state.side[row] != outside) {
                state.leaf_rows[written] = state.local[row];
                written += 1;
            };
            state.leaf_starts[index + 1] = written;
        }
        const leaf_order = try state.gpa.alloc(u32, size);
        defer state.gpa.free(leaf_order);
        try minimum_degree.order(state.gpa, state.leaf_starts[0 .. size + 1], state.leaf_rows[0..written], leaf_order);
        for (leaf_order, 0..) |at, index| state.queue[index] = part[at];
        @memcpy(part, state.queue[0..size]);
    }

    /// Splits `part`, which starts at `low` of the order, and pushes the
    /// pieces; returns the new stack top. Components when it is
    /// disconnected; otherwise the two parts and the separator, or minimum
    /// degree when no bisection separates it well.
    fn split(state: *State, part: []u32, low: u32, stack: []u32, top_in: usize) Allocator.Error!usize {
        var top = top_in;
        const size: u32 = @intCast(part.len);
        defer _ = state.arena.reset(.retain_capacity);
        const finest = try state.graphOf(part);
        const sides = try state.arena.allocator().alloc(u32, size);

        // Components, each as a part of its own, in the order found.
        const component = try state.arena.allocator().alloc(u32, size);
        const components = finest.components(component, state.queue[0..size]);
        if (components > 1) {
            var start: u32 = 0;
            var at: u32 = 0;
            while (at < size) {
                const label = component[state.queue[at]];
                const begin = at;
                while (at < size and component[state.queue[at]] == label) at += 1;
                stack[top] = low + begin;
                stack[top + 1] = low + at;
                top += 2;
                start = at;
            }
            assert(start == size);
            for (state.queue[0..size], 0..) |local, index| component[index] = part[local];
            @memcpy(part, component);
            return top;
        }

        try bisection.bisect(state.arena.allocator(), finest, sides);
        var count_a: u32 = 0;
        var count_b: u32 = 0;
        for (sides) |side| {
            count_a += @intFromBool(side == side_a);
            count_b += @intFromBool(side == side_b);
        }
        const separator_count = size - count_a - count_b;
        if (count_a == 0 or count_b == 0 or 2 * separator_count > size) {
            try state.orderLeaf(part);
            return top;
        }
        var written: u32 = 0;
        inline for (.{ side_a, side_b, in_separator }) |wanted| for (part, sides) |vertex, side| if (side == wanted) {
            state.queue[written] = vertex;
            written += 1;
        };
        assert(written == size);
        @memcpy(part, state.queue[0..size]);
        stack[top] = low;
        stack[top + 1] = low + count_a;
        stack[top + 2] = low + count_a;
        stack[top + 3] = low + count_a + count_b;
        return top + 4;
    }

    /// The graph of `part`, numbered as `part` lists it, every weight one.
    fn graphOf(state: *State, part: []const u32) Allocator.Error!Graph {
        const arena = state.arena.allocator();
        const size: u32 = @intCast(part.len);
        for (part, 0..) |vertex, index| state.local[vertex] = @intCast(index);
        defer for (part) |vertex| {
            state.local[vertex] = none;
        };
        var count: usize = 0;
        for (part) |vertex| {
            for (state.neighbours(vertex)) |other| count += @intFromBool(state.side[other] != outside);
        }
        const graph: Graph = .{
            .starts = try arena.alloc(u32, size + 1),
            .neighbours = try arena.alloc(u32, count),
            .edge_weights = try arena.alloc(u32, count),
            .vertex_weights = try arena.alloc(u32, size),
        };
        @memset(graph.edge_weights, 1);
        @memset(graph.vertex_weights, 1);
        var written: u32 = 0;
        for (part, 0..) |vertex, index| {
            graph.starts[index] = written;
            for (state.neighbours(vertex)) |other| if (state.side[other] != outside) {
                graph.neighbours[written] = state.local[other];
                written += 1;
            };
        }
        graph.starts[size] = written;
        return graph;
    }
};

/// Writes `elimination[k]`, the column eliminated at step `k` of nested
/// dissection on the pattern's A + A^T (the diagonal is ignored).
/// Deterministic: the same pattern gives the same order on every run.
/// Scratch comes from `gpa` and is freed before it returns: about
/// 7 n + 3 nnz words, and twice the part's graph per bisection.
/// Asserts that `column_starts` has one entry per column and one more,
/// that every row is below the column count, and that the count is below 2^30.
pub fn order(gpa: Allocator, column_starts: []const u32, rows: []const u32, elimination: []u32) Allocator.Error!void {
    const n: u32 = @intCast(elimination.len);
    assert(column_starts.len == @as(usize, n) + 1);
    assert(rows.len == column_starts[n]);
    // The move log packs a side into a word's top two bits.
    assert(n < 1 << 30);
    if (n == 0) return;

    const entries = rows.len;
    const words = try gpa.alloc(u32, 7 * @as(usize, n) + 2 + 3 * entries);
    defer gpa.free(words);
    var rest = words;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var state: State = .{
        .column_starts = column_starts,
        .rows = rows,
        .adjacency_starts = take(&rest, n + 1),
        .adjacency = take(&rest, 2 * entries),
        .side = take(&rest, n),
        .local = take(&rest, n),
        .queue = take(&rest, n),
        .leaf_starts = take(&rest, n + 1),
        .leaf_rows = take(&rest, entries),
        .gpa = gpa,
        .arena = &arena,
    };
    const stack = take(&rest, 2 * @as(usize, n));
    @memset(state.side, outside);
    @memset(state.local, none);
    state.symmetrise(n);

    // Dense rows leave the graph and go last, as in minimum degree.
    const dense: u32 = @max(16, 10 * std.math.sqrt(n));
    var sparse_count: u32 = 0;
    for (0..n) |vertex| if (state.degree(@intCast(vertex)) < dense) {
        elimination[sparse_count] = @intCast(vertex);
        sparse_count += 1;
    };
    var tail = sparse_count;
    for (0..n) |vertex| if (state.degree(@intCast(vertex)) >= dense) {
        elimination[tail] = @intCast(vertex);
        tail += 1;
    };
    assert(tail == n);

    // Pending parts as (low, high) ranges of `elimination`; they are
    // disjoint and not empty, so at most n are pending at once.
    var top: usize = 0;
    if (sparse_count > 0) {
        stack[0] = 0;
        stack[1] = sparse_count;
        top = 2;
    }
    // Each part becomes final or splits into smaller parts and a separator,
    // or into its components: at most 2n parts in all.
    var parts: u32 = 0;
    while (top > 0) : (parts += 1) {
        assert(parts < 2 * n);
        top -= 2;
        const low = stack[top];
        const high = stack[top + 1];
        assert(low < high);
        assert(high <= sparse_count);
        const part = elimination[low..high];
        for (part) |vertex| state.side[vertex] = side_a;
        defer for (part) |vertex| {
            state.side[vertex] = outside;
        };
        if (high - low <= leaf_size) {
            try state.orderLeaf(part);
            continue;
        }
        top = try state.split(part, low, stack, top);
    }
    for (state.side) |side| assert(side == outside);
}

// ---- private ----

/// Takes the first `len` words of `rest`.
fn take(rest: *[]u32, len: usize) []u32 {
    assert(rest.len >= len);
    const taken = rest.*[0..len];
    rest.* = rest.*[len..];
    return taken;
}
// ---- tests ----

const testing = std.testing;
const Symbolic = @import("../symbolic.zig").Symbolic;

/// The pattern of a `width` by `height` by `layers` grid's seven-point stencil, diagonal included.
fn gridPattern(gpa: Allocator, width: u32, height: u32, layers: u32) !struct { starts: []u32, rows: []u32 } {
    const n = width * height * layers;
    var rows: std.ArrayList(u32) = .empty;
    defer rows.deinit(gpa);
    const starts = try gpa.alloc(u32, n + 1);
    errdefer gpa.free(starts);
    for (0..layers) |z| for (0..height) |y| for (0..width) |x| {
        const at: u32 = @intCast(x + width * (y + height * z));
        starts[at] = @intCast(rows.items.len);
        const candidates = [_]?u32{
            if (z > 0) at - width * height else null,
            if (y > 0) at - width else null,
            if (x > 0) at - 1 else null,
            at,
            if (x + 1 < width) at + 1 else null,
            if (y + 1 < height) at + width else null,
            if (z + 1 < layers) at + width * height else null,
        };
        for (candidates) |maybe| if (maybe) |row| try rows.append(gpa, row);
    };
    starts[n] = @intCast(rows.items.len);
    return .{ .starts = starts, .rows = try rows.toOwnedSlice(gpa) };
}

/// The same grid as a `core.pattern` the symbolic step reads.
fn gridAssembly(gpa: Allocator, side: u32) !core.pattern.Assembly {
    const grid = try gridPattern(gpa, side, side, 1);
    defer gpa.free(grid.starts);
    defer gpa.free(grid.rows);
    const rows = try gpa.alloc(core.UnknownId, grid.rows.len);
    defer gpa.free(rows);
    const columns = try gpa.alloc(core.UnknownId, grid.rows.len);
    defer gpa.free(columns);
    for (0..side * side) |column| for (grid.starts[column]..grid.starts[column + 1]) |entry| {
        rows[entry] = .from(grid.rows[entry]);
        columns[entry] = .from(column);
    };
    return core.pattern.build(gpa, side * side, rows, columns);
}

/// The multiply-add pairs `sum_j c_j^2` of eliminating the graph of a
/// symmetric pattern in the order `elimination`, where `c_j` is the number
/// of uneliminated neighbours of the j-th eliminated vertex once the
/// earlier ones have joined their neighbours into cliques: the elimination
/// game, which shares no code with the reach of the symbolic step.
fn eliminationPairs(gpa: Allocator, starts: []const u32, rows: []const u32, elimination: []const u32) !u64 {
    const n = elimination.len;
    const Set = std.DynamicBitSetUnmanaged;
    const adjacency = try gpa.alloc(Set, n);
    defer gpa.free(adjacency);
    var made: usize = 0;
    defer for (adjacency[0..made]) |*set| set.deinit(gpa);
    for (adjacency) |*set| {
        set.* = try .initEmpty(gpa, n);
        made += 1;
    }
    for (0..n) |column| for (rows[starts[column]..starts[column + 1]]) |row| if (row != column) {
        adjacency[column].set(row);
        adjacency[row].set(column);
    };
    var done: Set = try .initEmpty(gpa, n);
    defer done.deinit(gpa);
    var pairs: u64 = 0;
    for (elimination) |vertex| {
        if (done.isSet(vertex)) return error.NotAPermutation;
        var neighbours = try adjacency[vertex].clone(gpa);
        defer neighbours.deinit(gpa);
        var reached = adjacency[vertex].iterator(.{});
        while (reached.next()) |other| if (done.isSet(other)) neighbours.unset(other);
        const count = neighbours.count();
        pairs += count * count;
        var members = neighbours.iterator(.{});
        while (members.next()) |member| {
            adjacency[member].setUnion(neighbours);
            adjacency[member].unset(member);
        }
        done.set(vertex);
    }
    if (done.count() != n) return error.NotAPermutation;
    return pairs;
}

test "the order is a permutation, the same on every run, and every shape gives one" {
    // Oracle: a permutation by counting, and a second run compared entry by entry, on
    // grids of one to three dimensions, a disconnected pair of grids with a hub joined to
    // all (the hub is dense and must go last), and patterns of one vertex and of none.
    const gpa = testing.allocator;
    const shapes = [_][3]u32{ .{ 1, 1, 1 }, .{ 40, 1, 1 }, .{ 17, 23, 1 }, .{ 30, 30, 1 }, .{ 9, 8, 7 } };
    for (shapes) |shape| {
        const grid = try gridPattern(gpa, shape[0], shape[1], shape[2]);
        defer gpa.free(grid.starts);
        defer gpa.free(grid.rows);
        const n = shape[0] * shape[1] * shape[2];
        const twice = try gpa.alloc(u32, 2 * n);
        defer gpa.free(twice);
        try order(gpa, grid.starts, grid.rows, twice[0..n]);
        try order(gpa, grid.starts, grid.rows, twice[n..]);
        try testing.expectEqualSlices(u32, twice[0..n], twice[n..]);
        const seen = try gpa.alloc(bool, n);
        defer gpa.free(seen);
        @memset(seen, false);
        for (twice[0..n]) |vertex| {
            try testing.expect(!seen[vertex]);
            seen[vertex] = true;
        }
    }
    var none_order: [0]u32 = .{};
    try order(gpa, &.{0}, &.{}, &none_order);

    const side = 20;
    const half = side * side;
    var rows: std.ArrayList(u32) = .empty;
    defer rows.deinit(gpa);
    var starts: [2 * half + 2]u32 = undefined;
    for (0..2 * half + 1) |vertex| {
        starts[vertex] = @intCast(rows.items.len);
        if (vertex == 2 * half) {
            for (0..2 * half + 1) |row| try rows.append(gpa, @intCast(row));
            continue;
        }
        const local = vertex % half;
        const base = vertex - local;
        try rows.append(gpa, @intCast(vertex));
        if (local % side + 1 < side) try rows.append(gpa, @intCast(vertex + 1));
        if (local + side < half) try rows.append(gpa, @intCast(base + local + side));
        try rows.append(gpa, 2 * half);
    }
    starts[2 * half + 1] = @intCast(rows.items.len);
    var pair_order: [2 * half + 1]u32 = undefined;
    try order(gpa, &starts, rows.items, &pair_order);
    try testing.expectEqual(@as(u32, 2 * half), pair_order[2 * half]);
}

test "the elimination game gives the natural order's pairs on a 16 by 16 grid" {
    // Oracle: `tests/fixtures/fill_pairs.py`, the elimination game written apart in
    // Python with sets of neighbours: 60,335 pairs for the natural order on the 16 by 16
    // five-point grid. A repeated vertex is refused.
    const gpa = testing.allocator;
    const grid = try gridPattern(gpa, 16, 16, 1);
    defer gpa.free(grid.starts);
    defer gpa.free(grid.rows);
    var natural: [256]u32 = undefined;
    for (&natural, 0..) |*vertex, index| vertex.* = @intCast(index);
    try testing.expectEqual(@as(u64, 60_335), try eliminationPairs(gpa, grid.starts, grid.rows, &natural));
    natural[1] = 0;
    try testing.expectError(error.NotAPermutation, eliminationPairs(gpa, grid.starts, grid.rows, &natural));
}

test "on a 32 by 32 grid the order needs at most half the natural order's pairs" {
    // Oracle: the elimination game above, which counts the pairs of any order on its
    // own; a plain geometric dissection gives 0.35 of the natural order's (fill_pairs.py).
    // This was the check of the known gap `nested_dissection` while the body was a stub.
    const gpa = testing.allocator;
    const side = 32;
    const grid = try gridPattern(gpa, side, side, 1);
    defer gpa.free(grid.starts);
    defer gpa.free(grid.rows);
    var dissected: [side * side]u32 = undefined;
    try order(gpa, grid.starts, grid.rows, &dissected);
    var natural: [side * side]u32 = undefined;
    for (&natural, 0..) |*vertex, index| vertex.* = @intCast(index);
    const dissected_pairs = try eliminationPairs(gpa, grid.starts, grid.rows, &dissected);
    const natural_pairs = try eliminationPairs(gpa, grid.starts, grid.rows, &natural);
    try testing.expect(2 * dissected_pairs <= natural_pairs);
}

test "on k by k grids the pairs grow as n^(3/2), slower than minimum degree's, at half its depth" {
    // Oracle: the known asymptotic. Nested dissection on a planar grid of n = k^2
    // vertices needs Theta(n^(3/2)) pairs (George 1973; Lipton, Rose and Tarjan 1979), so
    // doubling k multiplies them by 8 once the separators dominate, where the natural
    // order's band multiplies them by 16 and minimum degree's grow faster than n^(3/2)
    // (measured here: 9.9 from k = 64 to 128). The counts are the symbolic step's, which
    // its own test checks against a dense boolean elimination. Measured at commit: 8.36,
    // and depth 394 against 800 at k = 128.
    const gpa = testing.allocator;
    var pairs: [2][2]u64 = undefined;
    var depth: [2][2]u32 = undefined;
    for ([_]u32{ 64, 128 }, 0..) |side, size| {
        var grid = try gridAssembly(gpa, side);
        defer grid.deinit(gpa);
        for ([_]@import("../symbolic.zig").Ordering{ .minimum_degree, .nested_dissection }, 0..) |ordering, which| {
            var symbolic: Symbolic = try .init(gpa, grid.pattern, ordering);
            defer symbolic.deinit(gpa);
            pairs[which][size] = symbolic.counts.pairs;
            depth[which][size] = symbolic.counts.depth;
        }
    }
    const growth = [2]f64{
        @as(f64, @floatFromInt(pairs[0][1])) / @as(f64, @floatFromInt(pairs[0][0])),
        @as(f64, @floatFromInt(pairs[1][1])) / @as(f64, @floatFromInt(pairs[1][0])),
    };
    try testing.expect(growth[1] < 9);
    try testing.expect(growth[1] < growth[0]);
    try testing.expect(2 * depth[1][1] < depth[0][1]);
}
