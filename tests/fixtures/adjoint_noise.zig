//! A6's fixture as helpers: round 1's tone trajectory of the shared example
//! (`adjoint_noise.zon`, written by `adjoint_noise.py`) in; its pattern, its
//! dense `G` and `C` per point, a dense solve and the backward sweep on it
//! out. Shared by `tests/adjoint_noise.zig` and the slow tier's Monte Carlo
//! (`tests/slow/adjoint_monte_carlo.zig`).
//! Cites: round 1 `e1_noise_mc.py` (A2) through the fixture.
//!
//! Contents:
//! - `pub const Point`, `pub const Source`, `pub const Fixture`: the fixture's shape.
//! - `pub const fixture: Fixture`: the trajectory.
//! - `pub const n`, `pub const steps`, `pub const source_count`: its unknowns, steps and sources.
//! - `pub fn patternOf(gpa: Allocator) !core.pattern.Assembly`: the pattern of `G`, `C` inside it.
//! - `pub fn denseAt(point: usize) struct { g: [n * n]f64, c: [n * n]f64 }`: one point as dense matrices.
//! - `pub fn solveDense(matrix: [n * n]f64, b: *[n]f64) void`: Gaussian elimination with partial pivoting.
//! - `pub fn sweep(gpa: Allocator) !struct { variance: f64, contributions: [source_count]f64 }`: the backward sweep.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const solver = @import("solver");
const integrate = solver.integrate;
/// The trajectory, from `adjoint_noise.zon`.
pub const fixture: Fixture = @import("adjoint_noise.zon");

/// One point of the trajectory: `G` on `g_positions`, `C` on `c_positions`, each source's density.
pub const Point = struct { g: [10]f64, c: [2]f64, s: [7]f64 };
/// A source: the row its current enters, the row it leaves (-1 for ground).
pub const Source = struct { name: []const u8, row: u32, return_row: i32 };
/// The fixture's shape.
pub const Fixture = struct {
    source: []const u8,
    step: f64,
    output: u32,
    g_positions: []const [2]u32,
    c_positions: []const [2]u32,
    sources: []const Source,
    variance: f64,
    covariance_recursion: f64,
    contributions: []const f64,
    points: []const Point,
};

/// The reduced system's unknowns: v_d, v_e, v_o and the coil's current.
pub const n = 4;
/// The trajectory's steps after the operating point.
pub const steps = fixture.points.len - 1;
/// Its noise sources.
pub const source_count = 7;

/// The pattern of `G` over the run, `C`'s two entries inside it.
pub fn patternOf(gpa: Allocator) !core.pattern.Assembly {
    var rows: [10]core.UnknownId = undefined;
    var columns: [10]core.UnknownId = undefined;
    for (fixture.g_positions, &rows, &columns) |position, *row, *column| {
        row.* = .from(position[0]);
        column.* = .from(position[1]);
    }
    return core.pattern.build(gpa, n, &rows, &columns);
}

/// Point `point`'s `G` and `C` as dense row-major matrices.
pub fn denseAt(point: usize) struct { g: [n * n]f64, c: [n * n]f64 } {
    var g: [n * n]f64 = @splat(0);
    var c: [n * n]f64 = @splat(0);
    const at = fixture.points[point];
    for (fixture.g_positions, at.g) |position, value| g[position[0] * n + position[1]] = value;
    for (fixture.c_positions, at.c) |position, value| c[position[0] * n + position[1]] = value;
    return .{ .g = g, .c = c };
}

/// Solves the dense `a x = b` in place by Gaussian elimination with partial pivoting.
pub fn solveDense(matrix: [n * n]f64, b: *[n]f64) void {
    var a = matrix;
    for (0..n) |k| {
        var best = k;
        for (k + 1..n) |row| if (@abs(a[row * n + k]) > @abs(a[best * n + k])) {
            best = row;
        };
        for (0..n) |column| std.mem.swap(f64, &a[k * n + column], &a[best * n + column]);
        std.mem.swap(f64, &b[k], &b[best]);
        for (k + 1..n) |row| {
            const l = a[row * n + k] / a[k * n + k];
            for (k..n) |column| a[row * n + column] -= l * a[k * n + column];
            b[row] -= l * b[k];
        }
    }
    var k: usize = n;
    while (k > 0) {
        k -= 1;
        for (k + 1..n) |column| b[k] -= a[k * n + column] * b[column];
        b[k] /= a[k * n + k];
    }
}

/// The backward sweep on the fixture's trajectory: the variance of the
/// output at the last step and each source's share.
pub fn sweep(gpa: Allocator) !struct { variance: f64, contributions: [source_count]f64 } {
    var assembly = try patternOf(gpa);
    defer assembly.deinit(gpa);
    const pattern = assembly.pattern;
    const slots = pattern.slotCount();
    var store: integrate.trajectory.Store = try .init(gpa, .{ .steps_max = steps, .slot_count = slots, .source_count = source_count, .lane_count = 1 });
    defer store.deinit(gpa);
    const conductance = try gpa.alloc(f64, 2 * slots);
    defer gpa.free(conductance);
    const charge = conductance[slots..];
    for (1..steps + 1) |point| {
        const dense = denseAt(point);
        for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const at = pattern.row_of[slot].index() * n + column;
            conductance[slot] = dense.g[at];
            charge[slot] = dense.c[at];
        };
        const time = @as(f64, @floatFromInt(point)) * fixture.step;
        try store.record(&.{true}, &.{time}, &.{fixture.step}, conductance[0..slots], charge, &fixture.points[point].s);
    }
    var sources: [source_count]integrate.adjoint_noise.Source = undefined;
    for (fixture.sources, &sources) |source, *into| {
        into.* = .{ .row = .from(source.row), .return_row = if (source.return_row < 0) .none else .from(@intCast(source.return_row)) };
    }
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var variances: [1]f64 = undefined;
    var contributions: [source_count]f64 = undefined;
    try integrate.adjoint_noise.variance(gpa, pattern, &store, .backward_euler, &sources, .{ .output = .from(fixture.output), .step = .from(steps - 1) }, &pool, .w1, &variances, &contributions);
    return .{ .variance = variances[0], .contributions = contributions };
}
