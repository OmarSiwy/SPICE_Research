//! Query rows and dependency edges: what the user asked for, as two tables.
//! One row per requested analysis; one edge per "this row needs that row
//! first". Scheduler state, plans, results and ledgers are separate tables
//! keyed by the same `QueryId`.
//! Cites: build brief 4.2 ("Queries") and 4.8.
//!
//! Contents:
//! - `pub const Query = struct`: one requested analysis.
//! - `pub const Dependency = struct`: one edge of the dependency DAG.

const std = @import("std");
const assert = std.debug.assert;
const QueryId = @import("handles.zig").QueryId;

/// One requested analysis. Store it in a `Table(Query, QueryId)`.
pub const Query = struct {
    /// Which analysis runs this row: the backing integer of `analyses.Tag`.
    analysis: u16,
    /// For an operating point that another analysis rests on, which one its models are told they are in (`abi.Analysis`), where one of them asks: rows that
    /// differ in it are solved apart. 0: its own, or nobody asks.
    within: u16 = 0,
    /// The row of this query in that analysis's own parameter table.
    params: u32,
};

/// One edge of the dependency DAG: `dependent` cannot start before
/// `prerequisite` has finished. The edges of a valid session form no cycle.
pub const Dependency = struct {
    prerequisite: QueryId,
    dependent: QueryId,
};

comptime {
    assert(@sizeOf(Query) == 8);
    assert(@sizeOf(Dependency) == 8);
}
