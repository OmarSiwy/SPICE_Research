//! Nested dissection, registered item 1 of build brief 2.5 (exact class):
//! the pattern of a matrix with a zero-free diagonal in, a fill-reducing
//! elimination order out (`elimination[k]` is the column eliminated at step
//! `k`), computed on the symmetrised graph A + A^T, as METIS 5 orders
//! (`METIS_NodeND`). Rows dense enough to join every front (a circuit's
//! supply rails) leave the graph and go last, as minimum degree's do. The
//! rest is compressed (columns whose closed neighbourhoods are equal merge
//! into one weighted vertex) when that removes at least 15% of them; then
//! each part is split into its components, or bisected by a vertex
//! separator (`bisect.zig`, multilevel with node Fiduccia-Mattheyses
//! refinement) and its two parts ordered before the separator; a part of at
//! most `leaf_size` vertices is ordered by minimum degree; compressed
//! vertices expand to consecutive columns. Symbolic work: it runs once per
//! topology and every lane shares it. The ordering moves the factor's
//! fill, depth and front widths, never the solution beyond the factor's own
//! rounding; the planner takes it where its counts repay its cost
//! (`plan.place`, docs/DECISIONS.md OR3).
//!
//! Evidence: METIS reached 0.38 to 0.55 of minimum degree's flops on six
//! sky130 designs of 73k to 795k unknowns (round 4 `bigdesigns`); this
//! partitioner's pairs against minimum degree's and METIS's on the same
//! patterns are in docs/BENCH.md section 23 (`research/ordering/`).
//! Kill experiment: dead if its pairs are not below minimum degree's on a
//! thick block.
//! Cites: Karypis and Kumar, SIAM J. Sci. Comput. 20(1), 1998, 7 (parts,
//! then the separator); METIS 5 `ometis.c` (`METIS_NodeND`,
//! `MlevelNestedDissection`, `MMDOrder` below `MMDSWITCH` = 120) and
//! `compress.c` (`CompressGraph`), design followed (Apache-2.0); ESpice
//! `development` `src/solver/nd.zig` at a5364cd (the symmetrised graph, the
//! parts stack, components, dense rows, docs/PROVENANCE.md); build brief
//! 2.2 ("a multilevel partitioner reopens it"), 2.5 item 1 and 4.6.
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const leaf_size: u32`: parts of at most this many vertices go to minimum degree.
//! - `pub fn order(gpa: Allocator, column_starts: []const u32, rows: []const u32, elimination: []u32) Allocator.Error!void`
//! - `pub const Counts`, `pub const countsOf`: an order's pairs on A + A^T without its factor (`count.zig`).

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const minimum_degree = @import("../minimum_degree.zig");
const graphs = @import("graph.zig");
const bisection = @import("bisect.zig");
const counting = @import("count.zig");
const Graph = graphs.Graph;
const none = graphs.none;

/// The planner's tag for this item (`plan.Item`).
pub const item = .nested_dissection;
/// Its class (`plan.Class`): the same solution, another order of elimination.
pub const class = .exact;
/// An ordering reads the pattern alone.
pub const requires: core.requirements.Set = .empty;

/// Parts of at most this many vertices are ordered by minimum degree (METIS's `MMDSWITCH`).
pub const leaf_size: u32 = 120;

/// What an order gives the Cholesky factor of A + A^T: the planner's cheap count.
pub const Counts = counting.Counts;
/// The counts of an order without building its factor, O(nnz(L)) time and O(n) words.
pub const countsOf = counting.countsOf;

/// A graph without weights: A + A^T without the diagonal, each edge once
/// at both ends.
const Adjacency = struct {
    starts: []u32,
    neighbours: []u32,

    fn adjacent(adjacency: Adjacency, vertex: u32) []const u32 {
        return adjacency.neighbours[adjacency.starts[vertex]..adjacency.starts[vertex + 1]];
    }
};

/// The graph the parts are cut from: the sparse columns, merged where
/// compression merged them. Vertex `v` stands for the columns
/// `membersOf(v)` and weighs as many.
const Working = struct {
    adjacency: Adjacency,
    vertex_weights: []u32,
    member_starts: []u32,
    members: []u32,
    /// At least 15% of the columns merged; METIS then refines longer and
    /// bisects twice when it merged a third.
    compressed: bool,
    /// Bisections per split: 2 when the columns per vertex exceed 1.5, as METIS's `nseps`.
    separators: u32,

    fn count(working: *const Working) u32 {
        return @intCast(working.vertex_weights.len);
    }

    fn membersOf(working: *const Working, vertex: u32) []const u32 {
        return working.members[working.member_starts[vertex]..working.member_starts[vertex + 1]];
    }

    fn deinit(working: *Working, gpa: Allocator) void {
        gpa.free(working.adjacency.starts);
        gpa.free(working.adjacency.neighbours);
        gpa.free(working.vertex_weights);
        gpa.free(working.member_starts);
        gpa.free(working.members);
    }
};

/// The scratch of the parts stack, sized once for the working graph.
const Parts = struct {
    working: *const Working,
    /// A working vertex's index in the part being split or ordered, `none` outside it.
    local: []u32,
    queue: []u32,
    /// A leaf's own pattern, for minimum degree.
    leaf_starts: []u32,
    leaf_rows: []u32,
    leaf_order: []u32,
    gpa: Allocator,
    /// The graphs of one bisection; reset after each.
    arena: *std.heap.ArenaAllocator,

    /// Marks `part`'s vertices with their index in it.
    fn enter(parts: *Parts, part: []const u32) void {
        for (part, 0..) |vertex, index| {
            assert(parts.local[vertex] == none);
            parts.local[vertex] = @intCast(index);
        }
    }

    fn leave(parts: *Parts, part: []const u32) void {
        for (part) |vertex| parts.local[vertex] = none;
    }
};

/// Writes `elimination[k]`, the column eliminated at step `k` of nested
/// dissection on the pattern's A + A^T (the diagonal is ignored).
/// Deterministic: the same pattern gives the same order on every run.
/// Scratch comes from `gpa` and is freed before it returns: about
/// 4 n + 2 nnz words for the graphs, and three times a part's graph per
/// bisection.
/// Asserts that `column_starts` has one entry per column and one more,
/// that every row is below the column count, and that the count is below 2^30.
pub fn order(gpa: Allocator, column_starts: []const u32, rows: []const u32, elimination: []u32) Allocator.Error!void {
    const n: u32 = @intCast(elimination.len);
    assert(column_starts.len == @as(usize, n) + 1);
    assert(rows.len == column_starts[n]);
    // Vertex weights sum to the column count.
    assert(n < 1 << 30);
    if (n == 0) return;

    const symmetric = try symmetrise(gpa, column_starts, rows);
    defer gpa.free(symmetric.starts);
    defer gpa.free(symmetric.neighbours);

    // Dense rows leave the graph and go last, as in minimum degree.
    const dense: u32 = @max(16, 10 * std.math.sqrt(n));
    var sparse_count: u32 = 0;
    for (0..n) |vertex| if (symmetric.starts[vertex + 1] - symmetric.starts[vertex] < dense) {
        elimination[sparse_count] = @intCast(vertex);
        sparse_count += 1;
    };
    var tail = sparse_count;
    for (0..n) |vertex| if (symmetric.starts[vertex + 1] - symmetric.starts[vertex] >= dense) {
        elimination[tail] = @intCast(vertex);
        tail += 1;
    };
    assert(tail == n);
    if (sparse_count == 0) return;

    var working = try compress(gpa, symmetric, elimination[0..sparse_count]);
    defer working.deinit(gpa);
    const count = working.count();
    const working_order = try gpa.alloc(u32, count);
    defer gpa.free(working_order);
    for (working_order, 0..) |*vertex, index| vertex.* = @intCast(index);
    try dissect(gpa, &working, working_order);

    // Each working vertex expands to its columns, consecutively.
    var written: u32 = 0;
    for (working_order) |vertex| for (working.membersOf(vertex)) |column| {
        elimination[written] = column;
        written += 1;
    };
    assert(written == sparse_count);
}

// ---- private ----

/// A + A^T without the diagonal and with each edge once.
fn symmetrise(gpa: Allocator, column_starts: []const u32, rows: []const u32) Allocator.Error!Adjacency {
    const n: u32 = @intCast(column_starts.len - 1);
    const starts = try gpa.alloc(u32, n + 1);
    errdefer gpa.free(starts);
    @memset(starts, 0);
    for (0..n) |column| for (rows[column_starts[column]..column_starts[column + 1]]) |row| if (row != column) {
        starts[column + 1] += 1;
        starts[row + 1] += 1;
    };
    for (1..n + 1) |at| starts[at] += starts[at - 1];
    const neighbours = try gpa.alloc(u32, starts[n]);
    errdefer gpa.free(neighbours);
    const cursor = try gpa.alloc(u32, n);
    defer gpa.free(cursor);
    @memcpy(cursor, starts[0..n]);
    for (0..n) |column| for (rows[column_starts[column]..column_starts[column + 1]]) |row| if (row != column) {
        neighbours[cursor[column]] = row;
        cursor[column] += 1;
        neighbours[cursor[row]] = @intCast(column);
        cursor[row] += 1;
    };
    // Drop repeats in place: writes never pass reads.
    const kept_for = cursor;
    @memset(kept_for, none);
    var written: u32 = 0;
    var start: u32 = 0;
    for (0..n) |vertex| {
        const end = starts[vertex + 1];
        starts[vertex] = written;
        for (start..end) |at| {
            const other = neighbours[at];
            if (kept_for[other] == vertex) continue;
            kept_for[other] = @intCast(vertex);
            neighbours[written] = other;
            written += 1;
        }
        start = end;
    }
    starts[n] = written;
    return .{ .starts = starts, .neighbours = neighbours };
}

/// METIS's `CompressGraph` on the sparse columns `columns`: columns whose
/// closed neighbourhoods among them are equal merge into one vertex, found
/// by sorting on the sum of the neighbourhood and the degree and comparing
/// equal keys; kept only when it leaves under 85% of the columns,
/// otherwise every column is its own vertex. Either way the result lists
/// the sparse columns only, renumbered.
fn compress(gpa: Allocator, symmetric: Adjacency, columns: []const u32) Allocator.Error!Working {
    const n: u32 = @intCast(symmetric.starts.len - 1);
    const size: u32 = @intCast(columns.len);
    const local = try gpa.alloc(u32, n);
    defer gpa.free(local);
    @memset(local, none);
    for (columns, 0..) |column, index| local[column] = @intCast(index);

    // Keys: each column's index plus its sparse neighbours', and its sparse degree.
    const Key = struct { sum: u64, degree: u32, vertex: u32 };
    const keys = try gpa.alloc(Key, size);
    defer gpa.free(keys);
    for (columns, keys, 0..) |column, *key, index| {
        key.* = .{ .sum = index, .degree = 0, .vertex = @intCast(index) };
        for (symmetric.adjacent(column)) |other| if (local[other] != none) {
            key.sum += local[other];
            key.degree += 1;
        };
    }
    std.sort.pdq(Key, keys, {}, struct {
        fn less(_: void, left: Key, right: Key) bool {
            if (left.sum != right.sum) return left.sum < right.sum;
            if (left.degree != right.degree) return left.degree < right.degree;
            return left.vertex < right.vertex;
        }
    }.less);

    // Groups in key order; `group_of` doubles as the mark of the group being compared.
    const group_of = try gpa.alloc(u32, size);
    defer gpa.free(group_of);
    const mark = try gpa.alloc(u32, size);
    defer gpa.free(mark);
    @memset(group_of, none);
    @memset(mark, none);
    const members = try gpa.alloc(u32, size);
    errdefer gpa.free(members);
    var groups: u32 = 0;
    var listed: u32 = 0;
    for (keys, 0..) |first, at| {
        if (group_of[first.vertex] != none) continue;
        mark[first.vertex] = @intCast(at);
        for (symmetric.adjacent(columns[first.vertex])) |other| if (local[other] != none) {
            mark[local[other]] = @intCast(at);
        };
        group_of[first.vertex] = groups;
        members[listed] = first.vertex;
        listed += 1;
        for (keys[at + 1 ..]) |second| {
            if (second.sum != first.sum or second.degree != first.degree) break;
            if (group_of[second.vertex] != none) continue;
            const equal = for (symmetric.adjacent(columns[second.vertex])) |other| {
                if (local[other] != none and mark[local[other]] != at) break false;
            } else true;
            if (!equal) continue;
            group_of[second.vertex] = groups;
            members[listed] = second.vertex;
            listed += 1;
        }
        groups += 1;
    }
    assert(listed == size);
    const compressed = @as(u64, groups) * 100 < @as(u64, size) * 85;
    if (!compressed) {
        groups = size;
        for (group_of, members, 0..) |*group, *member, index| {
            group.* = @intCast(index);
            member.* = @intCast(index);
        }
    }

    // Each group's members, by group, and its merged neighbour list.
    const member_starts = try gpa.alloc(u32, groups + 1);
    errdefer gpa.free(member_starts);
    @memset(member_starts, 0);
    for (group_of) |group| member_starts[group + 1] += 1;
    for (1..groups + 1) |at| member_starts[at] += member_starts[at - 1];
    const vertex_weights = try gpa.alloc(u32, groups);
    errdefer gpa.free(vertex_weights);
    for (vertex_weights, 0..) |*weight, group| weight.* = member_starts[group + 1] - member_starts[group];
    const starts = try gpa.alloc(u32, groups + 1);
    errdefer gpa.free(starts);
    var entries: usize = 0;
    for (0..groups) |group| entries += symmetric.adjacent(columns[members[member_starts[group]]]).len;
    const neighbours = try gpa.alloc(u32, entries);
    errdefer gpa.free(neighbours);
    @memset(mark, none);
    var written: u32 = 0;
    for (0..groups) |group| {
        starts[group] = written;
        mark[group] = @intCast(group);
        for (members[member_starts[group]..member_starts[group + 1]]) |member| {
            for (symmetric.adjacent(columns[member])) |other| {
                if (local[other] == none) continue;
                const target = group_of[local[other]];
                if (mark[target] == group) continue;
                mark[target] = @intCast(group);
                neighbours[written] = target;
                written += 1;
            }
        }
    }
    starts[groups] = written;
    assert(written <= entries);
    // Members back to columns.
    for (members) |*member| member.* = columns[member.*];
    return .{
        .adjacency = .{ .starts = starts, .neighbours = neighbours },
        .vertex_weights = vertex_weights,
        .member_starts = member_starts,
        .members = members,
        .compressed = compressed,
        .separators = if (2 * size > 3 * groups) 2 else 1,
    };
}

/// Orders `working_order`, a list of every working vertex, by nested
/// dissection: pending parts are (low, high) ranges of it, disjoint and
/// not empty, so at most `count` are pending at once.
fn dissect(gpa: Allocator, working: *const Working, working_order: []u32) Allocator.Error!void {
    const count = working.count();
    assert(working_order.len == count);
    const leaf_entries = @min(working.adjacency.neighbours.len, leaf_size * leaf_size);
    const words = try gpa.alloc(u32, 4 * @as(usize, count) + 2 * leaf_size + 1 + leaf_entries);
    defer gpa.free(words);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var parts: Parts = .{
        .working = working,
        .local = words[0..count],
        .queue = words[count .. 2 * count],
        .leaf_starts = words[4 * count ..][0 .. leaf_size + 1],
        .leaf_order = words[4 * count + leaf_size + 1 ..][0..leaf_size],
        .leaf_rows = words[4 * count + 2 * leaf_size + 1 ..][0..leaf_entries],
        .gpa = gpa,
        .arena = &arena,
    };
    @memset(parts.local, none);
    const stack = words[2 * count .. 4 * count];
    stack[0] = 0;
    stack[1] = count;
    var top: usize = 2;
    // Each part becomes final or splits into smaller parts and a separator,
    // or into its components: at most 2 count parts in all.
    var popped: u32 = 0;
    while (top > 0) : (popped += 1) {
        assert(popped < 2 * count);
        top -= 2;
        const low = stack[top];
        const high = stack[top + 1];
        assert(low < high);
        const part = working_order[low..high];
        if (high - low <= leaf_size) {
            try orderLeaf(&parts, part);
            continue;
        }
        top = try split(&parts, part, low, stack, top);
    }
    if (std.debug.runtime_safety) for (parts.local) |index| assert(index == none);
}

/// Orders `part` by minimum degree on its own graph.
fn orderLeaf(parts: *Parts, part: []u32) Allocator.Error!void {
    const size: u32 = @intCast(part.len);
    assert(size <= leaf_size);
    if (size == 1) return;
    parts.enter(part);
    defer parts.leave(part);
    var written: u32 = 0;
    parts.leaf_starts[0] = 0;
    for (part, 0..) |vertex, index| {
        for (parts.working.adjacency.adjacent(vertex)) |other| if (parts.local[other] != none) {
            parts.leaf_rows[written] = parts.local[other];
            written += 1;
        };
        parts.leaf_starts[index + 1] = written;
    }
    const leaf_order = parts.leaf_order[0..size];
    _ = try minimum_degree.order(parts.gpa, parts.leaf_starts[0 .. size + 1], parts.leaf_rows[0..written], leaf_order);
    for (leaf_order, 0..) |at, index| parts.queue[index] = part[at];
    @memcpy(part, parts.queue[0..size]);
}

/// Splits `part`, which starts at `low` of the order, and pushes the
/// pieces; returns the new stack top. Components when it is disconnected;
/// otherwise part A, part B, then the separator, or minimum degree when
/// the bisection leaves a part empty or a separator of more than half.
fn split(parts: *Parts, part: []u32, low: u32, stack: []u32, top_in: usize) Allocator.Error!usize {
    var top = top_in;
    const size: u32 = @intCast(part.len);
    defer _ = parts.arena.reset(.retain_capacity);
    const arena = parts.arena.allocator();
    const graph = try graphOf(parts, arena, part);

    const component = try arena.alloc(u32, size);
    const components = graph.components(component, parts.queue[0..size]);
    if (components > 1) {
        var at: u32 = 0;
        while (at < size) {
            const label = component[parts.queue[at]];
            const begin = at;
            while (at < size and component[parts.queue[at]] == label) at += 1;
            stack[top] = low + begin;
            stack[top + 1] = low + at;
            top += 2;
        }
        for (parts.queue[0..size], 0..) |index, slot| component[slot] = part[index];
        @memcpy(part, component);
        return top;
    }

    const sides = try arena.alloc(u8, size);
    const high: u64 = low + size;
    try bisection.bisect(arena, graph, sides, (high << 32 | low) *% 0x9e3779b97f4a7c15, parts.working.separators, parts.working.compressed);
    var counts = [3]u32{ 0, 0, 0 };
    for (sides) |side| counts[side] += 1;
    if (counts[graphs.side_a] == 0 or counts[graphs.side_b] == 0 or 2 * counts[graphs.in_separator] > size) {
        try orderLeafOrMinimumDegree(parts, part);
        return top;
    }
    var written: u32 = 0;
    inline for (.{ graphs.side_a, graphs.side_b, graphs.in_separator }) |wanted| for (part, sides) |vertex, side| if (side == wanted) {
        parts.queue[written] = vertex;
        written += 1;
    };
    assert(written == size);
    @memcpy(part, parts.queue[0..size]);
    stack[top] = low;
    stack[top + 1] = low + counts[graphs.side_a];
    stack[top + 2] = low + counts[graphs.side_a];
    stack[top + 3] = low + counts[graphs.side_a] + counts[graphs.side_b];
    return top + 4;
}

/// Minimum degree on a part no bisection splits well: its own graph's
/// pattern, built in the arena when it is larger than a leaf.
fn orderLeafOrMinimumDegree(parts: *Parts, part: []u32) Allocator.Error!void {
    if (part.len <= leaf_size) return orderLeaf(parts, part);
    const arena = parts.arena.allocator();
    const graph = try graphOf(parts, arena, part);
    const size: u32 = @intCast(part.len);
    const elimination = try arena.alloc(u32, size);
    _ = try minimum_degree.order(parts.gpa, graph.starts, graph.neighbours, elimination);
    for (elimination, 0..) |at, index| parts.queue[index] = part[at];
    @memcpy(part, parts.queue[0..size]);
}

/// The graph of `part`, numbered as `part` lists it: the working graph's
/// edges inside it, each weighing one, and its vertex weights.
fn graphOf(parts: *Parts, arena: Allocator, part: []const u32) Allocator.Error!Graph {
    const size: u32 = @intCast(part.len);
    parts.enter(part);
    defer parts.leave(part);
    const adjacency = parts.working.adjacency;
    var count: usize = 0;
    for (part) |vertex| {
        for (adjacency.adjacent(vertex)) |other| count += @intFromBool(parts.local[other] != none);
    }
    const graph: Graph = .{
        .starts = try arena.alloc(u32, size + 1),
        .neighbours = try arena.alloc(u32, count),
        .edge_weights = try arena.alloc(u32, count),
        .vertex_weights = try arena.alloc(u32, size),
    };
    @memset(graph.edge_weights, 1);
    var written: u32 = 0;
    for (part, 0..) |vertex, index| {
        graph.starts[index] = written;
        graph.vertex_weights[index] = parts.working.vertex_weights[vertex];
        for (adjacency.adjacent(vertex)) |other| if (parts.local[other] != none) {
            graph.neighbours[written] = parts.local[other];
            written += 1;
        };
    }
    graph.starts[size] = written;
    assert(written == count);
    return graph;
}

// ---- tests ----

const testing = std.testing;

test {
    _ = @import("heap.zig");
    _ = @import("coarsen.zig");
    _ = @import("separator.zig");
    _ = @import("initial.zig");
    _ = counting;
}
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

test "on k by k grids the pairs grow as n^(3/2), slower than minimum degree's, at two thirds of its depth" {
    // Oracle: the known asymptotic. Nested dissection on a planar grid of n = k^2
    // vertices needs Theta(n^(3/2)) pairs (George 1973; Lipton, Rose and Tarjan 1979), so
    // doubling k multiplies them by 8 once the separators dominate, where the natural
    // order's band multiplies them by 16 and minimum degree's grow faster than n^(3/2)
    // (measured here: 9.9 from k = 64 to 128). At k = 128 the separators do not dominate
    // yet: METIS 5 (pymetis) grows 7.7 here, and this partitioner 8.3 to 9.3 over five
    // seeds, so the bound is minimum degree's growth, not 8. The counts are the symbolic
    // step's, which its own test checks against a dense boolean elimination. Measured at
    // commit: 9.33, and depth 387 against 621 at k = 128.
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
    try testing.expect(growth[1] < growth[0]);
    try testing.expect(3 * depth[1][1] < 2 * depth[0][1]);
}

test "columns with equal closed neighbourhoods are compressed and stay consecutive" {
    // Oracle: the construction. Every vertex of a 20 by 20 grid is doubled into two
    // columns joined to each other and to both copies of each grid neighbour, so each
    // pair has one closed neighbourhood and compression halves the graph (past
    // METIS's 15%). The order is a permutation, and each pair's columns are
    // eliminated one right after the other, as an expanded compressed vertex is.
    const gpa = testing.allocator;
    const side = 20;
    const grid = try gridPattern(gpa, side, side, 1);
    defer gpa.free(grid.starts);
    defer gpa.free(grid.rows);
    const n = 2 * side * side;
    var rows: std.ArrayList(u32) = .empty;
    defer rows.deinit(gpa);
    var starts: [n + 1]u32 = undefined;
    for (0..n) |column| {
        starts[column] = @intCast(rows.items.len);
        const vertex = column / 2;
        for (grid.rows[grid.starts[vertex]..grid.starts[vertex + 1]]) |row| {
            try rows.append(gpa, 2 * row);
            try rows.append(gpa, 2 * row + 1);
        }
    }
    starts[n] = @intCast(rows.items.len);
    var elimination: [n]u32 = undefined;
    try order(gpa, &starts, rows.items, &elimination);
    var seen: [n]bool = @splat(false);
    for (elimination) |column| {
        try testing.expect(!seen[column]);
        seen[column] = true;
    }
    var step: usize = 0;
    while (step < n) : (step += 2) try testing.expectEqual(elimination[step] / 2, elimination[step + 1] / 2);
}

