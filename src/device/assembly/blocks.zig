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
//! The blocks lie behind the staged cells (`Stage.padded`), so
//! that a pull map names their entries as it names a cell. They stand while no lane's
//! weight moves, since whoever evaluates a transistor writes its block
//! with it (`replay.zig`); told the weight ahead (`Stage.expect`), the same pass
//! forms them all when it has moved. What does not stand at an assembly `form`
//! makes there. Each way is one function of the same partials (`of`), so
//! the bytes do not depend on which it was, nor on the width or the workers.
//! Cites: the testbed's `ideas/a-timed.cpp` (`assemble`); docs/DECISIONS.md GA4.
//!
//! Contents:
//! - `pub const directions`, `pub const rows`, `pub const entry_count`: a transistor's shape, and the numbers it has here.
//! - `pub const Shape = struct`: where such a model's outputs sit among its staged ones.
//!     - `pub const absent`: one the card makes zero.
//!     - `pub fn of(batch: Batch) ?Shape`
//!     - `pub fn sourceOf(shape: Shape, row: usize, column: usize, charges: bool) ?Source`
//! - `pub const Source = struct`: a staged partial and which of its places an entry is.
//! - `pub const Blocked = struct`: the blocks of one batch.
//!     - `pub fn hasRow(blocked: Blocked, row: usize) bool`
//!     - `pub fn rowCell(blocked: Blocked, row: usize, instance: u32) u32`
//!     - `pub fn cell(blocked: Blocked, row: usize, column: usize, instance: u32) u32`
//!     - `pub inline fn put(blocked: *const Blocked, comptime F: type, stage: *const Stage, elements: *const [F.width]u32, block: [rows][rows]F.V) void`
//!     - `pub inline fn putRows(blocked: *const Blocked, comptime F: type, stage: *const Stage, elements: *const [F.width]u32, entries: [rows]F.V) void`
//! - `pub const Part = struct`, `pub fn partCount(blocked: []const Blocked, lane_count: u32) usize`, `pub fn cut(blocked: []const Blocked, lane_count: u32, parts: []Part) void`: the elements a worker takes at a time.
//! - `pub inline fn of(comptime F: type, g: [directions][directions]F.V, c: [directions][directions]F.V, weight: F.V) [rows][rows]F.V`
//! - `pub fn formRange(stage: *const Stage, blocked: *const Blocked, from: usize, end: usize, weights: []const f64, width: exec.Width) void`
//! - `pub fn formRows(stage: *const Stage, blocked: *const Blocked, from: usize, end: usize, weights: []const f64, width: exec.Width) void`
//! - `pub fn form(stage: Stage, weights: []const f64, pool: *exec.Pool, width: exec.Width) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const Stage = @import("stage.zig").Stage;
const turned = @import("turned.zig").turned;
const staging = device.staging;
const Batch = core.circuit.Batch;

/// The voltages a transistor's outputs depend on: its terminals against the reference.
pub const directions = 3;
/// Its terminals.
pub const rows = directions + 1;
/// The numbers an instance has here: its block, then its row entries.
pub const entry_count = rows * rows + rows;

/// Where a transistor model's outputs sit among its staged ones: per
/// direction its unknown; per row its current, its charge and their
/// partials, `absent` for one the card makes zero.
pub const Shape = struct {
    /// The unknown of each direction, then the reference.
    unknown: [rows]u8,
    current: [directions]u8,
    charge: [directions]u8,
    conductance: [directions][directions]u8,
    capacitance: [directions][directions]u8,

    /// An output the card makes zero, which is not staged.
    pub const absent = std.math.maxInt(u8);

    /// The shape of `batch`, or null for a model that has another: four
    /// terminals and no other unknown, every output a function of the
    /// voltages against the reference, and each current and charge of a terminal returned to the reference.
    pub fn of(batch: Batch) ?Shape {
        const kind = device.kindOf(batch);
        if (device.handWrittenOf(kind) != null) return null;
        const record = device.layoutOf(kind);
        if (record.unknown_count != rows or record.terminal_count != rows or record.floating != (1 << rows) - 1) return null;
        for (batch.merges, 0..) |root, unknown| if (root != unknown) return null;
        var shape: Shape = .{ .unknown = undefined, .current = @splat(absent), .charge = @splat(absent), .conductance = @splat(@splat(absent)), .capacitance = @splat(@splat(absent)) };
        shape.unknown[directions] = record.reference;
        var next: usize = 0;
        for (0..rows) |unknown| if (unknown != record.reference) {
            shape.unknown[next] = @intCast(unknown);
            next += 1;
        };
        for (record.outputs[0..record.linearize_count], 0..) |output, at| {
            const charged = output.plane == .q or output.plane == .c;
            const r = shape.directionOf(if (charged) rowOf(record, output.row) orelse return null else output.row) orelse return null;
            const place = switch (output.plane) {
                .f => &shape.current[r],
                .q => &shape.charge[r],
                .g => &shape.conductance[r][shape.directionOf(output.column) orelse return null],
                .c => &shape.capacitance[r][shape.directionOf(output.column) orelse return null],
            };
            if (place.* != absent) return null;
            place.* = @intCast(at);
        }
        return shape;
    }

    /// A partial that enters entry (`row`, `column`) of the block, of a
    /// charge only where `charges`; null for an entry none enters.
    pub fn sourceOf(shape: Shape, row: usize, column: usize, charges: bool) ?Source {
        const planes = [2]*const [directions][directions]u8{ &shape.conductance, &shape.capacitance };
        for (planes[0 .. 1 + @as(usize, @intFromBool(charges))]) |plane| {
            for (plane, 0..) |partials, r| for (partials, 0..) |output, k| {
                if (output == absent or (row != r and row != directions) or (column != k and column != directions)) continue;
                // `placesOf`: the terminal's row, then the reference's; in each the column, then the reference's.
                return .{ .output = output, .place = 2 * @as(u8, @intFromBool(row == directions)) + @intFromBool(column == directions) };
            };
        }
        return null;
    }

    fn directionOf(shape: Shape, unknown: u8) ?usize {
        return std.mem.findScalar(u8, shape.unknown[0..directions], unknown);
    }

    /// The one row the charge of `site` is stamped into and returned to the reference from, or null.
    fn rowOf(record: *const device.abi.Layout, site: u8) ?u8 {
        var into: ?u8 = null;
        var returned = false;
        for (record.q_stamps[0..record.q_stamp_count]) |stamp| {
            if (stamp.site != site) continue;
            if (stamp.minus) {
                if (returned or stamp.row != record.reference) return null;
                returned = true;
            } else {
                if (into != null) return null;
                into = stamp.row;
            }
        }
        return if (returned) into else null;
    }
};

/// Staged output `output`, and which of the places it enters (`assembly.placesOf`).
pub const Source = struct { output: u8, place: u8 };

/// The blocks of one batch, an instance's `entry_count` numbers side by side:
/// its 4 by 4 row by row, then its four row entries. The slots that read them
/// lie apart, so nothing is lost by it, and an instance is written in a few stores.
pub const Blocked = struct {
    shape: Shape,
    /// The batch, and its first staged cell.
    batch: u32,
    first_cell: u32,
    /// The first of its entries, numbered on from the staged cells and their zero.
    first_entry: u32,
    instance_count: u32,

    /// Whether row `row` has a current or a charge.
    pub fn hasRow(blocked: Blocked, row: usize) bool {
        const shape = &blocked.shape;
        if (row == directions) return blocked.hasRow(0) or blocked.hasRow(1) or blocked.hasRow(2);
        return shape.current[row] != Shape.absent or shape.charge[row] != Shape.absent;
    }

    /// The cell number of row `row`'s `f + w q` of `instance`.
    pub fn rowCell(blocked: Blocked, row: usize, instance: u32) u32 {
        assert(row < rows);
        return blocked.cell(rows, row, instance);
    }

    /// The cell number of entry (`row`, `column`) of `instance`; row 4 is that of the row entries.
    pub fn cell(blocked: Blocked, row: usize, column: usize, instance: u32) u32 {
        assert(row <= rows and column < rows);
        assert(instance < blocked.instance_count);
        return blocked.first_entry + instance * entry_count + @as(u32, @intCast(row * rows + column));
    }

    /// Writes the blocks of `elements`, a lane each.
    pub inline fn put(blocked: *const Blocked, comptime F: type, stage: *const Stage, elements: *const [F.width]u32, block: [rows][rows]F.V) void {
        blocked.store(F, 0, 8, stage, elements, block[0] ++ block[1]);
        blocked.store(F, 8, 8, stage, elements, block[2] ++ block[3]);
    }

    /// Writes the row entries of `elements`, a lane each.
    pub inline fn putRows(blocked: *const Blocked, comptime F: type, stage: *const Stage, elements: *const [F.width]u32, entries: [rows]F.V) void {
        blocked.store(F, rows * rows, rows, stage, elements, entries);
    }

    inline fn store(blocked: *const Blocked, comptime F: type, comptime first: u32, comptime count: u32, stage: *const Stage, elements: *const [F.width]u32, numbers: [count]F.V) void {
        const lanes = stage.lane_count;
        if (F.width > 1 and lanes == 1) {
            const own = turned(f64, count, F.width, numbers);
            inline for (elements, own) |element, all| stage.pulled[blocked.first_entry + @as(usize, element) * entry_count + first ..][0..count].* = all;
            return;
        }
        inline for (elements, 0..) |element, k| inline for (numbers, 0..) |number, at| {
            const entry = blocked.first_entry + @as(usize, element / lanes) * entry_count + first + at;
            stage.pulled[core.lanes.laneIndex(entry, element % lanes, lanes)] = F.lane(number, k);
        };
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
    switch (width) {
        inline else => |w| formAt(comptime w.lanes(), stage, blocked, from, end, weights),
    }
}

/// Forms the row entries of elements `from .. end` of `blocked`: each
/// terminal's staged current and each lane's weight times its charge, and in
/// the reference's row minus the sum of the others.
pub fn formRows(stage: *const Stage, blocked: *const Blocked, from: usize, end: usize, weights: []const f64, width: exec.Width) void {
    assert(end - from <= part_len);
    assert(weights.len == stage.lane_count);
    switch (width) {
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
    const nothing: [part_len]f64 = @splat(0);
    var partials: [2][directions][directions][*]const f64 = undefined;
    for (&partials, [2]*const [directions][directions]u8{ &blocked.shape.conductance, &blocked.shape.capacitance }) |*columns, plane| for (columns, plane) |*row, outputs| for (row, outputs) |*column, output| {
        column.* = if (output == Shape.absent) &nothing else staging.column(f64, stage.cells, blocked.first_cell, blocked.instance_count, output, stage.lane_count)[from..].ptr;
    };
    const count = end - from;
    var element: usize = 0;
    while (element + W <= count) : (element += W) one(W, stage, blocked, &partials, weights, from, element);
    while (element < count) : (element += 1) one(1, stage, blocked, &partials, weights, from, element);
}

/// `W` elements from `element` past `from` on.
inline fn one(comptime W: usize, stage: *const Stage, blocked: *const Blocked, partials: *const [2][directions][directions][*]const f64, weights: []const f64, from: usize, element: usize) void {
    const F = core.lanes.Lanes(f64, W);
    var loaded: [2][directions][directions]F.V = undefined;
    inline for (0..2) |plane| inline for (0..directions) |r| inline for (0..directions) |k| {
        loaded[plane][r][k] = F.load(partials[plane][r][k][0 .. element + W], element);
    };
    const weight = laneWeights(F, weights, from + element);
    blocked.put(F, stage, &numbered(W, from + element), of(F, loaded[0], loaded[1], weight));
}

/// `formRows` at width `W`.
fn rowsAt(comptime W: usize, stage: *const Stage, blocked: *const Blocked, from: usize, end: usize, weights: []const f64) void {
    const nothing: [part_len]f64 = @splat(0);
    var staged: [2][directions][*]const f64 = undefined;
    for (&staged, [2]*const [directions]u8{ &blocked.shape.current, &blocked.shape.charge }) |*columns, outputs| for (columns, outputs) |*column, output| {
        column.* = if (output == Shape.absent) &nothing else staging.column(f64, stage.cells, blocked.first_cell, blocked.instance_count, output, stage.lane_count)[from..].ptr;
    };
    const count = end - from;
    var element: usize = 0;
    while (element + W <= count) : (element += W) oneRow(W, stage, blocked, &staged, weights, from, element);
    while (element < count) : (element += 1) oneRow(1, stage, blocked, &staged, weights, from, element);
}

/// The row entries of `W` elements from `element` past `from` on.
inline fn oneRow(comptime W: usize, stage: *const Stage, blocked: *const Blocked, staged: *const [2][directions][*]const f64, weights: []const f64, from: usize, element: usize) void {
    const F = core.lanes.Lanes(f64, W);
    const weight = laneWeights(F, weights, from + element);
    var entries: [rows]F.V = undefined;
    inline for (0..directions) |r| entries[r] = F.load(staged[0][r][0 .. element + W], element) + weight * F.load(staged[1][r][0 .. element + W], element);
    entries[directions] = -((entries[0] + entries[1]) + entries[2]);
    blocked.putRows(F, stage, &numbered(W, from + element), entries);
}

/// The elements `first ..`, one a lane.
inline fn numbered(comptime W: usize, first: usize) [W]u32 {
    var elements: [W]u32 = undefined;
    inline for (&elements, 0..) |*element, k| element.* = @intCast(first + k);
    return elements;
}

/// The weights of the lanes of elements `first ..`, an element an instance in one lane.
inline fn laneWeights(comptime F: type, weights: []const f64, first: usize) F.V {
    if (weights.len == 1) return F.splat(weights[0]);
    var values: [F.width]f64 = undefined;
    inline for (&values, 0..) |*value, k| value.* = weights[(first + k) % weights.len];
    return F.load(&values, 0);
}
