//! What an exact factor of one matrix costs, by the counts its symbolic
//! step has: the one form for every reader of such a price. Its first term
//! is the visits (an index read, a column's start), which bind where
//! columns are short; its second the arithmetic, which binds in thick
//! fronts. Neither alone tells both ends (docs/DECISIONS.md KR4). The
//! numbers are the caller's: a machine file's for the planner's times
//! (`cost.zig`), constants for a choice that shapes an answer's bits and so
//! must be the same on every host (`holding.zig`).
//!
//! Contents:
//! - `pub const FactorPrice = struct`: nanoseconds on one thread.
//!     - `pub fn columns(price: FactorPrice, entries: u64, pairs: u64) f64`: a factor made column by column.
//!     - `pub fn lanes(price: FactorPrice, operations: u64, unknowns: u64) f64`: one made on a lane plan.

const std = @import("std");
const assert = std.debug.assert;

/// Nanoseconds on one thread.
pub const FactorPrice = struct {
    /// An entry of L + U.
    entry: f64,
    /// A multiply-subtract pair.
    pair: f64,
    /// An operation of a lane plan (`sparse_lu.row_lanes.Counts.operations`).
    lane_operation: f64,
    /// An unknown of a matrix made on a lane plan.
    lane_unknown: f64,

    /// Nanoseconds of a factor of `entries` entries and `pairs` pairs made column by column.
    pub fn columns(price: FactorPrice, entries: u64, pairs: u64) f64 {
        return sum(price.entry, entries, price.pair, pairs);
    }

    /// Nanoseconds of a factor of `unknowns` unknowns on a lane plan of `operations` operations.
    pub fn lanes(price: FactorPrice, operations: u64, unknowns: u64) f64 {
        return sum(price.lane_operation, operations, price.lane_unknown, unknowns);
    }
};

// ---- private ----

fn sum(a: f64, a_count: u64, b: f64, b_count: u64) f64 {
    assert(a >= 0 and b >= 0);
    return a * @as(f64, @floatFromInt(a_count)) + b * @as(f64, @floatFromInt(b_count));
}

// ---- tests ----

test FactorPrice {
    // Oracle: hand arithmetic. 100 entries at 5 ns and 10,000 pairs at 0.1 are 1,500 ns;
    // 200 operations at 0.5 and 10 unknowns at 6 are 160.
    const price: FactorPrice = .{ .entry = 5, .pair = 0.1, .lane_operation = 0.5, .lane_unknown = 6 };
    try std.testing.expectApproxEqRel(@as(f64, 1500), price.columns(100, 10_000), 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 160), price.lanes(200, 10), 1e-12);
}
