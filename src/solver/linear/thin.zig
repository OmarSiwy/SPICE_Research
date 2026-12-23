//! A lane batch factored and solved on the thin factor's lane plan: one
//! circuit with its alike rows side by side (`sparse_lu.row_lanes`), several
//! with the circuits side by side (`sparse_lu.lane_batch`), one on a plan
//! laid out for several workers by them (`sparse_lu.lane_crew`), the same
//! bits every way. A lane whose pivots the plan's order refuses takes the
//! general sparse factor for that iteration, one of its own that keeps its
//! pivot sequence between refusals, as a run alone does: so a batch's lane
//! still equals its run alone.
//! Cites: docs/DECISIONS.md SO5, SO7 and SO9.
//!
//! Contents:
//! - `pub const Right`: where a larger system's right-hand side lies.
//! - `pub const Plan`: the lane plan at this host's width.
//! - `pub const Layouts = struct`: a thin matrix's plan, and the same rows laid out for crews.
//!     - `pub fn under(layouts: Layouts, workers: u32) ?usize`
//! - `pub const Numeric = struct`: a batch's factors.
//!     - `pub fn init(gpa: Allocator, layouts: Layouts, lane_count: u32) Allocator.Error!Numeric`
//!     - `pub fn deinit(numeric: *Numeric, gpa: Allocator) void`
//!     - `pub fn factor(numeric: *Numeric, layouts: Layouts, symbolic: *const sparse_lu.Symbolic, values: []const f64, accuracy: core.Accuracy, singular: []bool, growth: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64`
//!     - `pub fn solve(numeric: *Numeric, layouts: Layouts, rhs: []f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn solvesAt(numeric: *const Numeric) bool`
//!     - `pub fn solveAt(numeric: *Numeric, layouts: Layouts, right: Right, x: []f64, pool: *exec.Pool) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const laneIndex = core.lanes.laneIndex;
const sparse_lu = @import("sparse_lu/root.zig");
const row_lanes = sparse_lu.row_lanes;

/// Where a larger system's right-hand side lies for a thin factor.
pub const Right = sparse_lu.lane_crew.Right;

/// The lane plan at this host's width.
pub const Plan = row_lanes.Plan(row_lanes.host_width);

/// The plan of a thin matrix, and its rows laid out for crews: one lane
/// takes at every factor the layout for the workers it has then, so nothing is
/// tied to a count that may change between two steps.
pub const Layouts = struct {
    whole: *const Plan,
    /// By ascending count of workers, from two on; empty where one worker makes the factor.
    shared: []const Plan = &.{},

    /// The layout for the most workers `workers` can fill, null for the whole plan.
    pub fn under(layouts: Layouts, workers: u32) ?usize {
        var found: ?usize = null;
        for (layouts.shared, 0..) |*plan, index| {
            if (plan.shared.?.cut.shares.units <= workers) found = index;
        }
        return found;
    }
};

/// A batch's factors on a matrix's `Layouts`.
pub const Numeric = struct {
    kernel: union(enum) {
        alone: row_lanes.Numeric(row_lanes.host_width),
        batch: sparse_lu.lane_batch.Numeric(row_lanes.host_width),
    },
    /// One lane's planes for each shared layout, and which of them holds the last factor; null for `kernel`.
    crews: []Crew,
    crewed: ?usize = null,
    /// Per lane: its general factor, made at its first refusal, and whether
    /// the last factor is it.
    own: []?sparse_lu.Numeric,
    refused: []bool,
    /// One lane's slot values, then one lane's right-hand side; empty until a refusal.
    scratch: []f64 = &.{},

    const Crew = sparse_lu.lane_crew.Numeric(row_lanes.host_width);

    /// Allocates the factors of `lane_count` lanes on `layouts`. Caller owns
    /// the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, layouts: Layouts, lane_count: u32) Allocator.Error!Numeric {
        assert(lane_count >= 1);
        const plan = layouts.whole;
        const crews = try gpa.alloc(Crew, if (lane_count == 1) layouts.shared.len else 0);
        errdefer gpa.free(crews);
        var made: usize = 0;
        errdefer for (crews[0..made]) |*crew| crew.deinit(gpa);
        for (crews, layouts.shared[0..crews.len]) |*crew, *shared| {
            crew.* = try .init(gpa, shared);
            made += 1;
        }
        const own = try gpa.alloc(?sparse_lu.Numeric, lane_count);
        errdefer gpa.free(own);
        @memset(own, null);
        const refused = try gpa.alloc(bool, lane_count);
        errdefer gpa.free(refused);
        @memset(refused, true);
        return .{
            .kernel = if (lane_count == 1) .{ .alone = try .init(gpa, plan) } else .{ .batch = try .init(gpa, plan, lane_count) },
            .crews = crews,
            .own = own,
            .refused = refused,
        };
    }

    /// Frees the factors with the `gpa` that `init` allocated them from.
    pub fn deinit(numeric: *Numeric, gpa: Allocator) void {
        switch (numeric.kernel) {
            inline else => |*member| member.deinit(gpa),
        }
        for (numeric.crews) |*crew| crew.deinit(gpa);
        gpa.free(numeric.crews);
        for (numeric.own) |*maybe| if (maybe.*) |*general| general.deinit(gpa);
        gpa.free(numeric.own);
        gpa.free(numeric.refused);
        gpa.free(numeric.scratch);
        numeric.* = undefined;
    }

    /// Factors every lane's matrix, slot values in
    /// `values[laneIndex(slot, lane, lane_count)]`, on `layouts`, and each lane
    /// it refuses on `symbolic`, the general factor's symbolic step of the
    /// same pattern. Writes per lane whether it has no usable factor into
    /// `singular` and its growth into `growth`; returns the operations done.
    /// Allocates only for a refused lane. Errors: `OutOfMemory`, after which
    /// no lane's factor is to be used.
    pub fn factor(numeric: *Numeric, layouts: Layouts, symbolic: *const sparse_lu.Symbolic, values: []const f64, accuracy: core.Accuracy, singular: []bool, growth: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64 {
        const lane_count = numeric.own.len;
        const plan = layouts.whole;
        assert(singular.len == lane_count and growth.len == lane_count);
        assert(symbolic.n == plan.n);
        var operations = plan.counts.operations * lane_count;
        // Workers who must sleep to wait for each other cost more than they save.
        numeric.crewed = if (numeric.crews.len > 0 and pool.awake()) layouts.under(pool.workerCount()) else null;
        if (numeric.crewed) |index| {
            const crew = &numeric.crews[index];
            numeric.refused[0] = !crew.factor(&layouts.shared[index], values, accuracy.pivtol, pool);
            growth[0] = crew.rows.growth;
        } else switch (numeric.kernel) {
            .alone => |*member| {
                numeric.refused[0] = !member.factor(plan, values, accuracy.pivtol);
                growth[0] = member.growth;
            },
            .batch => |*member| {
                member.factor(plan, values, accuracy.pivtol, growth, pool, width);
                @memcpy(numeric.refused, member.refused);
            },
        }
        @memset(singular, false);
        for (numeric.refused, numeric.own, 0..) |refused, *own, lane| {
            if (!refused) continue;
            const slots: usize = plan.slot_count;
            if (numeric.scratch.len == 0) numeric.scratch = try gpa.alloc(f64, slots + plan.n);
            const matrix = numeric.scratch[0..slots];
            for (matrix, 0..) |*value, slot| value.* = values[laneIndex(slot, lane, lane_count)];
            if (own.* == null) own.* = try .init(gpa, 1);
            const general = &own.*.?;
            operations += try sparse_lu.factor(symbolic, general, matrix, .of(accuracy), gpa, pool, width);
            singular[lane] = general.singular[0];
            growth[lane] = general.growth[0];
        }
        return operations;
    }

    /// Solves every lane's `A x = rhs` in place on its last factor,
    /// `rhs[laneIndex(row, lane, lane_count)]`. Allocates nothing.
    pub fn solve(numeric: *Numeric, layouts: Layouts, rhs: []f64, pool: *exec.Pool, width: exec.Width) void {
        const lane_count = numeric.own.len;
        const plan = layouts.whole;
        assert(rhs.len == plan.n * lane_count);
        if (numeric.crewed) |index| {
            if (!numeric.refused[0]) numeric.crews[index].solve(&layouts.shared[index], .{ .values = rhs }, rhs, pool);
        } else switch (numeric.kernel) {
            .alone => |*member| if (!numeric.refused[0]) member.solve(plan, rhs),
            .batch => |*member| member.solve(plan, rhs, pool, width),
        }
        for (numeric.refused, numeric.own, 0..) |refused, *own, lane| {
            if (!refused) continue;
            const x = numeric.scratch[plan.slot_count..];
            for (x, 0..) |*value, row| value.* = rhs[laneIndex(row, lane, lane_count)];
            sparse_lu.solve(&own.*.?, x, pool, width);
            for (x, 0..) |value, row| rhs[laneIndex(row, lane, lane_count)] = value;
        }
    }

    /// Whether `solveAt` serves the last factor: one lane whose pivots the order kept.
    pub fn solvesAt(numeric: *const Numeric) bool {
        return numeric.own.len == 1 and !numeric.refused[0];
    }

    /// `solve` where the matrix is part of a larger system: its right-hand
    /// side as `right` says, unknown `k` into `x[right.places[k]]`, the rest of
    /// `x` left as it is. Allocates nothing. Asserts `solvesAt`.
    pub fn solveAt(numeric: *Numeric, layouts: Layouts, right: Right, x: []f64, pool: *exec.Pool) void {
        assert(numeric.solvesAt());
        if (numeric.crewed) |index| return numeric.crews[index].solve(&layouts.shared[index], right, x, pool);
        numeric.kernel.alone.solveAt(layouts.whole, right, x);
    }
};

// ---- tests ----

const testing = std.testing;

test "a lane the plan's order refuses solves as it does alone, refusal after refusal" {
    // Oracle: each lane as a batch of one, through the same three factors in turn, bit for
    // bit; and the solution of the 2 by 2 systems [a 1; 1 b] worked by hand:
    // x = (b f - g, a g - f) / (a b - 1). At a = 1e-14 and b = 1e-2 either pivot first leaves
    // the other swamped (`lanes.zig`), so the general factor, which swaps the rows, must
    // take it; at a = b = 1 no factor holds. Lanes 1 and 4 are refused in turn and together.
    const gpa = testing.allocator;
    var rows: [4]core.UnknownId = .{ .from(0), .from(1), .from(0), .from(1) };
    var columns: [4]core.UnknownId = .{ .from(0), .from(0), .from(1), .from(1) };
    var assembly = try core.pattern.build(gpa, 2, &rows, &columns);
    defer assembly.deinit(gpa);
    var plan: Plan = try .init(gpa, assembly.pattern);
    defer plan.deinit(gpa);
    var symbolic: sparse_lu.Symbolic = try .init(gpa, assembly.pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    const lane_count = 11;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    var many: Numeric = try .init(gpa, .{ .whole = &plan }, lane_count);
    defer many.deinit(gpa);
    var alone: [lane_count]Numeric = undefined;
    for (&alone) |*one| one.* = try .init(gpa, .{ .whole = &plan }, 1);
    defer for (&alone) |*one| one.deinit(gpa);
    const swamped = [_][]const usize{ &.{1}, &.{ 1, 4 }, &.{4} };
    for (swamped, 0..) |refused, round| {
        var values: [4 * lane_count]f64 = undefined;
        var rhs: [2 * lane_count]f64 = undefined;
        for (0..lane_count) |lane| {
            const step: f64 = @floatFromInt(lane + 3 * round);
            var a = 2 + 0.1 * step;
            var b = 3 + 0.2 * step;
            if (std.mem.findScalar(usize, refused, lane) != null) {
                a = 1e-14 * (1 + step);
                b = 1e-2;
            }
            if (lane == 7) {
                a = 1;
                b = 1;
            }
            for ([_]f64{ a, 1, 1, b }, 0..) |value, slot| values[laneIndex(slot, lane, lane_count)] = value;
            for ([_]f64{ 1 + step, 5 }, 0..) |value, row| rhs[laneIndex(row, lane, lane_count)] = value;
        }
        var x = rhs;
        var singular: [lane_count]bool = undefined;
        var growth: [lane_count]f64 = undefined;
        _ = try many.factor(.{ .whole = &plan }, &symbolic, &values, .{}, &singular, &growth, gpa, &pool, .w4);
        many.solve(.{ .whole = &plan }, &x, &pool, .w4);
        for (&alone, 0..) |*one, lane| {
            var own: [4]f64 = undefined;
            for (&own, 0..) |*value, slot| value.* = values[laneIndex(slot, lane, lane_count)];
            var y = [_]f64{ rhs[laneIndex(0, lane, lane_count)], rhs[laneIndex(1, lane, lane_count)] };
            const f = y[0];
            const g = y[1];
            var own_singular: [1]bool = undefined;
            var own_growth: [1]f64 = undefined;
            _ = try one.factor(.{ .whole = &plan }, &symbolic, &own, .{}, &own_singular, &own_growth, gpa, &pool, .w1);
            one.solve(.{ .whole = &plan }, &y, &pool, .w1);
            try testing.expectEqual(own_singular[0], singular[lane]);
            try testing.expectEqual(lane == 7, singular[lane]);
            const expected = lane == 7 or std.mem.findScalar(usize, refused, lane) != null;
            try testing.expectEqual(expected, many.refused[lane]);
            if (lane == 7) continue;
            try testing.expectEqual(@as(u64, @bitCast(own_growth[0])), @as(u64, @bitCast(growth[lane])));
            const determinant = own[0] * own[3] - 1;
            for ([_]f64{ (own[3] * f - g) / determinant, (own[0] * g - f) / determinant }, y, 0..) |want, got, row| {
                try testing.expectApproxEqRel(want, got, 1e-12);
                try testing.expectEqual(@as(u64, @bitCast(got)), @as(u64, @bitCast(x[laneIndex(row, lane, lane_count)])));
            }
        }
    }
}
