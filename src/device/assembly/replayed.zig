//! What replay on a budget keeps for one lane batch (`replay.zig`): the
//! circuit's batches in; per transistor of those that replay, the point it was
//! evaluated at, its lines and what it has shown of its curvature, and the
//! lists by which the awake ones are collected and dealt, out. One column a
//! quantity for what every transistor reads each iteration; what only an
//! evaluated one reads lies together, a transistor's own.
//! Cites: docs/DECISIONS.md RB1 to RB4 and RB8.
//!
//! Contents:
//! - `pub const Kept = struct`
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: Layout, lane_count: u32, worker_count: u32) Allocator.Error!Kept`
//!     - `pub fn deinit(kept: *Kept, gpa: Allocator) void`
//!     - `pub fn replays(kept: Kept, index: usize) bool`
//!     - `pub fn list(kept: *Kept, index: usize) void`
//!     - `pub fn collect(kept: *Kept) u32`
//!     - `pub fn recordOf(kept: *const Kept, index: usize, element: usize) []f64`
//!     - `pub fn column(kept: Kept, of: Column) []f64`
//! - `pub const block_len`, `pub const pack`: how many elements are tested, and evaluated, at a time.
//! - `pub const Column = enum(u8)`, `pub const Block = struct`, `pub const Awake`, `pub const Pack = struct`, `pub const Shown`: what the planes hold.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const solver = @import("solver");
const Shape = @import("kept_shape.zig").Shape;
const Made = @import("made.zig").Made;
const Layout = @import("stage.zig").Layout;
const budget = solver.nonlinear.budget;
const Circuit = core.circuit.Circuit;
const directions = budget.directions;
const rows = budget.rows;

/// What replay keeps for one lane batch. A replaying batch has its elements
/// at `first[batch]..` of every plane here.
pub const Kept = struct {
    /// The run's tolerances; set before the first `linearize`.
    rule: ?budget.Rule = null,
    /// Per batch: where its elements start, or `none` for one evaluated whole.
    first: []u32,
    shapes: []Shape,
    /// Elements of all replaying batches together: the length of a column.
    count: u32,
    /// Per element, a column a quantity (`Column`): what the test and the carry read.
    hot: []f64,
    /// Per element what it has shown of its curvature, read and written only
    /// with its evaluation.
    shown: []Shown,
    /// Per element which of its terminals are ground, a bit each in the order of `Shape.unknown`; none of a model that keeps ngspice's tolerance there (`Shape.sparesGround`).
    grounded: []u8,
    /// Of the batches closed over their inner nodes, a record an element (`closed_replay.zig`): where each batch's begin, and their length.
    records: []align(64) f64,
    first_record: []usize,
    record_len: []u32,
    /// The iterate of the last `linearize`, a plane of the unknowns: every element's previous point but where a limiter moved it from there. Then it is in
    /// `Stage.limited` and the element has its bit in `moved[1]`; `moved[0]` are those that this one moves, and `any_moved` whether the last one did.
    last: []f64,
    moved: [2][]u64,
    any_moved: bool,
    /// The blocks of all replaying batches, in batch order, and the elements each found awake in the last `linearize`, a number a lane.
    blocks: []Block,
    found: []u32,
    /// Per block, which are awake. Those that lie `pack` side by side stay where they are; the others' numbers, ascending, are in `awake`: a
    /// block's from its first element's place on, once collected a batch's from its own. And the packs of both.
    standing: []Awake,
    awake: []u32,
    packs: []Pack,
    /// Per worker, the columns of one pack.
    scratch: []align(64) f64,
    pointers: [][*]f64,
    made: []Made,
    columns_max: usize,
    /// Per lane, the elements evaluated since its number was last set to zero.
    evaluations: []u64,

    /// Allocates the planes for `circuit` at `lane_count` lanes, no element
    /// evaluated yet. Caller owns them and must `deinit` them with `gpa`.
    pub fn init(gpa: Allocator, circuit: *const Circuit, layout: Layout, lane_count: u32, worker_count: u32) Allocator.Error!Kept {
        assert(lane_count >= 1);
        assert(worker_count >= 1);
        var kept: Kept = undefined;
        kept.rule = null;
        kept.first = try gpa.alloc(u32, circuit.batches.len);
        errdefer gpa.free(kept.first);
        kept.shapes = try gpa.alloc(Shape, circuit.batches.len);
        errdefer gpa.free(kept.shapes);
        var count: u32 = 0;
        var block_count: usize = 0;
        kept.columns_max = 0;
        for (circuit.batches, kept.first, kept.shapes, 0..) |batch, *first, *shape, index| {
            first.* = none;
            shape.* = Shape.of(batch) orelse continue;
            // One with inner nodes replays where they left the matrix: then its terminals alone say when it wakes.
            if (!shape.judged(batch) or (shape.node_count > 0 and layout.closedOf(index) == null)) continue;
            first.* = count;
            const elements = batch.instance_count * lane_count;
            count += elements;
            block_count += @divCeil(elements, block_len);
            const record = device.layoutOf(device.kindOf(batch));
            kept.columns_max = @max(kept.columns_max, 2 * @as(usize, record.unknown_count) + record.field_count + record.linearize_count);
        }
        assert(layout.offsets.len == circuit.batches.len);
        kept.count = count;
        kept.hot = try gpa.alloc(f64, @as(usize, count) * @typeInfo(Column).@"enum".field_names.len);
        errdefer gpa.free(kept.hot);
        kept.shown = try gpa.alloc(Shown, count);
        errdefer gpa.free(kept.shown);
        kept.grounded = try gpa.alloc(u8, count);
        errdefer gpa.free(kept.grounded);
        for (circuit.batches, kept.first, kept.shapes, layout.offsets) |batch, first, shape, offsets| if (first != none) {
            const spares = Shape.sparesGround(batch);
            for (kept.grounded[first..][0 .. offsets.instance_count * lane_count], 0..) |*bits, element| {
                bits.* = 0;
                for (shape.unknown[0..rows], 0..) |unknown, r| {
                    const entry = layout.entries[offsets.first_unknown + unknown * offsets.instance_count + element / lane_count];
                    bits.* |= @as(u8, @intFromBool(spares and entry == layout.entry_count - 1)) << @intCast(r);
                }
            }
        };
        kept.first_record = try gpa.alloc(usize, circuit.batches.len);
        errdefer gpa.free(kept.first_record);
        kept.record_len = try gpa.alloc(u32, circuit.batches.len);
        errdefer gpa.free(kept.record_len);
        var record_count: usize = 0;
        for (circuit.batches, kept.first, kept.shapes, layout.staged, kept.first_record, kept.record_len) |batch, first, shape, staged, *first_record, *len| {
            first_record.* = record_count;
            len.* = if (first == none or shape.node_count == 0) 0 else @intCast(std.mem.alignForward(usize, staged.outputs.len + shape.node_count, 8));
            record_count += @as(usize, len.*) * batch.instance_count * lane_count;
        }
        kept.records = try gpa.alignedAlloc(f64, .@"64", record_count);
        errdefer gpa.free(kept.records);
        @memset(kept.records, 0);
        kept.last = try gpa.alloc(f64, @as(usize, layout.entry_count) * lane_count);
        errdefer gpa.free(kept.last);
        kept.moved[0] = try gpa.alloc(u64, count / 64 + 1);
        errdefer gpa.free(kept.moved[0]);
        kept.moved[1] = try gpa.alloc(u64, count / 64 + 1);
        errdefer gpa.free(kept.moved[1]);
        kept.found = try gpa.alloc(u32, block_count * lane_count);
        errdefer gpa.free(kept.found);
        kept.evaluations = try gpa.alloc(u64, lane_count);
        errdefer gpa.free(kept.evaluations);
        @memset(kept.evaluations, 0);
        kept.blocks = try gpa.alloc(Block, block_count);
        errdefer gpa.free(kept.blocks);
        var next: usize = 0;
        for (circuit.batches, kept.first, 0..) |batch, first, index| {
            if (first == none) continue;
            const elements = batch.instance_count * lane_count;
            var from: u32 = 0;
            while (from < elements) : (from += block_len) {
                kept.blocks[next] = .{ .batch = @intCast(index), .from = from, .end = @min(elements, from + block_len) };
                next += 1;
            }
        }
        assert(next == block_count);
        kept.awake = try gpa.alloc(u32, count);
        errdefer gpa.free(kept.awake);
        kept.standing = try gpa.alloc(Awake, block_count);
        errdefer gpa.free(kept.standing);
        kept.packs = try gpa.alloc(Pack, block_count * (block_len / pack));
        errdefer gpa.free(kept.packs);
        kept.scratch = try gpa.alignedAlloc(f64, .@"64", kept.columns_max * pack * worker_count);
        errdefer gpa.free(kept.scratch);
        kept.pointers = try gpa.alloc([*]f64, kept.columns_max * worker_count);
        errdefer gpa.free(kept.pointers);
        kept.made = try gpa.alloc(Made, worker_count);
        // Far from everywhere, so that the first test wakes every element, and its first evaluation teaches nothing.
        @memset(kept.hot, 0);
        for ([_]Column{ .at_0, .at_1, .at_2 }) |at| @memset(kept.column(at), 1e30);
        for ([_]Column{ .travelled_0, .travelled_1, .travelled_2 }) |travelled| @memset(kept.column(travelled), budget.unknown_travel);
        @memset(kept.shown, @splat(@splat(0)));
        return kept;
    }

    /// Frees the planes with the `gpa` they were allocated from.
    pub fn deinit(kept: *Kept, gpa: Allocator) void {
        for (kept.moved) |bits| gpa.free(bits);
        inline for (.{ "first", "shapes", "hot", "shown", "grounded", "records", "first_record", "record_len", "last", "awake", "standing", "found", "evaluations", "blocks", "packs", "scratch", "pointers", "made" }) |name| gpa.free(@field(kept, name));
        kept.* = undefined;
    }

    /// Whether batch `index` replays; one that does not is evaluated whole.
    pub fn replays(kept: Kept, index: usize) bool {
        return kept.first[index] != none;
    }

    /// Lists the awake elements of block `index`, but for whole packs of them.
    pub fn list(kept: *Kept, index: usize) void {
        const block = kept.blocks[index];
        const into = kept.awake[kept.first[block.batch] + block.from ..];
        var count: usize = 0;
        for (kept.standing[index], 0..) |which, k| {
            var left = if (which == all) 0 else which;
            while (left != 0) : (left &= left - 1) {
                into[count] = @intCast(block.from + pack * k + @ctz(left));
                count += 1;
            }
        }
    }

    /// Moves each batch's listed elements together and cuts them into packs, whose number it returns with the whole ones'.
    pub fn collect(kept: *Kept) u32 {
        var packs: u32 = 0;
        var filled: u32 = 0;
        for (kept.blocks, kept.standing, 0..) |block, standing, index| {
            if (block.from == 0) filled = 0;
            var count: u32 = 0;
            for (standing, 0..) |which, k| if (which == all) {
                const from: u32 = @intCast(block.from + pack * k);
                kept.packs[packs] = .{ .batch = block.batch, .from = from, .end = from + pack, .whole = true };
                packs += 1;
            } else {
                count += @popCount(which);
            };
            const own = kept.awake[kept.first[block.batch]..];
            std.mem.copyForwards(u32, own[filled..][0..count], own[block.from..][0..count]);
            filled += count;
            if (index + 1 < kept.blocks.len and kept.blocks[index + 1].batch == block.batch) continue;
            var from: u32 = 0;
            while (from < filled) : (from += pack) {
                kept.packs[packs] = .{ .batch = block.batch, .from = from, .end = @min(filled, from + pack), .whole = false };
                packs += 1;
            }
        }
        return packs;
    }

    /// The record of element `element` of batch `index`, which is closed over its inner nodes.
    pub fn recordOf(kept: *const Kept, index: usize, element: usize) []f64 {
        const len: usize = kept.record_len[index];
        assert(len > 0);
        return kept.records[kept.first_record[index] + element * len ..][0..len];
    }

    /// The plane of quantity `of`, an entry an element of every replaying batch.
    pub fn column(kept: Kept, of: Column) []f64 {
        return kept.hot[@as(usize, @backingInt(of)) * kept.count ..][0..kept.count];
    }
};

/// The most elements of one block: some 10 to 25 us of work, and its terminal voltages lie in the first cache.
pub const block_len = 256;
/// Elements evaluated together: whole vectors of the widest width, their columns in the first cache.
pub const pack = 64;

/// The columns of `Kept.hot`: the terminals' voltages against the reference
/// where the element was evaluated, the weight and the travel of each
/// direction, and the currents and charges of its lines at zero volts.
pub const Column = enum(u8) {
    at_0,
    at_1,
    at_2,
    weight_0,
    weight_1,
    weight_2,
    travelled_0,
    travelled_1,
    travelled_2,
    current_0,
    current_1,
    current_2,
    charge_0,
    charge_1,
    charge_2,
    /// Of one closed over its inner nodes, whose lines lie in its record: how far those stand beside where they would follow.
    lag,

    /// Column `k` of the quantity `name`.
    pub fn of(comptime name: []const u8, k: usize) Column {
        const first: usize = @backingInt(@field(Column, name ++ "_0"));
        assert(k < directions);
        return @fromBackingInt(@intCast(first + k));
    }
};

/// Elements `from .. end` of one batch: what a worker tests at a time.
pub const Block = struct { batch: u32, from: u32, end: u32 };

/// Which elements of a block are awake, a bit each.
pub const Awake = [block_len / pack]u64;

/// What a worker evaluates at a time: elements `from .. end` of one batch, or of its listed ones.
pub const Pack = struct { batch: u32, from: u32, end: u32, whole: bool };

/// What an element has shown of its curvature, in half the bits: a vector a
/// direction, its rows' currents, then their charges. Eight elements' vectors
/// turn into eight quantities' lanes and back (`turned`), where one number
/// at a time cost as much as the evaluation.
pub const Shown = [directions]@Vector(2 * rows, f32);

/// A whole pack of a block awake.
const all = std.math.maxInt(u64);

/// Where the elements start of a batch that is evaluated whole.
const none = std.math.maxInt(u32);

comptime {
    assert(@sizeOf(Shown) == 96);
    assert(pack == @bitSizeOf(u64) and block_len % pack == 0);
}
