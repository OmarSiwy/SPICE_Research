//! Each transistor's own block of the Newton matrix: the staged partials of
//! a batch and each lane's weight in; per instance the 4 by 4 of `G + w C`
//! over its terminals, the reference's row and column among them, and for a
//! stage that replays its four row entries `f + w q`, out. A
//! partial enters four slots, so the 18 partials of a BSIM4 are up to 72
//! terms of the matrix's sums; its block is at most 16. The block is one
//! instance's alone: nothing is summed over instances here.
//!
//! Only a stage that replays has them (`Stage.init`), and only told of the
//! step's weight (`Stage.expect`) does it form them, with the evaluation (`replay.zig`): a woken transistor's
//! with its partials, and all of them when the weight has moved. Its assembly may then
//! read them, where its tables say that is less work than reading the
//! partials (`charge_flux_mna.System.replayed`). Both ways are one function of the
//! same partials (`of`), so the bytes do not depend on which it was, nor on the width or the workers.
//!
//! A row entry is the terminal's line at zero volts, formed with the block, plus the
//! block's row times the voltages: 12 numbers read for a transistor that sleeps where the staged current and
//! charge and their sum took 30.
//!
//! A kernel with nodes of its own has them where its session solves for those inside it (`inner.zig`): then the
//! block, the rows and the lines are what its terminals see, and beside them lies what gives its inner nodes' volts.
//!
//! The blocks lie behind the staged cells (`Stage.padded`), a column an entry, so
//! that a pull map names them as it names a cell.
//! Cites: the testbed's `ideas/a-timed.cpp` (`assemble`); docs/DECISIONS.md GA4.
//!
//! Contents:
//! - `pub const directions`, `pub const rows`: a transistor's shape.
//! - `pub const Blocked = struct`: the blocks of one batch.
//!     - `pub fn init(shape: Shape, offsets: Offsets, first_entry: u32, first_node: u32) Blocked`
//!     - `pub fn entries(blocked: *const Blocked, stage: *const Stage, which: u8, from: usize) ?[*]f64`
//!     - `pub fn terminals(blocked: Blocked) [rows]u8`
//!     - `pub fn hasRow(blocked: Blocked, row: usize) bool`
//!     - `pub fn rowCell(blocked: Blocked, row: usize, instance: u32) u32`
//!     - `pub fn cell(blocked: Blocked, row: usize, column: usize, instance: u32) u32`
//! - `pub inline fn of(comptime F: type, g: [directions][directions]F.V, c: [directions][directions]F.V, weight: F.V) [rows][rows]F.V`
//! - `pub inline fn bordered(comptime F: type, inner: [directions][directions]F.V) [rows][rows]F.V`
//! - `pub inline fn laneWeights(comptime F: type, weights: []const f64, first: usize) F.V`
//! - `pub fn formRange(stage: *const Stage, blocked: *const Blocked, from: usize, end: usize, weights: []const f64, width: exec.Width) void`
//! - `pub fn formLines(stage: *const Stage, blocked: *const Blocked, zero: *const [2][directions][]const f64, from: usize, end: usize, weights: []const f64) void`
//! - `pub inline fn along(comptime F: type, line: [directions]F.V, slopes: [directions][directions]F.V, volts: [directions]F.V) [rows]F.V`
//! - `pub fn formRowsAlong(stage: *const Stage, blocked: *const Blocked, at: *const [rows][*]const f64, from: usize, end: usize, width: exec.Width) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const staging = @import("device").staging;
const Stage = @import("stage.zig").Stage;
const Offsets = @import("stage.zig").Offsets;
const Shape = @import("kept_shape.zig").Shape;
const sides_max = @import("kept_shape.zig").sides_max;

/// The voltages a transistor's outputs depend on: its terminals against the reference.
pub const directions = 3;
/// Its terminals.
pub const rows = directions + 1;

/// The blocks of one batch: a column of `instance_count` for each entry some partial enters.
pub const Blocked = struct {
    shape: Shape,
    /// The batch, and its first staged cell.
    batch: u32,
    first_cell: u32,
    first_unknown: u32,
    /// The circuit's unknown of the first instance's first inner node: a column of instances a node.
    first_node: u32,
    /// The first of its entries, numbered on from the staged cells and their zero.
    first_entry: u32,
    instance_count: u32,
    /// The column of each entry, `Shape.absent` for one that no partial enters.
    column: [rows][rows]u8,
    /// The column of each row's `f + w q`, `Shape.absent` for a row without either.
    row_column: [rows]u8,
    /// The column of each terminal's line at zero volts, `f + w q` there, absent where its row is; and of
    /// what the reference's row has beside minus their sum, the past of the inner nodes, absent without any.
    line_column: [rows]u8,
    /// The first of the columns that give the inner nodes: per node its volts against the reference
    /// where every terminal's are zero, negated, then per node minus its slope along each terminal.
    node_column: u8,
    column_count: u8,

    /// The blocks of the batch at `offsets`, of `shape`, whose entries begin at cell number `first_entry` and whose inner nodes at unknown `first_node`.
    pub fn init(shape: Shape, offsets: Offsets, first_entry: u32, first_node: u32) Blocked {
        var blocked: Blocked = .{ .shape = shape, .batch = offsets.batch, .first_cell = offsets.first_cell, .first_unknown = offsets.first_unknown, .first_node = first_node, .first_entry = first_entry, .instance_count = offsets.instance_count, .column = @splat(@splat(Shape.absent)), .row_column = @splat(Shape.absent), .line_column = @splat(Shape.absent), .node_column = 0, .column_count = 0 };
        if (shape.node_count > 0) {
            // Solved for its inner nodes, every terminal answers every other.
            for (&blocked.column, 0..) |*columns, r| for (columns, 0..) |*column, k| {
                column.* = @intCast(rows * r + k);
            };
            for (&blocked.row_column, 0..) |*column, r| column.* = @intCast(rows * rows + r);
            for (&blocked.line_column, 0..) |*column, r| column.* = @intCast(rows * rows + rows + r);
            blocked.node_column = rows * rows + rows + rows;
            blocked.column_count = blocked.node_column + rows * shape.node_count;
            return blocked;
        }
        for (&blocked.column, 0..) |*columns, r| for (columns, 0..) |*column, k| {
            if (shape.sourceOf(r, k, true) == null) continue;
            column.* = blocked.column_count;
            blocked.column_count += 1;
        };
        for (0..directions) |r| {
            if (shape.current[r] != Shape.absent or shape.charge[r] != Shape.absent) blocked.row_column[r] = 0;
        }
        if (!std.mem.allEqual(u8, &blocked.row_column, Shape.absent)) blocked.row_column[directions] = 0;
        for (&blocked.row_column) |*column| if (column.* != Shape.absent) {
            column.* = blocked.column_count;
            blocked.column_count += 1;
        };
        for (blocked.line_column[0..directions], blocked.row_column[0..directions]) |*column, row| if (row != Shape.absent) {
            column.* = blocked.column_count;
            blocked.column_count += 1;
        };
        return blocked;
    }

    /// Column `which` of the batch's entries from element `from` on, or null for an absent one.
    pub fn entries(blocked: *const Blocked, stage: *const Stage, which: u8, from: usize) ?[*]f64 {
        if (which == Shape.absent) return null;
        return stage.pulled[(@as(usize, blocked.first_entry) + @as(usize, which) * blocked.instance_count) * stage.lane_count + from ..].ptr;
    }

    /// The device's unknown of each row and column: the terminals' but the reference's, ascending, then the reference's.
    pub fn terminals(blocked: Blocked) [rows]u8 {
        return blocked.shape.unknown[0..directions].* ++ [1]u8{blocked.shape.reference};
    }

    /// Whether row `row` has a current or a charge.
    pub fn hasRow(blocked: Blocked, row: usize) bool {
        return blocked.row_column[row] != Shape.absent;
    }

    /// The cell number of row `row`'s `f + w q` of `instance`. Asserts that the row has one.
    pub fn rowCell(blocked: Blocked, row: usize, instance: u32) u32 {
        assert(blocked.row_column[row] != Shape.absent);
        assert(instance < blocked.instance_count);
        return blocked.first_entry + @as(u32, blocked.row_column[row]) * blocked.instance_count + instance;
    }

    /// The cell number of entry (`row`, `column`) of `instance`. Asserts that some partial enters it.
    pub fn cell(blocked: Blocked, row: usize, column: usize, instance: u32) u32 {
        assert(blocked.column[row][column] != Shape.absent);
        assert(instance < blocked.instance_count);
        return blocked.first_entry + @as(u32, blocked.column[row][column]) * blocked.instance_count + instance;
    }
};

/// The most elements of one call.
const part_len = 256;

/// The block of partials `g`, and `c` times `weight`. The
/// reference's column is minus the sum of the others, and its row too.
pub inline fn of(comptime F: type, g: [directions][directions]F.V, c: [directions][directions]F.V, weight: F.V) [rows][rows]F.V {
    var inner: [directions][directions]F.V = undefined;
    inline for (0..directions) |r| {
        inline for (0..directions) |k| inner[r][k] = g[r][k] + weight * c[r][k];
    }
    return bordered(F, inner);
}

/// A block from its terminals' entries but the reference's, whose row and column are minus the sums of the others.
pub inline fn bordered(comptime F: type, inner: [directions][directions]F.V) [rows][rows]F.V {
    var block: [rows][rows]F.V = undefined;
    inline for (0..directions) |r| {
        inline for (0..directions) |k| block[r][k] = inner[r][k];
        block[r][directions] = -((block[r][0] + block[r][1]) + block[r][2]);
    }
    inline for (0..rows) |k| block[directions][k] = -((block[0][k] + block[1][k]) + block[2][k]);
    return block;
}

/// Forms the blocks of elements `from .. end`, at most 256, of `blocked`
/// from their staged partials, at each lane's weight. Of a shape without inner nodes.
pub fn formRange(stage: *const Stage, blocked: *const Blocked, from: usize, end: usize, weights: []const f64, width: exec.Width) void {
    assert(end - from <= part_len);
    assert(weights.len == stage.lane_count and blocked.shape.node_count == 0);
    switch (width.built()) {
        inline else => |w| formAt(comptime w.lanes(), stage, blocked, from, end, weights),
    }
}

/// Forms the lines of elements `from .. end` of `blocked`: per terminal
/// `zero[0]` and each lane's weight times `zero[1]`, its current and its
/// charge at zero volts, as columns of the batch's elements.
pub fn formLines(stage: *const Stage, blocked: *const Blocked, zero: *const [2][directions][]const f64, from: usize, end: usize, weights: []const f64) void {
    for (blocked.line_column[0..directions], zero[0], zero[1]) |which, currents, charges| {
        const into = blocked.entries(stage, which, from) orelse continue;
        for (into[0 .. end - from], currents[from..end], charges[from..end], from..) |*line, current, charge, element| {
            line.* = current + weights[if (weights.len == 1) 0 else element % weights.len] * charge;
        }
    }
}

/// Forms the row entries of elements `from .. end` of `blocked` at the
/// terminals' potentials `at`, in the order of the shape's unknowns and
/// from element `from` on: each terminal's line at zero volts and its row of the block along
/// the voltages against the reference, and in the reference's row minus the sum of the others, with the inner nodes' past where it has any.
/// Reads neither partials nor staged currents and charges: half the numbers.
pub fn formRowsAlong(stage: *const Stage, blocked: *const Blocked, at: *const [rows][*]const f64, from: usize, end: usize, width: exec.Width) void {
    assert(end - from <= part_len);
    switch (width.built()) {
        inline else => |w| alongAt(comptime w.lanes(), stage, blocked, at, from, end),
    }
}

/// The row entries `volts` along a transistor's `line` at zero volts and its block's `slopes`.
pub inline fn along(comptime F: type, line: [directions]F.V, slopes: [directions][directions]F.V, volts: [directions]F.V) [rows]F.V {
    var entries: [rows]F.V = undefined;
    inline for (0..directions) |r| {
        entries[r] = line[r];
        inline for (0..directions) |k| entries[r] += slopes[r][k] * volts[k];
    }
    entries[directions] = -((entries[0] + entries[1]) + entries[2]);
    return entries;
}

/// The weights of the lanes of elements `first ..`, an element an instance in one lane.
pub inline fn laneWeights(comptime F: type, weights: []const f64, first: usize) F.V {
    if (weights.len == 1) return F.splat(weights[0]);
    var values: [F.width]f64 = undefined;
    inline for (&values, 0..) |*value, k| value.* = weights[(first + k) % weights.len];
    return F.load(&values, 0);
}

// ---- private ----

/// `formRange` at width `W`.
fn formAt(comptime W: usize, stage: *const Stage, blocked: *const Blocked, from: usize, end: usize, weights: []const f64) void {
    const nothing: [part_len]f64 = @splat(0);
    var partials: [2][directions][directions][*]const f64 = undefined;
    for (&partials, [2]*const [sides_max][sides_max]u8{ &blocked.shape.conductance, &blocked.shape.capacitance }) |*columns, plane| for (columns, plane[0..directions]) |*row, outputs| for (row, outputs[0..directions]) |*column, output| {
        column.* = if (output == Shape.absent) &nothing else staging.column(f64, stage.cells, blocked.first_cell, blocked.instance_count, output, stage.lane_count)[from..].ptr;
    };
    var into: [rows][rows]?[*]f64 = undefined;
    for (&into, blocked.column) |*row, columns| for (row, columns) |*column, which| {
        column.* = blocked.entries(stage, which, from);
    };
    const count = end - from;
    var element: usize = 0;
    while (element + W <= count) : (element += W) one(W, &partials, &into, weights, from, element);
    while (element < count) : (element += 1) one(1, &partials, &into, weights, from, element);
}

/// `W` elements from `element` past `from` on.
inline fn one(comptime W: usize, partials: *const [2][directions][directions][*]const f64, into: *const [rows][rows]?[*]f64, weights: []const f64, from: usize, element: usize) void {
    const F = core.lanes.Lanes(f64, W);
    var loaded: [2][directions][directions]F.V = undefined;
    inline for (0..2) |plane| inline for (0..directions) |r| inline for (0..directions) |k| {
        loaded[plane][r][k] = F.load(partials[plane][r][k][0 .. element + W], element);
    };
    const weight = laneWeights(F, weights, from + element);
    const block = of(F, loaded[0], loaded[1], weight);
    inline for (0..rows) |r| inline for (0..rows) |k| if (into[r][k]) |column| F.store(column[0 .. element + W], element, block[r][k]);
}

/// `formRowsAlong` at width `W`.
fn alongAt(comptime W: usize, stage: *const Stage, blocked: *const Blocked, at: *const [rows][*]const f64, from: usize, end: usize) void {
    const nothing: [part_len]f64 = @splat(0);
    var block: [directions][directions][*]const f64 = undefined;
    for (&block, blocked.column[0..directions]) |*row, columns| for (row, columns[0..directions]) |*column, which| {
        column.* = blocked.entries(stage, which, from) orelse &nothing;
    };
    var lines: [directions][*]const f64 = undefined;
    for (&lines, blocked.line_column[0..directions]) |*line, which| line.* = blocked.entries(stage, which, from) orelse &nothing;
    var into: [rows]?[*]f64 = undefined;
    for (&into, blocked.row_column) |*column, which| column.* = blocked.entries(stage, which, from);
    const past: ?[*]const f64 = blocked.entries(stage, blocked.line_column[directions], from);
    const count = end - from;
    var element: usize = 0;
    while (element + W <= count) : (element += W) oneAlong(W, &block, &lines, past, &into, at, element);
    while (element < count) : (element += 1) oneAlong(1, &block, &lines, past, &into, at, element);
}

inline fn oneAlong(comptime W: usize, block: *const [directions][directions][*]const f64, lines: *const [directions][*]const f64, past: ?[*]const f64, into: *const [rows]?[*]f64, at: *const [rows][*]const f64, element: usize) void {
    const F = core.lanes.Lanes(f64, W);
    const reference = F.load(at[directions][0 .. element + W], element);
    var volts: [directions]F.V = undefined;
    inline for (&volts, at[0..directions]) |*volt, column| volt.* = F.load(column[0 .. element + W], element) - reference;
    var line: [directions]F.V = undefined;
    var slopes: [directions][directions]F.V = undefined;
    inline for (0..directions) |r| {
        line[r] = F.load(lines[r][0 .. element + W], element);
        inline for (0..directions) |k| slopes[r][k] = F.load(block[r][k][0 .. element + W], element);
    }
    var entries = along(F, line, slopes, volts);
    if (past) |column| entries[directions] += F.load(column[0 .. element + W], element);
    inline for (into, entries) |target, entry| if (target) |column| F.store(column[0 .. element + W], element, entry);
}
