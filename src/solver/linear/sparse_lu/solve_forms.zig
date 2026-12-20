//! The solve forms of a factor: how its L and U are applied to right-hand
//! sides. Replay (`replay.zig`) substitutes column by column, the exact
//! reference. The two other forms reorder the sums, so they are rounding
//! class:
//! - inverted blocks: the steps cut into pivot blocks of consecutive
//!   steps (the fundamental supernodes, amalgamated while the merged
//!   block stays dense enough and at most `block_width_cap` wide, and wider
//!   supernodes cut at the cap), each block's two diagonal triangles
//!   inverted and stored dense. A solve takes the blocks level by level;
//!   a block first gathers its rows' updates from earlier blocks by rows
//!   (a pull, so each sum has one order whatever runs beside it), then
//!   multiplies by its inverse. The depth of a solve is its levels, not
//!   its steps.
//! - inverse products: the partitioned inverse. L is the product of
//!   factors of consecutive columns, each as long as its inverse has no
//!   entry L lacks, and likewise U; the inverse of each is stored on L's
//!   or U's own pattern, and a solve is one sparse product per factor.
//!   The depth of a solve is its factors.
//! Every body is generic over the lane family and the element, so the
//! width-1 instantiation is the oracle of every wider one, and each takes
//! the factor's ownership: one factor per lane (`entry * lane_count +
//! lane`, as the batch stores it) or one factor that every lane shares,
//! each lane a right-hand side, so that one loaded factor value feeds every
//! lane.
//! Cites: build brief 4.6 (solve form, ownership); research F1 and X1 (the
//! pivot blocks inverted, levels counted by supernode), G1 (the width cap
//! on amalgamated blocks); Alvarado and Schreiber, "Optimal parallel
//! solution of sparse triangular systems", SIAM J. Sci. Comput. 14(2),
//! 1993 (L1: the no-fill partition, the greedy rule), Alvarado, Pothen and
//! Schreiber, "Highly parallel sparse triangular solution", 1993.
//!
//! Contents:
//! - `pub const Form = enum(u8)`: replay, inverted blocks, inverse products.
//!     - `pub fn exact(form: Form) bool`
//! - `pub const Ownership = enum(u8)`: a factor per lane, or one all lanes share.
//! - `pub const Schedule`, `pub const Counts`, `pub const block_width_cap`: the forms' symbolic part (`schedule.zig`).
//! - `pub fn invertBlocks(comptime F: type, schedule: *const Schedule, tables: anytype, planes: anytype, blocks: anytype, lane_count: usize, first: usize) void`
//! - `pub fn solveBlocks(comptime F: type, comptime ownership: Ownership, schedule: *const Schedule, tables: anytype, planes: anytype, blocks: anytype, rhs: anytype, lane_count: usize, first: usize) void`
//! - `pub fn invertProducts(comptime F: type, schedule: *const Schedule, tables: anytype, planes: anytype, products: anytype, lane_count: usize, first: usize) void`
//! - `pub fn solveProducts(comptime F: type, comptime ownership: Ownership, schedule: *const Schedule, tables: anytype, planes: anytype, products: anytype, rhs: anytype, lane_count: usize, first: usize) void`
//! - `pub fn solveReplay(comptime F: type, comptime ownership: Ownership, tables: anytype, planes: anytype, rhs: anytype, lane_count: usize, first: usize) void`

const std = @import("std");
const assert = std.debug.assert;
const element = @import("element.zig");
const schedule_file = @import("schedule.zig");
const laneIndex = @import("core").lanes.laneIndex;
const triangleRow = schedule_file.triangleRow;
const upperRow = schedule_file.upperRow;
const firstAtLeast = schedule_file.firstAtLeast;

/// How a factor is applied to right-hand sides.
pub const Form = enum(u8) {
    /// Column substitution, the reference.
    replay,
    /// A level schedule over inverted pivot blocks.
    inverted_blocks,
    /// The partitioned inverse: one sparse product per factor.
    inverse_products,

    /// Whether the form's sums are replay's, in replay's order.
    pub fn exact(form: Form) bool {
        return form == .replay;
    }
};

/// Whose factor a solve reads.
pub const Ownership = enum(u8) {
    /// Lane `l` reads entry `e` at `e * lane_count + l`: the batch's own layout.
    per_lane,
    /// Every lane reads entry `e` at `e`: one factor, one right-hand side per lane.
    shared,
};

/// The symbolic part of the two rounding-class forms, once per structure.
pub const Schedule = schedule_file.Schedule;
/// What a schedule's solves cost in depth and in stored entries.
pub const Counts = schedule_file.Counts;
/// The widest pivot block, in steps.
pub const block_width_cap = schedule_file.block_width_cap;

/// Inverts the two diagonal triangles of every pivot block of lanes
/// `first .. first + F.width` of a batch's factor (`planes`, as `replay`
/// wrote it on `tables`) into `blocks.lower` and `blocks.upper`, each
/// `schedule.counts`' entries at the batch's lane count. A lane whose
/// factor failed gets garbage. Asserts that the group lies inside the batch.
pub fn invertBlocks(comptime F: type, schedule: *const Schedule, tables: anytype, planes: anytype, blocks: anytype, lane_count: usize, first: usize) void {
    assert(first + F.width <= lane_count);
    const E = element.Of(F, @TypeOf(planes.work));
    for (0..schedule.counts.blocks) |block| {
        const begin = schedule.block_starts[block];
        const end = schedule.block_starts[block + 1];
        const width = end - begin;
        // L's strict lower triangle by rows, row `i` at `i (i - 1) / 2`.
        const lower_base = schedule.lower_block_starts[block];
        for (lower_base..schedule.lower_block_starts[block + 1]) |at| E.store(blocks.lower, laneIndex(at, first, lane_count), E.zero());
        for (begin..end) |step| {
            const column = tables.lower_steps[tables.lower_starts[step]..tables.lower_starts[step + 1]];
            for (column[0..firstAtLeast(column, end)], tables.lower_starts[step]..) |row, entry| {
                const at = lower_base + triangleRow(row - begin) + (step - begin);
                E.store(blocks.lower, laneIndex(at, first, lane_count), E.load(planes.lower, laneIndex(entry, first, lane_count)));
            }
        }
        // In place, row by row: inverse(i, j) = -(L(i, j) + sum over j < m < i of L(i, m) inverse(m, j)).
        for (1..width) |i| for (0..i) |j| {
            var sum = load(E, blocks.lower, lower_base + triangleRow(i) + j, first, lane_count);
            for (j + 1..i) |m| sum = E.add(sum, E.mul(load(E, blocks.lower, lower_base + triangleRow(i) + m, first, lane_count), load(E, blocks.lower, lower_base + triangleRow(m) + j, first, lane_count)));
            E.store(blocks.lower, laneIndex(lower_base + triangleRow(i) + j, first, lane_count), E.sub(E.zero(), sum));
        };
        // U's upper triangle with its diagonal by rows, row `i` at `upperRow(i, width)`.
        const upper_base = schedule.upper_block_starts[block];
        for (upper_base..schedule.upper_block_starts[block + 1]) |at| E.store(blocks.upper, laneIndex(at, first, lane_count), E.zero());
        for (begin..end) |step| {
            const k = step - begin;
            E.store(blocks.upper, laneIndex(upper_base + upperRow(k, width), first, lane_count), E.load(planes.diagonal, laneIndex(step, first, lane_count)));
            const column = tables.upper_steps[tables.upper_starts[step]..tables.upper_starts[step + 1]];
            const inside = firstAtLeast(column, begin);
            for (column[inside..], tables.upper_starts[step] + inside..) |row, entry| {
                const at = upper_base + upperRow(row - begin, width) + (k - (row - begin));
                E.store(blocks.upper, laneIndex(at, first, lane_count), E.load(planes.upper, laneIndex(entry, first, lane_count)));
            }
        }
        // In place, rows from the last: inverse(i, j) = -(sum over i < m <= j of U(i, m) inverse(m, j)) / U(i, i).
        var i = width;
        while (i > 0) {
            i -= 1;
            const row = upper_base + upperRow(i, width);
            const pivot = load(E, blocks.upper, row, first, lane_count);
            var j = width;
            while (j > i + 1) {
                j -= 1;
                var sum = E.zero();
                for (i + 1..j + 1) |m| sum = E.add(sum, E.mul(load(E, blocks.upper, row + (m - i), first, lane_count), load(E, blocks.upper, upper_base + upperRow(m, width) + (j - m), first, lane_count)));
                E.store(blocks.upper, laneIndex(row + (j - i), first, lane_count), E.div(E.sub(E.zero(), sum), pivot));
            }
            E.store(blocks.upper, laneIndex(row, first, lane_count), E.div(E.one(), pivot));
        }
    }
}

/// Solves `A x = rhs` in place for lanes `first .. first + F.width` by
/// inverted blocks: the rows to their steps; for each block in forward
/// level order, its rows' updates from earlier blocks gathered by rows,
/// then L's inverted triangle; the same backward with U; the steps back to
/// their columns. `blocks` is `invertBlocks`'; with `.shared` ownership the
/// factor and the blocks hold one lane and each lane of `rhs` and of
/// `planes.work` is a right-hand side. Asserts that the group lies inside `rhs`.
pub fn solveBlocks(comptime F: type, comptime ownership: Ownership, schedule: *const Schedule, tables: anytype, planes: anytype, blocks: anytype, rhs: anytype, lane_count: usize, first: usize) void {
    assert(first + F.width <= lane_count);
    const E = element.Of(F, @TypeOf(planes.work));
    comptime assert(element.kindOf(@TypeOf(rhs)) == E.kind);
    const work = planes.work;
    const n = schedule.n;
    for (0..n) |row| E.store(work, laneIndex(@as(usize, tables.step_of_row[row]), first, lane_count), E.load(rhs, laneIndex(row, first, lane_count)));
    for (schedule.forward_blocks) |block| {
        const begin = schedule.block_starts[block];
        const end = schedule.block_starts[block + 1];
        for (begin..end) |step| {
            var sum = E.load(work, laneIndex(step, first, lane_count));
            for (schedule.lower_row_starts[step]..schedule.lower_row_starts[step + 1]) |at| {
                const factor = factorAt(E, ownership, planes.lower, schedule.lower_row_entries[at], first, lane_count);
                sum = E.sub(sum, E.mul(factor, E.load(work, laneIndex(@as(usize, schedule.lower_row_steps[at]), first, lane_count))));
            }
            E.store(work, laneIndex(step, first, lane_count), sum);
        }
        // y(i) = s(i) + sum over j < i of inverse(i, j) s(j), from the last row so each s(j) is still there.
        const base = schedule.lower_block_starts[block];
        var i = end - begin;
        while (i > 1) {
            i -= 1;
            var sum = E.load(work, laneIndex(begin + i, first, lane_count));
            for (0..i) |j| sum = E.add(sum, E.mul(factorAt(E, ownership, blocks.lower, base + triangleRow(i) + j, first, lane_count), E.load(work, laneIndex(begin + j, first, lane_count))));
            E.store(work, laneIndex(begin + i, first, lane_count), sum);
        }
    }
    for (schedule.backward_blocks) |block| {
        const begin = schedule.block_starts[block];
        const end = schedule.block_starts[block + 1];
        const width = end - begin;
        for (begin..end) |step| {
            var sum = E.load(work, laneIndex(step, first, lane_count));
            for (schedule.upper_row_starts[step]..schedule.upper_row_starts[step + 1]) |at| {
                const factor = factorAt(E, ownership, planes.upper, schedule.upper_row_entries[at], first, lane_count);
                sum = E.sub(sum, E.mul(factor, E.load(work, laneIndex(@as(usize, schedule.upper_row_steps[at]), first, lane_count))));
            }
            E.store(work, laneIndex(step, first, lane_count), sum);
        }
        // x(i) = sum over j >= i of inverse(i, j) s(j), from the first row so each s(j) is still there.
        const base = schedule.upper_block_starts[block];
        for (0..width) |i| {
            const row = base + upperRow(i, width);
            var sum = E.mul(factorAt(E, ownership, blocks.upper, row, first, lane_count), E.load(work, laneIndex(begin + i, first, lane_count)));
            for (i + 1..width) |j| sum = E.add(sum, E.mul(factorAt(E, ownership, blocks.upper, row + (j - i), first, lane_count), E.load(work, laneIndex(begin + j, first, lane_count))));
            E.store(work, laneIndex(begin + i, first, lane_count), sum);
        }
    }
    for (0..n) |at| E.store(rhs, laneIndex(@as(usize, tables.column_of_step[at]), first, lane_count), E.load(work, laneIndex(at, first, lane_count)));
}

/// Writes the partitioned inverses of lanes `first .. first + F.width` of
/// a batch's factor into `products.lower` and `products.upper` (on L's and
/// U's own patterns) and `products.diagonal` (U's inverse diagonal): each
/// column of a factor's inverse is a substitution confined to the factor's
/// columns, whose reach is the column's own pattern because the partition
/// adds no entry. Uses `planes.work` as scratch and leaves it zero. A lane
/// whose factor failed gets garbage. Asserts that the group lies inside the batch.
pub fn invertProducts(comptime F: type, schedule: *const Schedule, tables: anytype, planes: anytype, products: anytype, lane_count: usize, first: usize) void {
    assert(first + F.width <= lane_count);
    const E = element.Of(F, @TypeOf(planes.work));
    const work = planes.work;
    for (0..schedule.counts.lower_factors) |factor| {
        const end = schedule.lower_factor_starts[factor + 1];
        for (schedule.lower_factor_starts[factor]..end) |step| {
            const start = tables.lower_starts[step];
            const column = tables.lower_steps[start..tables.lower_starts[step + 1]];
            for (column, start..) |row, entry| E.store(work, laneIndex(@as(usize, row), first, lane_count), E.sub(E.zero(), E.load(planes.lower, laneIndex(entry, first, lane_count))));
            for (column[0..firstAtLeast(column, end)]) |later| {
                const g = E.load(work, laneIndex(@as(usize, later), first, lane_count));
                for (tables.lower_starts[later]..tables.lower_starts[later + 1]) |entry| {
                    const at = laneIndex(@as(usize, tables.lower_steps[entry]), first, lane_count);
                    E.store(work, at, E.sub(E.load(work, at), E.mul(E.load(planes.lower, laneIndex(entry, first, lane_count)), g)));
                }
            }
            for (column, start..) |row, entry| {
                const at = laneIndex(@as(usize, row), first, lane_count);
                E.store(products.lower, laneIndex(entry, first, lane_count), E.load(work, at));
                E.store(work, at, E.zero());
            }
        }
    }
    for (0..schedule.counts.upper_factors) |factor| {
        const begin = schedule.upper_factor_starts[factor];
        for (begin..schedule.upper_factor_starts[factor + 1]) |step| {
            const reciprocal = E.div(E.one(), E.load(planes.diagonal, laneIndex(step, first, lane_count)));
            E.store(products.diagonal, laneIndex(step, first, lane_count), reciprocal);
            const start = tables.upper_starts[step];
            const column = tables.upper_steps[start..tables.upper_starts[step + 1]];
            for (column, start..) |row, entry| E.store(work, laneIndex(@as(usize, row), first, lane_count), E.sub(E.zero(), E.mul(E.load(planes.upper, laneIndex(entry, first, lane_count)), reciprocal)));
            const inside = firstAtLeast(column, begin);
            var at_entry = column.len;
            while (at_entry > inside) {
                at_entry -= 1;
                const earlier: usize = column[at_entry];
                const g = E.div(E.load(work, laneIndex(earlier, first, lane_count)), E.load(planes.diagonal, laneIndex(earlier, first, lane_count)));
                E.store(work, laneIndex(earlier, first, lane_count), g);
                for (tables.upper_starts[earlier]..tables.upper_starts[earlier + 1]) |entry| {
                    const at = laneIndex(@as(usize, tables.upper_steps[entry]), first, lane_count);
                    E.store(work, at, E.sub(E.load(work, at), E.mul(E.load(planes.upper, laneIndex(entry, first, lane_count)), g)));
                }
            }
            for (column, start..) |row, entry| {
                const at = laneIndex(@as(usize, row), first, lane_count);
                E.store(products.upper, laneIndex(entry, first, lane_count), E.load(work, at));
                E.store(work, at, E.zero());
            }
        }
    }
}

/// Solves `A x = rhs` in place for lanes `first .. first + F.width` by
/// inverse products: the rows to their steps, each factor of L's inverse
/// then each of U's applied as one product (its columns in the order that
/// reads every value before the factor changes it), the steps back to
/// their columns. `products` is `invertProducts'`; ownership as in
/// `solveBlocks`. Asserts that the group lies inside `rhs`.
pub fn solveProducts(comptime F: type, comptime ownership: Ownership, schedule: *const Schedule, tables: anytype, planes: anytype, products: anytype, rhs: anytype, lane_count: usize, first: usize) void {
    assert(first + F.width <= lane_count);
    const E = element.Of(F, @TypeOf(planes.work));
    comptime assert(element.kindOf(@TypeOf(rhs)) == E.kind);
    const work = planes.work;
    const n = schedule.n;
    for (0..n) |row| E.store(work, laneIndex(@as(usize, tables.step_of_row[row]), first, lane_count), E.load(rhs, laneIndex(row, first, lane_count)));
    for (0..schedule.counts.lower_factors) |factor| {
        const begin = schedule.lower_factor_starts[factor];
        var step: usize = schedule.lower_factor_starts[factor + 1];
        while (step > begin) {
            step -= 1;
            const x = E.load(work, laneIndex(step, first, lane_count));
            for (tables.lower_starts[step]..tables.lower_starts[step + 1]) |entry| {
                const at = laneIndex(@as(usize, tables.lower_steps[entry]), first, lane_count);
                E.store(work, at, E.add(E.load(work, at), E.mul(factorAt(E, ownership, products.lower, entry, first, lane_count), x)));
            }
        }
    }
    var factor: usize = schedule.counts.upper_factors;
    while (factor > 0) {
        factor -= 1;
        for (schedule.upper_factor_starts[factor]..schedule.upper_factor_starts[factor + 1]) |step| {
            const x = E.load(work, laneIndex(step, first, lane_count));
            E.store(work, laneIndex(step, first, lane_count), E.mul(factorAt(E, ownership, products.diagonal, step, first, lane_count), x));
            for (tables.upper_starts[step]..tables.upper_starts[step + 1]) |entry| {
                const at = laneIndex(@as(usize, tables.upper_steps[entry]), first, lane_count);
                E.store(work, at, E.add(E.load(work, at), E.mul(factorAt(E, ownership, products.upper, entry, first, lane_count), x)));
            }
        }
    }
    for (0..n) |at| E.store(rhs, laneIndex(@as(usize, tables.column_of_step[at]), first, lane_count), E.load(work, laneIndex(at, first, lane_count)));
}

/// `replay.solveLanes` with the factor's ownership a parameter: at
/// `.per_lane` the same sums in the same order, so the same bits; at
/// `.shared` every lane solves its own right-hand side with one factor.
/// Asserts that the group lies inside `rhs`.
pub fn solveReplay(comptime F: type, comptime ownership: Ownership, tables: anytype, planes: anytype, rhs: anytype, lane_count: usize, first: usize) void {
    assert(first + F.width <= lane_count);
    const E = element.Of(F, @TypeOf(planes.work));
    comptime assert(element.kindOf(@TypeOf(rhs)) == E.kind);
    const work = planes.work;
    const n = tables.n;
    for (0..n) |row| E.store(work, laneIndex(@as(usize, tables.step_of_row[row]), first, lane_count), E.load(rhs, laneIndex(row, first, lane_count)));
    for (0..n) |step| {
        const y = E.load(work, laneIndex(step, first, lane_count));
        for (tables.lower_starts[step]..tables.lower_starts[step + 1]) |entry| {
            const at = laneIndex(@as(usize, tables.lower_steps[entry]), first, lane_count);
            E.store(work, at, E.sub(E.load(work, at), E.mul(factorAt(E, ownership, planes.lower, entry, first, lane_count), y)));
        }
    }
    var step: usize = n;
    while (step > 0) {
        step -= 1;
        const z = E.div(E.load(work, laneIndex(step, first, lane_count)), factorAt(E, ownership, planes.diagonal, step, first, lane_count));
        E.store(work, laneIndex(step, first, lane_count), z);
        for (tables.upper_starts[step]..tables.upper_starts[step + 1]) |entry| {
            const at = laneIndex(@as(usize, tables.upper_steps[entry]), first, lane_count);
            E.store(work, at, E.sub(E.load(work, at), E.mul(factorAt(E, ownership, planes.upper, entry, first, lane_count), z)));
        }
    }
    for (0..n) |at| E.store(rhs, laneIndex(@as(usize, tables.column_of_step[at]), first, lane_count), E.load(work, laneIndex(at, first, lane_count)));
}

// ---- private ----

/// One factor value: the lanes' own, or the shared one in every lane.
inline fn factorAt(comptime E: type, comptime ownership: Ownership, plane: anytype, entry: usize, first: usize, lane_count: usize) E.V {
    return switch (ownership) {
        .per_lane => E.load(plane, laneIndex(entry, first, lane_count)),
        .shared => E.broadcast(plane, entry),
    };
}

inline fn load(comptime E: type, plane: anytype, entry: usize, first: usize, lane_count: usize) E.V {
    return E.load(plane, laneIndex(entry, first, lane_count));
}

// ---- tests ----

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Symbolic = @import("symbolic.zig").Symbolic;
const core = @import("core");
const Lanes = core.lanes.Lanes;
const replay = @import("replay.zig");
const Ordering = @import("symbolic.zig").Ordering;

/// A random pattern with a full diagonal, or a five-point grid, as an assembly.
fn patternOf(gpa: Allocator, random: std.Random, n: u32, grid_side: ?u32) !core.pattern.Assembly {
    var rows: std.ArrayList(core.UnknownId) = .empty;
    defer rows.deinit(gpa);
    var columns: std.ArrayList(core.UnknownId) = .empty;
    defer columns.deinit(gpa);
    for (0..n) |column| for (0..n) |row| {
        const present = if (grid_side) |side| blk: {
            const distance = if (row > column) row - column else column - row;
            break :blk distance == 0 or distance == side or (distance == 1 and row / side == column / side);
        } else row == column or random.float(f64) < 4.0 / @as(f64, @floatFromInt(n));
        if (!present) continue;
        try rows.append(gpa, .from(row));
        try columns.append(gpa, .from(column));
    };
    return core.pattern.build(gpa, n, rows.items, columns.items);
}

/// Values for every lane whose diagonal is at least twice its column's
/// other magnitudes, so the order's own pivots hold.
fn valuesOf(comptime kind: element.Kind, gpa: Allocator, random: std.Random, pattern: core.pattern.Pattern, lane_count: usize) !element.Plane(kind) {
    const E = element.Of(Lanes(f64, 1), element.Plane(kind));
    const values = try element.allocate(gpa, kind, @as(usize, pattern.slotCount()) * lane_count);
    for (0..pattern.column_starts.len - 1) |column| {
        const count: f64 = @floatFromInt(pattern.column_starts[column + 1] - pattern.column_starts[column]);
        for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| for (0..lane_count) |lane| {
            const diagonal = pattern.row_of[slot].index() == column;
            const re = if (diagonal) 4 * count + random.float(f64) else random.float(f64) * 2 - 1;
            const v: E.V = switch (kind) {
                .real => re,
                .complex => .{ .re = re, .im = if (diagonal) random.float(f64) else random.float(f64) * 2 - 1 },
            };
            E.store(values, slot * lane_count + lane, v);
        };
    }
    return values;
}

fn lengthOf(plane: anytype) usize {
    return switch (comptime element.kindOf(@TypeOf(plane))) {
        .real => plane.len,
        .complex => plane.re.len,
    };
}

/// Every lane of `actual` within `bound` of `reference` relative to the
/// reference's largest magnitude, both parts of a complex plane.
fn expectNear(comptime kind: element.Kind, reference: element.Plane(kind), actual: element.Plane(kind), lane_count: usize, bound: f64) !void {
    const parts = switch (kind) {
        .real => .{ .{ reference, actual } },
        .complex => .{ .{ reference.re, actual.re }, .{ reference.im, actual.im } },
    };
    inline for (parts) |pair| for (0..lane_count) |lane| {
        var largest: f64 = 0;
        var worst: f64 = 0;
        var at = lane;
        while (at < pair[0].len) : (at += lane_count) {
            largest = @max(largest, @abs(pair[0][at]));
            worst = @max(worst, @abs(pair[0][at] - pair[1][at]));
        }
        try testing.expect(worst <= bound * largest);
    };
}

fn expectSameBits(comptime kind: element.Kind, expected: element.Plane(kind), actual: element.Plane(kind)) !void {
    switch (kind) {
        .real => try testing.expectEqualSlices(u64, @ptrCast(expected), @ptrCast(actual)),
        .complex => {
            try testing.expectEqualSlices(u64, @ptrCast(expected.re), @ptrCast(actual.re));
            try testing.expectEqualSlices(u64, @ptrCast(expected.im), @ptrCast(actual.im));
        },
    }
}

/// The rounding bound the two rounding-class forms keep against replay on
/// a matrix whose diagonal is at least twice its column's other entries:
/// far above n epsilon for these sizes, far below any real disagreement.
const rounding_bound = 0x1p-30;

/// Factors `values` for four lanes, solves one right-hand side per lane
/// by replay, by inverted blocks and by inverse products at widths 1 and
/// 4, and checks each form against replay within `rounding_bound`, each
/// width-4 solve against its width-1 solves bitwise, and the shared-factor
/// solves of lane 0's factor against the factor copied into every lane.
fn checkForms(comptime kind: element.Kind, gpa: Allocator, random: std.Random, symbolic: *const Symbolic, values: element.Plane(kind)) !void {
    const lanes = 4;
    const n: usize = symbolic.n;
    const E = element.Of(Lanes(f64, 1), element.Plane(kind));
    var schedule: Schedule = try .init(gpa, symbolic);
    defer schedule.deinit(gpa);
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const planes = .{
        .lower = try element.allocate(arena, kind, symbolic.lower_steps.len * lanes),
        .upper = try element.allocate(arena, kind, symbolic.upper_steps.len * lanes),
        .diagonal = try element.allocate(arena, kind, n * lanes),
        .work = try element.allocate(arena, kind, n * lanes),
    };
    var estimates: [2 * lanes]f64 = undefined;
    const failed = replay.refactorLanes(Lanes(f64, lanes), symbolic, values, planes, estimates[0..lanes], estimates[lanes..], n, lanes, 0, 1e-3, 0);
    try testing.expect(!Lanes(f64, lanes).any(failed));
    const rhs = try element.allocate(arena, kind, n * lanes);
    for (0..n * lanes) |at| E.store(rhs, at, switch (kind) {
        .real => random.float(f64) * 2 - 1,
        .complex => .{ .re = random.float(f64) * 2 - 1, .im = random.float(f64) * 2 - 1 },
    });
    const reference = try element.allocate(arena, kind, n * lanes);
    for (0..n * lanes) |at| E.store(reference, at, E.load(rhs, at));
    replay.solveLanes(Lanes(f64, lanes), symbolic, planes, reference, n, lanes, 0);

    const blocks = .{
        .lower = try element.allocate(arena, kind, schedule.lower_block_starts[schedule.counts.blocks] * lanes),
        .upper = try element.allocate(arena, kind, schedule.upper_block_starts[schedule.counts.blocks] * lanes),
    };
    const products = .{
        .lower = try element.allocate(arena, kind, symbolic.lower_steps.len * lanes),
        .upper = try element.allocate(arena, kind, symbolic.upper_steps.len * lanes),
        .diagonal = try element.allocate(arena, kind, n * lanes),
    };
    var by_width: [2][2]element.Plane(kind) = undefined;
    inline for (.{ lanes, 1 }, 0..) |width, index| {
        const F = Lanes(f64, width);
        var first: usize = 0;
        while (first < lanes) : (first += width) {
            invertBlocks(F, &schedule, symbolic, planes, blocks, lanes, first);
            invertProducts(F, &schedule, symbolic, planes, products, lanes, first);
        }
        for (&by_width[index], 0..) |*solved, form| {
            solved.* = try element.allocate(arena, kind, n * lanes);
            for (0..n * lanes) |at| E.store(solved.*, at, E.load(rhs, at));
            first = 0;
            while (first < lanes) : (first += width) {
                switch (form) {
                    0 => solveBlocks(F, .per_lane, &schedule, symbolic, planes, blocks, solved.*, lanes, first),
                    else => solveProducts(F, .per_lane, &schedule, symbolic, planes, products, solved.*, lanes, first),
                }
            }
            try expectNear(kind, reference, solved.*, lanes, rounding_bound);
        }
    }
    for (by_width[0], by_width[1]) |wide, narrow| try expectSameBits(kind, narrow, wide);

    // Lane 0's factor shared by every lane against it copied into every lane.
    const single = .{
        .lower = try element.allocate(arena, kind, symbolic.lower_steps.len),
        .upper = try element.allocate(arena, kind, symbolic.upper_steps.len),
        .diagonal = try element.allocate(arena, kind, n),
        .work = try element.allocate(arena, kind, n * lanes),
    };
    inline for (.{ "lower", "upper", "diagonal" }) |name| {
        const one_lane = @field(single, name);
        const every = @field(planes, name);
        for (0..lengthOf(one_lane)) |entry| {
            E.store(one_lane, entry, E.load(every, entry * lanes));
            for (1..lanes) |lane| E.store(every, entry * lanes + lane, E.load(every, entry * lanes));
        }
    }
    const single_blocks = .{
        .lower = try element.allocate(arena, kind, lengthOf(blocks.lower) / lanes),
        .upper = try element.allocate(arena, kind, lengthOf(blocks.upper) / lanes),
    };
    const single_products = .{
        .lower = try element.allocate(arena, kind, symbolic.lower_steps.len),
        .upper = try element.allocate(arena, kind, symbolic.upper_steps.len),
        .diagonal = try element.allocate(arena, kind, n),
    };
    const F = Lanes(f64, lanes);
    invertBlocks(Lanes(f64, 1), &schedule, symbolic, single, single_blocks, 1, 0);
    invertProducts(Lanes(f64, 1), &schedule, symbolic, single, single_products, 1, 0);
    invertBlocks(F, &schedule, symbolic, planes, blocks, lanes, 0);
    invertProducts(F, &schedule, symbolic, planes, products, lanes, 0);
    for (0..3) |form| {
        const copied = try element.allocate(arena, kind, n * lanes);
        const shared = try element.allocate(arena, kind, n * lanes);
        for (0..n * lanes) |at| {
            E.store(copied, at, E.load(rhs, at));
            E.store(shared, at, E.load(rhs, at));
        }
        switch (form) {
            0 => {
                solveReplay(F, .per_lane, symbolic, planes, copied, lanes, 0);
                solveReplay(F, .shared, symbolic, single, shared, lanes, 0);
                const lanes_replayed = try element.allocate(arena, kind, n * lanes);
                for (0..n * lanes) |at| E.store(lanes_replayed, at, E.load(rhs, at));
                replay.solveLanes(F, symbolic, planes, lanes_replayed, n, lanes, 0);
                try expectSameBits(kind, lanes_replayed, copied);
            },
            1 => {
                solveBlocks(F, .per_lane, &schedule, symbolic, planes, blocks, copied, lanes, 0);
                solveBlocks(F, .shared, &schedule, symbolic, single, single_blocks, shared, lanes, 0);
            },
            else => {
                solveProducts(F, .per_lane, &schedule, symbolic, planes, products, copied, lanes, 0);
                solveProducts(F, .shared, &schedule, symbolic, single, single_products, shared, lanes, 0);
            },
        }
        try expectSameBits(kind, copied, shared);
    }
}

test "inverted blocks and inverse products solve as replay within the rounding bound, width 4 as width 1 bitwise, a shared factor as copies of it bitwise" {
    // Oracles: replay (`replay.solveLanes`), the exact reference, within
    // `rounding_bound` relative; each form's width-1 instantiation, bitwise;
    // the factor copied into every lane, bitwise, for a shared one.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xf0a5);
    const random = prng.random();
    for (0..12) |trial| {
        const grid: ?u32 = if (trial % 3 == 0) @intCast(4 + trial) else null;
        const n: u32 = if (grid) |side| side * side else @intCast(20 + 15 * trial);
        var assembly = try patternOf(gpa, random, n, grid);
        defer assembly.deinit(gpa);
        for ([_]Ordering{ .minimum_degree, .nested_dissection }) |ordering| {
            var symbolic: Symbolic = try .init(gpa, assembly.pattern, ordering);
            defer symbolic.deinit(gpa);
            inline for (.{ element.Kind.real, element.Kind.complex }) |kind| {
                const values = try valuesOf(kind, gpa, random, assembly.pattern, 4);
                defer element.free(gpa, values);
                try checkForms(kind, gpa, random, &symbolic, values);
            }
        }
    }
}

test "every pivot block is at most the cap wide and its levels order its rows' gathers; every factor of a partitioned inverse adds no entry and the next step would add one" {
    // Oracle: the reach of each column through its factor's columns, as a
    // boolean closure in step order, against the column's own pattern; the
    // levels against every gathered entry; a dense block of 100 steps cut
    // in two at the cap; a chain, whose inverse fills, in one factor per step.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x1e7e);
    const random = prng.random();
    for (0..20) |trial| {
        const n: u32 = if (trial == 0) 100 else @intCast(10 + 7 * trial);
        var assembly = if (trial == 0) blk: {
            var rows: std.ArrayList(core.UnknownId) = .empty;
            defer rows.deinit(gpa);
            var columns: std.ArrayList(core.UnknownId) = .empty;
            defer columns.deinit(gpa);
            for (0..n) |column| for (0..n) |row| {
                try rows.append(gpa, .from(row));
                try columns.append(gpa, .from(column));
            };
            break :blk try core.pattern.build(gpa, n, rows.items, columns.items);
        } else try patternOf(gpa, random, n, if (trial == 1) n else null);
        defer assembly.deinit(gpa);
        var symbolic: Symbolic = try .init(gpa, assembly.pattern, if (trial % 2 == 0) .nested_dissection else .minimum_degree);
        defer symbolic.deinit(gpa);
        var schedule: Schedule = try .init(gpa, &symbolic);
        defer schedule.deinit(gpa);
        const counts = schedule.counts;
        if (trial == 0) {
            try testing.expectEqual(Counts{ .blocks = 2, .widest_block = 64, .forward_levels = 2, .backward_levels = 2, .block_entries = 64 * 63 / 2 + 36 * 35 / 2 + 64 * 65 / 2 + 36 * 37 / 2, .lower_factors = 1, .upper_factors = 1 }, counts);
        }
        if (trial == 1) {
            // A grid one row tall is a chain, whose inverse fills: more than one factor.
            try testing.expect(counts.lower_factors > 1 and counts.upper_factors > 1);
        }
        for (0..counts.blocks) |block| try testing.expect(schedule.block_starts[block + 1] - schedule.block_starts[block] <= block_width_cap);
        inline for (.{ .{ "forward_level_starts", "forward_blocks", "lower_row_starts", "lower_row_steps" }, .{ "backward_level_starts", "backward_blocks", "upper_row_starts", "upper_row_steps" } }) |names| {
            const level_of_block = try gpa.alloc(u32, counts.blocks);
            defer gpa.free(level_of_block);
            const starts = @field(schedule, names[0]);
            for (0..starts.len - 1) |level| for (@field(schedule, names[1])[starts[level]..starts[level + 1]]) |block| {
                level_of_block[block] = @intCast(level);
            };
            for (0..n) |row| for (@field(schedule, names[3])[@field(schedule, names[2])[row]..@field(schedule, names[2])[row + 1]]) |step| {
                try testing.expect(level_of_block[schedule.block_of_step[step]] < level_of_block[schedule.block_of_step[row]]);
            };
        }
        const reach = try gpa.alloc(bool, n);
        defer gpa.free(reach);
        inline for (.{ .{ "lower_factor_starts", "lower_starts", "lower_steps", true }, .{ "upper_factor_starts", "upper_starts", "upper_steps", false } }) |names| {
            const factor_starts = @field(schedule, names[0]);
            const starts = @field(symbolic, names[1]);
            const steps = @field(symbolic, names[2]);
            for (0..factor_starts.len - 1) |factor| {
                const begin = factor_starts[factor];
                const end = factor_starts[factor + 1];
                try testing.expect(begin < end);
                // The factor as it stands adds nothing; one step more would.
                for ([_]u32{ 0, 1 }) |widened| {
                    const wide_begin = if (!names[3] and widened == 1) begin -| 1 else begin;
                    const wide_end = if (names[3] and widened == 1) @min(end + 1, n) else end;
                    if (wide_begin == begin and wide_end == end and widened == 1) continue;
                    var adds = false;
                    for (wide_begin..wide_end) |column| {
                        @memset(reach, false);
                        reach[column] = true;
                        for (0..wide_end - wide_begin) |offset| {
                            const q = if (names[3]) wide_begin + offset else wide_end - 1 - offset;
                            const inside = if (names[3]) q >= column else q <= column;
                            if (!inside or !reach[q]) continue;
                            for (steps[starts[q]..starts[q + 1]]) |row| reach[row] = true;
                        }
                        for (reach, 0..) |reached, row| {
                            if (!reached or row == column) continue;
                            adds = adds or std.mem.indexOfScalar(u32, steps[starts[column]..starts[column + 1]], @intCast(row)) == null;
                        }
                    }
                    try testing.expectEqual(widened == 1, adds);
                }
            }
        }
    }
}

test "a single-precision factor, the front kernel's preconditioner implementation, is the double factor within single rounding, width 8 as width 1 bitwise" {
    // Oracle: the double factor and solve through the same supernodal path,
    // within 2^-12 of each plane's largest magnitude (n epsilon(f32) times a
    // growth below 2 on these diagonally dominant matrices is under 2^-14);
    // the width-1 single factor, bitwise.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x5f32);
    const random = prng.random();
    const lanes = 8;
    for (0..6) |trial| {
        const n: u32 = @intCast(40 + 30 * trial);
        var assembly = try patternOf(gpa, random, n, null);
        defer assembly.deinit(gpa);
        var symbolic: Symbolic = try .init(gpa, assembly.pattern, if (trial % 2 == 0) .nested_dissection else .minimum_degree);
        defer symbolic.deinit(gpa);
        const values = try valuesOf(.real, gpa, random, assembly.pattern, lanes);
        defer gpa.free(values);
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const narrow_values = try arena.alloc(f32, values.len);
        for (narrow_values, values) |*narrow, wide| narrow.* = @floatCast(wide);
        const double = .{
            .lower = try arena.alloc(f64, symbolic.lower_steps.len * lanes),
            .upper = try arena.alloc(f64, symbolic.upper_steps.len * lanes),
            .diagonal = try arena.alloc(f64, n * lanes),
            .work = try arena.alloc(f64, n * lanes),
        };
        var estimates: [2 * lanes]f64 = undefined;
        try testing.expect(!Lanes(f64, lanes).any(replay.refactorSupernodes(Lanes(f64, lanes), &symbolic, values, double, estimates[0..lanes], estimates[lanes..], n, lanes, 0, 1e-3, 0)));
        const Single = struct { lower: []f32, upper: []f32, diagonal: []f32, work: []f32 };
        var singles: [2]Single = undefined;
        var narrow_estimates: [2 * lanes]f32 = undefined;
        inline for (.{ lanes, 1 }, 0..) |width, index| {
            singles[index] = .{
                .lower = try arena.alloc(f32, symbolic.lower_steps.len * lanes),
                .upper = try arena.alloc(f32, symbolic.upper_steps.len * lanes),
                .diagonal = try arena.alloc(f32, n * lanes),
                .work = try arena.alloc(f32, n * lanes),
            };
            var first: usize = 0;
            while (first < lanes) : (first += width) {
                const failed = replay.refactorSupernodes(Lanes(f32, width), &symbolic, narrow_values, singles[index], narrow_estimates[0..lanes], narrow_estimates[lanes..], n, lanes, first, 1e-3, 0);
                try testing.expect(!Lanes(f32, width).any(failed));
            }
        }
        inline for (.{ "lower", "upper", "diagonal" }) |name| {
            try testing.expectEqualSlices(u32, @ptrCast(@field(singles[1], name)), @ptrCast(@field(singles[0], name)));
            var largest: f64 = 0;
            var worst: f64 = 0;
            for (@field(double, name), @field(singles[0], name)) |wide, narrow| {
                largest = @max(largest, @abs(wide));
                worst = @max(worst, @abs(wide - narrow));
            }
            try testing.expect(worst <= 0x1p-12 * largest);
        }
        const rhs = try arena.alloc(f64, n * lanes);
        for (rhs) |*v| v.* = random.float(f64) * 2 - 1;
        const narrow_rhs = try arena.alloc(f32, rhs.len);
        for (narrow_rhs, rhs) |*narrow, wide| narrow.* = @floatCast(wide);
        replay.solveSupernodes(Lanes(f64, lanes), &symbolic, double, rhs, n, lanes, 0);
        replay.solveSupernodes(Lanes(f32, lanes), &symbolic, singles[0], narrow_rhs, n, lanes, 0);
        var largest: f64 = 0;
        var worst: f64 = 0;
        for (rhs, narrow_rhs) |wide, narrow| {
            largest = @max(largest, @abs(wide));
            worst = @max(worst, @abs(wide - narrow));
        }
        try testing.expect(worst <= 0x1p-12 * largest);
    }
}
