//! What a transient's linear part costs behind one held factor, and what it
//! costs with an exact factor every iteration: the matrix's counts in,
//! nanoseconds an iteration out. The planner chooses the solver by them and
//! the solver itself holds each length of step against them. The prices are
//! constants and no machine's: which solver a circuit gets, and so the bits
//! of its answer, must be the same on every host.
//! Cites: `research/testbed/ideas/a-timed.cpp` (`Choice`, its line and its
//! check on nine machines); docs/DECISIONS.md HF5, HF9.
//!
//! Contents:
//! - `pub const Price = struct`: an exact solve, and an entry of each part of a direction.
//! - `pub const vector_entry_alone`: what an entry of a vector costs without that.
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
    sweep_entry: f64 = 0.45,
    matrix_entry: f64 = 0.33,
    vector_entry: f64 = 0.25,
};

/// What a held factor costs, in directions, how many factors a transient
/// makes, and how many directions a solve takes.
pub const directions_a_factor = 40;
pub const factors_a_run = 10;
pub const directions_a_solve = 6;

/// `Price.vector_entry` in the run, where a length of step that has its factor no longer pays for the making.
pub const vector_entry_alone: f64 = 0.15;

/// The vector entries an unknown takes part in, a direction. Their price
/// holds what a solve does once and the making of the factors, too.
const vectors = 20;

/// The least entries a held factor's sweeps have been seen to read, as a
/// share of the matrix's off the diagonal: what `mayPay` grants it unseen.
const least_entries = 0.75;

/// An exact factor with its two solves, in the form every price of a factor
/// has. No machine's numbers, unlike the planner's (`cost.hostFactor`).
const exact_price: FactorPrice = .{ .entry = 6.4, .pair = 0.105, .lane_operation = 0.8, .lane_unknown = 9 };

/// The share of a linear circuit's steps whose length is new, each a new
/// exact factor: 290 of the 1,424 steps of a supply grid of IBM's, whose loads'
/// corners cut them. A run bound by its error alone changes it more often, one
/// at its longest step never; and what an entry costs in the solve every step has.
const new_lengths = 0.2;
const solve_entry = 1.0;

/// The prices of the matrix `features` counts: the exact one the cheapest
/// of the orders the symbolic step built.
pub fn price(features: *const Features) Price {
    var exact = exactOf(features, exact_price.columns(features.factor_nonzeros, features.factor_pairs), features.factor_nonzeros);
    if (features.dissected) |other| exact = @min(exact, exactOf(features, exact_price.columns(other.nonzeros, other.pairs), other.nonzeros));
    if (features.rows_in_lanes) exact = @min(exact, exactOf(features, exact_price.lanes(features.lane_operations, features.unknowns), features.factor_nonzeros));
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

/// Whether it could be with as few entries as a held factor has been seen to have.
pub fn mayPay(features: *const Features) bool {
    const others = real(features.jacobian_nonzeros -| features.unknowns);
    return directionsNanoseconds(features, @intFromFloat(least_entries * others)) < price(features).exact;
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

/// An iteration's share of a factor that costs `made`, with its solves.
fn exactOf(features: *const Features, made: f64, entries: u64) f64 {
    return if (features.linear) new_lengths * made + (1 - new_lengths) * solve_entry * real(entries) else made;
}

fn real(count: u64) f64 {
    return @floatFromInt(count);
}

// ---- tests ----

const testing = std.testing;

test "a thick factor is held, a thin one made anew, by their counts" {
    // Oracle: the prices by hand. 5,000 unknowns, 28,000 entries: a direction's product
    // and vectors take 9,240 + 25,000 ns, six of them 205,440. 24 million pairs and
    // 300,000 entries cost 4,440,000 ns exactly; 40,000 entries of the held sweeps add
    // 108,000, the 17,250 it is granted unseen 46,575. The same matrix at 1.25 million
    // pairs and 28,000 entries costs 310,450: worth a trial, and less than the held one.
    var features: Features = .{ .family = .transient, .unknowns = 5_000, .devices = 10_000, .jacobian_nonzeros = 28_000, .factor_nonzeros = 300_000, .newton_iterations = 300, .factor_pairs = 24_000_000, .critical_path_depth = 300, .widest_front = 200 };
    try testing.expectApproxEqRel(@as(f64, 4_440_000), price(&features).exact, 1e-12);
    try testing.expectApproxEqRel(@as(f64, 313_440), directionsNanoseconds(&features, 40_000), 1e-12);
    try testing.expect(mayPay(&features));
    try testing.expect(!pays(&features));
    features.held_entries = 40_000;
    try testing.expect(pays(&features));
    features.factor_pairs = 1_250_000;
    features.factor_nonzeros = 28_000;
    try testing.expectApproxEqRel(@as(f64, 310_450), price(&features).exact, 1e-12);
    try testing.expect(mayPay(&features));
    try testing.expect(!pays(&features));
    // Under the 693,476 pairs that the 252,015 ns of the grant buy: not worth a trial.
    features.factor_pairs = 690_000;
    try testing.expect(!mayPay(&features));
    // The first matrix in a linear circuit: a fifth of its price and 0.8 ns for each of its entries.
    var linear: Features = .{ .family = .transient, .unknowns = 5_000, .linear = true, .devices = 10_000, .jacobian_nonzeros = 28_000, .factor_nonzeros = 300_000, .newton_iterations = 300, .factor_pairs = 24_000_000, .critical_path_depth = 300, .widest_front = 200 };
    try testing.expectApproxEqRel(@as(f64, 1_128_000), price(&linear).exact, 1e-12);
    linear.held_entries = 40_000;
    try testing.expect(pays(&linear));
    // In lanes: 0.8 ns an operation and 9 an unknown.
    features.rows_in_lanes = true;
    features.lane_operations = 100_000;
    try testing.expectApproxEqRel(@as(f64, 125_000), price(&features).exact, 1e-12);
    try testing.expect(!mayPay(&features));
}

test paysWhateverOrder {
    // Oracle: the counts of two circuits (research/held/logs) and hand arithmetic with the prices above.
    // `digital_pll`: held 0.34 ms, exact 1.66; at 0.6 of its entries and pairs 1.00. `logic_1k`: 29.9 us against
    // 44.9 and 26.9, so that a dissection could still win. The first at 30,000 unknowns, priced at
    // 0.38, is open too: 0.63 ms, and its vectors alone cost 0.90.
    var pll: Features = .{ .family = .transient, .unknowns = 4_091, .devices = 0, .jacobian_nonzeros = 29_961, .newton_iterations = 1, .factor_pairs = 5_554_261, .factor_nonzeros = 168_605, .critical_path_depth = 1, .widest_front = 1, .held_entries = 59_108 };
    try testing.expect(pays(&pll) and paysWhateverOrder(&pll));
    var logic = pll;
    logic.unknowns = 523;
    logic.jacobian_nonzeros = 2_747;
    logic.factor_pairs = 39_786;
    logic.factor_nonzeros = 6_355;
    logic.held_entries = 3_230;
    try testing.expect(pays(&logic) and !paysWhateverOrder(&logic));
    pll.unknowns = 30_000;
    try testing.expect(!paysWhateverOrder(&pll));
}
