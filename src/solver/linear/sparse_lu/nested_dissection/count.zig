//! The counts of an elimination order without its factor: a pattern and an
//! order in; the multiply-add pairs, the factor's nonzeros and the
//! elimination tree's height of the Cholesky factor of A + A^T out, in
//! O(nnz(L)) time and O(n) words. Each column's count below the diagonal is
//! the number of row subtrees that pass through it; the pairs are the sum
//! of their squares, which on a symmetric pattern are the LU pairs the
//! symbolic step counts (and bound them above on another). The planner
//! compares two orders this way before either factor's structure is built.
//! Cites: Liu, "The role of elimination trees in sparse factorization",
//! SIAM J. Matrix Anal. Appl. 11(1), 1990 (the tree by path compression,
//! row subtrees); round 4 `bigdesigns/lib.py` `exact_stats` (F as the sum
//! of squared column counts).
//!
//! Contents:
//! - `pub const Counts = struct`: what an order gives the symmetric factor.
//! - `pub fn countsOf(gpa: Allocator, column_starts: []const u32, rows: []const u32, elimination: []const u32) Allocator.Error!Counts`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const none = @import("graph.zig").none;

/// What an order gives the Cholesky factor of A + A^T.
pub const Counts = struct {
    /// Multiply-add pairs: the sum over columns of the square of the entries below the diagonal.
    pairs: u64,
    /// nnz(L + L^T), the diagonal once.
    nonzeros: u64,
    /// The elimination tree's height, in columns.
    depth: u32,
};

/// The counts of eliminating the columns of the pattern (`column_starts`,
/// `rows`; its diagonal is ignored) in the order `elimination`
/// (`elimination[k]` at step k). Scratch from `gpa`, 6 n words, freed before
/// it returns. Asserts that `elimination` is a permutation of the columns.
pub fn countsOf(gpa: Allocator, column_starts: []const u32, rows: []const u32, elimination: []const u32) Allocator.Error!Counts {
    const n: u32 = @intCast(elimination.len);
    assert(column_starts.len == @as(usize, n) + 1);
    assert(rows.len == column_starts[n]);
    const words = try gpa.alloc(u32, 6 * @as(usize, n));
    defer gpa.free(words);
    const step_of = words[0..n];
    const parent = words[n .. 2 * n];
    const ancestor = words[2 * n .. 3 * n];
    const mark = words[3 * n .. 4 * n];
    const below = words[4 * n .. 5 * n];
    const row_starts = words[5 * n .. 6 * n];
    @memset(step_of, none);
    for (elimination, 0..) |column, step| {
        assert(step_of[column] == none);
        step_of[column] = @intCast(step);
    }

    // A + A^T is walked as each column's rows and, through `transposed`, the
    // columns that hold it as a row: the rows of A^T, by counting.
    const transposed = try gpa.alloc(u32, rows.len);
    defer gpa.free(transposed);
    @memset(row_starts, 0);
    for (rows) |row| {
        if (row + 1 < n) row_starts[row + 1] += 1;
    }
    for (1..n) |at| row_starts[at] += row_starts[at - 1];
    @memcpy(mark, row_starts);
    for (0..n) |column| for (rows[column_starts[column]..column_starts[column + 1]]) |row| {
        transposed[mark[row]] = @intCast(column);
        mark[row] += 1;
    };
    const Neighbours = struct {
        column_starts: []const u32,
        rows: []const u32,
        row_starts: []const u32,
        transposed: []const u32,
        n: u32,

        fn of(graph: @This(), column: u32, half: u1) []const u32 {
            if (half == 0) return graph.rows[graph.column_starts[column]..graph.column_starts[column + 1]];
            const end = if (column + 1 < graph.n) graph.row_starts[column + 1] else @as(u32, @intCast(graph.transposed.len));
            return graph.transposed[graph.row_starts[column]..end];
        }
    };
    const graph: Neighbours = .{ .column_starts = column_starts, .rows = rows, .row_starts = row_starts, .transposed = transposed, .n = n };

    // The elimination tree, by path compression over each column's earlier neighbours.
    @memset(parent, none);
    @memset(ancestor, none);
    for (elimination, 0..) |column, step| for ([_]u1{ 0, 1 }) |half| for (graph.of(column, half)) |other| {
        var at = step_of[other];
        if (at >= step) continue;
        while (ancestor[at] != none and ancestor[at] != step) {
            const next = ancestor[at];
            ancestor[at] = @intCast(step);
            at = next;
        }
        if (ancestor[at] == none) {
            ancestor[at] = @intCast(step);
            parent[at] = @intCast(step);
        }
    };

    // Row k's subtree: from each earlier neighbour up to the first column already marked for k.
    @memset(mark, none);
    @memset(below, 0);
    for (elimination, 0..) |column, step| {
        mark[step] = @intCast(step);
        for ([_]u1{ 0, 1 }) |half| for (graph.of(column, half)) |other| {
            var at = step_of[other];
            if (at >= step) continue;
            while (mark[at] != step) : (at = parent[at]) {
                mark[at] = @intCast(step);
                below[at] += 1;
            }
        };
    }

    var counts: Counts = .{ .pairs = 0, .nonzeros = n, .depth = 0 };
    // Heights in step order: a child's step is below its parent's.
    const height = mark;
    @memset(height, 1);
    for (0..n) |step| {
        const count: u64 = below[step];
        counts.pairs += count * count;
        counts.nonzeros += 2 * count;
        counts.depth = @max(counts.depth, height[step]);
        if (parent[step] != none) height[parent[step]] = @max(height[parent[step]], height[step] + 1);
    }
    assert(counts.nonzeros >= n);
    return counts;
}

// ---- tests ----

test "the counts of an order are the elimination game's" {
    // Oracle: `tests/fixtures/fill_pairs.py`'s elimination game on the 16 by 16
    // five-point grid in its natural order, 60,335 pairs, given here as an unsymmetric
    // pattern (each edge once, in the upper triangle only), so A + A^T must be formed;
    // and a 4-vertex arrow eliminated hub first (3 squared pairs, 3 + 2 + 1 fill
    // columns, a chain of 4) and hub last (no fill, depth 2).
    const gpa = std.testing.allocator;
    const side = 16;
    var starts: [side * side + 1]u32 = undefined;
    var rows: std.ArrayList(u32) = .empty;
    defer rows.deinit(gpa);
    for (0..side * side) |vertex| {
        starts[vertex] = @intCast(rows.items.len);
        if (vertex % side + 1 < side) try rows.append(gpa, @intCast(vertex + 1));
        if (vertex + side < side * side) try rows.append(gpa, @intCast(vertex + side));
    }
    starts[side * side] = @intCast(rows.items.len);
    var natural: [side * side]u32 = undefined;
    for (&natural, 0..) |*column, step| column.* = @intCast(step);
    const grid = try countsOf(gpa, &starts, rows.items, &natural);
    try std.testing.expectEqual(@as(u64, 60_335), grid.pairs);

    const arrow_starts = [_]u32{ 0, 3, 3, 3, 3 };
    const arrow_rows = [_]u32{ 1, 2, 3 };
    const hub_first = try countsOf(gpa, &arrow_starts, &arrow_rows, &.{ 0, 1, 2, 3 });
    try std.testing.expectEqual(@as(u64, 9 + 4 + 1), hub_first.pairs);
    try std.testing.expectEqual(@as(u32, 4), hub_first.depth);
    const hub_last = try countsOf(gpa, &arrow_starts, &arrow_rows, &.{ 1, 2, 3, 0 });
    try std.testing.expectEqual(@as(u64, 3), hub_last.pairs);
    try std.testing.expectEqual(@as(u64, 4 + 6), hub_last.nonzeros);
    try std.testing.expectEqual(@as(u32, 2), hub_last.depth);
}
