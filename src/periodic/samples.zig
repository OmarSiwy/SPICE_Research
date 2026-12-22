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
const Lanes = @import("core").lanes.Lanes;

/// `out[e * S + n] += sign * sum_m d[n * S + m] values[e * S + m]` for
/// every entry `e`: `D` (`sign = 1`) or `D^T = -D` (`sign = -1`) applied
/// to each entry's samples. `d` is antisymmetric, exactly (`spectral.
/// differentiation`), so its row `m` is column `m` with the sign turned:
/// the sums of a vector of outputs run along contiguous rows, the same
/// products in the same order. Allocates nothing. Asserts the sizes.
pub fn derive(d: []const f64, samples: u32, values: []const f64, out: []f64, sign: f64) void {
    assert(d.len == @as(usize, samples) * samples);
    assert(values.len == out.len);
    assert(values.len % samples == 0);
    if (std.debug.runtime_safety) for (0..samples) |n| for (0..n) |m| assert(d[n * samples + m] == -d[m * samples + n]);
    for (0..values.len / samples) |entry| {
        const row = values[entry * samples ..][0..samples];
        const into = out[entry * samples ..][0..samples];
        var first: usize = 0;
        inline for (.{ 32, 8, 1 }) |W| while (first + W <= samples) : (first += W) deriveOutputs(Lanes(f64, W), d, row, into, first, sign);
        assert(first == samples);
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

/// Outputs `first .. first + F.width` of one entry's `derive`.
inline fn deriveOutputs(comptime F: type, d: []const f64, values: []const f64, out: []f64, first: usize, sign: f64) void {
    var sum = F.splat(0);
    for (values, 0..) |value, m| sum -= F.load(d, m * values.len + first) * F.splat(value);
    F.store(out, first, F.load(out, first) + F.splat(sign) * sum);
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

test "derive is bitwise the double loop over D's rows at every count around the vectors" {
    // Oracle: the definition, row by row, on random entries and a random antisymmetric D.
    var prng: std.Random.DefaultPrng = .init(0xde1);
    const random = prng.random();
    for ([_]u32{ 3, 8, 9, 17, 33, 41 }) |samples| {
        var d: [41 * 41]f64 = undefined;
        for (0..samples) |n| for (0..n + 1) |m| {
            const value = if (n == m) 0 else random.float(f64) - 0.5;
            d[n * samples + m] = value;
            d[m * samples + n] = -value;
        };
        // The diagonal is plus zero, as `differentiation` writes it.
        for (0..samples) |n| d[n * samples + n] = 0;
        var values: [2 * 41]f64 = undefined;
        for (&values) |*value| value.* = random.float(f64) - 0.5;
        const length = 2 * @as(usize, samples);
        for ([_]f64{ 1, -1 }) |sign| {
            var want: [2 * 41]f64 = @splat(0.25);
            var got = want;
            for (0..2) |entry| for (0..samples) |n| {
                var sum: f64 = 0;
                for (0..samples) |m| sum += d[n * samples + m] * values[entry * samples + m];
                want[entry * samples + n] += sign * sum;
            };
            derive(d[0 .. samples * samples], samples, values[0..length], got[0..length], sign);
            try std.testing.expectEqualSlices(u64, @ptrCast(want[0..length]), @ptrCast(got[0..length]));
        }
    }
}
