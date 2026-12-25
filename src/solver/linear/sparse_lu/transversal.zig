//! The zero-free diagonal: a sparsity pattern in, the row each column
//! pivots on out, so that every pivot of the frozen sequence is a
//! structural nonzero. Modified nodal analysis leaves a voltage source's
//! branch row with no diagonal; the matching gives its column the node row
//! that holds the source's unit incidence, and that node's column the
//! branch row. The matching starts from every diagonal the pattern has,
//! and a column left without a row takes a shortest augmenting path, found
//! breadth first, so it moves the fewest diagonals that let it in: two
//! columns a grounded source, whatever order the nodes were declared in. A
//! depth-first path (MC21) wanders through a mesh and takes every node it
//! passes off the diagonal, where A + A^T orders fill badly: 0.7 s of run
//! became 32 to 39 s when the mesh's nodes were renumbered (DECISIONS SO1).
//! Cites: Duff, "On algorithms for obtaining a maximum transversal", ACM
//! Trans. Math. Softw. 7(3), 1981 (augmenting paths from a cheap assignment);
//! Hopcroft and Karp, SIAM J. Comput. 2(4), 1973 (shortest ones).
//!
//! Contents:
//! - `pub const Error`: why a pattern has no zero-free diagonal.
//! - `pub fn match(gpa: Allocator, column_starts: []const u32, rows: []const u32, row_of_column: []u32) (Allocator.Error || Error)!void`
//! - `pub fn augment(column_starts: []const u32, rows: []const u32, row_of_column: []u32, column_of_row: []u32, visited: []u32, reached_from: []u32, queue: []u32, start: u32) bool`: one column more into a matching.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

/// Why a pattern has no zero-free diagonal.
pub const Error = error{
    /// No assignment of rows to columns puts a structural nonzero on every
    /// pivot: the matrix is singular whatever its values.
    StructurallySingular,
};

/// Unassigned row or column.
const none: u32 = std.math.maxInt(u32);

/// Writes `row_of_column[c]`, a row whose entry in column `c` is a
/// structural nonzero, distinct for every column, starting from every
/// diagonal the pattern has. Scratch from `gpa`, freed before it returns.
/// O(n * nnz) in the worst case; a branch column of a circuit finds its row
/// one step away. Errors: `StructurallySingular`, with
/// `row_of_column` undefined.
/// Asserts that `column_starts` has one entry per column and one more, and
/// that every row is below the column count.
pub fn match(gpa: Allocator, column_starts: []const u32, rows: []const u32, row_of_column: []u32) (Allocator.Error || Error)!void {
    const n = row_of_column.len;
    assert(column_starts.len == n + 1);
    assert(rows.len == column_starts[n]);
    const scratch = try gpa.alloc(u32, 4 * n);
    defer gpa.free(scratch);
    const column_of_row = scratch[0..n];
    const visited = scratch[n .. 2 * n];
    const reached_from = scratch[2 * n .. 3 * n];
    const queue = scratch[3 * n ..];
    @memset(row_of_column, none);
    @memset(column_of_row, none);
    @memset(visited, none);

    for (0..n) |column| for (rows[column_starts[column]..column_starts[column + 1]]) |row| {
        assert(row < n);
        if (row != column) continue;
        row_of_column[column] = row;
        column_of_row[row] = @intCast(column);
    };
    for (0..n) |column| {
        if (row_of_column[column] != none) continue;
        if (!augment(column_starts, rows, row_of_column, column_of_row, visited, reached_from, queue, @intCast(column))) return error.StructurallySingular;
    }
    if (std.debug.runtime_safety) for (row_of_column, 0..) |row, column| {
        assert(row != none);
        assert(column_of_row[row] == column);
    };
}

/// Finds a shortest augmenting path from the unmatched column `start` to an
/// unmatched row, columns breadth first, and flips the matching along it.
/// Returns false when none exists. `visited` holds the last column whose
/// search reached each row, `reached_from` the column it was reached from,
/// `queue` the columns in the order reached. Each row is reached at most
/// once a search, so a search scans each entry at most once.
pub fn augment(column_starts: []const u32, rows: []const u32, row_of_column: []u32, column_of_row: []u32, visited: []u32, reached_from: []u32, queue: []u32, start: u32) bool {
    assert(row_of_column[start] == none);
    queue[0] = start;
    var queued: usize = 1;
    var next: usize = 0;
    while (next < queued) : (next += 1) {
        const column = queue[next];
        for (rows[column_starts[column]..column_starts[column + 1]]) |row| {
            if (visited[row] == start) continue;
            visited[row] = start;
            reached_from[row] = column;
            if (column_of_row[row] == none) {
                flip(row_of_column, column_of_row, reached_from, start, row);
                return true;
            }
            queue[queued] = column_of_row[row];
            queued += 1;
        }
    }
    return false;
}

// ---- private ----

/// Gives the unmatched row `last` to the column that reached it, that
/// column's row to the column that reached it, and so back to `start`.
fn flip(row_of_column: []u32, column_of_row: []u32, reached_from: []const u32, start: u32, last: u32) void {
    assert(column_of_row[last] == none);
    var row = last;
    for (0..row_of_column.len) |_| {
        const column = reached_from[row];
        const given_up = row_of_column[column];
        row_of_column[column] = row;
        column_of_row[row] = column;
        if (column == start) return;
        row = given_up;
    }
    unreachable; // a path holds each column once
}

// ---- tests ----

const testing = std.testing;

test match {
    // Oracle: a voltage source written by hand. Columns 0 and 1 are nodes with their
    // diagonals; column 2 is the source's branch, whose current enters node 0's row,
    // and row 2 is its equation, which reads node 0. The branch column must take row 0
    // and node 0's column the branch row; node 1 keeps its diagonal.
    const gpa = testing.allocator;
    // Column 0: rows 0, 1, 2. Column 1: rows 0, 1. Column 2: row 0.
    const column_starts = [_]u32{ 0, 3, 5, 6 };
    const rows = [_]u32{ 0, 1, 2, 0, 1, 0 };
    var row_of_column: [3]u32 = undefined;
    try match(gpa, &column_starts, &rows, &row_of_column);
    try testing.expectEqualSlices(u32, &.{ 2, 1, 0 }, &row_of_column);
}

test "each grounded source moves two pivots off the diagonal and no more, in 100 numberings of a mesh" {
    // Oracle: the least any matching can move. A grounded source's branch column holds one
    // node's row alone, and that node's column must then take another row: two columns off
    // the diagonal a source, whatever number the nodes and branches carry. A 12 by 12
    // resistor grid (each node its own diagonal and its neighbours') with a source on
    // three of its corners, its unknowns renumbered at random.
    const gpa = testing.allocator;
    const side = 12;
    const sources = 3;
    const n = side * side + sources;
    const corners = [sources]usize{ 0, side - 1, side * side - 1 };
    var prng: std.Random.DefaultPrng = .init(0x3e5b);
    const random = prng.random();
    for (0..100) |_| {
        var number: [n]u32 = undefined;
        for (&number, 0..) |*to, from| to.* = @intCast(from);
        random.shuffle(u32, &number);
        var present: [n * n]bool = @splat(false);
        for (0..side * side) |node| {
            const row, const column = .{ node / side, node % side };
            present[number[node] * n + number[node]] = true;
            for ([_]?usize{ if (row > 0) node - side else null, if (row + 1 < side) node + side else null, if (column > 0) node - 1 else null, if (column + 1 < side) node + 1 else null }) |neighbour| {
                if (neighbour) |other| present[number[node] * n + number[other]] = true;
            }
        }
        for (corners, side * side..) |node, branch| {
            present[number[node] * n + number[branch]] = true;
            present[number[branch] * n + number[node]] = true;
        }
        var column_starts: [n + 1]u32 = undefined;
        var rows: [n * n]u32 = undefined;
        var count: u32 = 0;
        for (0..n) |column| {
            column_starts[column] = count;
            for (0..n) |row| if (present[column * n + row]) {
                rows[count] = @intCast(row);
                count += 1;
            };
        }
        column_starts[n] = count;
        var row_of_column: [n]u32 = undefined;
        try match(gpa, &column_starts, rows[0..count], &row_of_column);
        var moved: usize = 0;
        for (row_of_column, 0..) |row, column| moved += @intFromBool(row != column);
        try testing.expectEqual(2 * sources, moved);
    }
}

test "a pattern with no zero-free diagonal is structurally singular" {
    // Oracle: two columns whose only entries share one row cannot both pivot (Hall's
    // condition fails), whatever the values.
    const gpa = testing.allocator;
    const column_starts = [_]u32{ 0, 1, 2, 4 };
    const rows = [_]u32{ 0, 0, 1, 2 };
    var row_of_column: [3]u32 = undefined;
    try testing.expectError(error.StructurallySingular, match(gpa, &column_starts, &rows, &row_of_column));
}

test "random patterns that hold a hidden permutation get a perfect matching" {
    // Oracle: each pattern is built around a random permutation, so a perfect matching
    // exists (Hall's condition holds); the result must be a permutation whose every
    // entry is in the pattern.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x7a5e);
    const random = prng.random();
    for (1..40) |size| {
        const n: u32 = @intCast(size);
        var hidden: [40]u32 = undefined;
        for (hidden[0..n], 0..) |*row, column| row.* = @intCast(column);
        random.shuffle(u32, hidden[0..n]);
        var present: [40 * 40]bool = @splat(false);
        for (0..n) |column| {
            present[column * n + hidden[column]] = true;
            for (0..n) |row| present[column * n + row] = present[column * n + row] or random.float(f64) < 0.08;
        }
        var column_starts: [41]u32 = undefined;
        var rows: [40 * 40]u32 = undefined;
        var count: u32 = 0;
        for (0..n) |column| {
            column_starts[column] = count;
            for (0..n) |row| if (present[column * n + row]) {
                rows[count] = @intCast(row);
                count += 1;
            };
        }
        column_starts[n] = count;
        var row_of_column: [40]u32 = undefined;
        try match(gpa, column_starts[0 .. n + 1], rows[0..count], row_of_column[0..n]);
        var taken: [40]bool = @splat(false);
        for (row_of_column[0..n], 0..) |row, column| {
            try testing.expect(present[column * n + row]);
            try testing.expect(!taken[row]);
            taken[row] = true;
        }
    }
}
