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
//!     - `pub fn collect(kept: *Kept, lanes: u32) u32`
//!     - `pub fn column(kept: Kept, index: usize, elements: usize, of: Quantity, side: usize) []f64`
//! - `pub const block_len`, `pub const pack`: how many elements are tested, and evaluated, at a time.
//! - `pub const Quantity = enum(u8)`, `pub const Block = struct`, `pub fn Shown(comptime sides: usize) type`: what the planes hold.
//! - `pub fn eights(sides: usize) usize`: the vectors of a direction of `Shown`.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const solver = @import("solver");
const Shape = @import("kept_shape.zig").Shape;
const Layout = @import("stage.zig").Layout;
const budget = solver.nonlinear.budget;
const Circuit = core.circuit.Circuit;
const directions = budget.directions;

/// What replay keeps for one lane batch.
pub const Kept = struct {
    /// The run's tolerances; set before the first `linearize`.
    rule: ?budget.Rule = null,
    /// Per batch: where its elements start in `awake`, or `none` for one evaluated whole; and where its columns start in `hot` and `shown`.
    first: []u32,
    first_hot: []usize,
    first_shown: []usize,
    shapes: []Shape,
    /// Batch by batch, a column a quantity and side (`Quantity`): what the test and the carry read.
    hot: []f64,
    /// Batch by batch and per element (`Shown`) what it has shown of its curvature, read and written only
    /// with its evaluation.
    shown: []align(64) f32,
    /// The blocks of all replaying batches, in batch order, and the elements each found awake in the last `linearize`, a number a lane.
    blocks: []Block,
    found: []u32,
    /// The elements to evaluate, ascending: a block's from its first element's place on, once collected a batch's from its own; and the packs of them.
    awake: []u32,
    packs: []Block,
    /// Per worker, the columns of one pack.
    scratch: []align(64) f64,
    pointers: [][*]f64,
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
        kept.first_hot = try gpa.alloc(usize, circuit.batches.len);
        errdefer gpa.free(kept.first_hot);
        kept.first_shown = try gpa.alloc(usize, circuit.batches.len);
        errdefer gpa.free(kept.first_shown);
        var count: u32 = 0;
        var hot_count: usize = 0;
        var shown_count: usize = 0;
        var block_count: usize = 0;
        kept.columns_max = 0;
        for (circuit.batches, kept.first, kept.first_hot, kept.first_shown, kept.shapes) |batch, *first, *first_hot, *first_shown, *shape| {
            first.* = none;
            shape.* = Shape.of(batch) orelse continue;
            if (!Shape.judged(batch)) continue;
            first.* = count;
            first_hot.* = hot_count;
            first_shown.* = shown_count;
            const elements = batch.instance_count * lane_count;
            count += elements;
            hot_count += quantities * shape.sides() * elements;
            shown_count += std.mem.alignForward(usize, shape.sides() * 8 * eights(shape.sides()) * elements, 16);
            block_count += @divCeil(elements, block_len);
            const record = device.layoutOf(device.kindOf(batch));
            kept.columns_max = @max(kept.columns_max, 2 * @as(usize, record.unknown_count) + record.field_count + record.linearize_count);
        }
        assert(layout.offsets.len == circuit.batches.len);
        kept.hot = try gpa.alloc(f64, hot_count);
        errdefer gpa.free(kept.hot);
        kept.shown = try gpa.alignedAlloc(f32, .@"64", shown_count);
        errdefer gpa.free(kept.shown);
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
        kept.packs = try gpa.alloc(Block, block_count * (block_len / pack));
        errdefer gpa.free(kept.packs);
        kept.scratch = try gpa.alignedAlloc(f64, .@"64", kept.columns_max * pack * worker_count);
        errdefer gpa.free(kept.scratch);
        kept.pointers = try gpa.alloc([*]f64, kept.columns_max * worker_count);
        // Far from everywhere, so that the first test wakes every element, and its first evaluation teaches nothing.
        @memset(kept.hot, 0);
        for (circuit.batches, kept.first, kept.shapes, 0..) |batch, first, shape, index| if (first != none) for (0..shape.sides()) |side| {
            @memset(kept.column(index, batch.instance_count * lane_count, .at, side), 1e30);
            @memset(kept.column(index, batch.instance_count * lane_count, .travelled, side), budget.unknown_travel);
        };
        @memset(kept.shown, 0);
        return kept;
    }

    /// Frees the planes with the `gpa` they were allocated from.
    pub fn deinit(kept: *Kept, gpa: Allocator) void {
        inline for (.{ "first", "first_hot", "first_shown", "shapes", "hot", "shown", "awake", "found", "evaluations", "blocks", "packs", "scratch", "pointers" }) |name| gpa.free(@field(kept, name));
        kept.* = undefined;
    }

    /// Whether batch `index` replays; one that does not is evaluated whole.
    pub fn replays(kept: Kept, index: usize) bool {
        return kept.first[index] != none;
    }

    /// Moves each batch's awake elements together and cuts them into packs, whose number it returns.
    pub fn collect(kept: *Kept, lanes: u32) u32 {
        var packs: u32 = 0;
        var filled: u32 = 0;
        for (kept.blocks, 0..) |block, index| {
            if (block.from == 0) filled = 0;
            var count: u32 = 0;
            for (kept.found[index * lanes ..][0..lanes]) |found| count += found;
            const own = kept.awake[kept.first[block.batch]..];
            std.mem.copyForwards(u32, own[filled..][0..count], own[block.from..][0..count]);
            filled += count;
            if (index + 1 < kept.blocks.len and kept.blocks[index + 1].batch == block.batch) continue;
            var from: u32 = 0;
            while (from < filled) : (from += pack) {
                kept.packs[packs] = .{ .batch = block.batch, .from = from, .end = @min(filled, from + pack) };
                packs += 1;
            }
        }
        return packs;
    }

    /// Quantity `of` along or into side `side` of batch `index`, which replays and has `elements` elements: one each.
    pub fn column(kept: Kept, index: usize, elements: usize, of: Quantity, side: usize) []f64 {
        const sides = kept.shapes[index].sides();
        assert(side < sides);
        return kept.hot[kept.first_hot[index] + (@backingInt(of) * sides + side) * elements ..][0..elements];
    }
};

/// The most elements of one block: some 10 to 25 us of work, and its terminal voltages lie in the first cache.
pub const block_len = 256;
/// Elements evaluated together: whole vectors of the widest width, their columns in the first cache.
pub const pack = 64;

/// The columns of `Kept.hot`, one a side each: the potentials against the reference
/// where the element was evaluated, the weight and the travel of each
/// direction, and the currents and charges of its lines at zero volts.
pub const Quantity = enum(u8) { at, weight, travelled, current, charge };

/// Elements `from .. end` of one batch, or of its awake ones: what a worker takes at a time.
pub const Block = struct { batch: u32, from: u32, end: u32 };

/// Where the elements start of a batch that is evaluated whole.
const none = std.math.maxInt(u32);
/// The quantities of `Kept.hot`.
const quantities = @typeInfo(Quantity).@"enum".field_names.len;

/// What an element of `sides` sides has shown of its curvature, in half the bits: a
/// direction after the other its rows' currents, then their charges, the reference's last of each, in vectors of eight. Eight elements' vectors
/// turn into eight quantities' lanes and back (`turned`), where one number
/// at a time cost as much as the evaluation.
pub fn Shown(comptime sides: usize) type {
    return [sides][eights(sides)]@Vector(8, f32);
}

/// The vectors of one direction of `Shown`.
pub fn eights(sides: usize) usize {
    return @divCeil(2 * (sides + 1), 8);
}

comptime {
    assert(@sizeOf(Shown(directions)) == 96);
    assert(pack % 8 == 0 and block_len % pack == 0);
}
