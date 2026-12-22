//! The order that makes a thin factor shallow: rounds of independent sets.
//! A structure in (a zero-free diagonal's matched pattern); an elimination
//! order out in which every round eliminates vertices no two of which are
//! neighbours, each of degree within one of the least, so that all of a
//! round's rows can be eliminated at once. On a path this is cyclic
//! reduction: 1,089 dependent steps under minimum degree become 11 levels,
//! for four times the multiply-adds, which the lane factor (`lanes.zig`)
//! takes eight at a time. It fills badly on a mesh, so the caller asks for
//! it only where minimum degree's own counts say the structure is thin.
//! Cites: Liu, "Modification of the minimum-degree algorithm by multiple
//! elimination", ACM Trans. Math. Softw. 11(2), 1985; research round 5,
//! `solver/REPORT.md` S1 and S6; docs/DECISIONS.md SO5.
//!
//! Contents:
//! - `pub fn order(gpa: Allocator, column_starts: []const u32, rows: []const u32, elimination: []u32) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const take = @import("core").take;

/// How far above the least degree a round still takes a vertex.
const degree_slack = 1;

/// The most neighbours a vertex of a wire or a cell has. One with more is a
/// rail: the search along the wires does not pass through it, or every
/// stage on it would be one step from every other.
const wire_degree_max = 16;

/// The graph under elimination: each vertex's neighbours as a span of
/// `pool`, moved to the end with room to spare when it outgrows its span.
const Graph = struct {
    start: []u32,
    degree: []u32,
    room: []u32,
    pool: std.ArrayList(u32),

    fn neighbours(graph: *const Graph, vertex: u32) []u32 {
        return graph.pool.items[graph.start[vertex]..][0..graph.degree[vertex]];
    }
};

/// Writes `elimination[k]`, the column eliminated at step `k`: rounds of
/// independent sets on the pattern's A + A^T (the diagonal is ignored).
/// Vertices of a round are taken by degree, then in the order a search along
/// the wires meets them, so that alike rows read their neighbours in one
/// order whatever the caller called them: with ties by number the lane
/// factor of an RC chain cost up to twice as much under another numbering. Scratch from
/// `gpa`, freed before it returns. O(fill) time on a thin structure.
/// Asserts that `column_starts` has one entry per column and one more and
/// that every row is below the column count.
pub fn order(gpa: Allocator, column_starts: []const u32, rows: []const u32, elimination: []u32) Allocator.Error!void {
    const n = elimination.len;
    assert(column_starts.len == n + 1);
    assert(rows.len == column_starts[n]);
    const words = try gpa.alloc(u32, 7 * n);
    defer gpa.free(words);
    var rest = words;
    var graph: Graph = .{ .start = take(&rest, n), .degree = take(&rest, n), .room = take(&rest, n), .pool = .empty };
    defer graph.pool.deinit(gpa);
    // The last pass that touched each vertex, and the last round a taken neighbour barred it from.
    const mark = take(&rest, n);
    const barred = take(&rest, n);
    const live = take(&rest, n);
    const merged = take(&rest, n);
    @memset(mark, 0);
    @memset(barred, 0);
    try symmetrize(gpa, &graph, column_starts, rows, mark);
    alongWires(&graph, live, merged);

    var live_count = n;
    var step: usize = 0;
    var pass: u32 = @intCast(n);
    var round: u32 = 0;
    // Each round takes at least the first vertex of least degree.
    while (live_count > 0) {
        round += 1;
        assert(round <= n);
        const first = step;
        var least: u32 = std.math.maxInt(u32);
        for (live[0..live_count]) |vertex| least = @min(least, graph.degree[vertex]);
        for (least..least + degree_slack + 1) |degree| for (live[0..live_count]) |vertex| {
            if (graph.degree[vertex] != degree or barred[vertex] == round) continue;
            for (graph.neighbours(vertex)) |neighbour| barred[neighbour] = round;
            barred[vertex] = round;
            elimination[step] = vertex;
            step += 1;
        };
        assert(step > first);
        for (elimination[first..step]) |vertex| {
            try eliminate(gpa, &graph, vertex, mark, &pass, merged);
            graph.degree[vertex] = std.math.maxInt(u32);
        }
        var kept: usize = 0;
        for (live[0..live_count]) |vertex| {
            live[kept] = vertex;
            kept += @intFromBool(graph.degree[vertex] != std.math.maxInt(u32));
        }
        assert(live_count - kept == step - first);
        live_count = kept;
    }
    assert(step == n);
}

// ---- private ----

/// The graph of A + A^T without its diagonal, each neighbour once.
fn symmetrize(gpa: Allocator, graph: *Graph, column_starts: []const u32, rows: []const u32, mark: []u32) Allocator.Error!void {
    const n = graph.start.len;
    @memset(graph.room, 0);
    for (0..n) |column| for (rows[column_starts[column]..column_starts[column + 1]]) |row| {
        assert(row < n);
        if (row == column) continue;
        graph.room[column] += 1;
        graph.room[row] += 1;
    };
    var top: u32 = 0;
    for (graph.start, graph.room) |*start, room| {
        start.* = top;
        top += room;
    }
    try graph.pool.ensureTotalCapacity(gpa, 2 * @as(usize, top));
    graph.pool.items.len = top;
    @memset(graph.degree, 0);
    for (0..n) |column| for (rows[column_starts[column]..column_starts[column + 1]]) |row| {
        if (row == column) continue;
        graph.pool.items[graph.start[column] + graph.degree[column]] = row;
        graph.degree[column] += 1;
        graph.pool.items[graph.start[row] + graph.degree[row]] = @intCast(column);
        graph.degree[row] += 1;
    };
    for (0..n) |vertex| {
        var kept: u32 = 0;
        const list = graph.neighbours(@intCast(vertex));
        for (list) |neighbour| {
            if (mark[neighbour] == vertex + 1) continue;
            mark[neighbour] = @intCast(vertex + 1);
            list[kept] = neighbour;
            kept += 1;
        }
        graph.degree[vertex] = kept;
    }
}

/// Writes the vertices to `sequence` in the order a breadth-first search
/// meets them, rails left out and appended last. The search runs twice: the
/// second starts where the first ended, at an end of its last wire. `seen`
/// is scratch of one word a vertex. O(entries) time.
fn alongWires(graph: *const Graph, sequence: []u32, seen: []u32) void {
    const n = sequence.len;
    var start: ?u32 = null;
    for (0..n) |vertex| {
        if (graph.degree[vertex] > wire_degree_max) continue;
        if (start == null or graph.degree[vertex] < graph.degree[start.?]) start = @intCast(vertex);
    }
    for (0..2) |_| {
        for (seen, graph.degree) |*mark, degree| mark.* = @intFromBool(degree > wire_degree_max);
        var count: usize = 0;
        var head: usize = 0;
        var lowest: usize = 0;
        var root = start;
        while (root) |from| {
            seen[from] = 1;
            sequence[count] = from;
            count += 1;
            while (head < count) : (head += 1) for (graph.neighbours(sequence[head])) |neighbour| {
                if (seen[neighbour] == 1) continue;
                seen[neighbour] = 1;
                sequence[count] = neighbour;
                count += 1;
            };
            while (lowest < n and seen[lowest] == 1) lowest += 1;
            root = if (lowest < n) @intCast(lowest) else null;
        }
        if (count > 0) start = sequence[count - 1];
        for (graph.degree, 0..) |degree, vertex| if (degree > wire_degree_max) {
            sequence[count] = @intCast(vertex);
            count += 1;
        };
        assert(count == n);
    }
}

/// Takes `vertex` out of the graph and joins its neighbours to each other.
/// `mark` holds the last pass that saw each vertex, `pass` the last one
/// used; `merged` is scratch of one word a vertex.
fn eliminate(gpa: Allocator, graph: *Graph, vertex: u32, mark: []u32, pass: *u32, merged: []u32) Allocator.Error!void {
    const degree = graph.degree[vertex];
    for (0..degree) |at| {
        const neighbour = graph.neighbours(vertex)[at];
        pass.* += 1;
        var count: u32 = 0;
        mark[neighbour] = pass.*;
        mark[vertex] = pass.*;
        // Its own neighbours, `vertex` left out, then those it gains.
        for ([_][]const u32{ graph.neighbours(neighbour), graph.neighbours(vertex) }) |list| for (list) |other| {
            merged[count] = other;
            count += @intFromBool(mark[other] != pass.*);
            mark[other] = pass.*;
        };
        if (count > graph.room[neighbour]) {
            const room = 2 * count;
            graph.start[neighbour] = @intCast(graph.pool.items.len);
            graph.room[neighbour] = room;
            _ = try graph.pool.addManyAsSlice(gpa, room);
        }
        graph.degree[neighbour] = count;
        @memcpy(graph.neighbours(neighbour), merged[0..count]);
    }
}

// ---- tests ----

const testing = std.testing;

test "a path is ordered as cyclic reduction, and random trees with chords give a permutation" {
    // Oracle. (1) By hand: a path of 15 vertices: the ends have degree 1 and the rest 2, so
    // round one takes the ends first and then every other vertex, 8 in all; what is left is
    // a path of 7, then 3, then 1. Which end leads is the search's. (2) Every vertex is taken once.
    // That the rounds are independent is the lane plan's own check (`lanes.zig`).
    const gpa = testing.allocator;
    var starts: [16]u32 = undefined;
    var rows: [45]u32 = undefined;
    var filled: u32 = 0;
    for (0..15) |vertex| {
        starts[vertex] = filled;
        for ([_]?usize{ if (vertex > 0) vertex - 1 else null, vertex, if (vertex < 14) vertex + 1 else null }) |maybe| if (maybe) |row| {
            rows[filled] = @intCast(row);
            filled += 1;
        };
    }
    starts[15] = filled;
    var path: [15]u32 = undefined;
    try order(gpa, &starts, rows[0..filled], &path);
    if (path[0] != 0) for (&path) |*vertex| {
        vertex.* = 14 - vertex.*;
    };
    try testing.expectEqualSlices(u32, &.{ 0, 14, 2, 4, 6, 8, 10, 12 }, path[0..8]);
    try testing.expectEqualSlices(u32, &.{ 1, 13, 5, 9 }, path[8..12]);
    try testing.expectEqualSlices(u32, &.{ 3, 11, 7 }, path[12..]);

    var prng: std.Random.DefaultPrng = .init(0x1d5e);
    const random = prng.random();
    const n = 60;
    for (0..20) |_| {
        var present: [n * n]bool = @splat(false);
        for (0..n) |vertex| present[vertex * n + vertex] = true;
        // A tree and a few chords: thin, as wires are.
        for (1..n) |vertex| {
            const up = random.uintLessThan(usize, vertex);
            present[vertex * n + up] = true;
            if (random.boolean()) present[up * n + vertex] = true;
        }
        for (0..6) |_| present[random.uintLessThan(usize, n) * n + random.uintLessThan(usize, n)] = true;
        var column_starts: [n + 1]u32 = undefined;
        var entries: [n * n]u32 = undefined;
        var count: u32 = 0;
        for (0..n) |column| {
            column_starts[column] = count;
            for (0..n) |row| if (present[row * n + column]) {
                entries[count] = @intCast(row);
                count += 1;
            };
        }
        column_starts[n] = count;
        var elimination: [n]u32 = undefined;
        try order(gpa, &column_starts, entries[0..count], &elimination);
        var seen: [n]bool = @splat(false);
        for (elimination) |vertex| {
            try testing.expect(!seen[vertex]);
            seen[vertex] = true;
        }
    }
}
