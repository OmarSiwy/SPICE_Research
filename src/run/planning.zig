//! A session planned and not run: each query's plan, features and refusal
//! as the spine records them in; the list a caller reads out.
//! Cites: docs/DECISIONS.md FC7.
//!
//! Contents:
//! - `pub const Planned = struct`: one query as a run would plan it.
//! - `pub const Preview = struct`: a session's queries, planned.
//! - `pub const Planning = struct`: where the spine records them.
//!     - `pub fn init(gpa: Allocator, arena: Allocator, row_count: usize) Allocator.Error!Planning`
//!     - `pub fn deinit(planning: Planning, gpa: Allocator) void`
//!     - `pub fn record(planning: Planning, lanes: []const core.QueryId, queries: []const core.Query, placed: plan.Plan, problem: plan.Features, pins: plan.Overrides) Allocator.Error!void`
//!     - `pub fn refuse(planning: Planning, lane: core.QueryId, why: ?Refusal) void`
//!     - `pub fn finish(planning: Planning, unplanned: []const ?Refusal) Allocator.Error!Preview`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const plan = @import("plan");
const Refusal = @import("refusal.zig").Refusal;

/// One query as a run would plan it: a row of the session, its queries and
/// the queries they need first.
pub const Planned = struct {
    query: core.Query,
    plan: plan.Plan,
    /// What the planner read of it; its model list lives in `preview`'s arena.
    features: plan.Features,
    /// The session's pins that reach this query: `plan.place` with these and `features` gives `plan`.
    pins: plan.Overrides,
    /// Why a run would refuse it, or null.
    refusal: ?Refusal,
};

/// A session planned and not run.
pub const Preview = struct {
    /// Every query and what it needs first, in the session's row order; one that a refused query cancels is left out.
    rows: []const Planned,
    /// The first reason a run would refuse a query, or null.
    refusal: ?Refusal,
};

/// Where a preview's spine records each row's plan. A row is written by the
/// one batch that holds it, on a pool of one worker.
pub const Planning = struct {
    rows: []?Planned,
    arena: Allocator,

    /// Room for `row_count` rows, freed by `deinit`; what outlives it is made in `arena`.
    pub fn init(gpa: Allocator, arena: Allocator, row_count: usize) Allocator.Error!Planning {
        const rows = try gpa.alloc(?Planned, row_count);
        @memset(rows, null);
        return .{ .rows = rows, .arena = arena };
    }

    pub fn deinit(planning: Planning, gpa: Allocator) void {
        gpa.free(planning.rows);
    }

    /// Records the plan and the features every lane of a batch shares.
    pub fn record(planning: Planning, lanes: []const core.QueryId, queries: []const core.Query, placed: plan.Plan, problem: plan.Features, pins: plan.Overrides) Allocator.Error!void {
        var features = problem;
        features.models = try planning.arena.dupe(plan.ModelCount, problem.models);
        for (lanes) |lane| planning.rows[lane.index()] = .{ .query = queries[lane.index()], .plan = placed, .features = features, .pins = pins, .refusal = null };
    }

    /// Notes why a run would refuse `lane`; nothing for a lane refused before its plan.
    pub fn refuse(planning: Planning, lane: core.QueryId, why: ?Refusal) void {
        if (planning.rows[lane.index()]) |*row| row.refusal = why;
    }

    /// The rows in order, and the first refusal among them or, before any plan, among `unplanned`.
    pub fn finish(planning: Planning, unplanned: []const ?Refusal) Allocator.Error!Preview {
        var planned: std.ArrayList(Planned) = .empty;
        var refusal: ?Refusal = null;
        for (planning.rows) |row| if (row) |found| {
            try planned.append(planning.arena, found);
            refusal = refusal orelse found.refusal;
        };
        for (unplanned) |why| refusal = refusal orelse why;
        return .{ .rows = planned.items, .refusal = refusal };
    }
};
