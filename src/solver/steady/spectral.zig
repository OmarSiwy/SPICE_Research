//! The fast axis of a periodic steady state: a sample count `S` and an
//! angular frequency in; the spectral differentiation matrix, the discrete
//! Fourier transform between a period's samples and its harmonics, and
//! their means out. A waveform is held as `S` equally spaced samples of
//! one period (the collocation basis); harmonic balance writes `d/dt` as the
//! matrix `D` acting on the samples, and its preconditioner moves a residual
//! to harmonics, where `G + jkwC` decouples, and back. Plane layout: each
//! entry's samples (or harmonics) adjacent, `[entry * S + sample]`, the
//! lanes of a stage or a factor. A sum takes `width` samples or harmonics of
//! the answer at once and runs over its input in order, one product after the
//! other, so a transform's bytes are those of the plain sums.
//! Cites: circuit-sim-by-hand `analyses/07-harmonic-balance.md` sections 1
//! (the spectral differentiation matrix `D` on the samples, the Jacobian
//! `diag(g_n) + D diag(c_n)`) and 7 (`G_avg`, `C_avg`) and `scripts/s05_hb.py`
//! (`Dmat`, odd `S`); Trefethen, Spectral Methods in MATLAB, SIAM 2000,
//! chapter 3 (`D` for even `S`, the cotangent form, the Nyquist mode's
//! derivative zero); docs/DECISIONS.md P16.
//!
//! Contents:
//! - `pub const samples_max`: the most samples one period holds.
//! - `pub const Roots = struct`: the unit roots of one sample count, caller-owned.
//!     - `pub fn size(samples: usize) usize`
//!     - `pub fn fill(roots: Roots) void`
//! - `pub fn harmonicOf(samples: u32, index: u32) i32`: the harmonic number a transform's index holds.
//! - `pub fn lagsOf(samples: usize) usize`: the values `D` is kept in.
//! - `pub fn differentiation(samples: u32, omega: f64, out: []f64) void`: `D`, one value a lag.
//! - `pub fn derive(d: []const f64, samples: u32, values: []const f64, out: []f64, sign: f64) void`: `D` applied.
//! - `pub fn mean(values: []const f64, samples: u32, out: []f64) void`
//! - `pub fn forwardReal(roots: Roots, x: []const f64, out: Split([]f64)) void`
//! - `pub fn inverseReal(roots: Roots, in: Split([]const f64), out: []f64) void`
//! - `pub fn forward(roots: Roots, x: Split([]const f64), out: Split([]f64)) void`
//! - `pub fn inverse(roots: Roots, in: Split([]const f64), out: Split([]f64)) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const Split = @import("../linear/sparse_lu/root.zig").Split;

/// The most samples one period holds: 2K + 1 for K = 200 harmonics, or a
/// shooting orbit of 401 steps.
pub const samples_max = 401;

/// The unit roots `exp(2 pi j k n / S)` of one sample count in a caller-owned
/// table, in the order the transforms read them: `width` values of `k` (the
/// last ones past `S` go round once more), for each a row per `n` of cosines,
/// then of sines. `k` and `n` may change places.
pub const Roots = struct {
    samples: u32,
    table: []f64,

    /// The length of the table of `samples` samples.
    pub fn size(samples: usize) usize {
        return 2 * samples * std.mem.alignForward(usize, samples, width);
    }

    /// Writes the roots, each of the `S` angles worked out once.
    /// Asserts a table of `size(S)` values, `S` at most `samples_max`.
    pub fn fill(roots: Roots) void {
        const count: usize = roots.samples;
        assert(count <= samples_max);
        assert(roots.table.len == size(count));
        var angles: [2][samples_max]f64 = undefined;
        for (angles[0][0..count], angles[1][0..count], 0..) |*cos, *sin, m| {
            const angle = 2 * std.math.pi * @as(f64, @floatFromInt(m)) / @as(f64, @floatFromInt(count));
            cos.* = @cos(angle);
            sin.* = @sin(angle);
        }
        for (0..count) |n| {
            var turned: usize = 0; // k n mod S
            for (0..std.mem.alignForward(usize, count, width)) |k| {
                const at = 2 * ((k / width * count + n) * width) + k % width;
                roots.table[at] = angles[0][turned];
                roots.table[at + width] = angles[1][turned];
                turned = if (turned + n >= count) turned + n - count else turned + n;
            }
        }
    }

    /// The cosines and sines of `k = first .. first + width` against `n`.
    inline fn row(roots: Roots, first: usize, n: usize) [2]F.V {
        const at = 2 * (first * roots.samples + n * width);
        return .{ F.load(roots.table, at), F.load(roots.table, at + width) };
    }
};

/// The values of an answer that one pass over the input makes. Four vectors
/// of four: with fewer the adder waits for its own last sum.
const width = 16;
const F = core.lanes.Lanes(f64, width);

/// The harmonic number transform index `index` holds among `samples`:
/// `0, 1, ..., S/2` then the negative ones, as a discrete transform orders
/// them. Asserts that the index exists.
pub fn harmonicOf(samples: u32, index: u32) i32 {
    assert(index < samples);
    assert(samples <= samples_max);
    const k: i32 = @intCast(index);
    return if (2 * index <= samples) k else k - @as(i32, @intCast(samples));
}

/// The length of `D`'s table for `samples` samples: the lags `1 - S .. S - 1`
/// and as many past them as `derive`'s last lanes read.
pub fn lagsOf(samples: usize) usize {
    return samples - 1 + std.mem.alignForward(usize, samples, width);
}

/// The spectral differentiation matrix of `samples` equally spaced samples
/// of a period at angular frequency `omega`: `(D x)_n` is the derivative at
/// sample `n` of the trigonometric interpolant of `x`. An entry hangs on
/// `n - m` alone, so `out[S - 1 + n - m]` holds `D[n][m]`, zero past the last lag.
/// Odd `S`: `D[n][m] = (omega / 2) (-1)^(n-m) / sin(pi (n-m) / S)`; even
/// `S`: the cotangent in place of the cosecant. Allocates nothing.
/// Asserts `2 <= samples <= samples_max` and `out` of `lagsOf(S)` values.
pub fn differentiation(samples: u32, omega: f64, out: []f64) void {
    assert(samples >= 2);
    assert(samples <= samples_max);
    assert(out.len == lagsOf(samples));
    const s: f64 = @floatFromInt(samples);
    @memset(out, 0);
    for (1..samples) |lag| {
        const sign: f64 = if (lag % 2 == 0) 1 else -1;
        const angle = std.math.pi * @as(f64, @floatFromInt(lag)) / s;
        const shape = if (samples % 2 == 1) 1 / @sin(angle) else @cos(angle) / @sin(angle);
        out[samples - 1 + lag] = 0.5 * omega * sign * shape;
        out[samples - 1 - lag] = -out[samples - 1 + lag];
    }
}

/// `out[e * S + n] += sign * sum_m D[n][m] values[e * S + m]` for every
/// entry `e`: `D` (`sign = 1`) or `D^T = -D` (`sign = -1`) of
/// `differentiation` applied to each entry's samples. Allocates nothing.
/// Asserts the sizes.
pub fn derive(d: []const f64, samples: u32, values: []const f64, out: []f64, sign: f64) void {
    assert(d.len == lagsOf(samples));
    assert(values.len == out.len);
    assert(values.len % samples == 0);
    for (0..values.len / samples) |entry| {
        const from = values[entry * samples ..][0..samples];
        const into = out[entry * samples ..][0..samples];
        var first: usize = 0;
        while (first < samples) : (first += width) {
            var sums = F.splat(0);
            for (from, 0..) |value, m| sums += F.splat(value) * F.load(d, samples - 1 - m + first);
            const lanes: [width]f64 = sums;
            const count = @min(width, samples - first);
            for (into[first..][0..count], lanes[0..count]) |*value, sum| value.* += sign * sum;
        }
    }
}

/// Each slot's mean over the period, `out[slot] = sum_n values[slot * S +
/// n] / S`. Allocates nothing. Asserts the sizes.
pub fn mean(values: []const f64, samples: u32, out: []f64) void {
    assert(samples >= 1);
    assert(values.len == out.len * samples);
    for (out, 0..) |*average, slot| {
        var sum: f64 = 0;
        for (values[slot * samples ..][0..samples]) |value| sum += value;
        average.* = sum / @as(f64, @floatFromInt(samples));
    }
}

/// The harmonics `X_k = (1/S) sum_n x_n exp(-jk 2 pi n / S)`, `k = 0 ..
/// H-1`, of every entry's `S` real samples: `x[entry * S + n]` in,
/// `out[entry * H + k]` out, with `H = out.re.len / entries`. A real
/// waveform's negative harmonics are the conjugates. Allocates nothing.
/// Asserts whole entries and `H <= S/2 + 1`.
pub fn forwardReal(roots: Roots, x: []const f64, out: Split([]f64)) void {
    const samples: usize = roots.samples;
    assert(x.len % samples == 0);
    const entries = x.len / samples;
    const harmonics = out.re.len / entries;
    assert(out.re.len == entries * harmonics);
    assert(2 * (harmonics - 1) <= samples);
    const scale = F.splat(1 / @as(f64, @floatFromInt(samples)));
    for (0..entries) |entry| {
        var first: usize = 0;
        while (first < harmonics) : (first += width) {
            var re = F.splat(0);
            var im = F.splat(0);
            for (x[entry * samples ..][0..samples], 0..) |value, n| {
                const cos, const sin = roots.row(first, n);
                re += F.splat(value) * cos;
                im -= F.splat(value) * sin;
            }
            keep(out.re[entry * harmonics ..][0..harmonics], first, re * scale);
            keep(out.im[entry * harmonics ..][0..harmonics], first, im * scale);
        }
    }
}

/// The real samples `x_n = Re X_0 + 2 sum_(k>=1) Re(X_k exp(jk 2 pi n / S))`
/// of every entry's harmonics `k = 0 .. H-1`, the inverse of `forwardReal`
/// on an odd sample count. Allocates nothing. Asserts whole entries, an odd
/// `S` and `H = (S + 1) / 2`.
pub fn inverseReal(roots: Roots, in: Split([]const f64), out: []f64) void {
    const samples: usize = roots.samples;
    assert(samples % 2 == 1);
    assert(out.len % samples == 0);
    const entries = out.len / samples;
    const harmonics = (samples + 1) / 2;
    assert(in.re.len == entries * harmonics);
    for (0..entries) |entry| {
        const row = entry * harmonics;
        var first: usize = 0;
        while (first < samples) : (first += width) {
            var sums = F.splat(in.re[row]);
            for (in.re[row + 1 ..][0 .. harmonics - 1], in.im[row + 1 ..][0 .. harmonics - 1], 1..) |re, im, k| {
                const cos, const sin = roots.row(first, k);
                sums += F.splat(2 * re) * cos - F.splat(2 * im) * sin;
            }
            keep(out[entry * samples ..][0..samples], first, sums);
        }
    }
}

/// The harmonics of every entry's `S` complex samples, transform index
/// `i` holding harmonic `harmonicOf(S, i)`: `X_i = (1/S) sum_n x_n
/// exp(-j 2 pi i n / S)`. Allocates nothing. Asserts planes of one length,
/// whole entries.
pub fn forward(roots: Roots, x: Split([]const f64), out: Split([]f64)) void {
    transform(roots, x, out, 1 / @as(f64, @floatFromInt(roots.samples)));
}

/// The complex samples `x_n = sum_i X_i exp(j 2 pi i n / S)` of every
/// entry's harmonics, the inverse of `forward`: the same sums with the real
/// and the imaginary parts in each other's place. Allocates nothing.
/// Asserts planes of one length, whole entries.
pub fn inverse(roots: Roots, in: Split([]const f64), out: Split([]f64)) void {
    transform(roots, .{ .re = in.im, .im = in.re }, .{ .re = out.im, .im = out.re }, 1);
}

// ---- private ----

/// `out_i = scale sum_n in_n exp(-j 2 pi i n / S)` per entry.
fn transform(roots: Roots, in: Split([]const f64), out: Split([]f64), scale: f64) void {
    const samples: usize = roots.samples;
    assert(in.re.len == in.im.len);
    assert(out.re.len == in.re.len);
    assert(out.im.len == in.re.len);
    assert(in.re.len % samples == 0);
    for (0..in.re.len / samples) |entry| {
        const row = entry * samples;
        var first: usize = 0;
        while (first < samples) : (first += width) {
            var re = F.splat(0);
            var im = F.splat(0);
            for (in.re[row..][0..samples], in.im[row..][0..samples], 0..) |a, b, n| {
                const cos, const sin = roots.row(first, n);
                re += F.splat(a) * cos + F.splat(b) * sin;
                im += F.splat(b) * cos - F.splat(a) * sin;
            }
            keep(out.re[row..][0..samples], first, re * F.splat(scale));
            keep(out.im[row..][0..samples], first, im * F.splat(scale));
        }
    }
}

/// Writes of `lanes` what `out` has room for from `first` on.
inline fn keep(out: []f64, first: usize, lanes: F.V) void {
    const values: [width]f64 = lanes;
    const count = @min(width, out.len - first);
    @memcpy(out[first..][0..count], values[0..count]);
}

// ---- tests ----

const testing = std.testing;

fn rootsOf(comptime samples: u32, table: *[Roots.size(samples)]f64) Roots {
    const roots: Roots = .{ .samples = samples, .table = table };
    roots.fill();
    return roots;
}

test "D differentiates every harmonic the samples resolve, at odd and even counts" {
    // Oracle: the derivative of sin(k w t + 0.3) is k w cos(k w t + 0.3), worked
    // pointwise. D is exact on every harmonic below the Nyquist one (Trefethen 3), so
    // the only error is rounding.
    const omega = 2 * std.math.pi * 1e4;
    inline for (.{ 7, 8, 17 }) |samples| {
        var d: [lagsOf(samples)]f64 = undefined;
        differentiation(samples, omega, &d);
        for (1..(samples - 1) / 2 + 1) |k| {
            const kw = @as(f64, @floatFromInt(k)) * omega;
            var x: [samples]f64 = undefined;
            for (&x, 0..) |*value, n| value.* = @sin(kw * @as(f64, @floatFromInt(n)) / (omega * samples) * 2 * std.math.pi + 0.3);
            var dx: [samples]f64 = @splat(0);
            derive(&d, samples, &x, &dx, 1);
            for (dx, 0..) |slope, n| {
                const t = 2 * std.math.pi * @as(f64, @floatFromInt(n)) / samples;
                try testing.expectApproxEqAbs(kw * @cos(@as(f64, @floatFromInt(k)) * t + 0.3), slope, 1e-9 * kw);
            }
        }
    }
}

test "a real waveform's harmonics are its cosine and sine amplitudes, and the inverse returns its samples" {
    // Oracle: x = 0.5 + 0.2 cos(t) - 0.1 sin(3t) has X_0 = 0.5, X_1 = 0.1, X_3 = 0.05 j
    // (X_k = (a_k - j b_k) / 2), every other harmonic zero; the round trip is exact
    // to rounding.
    const samples = 7;
    var table: [Roots.size(samples)]f64 = undefined;
    const roots = rootsOf(samples, &table);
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
    var table: [Roots.size(samples)]f64 = undefined;
    const roots = rootsOf(samples, &table);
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

test mean {
    // Oracle: by hand, two slots of three samples.
    var averages: [2]f64 = undefined;
    mean(&.{ 1, 2, 3, 4, 5, 6 }, 3, &averages);
    try testing.expectEqualSlices(f64, &.{ 2, 5 }, &averages);
}

test "every transform and the derivative are the plain sums, to the bit" {
    // Oracle: the sums as the headers write them, one product after the other, each root and each entry of `D` worked
    // out where it is used; one sample more or less than a pass takes, odd and even, and the most there may be.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(7);
    for ([_]u32{ 2, 3, 15, 16, 17, 33, 64, 129, samples_max }) |samples| {
        const s: f64 = @floatFromInt(samples);
        const harmonics = samples / 2 + 1;
        const planes = try gpa.alloc(f64, 10 * samples);
        defer gpa.free(planes);
        for (planes) |*value| value.* = prng.random().floatNorm(f64);
        const in: Split([]const f64) = .{ .re = planes[0 .. 2 * samples], .im = planes[2 * samples ..][0 .. 2 * samples] };
        const out: Split([]f64) = .{ .re = planes[4 * samples ..][0 .. 2 * samples], .im = planes[6 * samples ..][0 .. 2 * samples] };
        const real: Split([]f64) = .{ .re = out.re[0 .. 2 * harmonics], .im = out.im[0 .. 2 * harmonics] };
        const table = try gpa.alloc(f64, Roots.size(samples));
        defer gpa.free(table);
        const roots: Roots = .{ .samples = samples, .table = table };
        roots.fill();

        const d = try gpa.alloc(f64, lagsOf(samples));
        defer gpa.free(d);
        differentiation(samples, 6.28e8, d);
        const slopes = planes[8 * samples ..];
        const before = try gpa.dupe(f64, slopes);
        defer gpa.free(before);
        derive(d, samples, in.re, slopes, -1);
        for (slopes, before, 0..) |got, had, at| {
            var sum: f64 = 0;
            for (0..samples) |m| {
                const lag = @as(f64, @floatFromInt(at % samples)) - @as(f64, @floatFromInt(m));
                const sign: f64 = if (@mod(lag, 2) == 0) 1 else -1;
                const angle = std.math.pi * lag / s;
                const entry = if (lag == 0) 0 else 0.5 * 6.28e8 * sign * (if (samples % 2 == 1) 1 / @sin(angle) else @cos(angle) / @sin(angle));
                sum += entry * in.re[at / samples * samples + m];
            }
            try testing.expectEqual(had + -1 * sum, got);
        }

        if (samples % 2 == 1) {
            const half: Split([]const f64) = .{ .re = in.re[0 .. 2 * harmonics], .im = in.im[0 .. 2 * harmonics] };
            inverseReal(roots, half, out.re);
            for (out.re, 0..) |got, at| {
                const row = at / samples * harmonics;
                var sum = half.re[row];
                for (1..harmonics) |k| sum += 2 * (half.re[row + k] * rootAt(k * at, samples)[0] - half.im[row + k] * rootAt(k * at, samples)[1]);
                try testing.expectEqual(sum, got);
            }
        }
        forwardReal(roots, in.re, real);
        for (real.re, real.im, 0..) |got_re, got_im, at| {
            var sums: [2]f64 = @splat(0);
            for (in.re[at / harmonics * samples ..][0..samples], 0..) |value, n| {
                sums[0] += value * rootAt(at % harmonics * n, samples)[0];
                sums[1] -= value * rootAt(at % harmonics * n, samples)[1];
            }
            try testing.expectEqual([2]f64{ sums[0] * (1 / s), sums[1] * (1 / s) }, [2]f64{ got_re, got_im });
        }
        for ([_]f64{ -1, 1 }) |sign| {
            if (sign < 0) forward(roots, in, out) else inverse(roots, in, out);
            const scale = if (sign < 0) 1 / s else 1;
            for (out.re, out.im, 0..) |got_re, got_im, at| {
                var sums: [2]f64 = @splat(0);
                for (in.re[at / samples * samples ..][0..samples], in.im[at / samples * samples ..][0..samples], 0..) |a, b, n| {
                    const cos, const sin = rootAt(at * n, samples);
                    sums[0] += a * cos - b * (sign * sin);
                    sums[1] += a * (sign * sin) + b * cos;
                }
                try testing.expectEqual([2]f64{ sums[0] * scale, sums[1] * scale }, [2]f64{ got_re, got_im });
            }
        }
    }
}

/// The cosine and the sine of `turns / samples` of a circle, whole circles left out.
fn rootAt(turns: usize, samples: u32) [2]f64 {
    const angle = 2 * std.math.pi * @as(f64, @floatFromInt(turns % samples)) / @as(f64, @floatFromInt(samples));
    return .{ @cos(angle), @sin(angle) };
}
