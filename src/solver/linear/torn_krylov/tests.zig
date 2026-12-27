//! Tests of N2 (`root.zig`) on small systems written as dense matrices:
//! the solution against the direct solve, the residual recomputed from the
//! exact Jacobian, the fallback on systems built to defeat the
//! preconditioner, and each lane's bytes against its run alone.
//! Cites: build brief 4.10 (N2's oracle: the direct solve of the same
//! system); the task brief's test list for N2.
//!
//! Contents: the tests and the dense systems they build.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const exec = @import("exec");
const sparse_lu = @import("../sparse_lu/root.zig");
const torn = @import("root.zig");

// ---- tests ----

/// A dense system of `n` unknowns for `lanes` lanes on the pattern of its
/// nonzeros (and every diagonal), as N2 reads it.
const Dense = struct {
    n: u32,
    lanes: u32,
    assembly: core.pattern.Assembly,
    /// `values[laneIndex(slot, lane, lanes)]`; the step-size plane is the same matrix.
    values: []f64,
    voltage: []bool,
    full: sparse_lu.Symbolic,

    /// The pattern of the nonzeros of every lane's matrix `matrices[lane]`
    /// (row-major, `n * n`), with every diagonal.
    fn init(gpa: Allocator, n: u32, matrices: []const []const f64) !Dense {
        const lanes: u32 = @intCast(matrices.len);
        var rows: std.ArrayList(core.UnknownId) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(core.UnknownId) = .empty;
        defer columns.deinit(gpa);
        for (0..n) |column| for (0..n) |row| {
            const present = row == column or for (matrices) |matrix| {
                if (matrix[row * n + column] != 0) break true;
            } else false;
            if (!present) continue;
            try rows.append(gpa, .from(row));
            try columns.append(gpa, .from(column));
        };
        var assembly = try core.pattern.build(gpa, n, rows.items, columns.items);
        errdefer assembly.deinit(gpa);
        const pattern = assembly.pattern;
        const values = try gpa.alloc(f64, @as(usize, pattern.slotCount()) * lanes);
        errdefer gpa.free(values);
        for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            for (matrices, 0..) |matrix, lane| values[laneIndex(slot, lane, lanes)] = matrix[pattern.row_of[slot].index() * n + column];
        };
        const voltage = try gpa.alloc(bool, n);
        errdefer gpa.free(voltage);
        @memset(voltage, true);
        const full: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
        return .{ .n = n, .lanes = lanes, .assembly = assembly, .values = values, .voltage = voltage, .full = full };
    }

    fn deinit(dense: *Dense, gpa: Allocator) void {
        dense.full.deinit(gpa);
        gpa.free(dense.voltage);
        gpa.free(dense.values);
        dense.assembly.deinit(gpa);
    }
};

/// Solves `matrix x = rhs` by Gaussian elimination with partial pivoting
/// on a copy, the direct oracle; `matrix` is row-major `n * n`.
fn gauss(comptime n: usize, matrix: []const f64, rhs: [n]f64) [n]f64 {
    var a: [n][n]f64 = undefined;
    for (0..n) |row| for (0..n) |column| {
        a[row][column] = matrix[row * n + column];
    };
    var b = rhs;
    for (0..n) |k| {
        var best = k;
        for (k + 1..n) |row| if (@abs(a[row][k]) > @abs(a[best][k])) {
            best = row;
        };
        std.mem.swap([n]f64, &a[k], &a[best]);
        std.mem.swap(f64, &b[k], &b[best]);
        for (k + 1..n) |row| {
            const multiplier = a[row][k] / a[k][k];
            for (k..n) |column| a[row][column] -= multiplier * a[k][column];
            b[row] -= multiplier * b[k];
        }
    }
    var x: [n]f64 = undefined;
    var row = n;
    while (row > 0) {
        row -= 1;
        var sum = b[row];
        for (row + 1..n) |column| sum -= a[row][column] * x[column];
        x[row] = sum / a[row][row];
    }
    return x;
}

/// A torn system of `mesh_side^2` mesh unknowns (a resistor grid fed at
/// one corner) and the rest cell unknowns (diagonally dominant, with
/// one-way transconductances), joined by weak taps. Its nonzeros are fixed;
/// its cell values come from `random`.
fn tornMatrix(comptime n: usize, comptime mesh_side: usize, random: std.Random) [n * n]f64 {
    const mesh_count = mesh_side * mesh_side;
    var a: [n * n]f64 = @splat(0);
    const conductance = 2.0;
    for (0..mesh_count) |point| {
        if (point % mesh_side > 0) stamp(n, &a, point, point - 1, conductance);
        if (point >= mesh_side) stamp(n, &a, point, point - mesh_side, conductance);
    }
    a[0] += 10;
    for (mesh_count..n) |cell| {
        a[cell * n + cell] += 1e-3 * (1 + random.float(f64));
        if (cell + 1 < n) stamp(n, &a, cell, cell + 1, 1e-4 * (1 + random.float(f64)));
        if (cell > mesh_count) a[cell * n + cell - 1] += 5e-4 * (0.5 + random.float(f64));
        stamp(n, &a, cell, (cell * 7) % mesh_count, 2e-5);
    }
    return a;
}

/// Adds a conductance `g` between unknowns `a` and `b`.
fn stamp(comptime n: usize, matrix: *[n * n]f64, a: usize, b: usize, g: f64) void {
    matrix[a * n + a] += g;
    matrix[b * n + b] += g;
    matrix[a * n + b] -= g;
    matrix[b * n + a] -= g;
}

test "N2 meets its stop test on the exact Jacobian and lands within it of the direct solve" {
    // Oracle: Gaussian elimination with partial pivoting on the same dense matrix
    // (the direct solve), and the residual recomputed here in f64 from that matrix:
    // every row within reltol times its right-hand side plus abstol. Then the
    // solution within the reach of those tolerances through A^-1 (from the same
    // elimination) of the direct one.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    var prng: std.Random.DefaultPrng = .init(0x2a);
    const random = prng.random();
    const n = 9 + 5;
    const matrix = tornMatrix(n, 3, random);
    var dense: Dense = try .init(gpa, n, &.{&matrix});
    defer dense.deinit(gpa);
    var mesh_of: [n]bool = @splat(false);
    for (mesh_of[0..9]) |*flag| flag.* = true;
    const lumped = try gpa.alloc(bool, dense.assembly.pattern.slotCount());
    defer gpa.free(lumped);
    @memset(lumped, false);
    var symbolic: torn.Symbolic = try .init(gpa, dense.assembly.pattern, null, dense.voltage, &mesh_of, lumped, &dense.full, 20);
    defer symbolic.deinit(gpa);
    for ([_]core.precision.Precision{ .single, .double }) |precision| {
        var numeric: torn.Numeric = try .init(gpa, &symbolic, precision, 1);
        defer numeric.deinit(gpa);
        const accuracy: core.Accuracy = .{};
        _ = try torn.factor(&symbolic, &numeric, .{ .jacobian = dense.values, .jacobian_step = dense.values }, accuracy, gpa, &pool, .w1);
        var rhs: [n]f64 = undefined;
        for (&rhs) |*value| value.* = (random.float(f64) - 0.5) * 1e-3;
        var x = rhs;
        try torn.solve(&symbolic, &numeric, &x, gpa, &pool, .w1);
        try testing.expectEqual(torn.Outcome.converged, numeric.outcomes[0]);
        try testing.expect(numeric.iterations[0] >= 1);
        for (0..n) |row| {
            var product: f64 = 0;
            for (0..n) |column| product += matrix[row * n + column] * x[column];
            try testing.expect(@abs(rhs[row] - product) <= accuracy.reltol * @abs(rhs[row]) + accuracy.abstol);
        }
        // x - reference = A^-1 r with every |r_j| within its tolerance t_j, so
        // |x_i - reference_i| is at most the sum over j of |A^-1_ij| t_j.
        const reference = gauss(n, &matrix, rhs);
        var inverse: [n][n]f64 = undefined;
        for (0..n) |column| {
            var unit: [n]f64 = @splat(0);
            unit[column] = 1;
            for (gauss(n, &matrix, unit), 0..) |entry, row| inverse[row][column] = entry;
        }
        for (x, reference, 0..) |value, exact, row| {
            var reach: f64 = 0;
            for (0..n) |column| reach += @abs(inverse[row][column]) * (accuracy.reltol * @abs(rhs[column]) + accuracy.abstol);
            try testing.expect(@abs(value - exact) <= reach * (1 + 1e-9));
        }
    }
}

test "N2 falls back to the direct solve, and counts it, where the preconditioner is defeated" {
    // Oracle: Gaussian elimination on the same matrix. Two systems built to defeat
    // the preconditioner: one whose cell rows depend strongly on the mesh (the
    // dropped block), with one Krylov step allowed, so it cannot converge; and one
    // whose mesh is near singular after its rows are scaled (a 1e-9 leak to
    // ground), which the single-precision factor must refuse. Each must be solved
    // directly and counted.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const n = 4;
    // Unknowns 0 and 1 the mesh, 2 and 3 the cells.
    const strong = [n * n]f64{
        3,  -1, 0,    0,
        -1, 3,  -0.5, 0,
        5,  4,  1,    -0.2,
        0,  7,  0.1,  1,
    };
    const weak_link = [n * n]f64{
        1 + 1e-9, -1,       0,    0,
        -1,       1 + 1e-9, 0,    0,
        0,        0,        1,    -0.2,
        0,        1e-3,     -0.1, 1,
    };
    const cases = [_]struct { matrix: [n * n]f64, iterations_max: u16, outcome: torn.Outcome }{
        .{ .matrix = strong, .iterations_max = 1, .outcome = .exhausted },
        .{ .matrix = weak_link, .iterations_max = 10, .outcome = .refused },
    };
    for (cases) |case| {
        var dense: Dense = try .init(gpa, n, &.{&case.matrix});
        defer dense.deinit(gpa);
        const mesh_of = [n]bool{ true, true, false, false };
        const lumped = try gpa.alloc(bool, dense.assembly.pattern.slotCount());
        defer gpa.free(lumped);
        @memset(lumped, false);
        var symbolic: torn.Symbolic = try .init(gpa, dense.assembly.pattern, null, dense.voltage, &mesh_of, lumped, &dense.full, case.iterations_max);
        defer symbolic.deinit(gpa);
        var numeric: torn.Numeric = try .init(gpa, &symbolic, .single, 1);
        defer numeric.deinit(gpa);
        _ = try torn.factor(&symbolic, &numeric, .{ .jacobian = dense.values, .jacobian_step = dense.values }, .{}, gpa, &pool, .w1);
        const rhs = [n]f64{ 1, -2, 0.5, 3 };
        var x = rhs;
        try torn.solve(&symbolic, &numeric, &x, gpa, &pool, .w1);
        try testing.expectEqual(case.outcome, numeric.outcomes[0]);
        try testing.expectEqual(@as(u64, 1), numeric.totals.fallbacks);
        const reference = gauss(n, &case.matrix, rhs);
        for (x, reference) |value, exact| try testing.expect(@abs(value - exact) <= 1e-6 * @abs(exact) + 1e-12);
    }
}

test "N2 gives each lane the bytes of its run alone, at any width and worker count" {
    // Oracle: each lane run alone, one lane, width 1, one worker: the batch of
    // five at width 4 on three workers must give every lane the same bits and the
    // same Krylov steps. Lanes 0 to 2 share the mesh's values (one shared mesh
    // factor) but not the cells'; the batch of lanes 3 and 4 differs on the mesh.
    const gpa = testing.allocator;
    var one_worker: exec.Pool = try .init(gpa, testing.io, 1);
    defer one_worker.deinit(gpa);
    var three_workers: exec.Pool = try .init(gpa, testing.io, 3);
    defer three_workers.deinit(gpa);
    const n = 16 + 6;
    var prng: std.Random.DefaultPrng = .init(0xa1);
    const random = prng.random();
    var matrices: [5][n * n]f64 = undefined;
    for (&matrices) |*matrix| matrix.* = tornMatrix(n, 4, random);
    matrices[4][0] += 1;
    // The mesh values of lanes 1 and 2 are lane 0's; lane 4's differ from lane 3's.
    for (matrices[1..3]) |*matrix| for (0..16) |row| for (0..16) |column| {
        matrix[row * n + column] = matrices[0][row * n + column];
    };
    var rhs: [5][n]f64 = undefined;
    for (&rhs) |*lane| for (lane) |*value| {
        value.* = (random.float(f64) - 0.5) * 1e-3;
    };
    for ([_][2]usize{ .{ 0, 3 }, .{ 3, 5 } }) |range| {
        const lanes = range[1] - range[0];
        var views: [5][]const f64 = undefined;
        for (views[0..lanes], range[0]..) |*view, lane| view.* = &matrices[lane];
        var batch: Dense = try .init(gpa, n, views[0..lanes]);
        defer batch.deinit(gpa);
        const pattern = batch.assembly.pattern;
        var mesh_of: [n]bool = @splat(false);
        for (mesh_of[0..16]) |*flag| flag.* = true;
        const lumped = try gpa.alloc(bool, pattern.slotCount());
        defer gpa.free(lumped);
        @memset(lumped, false);
        var symbolic: torn.Symbolic = try .init(gpa, pattern, null, batch.voltage, &mesh_of, lumped, &batch.full, 30);
        defer symbolic.deinit(gpa);
        var numeric: torn.Numeric = try .init(gpa, &symbolic, .single, @intCast(lanes));
        defer numeric.deinit(gpa);
        _ = try torn.factor(&symbolic, &numeric, .{ .jacobian = batch.values, .jacobian_step = batch.values }, .{}, gpa, &three_workers, .w4);
        try testing.expectEqual(range[0] == 0, numeric.mesh.single.shared);
        var x: [5 * n]f64 = undefined;
        for (0..n) |row| for (0..lanes) |lane| {
            x[laneIndex(row, lane, lanes)] = rhs[range[0] + lane][row];
        };
        try torn.solve(&symbolic, &numeric, x[0 .. n * lanes], gpa, &three_workers, .w4);
        for (0..lanes) |lane| {
            // The lane alone: its own matrix on its own pattern, which is the batch's
            // here because every lane has the same nonzeros.
            var alone: Dense = try .init(gpa, n, &.{&matrices[range[0] + lane]});
            defer alone.deinit(gpa);
            var alone_symbolic: torn.Symbolic = try .init(gpa, alone.assembly.pattern, null, alone.voltage, &mesh_of, lumped, &alone.full, 30);
            defer alone_symbolic.deinit(gpa);
            var alone_numeric: torn.Numeric = try .init(gpa, &alone_symbolic, .single, 1);
            defer alone_numeric.deinit(gpa);
            _ = try torn.factor(&alone_symbolic, &alone_numeric, .{ .jacobian = alone.values, .jacobian_step = alone.values }, .{}, gpa, &one_worker, .w1);
            var y = rhs[range[0] + lane];
            try torn.solve(&alone_symbolic, &alone_numeric, &y, gpa, &one_worker, .w1);
            try testing.expectEqual(torn.Outcome.converged, alone_numeric.outcomes[0]);
            try testing.expectEqual(alone_numeric.iterations[0], numeric.iterations[lane]);
            for (0..n) |row| try testing.expectEqual(@as(u64, @bitCast(y[row])), @as(u64, @bitCast(x[laneIndex(row, lane, lanes)])));
        }
    }
}

test "N2 solves the torn system of the old known-gap check within Newton's test of the direct solve" {
    // Oracle: Gaussian elimination on the same dense matrix, within reltol times
    // the reference plus vntol: the check `tests/known_gaps/linear.zig` held for N2
    // while it was a stub. A 2 by 2 resistor mesh with grounded capacitors (the
    // torn block), two cell unknowns with a one-way transconductance, and a
    // coupling capacitor between mesh node 3 and cell node 5, at alpha = 2 / h
    // for h = 1 ps.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const n = 6;
    const alpha = 2.0 / 1e-12;
    var g: [n * n]f64 = @splat(0);
    var c: [n * n]f64 = @splat(0);
    for ([_][2]usize{ .{ 0, 1 }, .{ 0, 2 }, .{ 1, 3 }, .{ 2, 3 } }) |edge| stamp(n, &g, edge[0], edge[1], 1.0);
    for (0..4) |node| c[node * n + node] += 1e-12;
    g[4 * n + 4] += 1e-3;
    g[5 * n + 5] += 2e-3;
    g[5 * n + 4] += 5e-3;
    c[4 * n + 4] += 2e-15;
    c[5 * n + 5] += 2e-15;
    stamp(n, &c, 3, 5, 0.5e-12);
    g[0] += 1e-2;
    var matrix: [n * n]f64 = undefined;
    for (&matrix, g, c) |*entry, conductance, capacitance| entry.* = conductance + alpha * capacitance;
    var dense: Dense = try .init(gpa, n, &.{&matrix});
    defer dense.deinit(gpa);
    const mesh_of = [n]bool{ true, true, true, true, false, false };
    const lumped = try gpa.alloc(bool, dense.assembly.pattern.slotCount());
    defer gpa.free(lumped);
    @memset(lumped, false);
    var symbolic: torn.Symbolic = try .init(gpa, dense.assembly.pattern, null, dense.voltage, &mesh_of, lumped, &dense.full, 10);
    defer symbolic.deinit(gpa);
    var numeric: torn.Numeric = try .init(gpa, &symbolic, .single, 1);
    defer numeric.deinit(gpa);
    const accuracy: core.Accuracy = .{};
    _ = try torn.factor(&symbolic, &numeric, .{ .jacobian = dense.values, .jacobian_step = dense.values, .weights = &.{alpha} }, accuracy, gpa, &pool, .w1);
    const rhs = [n]f64{ 1e-3, 0, 0, -2e-3, 1e-4, 0 };
    var x = rhs;
    try torn.solve(&symbolic, &numeric, &x, gpa, &pool, .w1);
    try testing.expectEqual(torn.Outcome.converged, numeric.outcomes[0]);
    const reference = gauss(n, &matrix, rhs);
    for (x, reference) |value, exact| try testing.expect(@abs(value - exact) <= accuracy.reltol * @abs(exact) + accuracy.vntol);
}
