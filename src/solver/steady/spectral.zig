//! The fast axis of a periodic steady state: a sample count `S` and an
//! angular frequency in; the sample times, the spectral differentiation
//! matrix and the discrete Fourier transform between a period's samples and
//! its harmonics out. A waveform is held as `S` equally spaced samples of
//! one period (the collocation basis); harmonic balance writes `d/dt` as the
//! matrix `D` acting on the samples, and its preconditioner moves a residual
//! to harmonics, where `G + jkwC` decouples, and back. Plane layout: each
//! entry's samples (or harmonics) adjacent, `[entry * S + sample]`, the
//! lanes of a stage or a factor. Every sum runs in index order, so a
//! transform's bytes depend on its input alone. A transform's outputs are
//! its lanes: each input goes to a vector of sums at once, times a row of a
//! table of roots, which holds what a remainder per term would look up
//! (DECISIONS SO9).
//! Cites: circuit-sim-by-hand `analyses/07-harmonic-balance.md` section 1
//! (the spectral differentiation matrix `D` on the samples, the Jacobian
//! `diag(g_n) + D diag(c_n)`) and `scripts/s05_hb.py` (`Dmat`, odd `S`);
//! Trefethen, Spectral Methods in MATLAB, SIAM 2000, chapter 3 (`D` for
//! even `S`, the cotangent form, the Nyquist mode's derivative zero).
//!
//! Contents:
//! - `pub const samples_max`: the most samples one period holds.
//! - `pub const Roots = struct`: the unit roots of one sample count as tables, caller-owned.
//!     - `pub fn fill(roots: Roots) void`
//! - `pub fn rowStride(samples: usize) usize`, `pub fn tableSize(samples: usize) usize`: the tables' layout.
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

/// The unit roots `exp(-2 pi j k n / S)` of one sample count as two
/// caller-owned tables, each `tableSize(S)` values: a row of `rowStride(S)`
/// per sample `n`, the harmonic index `k` along it. Symmetric in `k` and
/// `n`, so a row serves either direction.
pub const Roots = struct {
    samples: u32,
    cos: []f64,
    sin: []f64,

    /// Writes the tables: `cos(2 pi m / S)` and `sin(2 pi m / S)` with `m =
    /// k n mod S`, zero past the last index of a row.
    /// Asserts the tables' sizes and at most `samples_max` samples.
    pub fn fill(roots: Roots) void {
        const samples: usize = roots.samples;
        assert(samples >= 1);
        assert(samples <= samples_max);
        assert(roots.cos.len == tableSize(samples));
        assert(roots.sin.len == roots.cos.len);
        const stride = rowStride(samples);
        const s: f64 = @floatFromInt(samples);
        @memset(roots.cos, 0);
        @memset(roots.sin, 0);
        for (0..samples) |m| {
            const angle = 2 * std.math.pi * @as(f64, @floatFromInt(m)) / s;
            // Row 1 holds every root in order; the other rows pick from it.
            const row = if (samples == 1) 0 else stride;
            roots.cos[row + m] = @cos(angle);
            roots.sin[row + m] = @sin(angle);
        }
        for (0..samples) |n| {
            if (n == 1) continue;
            for (0..samples) |k| {
                const m = (k * n) % samples;
                const row = if (samples == 1) 0 else stride;
                roots.cos[n * stride + k] = roots.cos[row + m];
                roots.sin[n * stride + k] = roots.sin[row + m];
            }
        }
    }
};

/// What a transform's terms are.
const Terms = enum {
    /// Real samples to harmonics: `x cos`, `-x sin`.
    forward_real,
    /// Harmonics to real samples, the first harmonic counted once and the others twice.
    inverse_real,
    /// Complex to complex, the sine times `sign`.
    complex,
};

/// The sums a transform carries at once, and the multiple its rows are padded to.
const block = 8;

/// Values a row of a table of `samples` columns takes: whole vectors.
pub fn rowStride(samples: usize) usize {
    return std.mem.alignForward(usize, samples, block);
}

/// Values a table of `samples` rows and columns takes.
pub fn tableSize(samples: usize) usize {
    return samples * rowStride(samples);
}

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
    const samples: usize = roots.samples;
    assert(x.len % samples == 0);
    const entries = x.len / samples;
    const harmonics = out.re.len / entries;
    assert(out.re.len == entries * harmonics);
    assert(out.im.len == out.re.len);
    assert(2 * (harmonics - 1) <= samples);
    const scale = 1 / @as(f64, @floatFromInt(samples));
    for (0..entries) |entry| {
        const row = x[entry * samples ..][0..samples];
        sumEntry(.forward_real, roots, .{ .re = row, .im = row }, .{ .re = out.re[entry * harmonics ..][0..harmonics], .im = out.im[entry * harmonics ..][0..harmonics] }, 1, scale);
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
    assert(in.im.len == in.re.len);
    for (0..entries) |entry| {
        const row = out[entry * samples ..][0..samples];
        sumEntry(.inverse_real, roots, .{ .re = in.re[entry * harmonics ..][0..harmonics], .im = in.im[entry * harmonics ..][0..harmonics] }, .{ .re = row, .im = row }, 1, 1);
    }
}

/// The harmonics of every entry's `S` complex samples, transform index
/// `i` holding harmonic `harmonicOf(S, i)`: `X_i = (1/S) sum_n x_n
/// exp(-j 2 pi i n / S)`. Allocates nothing. Asserts planes of one length,
/// whole entries.
pub fn forward(roots: Roots, x: Split([]const f64), out: Split([]f64)) void {
    transform(roots, x, out, -1, 1 / @as(f64, @floatFromInt(roots.samples)));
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
    const samples: usize = roots.samples;
    assert(in.re.len == in.im.len);
    assert(out.re.len == in.re.len);
    assert(out.im.len == in.re.len);
    assert(in.re.len % samples == 0);
    for (0..in.re.len / samples) |entry| {
        const row = entry * samples;
        sumEntry(.complex, roots, .{ .re = in.re[row..][0..samples], .im = in.im[row..][0..samples] }, .{ .re = out.re[row..][0..samples], .im = out.im[row..][0..samples] }, sign, scale);
    }
}

/// One entry's transform: every input in index order, times its row of the
/// table, added to a vector of sums per block of outputs; four blocks at a
/// time, then one. `.inverse_real` writes `out.re` alone.
fn sumEntry(comptime terms: Terms, roots: Roots, in: Split([]const f64), out: Split([]f64), sign: f64, scale: f64) void {
    const stride = rowStride(roots.samples);
    const outputs = out.re.len;
    assert(outputs <= roots.samples);
    var first: usize = 0;
    while (first < outputs) {
        if (first + 3 * block < outputs) {
            sumBlocks(terms, 4, roots, stride, in, out, first, sign, scale);
            first += 4 * block;
        } else {
            sumBlocks(terms, 1, roots, stride, in, out, first, sign, scale);
            first += block;
        }
    }
}

/// Outputs `first .. first + blocks * block` of `sumEntry`, those past the last dropped.
inline fn sumBlocks(comptime terms: Terms, comptime blocks: comptime_int, roots: Roots, stride: usize, in: Split([]const f64), out: Split([]f64), first: usize, sign: f64, scale: f64) void {
    const V = @Vector(block, f64);
    const start: f64 = if (terms == .inverse_real) in.re[0] else 0;
    var re: [blocks]V = @splat(@splat(start));
    var im: [blocks]V = @splat(@splat(0));
    const signs: V = @splat(sign);
    const twice: V = @splat(2);
    for (@intFromBool(terms == .inverse_real)..in.re.len) |input| {
        const a: V = @splat(in.re[input]);
        const b: V = @splat(in.im[input]);
        const row = input * stride + first;
        inline for (&re, &im, 0..) |*sum_re, *sum_im, at| {
            const cos: V = roots.cos[row + at * block ..][0..block].*;
            const sin: V = roots.sin[row + at * block ..][0..block].*;
            switch (terms) {
                .forward_real => {
                    sum_re.* += a * cos;
                    sum_im.* -= a * sin;
                },
                .inverse_real => sum_re.* += twice * (a * cos - b * sin),
                .complex => {
                    const turned = signs * sin;
                    sum_re.* += a * cos - b * turned;
                    sum_im.* += a * turned + b * cos;
                },
            }
        }
    }
    const count = @min(blocks * block, out.re.len - first);
    const scales: V = @splat(scale);
    inline for (&re, &im) |*sum_re, *sum_im| {
        sum_re.* *= scales;
        sum_im.* *= scales;
    }
    @memcpy(out.re[first..][0..count], @as(*const [blocks * block]f64, @ptrCast(&re))[0..count]);
    if (terms != .inverse_real) @memcpy(out.im[first..][0..count], @as(*const [blocks * block]f64, @ptrCast(&im))[0..count]);
}

// ---- tests ----

const testing = std.testing;

fn rootsOf(comptime samples: usize, cos: *[tableSize(samples)]f64, sin: *[tableSize(samples)]f64) Roots {
    const roots: Roots = .{ .samples = samples, .cos = cos, .sin = sin };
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
    var cos: [tableSize(samples)]f64 = undefined;
    var sin: [tableSize(samples)]f64 = undefined;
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
    var cos: [tableSize(samples)]f64 = undefined;
    var sin: [tableSize(samples)]f64 = undefined;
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

test "every transform is bitwise the sum written out term by term, at counts around the blocks" {
    // Oracle: the definitions with a remainder per term, in index order, on random planes
    // of three entries: 3 to 67 samples, odd and even where the transform allows it.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x5bec);
    const random = prng.random();
    for ([_]u32{ 3, 4, 7, 8, 9, 16, 17, 31, 33, 65, 67 }) |samples| {
        const plane = 3 * @as(usize, samples);
        const harmonics = samples / 2 + 1;
        const memory = try gpa.alloc(f64, 2 * tableSize(samples) + 6 * plane);
        defer gpa.free(memory);
        const roots: Roots = .{ .samples = samples, .cos = memory[0..tableSize(samples)], .sin = memory[tableSize(samples)..][0..tableSize(samples)] };
        roots.fill();
        var planes: [6][]f64 = undefined;
        for (&planes, 0..) |*part, at| part.* = memory[2 * tableSize(samples) + at * plane ..][0..plane];
        for (planes[0], planes[1]) |*a, *b| {
            a.* = random.float(f64) - 0.5;
            b.* = random.float(f64) - 0.5;
        }
        const rootOf = struct {
            fn of(table: Roots, k: usize, n: usize) [2]f64 {
                const angle = 2 * std.math.pi * @as(f64, @floatFromInt((k * n) % table.samples)) / @as(f64, @floatFromInt(table.samples));
                return .{ @cos(angle), @sin(angle) };
            }
        }.of;
        const in: Split([]const f64) = .{ .re = planes[0], .im = planes[1] };
        for ([_]f64{ -1, 1 }) |sign| {
            const scale = if (sign < 0) 1 / @as(f64, @floatFromInt(samples)) else 1;
            for (0..3) |entry| for (0..samples) |i| {
                var re: f64 = 0;
                var im: f64 = 0;
                for (0..samples) |n| {
                    const root = rootOf(roots, i, n);
                    const s = sign * root[1];
                    re += in.re[entry * samples + n] * root[0] - in.im[entry * samples + n] * s;
                    im += in.re[entry * samples + n] * s + in.im[entry * samples + n] * root[0];
                }
                planes[2][entry * samples + i] = re * scale;
                planes[3][entry * samples + i] = im * scale;
            };
            if (sign < 0) forward(roots, in, .{ .re = planes[4], .im = planes[5] }) else inverse(roots, in, .{ .re = planes[4], .im = planes[5] });
            try testing.expectEqualSlices(u64, @ptrCast(planes[2]), @ptrCast(planes[4]));
            try testing.expectEqualSlices(u64, @ptrCast(planes[3]), @ptrCast(planes[5]));
        }
        const scale = 1 / @as(f64, @floatFromInt(samples));
        for (0..3) |entry| for (0..harmonics) |k| {
            var re: f64 = 0;
            var im: f64 = 0;
            for (0..samples) |n| {
                const root = rootOf(roots, k, n);
                re += in.re[entry * samples + n] * root[0];
                im -= in.re[entry * samples + n] * root[1];
            }
            planes[2][entry * harmonics + k] = re * scale;
            planes[3][entry * harmonics + k] = im * scale;
        };
        const kept = 3 * harmonics;
        forwardReal(roots, in.re, .{ .re = planes[4][0..kept], .im = planes[5][0..kept] });
        try testing.expectEqualSlices(u64, @ptrCast(planes[2][0..kept]), @ptrCast(planes[4][0..kept]));
        try testing.expectEqualSlices(u64, @ptrCast(planes[3][0..kept]), @ptrCast(planes[5][0..kept]));
        if (samples % 2 == 0) continue;
        for (0..3) |entry| for (0..samples) |n| {
            var value = planes[2][entry * harmonics];
            for (1..harmonics) |k| {
                const root = rootOf(roots, k, n);
                value += 2 * (planes[2][entry * harmonics + k] * root[0] - planes[3][entry * harmonics + k] * root[1]);
            }
            planes[4][entry * samples + n] = value;
        };
        inverseReal(roots, .{ .re = planes[2][0..kept], .im = planes[3][0..kept] }, planes[5]);
        try testing.expectEqualSlices(u64, @ptrCast(planes[4]), @ptrCast(planes[5]));
    }
}
