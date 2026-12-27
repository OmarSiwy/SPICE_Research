//! A lane batch factored and solved on the thin factor's lane plan: one
//! circuit with its alike rows side by side (`sparse_lu.row_lanes`), several
//! with the circuits side by side (`sparse_lu.lane_batch`), the same bits
//! either way. A lane whose pivots the plan's order refuses takes the
//! general sparse factor for that iteration, one of its own that keeps its
//! pivot sequence between refusals, as a run alone does: so a batch's lane
//! still equals its run alone.
//! Cites: docs/DECISIONS.md SO5 and SO7.
//!
//! Contents:
//! - `pub const Plan`: the lane plan at this host's width.
//! - `pub const Numeric = struct`: a batch's factors.
//!     - `pub fn init(gpa: Allocator, plan: *const Plan, lane_count: u32) Allocator.Error!Numeric`
//!     - `pub fn deinit(numeric: *Numeric, gpa: Allocator) void`
//!     - `pub fn factor(numeric: *Numeric, plan: *const Plan, symbolic: *const sparse_lu.Symbolic, values: []const f64, accuracy: core.Accuracy, singular: []bool, growth: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64`
//!     - `pub fn smallEver(numeric: *const Numeric, lane: usize) u32`
//!     - `pub fn pivotRatio(numeric: *const Numeric, lane: usize) f64`
//!     - `pub fn solve(numeric: *Numeric, plan: *const Plan, rhs: []f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn solveStep(numeric: *Numeric, plan: *const Plan, residual: []const f64, places: []const u32, x: []f64, pool: *exec.Pool) bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const laneIndex = core.lanes.laneIndex;
const digits = @import("digits.zig");
const sparse_lu = @import("sparse_lu/root.zig");
const row_lanes = sparse_lu.row_lanes;

/// The lane plan at this host's width.
pub const Plan = row_lanes.Plan(row_lanes.host_width);

/// A batch's factors on a `Plan`.
pub const Numeric = struct {
    kernel: union(enum) {
        alone: row_lanes.Numeric(row_lanes.host_width),
        batch: sparse_lu.lane_batch.Numeric(row_lanes.host_width),
    },
    /// Per lane: its general factor, made at its first refusal, and whether
    /// the last factor is it.
    own: []?sparse_lu.Numeric,
    refused: []bool,
    /// One lane's slot values, then one lane's right-hand side; empty until a refusal.
    scratch: []f64 = &.{},

    /// Allocates the factors of `lane_count` lanes on `plan`. Caller owns
    /// the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, plan: *const Plan, lane_count: u32) Allocator.Error!Numeric {
        assert(lane_count >= 1);
        const own = try gpa.alloc(?sparse_lu.Numeric, lane_count);
        errdefer gpa.free(own);
        @memset(own, null);
        const refused = try gpa.alloc(bool, lane_count);
        errdefer gpa.free(refused);
        @memset(refused, true);
        return .{
            .kernel = if (lane_count == 1) .{ .alone = try .init(gpa, plan) } else .{ .batch = try .init(gpa, plan, lane_count) },
            .own = own,
            .refused = refused,
        };
    }

    /// Frees the factors with the `gpa` that `init` allocated them from.
    pub fn deinit(numeric: *Numeric, gpa: Allocator) void {
        switch (numeric.kernel) {
            inline else => |*member| member.deinit(gpa),
        }
        for (numeric.own) |*maybe| if (maybe.*) |*general| general.deinit(gpa);
        gpa.free(numeric.own);
        gpa.free(numeric.refused);
        gpa.free(numeric.scratch);
        numeric.* = undefined;
    }

    /// Factors every lane's matrix, slot values in
    /// `values[laneIndex(slot, lane, lane_count)]`, on `plan`, and each lane
    /// it refuses on `symbolic`, the general factor's symbolic step of the
    /// same pattern. Writes per lane whether it has no usable factor into
    /// `singular` and its growth into `growth`; returns the operations done.
    /// Allocates only for a refused lane. Errors: `OutOfMemory`, after which
    /// no lane's factor is to be used.
    pub fn factor(numeric: *Numeric, plan: *const Plan, symbolic: *const sparse_lu.Symbolic, values: []const f64, accuracy: core.Accuracy, singular: []bool, growth: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64 {
        const lane_count = numeric.own.len;
        assert(singular.len == lane_count and growth.len == lane_count);
        assert(symbolic.n == plan.n);
        var operations = plan.counts.operations * lane_count;
        switch (numeric.kernel) {
            .alone => |*member| {
                numeric.refused[0] = !member.factor(plan, values, accuracy.pivtol, pool);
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

    /// The last unknown of lane `lane` that a factor took under `pivtol`, or
    /// `digits.none`: the general factor's, which alone takes one.
    pub fn smallEver(numeric: *const Numeric, lane: usize) u32 {
        return if (numeric.own[lane]) |*general| general.small_ever[0] else digits.none;
    }

    /// Lane `lane`'s largest pivot over its smallest where the general factor has it. The plan refuses a pivot that rounding alone left, so it has none to tell: 1.
    pub fn pivotRatio(numeric: *const Numeric, lane: usize) f64 {
        return if (numeric.refused[lane]) numeric.own[lane].?.pivotRatio(0) else 1;
    }

    /// Solves every lane's `A x = rhs` in place on its last factor,
    /// `rhs[laneIndex(row, lane, lane_count)]`. Allocates nothing.
    pub fn solve(numeric: *Numeric, plan: *const Plan, rhs: []f64, pool: *exec.Pool, width: exec.Width) void {
        const lane_count = numeric.own.len;
        assert(rhs.len == plan.n * lane_count);
        switch (numeric.kernel) {
            .alone => |*member| if (!numeric.refused[0]) member.solve(plan, rhs, pool),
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

    /// `lane_crew.Numeric.solveStep` on the last factor, or false, and nothing is done, but for one lane whose pivots
    /// the order kept, its rows shared out: one worker alone copies the residual sooner in a row than it reads it,
    /// line by line in the order of elimination, from the cores that wrote it. Allocates nothing.
    pub fn solveStep(numeric: *Numeric, plan: *const Plan, residual: []const f64, places: []const u32, x: []f64, pool: *exec.Pool) bool {
        if (numeric.own.len != 1 or numeric.refused[0] or plan.shares.units == 1) return false;
        numeric.kernel.alone.solveStep(plan, residual, places, x, pool);
        return true;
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
    defer plan.deinit();
    var symbolic: sparse_lu.Symbolic = try .init(gpa, assembly.pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    const lane_count = 11;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    var many: Numeric = try .init(gpa, &plan, lane_count);
    defer many.deinit(gpa);
    var alone: [lane_count]Numeric = undefined;
    for (&alone) |*one| one.* = try .init(gpa, &plan, 1);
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
        _ = try many.factor(&plan, &symbolic, &values, .{}, &singular, &growth, gpa, &pool, .w4);
        many.solve(&plan, &x, &pool, .w4);
        for (&alone, 0..) |*one, lane| {
            var own: [4]f64 = undefined;
            for (&own, 0..) |*value, slot| value.* = values[laneIndex(slot, lane, lane_count)];
            var y = [_]f64{ rhs[laneIndex(0, lane, lane_count)], rhs[laneIndex(1, lane, lane_count)] };
            const f = y[0];
            const g = y[1];
            var own_singular: [1]bool = undefined;
            var own_growth: [1]f64 = undefined;
            _ = try one.factor(&plan, &symbolic, &own, .{}, &own_singular, &own_growth, gpa, &pool, .w1);
            one.solve(&plan, &y, &pool, .w1);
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
