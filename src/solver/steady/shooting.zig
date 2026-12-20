//! The shooting-Newton update of a periodic steady state, one lane at a
//! time: the monodromy matrix `M = d x(T) / d x(0)` of one period of the
//! flow, the mismatch `x(T) - x(0)` and, for an autonomous circuit, the
//! end state's derivative with respect to the period and the phase
//! condition in; the change of the start state (and of the period) out.
//! Driven: `(M - I) dx = -(x(T) - x(0))`. Autonomous: the period is one
//! more unknown and one more equation pins the phase, `x(0)[p] = level`:
//! `[M - I, dx(T)/dT; e_p^T, 0] [dx; dT] = -[x(T) - x(0); x(0)[p] - level]`.
//! Dense: the matrix is `n` by `n` (one column per unknown), solved by
//! Gaussian elimination with partial pivoting; the monodromy comes from
//! the step sensitivities the flow carries (the analysis's work).
//! Cites: circuit-sim-by-hand `analyses/08-shooting-pss-and-oscillators.md`
//! sections 1 (shooting-Newton, `M` as the product of the step maps) and 3
//! (the period as an unknown, the phase condition `i_L(0) = 0`, the
//! Jacobian's column `x'(T)`); Golub and Van Loan, Matrix Computations,
//! algorithm 3.4.1 (partial pivoting); Aprille and Trick, Proc. IEEE 60(1),
//! 1972.
//!
//! Contents:
//! - `pub const unknowns_max`: the largest state a dense update takes.
//! - `pub const Error`: why no update came out.
//! - `pub const Phase = struct`: the phase condition `x(0)[entry] = level`.
//! - `pub fn drivenStep(n: usize, monodromy: []const f64, mismatch: []const f64, matrix: []f64, delta: []f64) Error!void`
//! - `pub fn autonomousStep(n: usize, monodromy: []const f64, period_column: []const f64, mismatch: []const f64, phase: Phase, matrix: []f64, delta: []f64) Error!f64`
//! - `pub fn solveDense(order: usize, matrix: []f64, rhs: []f64) Error!void`

const std = @import("std");
const assert = std.debug.assert;

/// The largest state a dense update takes: 2,000 unknowns is 32 MB of
/// matrix and 2.7e9 multiply-adds per update; past it a shooting run needs
/// matrix-free GMRES on `M - I`, which is not built.
pub const unknowns_max = 2000;

/// Why no update came out.
pub const Error = error{
    /// The Newton matrix has no usable pivot: `M` has a multiplier at 1 the
    /// phase condition does not pin (a driven circuit with a free time
    /// shift), or the mismatch is not finite.
    Singular,
};

/// The phase condition of an autonomous circuit: the start state's
/// unknown `entry` stands at `level`.
pub const Phase = struct { entry: u32, level: f64 };

/// The change `delta` of a driven circuit's start state:
/// `(M - I) delta = -mismatch`. `monodromy` is row-major, `matrix` its
/// scratch of `n^2` values. Errors: `Singular`, with `delta` undefined.
/// Asserts `1 <= n <= unknowns_max` and the slices' sizes.
pub fn drivenStep(n: usize, monodromy: []const f64, mismatch: []const f64, matrix: []f64, delta: []f64) Error!void {
    assert(n >= 1);
    assert(n <= unknowns_max);
    assert(monodromy.len == n * n);
    assert(matrix.len == n * n);
    assert(mismatch.len == n);
    assert(delta.len == n);
    @memcpy(matrix, monodromy);
    for (0..n) |i| matrix[i * n + i] -= 1;
    for (delta, mismatch) |*d, r| d.* = -r;
    try solveDense(n, matrix, delta);
}

/// The change `delta` of an autonomous circuit's start state and,
/// returned, of its period: the bordered system with `period_column =
/// dx(T)/dT` and the phase row. `matrix` is scratch of `(n + 1)^2` values,
/// `delta` holds `n + 1` (the last is the period's change too). Errors:
/// `Singular`. Asserts the sizes and a phase entry inside the state.
pub fn autonomousStep(n: usize, monodromy: []const f64, period_column: []const f64, mismatch: []const f64, phase: Phase, matrix: []f64, delta: []f64) Error!f64 {
    assert(n >= 1);
    assert(n + 1 <= unknowns_max);
    assert(monodromy.len == n * n);
    assert(period_column.len == n);
    assert(phase.entry < n);
    assert(matrix.len == (n + 1) * (n + 1));
    assert(delta.len == n + 1);
    const order = n + 1;
    @memset(matrix, 0);
    for (0..n) |i| {
        @memcpy(matrix[i * order ..][0..n], monodromy[i * n ..][0..n]);
        matrix[i * order + i] -= 1;
        matrix[i * order + n] = period_column[i];
        delta[i] = -mismatch[i];
    }
    matrix[n * order + phase.entry] = 1;
    delta[n] = 0;
    try solveDense(order, matrix, delta);
    return delta[n];
}

/// Solves `matrix x = rhs` in place (`rhs` becomes `x`) by Gaussian
/// elimination with partial pivoting; `matrix` is row-major and destroyed.
/// Errors: `Singular` when a column has no non-zero finite pivot.
/// Asserts the sizes.
pub fn solveDense(order: usize, matrix: []f64, rhs: []f64) Error!void {
    assert(matrix.len == order * order);
    assert(rhs.len == order);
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
        }
        for (k + 1..order) |row| {
            const factor = matrix[row * order + k] / value;
            if (factor == 0) continue;
            for (k..order) |column| matrix[row * order + column] -= factor * matrix[k * order + column];
            rhs[row] -= factor * rhs[k];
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
}

// ---- tests ----

const testing = std.testing;

test "the driven update is the collection's iteration 0 by hand" {
    // Oracle: analyses/08 section 2 works iteration 0 by hand from M and R:
    // delta = (-0.4497763 V, -3.727304 mA). The inputs are the section's printed
    // values, so the check is to its printed digits.
    const monodromy = [4]f64{ -0.0071888, 3.7738890, -3.98128e-4, -0.0399781 };
    const mismatch = [2]f64{ -0.4389432, -4.0553833e-3 };
    var matrix: [4]f64 = undefined;
    var delta: [2]f64 = undefined;
    try drivenStep(2, &monodromy, &mismatch, &matrix, &delta);
    try testing.expectApproxEqAbs(@as(f64, -0.4497763), delta[0], 2e-7);
    try testing.expectApproxEqAbs(@as(f64, -3.727304e-3), delta[1], 2e-9);
}

test "the autonomous update is the collection's oscillator iteration 0 by hand" {
    // Oracle: analyses/08 section 3: unknowns (v0, T) with the phase condition
    // i_L(0) = 0. Its two equations are the bordered system's rows for v and i_L with
    // the i_L column dropped (i_L(0) is pinned), so the bordered solve must give the
    // printed delta = (0.25905011 V, 4.7958225e-8 s) and no change of i_L(0).
    const monodromy = [4]f64{ 0.7028705, -0.7233551, 1.8639943e-5, 1.0961722 };
    const end_rate = [2]f64{ 246.01728, 876.95964 };
    const mismatch = [2]f64{ 0.07695964, -4.688611e-5 };
    var matrix: [9]f64 = undefined;
    var delta: [3]f64 = undefined;
    const period = try autonomousStep(2, &monodromy, &end_rate, &mismatch, .{ .entry = 1, .level = 0 }, &matrix, &delta);
    try testing.expectApproxEqAbs(@as(f64, 0.25905011), delta[0], 2e-7);
    try testing.expectApproxEqAbs(@as(f64, 0), delta[1], 1e-18);
    try testing.expectApproxEqAbs(@as(f64, 4.7958225e-8), period, 2e-14);
}

test "a matrix with a zero column is singular, and so is a NaN" {
    // Oracle: the negative space of the pivot test, by construction.
    var zero_column = [4]f64{ 1, 0, 2, 0 };
    var rhs = [2]f64{ 1, 1 };
    try testing.expectError(error.Singular, solveDense(2, &zero_column, &rhs));
    var not_finite = [4]f64{ std.math.nan(f64), 1, 1, 1 };
    try testing.expectError(error.Singular, solveDense(2, &not_finite, &rhs));
}
