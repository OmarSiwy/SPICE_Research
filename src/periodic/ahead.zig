//! The next point of a run in equal steps, foretold by the run's own last
//! ones: the points so far in, a guess for Newton out. `k` points give the
//! polynomial through them, which errs by the next point's difference of
//! order `k`. So the differences of the last point say how well one, two and
//! more points would have foretold it, and as many are taken as did it best:
//! the last point alone behind a jump, six on a smooth wave. The guess reads
//! nothing but the run: where a step has several solutions, one that knew
//! the wave a run is to judge would stay on it (DECISIONS P24).
//! Cites: Gear, Numerical Initial Value Problems in Ordinary Differential
//! Equations, Prentice-Hall 1971, chapter 9 (backward differences as the error of each order).
//!
//! Contents:
//! - `pub const points_max`: the most points a guess is made of.
//! - `pub fn guess(run: []const f64, voltage: []const bool, accuracy: core.Accuracy, out: []f64) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");

/// The most points a guess is made of. On an amplifier of 66 steps a period four leave 111 iterations, five 86, six to eight 80.
pub const points_max = 6;

/// Writes into `out` the next point of `run`, whose points of `out.len` unknowns lie one behind the other: the polynomial through as
/// many of the last ones as foretold the last best, by the largest error of an unknown over its tolerance in `accuracy`.
/// Allocates nothing. Asserts whole points, two at least, and a flag an unknown that says whether it is a voltage.
pub fn guess(run: []const f64, voltage: []const bool, accuracy: core.Accuracy, out: []f64) void {
    const n = out.len;
    assert(run.len >= 2 * n and run.len % n == 0);
    assert(voltage.len == n);
    const last = run.len / n - 1;
    // The counts are the loops' own, so that a circuit of a few unknowns pays for no loop.
    const best = switch (@min(points_max, last)) {
        inline 1...points_max => |most| bestOf(most, run[(last - most) * n ..], voltage, accuracy),
        else => unreachable,
    };
    switch (best) {
        inline 1...points_max => |points| through(points, run[(last + 1 - points) * n ..], out),
        else => unreachable,
    }
}

// ---- private ----

/// How many points, `most` at most, would have foretold the last of the `most + 1` in `run` best.
fn bestOf(comptime most: usize, run: []const f64, voltage: []const bool, accuracy: core.Accuracy) usize {
    const n = voltage.len;
    // One worker: at 45,000 unknowns a step's two walks take a hundredth of its evaluation.
    var furthest: [most]f64 = @splat(0);
    var at: usize = 0;
    inline for (.{ 8, 1 }) |width| {
        const F = core.lanes.Lanes(f64, width);
        while (at + width <= n) : (at += width) {
            var differences: [most + 1]F.V = undefined;
            inline for (&differences, 0..) |*value, back| value.* = F.load(run, (most - back) * n + at);
            var floor: [width]f64 = undefined;
            for (&floor, voltage[at..][0..width]) |*least, volts| least.* = if (volts) accuracy.vntol else accuracy.abstol;
            const share = F.splat(1) / (F.splat(accuracy.reltol) * @abs(differences[0]) + F.load(&floor, 0));
            inline for (&furthest, 0..) |*error_, before| {
                inline for (0..most - before) |back| differences[back] -= differences[back + 1];
                const errors = @abs(differences[0]) * share;
                error_.* = @max(error_.*, if (width == 1) errors else @reduce(.Max, errors));
            }
        }
    }
    return std.mem.findMin(f64, &furthest) + 1;
}

/// The next point of the polynomial through the `points` in `run`: their binomials, the signs in turn from the last one back.
fn through(comptime points: usize, run: []const f64, out: []f64) void {
    const weights = comptime weights: {
        var weights: [points]f64 = undefined;
        var weight: f64 = -1;
        for (0..points) |back| {
            weight *= -@as(f64, points - back) / @as(f64, back + 1);
            weights[points - 1 - back] = weight;
        }
        break :weights weights;
    };
    for (out, 0..) |*value, unknown| {
        var sum: f64 = 0;
        inline for (weights, 0..) |weight, point| sum += weight * run[point * out.len + unknown];
        value.* = sum;
    }
}
