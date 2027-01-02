//! Volts drawn for every unknown, at which a device is asked what it links: a circuit in; some points, each another, always the same ones, out. What is nothing
//! at all of them is nothing whatever the volts.
//!
//! Contents:
//! - `pub fn volts(span: f64, probes: usize, points: []f64) void`
//! - `pub fn spanOf(circuit: *const Circuit) f64`
//! - `pub fn fractionOf(index: usize) f64`

const std = @import("std");
const assert = std.debug.assert;
const Circuit = @import("core").circuit.Circuit;

/// Writes `probes` points into `points`, the unknowns and then ground, the probes of one side by side: from zero to `span`, ground at zero, and
/// where the first is high the next is low. Asserts the size.
pub fn volts(span: f64, probes: usize, points: []f64) void {
    assert(points.len % probes == 0 and points.len > 0);
    for (points, 0..) |*value, place| {
        const spread = fractionOf(place / probes);
        value.* = if (place / probes == points.len / probes - 1) 0 else span * if (place % probes == 0) spread else 1 - spread;
    }
}

/// The circuit's largest source, a volt at the least.
pub fn spanOf(circuit: *const Circuit) f64 {
    var span: f64 = 1;
    for (circuit.voltage_sources.volts) |source| span = @max(span, @abs(source));
    return span;
}

/// A fraction in [0, 1) that spreads the numbers from zero on: splitmix64's finaliser of `index`.
pub fn fractionOf(index: usize) f64 {
    var bits: u64 = (@as(u64, index) + 1) *% 0x9e37_79b9_7f4a_7c15;
    bits = (bits ^ (bits >> 30)) *% 0xbf58_476d_1ce4_e5b9;
    bits = (bits ^ (bits >> 27)) *% 0x94d0_49bb_1331_11eb;
    return @as(f64, @floatFromInt((bits ^ (bits >> 31)) >> 11)) / (1 << 53);
}
