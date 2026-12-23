//! What a transient's linear part costs behind one held factor, and what it
//! costs with an exact factor every iteration: the matrix's counts in,
//! nanoseconds an iteration out. The planner chooses the solver by them and
//! the solver itself holds each length of step against them. The prices are
//! constants and no machine's: which solver a circuit gets, and so the bits
//! of its answer, must be the same on every host.
//! Cites: `research/testbed/ideas/a-timed.cpp` (`Choice`, its line and its
//! check on nine machines); docs/DECISIONS.md HF5.
//!
//! Contents:
//! - `pub const Price = struct`: an exact solve, and an entry of each part of a direction.
//! - `pub fn price(features: *const Features) Price`
//! - `pub fn directionsNanoseconds(features: *const Features, sweep_entries: u64) f64`: one iteration's solve behind a held factor.
//! - `pub fn pays(features: *const Features) bool`
//! - `pub fn mayPay(features: *const Features) bool`: whether it is worth finding out.
//! - `pub const directions_a_factor`, `pub const factors_a_run`, `pub const directions_a_solve`: what making the held factors comes to.

const std = @import("std");
const Features = @import("features.zig").Features;

/// Nanoseconds on one thread.
pub const Price = struct {
    /// One exact factor and its solve.
    exact: f64,
    /// An entry of the held factor's sweeps, of the matrix, of a vector.
    sweep_entry: f64 = 1.7,
    matrix_entry: f64 = 1.4,
    vector_entry: f64 = 0.35,
};

/// What a held factor costs, in directions, how many factors a transient
/// makes, and how many directions a solve takes.
pub const directions_a_factor = 40;
pub const factors_a_run = 10;
pub const directions_a_solve = 6;

/// The vector entries an unknown takes part in, a direction.
const vectors = 20;

/// The tiles' products, and an entry of the factor in its two solves; the
/// lane plan's operations, and an unknown of its solves.
const tile_pair = 0.25;
const tile_entry = 2.8;
const lane_operation = 0.8;
const lane_unknown = 9;

/// The prices of the matrix `features` counts: the exact one the cheapest
/// of the orders the symbolic step built.
pub fn price(features: *const Features) Price {
    var exact = tiled(features.factor_pairs, features.factor_nonzeros);
    if (features.dissected) |other| exact = @min(exact, tiled(other.pairs, other.nonzeros));
    if (features.rows_in_lanes) exact = @min(exact, lane_operation * real(features.lane_operations) + lane_unknown * real(features.unknowns));
    return .{ .exact = exact };
}

/// One solve of about six directions behind a factor whose sweeps read `sweep_entries` entries.
pub fn directionsNanoseconds(features: *const Features, sweep_entries: u64) f64 {
    const of: Price = .{ .exact = 0 };
    return directions_a_solve * (of.sweep_entry * real(sweep_entries) + of.matrix_entry * real(features.jacobian_nonzeros) + of.vector_entry * vectors * real(features.unknowns));
}

/// Whether the held factor is the cheaper, its entries once counted.
pub fn pays(features: *const Features) bool {
    const sweep_entries = features.held_entries orelse return false;
    return directionsNanoseconds(features, sweep_entries) < price(features).exact;
}

/// Whether it could be with a factor of no entries off the diagonal.
pub fn mayPay(features: *const Features) bool {
    return directionsNanoseconds(features, 0) < price(features).exact;
}

// ---- private ----

fn tiled(pairs: u64, entries: u64) f64 {
    return tile_pair * real(pairs) + tile_entry * real(entries);
}

fn real(count: u64) f64 {
    return @floatFromInt(count);
}

// ---- tests ----

const testing = std.testing;

test "a thick factor is held, a thin one made anew, by their counts" {
    // Oracle: the prices by hand. 5,000 unknowns, 28,000 entries: a direction's product
    // and vectors take 39,200 + 35,000 ns, six of them 445,200. 24 million pairs and
    // 300,000 entries cost 6,840,000 ns exactly; 40,000 entries of the held sweeps add
    // 408,000. The same matrix at 1.5 million pairs and 28,000 entries costs 453,400,
    // only just
    // more than the held one's product and vectors alone, and less with its sweeps.
    var features: Features = .{ .family = .transient, .unknowns = 5_000, .devices = 10_000, .jacobian_nonzeros = 28_000, .factor_nonzeros = 300_000, .newton_iterations = 300, .factor_pairs = 24_000_000, .critical_path_depth = 300, .widest_front = 200 };
    try testing.expectApproxEqRel(@as(f64, 6_840_000), price(&features).exact, 1e-12);
    try testing.expectApproxEqRel(@as(f64, 853_200), directionsNanoseconds(&features, 40_000), 1e-12);
    try testing.expect(mayPay(&features));
    try testing.expect(!pays(&features));
    features.held_entries = 40_000;
    try testing.expect(pays(&features));
    features.factor_pairs = 1_500_000;
    features.factor_nonzeros = 28_000;
    try testing.expectApproxEqRel(@as(f64, 453_400), price(&features).exact, 1e-12);
    try testing.expect(!pays(&features));
    // In lanes: 0.8 ns an operation and 9 an unknown.
    features.rows_in_lanes = true;
    features.lane_operations = 100_000;
    try testing.expectApproxEqRel(@as(f64, 125_000), price(&features).exact, 1e-12);
    try testing.expect(!mayPay(&features));
}
