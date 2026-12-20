//! Restarted, right-preconditioned GMRES with the caller in control: a
//! right-hand side `b` in; requests to apply the operator `A` or the
//! preconditioner `M^-1` to a vector out, until `x` with `||b - A x||`
//! under the caller's tolerance (or the iteration bound) is the solution.
//! The caller owns the flow: it answers each request with its own
//! operator, so the same body serves harmonic balance's Jacobian and the
//! periodic small-signal conversion matrix, real or (in its real
//! equivalent form, `[Re A, -Im A; Im A, Re A]`) complex. Flexible form:
//! the preconditioned vectors `z_j = M^-1 v_j` are kept, so `x = Z y`.
//! Modified Gram-Schmidt, Givens rotations, sums in index order: a solve's
//! bytes depend on its inputs alone.
//! Cites: Saad, Iterative Methods for Sparse Linear Systems, 2nd ed., SIAM
//! 2003, algorithm 9.6 (FGMRES); circuit-sim-by-hand
//! `analyses/07-harmonic-balance.md` section 7 (matrix-free GMRES with a
//! block preconditioner); round 3 `timescales/REPORT.md` 3.1 (the
//! block-diagonal preconditioner in harmonics, 2 to 73 iterations).
//!
//! Contents:
//! - `pub const Request = union(enum)`: what the solve needs next.
//!     - `pub const Pair = struct`: one vector in, one out.
//! - `pub const Gmres = struct`: one solve's workspace and state.
//!     - `pub fn init(gpa: Allocator, length: u32, restart: u32) Allocator.Error!Gmres`
//!     - `pub fn deinit(gmres: *Gmres, gpa: Allocator) void`
//!     - `pub fn start(gmres: *Gmres, rhs: []const f64, tolerance: f64, iterations_max: u32) void`
//!     - `pub fn next(gmres: *Gmres) ?Request`
//!     - `pub fn solution(gmres: *const Gmres) []const f64`
//!     - `pub fn converged(gmres: *const Gmres) bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

/// One vector in, one out: `out = A in` (`apply`) or `out = M^-1 in`
/// (`precondition`). Views into the solve's workspace, valid until the
/// next call of `next`.
pub const Request = union(enum) {
    apply: Pair,
    precondition: Pair,

    pub const Pair = struct { in: []const f64, out: []f64 };
};

/// One GMRES solve: its workspace, sized once by `init`, and where it stands.
pub const Gmres = struct {
    length: u32,
    restart: u32,
    /// The Krylov basis `v_0 .. v_m`, `(restart + 1) * length`.
    basis: []f64,
    /// `z_j = M^-1 v_j`, `restart * length`.
    preconditioned: []f64,
    /// The Hessenberg matrix, column `j` at `[j * (restart + 1) ..]`.
    hessenberg: []f64,
    cosines: []f64,
    sines: []f64,
    /// The rotated right-hand side `g`, `restart + 1`.
    rotated: []f64,
    solution_values: []f64,
    /// `A x` at a restart.
    product: []f64,
    rhs: []const f64 = &.{},
    tolerance: f64 = 0,
    iterations: u32 = 0,
    iterations_max: u32 = 0,
    column: u32 = 0,
    residual: f64 = 0,
    phase: Phase = .done,

    const Phase = enum { precondition, apply, orthogonalize, restart, done };

    /// Allocates the workspace of a system of `length` unknowns restarted
    /// every `restart` iterations. Caller owns it and must `deinit` it.
    /// Asserts `length >= 1` and `1 <= restart <= min(length, 256)`.
    pub fn init(gpa: Allocator, length: u32, restart: u32) Allocator.Error!Gmres {
        assert(length >= 1);
        assert(restart >= 1);
        assert(restart <= length);
        assert(restart <= restart_max);
        const l: usize = length;
        const m: usize = restart;
        const memory = try gpa.alloc(f64, (m + 1) * l + m * l + (m + 1) * m + 2 * m + (m + 1) + 2 * l);
        var rest = memory;
        var gmres: Gmres = .{
            .length = length,
            .restart = restart,
            .basis = take(&rest, (m + 1) * l),
            .preconditioned = take(&rest, m * l),
            .hessenberg = take(&rest, (m + 1) * m),
            .cosines = take(&rest, m),
            .sines = take(&rest, m),
            .rotated = take(&rest, m + 1),
            .solution_values = take(&rest, l),
            .product = take(&rest, l),
        };
        assert(rest.len == 0);
        @memset(gmres.solution_values, 0);
        gmres.phase = .done;
        return gmres;
    }

    /// Frees the workspace with the `gpa` that `init` used.
    pub fn deinit(gmres: *Gmres, gpa: Allocator) void {
        gpa.free(gmres.basis.ptr[0 .. gmres.basis.len + gmres.preconditioned.len + gmres.hessenberg.len + 2 * gmres.cosines.len + gmres.rotated.len + 2 * gmres.solution_values.len]);
        gmres.* = undefined;
    }

    /// Starts a solve of `A x = rhs` from `x = 0`, done when `||rhs - A x||
    /// <= tolerance` or after `iterations_max` iterations. `rhs` is the
    /// caller's and must outlive the solve. Asserts its length, a
    /// non-negative tolerance and a positive bound.
    pub fn start(gmres: *Gmres, rhs: []const f64, tolerance: f64, iterations_max: u32) void {
        assert(rhs.len == gmres.length);
        assert(tolerance >= 0);
        assert(iterations_max >= 1);
        gmres.rhs = rhs;
        gmres.tolerance = tolerance;
        gmres.iterations = 0;
        gmres.iterations_max = iterations_max;
        @memset(gmres.solution_values, 0);
        @memcpy(gmres.product, rhs);
        // `product` holds the residual `rhs - A 0`.
        gmres.begin();
    }

    /// The next request, or null when the solve is done (`solution`).
    /// Each request must be answered, its `out` written, before the next call.
    pub fn next(gmres: *Gmres) ?Request {
        const l: usize = gmres.length;
        // Each pass either returns or moves one phase on; an orthogonalize
        // or a restart leads to a request or to done within two passes.
        for (0..4) |_| switch (gmres.phase) {
            .done => return null,
            .precondition => {
                gmres.phase = .apply;
                return .{ .precondition = .{ .in = gmres.vector(gmres.column), .out = gmres.preconditioned[gmres.column * l ..][0..l] } };
            },
            .apply => {
                gmres.phase = .orthogonalize;
                return .{ .apply = .{ .in = gmres.preconditioned[gmres.column * l ..][0..l], .out = gmres.vector(gmres.column + 1) } };
            },
            .orthogonalize => {
                gmres.orthogonalize();
                if (gmres.phase == .restart) return .{ .apply = .{ .in = gmres.solution_values, .out = gmres.product } };
            },
            .restart => {
                for (gmres.product, gmres.rhs) |*value, b| value.* = b - value.*;
                gmres.begin();
            },
        };
        unreachable;
    }

    /// The solution so far: the final one once `next` returned null.
    pub fn solution(gmres: *const Gmres) []const f64 {
        return gmres.solution_values;
    }

    /// Whether the last residual met the tolerance.
    pub fn converged(gmres: *const Gmres) bool {
        assert(gmres.phase == .done);
        return gmres.residual <= gmres.tolerance;
    }

    // ---- private ----

    fn vector(gmres: *Gmres, index: usize) []f64 {
        const l: usize = gmres.length;
        return gmres.basis[index * l ..][0..l];
    }

    /// A cycle from the residual in `product`: done if it is small enough
    /// or the bound is spent, else `v_0` and `g` set.
    fn begin(gmres: *Gmres) void {
        const beta = norm(gmres.product);
        gmres.residual = beta;
        gmres.column = 0;
        if (beta <= gmres.tolerance or gmres.iterations >= gmres.iterations_max or !std.math.isFinite(beta)) {
            gmres.phase = .done;
            return;
        }
        for (gmres.vector(0), gmres.product) |*v, r| v.* = r / beta;
        @memset(gmres.rotated, 0);
        gmres.rotated[0] = beta;
        gmres.phase = .precondition;
    }

    /// Orthogonalises `v_(j+1)` against the basis, rotates the column, and
    /// either goes on, restarts or finishes, updating `x` at a cycle's end.
    fn orthogonalize(gmres: *Gmres) void {
        const j: usize = gmres.column;
        const m1: usize = gmres.restart + 1;
        const h = gmres.hessenberg[j * m1 ..][0..m1];
        const w = gmres.vector(j + 1);
        for (0..j + 1) |i| {
            h[i] = dot(w, gmres.vector(i));
            for (w, gmres.vector(i)) |*value, v| value.* -= h[i] * v;
        }
        h[j + 1] = norm(w);
        if (h[j + 1] != 0) for (w) |*value| {
            value.* /= h[j + 1];
        };
        for (0..j) |i| {
            const a = h[i];
            const b = h[i + 1];
            h[i] = gmres.cosines[i] * a + gmres.sines[i] * b;
            h[i + 1] = -gmres.sines[i] * a + gmres.cosines[i] * b;
        }
        const radius = std.math.hypot(h[j], h[j + 1]);
        gmres.cosines[j] = if (radius == 0) 1 else h[j] / radius;
        gmres.sines[j] = if (radius == 0) 0 else h[j + 1] / radius;
        h[j] = radius;
        h[j + 1] = 0;
        gmres.rotated[j + 1] = -gmres.sines[j] * gmres.rotated[j];
        gmres.rotated[j] = gmres.cosines[j] * gmres.rotated[j];
        gmres.residual = @abs(gmres.rotated[j + 1]);
        gmres.iterations += 1;
        gmres.column += 1;
        const finished = gmres.residual <= gmres.tolerance or gmres.iterations >= gmres.iterations_max or !std.math.isFinite(gmres.residual);
        if (!finished and gmres.column < gmres.restart) {
            gmres.phase = .precondition;
            return;
        }
        gmres.update();
        gmres.phase = if (finished) .done else .restart;
    }

    /// `x += Z y` with `y` the back substitution of the cycle's triangle.
    fn update(gmres: *Gmres) void {
        const k: usize = gmres.column;
        const l: usize = gmres.length;
        const m1: usize = gmres.restart + 1;
        assert(k >= 1);
        var y: [restart_max]f64 = undefined;
        assert(k <= y.len);
        var i = k;
        while (i > 0) {
            i -= 1;
            var sum = gmres.rotated[i];
            for (i + 1..k) |c| sum -= gmres.hessenberg[c * m1 + i] * y[c];
            const diagonal = gmres.hessenberg[i * m1 + i];
            y[i] = if (diagonal == 0) 0 else sum / diagonal;
        }
        for (0..k) |c| for (gmres.solution_values, gmres.preconditioned[c * l ..][0..l]) |*x, z| {
            x.* += y[c] * z;
        };
    }
};

/// The longest cycle: its triangle's solution lives on the stack.
const restart_max = 256;

// ---- private ----

fn take(rest: *[]f64, len: usize) []f64 {
    assert(rest.len >= len);
    const taken = rest.*[0..len];
    rest.* = rest.*[len..];
    return taken;
}

fn dot(a: []const f64, b: []const f64) f64 {
    assert(a.len == b.len);
    var sum: f64 = 0;
    for (a, b) |x, y| sum += x * y;
    return sum;
}

fn norm(a: []const f64) f64 {
    return @sqrt(dot(a, a));
}

// ---- tests ----

const testing = std.testing;

/// Runs a solve to its end on a dense operator and a dense preconditioner.
fn solveDense(gmres: *Gmres, a: []const f64, preconditioner: ?[]const f64) void {
    const n = gmres.length;
    var answered: u32 = 0;
    while (gmres.next()) |request| : (answered += 1) {
        assert(answered < 10_000);
        const matrix = switch (request) {
            .apply => a,
            .precondition => preconditioner orelse {
                @memcpy(request.precondition.out, request.precondition.in);
                continue;
            },
        };
        const pair = switch (request) {
            inline else => |p| p,
        };
        for (0..n) |row| {
            var sum: f64 = 0;
            for (0..n) |column| sum += matrix[row * n + column] * pair.in[column];
            pair.out[row] = sum;
        }
    }
}

test "GMRES solves a non-symmetric system to its tolerance, restarted or not" {
    // Oracle: the residual b - A x recomputed from A, against the tolerance asked; and
    // the exact solution of a system built from it (x = 1, 2, ..., b = A x).
    const gpa = testing.allocator;
    const n = 12;
    var a: [n * n]f64 = undefined;
    var prng = std.Random.DefaultPrng.init(7);
    for (&a, 0..) |*value, at| value.* = (if (at / n == at % n) @as(f64, 4) else 0) + prng.random().float(f64) - 0.5;
    var want: [n]f64 = undefined;
    for (&want, 0..) |*value, i| value.* = @floatFromInt(i + 1);
    var b: [n]f64 = undefined;
    for (0..n) |row| {
        b[row] = 0;
        for (0..n) |column| b[row] += a[row * n + column] * want[column];
    }
    for ([_]u32{ n, 4 }) |restart| {
        var gmres: Gmres = try .init(gpa, n, restart);
        defer gmres.deinit(gpa);
        gmres.start(&b, 1e-12, 200);
        solveDense(&gmres, &a, null);
        try testing.expect(gmres.converged());
        for (want, gmres.solution()) |w, x| try testing.expectApproxEqAbs(w, x, 1e-10);
    }
}

test "an exact preconditioner solves in one iteration, and a zero right-hand side in none" {
    // Oracle: with M^-1 = A^-1 the first Krylov vector already holds the solution
    // (Saad 9.3), so one iteration meets any tolerance; b = 0 is solved by x = 0 with
    // no request at all.
    const gpa = testing.allocator;
    const a = [4]f64{ 2, 1, 0, 3 };
    const inverse = [4]f64{ 0.5, -1.0 / 6.0, 0, 1.0 / 3.0 };
    const b = [2]f64{ 1, 1 };
    var gmres: Gmres = try .init(gpa, 2, 2);
    defer gmres.deinit(gpa);
    gmres.start(&b, 1e-14, 10);
    solveDense(&gmres, &a, &inverse);
    try testing.expect(gmres.converged());
    try testing.expectEqual(@as(u32, 1), gmres.iterations);
    try testing.expectApproxEqAbs(@as(f64, 1.0 / 3.0), gmres.solution()[0], 1e-15);
    try testing.expectApproxEqAbs(@as(f64, 1.0 / 3.0), gmres.solution()[1], 1e-15);
    const zero = [2]f64{ 0, 0 };
    gmres.start(&zero, 0, 10);
    try testing.expect(gmres.next() == null);
    try testing.expect(gmres.converged());
}
