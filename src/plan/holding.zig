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
//! - `pub fn paysWhateverOrder(features: *const Features) bool`: whether it is so before any other order is made.
//! - `pub const directions_a_factor`, `pub const factors_a_run`, `pub const directions_a_solve`: what making the held factors comes to.

const std = @import("std");
const assert = std.debug.assert;
const ordering = @import("ordering.zig");
const Features = @import("features.zig").Features;
const FactorPrice = @import("factor_price.zig").FactorPrice;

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

/// An exact factor with its two solves, in the form every price of a factor
/// has. No machine's numbers, unlike the planner's (`cost.hostFactor`).
const exact_price: FactorPrice = .{ .entry = 2.8, .pair = 0.25, .lane_operation = 0.8, .lane_unknown = 9 };

/// The prices of the matrix `features` counts: the exact one the cheapest
/// of the orders the symbolic step built.
pub fn price(features: *const Features) Price {
    var exact = exact_price.columns(features.factor_nonzeros, features.factor_pairs);
    if (features.dissected) |other| exact = @min(exact, exact_price.columns(other.nonzeros, other.pairs));
    if (features.rows_in_lanes) exact = @min(exact, exact_price.lanes(features.lane_operations, features.unknowns));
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

/// Whether the held factor is the cheaper whatever an order not yet made
/// would give the exact one: no fewer entries and pairs than the best share
/// of minimum degree's that nested dissection has given on a matrix of its size.
/// Asserts that no such order was made.
pub fn paysWhateverOrder(features: *const Features) bool {
    assert(features.dissected == null);
    const share = if (features.unknowns <= ordering.small_unknowns) ordering.ratio_best_small else ordering.ratio_best;
    var best = features.*;
    best.factor_pairs = @intFromFloat(share * real(features.factor_pairs));
    best.factor_nonzeros = @intFromFloat(share * real(features.factor_nonzeros));
    return pays(&best);
}

// ---- private ----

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

test paysWhateverOrder {
    // Oracle: the counts of three circuits (research/setup) and hand arithmetic with the prices above.
    // `digital_pll`: held 1.03 ms, exact 1.86; at 0.6 of its entries and pairs 1.12. `caravel_clocking`: 1.24 against
    // 1.78 and 1.07, so that a dissection could still win. The first at 30,000 unknowns, priced at
    // 0.38, is open too: 0.71 ms, and its vectors alone cost 1.26.
    var pll: Features = .{ .family = .transient, .unknowns = 4_091, .devices = 0, .jacobian_nonzeros = 29_961, .newton_iterations = 1, .factor_pairs = 5_554_261, .factor_nonzeros = 168_605, .critical_path_depth = 1, .widest_front = 1, .held_entries = 59_108 };
    try testing.expect(pays(&pll) and paysWhateverOrder(&pll));
    var caravel = pll;
    caravel.unknowns = 5_138;
    caravel.jacobian_nonzeros = 34_908;
    caravel.factor_pairs = 5_097_112;
    caravel.factor_nonzeros = 180_014;
    caravel.held_entries = 71_216;
    try testing.expect(pays(&caravel) and !paysWhateverOrder(&caravel));
    pll.unknowns = 30_000;
    try testing.expect(!paysWhateverOrder(&pll));
}
