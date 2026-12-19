//! A fresh factor of one lane with threshold partial pivoting: the
//! symbolic step's result (the pattern, the column order and the row each
//! column prefers) and one lane's slot values in; that lane's own
//! structure (a `Symbolic`, built by the same `Walk`), its L, U and pivots,
//! and its estimates out. Left-looking, column by column: the reach of the
//! column through L, the sparse triangular solve in the reach's
//! topological order, then the pivot. A column keeps its preferred row
//! while that entry is above `absolute` and at least `relative` times the
//! largest candidate; otherwise it takes the largest, and the column that
//! preferred that row inherits the row given up. It is every lane's first
//! factor, whose pivot sequence the lane then keeps, and what a lane whose
//! replay fails falls back to; and it is the replay's oracle, since its
//! numbers come from its own elimination, not from `replay.zig`.
//! Cites: Gilbert and Peierls 1988; ESpice `main` `src/solver/lu_factor.zig`
//! at 9578555 (`factorPass`: the walk, the threshold test with diagonal
//! preference, the hand-off of a wanted row, the not-finite flag); ngspice
//! 44 manual 11.1.2 (`pivrel`, `pivtol`).
//!
//! Contents:
//! - `pub const Pivoting = struct`: the two pivot thresholds of the accuracy set.
//! - `pub const Factor = struct`: one lane's own factor.
//!     - `pub fn deinit(fresh: *Factor, gpa: Allocator) void`
//!     - `pub fn intoSymbolic(fresh: *Factor, gpa: Allocator) Symbolic`
//! - `pub const Error`: why no factor came out.
//! - `pub fn factor(gpa: Allocator, ordered: *const Symbolic, values: []const f64, lane: u32, lane_count: u32, pivoting: Pivoting) Error!Factor`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const symbolic_step = @import("symbolic.zig");
const Symbolic = symbolic_step.Symbolic;

/// The two pivot thresholds of the accuracy set (`pivrel`, `pivtol`): a
/// pivot is kept while it is above `absolute` and at least `relative`
/// times the largest magnitude left in its column.
pub const Pivoting = struct {
    relative: f64,
    absolute: f64,

    /// The thresholds `accuracy` holds.
    pub fn of(accuracy: core.Accuracy) Pivoting {
        assert(accuracy.pivrel > 0);
        assert(accuracy.pivrel < 1);
        return .{ .relative = accuracy.pivrel, .absolute = accuracy.pivtol };
    }
};

/// One lane's own factor: its structure, its values with one lane per
/// entry, and its estimates. Every array is the factor's.
pub const Factor = struct {
    symbolic: Symbolic,
    lower: []f64,
    upper: []f64,
    diagonal: []f64,
    /// Scratch of the lane's replay and solve: the work plane, then a copy of its right-hand side.
    work: []f64,
    /// Scratch of the lane's replay: its slot values, gathered from the batch's plane.
    values: []f64,
    /// The largest over the smallest pivot magnitude.
    condition: f64,
    /// The largest magnitude in U over the largest in A.
    growth: f64,

    /// Frees every array with the `gpa` that `factor` allocated them from.
    pub fn deinit(fresh: *Factor, gpa: Allocator) void {
        fresh.symbolic.deinit(gpa);
        gpa.free(fresh.lower);
        gpa.free(fresh.upper);
        gpa.free(fresh.diagonal);
        gpa.free(fresh.work);
        gpa.free(fresh.values);
        fresh.* = undefined;
    }

    /// Frees the values and scratch and returns the structure, which the
    /// caller then owns and must `deinit` with `gpa`.
    pub fn intoSymbolic(fresh: *Factor, gpa: Allocator) Symbolic {
        const structure = fresh.symbolic;
        gpa.free(fresh.lower);
        gpa.free(fresh.upper);
        gpa.free(fresh.diagonal);
        gpa.free(fresh.work);
        gpa.free(fresh.values);
        fresh.* = undefined;
        return structure;
    }
};

/// Why no factor came out.
pub const Error = Allocator.Error || error{
    /// A column had no candidate above `absolute`, or an entry of L or U
    /// was not finite.
    Singular,
};

/// A row no step has pivoted yet.
const none: u32 = std.math.maxInt(u32);

/// Factors lane `lane` of `values` (`values[slot * lane_count + lane]`,
/// the slots of `ordered`'s pattern) with threshold partial pivoting, in
/// the column order of `ordered`, preferring the rows its pivot sequence
/// gives. Where every pivot is that row, the structure equals `ordered`'s.
/// Allocates the result and its scratch from `gpa`; the caller owns the
/// result and must `deinit` it with `gpa`. Errors: `OutOfMemory`,
/// `Singular`, with nothing left allocated.
/// Asserts that `values` holds every slot of `ordered` and that `lane < lane_count`.
pub fn factor(gpa: Allocator, ordered: *const Symbolic, values: []const f64, lane: u32, lane_count: u32, pivoting: Pivoting) Error!Factor {
    const n = ordered.n;
    const column_starts = ordered.column_starts;
    assert(lane < lane_count);
    assert(values.len == ordered.step_of_slot.len * lane_count);

    // The row each column wants and its inverse; the pattern's rows, from each slot's step.
    const scratch = try gpa.alloc(u32, 3 * @as(usize, n) + ordered.step_of_slot.len);
    defer gpa.free(scratch);
    const row_wanted_by = scratch[0..n];
    const column_wanting = scratch[n .. 2 * n];
    const row_of_step = scratch[2 * n .. 3 * n];
    const rows = scratch[3 * n ..];
    for (ordered.step_of_row, 0..) |step, row| {
        row_wanted_by[ordered.column_of_step[step]] = @intCast(row);
        column_wanting[row] = ordered.column_of_step[step];
        row_of_step[step] = @intCast(row);
    }
    for (rows, ordered.step_of_slot) |*row, step| row.* = row_of_step[step];
    const column_of_step = try gpa.dupe(u32, ordered.column_of_step);
    errdefer gpa.free(column_of_step);
    const step_of_row = try gpa.alloc(u32, n);
    errdefer gpa.free(step_of_row);
    @memset(step_of_row, none);
    const diagonal = try gpa.alloc(f64, n);
    errdefer gpa.free(diagonal);
    const work = try gpa.alloc(f64, 2 * @as(usize, n));
    errdefer gpa.free(work);
    @memset(work, 0);
    const own_values = try gpa.alloc(f64, ordered.step_of_slot.len);
    errdefer gpa.free(own_values);
    var lower: std.ArrayList(f64) = .empty;
    defer lower.deinit(gpa);
    var upper: std.ArrayList(f64) = .empty;
    defer upper.deinit(gpa);
    var walk: symbolic_step.Walk = try .init(gpa, n);
    defer walk.deinit(gpa);

    var largest_input: f64 = 0;
    var largest_factor: f64 = 0;
    var largest_pivot: f64 = 0;
    var smallest_pivot: f64 = std.math.inf(f64);
    // The bits of `x - x`: zero for a finite `x`, a NaN's otherwise.
    var not_finite: u64 = 0;
    for (0..n) |step_index| {
        const step: u32 = @intCast(step_index);
        walk.begin(step);
        const column = column_of_step[step];
        const reached = walk.reach(rows[column_starts[column]..column_starts[column + 1]], step_of_row, step);
        try walk.reserve(gpa, reached.len);
        try lower.ensureUnusedCapacity(gpa, reached.len);
        try upper.ensureUnusedCapacity(gpa, reached.len);

        for (column_starts[column]..column_starts[column + 1]) |slot| {
            const value = values[laneIndex(slot, lane, lane_count)];
            largest_input = @max(largest_input, @abs(value));
            work[rows[slot]] = value;
        }
        // The triangular solve, in reverse finish order: each U entry final
        // before the L column it names is subtracted.
        var at = reached.len;
        while (at > 0) {
            at -= 1;
            const row = reached[at];
            const earlier = step_of_row[row];
            if (earlier >= step) continue;
            const x = work[row];
            walk.upper_steps.appendAssumeCapacity(earlier);
            upper.appendAssumeCapacity(x);
            largest_factor = @max(largest_factor, @abs(x));
            const lower_rows = walk.lower_rows.items[walk.lower_starts[earlier]..walk.lower_starts[earlier + 1]];
            for (lower_rows, lower.items[walk.lower_starts[earlier]..walk.lower_starts[earlier + 1]]) |below, l| work[below] -= l * x;
        }

        // The largest candidate, the first in finish order on a tie; NaN is never larger.
        var largest: f64 = 0;
        var chosen: u32 = none;
        for (reached) |row| {
            if (step_of_row[row] != none) continue;
            if (@abs(work[row]) > largest) {
                largest = @abs(work[row]);
                chosen = row;
            }
        }
        if (chosen == none or !(largest > pivoting.absolute) or !std.math.isFinite(largest)) return error.Singular;
        const want = row_wanted_by[column];
        const kept = @abs(work[want]);
        if (step_of_row[want] == none and kept > pivoting.absolute and kept >= pivoting.relative * largest) chosen = want;
        if (chosen != want) {
            // The column that wanted the chosen row inherits the row given up,
            // so one off-diagonal pivot does not cascade through the columns
            // whose rows it takes.
            const heir = column_wanting[chosen];
            row_wanted_by[heir] = want;
            column_wanting[want] = heir;
        }
        const pivot = work[chosen];
        diagonal[step] = pivot;
        step_of_row[chosen] = step;
        largest_factor = @max(largest_factor, @abs(pivot));
        largest_pivot = @max(largest_pivot, @abs(pivot));
        smallest_pivot = @min(smallest_pivot, @abs(pivot));
        // L: the candidates left, in finish order; every reached row's work is cleared.
        for (reached) |row| {
            const v = work[row];
            not_finite |= @as(u64, @bitCast(v - v));
            if (step_of_row[row] == none) {
                const l = v / pivot;
                not_finite |= @as(u64, @bitCast(l - l));
                walk.lower_rows.appendAssumeCapacity(row);
                lower.appendAssumeCapacity(l);
            }
            work[row] = 0;
        }
    }
    if (not_finite != 0) return error.Singular;

    const lower_values = try lower.toOwnedSlice(gpa);
    errdefer gpa.free(lower_values);
    const upper_values = try upper.toOwnedSlice(gpa);
    errdefer gpa.free(upper_values);
    // Last: `finish` takes the step tables, so nothing may fail after it.
    const structure = try walk.finish(gpa, column_starts, rows, column_of_step, step_of_row);
    assert(lower_values.len == structure.lower_steps.len);
    assert(upper_values.len == structure.upper_steps.len);
    return .{
        .symbolic = structure,
        .lower = lower_values,
        .upper = upper_values,
        .diagonal = diagonal,
        .work = work,
        .values = own_values,
        .condition = largest_pivot / smallest_pivot,
        .growth = largest_factor / largest_input,
    };
}

// ---- tests ----

const testing = std.testing;

/// Factors the 2 by 2 matrix [a c; b d] (every entry in the pattern) in natural order.
fn factorTwoByTwo(gpa: Allocator, a: f64, b: f64, c: f64, d: f64) Error!Factor {
    var rows: [4]core.UnknownId = .{ .from(0), .from(1), .from(0), .from(1) };
    var columns: [4]core.UnknownId = .{ .from(0), .from(0), .from(1), .from(1) };
    var assembled = try core.pattern.build(gpa, 2, &rows, &columns);
    defer assembled.deinit(gpa);
    var ordered = Symbolic.init(gpa, assembled.pattern, .natural) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => unreachable,
    };
    defer ordered.deinit(gpa);
    const values = [_]f64{ a, b, c, d };
    return factor(gpa, &ordered, &values, 0, 1, .of(.{}));
}

test "the preferred row is kept down to pivrel times the column, and below it the largest row pivots" {
    // Oracle: the rule of ngspice's pivrel, worked by hand at its boundary. Column 0 of
    // [p 1; 1 1] prefers row 0: at p = 1e-3 = pivrel * 1 it is kept, at p = 0.999e-3 the
    // larger row 1 pivots and column 1 inherits row 0.
    const gpa = testing.allocator;
    var kept = try factorTwoByTwo(gpa, 1e-3, 1, 1, 1);
    defer kept.deinit(gpa);
    try testing.expectEqualSlices(u32, &.{ 0, 1 }, kept.symbolic.step_of_row);
    try testing.expectEqual(@as(f64, 1e-3), kept.diagonal[0]);
    var swapped = try factorTwoByTwo(gpa, 0.999e-3, 1, 1, 1);
    defer swapped.deinit(gpa);
    try testing.expectEqualSlices(u32, &.{ 1, 0 }, swapped.symbolic.step_of_row);
    try testing.expectEqual(@as(f64, 1), swapped.diagonal[0]);
}

test "a column with no candidate above pivtol, or a NaN, gives no factor" {
    // Oracle: worked by hand. [1 1; 1 1] leaves 1 - 1 * 1 = 0 for step 1, which is not
    // above pivtol; a NaN never compares larger, so a column of NaN has no candidate; a NaN
    // off the pivot reaches L, which the not-finite flag refuses.
    const gpa = testing.allocator;
    try testing.expectError(error.Singular, factorTwoByTwo(gpa, 1, 1, 1, 1));
    const nan = std.math.nan(f64);
    try testing.expectError(error.Singular, factorTwoByTwo(gpa, nan, nan, 1, 1));
    try testing.expectError(error.Singular, factorTwoByTwo(gpa, 1, nan, 1, 1));
}
