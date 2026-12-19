//! Requests: what the session asked for, as two tables. One `request` per
//! query a caller or an analysis's `depends` needs and one `depend` per
//! "this row needs that row first" in; a query table and an edge table out,
//! in which equal requests are one row. That is how a shared prerequisite
//! (the operating point three sweeps need) runs once.
//! Cites: build brief 4.2 ("Queries") and 4.8 ("Shared prerequisites ... run
//! once"); docs/DECISIONS.md F16 (a query row is the request and nothing else).
//!
//! Contents:
//! - `pub const PatternId`: one sparsity pattern, the key of shared symbolic work.
//! - `pub const EdgeId`: one dependency edge.
//! - `pub const Capacity = struct`: the two table sizes, fixed at `init`.
//! - `pub const Row = struct`: one query with what the scheduler asks of it.
//! - `pub const Requests = struct`: the two tables and the interning of equal requests.
//!     - `pub fn init(gpa: Allocator, capacity: Capacity) Allocator.Error!Requests`
//!     - `pub fn deinit(requests: *Requests, gpa: Allocator) void`
//!     - `pub fn request(requests: *Requests, row: Row) QueryId`
//!     - `pub fn depend(requests: *Requests, prerequisite: QueryId, dependent: QueryId) void`
//!     - `pub fn queryCount(requests: Requests) u32`
//!     - `pub fn edgeCount(requests: Requests) u32`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const QueryId = core.QueryId;

/// One sparsity pattern (one circuit topology). Rows on the same pattern
/// share one symbolic factorisation and may be lanes of one batch. `.none`
/// marks a row that needs no matrix at all.
pub const PatternId = core.Handle("pattern");
/// One dependency edge: a row of the edge table.
pub const EdgeId = core.Handle("edge");

/// The sizes of the two tables. A session that asks for more rows than it
/// sized for is a bug of the caller, not a reallocation.
pub const Capacity = struct {
    /// Distinct queries, prerequisites included.
    queries_max: u32,
    /// Dependency edges, repeats included.
    edges_max: u32,
};

/// One query and the two facts the scheduler asks of it beyond the request:
/// what its analysis's contract declares, and which circuit it runs on.
pub const Row = struct {
    /// The request itself: the analysis and its parameter row.
    query: core.Query,
    /// The sparsity pattern the row runs on, or `.none`.
    pattern: PatternId = .none,
    /// The analysis's own estimate of the row's device evaluations
    /// (`evaluations(params)` of its contract).
    work: u64 = 0,
};

/// The query table and the edge table of one session. Rows and edges are
/// only ever appended; a `QueryId` stays valid for the life of the value.
pub const Requests = struct {
    rows: core.Table(Row, QueryId),
    edges: core.Table(core.Dependency, EdgeId),
    /// The row of every distinct (analysis, parameters, pattern) seen so far.
    interned: std.AutoHashMapUnmanaged(Key, QueryId),

    /// Allocates both tables for `capacity`; they start empty.
    /// Caller owns the value and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, capacity: Capacity) Allocator.Error!Requests {
        var rows: core.Table(Row, QueryId) = try .init(gpa, capacity.queries_max);
        errdefer rows.deinit(gpa);
        var edges: core.Table(core.Dependency, EdgeId) = try .init(gpa, capacity.edges_max);
        errdefer edges.deinit(gpa);
        var interned: std.AutoHashMapUnmanaged(Key, QueryId) = .empty;
        errdefer interned.deinit(gpa);
        try interned.ensureTotalCapacity(gpa, capacity.queries_max);
        assert(rows.len() == 0);
        assert(edges.len() == 0);
        return .{ .rows = rows, .edges = edges, .interned = interned };
    }

    /// Frees both tables. Invalidates every `QueryId` this value returned.
    pub fn deinit(requests: *Requests, gpa: Allocator) void {
        assert(requests.interned.count() == requests.rows.len());
        requests.interned.deinit(gpa);
        requests.edges.deinit(gpa);
        requests.rows.deinit(gpa);
        requests.* = undefined;
    }

    /// Returns the row of `row.query` on `row.pattern`, appending it when no
    /// equal request came before. Two callers that need the same operating
    /// point get the same id, so it is scheduled once. Never allocates.
    /// Asserts that a new row fits `queries_max`, and that a repeated
    /// request states the same `work` as the first.
    pub fn request(requests: *Requests, row: Row) QueryId {
        const key: Key = .{ .analysis = row.query.analysis, .params = row.query.params, .pattern = row.pattern };
        if (requests.interned.get(key)) |seen| {
            assert(requests.rows.column(.work)[seen.index()] == row.work);
            return seen;
        }
        const id = requests.rows.append(row);
        requests.interned.putAssumeCapacityNoClobber(key, id);
        assert(requests.interned.count() == requests.rows.len());
        return id;
    }

    /// Records that `dependent` cannot start before `prerequisite` has
    /// finished. A repeated edge is allowed and changes no schedule.
    /// Asserts that both rows exist, that they differ, and that the edge
    /// fits `edges_max`.
    pub fn depend(requests: *Requests, prerequisite: QueryId, dependent: QueryId) void {
        assert(prerequisite.index() < requests.rows.len());
        assert(dependent.index() < requests.rows.len());
        assert(prerequisite != dependent);
        _ = requests.edges.append(.{ .prerequisite = prerequisite, .dependent = dependent });
    }

    /// Distinct queries requested so far.
    pub fn queryCount(requests: Requests) u32 {
        return requests.rows.len();
    }

    /// Edges recorded so far, repeats included.
    pub fn edgeCount(requests: Requests) u32 {
        return requests.edges.len();
    }
};

/// What makes two requests the same row.
const Key = struct { analysis: u16, params: u32, pattern: PatternId };

comptime {
    assert(@sizeOf(PatternId) == 4);
    assert(@sizeOf(EdgeId) == 4);
}

// ---- tests ----

test "Requests.request interns equal requests and keeps distinct ones apart" {
    // Oracle: a hand-worked list. Five requests, of which the third repeats the first,
    // must give four rows whose ids follow first-request order.
    const gpa = std.testing.allocator;
    var requests: Requests = try .init(gpa, .{ .queries_max = 4, .edges_max = 2 });
    defer requests.deinit(gpa);
    const pattern: PatternId = .from(0);

    const op = requests.request(.{ .query = .{ .analysis = 1, .params = 0 }, .pattern = pattern, .work = 30 });
    const ac = requests.request(.{ .query = .{ .analysis = 0, .params = 0 }, .pattern = pattern });
    const op_again = requests.request(.{ .query = .{ .analysis = 1, .params = 0 }, .pattern = pattern, .work = 30 });
    const op_other_params = requests.request(.{ .query = .{ .analysis = 1, .params = 1 }, .pattern = pattern });
    const op_other_pattern = requests.request(.{ .query = .{ .analysis = 1, .params = 0 }, .pattern = .from(1), .work = 30 });
    requests.depend(op, ac);
    requests.depend(op_again, ac);

    try std.testing.expectEqual(op, op_again);
    try std.testing.expectEqual(@as(u32, 0), op.index());
    try std.testing.expectEqual(@as(u32, 1), ac.index());
    try std.testing.expectEqual(@as(u32, 2), op_other_params.index());
    try std.testing.expectEqual(@as(u32, 3), op_other_pattern.index());
    try std.testing.expectEqual(@as(u32, 4), requests.queryCount());
    try std.testing.expectEqual(@as(u32, 2), requests.edgeCount());
}

test "Requests.init leaks nothing when an allocation fails" {
    // Oracle: std.testing.checkAllAllocationFailures, which fails each allocation in turn.
    try std.testing.checkAllAllocationFailures(std.testing.allocator, initAndDeinit, .{});
}

fn initAndDeinit(gpa: Allocator) !void {
    var requests: Requests = try .init(gpa, .{ .queries_max = 8, .edges_max = 8 });
    defer requests.deinit(gpa);
    _ = requests.request(.{ .query = .{ .analysis = 0, .params = 0 } });
}
