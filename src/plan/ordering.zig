//! The admission of nested dissection by counts: what the symbolic step
//! knows of both orderings in; whether nested dissection's factor
//! structure is worth building out. Its ordering costs about a microsecond
//! a pattern entry and its symbolic walk about three refactor pairs a
//! pair, once per topology; it repays them only through the pairs it saves
//! on every refactor of the session. So the symbolic step asks twice:
//! before ordering, whether its best measured saving would repay the
//! ordering (`worthOrdering`); after, with both orders' pairs counted on
//! A + A^T without either factor (`nested_dissection.countsOf`), whether
//! the pairs saved repay the ordering and the walk by the planner's margin
//! (`pays`). Pure: counts in, a verdict out; every price is in refactor
//! pairs, so the host's own rate cancels.
//! Cites: build brief 2.5 item 1 ("chosen by its counts") and 4.9; ESpice
//! `docs/perf_research/08-placement.md` (Rule 1: a lever is taken when the
//! work it saves exceeds its cost by the margin); docs/DECISIONS.md OR3.
//!
//! Contents:
//! - `pub const ordering_pairs_per_entry: f64`: nested dissection's ordering, per pattern entry.
//! - `pub const symbolic_pairs_per_pair: f64`: the symbolic walk, per factor pair.
//! - `pub const ratio_best: f64`: the fewest pairs nested dissection has given, against minimum degree's.
//! - `pub const Counts = struct`: what the symbolic step knows of both orderings.
//! - `pub const ratio_best_small`, `pub const small_unknowns`: and on a matrix of few unknowns.
//! - `pub fn worthOrdering(refactors: u64, pairs: u64, entries: u64) bool`
//! - `pub fn pays(counts: Counts) bool`

const std = @import("std");
const assert = std.debug.assert;
const cost = @import("cost.zig");

/// Nested dissection's ordering per structural entry of the pattern, in
/// refactor pairs: 1.0 to 1.3 us an entry on round 4's sky130 blocks and
/// the bench's arrays (docs/BENCH.md section 23) over 0.48 ns a pair, the
/// host's replay on the thick array.
pub const ordering_pairs_per_entry: f64 = 2500;

/// The symbolic step's walk per pair of the factor it lays out, in refactor
/// pairs: 1.3 ns a pair on the thick array (197 ms for 147M pairs) and 2.2
/// on round 4's blocks, over 0.48 ns a refactor pair (docs/BENCH.md section 23).
pub const symbolic_pairs_per_pair: f64 = 3;

/// The fewest pairs nested dissection has given on a real block, as a
/// share of minimum degree's: 0.38, METIS's on round 4's two largest sky130
/// designs (`bigdesigns` REPORT section 2). The ordering is not run where
/// even that saving would not repay it.
pub const ratio_best: f64 = 0.38;

/// The same up to `small_unknowns` unknowns, where separators save less:
/// eleven circuits' matrices of 541 to 20,934 gave 0.67 at best and 3.98 at
/// worst (research/setup), and this leaves a tenth.
pub const ratio_best_small: f64 = 0.6;
pub const small_unknowns: u32 = 20_000;

/// What the symbolic step knows of both orderings of one block.
pub const Counts = struct {
    /// Refactors one lane is expected to take over the session (the analyses' estimates).
    refactors: u64,
    /// F under minimum degree, as its symbolic step counted it.
    pairs: u64,
    /// Structural entries of the pattern.
    entries: u64,
    /// The pairs of the Cholesky factor of A + A^T under minimum degree's
    /// order and under nested dissection's: the ratio scales `pairs`.
    symmetric_pairs: [2]u64,
};

/// Whether ordering by nested dissection can repay its own cost at its best
/// measured saving (`ratio_best`): the session's refactor pairs it would
/// save exceed the ordering's price by the margin.
pub fn worthOrdering(refactors: u64, pairs: u64, entries: u64) bool {
    assert(entries >= 1);
    const work = (1 - ratio_best) * @as(f64, @floatFromInt(refactors)) * @as(f64, @floatFromInt(pairs));
    const ordering = ordering_pairs_per_entry * @as(f64, @floatFromInt(entries));
    assert(ordering > 0);
    return work > cost.margin * ordering;
}

/// Whether nested dissection's factor structure is worth building: the
/// refactor pairs it saves over the session (minimum degree's pairs scaled
/// by the two orders' symmetric counts) exceed its ordering and its
/// symbolic walk by the margin.
pub fn pays(counts: Counts) bool {
    assert(counts.entries >= 1);
    if (counts.symmetric_pairs[0] == 0) return false;
    const ratio = @as(f64, @floatFromInt(counts.symmetric_pairs[1])) / @as(f64, @floatFromInt(counts.symmetric_pairs[0]));
    const pairs: f64 = @floatFromInt(counts.pairs);
    const dissected = ratio * pairs;
    const saved = @as(f64, @floatFromInt(counts.refactors)) * (pairs - dissected);
    const price = ordering_pairs_per_entry * @as(f64, @floatFromInt(counts.entries)) + symbolic_pairs_per_pair * dissected;
    assert(price > 0);
    return saved > cost.margin * price;
}

// ---- tests ----

test "nested dissection pays when the session's saved pairs exceed its ordering and walk by the margin" {
    // Oracle: the rule worked by hand. A block of 400,000 entries costs 1e9 pairs to
    // order (2,500 each). Minimum degree's 1e9 pairs a refactor, at best 0.62 of them
    // saved: 3 refactors (1.86e9) clear the ordering's 1.3e9, 2 (1.24e9) do not. With
    // nested dissection at half the symmetric
    // pairs (5e8 a refactor, a walk of 1.5e9), the price is 2.5e9 and the margin's 3.25e9;
    // 7 refactors save 3.5e9 and pay, 6 save 3e9 and do not; at equal counts nothing pays.
    try std.testing.expect(worthOrdering(3, 1_000_000_000, 400_000));
    try std.testing.expect(!worthOrdering(2, 1_000_000_000, 400_000));
    const halved: Counts = .{ .refactors = 7, .pairs = 1_000_000_000, .entries = 400_000, .symmetric_pairs = .{ 2_000, 1_000 } };
    try std.testing.expect(pays(halved));
    var fewer = halved;
    fewer.refactors = 6;
    try std.testing.expect(!pays(fewer));
    var equal = halved;
    equal.refactors = 1_000_000;
    equal.symmetric_pairs = .{ 2_000, 2_000 };
    try std.testing.expect(!pays(equal));
}
