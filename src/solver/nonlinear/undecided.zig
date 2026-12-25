//! The cells of an operating point that stand between two states: the
//! conductance matrix there in; how many such cells, and a node of the first
//! few, out. Newton finds a latch halfway between its states as readily as in
//! one of them, but at that point `G + s C` has a root at a real `s > 0`: any
//! push grows. The parity of such roots is the sign of `det G` against that of
//! `G` with a large conductance from every node to ground, whatever positive
//! capacitances stand there. Taken of the whole matrix it hides equal cells, so
//! it is taken cell by cell: every column is matched to a row, entries far
//! under their row's largest are left out, and what still depends on itself
//! both ways is a cell. An oscillator at rest has growing roots too, but in
//! pairs that swing, and a pair turns no sign.
//! What it cannot see: two latches in one cell, and a cell of over
//! `cell_max` unknowns that the coarsest cut leaves whole (a resistor mesh).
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
const laneIndex = core.lanes.laneIndex;
const Pattern = core.pattern.Pattern;
const transversal = @import("../linear/sparse_lu/root.zig").transversal;

/// The cells of one operating point that stand between two states.
pub const Undecided = struct {
    cells: u32 = 0,
    /// A node of each of the first cells, by its number; `none` past the last.
    nodes: [4]u32 = @splat(none),
};

/// The conductances of a lane batch as its last assembly left them.
pub const Matrix = struct {
    pattern: Pattern,
    /// Per slot its entry in `values`, or null where that is the slot itself (a split system).
    entry_of: ?[]const u32,
    /// `values[laneIndex(entry, lane, lane_count)]`.
    values: []const f64,
    lane_count: u32,
    /// The nodes, the first unknowns; the rest are currents and inner unknowns.
    node_count: u32,

    fn at(matrix: Matrix, slot: usize, lane: usize) f64 {
        const entry = if (matrix.entry_of) |entries| entries[slot] else slot;
        return matrix.values[laneIndex(entry, lane, matrix.lane_count)];
    }
};

const none: u32 = std.math.maxInt(u32);
/// An entry under this share of its row's largest is left out; a cell too
/// large then is cut again at the next. The study's answers are the same from
/// 0.003 to 0.0001; from 0.01 up a transistor's series resistance hides its
/// latch, but no cut told a cell that is none.
const cuts = [_]f64{ 1e-3, 1e-2, 1e-1 };
/// The most unknowns of a cell whose determinant is taken, dense: 32 KiB.
const cell_max = 64;
/// From every node to ground: a node that nothing holds then has a sign of its own and not of rounding.
const least_siemens = 1e-12;
/// From every node to ground in place of its capacitance at the shortest time: over any conductance of a circuit.
const large_siemens = 1e6;

/// One strongly connected part: its rows, with the columns matched to them.
const Cell = struct {
    matrix: Matrix,
    lane: usize,
    members: []const u32,
    block_of: []const u32,
    place: []const u32,
    row_of_column: []const u32,
    column_of_row: []const u32,

    /// The sign of its determinant with `siemens` from each of its nodes to
    /// ground, by elimination with partial pivoting; 0 where a column has no pivot.
    fn sign(cell: Cell, siemens: f64) f64 {
        const size = cell.members.len;
        assert(size <= cell_max);
        const block = cell.block_of[cell.members[0]];
        const pattern = cell.matrix.pattern;
        var dense: [cell_max][cell_max]f64 = undefined;
        for (dense[0..size]) |*column| @memset(column[0..size], 0);
        for (cell.members, 0..) |vertex, k| {
            const column = cell.column_of_row[vertex];
            for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                const row = pattern.row_of[slot].index();
                if (cell.block_of[row] == block) dense[k][cell.place[row]] = cell.matrix.at(slot, cell.lane);
            }
            // The node's own diagonal lies in the column of that node, wherever it is matched.
            if (vertex < cell.matrix.node_count) {
                const owner = cell.row_of_column[vertex];
                if (cell.block_of[owner] == block) dense[cell.place[owner]][k] += siemens;
            }
        }
        var product: f64 = 1;
        for (0..size) |step| {
            var pivot = step;
            for (step + 1..size) |row| if (@abs(dense[step][row]) > @abs(dense[step][pivot])) {
                pivot = row;
            };
            const value = dense[step][pivot];
            if (value == 0) return 0;
            product *= std.math.sign(value) * @as(f64, if (pivot == step) 1 else -1);
            for (dense[step..size]) |*column| std.mem.swap(f64, &column[step], &column[pivot]);
            for (dense[step + 1 .. size]) |*column| {
                const factor = column[step] / value;
                if (factor == 0) continue;
                for (column[step + 1 .. size], dense[step][step + 1 .. size]) |*entry, below| entry.* -= factor * below;
            }
        }
        return product;
    }

    /// The first node among its columns, or `none` for a cell of inner unknowns.
    fn firstNode(cell: Cell) u32 {
        var first: u32 = none;
        for (cell.members) |vertex| {
            const column = cell.column_of_row[vertex];
            if (column < cell.matrix.node_count) first = @min(first, column);
        }
        return first;
    }
};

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
    const whole = try memory.alloc(bool, n);
    @memset(whole, true);
    var found: Undecided = .{};
    for (cuts) |cut| {
        var edges: u32 = 0;
        for (column_of_row, 0..) |column, vertex| {
            starts[vertex] = edges;
            if (!whole[vertex]) continue;
            for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                const row = pattern.row_of[slot].index();
                if (row == vertex or !whole[row] or @abs(matrix.at(slot, lane)) <= cut * largest[row]) continue;
                rows[edges] = .from(row);
                edges += 1;
            }
        }
        starts[n] = edges;
        const blocks = try core.classes.stronglyConnected(memory, .{ .column_starts = starts, .row_of = rows[0..edges] });
        var again = false;
        for (0..blocks.count()) |block| {
            const members = blocks.unknownsOf(@intCast(block));
            if (members.len < 2) continue;
            if (members.len > cell_max) {
                again = true;
                continue;
            }
            for (members, 0..) |row, index| place[row] = @intCast(index);
            const cell: Cell = .{ .matrix = matrix, .lane = lane, .members = members, .block_of = blocks.block_of, .place = place, .row_of_column = row_of_column, .column_of_row = column_of_row };
            if (cell.sign(least_siemens) * cell.sign(large_siemens) < 0) {
                if (found.cells < found.nodes.len) found.nodes[found.cells] = cell.firstNode();
                found.cells += 1;
            }
        }
        if (!again) break;
        for (whole, blocks.block_of) |*open, block| open.* = open.* and blocks.unknownsOf(block).len > cell_max;
    }
    return found;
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
    return find(testing.allocator, .{ .pattern = .{ .column_starts = &starts, .row_of = rows[0..slots] }, .entry_of = null, .values = values[0..slots], .lane_count = 1, .node_count = n }, 0);
}

test find {
    // Oracle: by hand. Two inverters of gain k in a loop, 1 mS a load: the roots of G + s C are at
    // (k - 1) and -(k + 1) of 1 mS / C, so one grows where k > 1. Three in a ring of gain 4: a pair
    // that swings, and none grows one-sided. Two buffers of gain 3 in a loop are a latch as well.
    const g = 1e-3;
    try testing.expectEqual(Undecided{ .cells = 1, .nodes = .{ 0, none, none, none } }, try findDense(2, .{ .{ g, 3 * g }, .{ 3 * g, g } }));
    try testing.expectEqual(0, (try findDense(2, .{ .{ g, 0.5 * g }, .{ 0.5 * g, g } })).cells);
    try testing.expectEqual(0, (try findDense(3, .{ .{ g, 0, 4 * g }, .{ 4 * g, g, 0 }, .{ 0, 4 * g, g } })).cells);
    try testing.expectEqual(1, (try findDense(2, .{ .{ g, -3 * g }, .{ -3 * g, g } })).cells);
    // Two latches that do not know of each other are two, where one determinant's sign says none.
    try testing.expectEqual(Undecided{ .cells = 2, .nodes = .{ 0, 2, none, none } }, try findDense(4, .{ .{ g, 3 * g, 0, 0 }, .{ 3 * g, g, 0, 0 }, .{ 0, 0, g, 3 * g }, .{ 0, 0, 3 * g, g } }));
    // `mem_plus`'s cell: gates 0 and 1, the drains 2 and 3 behind 20 mS, 0.1 mS that closes the
    // loop and 4 uS that would hold it; at 0.2 uS for the 0.1 mS the same circuit is no latch.
    const r = 20e-3;
    for ([_]f64{ 1e-4, 2e-7 }, [_]u32{ 1, 0 }) |gm, cells| {
        try testing.expectEqual(cells, (try findDense(4, .{ .{ r + 4e-6, 0, -r, 0 }, .{ 0, r + 4e-6, 0, -r }, .{ -r, gm, r, 0 }, .{ gm, -r, 0, r } })).cells);
    }
}
