//! Known-gap checks of the linear purpose: the torn-Krylov solver
//! (registered item 5) and the exact-product front kernel (B3, a hook for
//! FP64-poor cards, no registered item). Each check is the test that will hold once its
//! body lands; while it is a stub the check fails with the stub's error.
//! Nested dissection's check passed and moved beside its body
//! (`src/solver/linear/sparse_lu/nested_dissection/root.zig`).
//! Cites: build brief 2.5 item 5, 4.6 and 4.10.
//!
//! Contents:
//! - `pub fn tornKrylov(gpa: Allocator) anyerror!void`
//! - `pub fn exactProductFront(gpa: Allocator) anyerror!void`

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const solver = @import("solver");
const linear = solver.linear;

/// Oracle: the direct solve of the same system (the dense LU), within the
/// stop test N2 derives from `reltol` and `vntol`. The system: a 2 by 2
/// resistor mesh with grounded capacitors (the torn block), two cell
/// unknowns with a one-way transconductance, and a coupling capacitor
/// between mesh node 3 and cell node 5, at `alpha = 2 / h` for h = 1 ps.
pub fn tornKrylov(gpa: Allocator) anyerror!void {
    const n = 6;
    const alpha = 2.0 / 1e-12;
    var g: [n][n]f64 = @splat(@splat(0));
    var c: [n][n]f64 = @splat(@splat(0));
    const mesh_edges = [_][2]usize{ .{ 0, 1 }, .{ 0, 2 }, .{ 1, 3 }, .{ 2, 3 } };
    for (mesh_edges) |edge| stampConductance(&g, edge[0], edge[1], 1.0);
    for (0..4) |node| c[node][node] += 1e-12;
    g[4][4] += 1e-3;
    g[5][5] += 2e-3;
    g[5][4] += 5e-3;
    c[4][4] += 2e-15;
    c[5][5] += 2e-15;
    stampConductance(&c, 3, 5, 0.5e-12);
    g[0][0] += 1e-2;

    var assembly = try densePattern(gpa, n);
    defer assembly.deinit(gpa);
    const pattern = assembly.pattern;
    const slots = pattern.slotCount();
    const matrix = try gpa.alloc(f64, slots);
    defer gpa.free(matrix);
    const charge = try gpa.alloc(f64, slots);
    defer gpa.free(charge);
    const coupling = try gpa.alloc(bool, slots);
    defer gpa.free(coupling);
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        const row = pattern.row_of[slot].index();
        charge[slot] = c[row][column];
        matrix[slot] = g[row][column] + alpha * c[row][column];
        coupling[slot] = (row == 3 and column == 5) or (row == 5 and column == 3);
    };
    const rhs = [n]f64{ 1e-3, 0, 0, -2e-3, 1e-4, 0 };
    var x: [n]f64 = undefined;
    var outcomes: [1]linear.torn_krylov.Outcome = undefined;
    var iterations: [1]u16 = undefined;
    const accuracy: core.Accuracy = .{};
    try linear.torn_krylov.solve(gpa, pattern, matrix, charge, .{
        .mesh = &.{ true, true, true, true, false, false },
        .coupling = coupling,
        .alpha = alpha,
    }, &rhs, &x, accuracy, &outcomes, &iterations);
    if (outcomes[0] != .converged) return error.FellBack;

    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var symbolic: linear.dense_lu.Symbolic = try .init(gpa, pattern);
    defer symbolic.deinit(gpa);
    var numeric: linear.dense_lu.Numeric = try .init(gpa, symbolic, 1);
    defer numeric.deinit(gpa);
    linear.dense_lu.factor(symbolic, &numeric, matrix, accuracy.pivtol, &pool, .w1);
    var direct = rhs;
    linear.dense_lu.solve(&numeric, &direct, &pool, .w1);
    for (x, direct) |torn, reference| {
        if (@abs(torn - reference) > accuracy.reltol * @abs(reference) + accuracy.vntol) return error.SolutionMoved;
    }
}

/// Oracle: every product formed exactly and each sum rounded once, here in
/// f128, whose 113-bit significand holds each product of two f64 values and
/// these few sums exactly, then rounded to f64. The operands cancel, so a
/// plain f64 dot product loses the small terms.
pub fn exactProductFront(gpa: Allocator) anyerror!void {
    _ = gpa;
    const rows = 2;
    const inner = 3;
    const columns = 2;
    const a = [rows * inner]f64{ 1e16, 1.0, -1e16, 3.0, 1e-3, 7.0 };
    const b = [inner * columns]f64{ 1.0, 2.0, 1.0, 0.5, 1.0, -2.0 };
    var c: [rows * columns]f64 = undefined;
    try linear.sparse_lu.front.exactProduct(&a, &b, &c, rows, inner, columns);
    for (0..rows) |row| for (0..columns) |column| {
        var sum: f128 = 0;
        for (0..inner) |k| sum += @as(f128, a[row * inner + k]) * @as(f128, b[k * columns + column]);
        try testing.expectEqual(@as(f64, @floatCast(sum)), c[row * columns + column]);
    };
}

// ---- private ----

/// Adds a conductance `value` between unknowns `a` and `b`.
fn stampConductance(matrix: *[6][6]f64, a: usize, b: usize, value: f64) void {
    matrix[a][a] += value;
    matrix[b][b] += value;
    matrix[a][b] -= value;
    matrix[b][a] -= value;
}

/// The full pattern of an n by n matrix.
fn densePattern(gpa: Allocator, n: u32) !core.pattern.Assembly {
    const rows = try gpa.alloc(core.UnknownId, n * n);
    defer gpa.free(rows);
    const columns = try gpa.alloc(core.UnknownId, n * n);
    defer gpa.free(columns);
    for (0..n) |column| for (0..n) |row| {
        rows[column * n + row] = .from(row);
        columns[column * n + row] = .from(column);
    };
    return core.pattern.build(gpa, n, rows, columns);
}
