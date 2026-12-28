//! The 1/f part of a noise density: its value at a frequency, and its
//! integral between two points of a sweep. A source whose density falls as
//! `f^-e` reaches the output through a transfer the circuit makes, `g(f)`
//! its squared magnitude times the density at 1 Hz; between two points `g`
//! is taken as the line through them, as the trapezoid takes a whole
//! density, and `f^-e` is integrated as it is. For a flat transfer the
//! result is the closed form, at any spacing.
//! Cites: LRM 4.6.4.2 (`flicker_noise`); docs/DECISIONS.md NO2.
//!
//! Contents:
//! - `pub fn at(hertz: f64, exponent: f64) f64`: `f^-e`.
//! - `pub fn weights(from: f64, to: f64, exponent: f64) [2]f64`

const std = @import("std");
const assert = std.debug.assert;

/// The share of its density at 1 Hz a source of `exponent` has at `hertz`.
/// Asserts a positive frequency.
pub fn at(hertz: f64, exponent: f64) f64 {
    assert(hertz > 0);
    return if (exponent == 1) 1 / hertz else std.math.pow(f64, hertz, -exponent);
}

/// What `g` at `from` and `g` at `to` weigh in the integral between them of
/// `g(f) f^-exponent`, `g` a line: the integral is the sum of the two, so each
/// end's part is known without the other's. Asserts `0 < from <= to`.
pub fn weights(from: f64, to: f64, exponent: f64) [2]f64 {
    assert(from > 0);
    assert(to >= from);
    if (to == from) return .{ 0, 0 };
    const whole = power(from, to, 1 - exponent);
    const last = (power(from, to, 2 - exponent) - from * whole) / (to - from);
    return .{ whole - last, last };
}

// ---- private ----

/// The integral of `f^(p - 1)`: `(to^p - from^p) / p`, and the logarithm at
/// `p = 0`, without the cancellation near it.
fn power(from: f64, to: f64, p: f64) f64 {
    const decades = @log(to / from);
    const turn = p * decades;
    const growth = if (turn == 0) 1 else std.math.expm1(turn) / turn;
    return std.math.pow(f64, from, p) * decades * growth;
}

// ---- tests ----

const testing = std.testing;

/// The integral by its two ends.
fn integral(from: f64, to: f64, first: f64, last: f64, exponent: f64) f64 {
    const at_from, const at_to = weights(from, to, exponent);
    return first * at_from + last * at_to;
}

test weights {
    // Oracle: by hand. A flat 1/f from 1 Hz to 1 GHz in one stretch is ln(1e9); f^-2 from
    // 1 to 4 is 3/4, f^-0.5 is 2; g = f under 1/f is the width; and an exponent a hair from
    // one is the logarithm to that hair. The trapezoid gives half a billion for the first.
    try testing.expectApproxEqRel(@log(1e9), integral(1, 1e9, 1, 1, 1), 1e-14);
    try testing.expectApproxEqRel(0.75, integral(1, 4, 1, 1, 2), 1e-14);
    try testing.expectApproxEqRel(2.0, integral(1, 4, 1, 1, 0.5), 1e-14);
    try testing.expectApproxEqRel(7.0, integral(3, 10, 3, 10, 1), 1e-13);
    try testing.expectApproxEqRel(@log(10.0), integral(1, 10, 1, 1, 1 + 1e-13), 1e-12);
    try testing.expectEqual(0, integral(5, 5, 1, 2, 1));
    // Two stretches are the one.
    try testing.expectApproxEqRel(integral(1, 100, 1, 100, 1.2), integral(1, 7, 1, 7, 1.2) + integral(7, 100, 7, 100, 1.2), 1e-13);
}

test at {
    // Oracle: by hand.
    try testing.expectEqual(0.001, at(1000, 1));
    try testing.expectApproxEqRel(0.1, at(100, 0.5), 1e-15);
}
