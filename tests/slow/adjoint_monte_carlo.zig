//! Suite, slow tier: A6's backward sweep against a transient-noise Monte
//! Carlo of 8,000 lanes on the same backward-Euler recursion, round 1's tone
//! trajectory (`tests/fixtures/adjoint_noise.zig`). About 5 s in a Debug
//! build, so it runs under `zig build test-slow`, not `zig build test`.
//! Cites: build brief 4.10 (A6 against noise Monte Carlo); round 1
//! `e1_noise_mc.py` (A2).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const noise = @import("../fixtures/adjoint_noise.zig");
const fixture = noise.fixture;
const n = noise.n;
const steps = noise.steps;

test "a transient-noise Monte Carlo on the same recursion agrees with the sweep's sigma within its sampling error" {
    // Oracle: 8,000 lanes of the backward-Euler recursion x_n = A_n^-1 (C_(n-1) x_(n-1) / h
    // + B w_n), each source drawn white with variance S / (2 h) per step (a fixed seed),
    // run forward from the operating point with no adjoint. The sample sigma of v_o at
    // the last step estimates sqrt(var) with a relative standard error of about
    // 1 / sqrt(2 M) = 0.8%; the backward sweep's sigma must lie within five of them.
    const gpa = testing.allocator;
    const swept = try noise.sweep(gpa);
    const lanes = 8000;
    const x = try gpa.alloc(f64, lanes * n);
    defer gpa.free(x);
    @memset(x, 0);
    var prng: std.Random.DefaultPrng = .init(0xa6a6);
    const random = prng.random();
    var previous = noise.denseAt(0).c;
    for (1..steps + 1) |point| {
        const dense = noise.denseAt(point);
        var a: [n * n]f64 = undefined;
        for (&a, dense.g, dense.c) |*entry, g, c| entry.* = c / fixture.step + g;
        const densities = fixture.points[point].s;
        for (0..lanes) |lane| {
            const state = x[lane * n ..][0..n];
            var rhs: [n]f64 = @splat(0);
            for (0..n) |row| for (0..n) |column| {
                rhs[row] += previous[row * n + column] * state[column] / fixture.step;
            };
            for (fixture.sources, densities) |source, density| {
                const w = random.floatNorm(f64) * @sqrt(density / (2 * fixture.step));
                rhs[source.row] += w;
                if (source.return_row >= 0) rhs[@intCast(source.return_row)] -= w;
            }
            noise.solveDense(a, &rhs);
            @memcpy(state, &rhs);
        }
        previous = dense.c;
    }
    var sum: f64 = 0;
    var squares: f64 = 0;
    for (0..lanes) |lane| {
        const value = x[lane * n + fixture.output];
        sum += value;
        squares += value * value;
    }
    const mean = sum / lanes;
    const sigma = @sqrt((squares - lanes * mean * mean) / (lanes - 1));
    try testing.expectApproxEqRel(sigma, @sqrt(swept.variance), 5.0 / @sqrt(2.0 * @as(f64, lanes)));
}
