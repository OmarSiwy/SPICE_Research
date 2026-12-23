//! Each transistor's own block of the Newton matrix: the staged partials of
//! a batch and each lane's weight in; per instance the 4 by 4 of `G + w C`
//! over its terminals, the reference's row and column among them, and for a
//! stage that replays its four row entries `f + w q`, out. A
//! partial enters four slots, so the 18 partials of a BSIM4 are up to 72
//! terms of the matrix's sums; its block is at most 16. The block is one
//! instance's alone: nothing is summed over instances here.
//!
//! Only a stage that replays has them (`Stage.init`). Its assembly may then
//! read them, where its tables say that is less work than reading the
//! partials (`charge_flux_mna.System.replayed`): formed in every iteration from
//! partials that lie in the third cache they cost more than they save.
//!
//! The blocks lie behind the staged cells (`Stage.padded`), a column an entry, so
//! that a pull map names them as it names a cell. They stand while no lane's
//! weight moves, since whoever evaluates a transistor writes its block
//! with it (`replay.zig`); told the weight ahead (`Stage.expect`), the same pass
//! forms them all when it has moved. What does not stand at an assembly `form`
//! makes there. Each way is one function of the same partials (`of`), so
//! the bytes do not depend on which it was, nor on the width or the workers.
//! Cites: the testbed's `ideas/a-timed.cpp` (`assemble`); docs/DECISIONS.md GA4.
//!
//! Contents:
//! - `pub const directions`, `pub const rows`: a transistor's shape.
//! - `pub const Blocked = struct`: the blocks of one batch.
//!     - `pub fn init(shape: Shape, batch: u32, first_cell: u32, first_entry: u32, instance_count: u32) Blocked`
//!     - `pub fn hasRow(blocked: Blocked, row: usize) bool`
//!     - `pub fn rowCell(blocked: Blocked, row: usize, instance: u32) u32`
//!     - `pub fn cell(blocked: Blocked, row: usize, column: usize, instance: u32) u32`
//! - `pub const Part = struct`, `pub fn partCount(blocked: []const Blocked, lane_count: u32) usize`, `pub fn cut(blocked: []const Blocked, lane_count: u32, parts: []Part) void`: the elements a worker takes at a time.
//! - `pub inline fn of(comptime F: type, g: [directions][directions]F.V, c: [directions][directions]F.V, weight: F.V) [rows][rows]F.V`
//! - `pub fn formRange(stage: *const Stage, blocked: *const Blocked, from: usize, end: usize, weights: []const f64, width: exec.Width) void`
//! - `pub fn formRows(stage: *const Stage, blocked: *const Blocked, from: usize, end: usize, weights: []const f64, width: exec.Width) void`
//! - `pub fn form(stage: Stage, weights: []const f64, pool: *exec.Pool, width: exec.Width) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const staging = @import("device").staging;
const Stage = @import("stage.zig").Stage;
const Shape = @import("kept_shape.zig").Shape;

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
    /// The first of its entries, numbered on from the staged cells and their zero.
    first_entry: u32,
    instance_count: u32,
    /// The column of each entry, `Shape.absent` for one that no partial enters.
    column: [rows][rows]u8,
    /// The column of each row's `f + w q`, `Shape.absent` for a row without either.
    row_column: [rows]u8,
    column_count: u8,

    /// The blocks of batch `batch` of `shape`, whose entries begin at cell number `first_entry`.
    pub fn init(shape: Shape, batch: u32, first_cell: u32, first_entry: u32, instance_count: u32) Blocked {
        var blocked: Blocked = .{ .shape = shape, .batch = batch, .first_cell = first_cell, .first_entry = first_entry, .instance_count = instance_count, .column = @splat(@splat(Shape.absent)), .row_column = @splat(Shape.absent), .column_count = 0 };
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
        return blocked;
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

/// Elements `from .. end`, instances times lanes, of `blocked[of]`.
pub const Part = struct { of: u32, from: u32, end: u32 };

const Context = struct {
    stage: *const Stage,
    weights: []const f64,
    /// Whether the blocks of the batches that replay hold these weights already.
    stand: bool,
    width: exec.Width,

    fn part(context: *const Context, index: u32, _: u32) void {
        const stage = context.stage;
        const at = stage.block_parts[index];
        const blocked = &stage.blocked[at.of];
        if (context.stand and stage.kept.?.replays(blocked.batch)) return;
        formRange(stage, blocked, at.from, at.end, context.weights, context.width);
        formRows(stage, blocked, at.from, at.end, context.weights, context.width);
    }
};

/// The most elements of one part.
const part_len = 256;

/// The parts `cut` makes.
pub fn partCount(blocked: []const Blocked, lane_count: u32) usize {
    var count: usize = 0;
    for (blocked) |each| count += @divCeil(@as(usize, each.instance_count) * lane_count, part_len);
    return count;
}

/// Cuts the elements of `blocked` into `parts`, `partCount` of them.
pub fn cut(blocked: []const Blocked, lane_count: u32, parts: []Part) void {
    var next: usize = 0;
    for (blocked, 0..) |each, of_| {
        const elements = each.instance_count * lane_count;
        var from: u32 = 0;
        while (from < elements) : (from += part_len) {
            parts[next] = .{ .of = @intCast(of_), .from = from, .end = @min(elements, from + part_len) };
            next += 1;
        }
    }
    assert(next == parts.len);
}

/// The block of partials `g`, and `c` times `weight`. The
/// reference's column is minus the sum of the others, and its row too.
pub inline fn of(comptime F: type, g: [directions][directions]F.V, c: [directions][directions]F.V, weight: F.V) [rows][rows]F.V {
    var block: [rows][rows]F.V = undefined;
    inline for (0..directions) |r| {
        inline for (0..directions) |k| block[r][k] = g[r][k] + weight * c[r][k];
        block[r][directions] = -((block[r][0] + block[r][1]) + block[r][2]);
    }
    inline for (0..rows) |k| block[directions][k] = -((block[0][k] + block[1][k]) + block[2][k]);
    return block;
}

/// Forms the blocks of elements `from .. end`, at most 256, of `blocked`
/// from their staged partials, at each lane's weight.
pub fn formRange(stage: *const Stage, blocked: *const Blocked, from: usize, end: usize, weights: []const f64, width: exec.Width) void {
    assert(end - from <= part_len);
    assert(weights.len == stage.lane_count);
    switch (width.built()) {
        inline else => |w| formAt(comptime w.lanes(), stage, blocked, from, end, weights),
    }
}

/// Forms the row entries of elements `from .. end` of `blocked`: each
/// terminal's staged current and each lane's weight times its charge, and in
/// the reference's row minus the sum of the others.
pub fn formRows(stage: *const Stage, blocked: *const Blocked, from: usize, end: usize, weights: []const f64, width: exec.Width) void {
    assert(end - from <= part_len);
    assert(weights.len == stage.lane_count);
    switch (width.built()) {
        inline else => |w| rowsAt(comptime w.lanes(), stage, blocked, from, end, weights),
    }
}

/// Forms what does not stand of the blocks and row entries of `stage`, which
/// replays, at each lane's `weights`. Allocates nothing. Asserts one weight a lane.
pub fn form(stage: Stage, weights: []const f64, pool: *exec.Pool, width: exec.Width) void {
    assert(stage.kept != null);
    assert(weights.len == stage.lane_count);
    const context: Context = .{ .stage = &stage, .weights = weights, .stand = std.mem.eql(f64, weights, stage.block_weights), .width = width };
    pool.run(@intCast(stage.block_parts.len), &context, Context.part);
    @memcpy(stage.block_weights, weights);
}

// ---- private ----

/// `formRange` at width `W`.
fn formAt(comptime W: usize, stage: *const Stage, blocked: *const Blocked, from: usize, end: usize, weights: []const f64) void {
    const elements = @as(usize, blocked.instance_count) * stage.lane_count;
    const nothing: [part_len]f64 = @splat(0);
    var partials: [2][directions][directions][*]const f64 = undefined;
    for (&partials, [2]*const [directions][directions]u8{ &blocked.shape.conductance, &blocked.shape.capacitance }) |*columns, plane| for (columns, plane) |*row, outputs| for (row, outputs) |*column, output| {
        column.* = if (output == Shape.absent) &nothing else staging.column(f64, stage.cells, blocked.first_cell, blocked.instance_count, output, stage.lane_count)[from..].ptr;
    };
    var into: [rows][rows]?[*]f64 = undefined;
    for (&into, blocked.column) |*row, columns| for (row, columns) |*column, which| {
        column.* = if (which == Shape.absent) null else stage.padded()[@as(usize, blocked.first_entry) * stage.lane_count + which * elements + from ..].ptr;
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

/// `formRows` at width `W`.
fn rowsAt(comptime W: usize, stage: *const Stage, blocked: *const Blocked, from: usize, end: usize, weights: []const f64) void {
    const elements = @as(usize, blocked.instance_count) * stage.lane_count;
    const nothing: [part_len]f64 = @splat(0);
    var staged: [2][directions][*]const f64 = undefined;
    for (&staged, [2]*const [directions]u8{ &blocked.shape.current, &blocked.shape.charge }) |*columns, outputs| for (columns, outputs) |*column, output| {
        column.* = if (output == Shape.absent) &nothing else staging.column(f64, stage.cells, blocked.first_cell, blocked.instance_count, output, stage.lane_count)[from..].ptr;
    };
    var into: [rows]?[*]f64 = undefined;
    for (&into, blocked.row_column) |*column, which| {
        column.* = if (which == Shape.absent) null else stage.padded()[@as(usize, blocked.first_entry) * stage.lane_count + which * elements + from ..].ptr;
    }
    const count = end - from;
    var element: usize = 0;
    while (element + W <= count) : (element += W) oneRow(W, &staged, &into, weights, from, element);
    while (element < count) : (element += 1) oneRow(1, &staged, &into, weights, from, element);
}

/// The row entries of `W` elements from `element` past `from` on.
inline fn oneRow(comptime W: usize, staged: *const [2][directions][*]const f64, into: *const [rows]?[*]f64, weights: []const f64, from: usize, element: usize) void {
    const F = core.lanes.Lanes(f64, W);
    const weight = laneWeights(F, weights, from + element);
    var entries: [rows]F.V = undefined;
    inline for (0..directions) |r| entries[r] = F.load(staged[0][r][0 .. element + W], element) + weight * F.load(staged[1][r][0 .. element + W], element);
    entries[directions] = -((entries[0] + entries[1]) + entries[2]);
    inline for (into, entries) |target, entry| if (target) |column| F.store(column[0 .. element + W], element, entry);
}

/// The weights of the lanes of elements `first ..`, an element an instance in one lane.
inline fn laneWeights(comptime F: type, weights: []const f64, first: usize) F.V {
    if (weights.len == 1) return F.splat(weights[0]);
    var values: [F.width]f64 = undefined;
    inline for (&values, 0..) |*value, k| value.* = weights[(first + k) % weights.len];
    return F.load(&values, 0);
}
