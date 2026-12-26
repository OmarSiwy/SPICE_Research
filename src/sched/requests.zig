//! Requests: what the session asked for, as two tables. One `request` per
//! query a caller or an analysis's `depends` needs and one `depend` per
//! "this row needs that row first" in; a query table and an edge table out,
//! in which equal requests are one row. That is how a shared prerequisite
//! (the operating point three sweeps need) runs once.
//! Cites: build brief 4.2 ("Queries") and 4.8 ("Shared prerequisites ... run
//! once"); docs/DECISIONS.md F16 (a query row is the request and nothing else).
//!
//! Contents:
//! - `pub const EdgeId`: one dependency edge.
//! - `pub const Capacity = struct`: the two table sizes, fixed at `init`.
//! - `pub const Requests = struct`: the two tables and the interning of equal requests.
//!     - `pub fn init(gpa: Allocator, capacity: Capacity) Allocator.Error!Requests`
//!     - `pub fn deinit(requests: *Requests, gpa: Allocator) void`
//!     - `pub fn request(requests: *Requests, query: core.Query) QueryId`
//!     - `pub fn depend(requests: *Requests, prerequisite: QueryId, dependent: QueryId) void`
//!     - `pub fn queryCount(requests: Requests) u32`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const QueryId = core.QueryId;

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

/// The query table and the edge table of one session. Rows and edges are
/// only ever appended; a `QueryId` stays valid for the life of the value.
pub const Requests = struct {
    rows: std.ArrayList(core.Query),
    edges: core.Table(core.Dependency, EdgeId),
    /// The row of every distinct request seen so far.
    interned: std.AutoHashMapUnmanaged(core.Query, QueryId),

    /// Allocates both tables for `capacity`; they start empty.
    /// Caller owns the value and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, capacity: Capacity) Allocator.Error!Requests {
        var rows: std.ArrayList(core.Query) = try .initCapacity(gpa, capacity.queries_max);
        errdefer rows.deinit(gpa);
        var edges: core.Table(core.Dependency, EdgeId) = try .init(gpa, capacity.edges_max);
        errdefer edges.deinit(gpa);
        var interned: std.AutoHashMapUnmanaged(core.Query, QueryId) = .empty;
        errdefer interned.deinit(gpa);
        try interned.ensureTotalCapacity(gpa, capacity.queries_max);
        assert(edges.len() == 0);
        return .{ .rows = rows, .edges = edges, .interned = interned };
    }

    /// Frees both tables. Invalidates every `QueryId` this value returned.
    pub fn deinit(requests: *Requests, gpa: Allocator) void {
        assert(requests.interned.count() == requests.rows.items.len);
        requests.interned.deinit(gpa);
        requests.edges.deinit(gpa);
        requests.rows.deinit(gpa);
        requests.* = undefined;
    }

    /// Returns the row of `query`, appending it when no equal request came
    /// before. Two callers that need the same operating point get the same
    /// id, so it is scheduled once. Never allocates.
    /// Asserts that a new row fits `queries_max`.
    pub fn request(requests: *Requests, query: core.Query) QueryId {
        if (requests.interned.get(query)) |seen| return seen;
        const id: QueryId = .from(requests.queryCount());
        requests.rows.appendAssumeCapacity(query);
        requests.interned.putAssumeCapacityNoClobber(query, id);
        return id;
    }

    /// Records that `dependent` cannot start before `prerequisite` has
    /// finished. A repeated edge is allowed and changes no schedule.
    /// Asserts that both rows exist, that they differ, and that the edge
    /// fits `edges_max`.
    pub fn depend(requests: *Requests, prerequisite: QueryId, dependent: QueryId) void {
        assert(prerequisite.index() < requests.queryCount());
        assert(dependent.index() < requests.queryCount());
        assert(prerequisite != dependent);
        _ = requests.edges.append(.{ .prerequisite = prerequisite, .dependent = dependent });
    }

    /// Distinct queries requested so far.
    pub fn queryCount(requests: Requests) u32 {
        return @intCast(requests.rows.items.len);
    }
};

comptime {
    assert(@sizeOf(EdgeId) == 4);
}

// ---- tests ----

test "Requests.request interns equal requests and keeps distinct ones apart" {
    // Oracle: a hand-worked list. Four requests, of which the third repeats the first,
    // must give three rows whose ids follow first-request order.
    const gpa = std.testing.allocator;
    var requests: Requests = try .init(gpa, .{ .queries_max = 3, .edges_max = 2 });
    defer requests.deinit(gpa);
    const op = requests.request(.{ .analysis = 1, .params = 0 });
    const ac = requests.request(.{ .analysis = 0, .params = 0 });
    const op_again = requests.request(.{ .analysis = 1, .params = 0 });
    const op_other_params = requests.request(.{ .analysis = 1, .params = 1 });
    requests.depend(op, ac);
    requests.depend(op_again, ac);

    try std.testing.expectEqual(op, op_again);
    try std.testing.expectEqual(@as(u32, 0), op.index());
    try std.testing.expectEqual(@as(u32, 1), ac.index());
    try std.testing.expectEqual(@as(u32, 2), op_other_params.index());
    try std.testing.expectEqual(@as(u32, 3), requests.queryCount());
    try std.testing.expectEqual(@as(u32, 2), requests.edges.len());
}

test "Requests.init leaks nothing when an allocation fails" {
    // Oracle: std.testing.checkAllAllocationFailures, which fails each allocation in turn.
    try std.testing.checkAllAllocationFailures(std.testing.allocator, initAndDeinit, .{});
}

fn initAndDeinit(gpa: Allocator) !void {
    var requests: Requests = try .init(gpa, .{ .queries_max = 8, .edges_max = 8 });
    defer requests.deinit(gpa);
    _ = requests.request(.{ .analysis = 0, .params = 0 });
}
