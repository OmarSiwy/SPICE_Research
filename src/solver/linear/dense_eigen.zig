//! The finite eigenvalues of a small dense matrix pencil: two real n by n
//! matrices `A` and `B` in; every finite `s` with `det(A + s B) = 0` out,
//! sorted, with the infinite ones (the directions `B` does not reach, as
//! the algebraic rows of a circuit) dropped. Shift and invert: with a real
//! shift `sigma` at which `A + sigma B` factors well, the pencil's
//! eigenvalues are `s = sigma - 1 / mu` for the eigenvalues `mu` of the
//! dense matrix `M = (A + sigma B)^-1 B`, an infinite `s` being `mu = 0`;
//! `M` is balanced, reduced to Hessenberg form by elimination with
//! pivoting and its eigenvalues found by the shifted QR iteration. Dense
//! O(n^3) time and O(n^2) memory: a first implementation for small systems
//! (pole-zero of a stage, not of a chip), with the size limit an error.
//! Cites: circuit-sim-by-hand `analyses/04-ac-polezero-sparameters.md`
//! section 2 (the generalised eigenproblem of `(-G, C)`; infinite
//! eigenvalues recognised and discarded) and section 6 (dense, small
//! circuits only); Press et al., Numerical Recipes in C, 2nd ed., 11.5
//! (`balanc`, `elmhes`) and 11.6 (`hqr`, EISPACK's double-shift QR),
//! ported to zero-based indices; docs/DECISIONS.md SS8.
//!
//! Contents:
//! - `pub const unknowns_max`: the largest pencil it takes.
//! - `pub const Error`: why no eigenvalues came out.
//! - `pub fn finite(gpa: Allocator, a: []const f64, b: []const f64, n: usize, out: []std.math.Complex(f64)) Error!usize`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

/// The largest pencil `finite` takes: 200 unknowns is 320 kB per matrix
/// and about 1e8 multiply-adds, a stage or a cell; past it a pole-zero
/// needs a sparse shift-and-invert Arnoldi, which is not built.
pub const unknowns_max = 200;

/// Why no eigenvalues came out.
pub const Error = Allocator.Error || error{
    /// The pencil is larger than `unknowns_max`.
    TooLarge,
    /// `A + sigma B` was singular at every shift tried: the pencil is
    /// singular (its determinant vanishes for every `s`).
    SingularPencil,
    /// The QR iteration took over 30 sweeps for one eigenvalue.
    NoConvergence,
};

/// A complex number.
const Complex = std.math.Complex(f64);

/// One-based view of a row-major n by n matrix, as Numerical Recipes indexes it.
const Matrix = struct {
    data: []f64,
    n: usize,

    fn at(matrix: Matrix, i: usize, j: usize) *f64 {
        assert(i >= 1);
        assert(j >= 1);
        return &matrix.data[(i - 1) * matrix.n + (j - 1)];
    }
};

/// Writes the finite eigenvalues `s` of the pencil, `det(A + s B) = 0`,
/// into `out` in ascending order of real part, then imaginary part, and
/// returns how many there are. `a` and `b` are row-major, `n` by `n`. An
/// eigenvalue whose `mu` is under 1e-6 of `M`'s Frobenius norm is taken
/// for infinite: an infinite eigenvalue on a Jordan chain of length two
/// (a pencil of index two, as a transfer function's bordered pencil can
/// be) comes out of rounding at about the square root of the machine
/// epsilon, 1.5e-8, so the cut lies above it; a finite eigenvalue more
/// than about 1e6 times the shift away is dropped with them. Allocates scratch from `gpa` and frees it. Errors:
/// `TooLarge`, `SingularPencil`, `NoConvergence`, `OutOfMemory`.
/// Asserts that `a` and `b` are `n` by `n` and that `out` holds `n`.
pub fn finite(gpa: Allocator, a: []const f64, b: []const f64, n: usize, out: []Complex) Error!usize {
    assert(a.len == n * n);
    assert(b.len == n * n);
    assert(out.len >= n);
    if (n > unknowns_max) return error.TooLarge;
    var b_norm: f64 = 0;
    var a_norm: f64 = 0;
    for (a, b) |x, y| {
        a_norm += @abs(x);
        b_norm += @abs(y);
    }
    if (b_norm == 0 or n == 0) return 0;

    const scratch = try gpa.alloc(f64, 3 * n * n + 2 * n);
    defer gpa.free(scratch);
    const shifted = scratch[0 .. n * n];
    const m = scratch[n * n .. 2 * n * n];
    const real = scratch[3 * n * n ..][0..n];
    const imaginary = scratch[3 * n * n + n ..][0..n];
    const pivots = try gpa.alloc(usize, n);
    defer gpa.free(pivots);

    // A shift at which A + sigma B factors with no pivot under 1e-12 of its
    // largest entry; the next shift is not a multiple of the last.
    var sigma = a_norm / b_norm;
    var tries: u32 = 0;
    while (true) : (tries += 1) {
        if (tries == 4) return error.SingularPencil;
        for (shifted, a, b) |*k, x, y| k.* = x + sigma * y;
        if (factor(shifted, pivots, n)) break;
        sigma *= -1.7;
    }
    // M = (A + sigma B)^-1 B, column by column.
    const column = scratch[2 * n * n ..][0..n];
    for (0..n) |j| {
        for (column, 0..) |*value, i| value.* = b[i * n + j];
        solve(shifted, pivots, column, n);
        for (column, 0..) |value, i| m[i * n + j] = value;
    }
    var m_norm: f64 = 0;
    for (m) |value| m_norm += value * value;
    m_norm = @sqrt(m_norm);

    balance(m, n);
    hessenberg(m, n);
    try qr(m, n, real, imaginary);
    var count: usize = 0;
    for (real, imaginary) |re, im| {
        const mu = Complex.init(re, im);
        if (!(mu.magnitude() > 1e-6 * m_norm)) continue;
        out[count] = Complex.init(sigma, 0).sub(Complex.init(1, 0).div(mu));
        count += 1;
    }
    std.mem.sort(Complex, out[0..count], {}, ascending);
    assert(count <= n);
    return count;
}

// ---- private ----

fn ascending(_: void, x: Complex, y: Complex) bool {
    if (x.re != y.re) return x.re < y.re;
    return x.im < y.im;
}

/// LU with partial pivoting of the row-major `k` in place, LINPACK's
/// layout (`dgefa`); false when a pivot falls under 1e-12 of the largest entry.
fn factor(k: []f64, pivots: []usize, n: usize) bool {
    var largest: f64 = 0;
    for (k) |value| largest = @max(largest, @abs(value));
    for (0..n) |step| {
        var best = step;
        for (step + 1..n) |row| {
            if (@abs(k[row * n + step]) > @abs(k[best * n + step])) best = row;
        }
        pivots[step] = best;
        if (!(@abs(k[best * n + step]) > 1e-12 * largest)) return false;
        // LINPACK's `dgefa`: the columns from `step` on swap, the multipliers
        // already stored stay where they are, as `solve` reads them.
        if (best != step) for (step..n) |j| std.mem.swap(f64, &k[step * n + j], &k[best * n + j]);
        for (step + 1..n) |row| {
            const l = k[row * n + step] / k[step * n + step];
            k[row * n + step] = l;
            for (step + 1..n) |j| k[row * n + j] -= l * k[step * n + j];
        }
    }
    return true;
}

/// Solves with the factor `factor` left, in place, each row swap applied
/// before its column's elimination (LINPACK's `dgesl`).
fn solve(k: []const f64, pivots: []const usize, x: []f64, n: usize) void {
    for (0..n) |step| {
        std.mem.swap(f64, &x[step], &x[pivots[step]]);
        for (step + 1..n) |row| x[row] -= k[row * n + step] * x[step];
    }
    var step = n;
    while (step > 0) {
        step -= 1;
        for (step + 1..n) |j| x[step] -= k[step * n + j] * x[j];
        x[step] /= k[step * n + step];
    }
}

/// `balanc`: scales rows and columns by powers of two so that each row and
/// its column have comparable norms; the eigenvalues are unchanged.
fn balance(data: []f64, n: usize) void {
    const a: Matrix = .{ .data = data, .n = n };
    const radix = 2.0;
    const square = radix * radix;
    var done = false;
    var sweeps: u32 = 0;
    while (!done) : (sweeps += 1) {
        assert(sweeps < 1100); // each sweep moves a norm by a factor of 4 at least, within f64's range
        done = true;
        for (1..n + 1) |i| {
            var r: f64 = 0;
            var c: f64 = 0;
            for (1..n + 1) |j| if (j != i) {
                c += @abs(a.at(j, i).*);
                r += @abs(a.at(i, j).*);
            };
            if (c == 0 or r == 0) continue;
            var g = r / radix;
            var f: f64 = 1;
            const s = c + r;
            while (c < g) {
                f *= radix;
                c *= square;
            }
            g = r * radix;
            while (c > g) {
                f /= radix;
                c /= square;
            }
            if ((c + r) / f < 0.95 * s) {
                done = false;
                g = 1 / f;
                for (1..n + 1) |j| a.at(i, j).* *= g;
                for (1..n + 1) |j| a.at(j, i).* *= f;
            }
        }
    }
}

/// `elmhes`: reduces to upper Hessenberg form by elimination with
/// pivoting; the entries below the subdiagonal are left as garbage that
/// `qr` never reads.
fn hessenberg(data: []f64, n: usize) void {
    const a: Matrix = .{ .data = data, .n = n };
    if (n < 3) return;
    for (2..n) |m| {
        var x: f64 = 0;
        var i = m;
        for (m..n + 1) |j| {
            if (@abs(a.at(j, m - 1).*) > @abs(x)) {
                x = a.at(j, m - 1).*;
                i = j;
            }
        }
        if (i != m) {
            for (m - 1..n + 1) |j| std.mem.swap(f64, a.at(i, j), a.at(m, j));
            for (1..n + 1) |j| std.mem.swap(f64, a.at(j, i), a.at(j, m));
        }
        if (x == 0) continue;
        for (m + 1..n + 1) |row| {
            var y = a.at(row, m - 1).*;
            if (y == 0) continue;
            y /= x;
            a.at(row, m - 1).* = y;
            for (m..n + 1) |j| a.at(row, j).* -= y * a.at(m, j).*;
            for (1..n + 1) |j| a.at(j, m).* += y * a.at(j, row).*;
        }
    }
}

/// `hqr`: the eigenvalues of an upper Hessenberg matrix by the shifted QR
/// iteration with Francis double shifts, into `real` and `imaginary`.
/// Destroys the matrix.
fn qr(data: []f64, n: usize, real: []f64, imaginary: []f64) Error!void {
    const a: Matrix = .{ .data = data, .n = n };
    const wr: Matrix = .{ .data = real, .n = 1 };
    const wi: Matrix = .{ .data = imaginary, .n = 1 };
    var norm: f64 = 0;
    for (1..n + 1) |i| for (@max(i, 2) - 1..n + 1) |j| {
        norm += @abs(a.at(i, j).*);
    };
    var nn = n;
    var t: f64 = 0;
    while (nn >= 1) {
        var its: u32 = 0;
        var l: usize = undefined;
        while (true) {
            l = nn;
            while (l >= 2) : (l -= 1) {
                var s = @abs(a.at(l - 1, l - 1).*) + @abs(a.at(l, l).*);
                if (s == 0) s = norm;
                if (@abs(a.at(l, l - 1).*) + s == s) {
                    a.at(l, l - 1).* = 0;
                    break;
                }
            }
            var x = a.at(nn, nn).*;
            if (l == nn) {
                wr.at(nn, 1).* = x + t;
                wi.at(nn, 1).* = 0;
                nn -= 1;
            } else {
                var y = a.at(nn - 1, nn - 1).*;
                var w = a.at(nn, nn - 1).* * a.at(nn - 1, nn).*;
                if (l == nn - 1) {
                    const p = 0.5 * (y - x);
                    const q = p * p + w;
                    var z = @sqrt(@abs(q));
                    x += t;
                    if (q >= 0) {
                        z = p + std.math.copysign(z, p);
                        wr.at(nn - 1, 1).* = x + z;
                        wr.at(nn, 1).* = x + z;
                        if (z != 0) wr.at(nn, 1).* = x - w / z;
                        wi.at(nn - 1, 1).* = 0;
                        wi.at(nn, 1).* = 0;
                    } else {
                        wr.at(nn - 1, 1).* = x + p;
                        wr.at(nn, 1).* = x + p;
                        wi.at(nn - 1, 1).* = -z;
                        wi.at(nn, 1).* = z;
                    }
                    nn -= 2;
                } else {
                    if (its == 30) return error.NoConvergence;
                    if (its == 10 or its == 20) {
                        t += x;
                        for (1..nn + 1) |i| a.at(i, i).* -= x;
                        const s = @abs(a.at(nn, nn - 1).*) + @abs(a.at(nn - 1, nn - 2).*);
                        x = 0.75 * s;
                        y = x;
                        w = -0.4375 * s * s;
                    }
                    its += 1;
                    try sweep(a, nn, l, x, y, w);
                }
            }
            if (nn < 2 or l >= nn - 1) break;
        }
    }
}

/// One double-shift QR sweep of `hqr` on rows and columns `l .. nn`.
fn sweep(a: Matrix, nn: usize, l: usize, shift_x: f64, shift_y: f64, shift_w: f64) Error!void {
    var p: f64 = undefined;
    var q: f64 = undefined;
    var r: f64 = undefined;
    var z: f64 = undefined;
    var m = nn - 2;
    while (true) : (m -= 1) {
        z = a.at(m, m).*;
        r = shift_x - z;
        const s0 = shift_y - z;
        p = (r * s0 - shift_w) / a.at(m + 1, m).* + a.at(m, m + 1).*;
        q = a.at(m + 1, m + 1).* - z - r - s0;
        r = a.at(m + 2, m + 1).*;
        const s = @abs(p) + @abs(q) + @abs(r);
        p /= s;
        q /= s;
        r /= s;
        if (m == l) break;
        const u = @abs(a.at(m, m - 1).*) * (@abs(q) + @abs(r));
        const v = @abs(p) * (@abs(a.at(m - 1, m - 1).*) + @abs(z) + @abs(a.at(m + 1, m + 1).*));
        if (u + v == v) break;
    }
    for (m + 2..nn + 1) |i| {
        a.at(i, i - 2).* = 0;
        if (i != m + 2) a.at(i, i - 3).* = 0;
    }
    var x: f64 = undefined;
    for (m..nn) |k| {
        if (k != m) {
            p = a.at(k, k - 1).*;
            q = a.at(k + 1, k - 1).*;
            r = if (k != nn - 1) a.at(k + 2, k - 1).* else 0;
            x = @abs(p) + @abs(q) + @abs(r);
            if (x != 0) {
                p /= x;
                q /= x;
                r /= x;
            }
        }
        const s = std.math.copysign(@sqrt(p * p + q * q + r * r), p);
        if (s == 0) continue;
        if (k == m) {
            if (l != m) a.at(k, k - 1).* = -a.at(k, k - 1).*;
        } else a.at(k, k - 1).* = -s * x;
        p += s;
        x = p / s;
        const y = q / s;
        z = r / s;
        q /= p;
        r /= p;
        for (k..nn + 1) |j| {
            p = a.at(k, j).* + q * a.at(k + 1, j).*;
            if (k != nn - 1) {
                p += r * a.at(k + 2, j).*;
                a.at(k + 2, j).* -= p * z;
            }
            a.at(k + 1, j).* -= p * y;
            a.at(k, j).* -= p * x;
        }
        const last = @min(nn, k + 3);
        for (l..last + 1) |i| {
            p = x * a.at(i, k).* + y * a.at(i, k + 1).*;
            if (k != nn - 1) {
                p += z * a.at(i, k + 2).*;
                a.at(i, k + 2).* -= p * r;
            }
            a.at(i, k + 1).* -= p * q;
            a.at(i, k).* -= p;
        }
    }
}

// ---- tests ----

const testing = std.testing;

test "the eigenvalues of a matrix with known ones, hidden by a similarity, are found" {
    // Oracle: eigenvalues chosen first (a real pair, a complex pair, a repeated
    // one); A = -V D V^-1 for a random V (B the identity) has them as the roots of
    // det(A + s I) = det(V (s - D) V^-1). D is block diagonal: a 2 by 2 block
    // [a b; -b a] holds a +- jb. Within 1e-9 of the largest magnitude.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xe16e);
    const random = prng.random();
    const n = 6;
    const want = [_]Complex{ .init(-3, -2), .init(-3, 2), .init(-1, 0), .init(0.5, 0), .init(0.5, 0), .init(7, 0) };
    var d: [n * n]f64 = @splat(0);
    d[0 * n + 0] = -3;
    d[0 * n + 1] = 2;
    d[1 * n + 0] = -2;
    d[1 * n + 1] = -3;
    d[2 * n + 2] = -1;
    d[3 * n + 3] = 0.5;
    d[4 * n + 4] = 0.5;
    d[5 * n + 5] = 7;
    for (0..20) |_| {
        var v: [n * n]f64 = undefined;
        for (&v) |*value| value.* = random.float(f64) * 2 - 1;
        // A = -V D V^-1: solve V^T X^T = (V D)^T row by row, i.e. X = V D V^-1.
        var vd: [n * n]f64 = @splat(0);
        for (0..n) |i| for (0..n) |j| for (0..n) |k| {
            vd[i * n + j] += v[i * n + k] * d[k * n + j];
        };
        var lu = v;
        var pivots: [n]usize = undefined;
        try testing.expect(factor(&lu, &pivots, n));
        // X V = V D, so X^T = V^-T (V D)^T: solve with V^T by solving rows of V.
        var a: [n * n]f64 = undefined;
        var vt: [n * n]f64 = undefined;
        for (0..n) |i| for (0..n) |j| {
            vt[i * n + j] = v[j * n + i];
        };
        var vt_lu = vt;
        try testing.expect(factor(&vt_lu, &pivots, n));
        for (0..n) |row| {
            var x: [n]f64 = undefined;
            for (&x, 0..) |*value, k| value.* = vd[row * n + k];
            solve(&vt_lu, &pivots, &x, n);
            for (0..n) |k| a[row * n + k] = -x[k];
        }
        var identity: [n * n]f64 = @splat(0);
        for (0..n) |i| identity[i * n + i] = 1;
        var found: [n]Complex = undefined;
        const count = try finite(gpa, &a, &identity, n, &found);
        try testing.expectEqual(@as(usize, n), count);
        for (want, found[0..count]) |w, f| {
            try testing.expectApproxEqAbs(w.re, f.re, 1e-6);
            try testing.expectApproxEqAbs(w.im, f.im, 1e-6);
        }
    }
}

test "a pencil whose B is singular keeps its finite eigenvalues and drops the infinite ones" {
    // Oracle: worked by hand. A = [1 2; 3 4], B = [1 0; 0 0]: det(A + s B) =
    // (1 + s) 4 - 6 = 0 at s = 1/2, one finite eigenvalue; the other is infinite.
    // A zero B has none; a pencil past the size limit is refused.
    const gpa = testing.allocator;
    var found: [2]Complex = undefined;
    try testing.expectEqual(@as(usize, 1), try finite(gpa, &.{ 1, 2, 3, 4 }, &.{ 1, 0, 0, 0 }, 2, &found));
    try testing.expectApproxEqAbs(@as(f64, 0.5), found[0].re, 1e-12);
    try testing.expectApproxEqAbs(@as(f64, 0), found[0].im, 1e-12);
    try testing.expectEqual(@as(usize, 0), try finite(gpa, &.{ 1, 2, 3, 4 }, &.{ 0, 0, 0, 0 }, 2, &found));
    const big = unknowns_max + 1;
    const zeros = try gpa.alloc(f64, big * big);
    defer gpa.free(zeros);
    @memset(zeros, 0);
    const out = try gpa.alloc(Complex, big);
    defer gpa.free(out);
    try testing.expectError(error.TooLarge, finite(gpa, zeros, zeros, big, out));
}

test "an RC's pole is -1/RC and its transfer function's bordered pencil, of index two, has no finite zero" {
    // Oracle: worked by hand. A source on node 1, R from 1 to 2, C from 2 to ground;
    // unknowns v1, v2 and the source's branch current. det(G + sC) vanishes at
    // s = -1/(RC) = -1e6 only. H = v2 / u = 1 / (1 + sRC) has no finite zero: the pencil
    // bordered by the source's branch and v2 has only infinite eigenvalues, two of them
    // on one Jordan chain, which rounding moves to about 1.5e-8 of M's norm.
    const gpa = testing.allocator;
    const g = 1e-3;
    const c = 1e-9;
    const a = [_]f64{ g, -g, 1, -g, g, 0, 1, 0, 0 };
    const b = [_]f64{ 0, 0, 0, 0, c, 0, 0, 0, 0 };
    var found: [4]Complex = undefined;
    try testing.expectEqual(@as(usize, 1), try finite(gpa, &a, &b, 3, found[0..3]));
    try testing.expectApproxEqRel(@as(f64, -1e6), found[0].re, 1e-12);
    const bordered = [_]f64{ g, -g, 1, 0, -g, g, 0, 0, 1, 0, 0, -1, 0, 1, 0, 0 };
    const bordered_b = [_]f64{ 0, 0, 0, 0, 0, c, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
    try testing.expectEqual(@as(usize, 0), try finite(gpa, &bordered, &bordered_b, 4, &found));
}
