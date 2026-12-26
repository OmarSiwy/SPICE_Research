//! One small dense system solved once, by Gaussian elimination with partial pivoting: a shooting update, a wave's block, an island's
//! determinant; and the sparse factor's oracle in its tests, for it shares no code with it.
//! Cites: Golub and Van Loan, Matrix Computations, algorithm 3.4.1 (outer-product elimination, the row swap over every column);
//! docs/DECISIONS.md W2.
//!
//! Contents:
//! - `pub fn solveDense(order: usize, matrix: []f64, rhs: []f64) error{Singular}!f64`: one small row-major system in place.

const std = @import("std");
const assert = std.debug.assert;

/// Solves `matrix x = rhs` in place (`rhs` becomes `x`) by Gaussian
/// elimination with partial pivoting, and returns the sign of its determinant; `matrix` is row-major and destroyed.
/// Errors: `Singular` when a column has no non-zero finite pivot or the
/// solution is not finite, `rhs` then undefined. Cost: `n^3 / 3`
/// multiply-adds; for one small system that is solved once (a shooting
/// update, a wave's block), not a lane batch.
/// Asserts the sizes.
pub fn solveDense(order: usize, matrix: []f64, rhs: []f64) error{Singular}!f64 {
    assert(matrix.len == order * order);
    assert(rhs.len == order);
    var sign: f64 = 1;
    for (0..order) |k| {
        var pivot = k;
        for (k + 1..order) |row| {
            if (@abs(matrix[row * order + k]) > @abs(matrix[pivot * order + k])) pivot = row;
        }
        const value = matrix[pivot * order + k];
        if (value == 0 or !std.math.isFinite(value)) return error.Singular;
        if (pivot != k) {
            for (0..order) |column| std.mem.swap(f64, &matrix[k * order + column], &matrix[pivot * order + column]);
            std.mem.swap(f64, &rhs[k], &rhs[pivot]);
            sign = -sign;
        }
        sign *= std.math.sign(value);
        for (k + 1..order) |row| {
            const multiplier = matrix[row * order + k] / value;
            if (multiplier == 0) continue;
            for (k..order) |column| matrix[row * order + column] -= multiplier * matrix[k * order + column];
            rhs[row] -= multiplier * rhs[k];
        }
    }
    var k = order;
    while (k > 0) {
        k -= 1;
        var sum = rhs[k];
        for (k + 1..order) |column| sum -= matrix[k * order + column] * rhs[column];
        rhs[k] = sum / matrix[k * order + k];
    }
    for (rhs) |value| if (!std.math.isFinite(value)) return error.Singular;
    return sign;
}

// ---- tests ----

const testing = std.testing;

test "a hand-worked system that needs two row swaps" {
    // Oracle: worked by hand. A = [0 1 1; 2 4 -2; 0 3 15], b = [4 2 36] has x = [-1 2 2];
    // column 0 takes row 1 as pivot and column 1 takes row 2: two swaps. Its determinant is -24.
    var matrix = [_]f64{ 0, 1, 1, 2, 4, -2, 0, 3, 15 };
    var rhs = [_]f64{ 4, 2, 36 };
    try testing.expectEqual(@as(f64, -1), try solveDense(3, &matrix, &rhs));
    for ([_]f64{ -1, 2, 2 }, rhs) |want, got| try testing.expectApproxEqAbs(want, got, 1e-14);
}

test "a matrix with a zero column is singular, and so is a NaN" {
    // Oracle: the negative space of the pivot test, by construction.
    var zero_column = [4]f64{ 1, 0, 2, 0 };
    var rhs = [2]f64{ 1, 1 };
    try testing.expectError(error.Singular, solveDense(2, &zero_column, &rhs));
    var not_finite = [4]f64{ std.math.nan(f64), 1, 1, 1 };
    try testing.expectError(error.Singular, solveDense(2, &not_finite, &rhs));
}
