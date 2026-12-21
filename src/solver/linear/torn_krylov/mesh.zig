//! The mesh block's factor, N2's preconditioner role: the step-size plane
//! of a lane batch on the full pattern in (devices left out, so the values
//! move only with the step weight); per lane the mesh block's rows scaled
//! by their largest magnitude, rounded to the plan's float, and factored by
//! replay on the block's own order, out; then solves of the scaled rows in
//! that float. A lane's factor is admitted when its pivots hold and its
//! condition estimate (the largest over the smallest pivot of the scaled
//! rows: a lower bound of the scaled condition number) times its float's
//! epsilon is below 1, the guard decision 6.12 names. When every lane's
//! values are equal bit for bit one factor serves the batch: lane 0's,
//! read by every lane (shared ownership), which gives each lane the bits
//! its own factor would.
//! Cites: build brief 2.5 ("Narrow precision" item 5: an f32 factor used
//! only as a preconditioner; the scaled condition number predicts where it
//! stops being free) and 4.6 (a preconditioner factor carries its own
//! precision and a condition test); decision 6.12; round 4
//! `bigdesigns/REPORT.md` section 5 (condition 1.2e9 raw, 1.8e6 scaled on a
//! real grid); docs/DECISIONS.md K18 (the replay bodies in `f32`).
//!
//! Contents:
//! - `pub fn Factor(comptime T: type) type`: the mesh factors of one lane batch in float `T`.
//!     - `pub fn init(gpa: Allocator, symbolic: *const Symbolic, slot_count: u32, lane_count: u32) Allocator.Error!Self`
//!     - `pub fn deinit(factor: *Self, gpa: Allocator) void`
//!     - `pub fn refresh(factor: *Self, symbolic: *const Symbolic, block: tear.Block, step: []const f64, pivoting: Pivoting, pool: *exec.Pool, width: exec.Width) u64`
//!     - `pub fn solve(factor: *Self, symbolic: *const Symbolic, rhs: []f64, pool: *exec.Pool, width: exec.Width) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const groups = @import("../../groups.zig");
const sparse_lu = @import("../sparse_lu/root.zig");
const replay = @import("../sparse_lu/replay.zig");
const cache = @import("../cache.zig");
const tear = @import("tear.zig");
const laneIndex = core.lanes.laneIndex;
const Lanes = core.lanes.Lanes;
const Symbolic = sparse_lu.Symbolic;
const Pivoting = sparse_lu.Pivoting;

/// The mesh factors of one lane batch, carried in `T` (`f32` or `f64`).
/// Shared or per lane, as the last `refresh` found the values.
pub fn Factor(comptime T: type) type {
    comptime assert(T == f32 or T == f64);
    return struct {
        lane_count: u32,
        /// Whether lane 0's factor serves every lane.
        shared: bool = false,
        /// The one allocation of the `T` planes below.
        narrow: []T,
        values: []T,
        lower: []T,
        upper: []T,
        diagonal: []T,
        work: []T,
        rhs: []T,
        condition: []T,
        growth: []T,
        /// Per row and lane: one over the row's largest magnitude.
        row_scale: []f64,
        /// Per lane: whether its factor may precondition.
        admitted: []bool,

        const Self = @This();
        const precision: core.precision.Precision = if (T == f32) .single else .double;

        /// Allocates the planes of `lane_count` lanes on the mesh block's
        /// structure `symbolic`, whose pattern has `slot_count` slots.
        /// Caller owns the result and must `deinit` it with `gpa`.
        /// Asserts that `lane_count >= 1`.
        pub fn init(gpa: Allocator, symbolic: *const Symbolic, slot_count: u32, lane_count: u32) Allocator.Error!Self {
            assert(lane_count >= 1);
            assert(symbolic.step_of_slot.len == slot_count);
            const lanes: usize = lane_count;
            const n: usize = symbolic.n;
            const sizes = [_]usize{ slot_count, symbolic.lower_steps.len, symbolic.upper_steps.len, n, n, n, 1, 1 };
            var total: usize = 0;
            for (sizes) |size| total += size * lanes;
            const narrow = try gpa.alloc(T, total);
            errdefer gpa.free(narrow);
            const row_scale = try gpa.alloc(f64, n * lanes);
            errdefer gpa.free(row_scale);
            const admitted = try gpa.alloc(bool, lanes);
            @memset(admitted, false);
            var parts: [sizes.len][]T = undefined;
            var at: usize = 0;
            for (&parts, sizes) |*part, size| {
                part.* = narrow[at..][0 .. size * lanes];
                at += size * lanes;
            }
            assert(at == total);
            return .{
                .lane_count = lane_count,
                .narrow = narrow,
                .values = parts[0],
                .lower = parts[1],
                .upper = parts[2],
                .diagonal = parts[3],
                .work = parts[4],
                .rhs = parts[5],
                .condition = parts[6],
                .growth = parts[7],
                .row_scale = row_scale,
                .admitted = admitted,
            };
        }

        /// Frees what `init` allocated.
        pub fn deinit(factor: *Self, gpa: Allocator) void {
            assert(factor.admitted.len == factor.lane_count);
            gpa.free(factor.narrow);
            gpa.free(factor.row_scale);
            gpa.free(factor.admitted);
            factor.* = undefined;
        }

        /// Factors the mesh block of every lane from `step`, the step-size
        /// plane on the full pattern (`step[laneIndex(slot, lane, lane_count)]`):
        /// rows scaled, rounded to `T`, replayed on `symbolic`'s order, each
        /// lane admitted or not. One factor when every lane's values are
        /// equal bit for bit. Returns the multiply-add pairs done.
        /// Allocates nothing. Asserts the plane's size.
        pub fn refresh(factor: *Self, symbolic: *const Symbolic, block: tear.Block, step: []const f64, pivoting: Pivoting, pool: *exec.Pool, width: exec.Width) u64 {
            const lanes: usize = factor.lane_count;
            assert(step.len % lanes == 0);
            assert(block.slots.len == symbolic.step_of_slot.len);
            const pattern = block.pattern();
            factor.shared = lanes > 1 and equal: {
                for (block.slots) |slot| {
                    const first: u64 = @bitCast(step[slot * lanes]);
                    for (1..lanes) |lane| if (@as(u64, @bitCast(step[laneIndex(slot, lane, lanes)])) != first) break :equal false;
                }
                break :equal true;
            };
            const factored: usize = if (factor.shared) 1 else lanes;
            // Each row's largest magnitude, then the scaled rows in `T`.
            @memset(factor.row_scale, 0);
            for (0..symbolic.n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                const row = pattern.row_of[slot].index();
                for (0..lanes) |lane| {
                    const scale = &factor.row_scale[laneIndex(row, lane, lanes)];
                    scale.* = @max(scale.*, @abs(step[laneIndex(block.slots[slot], lane, lanes)]));
                }
            };
            for (factor.row_scale) |*scale| scale.* = if (scale.* > 0) 1 / scale.* else 1;
            for (0..symbolic.n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                const row = pattern.row_of[slot].index();
                for (0..factored) |lane| {
                    const value = step[laneIndex(block.slots[slot], lane, lanes)] * factor.row_scale[laneIndex(row, lane, lanes)];
                    factor.values[slot * factored + lane] = @floatCast(value);
                }
            };
            const Context = struct { factor: *Self, symbolic: *const Symbolic, lanes: usize, pivoting: Pivoting };
            groups.run(pool, width, @intCast(factored), &Context{ .factor = factor, .symbolic = symbolic, .lanes = factored, .pivoting = pivoting }, struct {
                fn group(comptime F: type, context: *const Context, first: usize) void {
                    const N = Lanes(T, F.width);
                    const mine = context.factor;
                    const failed = replay.refactorLanes(N, context.symbolic, mine.values, mine, mine.condition, mine.growth, context.symbolic.n, context.lanes, first, context.pivoting.relative, context.pivoting.absolute);
                    var lanes_failed = N.each(failed);
                    for (mine.admitted[first..][0..F.width], mine.condition[first..][0..F.width]) |*admitted, condition| {
                        admitted.* = (cache.Preconditioner{ .precision = precision, .condition = condition }).admits();
                    }
                    while (lanes_failed.next()) |lane| mine.admitted[first + lane] = false;
                }
            }.group);
            if (factor.shared) @memset(factor.admitted[1..], factor.admitted[0]);
            return symbolic.counts.pairs * factored;
        }

        /// Solves the mesh block in place for every lane: `rhs` holds one
        /// entry per row of the block and lane (`f64`); its rows are scaled
        /// as the factor's were, solved in `T` and widened back. A lane
        /// whose factor was not admitted gets garbage. Allocates nothing.
        /// Asserts the plane's size.
        pub fn solve(factor: *Self, symbolic: *const Symbolic, rhs: []f64, pool: *exec.Pool, width: exec.Width) void {
            const lanes: usize = factor.lane_count;
            assert(rhs.len == symbolic.n * lanes);
            for (factor.rhs, rhs, factor.row_scale) |*narrow, value, scale| narrow.* = @floatCast(value * scale);
            const Context = struct { factor: *Self, symbolic: *const Symbolic };
            groups.run(pool, width, factor.lane_count, &Context{ .factor = factor, .symbolic = symbolic }, struct {
                fn group(comptime F: type, context: *const Context, first: usize) void {
                    const N = Lanes(T, F.width);
                    const mine = context.factor;
                    const count = mine.lane_count;
                    if (mine.shared) {
                        const one = context.symbolic.lower_steps.len;
                        const planes = .{ .lower = mine.lower[0..one], .upper = mine.upper[0..context.symbolic.upper_steps.len], .diagonal = mine.diagonal[0..context.symbolic.n], .work = mine.work };
                        sparse_lu.solve_forms.solveReplay(N, .shared, context.symbolic, planes, mine.rhs, count, first);
                    } else {
                        sparse_lu.solve_forms.solveReplay(N, .per_lane, context.symbolic, mine, mine.rhs, count, first);
                    }
                }
            }.group);
            for (rhs, factor.rhs) |*value, narrow| value.* = narrow;
        }
    };
}

// ---- tests ----

const testing = std.testing;

test "the mesh factor solves its block, shared when the lanes agree" {
    // Oracle: the block's own matrix applied to the solution (a residual
    // certificate) within the float's epsilon times its condition; and a shared
    // factor gives every lane the bits of the per-lane factor of the same values.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    // A 4 by 4 resistor grid with a conductance to ground at one corner.
    const side = 4;
    const n = side * side;
    var rows: std.ArrayList(core.UnknownId) = .empty;
    defer rows.deinit(gpa);
    var columns: std.ArrayList(core.UnknownId) = .empty;
    defer columns.deinit(gpa);
    for (0..n) |column| for (0..n) |row| {
        const distance = if (row > column) row - column else column - row;
        if (distance == 0 or distance == side or (distance == 1 and row / side == column / side)) {
            try rows.append(gpa, .from(row));
            try columns.append(gpa, .from(column));
        }
    };
    var assembly = try core.pattern.build(gpa, n, rows.items, columns.items);
    defer assembly.deinit(gpa);
    const pattern = assembly.pattern;
    var symbolic: Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    const slots = pattern.slotCount();
    const identity = try gpa.alloc(u32, slots);
    defer gpa.free(identity);
    for (identity, 0..) |*slot, index| slot.* = @intCast(index);
    const unknowns = try gpa.alloc(u32, n);
    defer gpa.free(unknowns);
    for (unknowns, 0..) |*unknown, index| unknown.* = @intCast(index);
    const block: tear.Block = .{ .unknowns = unknowns, .column_starts = pattern.column_starts, .row_of = pattern.row_of, .slots = identity };

    const lanes = 3;
    for ([_]bool{ true, false }) |equal| {
        const step = try gpa.alloc(f64, slots * lanes);
        defer gpa.free(step);
        for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| for (0..lanes) |lane| {
            const row = pattern.row_of[slot].index();
            const g: f64 = 2.0 + if (equal) 0 else @as(f64, @floatFromInt(lane));
            const degree: f64 = @floatFromInt(pattern.column_starts[column + 1] - pattern.column_starts[column] - 1);
            step[laneIndex(slot, lane, lanes)] = if (row == column) g * degree + @as(f64, if (column == 0) 1e-3 else 0) else -g;
        };
        var factor: Factor(f32) = try .init(gpa, &symbolic, slots, lanes);
        defer factor.deinit(gpa);
        _ = factor.refresh(&symbolic, block, step, .{ .relative = 1e-3, .absolute = 1e-13 }, &pool, .w2);
        try testing.expectEqual(equal, factor.shared);
        for (factor.admitted) |admitted| try testing.expect(admitted);
        var rhs: [n * lanes]f64 = undefined;
        for (&rhs, 0..) |*value, index| value.* = @as(f64, @floatFromInt(index % 7)) - 3;
        const original = rhs;
        factor.solve(&symbolic, &rhs, &pool, .w2);
        // The residual of each lane against the f64 matrix, relative to the right-hand side.
        for (0..lanes) |lane| {
            var worst: f64 = 0;
            for (0..n) |row| {
                var sum: f64 = 0;
                for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                    if (pattern.row_of[slot].index() == row) sum += step[laneIndex(slot, lane, lanes)] * rhs[laneIndex(column, lane, lanes)];
                };
                worst = @max(worst, @abs(sum - original[laneIndex(row, lane, lanes)]));
            }
            try testing.expect(worst <= 1e-2 * 3);
        }
        if (!equal) continue;
        // Each lane alone: a one-lane factor of its own values gives the bits the shared batch gave it.
        for (0..lanes) |lane| {
            const own = try gpa.alloc(f64, slots);
            defer gpa.free(own);
            for (own, 0..) |*value, slot| value.* = step[laneIndex(slot, lane, lanes)];
            var alone: Factor(f32) = try .init(gpa, &symbolic, slots, 1);
            defer alone.deinit(gpa);
            _ = alone.refresh(&symbolic, block, own, .{ .relative = 1e-3, .absolute = 1e-13 }, &pool, .w1);
            var one: [n]f64 = undefined;
            for (&one, 0..) |*value, row| value.* = original[laneIndex(row, lane, lanes)];
            alone.solve(&symbolic, &one, &pool, .w1);
            for (one, 0..) |value, row| try testing.expectEqual(@as(u64, @bitCast(value)), @as(u64, @bitCast(rhs[laneIndex(row, lane, lanes)])));
        }
    }
}
