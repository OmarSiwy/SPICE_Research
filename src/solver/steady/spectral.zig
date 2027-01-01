//! The fast axis of a periodic steady state: a sample count `S` and an
//! angular frequency in; the spectral differentiation matrix, the discrete
//! Fourier transform between a period's samples and its harmonics, and
//! their means out. A waveform is held as `S` equally spaced samples of
//! one period (the collocation basis); harmonic balance writes `d/dt` as the
//! matrix `D` acting on the samples, and its preconditioner moves a residual
//! to harmonics, where `G + jkwC` decouples, and back. Plane layout: each
//! entry's samples (or harmonics) adjacent, `[entry * S + sample]`, the
//! lanes of a stage or a factor; a real wave's harmonics lie in eights (`Cut`). A sum takes `width` samples or harmonics of
//! the answer at once and runs over its input in order, one product after the
//! other, so a transform's bytes are those of the plain sums. The entries are
//! cut over the pool's workers.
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
//! - `pub const Cut = struct`, `pub const eight`: how a plane of a real wave's harmonics is laid out.
//!     - `pub fn count(cut: Cut) usize`, `pub fn lanes(cut: Cut, group: usize) usize`
//!     - `pub fn at(cut: Cut, entries: usize, entry: usize, group: usize) usize`
//! - `pub fn harmonicOf(samples: u32, index: u32) i32`: the harmonic number a transform's index holds.
//! - `pub fn lagsOf(samples: usize) usize`: the values `D` is kept in.
//! - `pub fn differentiation(samples: u32, omega: f64, out: []f64) void`: `D`, one value a lag.
//! - `pub fn derive(pool: *exec.Pool, d: []const f64, samples: u32, values: []const f64, out: []f64, sign: f64) void`: `D` applied.
//! - `pub fn deriveEntry(d: []const f64, from: []const f64, into: []f64, sign: f64) void`: to one entry's samples.
//! - `pub fn mean(values: []const f64, samples: u32, out: []f64) void`
//! - `pub fn interpolation(turns: f64, out: []f64) void`: what each sample weighs in the wave between them.
//! - `pub fn forwardReal(pool: *exec.Pool, roots: Roots, x: []const f64, out: Split([]f64)) void`
//! - `pub fn inverseReal(pool: *exec.Pool, roots: Roots, in: Split([]const f64), out: []f64) void`
//! - `pub fn forward(pool: *exec.Pool, roots: Roots, x: Split([]const f64), out: Split([]f64)) void`
//! - `pub fn inverse(pool: *exec.Pool, roots: Roots, in: Split([]const f64), out: Split([]f64)) void`
//! - `pub fn stretches(pool: *exec.Pool, entries: usize, samples: usize, planes: anytype, comptime stretch: anytype) void`: a plane's entries over the workers.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const Split = @import("sparse_lu").Split;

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

/// The harmonics side by side in a plane, the lanes of one factor: a cache line.
pub const eight = 8;

/// How `H` harmonics `k = 0 .. H-1` lie in a plane: in groups of `eight`, the last with what is left, one group behind the other, each
/// `[entry * lanes + lane]`, harmonic `k` in lane `k % eight` of group `k / eight`. So who works on one group reads its lines from end to end and no other's.
pub const Cut = struct {
    harmonics: usize,

    /// The groups.
    pub fn count(cut: Cut) usize {
        return @divCeil(cut.harmonics, eight);
    }

    /// The lanes of group `group`.
    pub fn lanes(cut: Cut, group: usize) usize {
        return @min(eight, cut.harmonics - group * eight);
    }

    /// Where in a plane of `entries` entries lane 0 of `entry` stands in group `group`.
    pub fn at(cut: Cut, entries: usize, entry: usize, group: usize) usize {
        return entries * group * eight + entry * cut.lanes(group);
    }
};

/// The values of an answer that one pass over the input makes. Four vectors
/// of four: with fewer the adder waits for its own last sum.
const width = 16;
const F = core.lanes.Lanes(f64, width);

/// The samples a worker takes at a time: half a core's first cache, and at 65 samples some 100 us of a transform.
const stretch_bytes = 16 << 10;

/// Room for a wave's harmonics in whole vectors.
const bins_max = std.mem.alignForward(usize, samples_max / 2 + 1, width);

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
pub fn derive(pool: *exec.Pool, d: []const f64, samples: u32, values: []const f64, out: []f64, sign: f64) void {
    assert(d.len == lagsOf(samples));
    assert(values.len == out.len);
    assert(values.len % samples == 0);
    const Planes = struct { d: []const f64, values: []const f64, out: []f64, sign: f64 };
    stretches(pool, values.len / samples, samples, Planes{ .d = d, .values = values, .out = out, .sign = sign }, struct {
        fn stretch(planes: Planes, count: usize, first_entry: usize, end: usize) void {
            for (first_entry..end) |entry| deriveEntry(planes.d, planes.values[entry * count ..][0..count], planes.out[entry * count ..][0..count], planes.sign);
        }
    }.stretch);
}

/// `derive` of one entry's samples: `into[n] += sign * sum_m D[n][m] from[m]`.
pub fn deriveEntry(d: []const f64, from: []const f64, into: []f64, sign: f64) void {
    const samples = from.len;
    var first: usize = 0;
    while (first < samples) : (first += width) {
        var sums = F.splat(0);
        for (from, 0..) |value, m| sums += F.splat(value) * F.load(d, samples - 1 - m + first);
        const lanes: [width]f64 = sums;
        const count = @min(width, samples - first);
        for (into[first..][0..count], lanes[0..count]) |*value, sum| value.* += sign * sum;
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

/// What each sample weighs in the value of the trigonometric interpolant at `turns` of the period, whole ones
/// forgotten: `sin(pi u) / (S sin(pi u / S))`, `u` the samples between the two by the shorter way round, with the tangent
/// for the last sine at an even `S`. Allocates nothing. Asserts a finite time.
pub fn interpolation(turns: f64, out: []f64) void {
    assert(std.math.isFinite(turns));
    const s: f64 = @floatFromInt(out.len);
    const place = s * (turns - @floor(turns));
    for (out, 0..) |*weight, n| {
        const way = place - @as(f64, @floatFromInt(n));
        // Round the period exactly, for next to a sample both sines are as small as the rounding of a whole turn.
        const u = if (2 * way > s) way - s else if (2 * way < -s) way + s else way;
        const angle = std.math.pi * u / s;
        weight.* = if (u == 0) 1 else @sin(std.math.pi * u) / (s * if (out.len % 2 == 1) @sin(angle) else @tan(angle));
    }
}

/// The harmonics `X_k = (1/S) sum_n x_n exp(-jk 2 pi n / S)`, `k = 0 ..
/// H-1`, of every entry's `S` real samples: `x[entry * S + n]` in,
/// `out` as `Cut` lays it, with `H = out.re.len / entries`. A real
/// waveform's negative harmonics are the conjugates. Allocates nothing.
/// Asserts whole entries and `H <= S/2 + 1`.
pub fn forwardReal(pool: *exec.Pool, roots: Roots, x: []const f64, out: Split([]f64)) void {
    const samples: usize = roots.samples;
    assert(x.len % samples == 0);
    const entries = x.len / samples;
    const harmonics = out.re.len / entries;
    assert(out.re.len == entries * harmonics);
    assert(2 * (harmonics - 1) <= samples);
    const Planes = struct { roots: Roots, x: []const f64, out: Split([]f64), harmonics: usize };
    stretches(pool, entries, samples, Planes{ .roots = roots, .x = x, .out = out, .harmonics = harmonics }, struct {
        fn stretch(planes: Planes, count: usize, first_entry: usize, end: usize) void {
            const scale = F.splat(1 / @as(f64, @floatFromInt(count)));
            const cut: Cut = .{ .harmonics = planes.harmonics };
            const all = planes.x.len / count;
            var bins: [2][bins_max]f64 = undefined;
            for (first_entry..end) |entry| {
                var first: usize = 0;
                while (first < planes.harmonics) : (first += width) {
                    var re = F.splat(0);
                    var im = F.splat(0);
                    for (planes.x[entry * count ..][0..count], 0..) |value, n| {
                        const cos, const sin = planes.roots.row(first, n);
                        re += F.splat(value) * cos;
                        im -= F.splat(value) * sin;
                    }
                    F.store(&bins[0], first, re * scale);
                    F.store(&bins[1], first, im * scale);
                }
                for (0..cut.count()) |group| for ([2][]f64{ planes.out.re, planes.out.im }, &bins) |plane, *from| {
                    const lanes = cut.lanes(group);
                    @memcpy(plane[cut.at(all, entry, group)..][0..lanes], from[group * eight ..][0..lanes]);
                };
            }
        }
    }.stretch);
}

/// The real samples `x_n = Re X_0 + 2 sum_(k>=1) Re(X_k exp(jk 2 pi n / S))`
/// of every entry's harmonics `k = 0 .. H-1`, laid as `Cut` does, the inverse of `forwardReal`
/// on an odd sample count. Allocates nothing. Asserts whole entries, an odd
/// `S` and `H = (S + 1) / 2`.
pub fn inverseReal(pool: *exec.Pool, roots: Roots, in: Split([]const f64), out: []f64) void {
    const samples: usize = roots.samples;
    assert(samples % 2 == 1);
    assert(out.len % samples == 0);
    const entries = out.len / samples;
    assert(in.re.len == entries * ((samples + 1) / 2));
    const Planes = struct { roots: Roots, in: Split([]const f64), out: []f64 };
    stretches(pool, entries, samples, Planes{ .roots = roots, .in = in, .out = out }, struct {
        fn stretch(planes: Planes, count: usize, first_entry: usize, end: usize) void {
            const cut: Cut = .{ .harmonics = (count + 1) / 2 };
            const all = planes.out.len / count;
            var bins: [2][bins_max]f64 = undefined;
            const re, const im = .{ bins[0][0..cut.harmonics], bins[1][0..cut.harmonics] };
            for (first_entry..end) |entry| {
                for (0..cut.count()) |group| for ([2][]const f64{ planes.in.re, planes.in.im }, &bins) |plane, *into| {
                    const lanes = cut.lanes(group);
                    @memcpy(into[group * eight ..][0..lanes], plane[cut.at(all, entry, group)..][0..lanes]);
                };
                var first: usize = 0;
                while (first < count) : (first += width) {
                    var sums = F.splat(re[0]);
                    for (re[1..], im[1..], 1..) |a, b, k| {
                        const cos, const sin = planes.roots.row(first, k);
                        sums += F.splat(2 * a) * cos - F.splat(2 * b) * sin;
                    }
                    keep(planes.out[entry * count ..][0..count], first, sums);
                }
            }
        }
    }.stretch);
}

/// The harmonics of every entry's `S` complex samples, transform index
/// `i` holding harmonic `harmonicOf(S, i)`: `X_i = (1/S) sum_n x_n
/// exp(-j 2 pi i n / S)`. Allocates nothing. Asserts planes of one length,
/// whole entries.
pub fn forward(pool: *exec.Pool, roots: Roots, x: Split([]const f64), out: Split([]f64)) void {
    transform(pool, roots, x, out, 1 / @as(f64, @floatFromInt(roots.samples)));
}

/// The complex samples `x_n = sum_i X_i exp(j 2 pi i n / S)` of every
/// entry's harmonics, the inverse of `forward`: the same sums with the real
/// and the imaginary parts in each other's place. Allocates nothing.
/// Asserts planes of one length, whole entries.
pub fn inverse(pool: *exec.Pool, roots: Roots, in: Split([]const f64), out: Split([]f64)) void {
    transform(pool, roots, .{ .re = in.im, .im = in.re }, .{ .re = out.im, .im = out.re }, 1);
}

/// Calls `stretch(planes, samples, first, end)` for all of a plane's `entries`, some 16 KB of samples a call: the entries do not
/// read each other, so whoever takes a stretch, its bytes are the same. A small circuit is one stretch, and nobody is woken for it.
pub fn stretches(pool: *exec.Pool, entries: usize, samples: usize, planes: anytype, comptime stretch: anytype) void {
    const Shared = struct { planes: @TypeOf(planes), entries: usize, samples: usize, length: usize };
    const length = @max(1, stretch_bytes / (@sizeOf(f64) * samples));
    pool.run(@intCast(@divCeil(entries, length)), &Shared{ .planes = planes, .entries = entries, .samples = samples, .length = length }, struct {
        fn chunk(shared: *const Shared, index: u32, _: u32) void {
            const first = index * shared.length;
            stretch(shared.planes, shared.samples, first, @min(shared.entries, first + shared.length));
        }
    }.chunk);
}

// ---- private ----

/// `out_i = scale sum_n in_n exp(-j 2 pi i n / S)` per entry.
fn transform(pool: *exec.Pool, roots: Roots, in: Split([]const f64), out: Split([]f64), scale: f64) void {
    assert(in.re.len == in.im.len);
    assert(out.re.len == in.re.len);
    assert(out.im.len == in.re.len);
    assert(in.re.len % roots.samples == 0);
    const Planes = struct { roots: Roots, in: Split([]const f64), out: Split([]f64), scale: f64 };
    stretches(pool, in.re.len / roots.samples, roots.samples, Planes{ .roots = roots, .in = in, .out = out, .scale = scale }, struct {
        fn stretch(planes: Planes, count: usize, first_entry: usize, end: usize) void {
            for (first_entry..end) |entry| {
                const row = entry * count;
                var first: usize = 0;
                while (first < count) : (first += width) {
                    var re = F.splat(0);
                    var im = F.splat(0);
                    for (planes.in.re[row..][0..count], planes.in.im[row..][0..count], 0..) |a, b, n| {
                        const cos, const sin = planes.roots.row(first, n);
                        re += F.splat(a) * cos + F.splat(b) * sin;
                        im += F.splat(b) * cos - F.splat(a) * sin;
                    }
                    keep(planes.out.re[row..][0..count], first, re * F.splat(planes.scale));
                    keep(planes.out.im[row..][0..count], first, im * F.splat(planes.scale));
                }
            }
        }
    }.stretch);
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
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const omega = 2 * std.math.pi * 1e4;
    inline for (.{ 7, 8, 17 }) |samples| {
        var d: [lagsOf(samples)]f64 = undefined;
        differentiation(samples, omega, &d);
        for (1..(samples - 1) / 2 + 1) |k| {
            const kw = @as(f64, @floatFromInt(k)) * omega;
            var x: [samples]f64 = undefined;
            for (&x, 0..) |*value, n| value.* = @sin(kw * @as(f64, @floatFromInt(n)) / (omega * samples) * 2 * std.math.pi + 0.3);
            var dx: [samples]f64 = @splat(0);
            derive(&pool, &d, samples, &x, &dx, 1);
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
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var table: [Roots.size(samples)]f64 = undefined;
    const roots = rootsOf(samples, &table);
    var x: [samples]f64 = undefined;
    for (&x, 0..) |*value, n| {
        const t = 2 * std.math.pi * @as(f64, @floatFromInt(n)) / samples;
        value.* = 0.5 + 0.2 * @cos(t) - 0.1 * @sin(3 * t);
    }
    var re: [4]f64 = undefined;
    var im: [4]f64 = undefined;
    forwardReal(&pool, roots, &x, .{ .re = &re, .im = &im });
    const want_re = [4]f64{ 0.5, 0.1, 0, 0 };
    const want_im = [4]f64{ 0, 0, 0, 0.05 };
    for (re, im, want_re, want_im) |a, b, wa, wb| {
        try testing.expectApproxEqAbs(wa, a, 1e-15);
        try testing.expectApproxEqAbs(wb, b, 1e-15);
    }
    var back: [samples]f64 = undefined;
    inverseReal(&pool, roots, .{ .re = &re, .im = &im }, &back);
    for (x, back) |a, b| try testing.expectApproxEqAbs(a, b, 1e-15);
}

test "the complex transform's inverse returns its samples, and index S-1 holds harmonic -1" {
    // Oracle: exp(-j t) samples have their only harmonic at -1, which a transform of 5
    // samples orders at index 4; the round trip is exact to rounding.
    const samples = 5;
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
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
    forward(&pool, roots, .{ .re = &x_re, .im = &x_im }, .{ .re = &h_re, .im = &h_im });
    try testing.expectEqual(@as(i32, -1), harmonicOf(samples, 4));
    for (h_re, h_im, 0..) |re, im, index| {
        try testing.expectApproxEqAbs(@as(f64, if (index == 4) 1 else 0), re, 1e-15);
        try testing.expectApproxEqAbs(@as(f64, 0), im, 1e-15);
    }
    var b_re: [samples]f64 = undefined;
    var b_im: [samples]f64 = undefined;
    inverse(&pool, roots, .{ .re = &h_re, .im = &h_im }, .{ .re = &b_re, .im = &b_im });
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

test "the interpolant has every harmonic the samples resolve at any time, and at a sample that sample" {
    // Oracle: the wave itself, cos(k t + 0.3) below the Nyquist harmonic, at times between the samples, next to one, at one and periods later.
    inline for (.{ 7, 8, 65 }) |samples| for ([_]f64{ 0, 0.25, 0.7391, 3.0 / 8.0, 2.0 / 7.0, 2.0 / 7.0 + 1e-14, 1 - 1e-16, 1 - 1e-13, 5.25 }) |turns| {
        var weights: [samples]f64 = undefined;
        interpolation(turns, &weights);
        for (0..(samples - 1) / 2 + 1) |k| {
            var sum: f64 = 0;
            for (weights, 0..) |weight, n| sum += weight * @cos(2 * std.math.pi * @as(f64, @floatFromInt(k * n)) / samples + 0.3);
            try testing.expectApproxEqAbs(@cos(2 * std.math.pi * @as(f64, @floatFromInt(k)) * turns + 0.3), sum, 1e-12);
        }
    };
}

test "every transform and the derivative are the plain sums, to the bit" {
    // Oracle: the sums as the headers write them, one product after the other, each root and each entry of `D` worked
    // out where it is used; one sample more or less than a pass takes, odd and even, and the most there may be.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var prng: std.Random.DefaultPrng = .init(7);
    for ([_]u32{ 2, 3, 15, 16, 17, 33, 64, 129, samples_max }) |samples| {
        const s: f64 = @floatFromInt(samples);
        const harmonics = samples / 2 + 1;
        const cut: Cut = .{ .harmonics = harmonics };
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
        derive(&pool, d, samples, in.re, slopes, -1);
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
            inverseReal(&pool, roots, half, out.re);
            for (out.re, 0..) |got, at| {
                var sum = half.re[cut.at(2, at / samples, 0)];
                for (1..harmonics) |k| {
                    const from = cut.at(2, at / samples, k / eight) + k % eight;
                    sum += 2 * (half.re[from] * rootAt(k * at, samples)[0] - half.im[from] * rootAt(k * at, samples)[1]);
                }
                try testing.expectEqual(sum, got);
            }
        }
        forwardReal(&pool, roots, in.re, real);
        for (0..2 * harmonics) |at| {
            const from = cut.at(2, at / harmonics, at % harmonics / eight) + at % harmonics % eight;
            const got_re, const got_im = .{ real.re[from], real.im[from] };
            var sums: [2]f64 = @splat(0);
            for (in.re[at / harmonics * samples ..][0..samples], 0..) |value, n| {
                sums[0] += value * rootAt(at % harmonics * n, samples)[0];
                sums[1] -= value * rootAt(at % harmonics * n, samples)[1];
            }
            try testing.expectEqual([2]f64{ sums[0] * (1 / s), sums[1] * (1 / s) }, [2]f64{ got_re, got_im });
        }
        for ([_]f64{ -1, 1 }) |sign| {
            if (sign < 0) forward(&pool, roots, in, out) else inverse(&pool, roots, in, out);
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

test "three workers write the bytes of one, over many stretches" {
    // Oracle: the same planes on a pool of one, which the test above holds to the plain sums. 100 entries of 129 samples are seven stretches.
    const gpa = testing.allocator;
    const samples = 129;
    const plane = 100 * samples;
    const values = try gpa.alloc(f64, plane + 2 * 6 * plane + Roots.size(samples) + lagsOf(samples));
    defer gpa.free(values);
    var prng: std.Random.DefaultPrng = .init(11);
    for (values) |*value| value.* = prng.random().floatNorm(f64);
    const roots: Roots = .{ .samples = samples, .table = values[13 * plane ..][0..Roots.size(samples)] };
    roots.fill();
    const d = values[13 * plane + Roots.size(samples) ..];
    differentiation(samples, 6.28e8, d);
    const x = values[0..plane];
    @memset(values[plane..][0 .. 12 * plane], 0);
    for ([_]u32{ 1, 3 }, 0..) |workers, half| {
        var pool: exec.Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        const out = values[(1 + 6 * half) * plane ..][0 .. 6 * plane];
        const bins: Split([]f64) = .{ .re = out[0..plane], .im = out[plane..][0..plane] };
        const real = 100 * (samples + 1) / 2;
        forwardReal(&pool, roots, x, .{ .re = bins.re[0..real], .im = bins.im[0..real] });
        inverseReal(&pool, roots, .{ .re = bins.re[0..real], .im = bins.im[0..real] }, out[2 * plane ..][0..plane]);
        derive(&pool, d, samples, x, out[3 * plane ..][0..plane], 1);
        forward(&pool, roots, .{ .re = x, .im = out[3 * plane ..][0..plane] }, .{ .re = out[4 * plane ..][0..plane], .im = out[5 * plane ..][0..plane] });
    }
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(values[plane..][0 .. 6 * plane]), std.mem.sliceAsBytes(values[7 * plane ..][0 .. 6 * plane]));
}
