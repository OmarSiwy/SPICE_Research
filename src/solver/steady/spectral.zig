//! The fast axis of a periodic steady state: a sample count `S` and an
//! angular frequency in; the sample times, the spectral differentiation
//! matrix and the discrete Fourier transform between a period's samples and
//! its harmonics out. A waveform is held as `S` equally spaced samples of
//! one period (the collocation basis); harmonic balance writes `d/dt` as the
//! matrix `D` acting on the samples, and its preconditioner moves a residual
//! to harmonics, where `G + jkwC` decouples, and back. Plane layout: each
//! entry's samples (or harmonics) adjacent, `[entry * S + sample]`, the
//! lanes of a stage or a factor. Every sum runs in index order, so a
//! transform's bytes depend on its input alone.
//! Cites: circuit-sim-by-hand `analyses/07-harmonic-balance.md` section 1
//! (the spectral differentiation matrix `D` on the samples, the Jacobian
//! `diag(g_n) + D diag(c_n)`) and `scripts/s05_hb.py` (`Dmat`, odd `S`);
//! Trefethen, Spectral Methods in MATLAB, SIAM 2000, chapter 3 (`D` for
//! even `S`, the cotangent form, the Nyquist mode's derivative zero).
//!
//! Contents:
//! - `pub const samples_max`: the most samples one period holds.
//! - `pub const Roots = struct`: the unit roots of one sample count, caller-owned.
//!     - `pub fn fill(roots: Roots) void`
//! - `pub fn harmonicOf(samples: u32, index: u32) i32`: the harmonic number a transform's index holds.
//! - `pub fn differentiation(samples: u32, omega: f64, out: []f64) void`: `D`, row by row.
//! - `pub fn forwardReal(roots: Roots, x: []const f64, out: Split([]f64)) void`
//! - `pub fn inverseReal(roots: Roots, in: Split([]const f64), out: []f64) void`
//! - `pub fn forward(roots: Roots, x: Split([]const f64), out: Split([]f64)) void`
//! - `pub fn inverse(roots: Roots, in: Split([]const f64), out: Split([]f64)) void`

const std = @import("std");
const assert = std.debug.assert;
const Split = @import("../linear/sparse_lu/root.zig").Split;

/// The most samples one period holds: 2K + 1 for K = 200 harmonics, or a
/// shooting orbit of 401 steps. `D` is dense, `S^2` values.
pub const samples_max = 401;

/// The unit roots `exp(-2 pi j m / S)` of one sample count, `m = 0 .. S-1`,
/// in two caller-owned arrays of `S` values each.
pub const Roots = struct {
    cos: []f64,
    sin: []f64,

    /// Writes the roots: `cos[m] = cos(2 pi m / S)`, `sin[m] = sin(2 pi m / S)`.
    /// Asserts two arrays of one length, at most `samples_max`.
    pub fn fill(roots: Roots) void {
        assert(roots.cos.len == roots.sin.len);
        assert(roots.cos.len <= samples_max);
        const s: f64 = @floatFromInt(roots.cos.len);
        for (roots.cos, roots.sin, 0..) |*c, *sn, m| {
            const angle = 2 * std.math.pi * @as(f64, @floatFromInt(m)) / s;
            c.* = @cos(angle);
            sn.* = @sin(angle);
        }
    }
};

/// The harmonic number transform index `index` holds among `samples`:
/// `0, 1, ..., S/2` then the negative ones, as a discrete transform orders
/// them. Asserts that the index exists.
pub fn harmonicOf(samples: u32, index: u32) i32 {
    assert(index < samples);
    assert(samples <= samples_max);
    const k: i32 = @intCast(index);
    return if (2 * index <= samples) k else k - @as(i32, @intCast(samples));
}

/// The spectral differentiation matrix of `samples` equally spaced samples
/// of a period at angular frequency `omega`, row-major into `out`: `(D x)_n`
/// is the derivative at sample `n` of the trigonometric interpolant of `x`.
/// Odd `S`: `D[n][m] = (omega / 2) (-1)^(n-m) / sin(pi (n-m) / S)`; even
/// `S`: the cotangent in place of the cosecant. Allocates nothing.
/// Asserts `2 <= samples <= samples_max` and `out` of `S^2` values.
pub fn differentiation(samples: u32, omega: f64, out: []f64) void {
    assert(samples >= 2);
    assert(samples <= samples_max);
    assert(out.len == @as(usize, samples) * samples);
    const s: f64 = @floatFromInt(samples);
    for (0..samples) |n| for (0..samples) |m| {
        const at = n * samples + m;
        if (n == m) {
            out[at] = 0;
            continue;
        }
        const lag: f64 = @as(f64, @floatFromInt(n)) - @as(f64, @floatFromInt(m));
        const sign: f64 = if (@mod(@as(i64, @intCast(n)) - @as(i64, @intCast(m)), 2) == 0) 1 else -1;
        const angle = std.math.pi * lag / s;
        const shape = if (samples % 2 == 1) 1 / @sin(angle) else @cos(angle) / @sin(angle);
        out[at] = 0.5 * omega * sign * shape;
    };
    // Each row annihilates a constant: the derivative of a constant is zero.
    if (std.debug.runtime_safety) assert(@abs(sumRow(out[0..samples])) <= 1e-9 * @abs(omega) * s);
}

/// The harmonics `X_k = (1/S) sum_n x_n exp(-jk 2 pi n / S)`, `k = 0 ..
/// H-1`, of every entry's `S` real samples: `x[entry * S + n]` in,
/// `out[entry * H + k]` out, with `H = out.re.len / entries`. A real
/// waveform's negative harmonics are the conjugates. Allocates nothing.
/// Asserts whole entries and `H <= S/2 + 1`.
pub fn forwardReal(roots: Roots, x: []const f64, out: Split([]f64)) void {
    const samples = roots.cos.len;
    assert(x.len % samples == 0);
    const entries = x.len / samples;
    const harmonics = out.re.len / entries;
    assert(out.re.len == entries * harmonics);
    assert(2 * (harmonics - 1) <= samples);
    const scale = 1 / @as(f64, @floatFromInt(samples));
    for (0..entries) |entry| for (0..harmonics) |k| {
        var re: f64 = 0;
        var im: f64 = 0;
        for (x[entry * samples ..][0..samples], 0..) |value, n| {
            const m = (k * n) % samples;
            re += value * roots.cos[m];
            im -= value * roots.sin[m];
        }
        out.re[entry * harmonics + k] = re * scale;
        out.im[entry * harmonics + k] = im * scale;
    };
}

/// The real samples `x_n = Re X_0 + 2 sum_(k>=1) Re(X_k exp(jk 2 pi n / S))`
/// of every entry's harmonics `k = 0 .. H-1`, the inverse of `forwardReal`
/// on an odd sample count. Allocates nothing. Asserts whole entries, an odd
/// `S` and `H = (S + 1) / 2`.
pub fn inverseReal(roots: Roots, in: Split([]const f64), out: []f64) void {
    const samples = roots.cos.len;
    assert(samples % 2 == 1);
    assert(out.len % samples == 0);
    const entries = out.len / samples;
    const harmonics = (samples + 1) / 2;
    assert(in.re.len == entries * harmonics);
    for (0..entries) |entry| for (0..samples) |n| {
        const row = entry * harmonics;
        var value = in.re[row];
        for (1..harmonics) |k| {
            const m = (k * n) % samples;
            value += 2 * (in.re[row + k] * roots.cos[m] - in.im[row + k] * roots.sin[m]);
        }
        out[entry * samples + n] = value;
    };
}

/// The harmonics of every entry's `S` complex samples, transform index
/// `i` holding harmonic `harmonicOf(S, i)`: `X_i = (1/S) sum_n x_n
/// exp(-j 2 pi i n / S)`. Allocates nothing. Asserts planes of one length,
/// whole entries.
pub fn forward(roots: Roots, x: Split([]const f64), out: Split([]f64)) void {
    transform(roots, x, out, -1, 1 / @as(f64, @floatFromInt(roots.cos.len)));
}

/// The complex samples `x_n = sum_i X_i exp(j 2 pi i n / S)` of every
/// entry's harmonics, the inverse of `forward`. Allocates nothing.
/// Asserts planes of one length, whole entries.
pub fn inverse(roots: Roots, in: Split([]const f64), out: Split([]f64)) void {
    transform(roots, in, out, 1, 1);
}

// ---- private ----

fn sumRow(row: []const f64) f64 {
    var sum: f64 = 0;
    for (row) |value| sum += value;
    return sum;
}

/// `out_i = scale sum_n in_n exp(sign j 2 pi i n / S)` per entry.
fn transform(roots: Roots, in: Split([]const f64), out: Split([]f64), sign: f64, scale: f64) void {
    const samples = roots.cos.len;
    assert(in.re.len == in.im.len);
    assert(out.re.len == in.re.len);
    assert(out.im.len == in.re.len);
    assert(in.re.len % samples == 0);
    for (0..in.re.len / samples) |entry| for (0..samples) |i| {
        var re: f64 = 0;
        var im: f64 = 0;
        const row = entry * samples;
        for (0..samples) |n| {
            const m = (i * n) % samples;
            const c = roots.cos[m];
            const s = sign * roots.sin[m];
            re += in.re[row + n] * c - in.im[row + n] * s;
            im += in.re[row + n] * s + in.im[row + n] * c;
        }
        out.re[row + i] = re * scale;
        out.im[row + i] = im * scale;
    };
}

// ---- tests ----

const testing = std.testing;

fn rootsOf(comptime samples: usize, cos: *[samples]f64, sin: *[samples]f64) Roots {
    const roots: Roots = .{ .cos = cos, .sin = sin };
    roots.fill();
    return roots;
}

test "D differentiates every harmonic the samples resolve, at odd and even counts" {
    // Oracle: the derivative of sin(k w t + 0.3) is k w cos(k w t + 0.3), worked
    // pointwise. D is exact on every harmonic below the Nyquist one (Trefethen 3), so
    // the only error is rounding.
    const omega = 2 * std.math.pi * 1e4;
    inline for (.{ 7, 8, 17 }) |samples| {
        var d: [samples * samples]f64 = undefined;
        differentiation(samples, omega, &d);
        for (1..(samples - 1) / 2 + 1) |k| {
            const kw = @as(f64, @floatFromInt(k)) * omega;
            var x: [samples]f64 = undefined;
            for (&x, 0..) |*value, n| value.* = @sin(kw * @as(f64, @floatFromInt(n)) / (omega * samples) * 2 * std.math.pi + 0.3);
            for (0..samples) |n| {
                var dx: f64 = 0;
                for (0..samples) |m| dx += d[n * samples + m] * x[m];
                const t = 2 * std.math.pi * @as(f64, @floatFromInt(n)) / samples;
                try testing.expectApproxEqAbs(kw * @cos(@as(f64, @floatFromInt(k)) * t + 0.3), dx, 1e-9 * kw);
            }
        }
    }
}

test "a real waveform's harmonics are its cosine and sine amplitudes, and the inverse returns its samples" {
    // Oracle: x = 0.5 + 0.2 cos(t) - 0.1 sin(3t) has X_0 = 0.5, X_1 = 0.1, X_3 = 0.05 j
    // (X_k = (a_k - j b_k) / 2), every other harmonic zero; the round trip is exact
    // to rounding.
    const samples = 7;
    var cos: [samples]f64 = undefined;
    var sin: [samples]f64 = undefined;
    const roots = rootsOf(samples, &cos, &sin);
    var x: [samples]f64 = undefined;
    for (&x, 0..) |*value, n| {
        const t = 2 * std.math.pi * @as(f64, @floatFromInt(n)) / samples;
        value.* = 0.5 + 0.2 * @cos(t) - 0.1 * @sin(3 * t);
    }
    var re: [4]f64 = undefined;
    var im: [4]f64 = undefined;
    forwardReal(roots, &x, .{ .re = &re, .im = &im });
    const want_re = [4]f64{ 0.5, 0.1, 0, 0 };
    const want_im = [4]f64{ 0, 0, 0, 0.05 };
    for (re, im, want_re, want_im) |a, b, wa, wb| {
        try testing.expectApproxEqAbs(wa, a, 1e-15);
        try testing.expectApproxEqAbs(wb, b, 1e-15);
    }
    var back: [samples]f64 = undefined;
    inverseReal(roots, .{ .re = &re, .im = &im }, &back);
    for (x, back) |a, b| try testing.expectApproxEqAbs(a, b, 1e-15);
}

test "the complex transform's inverse returns its samples, and index S-1 holds harmonic -1" {
    // Oracle: exp(-j t) samples have their only harmonic at -1, which a transform of 5
    // samples orders at index 4; the round trip is exact to rounding.
    const samples = 5;
    var cos: [samples]f64 = undefined;
    var sin: [samples]f64 = undefined;
    const roots = rootsOf(samples, &cos, &sin);
    var x_re: [samples]f64 = undefined;
    var x_im: [samples]f64 = undefined;
    for (&x_re, &x_im, 0..) |*re, *im, n| {
        const t = 2 * std.math.pi * @as(f64, @floatFromInt(n)) / samples;
        re.* = @cos(t);
        im.* = -@sin(t);
    }
    var h_re: [samples]f64 = undefined;
    var h_im: [samples]f64 = undefined;
    forward(roots, .{ .re = &x_re, .im = &x_im }, .{ .re = &h_re, .im = &h_im });
    try testing.expectEqual(@as(i32, -1), harmonicOf(samples, 4));
    for (h_re, h_im, 0..) |re, im, index| {
        try testing.expectApproxEqAbs(@as(f64, if (index == 4) 1 else 0), re, 1e-15);
        try testing.expectApproxEqAbs(@as(f64, 0), im, 1e-15);
    }
    var b_re: [samples]f64 = undefined;
    var b_im: [samples]f64 = undefined;
    inverse(roots, .{ .re = &h_re, .im = &h_im }, .{ .re = &b_re, .im = &b_im });
    for (x_re, x_im, b_re, b_im) |a, b, c, d| {
        try testing.expectApproxEqAbs(a, c, 1e-15);
        try testing.expectApproxEqAbs(b, d, 1e-15);
    }
}
