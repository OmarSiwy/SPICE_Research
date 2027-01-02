//! `replay.zig`'s solve with the factor's ownership a parameter: a factor per lane as the batch stores it (`entry * lane_count +
//! lane`), or one that every lane shares, each lane a right-hand side, so that one loaded factor value feeds every lane. Generic
//! over the lane family and the element: the width-1 instantiation is the oracle of every wider one.
//! Cites: build brief 4.6 (ownership); docs/DECISIONS.md K16; circuit-sim-by-hand `analyses/05-noise-and-sensitivity-adjoint.md`
//! section 1 (one transposed solve with the existing factors).
//!
//! Contents:
//! - `pub const Ownership = enum(u8)`: a factor per lane, or one all lanes share.
//! - `pub fn solveReplay(comptime F: type, comptime ownership: Ownership, tables: anytype, planes: anytype, rhs: anytype, lane_count: usize, first: usize) void`
//! - `pub fn solveTransposedReplay(comptime F: type, comptime ownership: Ownership, tables: anytype, planes: anytype, rhs: anytype, lane_count: usize, first: usize) void`

const std = @import("std");
const assert = std.debug.assert;
const element = @import("element.zig");
const laneIndex = @import("core").lanes.laneIndex;

/// Whose factor a solve reads.
pub const Ownership = enum(u8) {
    /// Lane `l` reads entry `e` at `e * lane_count + l`: the batch's own layout.
    per_lane,
    /// Every lane reads entry `e` at `e`: one factor, one right-hand side per lane.
    shared,
};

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

/// Solves `A^T y = rhs` in place for lanes `first .. first + F.width` with the factors `replay.refactorLanes` wrote, or with the one
/// that all share, the plain transpose (no conjugate) for a complex factor: `P A Q = L U` gives `A^T = Q U^T L^T P`, so the
/// columns to their steps, `U^T` forward and the unit `L^T` backward, each a dot product over the column that was stored (no
/// scatter), and the steps back to their rows. A lane whose refactor failed gets garbage. Uses the work plane as scratch.
/// Asserts that the group lies inside `rhs`.
pub fn solveTransposedReplay(comptime F: type, comptime ownership: Ownership, tables: anytype, planes: anytype, rhs: anytype, lane_count: usize, first: usize) void {
    assert(first + F.width <= lane_count);
    const E = element.Of(F, @TypeOf(planes.work));
    comptime assert(element.kindOf(@TypeOf(rhs)) == E.kind);
    const work = planes.work;
    const n = tables.n;
    for (0..n) |at| E.store(work, laneIndex(at, first, lane_count), E.load(rhs, laneIndex(@as(usize, tables.column_of_step[at]), first, lane_count)));
    for (0..n) |step| {
        var sum = E.load(work, laneIndex(step, first, lane_count));
        for (tables.upper_starts[step]..tables.upper_starts[step + 1]) |entry| {
            sum = E.sub(sum, E.mul(factorAt(E, ownership, planes.upper, entry, first, lane_count), E.load(work, laneIndex(@as(usize, tables.upper_steps[entry]), first, lane_count))));
        }
        E.store(work, laneIndex(step, first, lane_count), E.div(sum, factorAt(E, ownership, planes.diagonal, step, first, lane_count)));
    }
    var step: usize = n;
    while (step > 0) {
        step -= 1;
        var sum = E.load(work, laneIndex(step, first, lane_count));
        for (tables.lower_starts[step]..tables.lower_starts[step + 1]) |entry| {
            sum = E.sub(sum, E.mul(factorAt(E, ownership, planes.lower, entry, first, lane_count), E.load(work, laneIndex(@as(usize, tables.lower_steps[entry]), first, lane_count))));
        }
        E.store(work, laneIndex(step, first, lane_count), sum);
    }
    for (0..n) |row| E.store(rhs, laneIndex(row, first, lane_count), E.load(work, laneIndex(@as(usize, tables.step_of_row[row]), first, lane_count)));
}

// ---- private ----

/// One factor value: the lanes' own, or the shared one in every lane.
inline fn factorAt(comptime E: type, comptime ownership: Ownership, plane: anytype, entry: usize, first: usize, lane_count: usize) E.V {
    return switch (ownership) {
        .per_lane => E.load(plane, laneIndex(entry, first, lane_count)),
        .shared => E.broadcast(plane, entry),
    };
}

// ---- tests ----

const testing = std.testing;
const lengthOf = element.lengthOf;
const Allocator = std.mem.Allocator;
const Symbolic = @import("symbolic.zig").Symbolic;
const core = @import("core");
const Lanes = core.lanes.Lanes;
const replay = @import("replay.zig");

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
            E.store(values, laneIndex(slot, lane, lane_count), v);
        };
    }
    return values;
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

/// Factors `values` for four lanes and solves one right-hand side a lane: with a factor a lane against `replay.solveLanes`, and with lane 0's
/// factor shared by every lane against that factor copied into every lane, bitwise.
fn checkShared(comptime kind: element.Kind, gpa: Allocator, random: std.Random, symbolic: *const Symbolic, values: element.Plane(kind)) !void {
    const lanes = 4;
    const n: usize = symbolic.n;
    const F = Lanes(f64, lanes);
    const E = element.Of(Lanes(f64, 1), element.Plane(kind));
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
    try testing.expect(!F.any(replay.refactorLanes(F, symbolic, values, planes, estimates[0..lanes], estimates[lanes..], n, lanes, 0, 1e-3, 0)));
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
            for (1..lanes) |lane| E.store(every, laneIndex(entry, lane, lanes), E.load(every, entry * lanes));
        }
    }
    var solved: [3]element.Plane(kind) = undefined;
    for (&solved) |*plane| plane.* = try element.allocate(arena, kind, n * lanes);
    for (0..n * lanes) |at| {
        const value: E.V = switch (kind) {
            .real => random.float(f64) * 2 - 1,
            .complex => .{ .re = random.float(f64) * 2 - 1, .im = random.float(f64) * 2 - 1 },
        };
        for (solved) |plane| E.store(plane, at, value);
    }
    replay.solveLanes(F, symbolic, planes, solved[0], n, lanes, 0);
    solveReplay(F, .per_lane, symbolic, planes, solved[1], lanes, 0);
    solveReplay(F, .shared, symbolic, single, solved[2], lanes, 0);
    try expectSameBits(kind, solved[0], solved[1]);
    try expectSameBits(kind, solved[0], solved[2]);
    // Of the transposed the first is held by its residual, in root.zig.
    solveTransposedReplay(F, .per_lane, symbolic, planes, solved[0], lanes, 0);
    solveTransposedReplay(F, .shared, symbolic, single, solved[2], lanes, 0);
    try expectSameBits(kind, solved[0], solved[2]);
}

test "a solve with a factor a lane is replay's, and one shared factor solves as copies of it, bitwise" {
    // Oracles: `replay.solveLanes`, bitwise; the factor copied into every lane, bitwise, for a shared one.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xf0a5);
    const random = prng.random();
    for (0..12) |trial| {
        const grid: ?u32 = if (trial % 3 == 0) @intCast(4 + trial) else null;
        const n: u32 = if (grid) |side| side * side else @intCast(20 + 15 * trial);
        var assembly = try patternOf(gpa, random, n, grid);
        defer assembly.deinit(gpa);
        var symbolic: Symbolic = try .init(gpa, assembly.pattern, .minimum_degree);
        defer symbolic.deinit(gpa);
        inline for (.{ element.Kind.real, element.Kind.complex }) |kind| {
            const values = try valuesOf(kind, gpa, random, assembly.pattern, 4);
            defer element.free(gpa, values);
            try checkShared(kind, gpa, random, &symbolic, values);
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
        replay.solveLanes(Lanes(f64, lanes), &symbolic, double, rhs, n, lanes, 0);
        replay.solveLanes(Lanes(f32, lanes), &symbolic, singles[0], narrow_rhs, n, lanes, 0);
        var largest: f64 = 0;
        var worst: f64 = 0;
        for (rhs, narrow_rhs) |wide, narrow| {
            largest = @max(largest, @abs(wide));
            worst = @max(worst, @abs(wide - narrow));
        }
        try testing.expect(worst <= 0x1p-12 * largest);
    }
}
