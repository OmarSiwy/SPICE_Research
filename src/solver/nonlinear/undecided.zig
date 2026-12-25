//! The cells of an operating point that stand between two states: the
//! conductance matrix there in; how many such cells, and a node of the first,
//! out. Newton finds a latch halfway between its states as readily as in
//! one of them, but there `G + s C` has a root at a real `s > 0`: any
//! push grows. The parity of such roots is the sign of `det G` against that of
//! `G` with a large conductance from every node to ground, whatever positive
//! capacitances stand there. Of the whole matrix it hides equal cells, so
//! it is taken cell by cell: every column is matched to a row, entries far
//! under their row's largest are left out, and what still depends on itself
//! both ways is a cell. The growing roots of an oscillator at rest swing in pairs and turn no sign.
//! What it cannot see: two latches in one cell, a cell of over `cell_max` unknowns that the
//! coarsest cut leaves whole (a resistor mesh), a latch of ideal sources given by formula.
//! Cites: Duff 1981 (the matching); Tarjan 1972 (the components);
//! docs/DECISIONS.md C15 and research/balanced (the study, 125 points).
//!
//! Contents:
//! - `pub const Undecided = struct`: what was found.
//! - `pub const Matrix = struct`: the conductances of one lane batch.
//! - `pub fn find(gpa: Allocator, matrix: Matrix, lane: usize) Allocator.Error!Undecided`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const transversal = @import("../linear/sparse_lu/root.zig").transversal;
const solveDense = @import("../linear/dense_lu.zig").solveDense;

/// The cells of one operating point that stand between two states, and the first node of one of them.
pub const Undecided = struct { cells: u32 = 0, node: u32 = std.math.maxInt(u32) };

/// The conductances of a lane batch as its last assembly left them.
pub const Matrix = struct {
    pattern: core.pattern.Pattern,
    /// `values[laneIndex(slot, lane, lane_count)]`; more may follow.
    values: []const f64,
    lane_count: u32,
    /// The nodes, the first unknowns; the rest are currents and inner unknowns.
    node_count: u32,

    fn at(matrix: Matrix, slot: usize, lane: usize) f64 {
        return matrix.values[core.lanes.laneIndex(slot, lane, matrix.lane_count)];
    }
};

/// An entry under this share of its row's largest is left out; a cell too
/// large then is cut again at the next. The study's answers are the same from
/// 0.003 to 0.0001; from 0.01 up a transistor's series resistance hides its latch.
const cuts = [_]f64{ 1e-3, 1e-2, 1e-1 };
/// The most unknowns of a cell whose determinant is taken, dense: 32 KiB.
const cell_max = 64;
/// From every node to ground: so little that only a node nothing holds has its sign from it, and in place of its
/// capacitance at the shortest time, over any conductance of a circuit.
const siemens = [2]f64{ 1e-12, 1e6 };

/// The undecided cells of `lane`'s point. Scratch from `gpa`, freed before it
/// returns. One matching and up to three searches of the pattern, then a dense
/// determinant a cell. Finds none where the pattern has no matching.
/// Asserts that the lane exists.
pub fn find(gpa: Allocator, matrix: Matrix, lane: usize) Allocator.Error!Undecided {
    assert(lane < matrix.lane_count);
    const pattern = matrix.pattern;
    const n: usize = pattern.unknownCount();
    assert(matrix.node_count <= n);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const memory = arena.allocator();
    const row_of_column = try memory.alloc(u32, n);
    transversal.match(memory, pattern.column_starts, @ptrCast(pattern.row_of), row_of_column) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => return .{},
    };
    const column_of_row = try memory.alloc(u32, n);
    for (row_of_column, 0..) |row, column| column_of_row[row] = @intCast(column);
    const largest = try memory.alloc(f64, n);
    @memset(largest, 0);
    for (pattern.row_of, 0..) |row, slot| largest[row.index()] = @max(largest[row.index()], @abs(matrix.at(slot, lane)));

    // A vertex is a row with the column matched to it; an edge is an entry over the cut.
    const starts = try memory.alloc(u32, n + 1);
    const rows = try memory.alloc(core.UnknownId, pattern.slotCount());
    const place = try memory.alloc(u32, n);
    @memset(place, 0);
    const whole = try memory.alloc(bool, n);
    @memset(whole, true);
    var found: Undecided = .{};
    for (cuts) |cut| {
        var edges: u32 = 0;
        for (column_of_row, 0..) |column, vertex| {
            starts[vertex] = edges;
            if (whole[vertex]) for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                const row = pattern.row_of[slot].index();
                if (row == vertex or !whole[row] or @abs(matrix.at(slot, lane)) <= cut * largest[row]) continue;
                rows[edges] = .from(row);
                edges += 1;
            };
        }
        starts[n] = edges;
        const blocks = try core.classes.stronglyConnected(memory, .{ .column_starts = starts, .row_of = rows[0..edges] });
        for (0..blocks.count()) |block| {
            const members = blocks.unknownsOf(@intCast(block));
            if (members.len > cell_max) continue;
            for (members) |row| whole[row] = false;
            if (members.len < 2 or !isUndecided(matrix, lane, members, place, column_of_row)) continue;
            found.cells += 1;
            for (members) |row| if (column_of_row[row] < matrix.node_count) {
                found.node = @min(found.node, column_of_row[row]);
            };
        }
        if (std.mem.findScalar(bool, whole, true) == null) break;
    }
    return found;
}

// ---- private ----

/// Whether `members`, rows with the columns matched to them, are a cell between two states: the sign of their determinant
/// turns from one of `siemens` to the other. `place` is scratch.
fn isUndecided(matrix: Matrix, lane: usize, members: []const u32, place: []u32, column_of_row: []const u32) bool {
    const size = members.len;
    assert(size <= cell_max);
    var signs: [2]f64 = undefined;
    for (&signs, siemens) |*sign, held| {
        var room: [cell_max * cell_max]f64 = undefined;
        var still: [cell_max]f64 = @splat(0);
        const dense = room[0 .. size * size];
        @memset(dense, 0);
        for (members, 0..) |row, index| place[row] = @intCast(index);
        for (members, 0..) |own, k| {
            const column = column_of_row[own];
            for (matrix.pattern.column_starts[column]..matrix.pattern.column_starts[column + 1]) |slot| {
                const row = matrix.pattern.row_of[slot].index();
                const at = place[row];
                if (at < size and members[at] == row) dense[k * size + at] = matrix.at(slot, lane);
            }
            // A node's own entry, which the pattern need not have.
            const at = place[column];
            if (column < matrix.node_count and at < size and members[at] == column) dense[k * size + at] += held;
        }
        sign.* = solveDense(size, dense, still[0..size]) catch 0;
    }
    return signs[0] * signs[1] < 0;
}

// ---- tests ----

const testing = std.testing;

/// `find` on a dense matrix by rows, its zeros left out.
fn findDense(comptime n: usize, matrix: [n][n]f64) !Undecided {
    var starts: [n + 1]u32 = undefined;
    var rows: [n * n]core.UnknownId = undefined;
    var values: [n * n]f64 = undefined;
    var slots: u32 = 0;
    for (0..n) |column| {
        starts[column] = slots;
        for (0..n) |row| if (matrix[row][column] != 0) {
            rows[slots] = .from(@intCast(row));
            values[slots] = matrix[row][column];
            slots += 1;
        };
    }
    starts[n] = slots;
    return find(testing.allocator, .{ .pattern = .{ .column_starts = &starts, .row_of = rows[0..slots] }, .values = values[0..slots], .lane_count = 1, .node_count = n }, 0);
}

test find {
    // Oracle: by hand. Two inverters of gain k in a loop, 1 mS a load: the roots of G + s C are at
    // (k - 1) and -(k + 1) of 1 mS / C, so one grows where k > 1. Three in a ring of gain 4: a pair
    // that swings, and none grows one-sided. Two buffers of gain 3 in a loop are a latch as well.
    const g = 1e-3;
    try testing.expectEqual(Undecided{ .cells = 1, .node = 0 }, try findDense(2, .{ .{ g, 3 * g }, .{ 3 * g, g } }));
    try testing.expectEqual(0, (try findDense(2, .{ .{ g, 0.5 * g }, .{ 0.5 * g, g } })).cells);
    try testing.expectEqual(0, (try findDense(3, .{ .{ g, 0, 4 * g }, .{ 4 * g, g, 0 }, .{ 0, 4 * g, g } })).cells);
    try testing.expectEqual(1, (try findDense(2, .{ .{ g, -3 * g }, .{ -3 * g, g } })).cells);
    // Two latches that do not know of each other are two, where one determinant's sign says none.
    try testing.expectEqual(Undecided{ .cells = 2, .node = 0 }, try findDense(4, .{ .{ g, 3 * g, 0, 0 }, .{ 3 * g, g, 0, 0 }, .{ 0, 0, g, 3 * g }, .{ 0, 0, 3 * g, g } }));
    // `mem_plus`'s cell: gates 0 and 1, the drains 2 and 3 behind 20 mS, 0.1 mS that closes the
    // loop and 4 uS that would hold it; at 0.2 uS for the 0.1 mS the same circuit is no latch.
    const r = 20e-3;
    for ([_]f64{ 1e-4, 2e-7 }, [_]u32{ 1, 0 }) |gm, cells| {
        try testing.expectEqual(cells, (try findDense(4, .{ .{ r + 4e-6, 0, -r, 0 }, .{ 0, r + 4e-6, 0, -r }, .{ -r, gm, r, 0 }, .{ gm, -r, 0, r } })).cells);
    }
}
