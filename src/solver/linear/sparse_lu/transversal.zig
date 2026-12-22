//! The zero-free diagonal: a sparsity pattern in, the row each column
//! pivots on out, so that every pivot of the frozen sequence is a
//! structural nonzero. Modified nodal analysis leaves a voltage source's
//! branch row with no diagonal; the matching gives its column the node row
//! that holds the source's unit incidence, and that node's column the
//! branch row. The matching starts from every diagonal the pattern has,
//! and a column left without a row takes a depth-first augmenting path,
//! which moves a diagonal only where that column has no other way in.
//! Cites: Duff, "On algorithms for obtaining a maximum transversal", ACM
//! Trans. Math. Softw. 7(3), 1981 (MC21: depth-first augmenting paths).
//!
//! Contents:
//! - `pub const Error`: why a pattern has no zero-free diagonal.
//! - `pub fn match(gpa: Allocator, column_starts: []const u32, rows: []const u32, row_of_column: []u32) (Allocator.Error || Error)!void`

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

/// The search stack of one augmenting path: the columns on it, the row
/// each left by, and how far each column's rows have been scanned.
const Path = struct { columns: []u32, rows: []u32, cursors: []u32 };

/// Writes `row_of_column[c]`, a row whose entry in column `c` is a
/// structural nonzero, distinct for every column, starting from every
/// diagonal the pattern has. Scratch from `gpa`, freed before it returns.
/// O(n * nnz) in the worst case; a branch column of a circuit finds its row
/// one or two steps away. Errors: `StructurallySingular`, with
/// `row_of_column` undefined.
/// Asserts that `column_starts` has one entry per column and one more, and
/// that every row is below the column count.
pub fn match(gpa: Allocator, column_starts: []const u32, rows: []const u32, row_of_column: []u32) (Allocator.Error || Error)!void {
    const n = row_of_column.len;
    assert(column_starts.len == n + 1);
    assert(rows.len == column_starts[n]);
    const scratch = try gpa.alloc(u32, 5 * n);
    defer gpa.free(scratch);
    const column_of_row = scratch[0..n];
    const visited = scratch[n .. 2 * n];
    const path_columns = scratch[2 * n .. 3 * n];
    const path_rows = scratch[3 * n .. 4 * n];
    const cursors = scratch[4 * n ..];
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
        const path: Path = .{ .columns = path_columns, .rows = path_rows, .cursors = cursors };
        if (!augment(column_starts, rows, row_of_column, column_of_row, visited, path, @intCast(column))) return error.StructurallySingular;
    }
    if (std.debug.runtime_safety) for (row_of_column, 0..) |row, column| {
        assert(row != none);
        assert(column_of_row[row] == column);
    };
}

// ---- private ----

/// Finds an augmenting path from the unmatched column `start` to an
/// unmatched row and flips the matching along it. Returns false when none
/// exists. Each row is visited at most once per search, so the stack stays
/// below the row count and the loop below `2 * nnz + n` passes.
fn augment(column_starts: []const u32, rows: []const u32, row_of_column: []u32, column_of_row: []u32, visited: []u32, path: Path, start: u32) bool {
    assert(row_of_column[start] == none);
    var depth: usize = 0;
    path.columns[0] = start;
    path.cursors[0] = column_starts[start];
    var passes: usize = 0;
    while (true) : (passes += 1) {
        assert(passes <= 2 * rows.len + row_of_column.len);
        const column = path.columns[depth];
        const descended = while (path.cursors[depth] < column_starts[column + 1]) {
            const row = rows[path.cursors[depth]];
            path.cursors[depth] += 1;
            if (visited[row] == start) continue;
            visited[row] = start;
            path.rows[depth] = row;
            if (column_of_row[row] == none) {
                // Each column on the path takes the row it left by; the
                // row each gave up goes to the column after it.
                for (path.columns[0 .. depth + 1], path.rows[0 .. depth + 1]) |on_path, taken| {
                    row_of_column[on_path] = taken;
                    column_of_row[taken] = on_path;
                }
                return true;
            }
            depth += 1;
            path.columns[depth] = column_of_row[row];
            path.cursors[depth] = column_starts[column_of_row[row]];
            break true;
        } else false;
        if (descended) continue;
        if (depth == 0) return false;
        depth -= 1;
    }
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
