//! The slot reduce: a staging plane and a pull map in, one destination
//! plane out. Each slot sums its own terms in term order, starting from
//! zero, so the result is the same bytes for every worker count and equals
//! a serial scatter in contribution order. Slots are independent: on the
//! host they are chunks across the pool, with the lanes of one slot summed
//! as SIMD lanes; on a GPU one thread sums one lane of one slot.
//! Cites: build brief 4.3; ESpice `main` `src/device/kernels.zig`
//! (`ReduceKernel`, `segmentSum`) (docs/PROVENANCE.md);
//! docs/ARCHITECTURE.md section 6.1 ("Anything that is not a map runs on
//! the pool directly").
//!
//! Contents:
//! - `pub const name`: the GPU entry's exported name.
//! - `pub const slots_per_chunk: u32`
//! - `pub fn run(pool: *exec.Pool, width: exec.Width, map: PullMap, stage: []const f64, plane: []f64, lane_count: u32) void`
//! - `pub fn entry(...) callconv(exec.device.entry_callconv) void`: the width-1 GPU form.
//! - `pub inline fn signed(comptime F: type, value: F.V, negate: bool) F.V`: a term's value with its sign.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const staging = @import("device").staging;
const PullMap = staging.PullMap;
const Term = staging.Term;
const Lanes = core.lanes.Lanes;
const laneIndex = core.lanes.laneIndex;

/// The exported name of the GPU entry.
pub const name = "reduce";

/// Slots per chunk, whatever the worker count.
pub const slots_per_chunk: u32 = exec.chunk_len;

/// Fills every slot of `plane` with the signed sum of its terms of `map`,
/// read from `stage`. Both planes hold `lane_count` lanes per entry,
/// adjacent. The lanes of a slot are summed `width` at a time and one at a
/// time past the last full group; each lane's sum is the same at every
/// width. Allocates nothing.
/// Asserts that `plane` holds exactly the map's slots and that every term's
/// cell lies inside `stage`.
pub fn run(pool: *exec.Pool, width: exec.Width, map: PullMap, stage: []const f64, plane: []f64, lane_count: u32) void {
    const slot_count = map.slotCount();
    assert(lane_count >= 1);
    assert(plane.len == @as(usize, slot_count) * lane_count);
    assert(stage.len % lane_count == 0);
    if (slot_count == 0) return;
    switch (width.built()) {
        inline else => |w| runAt(comptime w.lanes(), pool, map, stage, plane, lane_count),
    }
}


/// The GPU entry: one thread per lane of a slot. `count` is slots times
/// `lane_count`; `terms` holds each `Term` as its backing `u32`.
pub fn entry(
    segment_starts: exec.device.Global(u32),
    terms: exec.device.Global(u32),
    stage: exec.device.Global(f64),
    plane: exec.device.Global(f64),
    count: u64,
    lane_count: u64,
) callconv(exec.device.entry_callconv) void {
    const element = exec.device.globalIndex();
    if (element >= count) return;
    const slot = element / lane_count;
    const lane = element % lane_count;
    var sum: f64 = 0;
    var position: usize = segment_starts[slot];
    const end: usize = segment_starts[slot + 1];
    while (position < end) : (position += 1) {
        const term: Term = @bitCast(terms[position]);
        sum += signed(Lanes(f64, 1), stage[laneIndex(@as(usize, term.cell), lane, lane_count)], term.negate);
    }
    plane[element] = sum;
}

/// `value`, with its sign bit flipped when `negate`: a negation without a
/// branch, the sign of a term in every pull.
pub inline fn signed(comptime F: type, value: F.V, negate: bool) F.V {
    const Bits = if (F.width == 1) u64 else @Vector(F.width, u64);
    const flip: u64 = @as(u64, @intFromBool(negate)) << 63;
    return @bitCast(@as(Bits, @bitCast(value)) ^ if (F.width == 1) flip else @as(Bits, @splat(flip)));
}

// ---- private ----

/// `run` at the comptime width `W`.
fn runAt(comptime W: usize, pool: *exec.Pool, map: PullMap, stage: []const f64, plane: []f64, lane_count: u32) void {
    const Context = struct { map: PullMap, stage: []const f64, plane: []f64, lane_count: u32 };
    const slot_count = map.slotCount();
    const context: Context = .{ .map = map, .stage = stage, .plane = plane, .lane_count = lane_count };
    pool.run(@divCeil(slot_count, slots_per_chunk), &context, struct {
        fn chunk(shared: *const Context, index: u32, _: u32) void {
            const first = index * slots_per_chunk;
            const end = @min(shared.map.slotCount(), first + slots_per_chunk);
            sumSlots(W, shared.map, shared.stage, shared.plane, shared.lane_count, first, end);
        }
    }.chunk);
}

/// Fills slots `first .. end` of `plane`, the lanes of each summed `W` at a
/// time and one at a time past the last full group: one chunk of `run`.
/// Allocates nothing.
/// Asserts that the range is not empty and lies inside the map.
fn sumSlots(comptime W: usize, map: PullMap, stage: []const f64, plane: []f64, lane_count: u32, first: usize, end: usize) void {
    assert(first < end);
    assert(end <= map.slotCount());
    const wide_end = lane_count / W * W;
    for (first..end) |slot| {
        const terms = map.terms[map.segment_starts[slot]..map.segment_starts[slot + 1]];
        sumLanes(W, terms, stage, plane, slot, lane_count, 0, wide_end);
        sumLanes(1, terms, stage, plane, slot, lane_count, wide_end, lane_count);
    }
}

/// Sums lanes `first .. end` of one slot, `W` lanes at a time, in term order.
/// Asserts that the range is a whole number of `W`-wide steps.
inline fn sumLanes(
    comptime W: usize,
    terms: []const Term,
    stage: []const f64,
    plane: []f64,
    slot: usize,
    lane_count: u32,
    first: usize,
    end: usize,
) void {
    const F = Lanes(f64, W);
    assert((end - first) % W == 0);
    var lane = first;
    while (lane < end) : (lane += W) {
        var sum = F.splat(0);
        for (terms) |term| sum += signed(F, F.load(stage, laneIndex(term.cell, lane, lane_count)), term.negate);
        F.store(plane, laneIndex(slot, lane, lane_count), sum);
    }
}

comptime {
    assert(@sizeOf(Term) == @sizeOf(u32));
}
