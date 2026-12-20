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

/// `out[e * S + n] += sign * sum_m d[n * S + m] values[e * S + m]` for
/// every entry `e`: `D` (`sign = 1`) or `D^T = -D` (`sign = -1`) applied
/// to each entry's samples. Allocates nothing. Asserts the sizes.
pub fn derive(d: []const f64, samples: u32, values: []const f64, out: []f64, sign: f64) void {
    assert(d.len == @as(usize, samples) * samples);
    assert(values.len == out.len);
    assert(values.len % samples == 0);
    for (0..values.len / samples) |entry| {
        const row = entry * samples;
        for (0..samples) |n| {
            var sum: f64 = 0;
            for (0..samples) |m| sum += d[n * samples + m] * values[row + m];
            out[row + n] += sign * sum;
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
