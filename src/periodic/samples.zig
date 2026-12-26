//! Plane arithmetic on a period's samples, shared by harmonic balance and
//! the conversion matrix: the spectral derivative of every entry's
//! samples, and each slot's mean over the period. Planes hold each entry's
//! `S` samples adjacent, `[entry * S + sample]`; sums run in index order.
//! Cites: circuit-sim-by-hand `analyses/07-harmonic-balance.md` section 1
//! (`D` acting on the samples) and section 7 (`G_avg`, `C_avg`).
//!
//! Contents:
//! - `pub fn derive(d: []const f64, samples: u32, values: []const f64, out: []f64, sign: f64) void`
//! - `pub fn mean(values: []const f64, samples: u32, out: []f64) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const spectral = @import("solver").steady.spectral;

/// `out[e * S + n] += sign * sum_m d[n * S + m] values[e * S + m]` for
/// every entry `e`: `D` (`sign = 1`) or `D^T = -D` (`sign = -1`) applied
/// to each entry's samples, `D` antisymmetric to the bit, as
/// `spectral.differentiation` makes it. Allocates nothing. Asserts the sizes.
pub fn derive(d: []const f64, samples: u32, values: []const f64, out: []f64, sign: f64) void {
    assert(d.len == @as(usize, samples) * samples);
    assert(samples <= spectral.samples_max);
    assert(values.len == out.len);
    assert(values.len % samples == 0);
    var sums: [spectral.samples_max]f64 = undefined;
    for (0..values.len / samples) |entry| {
        const row = entry * samples;
        @memset(sums[0..samples], 0);
        for (values[row..][0..samples], 0..) |value, m| {
            // Column `m` is row `m` turned round: its samples lie side by side, and each sum still runs over `m` in order.
            const column = d[m * samples ..][0..samples];
            var n: usize = 0;
            while (n + 8 <= samples) : (n += 8) subtract(core.lanes.Lanes(f64, 8), sums[0..samples], column, value, n);
            while (n < samples) : (n += 1) subtract(core.lanes.Lanes(f64, 1), sums[0..samples], column, value, n);
        }
        for (out[row..][0..samples], sums[0..samples]) |*into, sum| into.* += sign * sum;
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

// ---- private ----

inline fn subtract(comptime F: type, sums: []f64, column: []const f64, value: f64, at: usize) void {
    F.store(sums, at, F.load(sums, at) - F.load(column, at) * F.splat(value));
}

// ---- tests ----

test "derive applies D and its transpose; mean is the period's average" {
    // Oracle: by hand on two entries of three samples with an antisymmetric D.
    const d = [9]f64{ 0, 1, -1, -1, 0, 1, 1, -1, 0 };
    const values = [6]f64{ 1, 2, 3, 4, 5, 6 };
    var out: [6]f64 = @splat(10);
    derive(&d, 3, &values, &out, 1);
    try std.testing.expectEqualSlices(f64, &.{ 9, 12, 9, 9, 12, 9 }, &out);
    derive(&d, 3, &values, &out, -1);
    try std.testing.expectEqualSlices(f64, &.{ 10, 10, 10, 10, 10, 10 }, &out);
    var averages: [2]f64 = undefined;
    mean(&values, 3, &averages);
    try std.testing.expectEqualSlices(f64, &.{ 2, 5 }, &averages);
}

test "derive is the plain sum by rows, to the bit" {
    // Oracle: the sum over each row of `D` as it is written, one sample after the other, for odd and even counts.
    const gpa = std.testing.allocator;
    var prng: std.Random.DefaultPrng = .init(7);
    for ([_]u32{ 3, 8, 64, 129, 400, spectral.samples_max }) |samples| {
        const d = try gpa.alloc(f64, @as(usize, samples) * samples);
        defer gpa.free(d);
        spectral.differentiation(samples, 6.28e8, d);
        const planes = try gpa.alloc(f64, 4 * samples);
        defer gpa.free(planes);
        for (planes) |*value| value.* = prng.random().floatNorm(f64);
        const values = planes[0 .. 2 * samples];
        const out = planes[2 * samples ..];
        const want = try gpa.dupe(f64, out);
        defer gpa.free(want);
        for (want, 0..) |*into, at| {
            var sum: f64 = 0;
            for (0..samples) |m| sum += d[at % samples * samples + m] * values[at / samples * samples + m];
            into.* += -1 * sum;
        }
        derive(d, samples, values, out, -1);
        try std.testing.expectEqualSlices(u64, @ptrCast(want), @ptrCast(out));
    }
}
