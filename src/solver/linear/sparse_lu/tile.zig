//! The supernode-panel update (lever C1, stage 2): a frozen structure in,
//! its tiles out (`Plan`, once per structure); then per refactor the slot
//! values of one real lane in, its L, U, pivots and estimates out, bitwise
//! the column walk. A tile is up to `width` consecutive steps whose
//! columns are factored together: their entries lie side
//! by side in a tile plane (`width` values per step), every source step
//! any of them names is taken once for all of them (its values a vector,
//! its L column read once), and the rows below each source run go through
//! the register-blocked rectangle of the dense-front kernel. A column that
//! does not name a source step keeps its entries by a mask, never by a
//! subtraction of zero, so each entry receives exactly the column walk's
//! subtractions in the column walk's order, each a rounded product then a
//! rounded difference: the same bits. A step outside every tile replays as
//! a column, a supernode's run at a time (`replay.columnByRuns`).
//! Cites: ESpice `development` `docs/perf_research/04-levers-cpu.md`
//! lever C1 stage 2 ("tiles", several target columns per pass of a source
//! panel) at a5364cd; Demmel, Eisenstat, Gilbert, Li and Liu, SIAM J.
//! Matrix Anal. Appl. 20(3), 1999 (the supernode-panel update, 2-D
//! blocking); Goto and van de Geijn, ACM TOMS 34(3), 2008, and the BLIS
//! microkernel (a register block of the target across the inner loop);
//! docs/DECISIONS.md K24.
//!
//! Contents:
//! - `pub fn Plan(comptime width: comptime_int) type`: a structure's tiles.
//!     - `pub const Mask`: the columns of a tile, one bit each.
//!     - `pub fn init(gpa: Allocator, symbolic: *const Symbolic, lane_use_min: f64, breaks: []const bool) Allocator.Error!Self`
//!     - `pub fn deinit(plan: *Self, gpa: Allocator) void`
//!     - `pub fn unitCount(plan: *const Self) usize`
//! - `pub const lane_use_min`: the share of a tile's lane-pairs its columns must use.
//! - `pub fn pays(symbolic: *const Symbolic) bool`: whether a structure is thick enough to plan tiles for.
//! - `pub fn refactor(comptime T: type, comptime width: comptime_int, tables: *const Symbolic, plan: *const Plan(width), values: []const T, planes: anytype, condition: []T, growth: []T, relative: f64, absolute: f64) bool`
//! - `pub fn factorUnit(comptime T: type, comptime width: comptime_int, tables: *const Symbolic, plan: *const Plan(width), values: []const T, planes: anytype, estimates: *replay.Estimates(Lanes(T, 1)), unit: usize, relative: f64, absolute: f64, ready: anytype) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Lanes = core.lanes.Lanes;
const front = @import("front.zig");
const replay = @import("replay.zig");
const Symbolic = @import("symbolic.zig").Symbolic;

/// The share of a tile's lane-pairs its columns must use for it to replay
/// as one; below it, its steps replay as columns.
pub const lane_use_min = 0.5;

/// Steps of a run whose values and row offsets are staged at once.
const staged_steps = 32;

/// The pairs per step from which a structure's tiles are planned (`pays`).
const pairs_per_step_min = 16;

/// The tiles of one frozen structure: its steps cut into units in step
/// order, each a column or a tile of `width` consecutive steps at most,
/// and per tile the steps before it its columns name.
pub fn Plan(comptime width: comptime_int) type {
    comptime assert(width >= 1 and width <= 16);
    return struct {
        /// Unit `u` is steps `unit_starts[u] .. unit_starts[u + 1]`: a
        /// column when it holds one step, else a tile.
        unit_starts: []u32,
        /// A tile's sources, `source_starts[u] .. source_starts[u + 1]`
        /// (empty for a column): the steps before it its columns name,
        /// ascending, each with the mask of the columns that name it.
        source_starts: []u32,
        source_steps: []u32,
        source_masks: []Mask,
        /// Per step of a tile: the tile's later columns that name it.
        inner_masks: []Mask,
        /// Units of two steps or more.
        tile_count: u32,
        /// The pairs into the tiles' columns.
        tiled_pairs: u64,

        const Self = @This();
        /// The columns of a tile, bit `j` for its `j`-th step.
        pub const Mask = @Int(.unsigned, width);

        /// Cuts `symbolic`'s steps greedily into tiles of `width`
        /// consecutive steps (the last maybe narrower): a window whose
        /// columns use at least `lane_use_min` of the lane-pairs it would
        /// spend (every source step's and own step's L entries times
        /// `width`) is a tile; otherwise its first step is a column and
        /// the next window starts one step on. Supernodes do not bound a
        /// tile (a column that does not name a source step keeps its
        /// entries by its mask); a step where `breaks` is set does, when
        /// `breaks` is not empty: a tile never holds it and the step
        /// before it (the parallel factor's tasks). Allocates from `gpa`;
        /// the caller owns the result and must `deinit` it with `gpa`.
        /// Asserts that `lane_use_min` is a share.
        pub fn init(gpa: Allocator, symbolic: *const Symbolic, lane_use_min_: f64, breaks: []const bool) Allocator.Error!Self {
            assert(lane_use_min_ >= 0 and lane_use_min_ <= 1);
            assert(breaks.len == 0 or breaks.len == symbolic.n);
            const n = symbolic.n;
            var unit_starts: std.ArrayList(u32) = .empty;
            defer unit_starts.deinit(gpa);
            var source_starts: std.ArrayList(u32) = .empty;
            defer source_starts.deinit(gpa);
            var source_steps: std.ArrayList(u32) = .empty;
            defer source_steps.deinit(gpa);
            var source_masks: std.ArrayList(Mask) = .empty;
            defer source_masks.deinit(gpa);
            const inner_masks = try gpa.alloc(Mask, n);
            errdefer gpa.free(inner_masks);
            @memset(inner_masks, 0);
            const mask_of = try gpa.alloc(Mask, n);
            defer gpa.free(mask_of);
            @memset(mask_of, 0);
            var plan: Self = .{ .unit_starts = &.{}, .source_starts = &.{}, .source_steps = &.{}, .source_masks = &.{}, .inner_masks = inner_masks, .tile_count = 0, .tiled_pairs = 0 };
            var start: u32 = 0;
            while (start < n) {
                var end = @min(n, start + width);
                if (breaks.len != 0) for (start + 1..end) |step| if (breaks[step]) {
                    end = @intCast(step);
                    break;
                };
                const sources_from = source_steps.items.len;
                var useful: u64 = 0;
                for (start..end) |step| for (symbolic.upper_steps[symbolic.upper_starts[step]..symbolic.upper_starts[step + 1]]) |earlier| {
                    const bit = @as(Mask, 1) << @intCast(step - start);
                    useful += symbolic.lower_starts[earlier + 1] - symbolic.lower_starts[earlier];
                    if (earlier >= start) {
                        inner_masks[earlier] |= bit;
                        continue;
                    }
                    if (mask_of[earlier] == 0) try source_steps.append(gpa, earlier);
                    mask_of[earlier] |= bit;
                };
                const sources = source_steps.items[sources_from..];
                std.mem.sortUnstable(u32, sources, {}, std.sort.asc(u32));
                var spent: u64 = 0;
                for (sources) |earlier| spent += (symbolic.lower_starts[earlier + 1] - symbolic.lower_starts[earlier]) * @as(u64, width);
                for (start..end) |step| spent += (symbolic.lower_starts[step + 1] - symbolic.lower_starts[step]) * @as(u64, width);
                const tiled = end - start >= 2 and useful > 0 and @as(f64, @floatFromInt(useful)) >= lane_use_min_ * @as(f64, @floatFromInt(spent));
                try source_masks.ensureUnusedCapacity(gpa, sources.len);
                for (sources) |earlier| {
                    source_masks.appendAssumeCapacity(mask_of[earlier]);
                    mask_of[earlier] = 0;
                }
                try unit_starts.append(gpa, start);
                if (tiled) {
                    try source_starts.append(gpa, @intCast(sources_from));
                    plan.tile_count += 1;
                    plan.tiled_pairs += useful;
                    start = end;
                } else {
                    // The window's first step replays as a column; the next window starts after it.
                    source_steps.shrinkRetainingCapacity(sources_from);
                    source_masks.shrinkRetainingCapacity(sources_from);
                    @memset(inner_masks[start..end], 0);
                    try source_starts.append(gpa, @intCast(sources_from));
                    start += 1;
                }
            }
            try unit_starts.append(gpa, n);
            try source_starts.append(gpa, @intCast(source_steps.items.len));
            assert(source_masks.items.len == source_steps.items.len);
            plan.unit_starts = try unit_starts.toOwnedSlice(gpa);
            errdefer gpa.free(plan.unit_starts);
            plan.source_starts = try source_starts.toOwnedSlice(gpa);
            errdefer gpa.free(plan.source_starts);
            plan.source_steps = try source_steps.toOwnedSlice(gpa);
            errdefer gpa.free(plan.source_steps);
            plan.source_masks = try source_masks.toOwnedSlice(gpa);
            return plan;
        }

        /// Frees every array with the `gpa` that built it.
        pub fn deinit(plan: *Self, gpa: Allocator) void {
            gpa.free(plan.unit_starts);
            gpa.free(plan.source_starts);
            gpa.free(plan.source_steps);
            gpa.free(plan.source_masks);
            gpa.free(plan.inner_masks);
            plan.* = undefined;
        }

        /// The units, columns and tiles.
        pub fn unitCount(plan: *const Self) usize {
            return plan.unit_starts.len - 1;
        }
    };
}

/// Whether `symbolic` is thick enough to plan tiles for: at least
/// `pairs_per_step_min` pairs per step. Below it a window of steps shares
/// too few sources to fill half its lanes and the plan finds no tile
/// (the bench's thin factors have 2 to 3 pairs a step, its thick ones 500
/// to 2,600).
pub fn pays(symbolic: *const Symbolic) bool {
    return symbolic.counts.pairs >= pairs_per_step_min * @as(u64, symbolic.n);
}

/// Refactors one real lane of `T` on `tables` (a `Symbolic`) by `plan`'s
/// units: a column as `replay.columnByRuns` takes it, a tile by the
/// supernode-panel update. `planes` holds `lower`, `upper`, `diagonal` and
/// `work` (one entry per step) and `tile` (`width` per step), all of `T`;
/// `condition` and `growth` receive one estimate each. Returns whether the
/// factor is not to be used, as `replay.refactorLanes` does, and writes the
/// same bits it does in every plane. Clears `work` and `tile` first and
/// leaves them zero. Asserts the planes' sizes and the thresholds.
pub fn refactor(comptime T: type, comptime width: comptime_int, tables: *const Symbolic, plan: *const Plan(width), values: []const T, planes: anytype, condition: []T, growth: []T, relative: f64, absolute: f64) bool {
    assert(planes.tile.len == @as(usize, tables.n) * width);
    assert(relative > 0 and absolute >= 0);
    const F = Lanes(T, 1);
    @memset(planes.work, 0);
    @memset(planes.tile, 0);
    var estimates: replay.Estimates(F) = .{};
    for (0..plan.unitCount()) |unit| factorUnit(T, width, tables, plan, values, planes, &estimates, unit, relative, absolute, replay.NoWait{});
    return estimates.finish(condition, growth, 0);
}

/// Unit `unit` of `plan`, a column (`replay.columnByRuns`) or a tile, each
/// source run taken once `ready.waitSteps` says its steps are final: what
/// `refactor` does per unit, for a worker of the parallel factor.
pub fn factorUnit(comptime T: type, comptime width: comptime_int, tables: *const Symbolic, plan: *const Plan(width), values: []const T, planes: anytype, estimates: *replay.Estimates(Lanes(T, 1)), unit: usize, relative: f64, absolute: f64, ready: anytype) void {
    const start = plan.unit_starts[unit];
    if (plan.unit_starts[unit + 1] - start == 1) {
        replay.columnByRuns(Lanes(T, 1), tables, values, planes, estimates, start, 1, 0, relative, absolute, ready);
    } else {
        tileStep(T, width, tables, plan, values, planes, estimates, unit, relative, absolute, ready);
    }
}

// ---- private ----


/// The tile `unit` of `plan`: its columns of A scattered into the tile
/// plane; every source run in step order (`run`); then its own steps in
/// order, each finishing its column (pivot, L, test) and, as a source of
/// the tile's later columns, subtracted from them.
fn tileStep(comptime T: type, comptime width: comptime_int, tables: *const Symbolic, plan: *const Plan(width), values: []const T, planes: anytype, estimates: *replay.Estimates(Lanes(T, 1)), unit: usize, relative: f64, absolute: f64, ready: anytype) void {
    const V = @Vector(width, T);
    const tile = planes.tile;
    const start = plan.unit_starts[unit];
    const columns = plan.unit_starts[unit + 1] - start;
    assert(columns >= 2 and columns <= width);
    for (0..columns) |offset| {
        const column = tables.column_of_step[start + offset];
        for (tables.column_starts[column]..tables.column_starts[column + 1]) |slot| {
            estimates.input(@abs(values[slot]));
            tile[@as(usize, tables.step_of_slot[slot]) * width + offset] = values[slot];
        }
    }
    var cursors: [width]u32 = undefined;
    for (cursors[0..columns], start..) |*cursor, step| cursor.* = tables.upper_starts[step];
    const sources = plan.source_steps[plan.source_starts[unit]..plan.source_starts[unit + 1]];
    const masks = plan.source_masks[plan.source_starts[unit]..plan.source_starts[unit + 1]];
    var at: usize = 0;
    while (at < sources.len) {
        const supernode = tables.supernode_of_step[sources[at]];
        var length: usize = 1;
        while (at + length < sources.len and tables.supernode_of_step[sources[at + length]] == supernode) length += 1;
        // A column names a suffix of each supernode before it, so a run's steps are consecutive.
        assert(sources[at + length - 1] - sources[at] == length - 1);
        ready.waitSteps(sources[at], sources[at + length - 1]);
        run(T, width, tables, planes, estimates, &cursors, sources[at..][0..length], masks[at..][0..length], tables.supernode_starts[supernode + 1] - 1);
        at += length;
    }
    for (0..columns) |offset| {
        const step: usize = start + offset;
        const row: V = tile[step * width ..][0..width].*;
        const pivot = tile[step * width + offset];
        planes.diagonal[step] = pivot;
        const magnitude = @abs(pivot);
        var column_largest = magnitude;
        for (tables.lower_starts[step]..tables.lower_starts[step + 1]) |below| {
            const target = @as(usize, tables.lower_steps[below]) * width + offset;
            const v = tile[target];
            tile[target] = 0;
            column_largest = largerMagnitude(T, column_largest, @abs(v));
            planes.lower[below] = v / pivot;
        }
        estimates.pivot(magnitude, column_largest, relative, absolute);
        const mask = plan.inner_masks[step];
        if (mask != 0) {
            storeUpper(T, width, row, mask, &cursors, planes.upper, estimates);
            for (tables.lower_starts[step]..tables.lower_starts[step + 1]) |below| {
                const target = @as(usize, tables.lower_steps[below]) * width;
                tile[target..][0..width].* = front.subtractMasked(T, width, true, tile[target..][0..width].*, planes.lower[below], row, mask);
            }
        }
        tile[step * width ..][0..width].* = @splat(0);
    }
    for (cursors[0..columns], start + 1..) |cursor, next| assert(cursor == tables.upper_starts[next]);
}

/// One source run of a tile: `steps`, consecutive steps of the supernode
/// whose last step is `last`, each with the tile's columns that name it.
/// Staged `staged_steps` at a time: each step's values read from the tile
/// plane (after the steps before it), cleared and written to U, then
/// subtracted from the supernode's rows below it (the triangle); then the
/// rows below the supernode through the dense-front kernel's rectangle.
fn run(comptime T: type, comptime width: comptime_int, tables: *const Symbolic, planes: anytype, estimates: *replay.Estimates(Lanes(T, 1)), cursors: *[width]u32, steps: []const u32, masks: []const Plan(width).Mask, last: u32) void {
    const V = @Vector(width, T);
    const full = std.math.maxInt(Plan(width).Mask);
    const tile = planes.tile;
    const rows = tables.lower_steps[tables.lower_starts[last]..tables.lower_starts[last + 1]];
    var done: usize = 0;
    while (done < steps.len) {
        const count = @min(staged_steps, steps.len - done);
        var xs: [staged_steps]V = undefined;
        var bases: [staged_steps]usize = undefined;
        var every = true;
        for (steps[done..][0..count], masks[done..][0..count], xs[0..count], bases[0..count]) |step, mask, *x, *base| {
            const at = @as(usize, step) * width;
            x.* = tile[at..][0..width].*;
            tile[at..][0..width].* = @splat(0);
            storeUpper(T, width, x.*, mask, cursors, planes.upper, estimates);
            const column = tables.lower_starts[step];
            for (0..last - step) |below| {
                const target = (@as(usize, step) + 1 + below) * width;
                tile[target..][0..width].* = front.subtractMasked(T, width, true, tile[target..][0..width].*, planes.lower[column + below], x.*, mask);
            }
            base.* = column + (last - step);
            every = every and mask == full;
        }
        if (every) {
            front.tileRectangle(T, width, false, tile, planes.lower, rows, bases[0..count], xs[0..count], masks[done..][0..count]);
        } else {
            front.tileRectangle(T, width, true, tile, planes.lower, rows, bases[0..count], xs[0..count], masks[done..][0..count]);
        }
        done += count;
    }
}

/// Writes `x`'s entries in the columns `mask` names to U, each at its
/// column's next U entry, and reports each to `estimates`.
fn storeUpper(comptime T: type, comptime width: comptime_int, x: @Vector(width, T), mask: Plan(width).Mask, cursors: *[width]u32, upper: []T, estimates: *replay.Estimates(Lanes(T, 1))) void {
    const entries: [width]T = x;
    var left = mask;
    while (left != 0) : (left &= left - 1) {
        const column = @ctz(left);
        const value = entries[column];
        upper[cursors[column]] = value;
        cursors[column] += 1;
        estimates.upper(@abs(value), value - value);
    }
}

/// The larger of two magnitudes by their bit patterns, which order as the
/// magnitudes do with a NaN above infinity: the column walk's maximum.
fn largerMagnitude(comptime T: type, a: T, b: T) T {
    const Bits = @Int(.signed, @bitSizeOf(T));
    return if (@as(Bits, @bitCast(b)) > @as(Bits, @bitCast(a))) b else a;
}

// ---- tests ----

const testing = std.testing;
const Ordering = @import("symbolic.zig").Ordering;

/// A pattern whose column `c` holds row `r` wherever `present[c * n + r]`.
fn patternOf(gpa: Allocator, n: u32, present: []const bool) !core.pattern.Assembly {
    var rows: std.ArrayList(core.UnknownId) = .empty;
    defer rows.deinit(gpa);
    var columns: std.ArrayList(core.UnknownId) = .empty;
    defer columns.deinit(gpa);
    for (0..n) |column| for (0..n) |row| if (present[column * n + row]) {
        try rows.append(gpa, .from(row));
        try columns.append(gpa, .from(column));
    };
    return core.pattern.build(gpa, n, rows.items, columns.items);
}

/// Draws a pattern: a grid's five-point stencil (`side` by `side`), or a
/// random one of `n` unknowns with a hidden permuted diagonal.
fn drawPattern(gpa: Allocator, random: std.Random, draw: usize) !core.pattern.Assembly {
    const grid = draw % 2 == 0;
    const side: u32 = 5 + @as(u32, @intCast(draw % 9));
    const n: u32 = if (grid) side * side else 8 + @as(u32, @intCast(draw * 3 % 70));
    const present = try gpa.alloc(bool, @as(usize, n) * n);
    defer gpa.free(present);
    const hidden = try gpa.alloc(u32, n);
    defer gpa.free(hidden);
    for (hidden, 0..) |*row, column| row.* = @intCast(column);
    random.shuffle(u32, hidden);
    const density = 0.02 + 0.2 * random.float(f64);
    for (0..n) |column| for (0..n) |row| {
        const distance = if (row > column) row - column else column - row;
        present[column * n + row] = if (grid)
            distance == 0 or distance == side or (distance == 1 and row / side == column / side)
        else
            row == hidden[column] or random.float(f64) < density;
    };
    return patternOf(gpa, n, present);
}

/// One lane's values of `symbolic`'s slots: each step's pivot entry
/// dominant (`dominant`), or all in [-1, 1) so pivots may fail; one entry a
/// NaN now and then.
fn drawValues(comptime T: type, gpa: Allocator, random: std.Random, symbolic: *const Symbolic, dominant: bool) ![]T {
    const values = try gpa.alloc(T, symbolic.step_of_slot.len);
    for (0..symbolic.n) |step| {
        const column = symbolic.column_of_step[step];
        const count = symbolic.column_starts[column + 1] - symbolic.column_starts[column];
        for (symbolic.column_starts[column]..symbolic.column_starts[column + 1]) |slot| {
            const draw: T = @floatCast(2 * random.float(f64) - 1);
            values[slot] = if (dominant and symbolic.step_of_slot[slot] == step) 2 + @as(T, @floatFromInt(count)) else draw;
        }
    }
    if (random.uintLessThan(u32, 8) == 0) values[random.uintLessThan(usize, values.len)] = std.math.nan(T);
    return values;
}

/// The planes of one lane at tile width `width`, of `T`.
fn Planes(comptime T: type) type {
    return struct { lower: []T, upper: []T, diagonal: []T, work: []T, tile: []T };
}

fn allocatePlanes(comptime T: type, gpa: Allocator, symbolic: *const Symbolic, width: usize) !Planes(T) {
    return .{
        .lower = try gpa.alloc(T, symbolic.lower_steps.len),
        .upper = try gpa.alloc(T, symbolic.upper_steps.len),
        .diagonal = try gpa.alloc(T, symbolic.n),
        .work = try gpa.alloc(T, symbolic.n),
        .tile = try gpa.alloc(T, @as(usize, symbolic.n) * width),
    };
}

fn freePlanes(comptime T: type, gpa: Allocator, planes: Planes(T)) void {
    inline for (.{ planes.lower, planes.upper, planes.diagonal, planes.work, planes.tile }) |plane| gpa.free(plane);
}

fn expectSameBits(comptime T: type, expected: []const T, actual: []const T) !void {
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(expected), std.mem.sliceAsBytes(actual));
}

test "the tile replay is bitwise the column walk at every width, f64 and f32, failing and NaN lanes included" {
    // Oracle: the column walk, `replay.refactorLanes` at width 1 (the GPU entry's body),
    // which shares no code with the tile path. Grids under both orderings have
    // supernodes as wide as their separators, so tiles of every width form; random
    // patterns give ragged masks. Every L, U and pivot entry, both estimates and the
    // failure flag must match bit for bit, also where a pivot fails or a NaN spreads.
    // Plans tile every chunk (a lane use of 0) and by the production rule.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x711e);
    const random = prng.random();
    var tiles_seen: u32 = 0;
    for (0..40) |draw| {
        var assembly = try drawPattern(gpa, random, draw);
        defer assembly.deinit(gpa);
        const ordering: Ordering = if (draw % 4 < 2) .nested_dissection else .minimum_degree;
        var symbolic: Symbolic = try .init(gpa, assembly.pattern, ordering);
        defer symbolic.deinit(gpa);
        inline for (.{ f64, f32 }) |T| {
            const values = try drawValues(T, gpa, random, &symbolic, draw % 3 != 0);
            defer gpa.free(values);
            const expected = try allocatePlanes(T, gpa, &symbolic, 1);
            defer freePlanes(T, gpa, expected);
            var expected_estimates: [2]T = undefined;
            const expected_failed = replay.refactorLanes(Lanes(T, 1), &symbolic, values, expected, expected_estimates[0..1], expected_estimates[1..2], symbolic.n, 1, 0, 1e-3, 1e-13);
            const widths = if (T == f64) .{ 1, 2, 4, 8 } else .{ 1, 4, 16 };
            inline for (widths) |width| for ([_]f64{ 0, lane_use_min }) |use| {
                var plan: Plan(width) = try .init(gpa, &symbolic, use, &.{});
                defer plan.deinit(gpa);
                tiles_seen += plan.tile_count;
                const planes = try allocatePlanes(T, gpa, &symbolic, width);
                defer freePlanes(T, gpa, planes);
                var estimates: [2]T = undefined;
                const failed = refactor(T, width, &symbolic, &plan, values, planes, estimates[0..1], estimates[1..2], 1e-3, 1e-13);
                try testing.expectEqual(expected_failed, failed);
                try expectSameBits(T, expected.lower, planes.lower);
                try expectSameBits(T, expected.upper, planes.upper);
                try expectSameBits(T, expected.diagonal, planes.diagonal);
                try expectSameBits(T, &expected_estimates, &estimates);
                for (planes.work) |entry| try testing.expectEqual(@as(T, 0), entry);
                for (planes.tile) |entry| try testing.expectEqual(@as(T, 0), entry);
            };
        }
    }
    try testing.expect(tiles_seen >= 200);
}
