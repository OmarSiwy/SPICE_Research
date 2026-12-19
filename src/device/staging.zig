//! Staging and the pull map: where evaluation outputs land and which of them
//! each destination slot sums. An evaluation kernel writes one staging cell
//! per output and instance, in contribution order, so its stores are plain
//! column stores on every backend and no two workers write one cell. A
//! destination plane (a matrix plane, the residual, the charges) is then
//! pulled: each slot sums its own terms, cell by cell in a fixed order, and
//! a term may enter negated (a charge site stamped with a minus sign). No
//! scatter and no atomics, so the sum does not depend on threads.
//! Cites: build brief 4.3; ESpice `main` `src/device/kernels.zig`
//! (`ReduceKernel`) and `development` `docs/perf_research/09-after-the-levers.md`
//! (N8, lane-affine staging) (docs/PROVENANCE.md); `core.pattern.SlotMap`,
//! whose cell order this inverts.
//!
//! Contents:
//! - `pub const cell_max: u32`: the largest staging cell a term can name.
//! - `pub const Term = packed struct(u32)`: one staged cell entering a slot, with its sign.
//! - `pub const PullMap = struct`: the terms of every slot of one destination plane.
//!     - `pub fn slotCount(map: PullMap) u32`
//!     - `pub fn deinit(map: *PullMap, gpa: Allocator) void`
//! - `pub fn build(gpa: Allocator, slot_map: SlotMap, sources: []const Term) Allocator.Error!PullMap`
//! - `pub inline fn cellOf(first_cell: u32, instance_count: u32, output: u32, instance: u32) u32`
//! - `pub fn column(comptime T: type, stage: []T, first_cell: u32, instance_count: u32, output: u32, lane_count: u32) []T`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const SlotMap = core.pattern.SlotMap;

/// The largest staging cell a term can name: 31 bits beside the sign.
pub const cell_max: u32 = std.math.maxInt(u31);

/// One staged cell entering a destination slot. Four bytes: a slot's terms
/// are read every iteration.
pub const Term = packed struct(u32) {
    /// The staging cell read.
    cell: u31,
    /// Whether the cell's value enters the sum negated.
    negate: bool = false,
};

/// The terms of every slot of one destination plane. Slot `s` is the sum,
/// in ascending term order, of `terms[segment_starts[s] .. segment_starts[s + 1]]`.
pub const PullMap = struct {
    /// One offset per slot plus the term count. A view into the `SlotMap`
    /// the map was built from, which must outlive it.
    segment_starts: []const u32,
    /// Owned: the terms of all slots, slot by slot.
    terms: []const Term,

    /// Slots this map fills.
    pub fn slotCount(map: PullMap) u32 {
        assert(map.segment_starts.len >= 1);
        assert(map.segment_starts[map.segment_starts.len - 1] == map.terms.len);
        return @intCast(map.segment_starts.len - 1);
    }

    /// Frees the terms with the `gpa` that `build` allocated them from.
    pub fn deinit(map: *PullMap, gpa: Allocator) void {
        gpa.free(map.terms);
        map.* = undefined;
    }
};

/// Builds the pull map of a destination plane whose slots `slot_map`
/// describes. Contribution `k` of that slot map is fed by `sources[k]`;
/// inside a slot the terms keep the order of their contributions. A ground
/// contribution has no slot and its source is dropped. One allocation of
/// one term per summed contribution; caller owns the result and must
/// `deinit` it with `gpa`.
/// Asserts that `sources` has one term per contribution of `slot_map`.
pub fn build(gpa: Allocator, slot_map: SlotMap, sources: []const Term) Allocator.Error!PullMap {
    assert(sources.len == slot_map.cellCount());
    const summed = slot_map.summedCellCount();
    const terms = try gpa.alloc(Term, summed);
    var placed: u32 = 0;
    for (slot_map.cell_of, sources) |position, source| {
        if (position.index() >= summed) continue;
        terms[position.index()] = source;
        placed += 1;
    }
    assert(placed == summed);
    return .{ .segment_starts = slot_map.segment_starts, .terms = terms };
}

/// The staging cell of output `output` of instance `instance` in a batch
/// of `instance_count` instances whose first cell is `first_cell`: a batch
/// stages one array per output, instances adjacent.
/// Asserts that `instance < instance_count` and that the cell fits a term.
pub inline fn cellOf(first_cell: u32, instance_count: u32, output: u32, instance: u32) u32 {
    assert(instance < instance_count);
    const cell = @as(u64, first_cell) + @as(u64, output) * instance_count + instance;
    assert(cell <= cell_max);
    return @intCast(cell);
}

/// The values of output `output` of a batch inside the staging plane
/// `stage`: `instance_count * lane_count` values, the lanes of one instance
/// adjacent. This is the column an evaluation kernel writes.
/// Asserts that the column lies inside `stage`.
pub fn column(comptime T: type, stage: []T, first_cell: u32, instance_count: u32, output: u32, lane_count: u32) []T {
    assert(lane_count >= 1);
    const first = @as(usize, first_cell) + @as(usize, output) * instance_count;
    const end = first + instance_count;
    assert(end * lane_count <= stage.len);
    return stage[first * lane_count .. end * lane_count];
}

comptime {
    assert(@sizeOf(Term) == 4);
    assert(@bitOffsetOf(Term, "negate") == 31);
}

// ---- tests ----

const testing = std.testing;
const UnknownId = core.UnknownId;

test "build keeps each slot's sources in contribution order and drops ground" {
    // Oracle: worked by hand. Two unknowns; contributions in order (0,0) (1,1) (0,0) (g,1) (1,1).
    const gpa = testing.allocator;
    const a: UnknownId = .from(0);
    const b: UnknownId = .from(1);
    var assembly = try core.pattern.build(gpa, 2, &.{ a, b, a, .none, b }, &.{ a, b, a, b, b });
    defer assembly.deinit(gpa);
    const sources = [_]Term{
        .{ .cell = 10 }, .{ .cell = 11, .negate = true }, .{ .cell = 12 }, .{ .cell = 13 }, .{ .cell = 14 },
    };
    var map = try build(gpa, assembly.slot_map, &sources);
    defer map.deinit(gpa);
    try testing.expectEqual(@as(u32, 2), map.slotCount());
    try testing.expectEqualSlices(u32, &.{ 0, 2, 4 }, map.segment_starts);
    try testing.expectEqualSlices(Term, &.{ sources[0], sources[2], sources[1], sources[4] }, map.terms);
}

test "cellOf and column agree: a batch stages one array per output" {
    // Oracle: counting. Walking outputs then instances visits the batch's cells once each, in order.
    const first_cell = 7;
    const instance_count = 5;
    var expected: u32 = first_cell;
    for (0..3) |output| for (0..instance_count) |instance| {
        try testing.expectEqual(expected, cellOf(first_cell, instance_count, @intCast(output), @intCast(instance)));
        expected += 1;
    };
    var stage: [(first_cell + 3 * instance_count) * 2]f64 = undefined;
    const second = column(f64, &stage, first_cell, instance_count, 1, 2);
    try testing.expectEqual(@as(usize, instance_count * 2), second.len);
    try testing.expectEqual(&stage[cellOf(first_cell, instance_count, 1, 0) * 2], &second[0]);
}

test "build leaks nothing when its allocation fails" {
    // Oracle: std.testing.checkAllAllocationFailures, which fails each allocation in turn.
    try testing.checkAllAllocationFailures(testing.allocator, buildAndDeinit, .{});
}

fn buildAndDeinit(gpa: Allocator) !void {
    const only: UnknownId = .from(0);
    var assembly = try core.pattern.build(gpa, 1, &.{only}, &.{only});
    defer assembly.deinit(gpa);
    var map = try build(gpa, assembly.slot_map, &.{.{ .cell = 0 }});
    defer map.deinit(gpa);
}
