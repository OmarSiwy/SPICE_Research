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
//! - `pub const Moved = enum(u8)`: how an orbit follows the last step of its start.
//! - `pub const kept_max`: the most bytes of sensitivities a lane keeps for it.
//! - `pub fn movedBy(asked: ?Moved, unknowns: usize, steps: u32) Moved`
//! - `pub fn drivenStep(n: usize, monodromy: []const f64, mismatch: []const f64, matrix: []f64, delta: []f64) Error!void`
//! - `pub fn autonomousStep(n: usize, monodromy: []const f64, period_column: []const f64, mismatch: []const f64, phase: Phase, matrix: []f64, delta: []f64) Error!f64`

const std = @import("std");
const assert = std.debug.assert;
const solveDense = @import("../linear/dense_lu.zig").solveDense;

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

/// How the published orbit follows the last step of its start and period:
/// every point along its own sensitivities, kept at every step, or one more
/// period run from the moved start, without any. Both leave an error of
/// second order in that step (DECISIONS SC10).
pub const Moved = enum(u8) { by_sensitivities, by_period };

/// The most bytes of kept sensitivities one lane takes. A batch multiplies
/// it by its lanes; past it a step's column solves outweigh another period.
pub const kept_max = 8 << 20;

/// How a lane of `unknowns` unknowns and `steps` steps moves its orbit: as
/// `asked`, or (null) along its sensitivities while they fit in `kept_max`.
/// A column a period is counted whether the lane has one or not, so that the
/// lanes beside it in a batch do not decide. Asserts at least one of each.
pub fn movedBy(asked: ?Moved, unknowns: usize, steps: u32) Moved {
    assert(unknowns >= 1);
    assert(steps >= 1);
    const bytes = @sizeOf(f64) * unknowns * (unknowns + 1) * (@as(usize, steps) + 1);
    return asked orelse if (bytes <= kept_max) .by_sensitivities else .by_period;
}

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
    _ = try solveDense(n, matrix, delta);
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
    _ = try solveDense(order, matrix, delta);
    return delta[n];
}


// ---- tests ----

const testing = std.testing;

test movedBy {
    // Oracle: the bytes by hand, 8 n (n + 1) (steps + 1) against 8,388,608: at 100 steps
    // 101 unknowns take 8,324,016 and 102 take 8,488,848; what a row asks for goes first.
    try testing.expectEqual(.by_sensitivities, movedBy(null, 101, 100));
    try testing.expectEqual(.by_period, movedBy(null, 102, 100));
    try testing.expectEqual(.by_period, movedBy(null, unknowns_max, 1));
    try testing.expectEqual(.by_sensitivities, movedBy(.by_sensitivities, 102, 100));
    try testing.expectEqual(.by_period, movedBy(.by_period, 1, 1));
}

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
