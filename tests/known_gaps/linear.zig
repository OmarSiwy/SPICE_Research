//! Known-gap checks of the linear purpose: the sparse factor and its
//! replay, nested dissection (registered item 1) and the torn-Krylov solver
//! (registered item 5). Each check is the test that will hold once its
//! body lands; while it is a stub the check fails with the stub's error.
//! The fill counter the nested-dissection check compares orderings with is
//! itself checked against an independent count (the test at the end).
//! Cites: build brief 2.5 items 1 and 5, 4.6 and 4.10.
//!
//! Contents:
//! - `pub fn sparseLu(gpa: Allocator) anyerror!void`
//! - `pub fn luReplay(gpa: Allocator) anyerror!void`
//! - `pub fn nestedDissection(gpa: Allocator) anyerror!void`
//! - `pub fn tornKrylov(gpa: Allocator) anyerror!void`
//! - `pub fn fillPairs(gpa: Allocator, k: u32, elimination: []const core.UnknownId) !u64`: the reference fill counter.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const solver = @import("solver");
const linear = solver.linear;

/// The sparse factor runs. The check is the stub's call; the port replaces
/// it with the factor's own oracles (the scaled residual, the dense LU).
pub fn sparseLu(gpa: Allocator) anyerror!void {
    _ = gpa;
    try linear.sparse_lu.factor();
}

/// The frozen-pattern replay runs. As `sparseLu`.
pub fn luReplay(gpa: Allocator) anyerror!void {
    _ = gpa;
    try linear.lu_replay.refactor();
}

/// Oracle: on a 32 by 32 five-point grid, the multiply-add pairs of the
/// factor under the nested-dissection order are at most half those under
/// the natural order (a plain geometric dissection gives 0.35), counted by
/// the elimination game (`fillPairs`); and the order is a permutation.
pub fn nestedDissection(gpa: Allocator) anyerror!void {
    const k = 32;
    var grid = try gridPattern(gpa, k);
    defer grid.deinit(gpa);
    const elimination = try gpa.alloc(core.UnknownId, k * k);
    defer gpa.free(elimination);
    try linear.nested_dissection.order(gpa, grid.pattern, elimination);
    const natural = try gpa.alloc(core.UnknownId, k * k);
    defer gpa.free(natural);
    for (natural, 0..) |*unknown, index| unknown.* = .from(index);
    const dissected = try fillPairs(gpa, k, elimination);
    const plain = try fillPairs(gpa, k, natural);
    if (2 * dissected > plain) return error.FillNotReduced;
}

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

/// The multiply-add pairs `sum_j c_j^2` of factoring the k by k five-point
/// grid in the order `elimination`, where `c_j` is the number of
/// uneliminated neighbours of the j-th eliminated unknown once the earlier
/// ones have joined their neighbours into cliques: the elimination game.
pub fn fillPairs(gpa: Allocator, k: u32, elimination: []const core.UnknownId) !u64 {
    const n: usize = @as(usize, k) * k;
    const Set = std.DynamicBitSetUnmanaged;
    const adjacency = try gpa.alloc(Set, n);
    defer gpa.free(adjacency);
    var made: usize = 0;
    defer for (adjacency[0..made]) |*set| set.deinit(gpa);
    for (adjacency) |*set| {
        set.* = try .initEmpty(gpa, n);
        made += 1;
    }
    for (0..k) |row| for (0..k) |column| {
        const at = row * k + column;
        if (column + 1 < k) link(adjacency, at, at + 1);
        if (row + 1 < k) link(adjacency, at, at + k);
    };
    var done: Set = try .initEmpty(gpa, n);
    defer done.deinit(gpa);
    var pairs: u64 = 0;
    for (elimination) |unknown| {
        const v = unknown.index();
        if (done.isSet(v)) return error.NotAPermutation;
        var neighbours = try adjacency[v].clone(gpa);
        defer neighbours.deinit(gpa);
        var reached = adjacency[v].iterator(.{});
        while (reached.next()) |other| if (other == v or done.isSet(other)) neighbours.unset(other);
        const count = neighbours.count();
        pairs += count * count;
        var members = neighbours.iterator(.{});
        while (members.next()) |member| {
            adjacency[member].setUnion(neighbours);
            adjacency[member].unset(member);
        }
        done.set(v);
    }
    if (done.count() != n) return error.NotAPermutation;
    return pairs;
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

/// The pattern of the k by k five-point grid, diagonal included.
fn gridPattern(gpa: Allocator, k: u32) !core.pattern.Assembly {
    var rows: std.ArrayList(core.UnknownId) = .empty;
    defer rows.deinit(gpa);
    var columns: std.ArrayList(core.UnknownId) = .empty;
    defer columns.deinit(gpa);
    for (0..k) |row| for (0..k) |column| {
        const at = row * k + column;
        const neighbours = [_]?usize{ at, if (column + 1 < k) at + 1 else null, if (row + 1 < k) at + k else null };
        for (neighbours) |maybe| if (maybe) |other| {
            try rows.appendSlice(gpa, &.{ .from(at), .from(other) });
            try columns.appendSlice(gpa, &.{ .from(other), .from(at) });
        };
    };
    return core.pattern.build(gpa, k * k, rows.items, columns.items);
}

fn link(adjacency: []std.DynamicBitSetUnmanaged, a: usize, b: usize) void {
    adjacency[a].set(b);
    adjacency[b].set(a);
}

// ---- tests ----

test "the reference fill counter gives the natural order's pairs on a 16 by 16 grid" {
    // Oracle: an independent elimination game, `fill_pairs.py` beside this file (sets of
    // neighbours in Python), gives 60,335 pairs for the natural order on the 16 by 16
    // five-point grid; and a repeated unknown is refused.
    const gpa = testing.allocator;
    const natural = try gpa.alloc(core.UnknownId, 256);
    defer gpa.free(natural);
    for (natural, 0..) |*unknown, index| unknown.* = .from(index);
    try testing.expectEqual(@as(u64, 60_335), try fillPairs(gpa, 16, natural));
    natural[1] = .from(0);
    try testing.expectError(error.NotAPermutation, fillPairs(gpa, 16, natural));
}
