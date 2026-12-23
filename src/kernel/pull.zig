//! The Newton system's pulls, each one pass: a step-size plane, the staged
//! device cells and their pull maps in; the Newton matrix and the residual
//! out. The matrix is its step-size plane plus zero at every slot, then,
//! at the slots an iteration device touches, that plane plus the device's
//! conductance terms and, in a transient, plus each lane's weight times its
//! capacitance terms: the slots no device touches (most of a post-layout
//! matrix) are never pulled, and adding zero gives them the bits a pull of
//! no terms gave, a negative zero included. The residual is, row by row, a
//! product of the step-size plane with the iterate, plus the constant part,
//! plus the devices' currents, and in a transient plus each lane's weight
//! times the devices' charges plus the step's history, with the charges
//! written on the way. Every sum keeps the order of the passes it replaces
//! (`reduce`, then `sum`, then the companion's scaled scatter and
//! residual), so the bytes are theirs for every finite weight. Slots and
//! rows are chunks across the pool with the lanes of one entry summed as
//! SIMD lanes, so the bytes do not depend on the width or the workers.
//! Host only, as the companion's passes it replaces were.
//! Cites: build brief 4.2 ("Two value planes") and 4.3;
//! research/bottlenecks/REPORT.md section 2, item 4; docs/DECISIONS.md A1.
//!
//! Contents:
//! - `pub const Jacobian = struct`: the iteration plane's terms over the slots they touch.
//! - `pub const Listed = struct`: a matrix plane some of whose entries are read, each from its own slot.
//! - `pub const Stretch = struct`: entries of such a plane whose slots lie side by side too.
//! - `pub const Charges = struct`: the charge part of a transient's residual.
//! - `pub fn jacobian(pool: *exec.Pool, width: exec.Width, pull: Jacobian, base: []const f64, stage: []const f64, weights: ?[]const f64, out: []f64, lane_count: u32) void`
//! - `pub fn listed(pool: *exec.Pool, width: exec.Width, pull: Listed, span: [2]u32, base: []const f64, stage: []const f64, weights: ?[]const f64, out: []f64, lane_count: u32) void`
//! - `pub fn residual(pool: *exec.Pool, width: exec.Width, product: []const f64, offset: []const f64, currents: PullMap, stage: []const f64, charges: ?Charges, out: []f64, lane_count: u32) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const reduce = @import("reduce.zig");
const staging = @import("device").staging;
const PullMap = staging.PullMap;
const Term = staging.Term;
const Lanes = core.lanes.Lanes;
const laneIndex = core.lanes.laneIndex;

/// The iteration plane's terms in the Newton matrix, over the slots they
/// touch: slot `slots[k]` sums segment `k` of `conductance` and, in a
/// transient, segment `k` of `capacitance`, the terms of the `C` slot lying
/// at it. Ascending, so a chunk of slots finds its own by bisection.
pub const Jacobian = struct {
    slots: []const u32,
    conductance: PullMap,
    capacitance: PullMap,
};

/// A plane whose entries stand for slots of the matrix in an order of
/// their own: entry `e` is slot `from[e]`. Entry `touched[k]` adds segment
/// `k` of `conductance` and `capacitance`; the entries of `bare`, which no
/// iteration device stamps, are the step-size plane's alone. Both ascend and
/// together name every entry once.
pub const Listed = struct {
    from: []const u32,
    bare: []const Stretch,
    touched: []const u32,
    conductance: PullMap,
    capacitance: PullMap,
};

/// Entries `to ..` of a listed plane that are the slots `from ..` in the same order, `count` of them.
pub const Stretch = struct { from: u32, to: u32, count: u32 };

/// The charge part of a transient's residual: the step-size devices'
/// charges at zero (`offset`), the iteration devices' terms per row
/// (`pull`), each lane's weight of a charge and the step's history.
/// `out` receives the devices' charges.
pub const Charges = struct {
    offset: []const f64,
    pull: PullMap,
    weights: []const f64,
    history: []const f64,
    out: []f64,
};

/// What `jacobian` passes to every chunk.
const JacobianContext = struct { pull: Jacobian, base: []const f64, stage: []const f64, weights: []const f64, out: []f64, lane_count: u32 };

/// What `listed` passes to every chunk.
const ListedContext = struct { pull: Listed, span: [2]u32, base: []const f64, stage: []const f64, weights: []const f64, out: []f64, lane_count: u32 };

/// What `residual` passes to every chunk.
const ResidualContext = struct { product: []const f64, offset: []const f64, currents: PullMap, stage: []const f64, charges: ?Charges, out: []f64, lane_count: u32 };

/// Writes the Newton matrix into `out`: `base + 0` at every slot, then at
/// each slot of `pull` `(base + its conductance terms) + weight * its
/// capacitance terms`, the weight term only with `weights` (one per lane).
/// `base` and `out` hold every slot of the pattern at `lane_count` lanes,
/// adjacent. Bitwise the step-size plane plus a pull of every slot,
/// then the weighted capacitance scattered, for finite weights. Allocates nothing.
/// Asserts the planes' sizes, one weight per lane and a pull whose segments match its slots.
pub fn jacobian(pool: *exec.Pool, width: exec.Width, pull: Jacobian, base: []const f64, stage: []const f64, weights: ?[]const f64, out: []f64, lane_count: u32) void {
    assert(lane_count >= 1);
    assert(base.len == out.len);
    assert(out.len % lane_count == 0);
    assert(stage.len % lane_count == 0);
    assert(pull.conductance.slotCount() == pull.slots.len);
    assert(pull.capacitance.slotCount() == pull.slots.len);
    if (weights) |each| assert(each.len == lane_count);
    if (out.len == 0) return;
    const context: JacobianContext = .{ .pull = pull, .base = base, .stage = stage, .weights = weights orelse &.{}, .out = out, .lane_count = lane_count };
    switch (width) {
        inline else => |w| if (weights == null) jacobianAt(comptime w.lanes(), false, pool, &context) else jacobianAt(comptime w.lanes(), true, pool, &context),
    }
}

/// Writes entries `span[0] .. span[1]` of `pull` into `out`: each the
/// bits `jacobian` gives its slot. `base` holds the matrix's slots and
/// `out` the entries, at `lane_count` lanes, adjacent. Allocates nothing.
/// Asserts the span, the planes' sizes and one weight per lane.
pub fn listed(pool: *exec.Pool, width: exec.Width, pull: Listed, span: [2]u32, base: []const f64, stage: []const f64, weights: ?[]const f64, out: []f64, lane_count: u32) void {
    assert(lane_count >= 1);
    assert(span[0] <= span[1] and span[1] <= pull.from.len);
    assert(out.len >= pull.from.len * lane_count);
    assert(pull.touched.len <= pull.from.len);
    assert(pull.conductance.slotCount() == pull.touched.len);
    assert(pull.capacitance.slotCount() == pull.touched.len);
    if (weights) |each| assert(each.len == lane_count);
    if (span[0] == span[1]) return;
    const context: ListedContext = .{ .pull = pull, .span = span, .base = base, .stage = stage, .weights = weights orelse &.{}, .out = out, .lane_count = lane_count };
    switch (width) {
        inline else => |w| if (weights == null) listedAt(comptime w.lanes(), false, pool, &context) else listedAt(comptime w.lanes(), true, pool, &context),
    }
}

/// Writes the residual into `out`, row by row: `(product + offset) + the
/// devices' currents`, and with `charges` the devices' charges `offset +
/// their terms` into `charges.out` and `that + (weight * charge +
/// history)`. Every plane holds one entry per row at `lane_count` lanes,
/// adjacent; `out` may be `product`. Bitwise the sums of the planes, the
/// reduces and the companion's residual it replaces. Allocates nothing.
/// Asserts that every plane has the residual's size and one weight per lane.
pub fn residual(pool: *exec.Pool, width: exec.Width, product: []const f64, offset: []const f64, currents: PullMap, stage: []const f64, charges: ?Charges, out: []f64, lane_count: u32) void {
    assert(lane_count >= 1);
    assert(product.len == out.len);
    assert(offset.len == out.len);
    assert(out.len == @as(usize, currents.slotCount()) * lane_count);
    if (charges) |part| {
        assert(part.offset.len == out.len);
        assert(part.history.len == out.len);
        assert(part.out.len == out.len);
        assert(part.weights.len == lane_count);
        assert(part.pull.slotCount() == currents.slotCount());
    }
    if (out.len == 0) return;
    const context: ResidualContext = .{ .product = product, .offset = offset, .currents = currents, .stage = stage, .charges = charges, .out = out, .lane_count = lane_count };
    switch (width) {
        inline else => |w| if (charges == null) residualAt(comptime w.lanes(), false, pool, &context) else residualAt(comptime w.lanes(), true, pool, &context),
    }
}

// ---- private ----

/// `jacobian` at width `W`, with or without the weighted capacitance.
fn jacobianAt(comptime W: usize, comptime weighted: bool, pool: *exec.Pool, context: *const JacobianContext) void {
    const slot_count = context.out.len / context.lane_count;
    pool.run(@intCast(@divCeil(slot_count, reduce.slots_per_chunk)), context, struct {
        fn chunk(shared: *const JacobianContext, index: u32, _: u32) void {
            const lanes = shared.lane_count;
            const first = @as(usize, index) * reduce.slots_per_chunk;
            const end = @min(shared.out.len / lanes, first + reduce.slots_per_chunk);
            assert(first < end);
            plusZero(W, shared.base, first * lanes, shared.out, first * lanes, (end - first) * lanes);
            const slots = shared.pull.slots;
            const touched_end = std.sort.lowerBound(u32, slots, end, order);
            for (std.sort.lowerBound(u32, slots, first, order)..touched_end) |touched| {
                const wide_end = lanes / W * W;
                touchedLanes(W, weighted, shared, touched, 0, wide_end);
                touchedLanes(1, weighted, shared, touched, wide_end, lanes);
            }
        }
    }.chunk);
}

/// `out[to ..] = base[from ..] + 0` for `count` elements, `W` at a time
/// and one at a time past the last full group.
fn plusZero(comptime W: usize, base: []const f64, from: usize, out: []f64, to: usize, count: usize) void {
    assert(from + count <= base.len);
    assert(to + count <= out.len);
    const wide_end = count / W * W;
    var element: usize = 0;
    while (element < wide_end) : (element += W) Lanes(f64, W).store(out, to + element, Lanes(f64, W).load(base, from + element) + Lanes(f64, W).splat(0));
    while (element < count) : (element += 1) out[to + element] = base[from + element] + 0;
}

/// `listed` at width `W`, with or without the weighted capacitance.
fn listedAt(comptime W: usize, comptime weighted: bool, pool: *exec.Pool, context: *const ListedContext) void {
    pool.run(@divCeil(context.span[1] - context.span[0], reduce.slots_per_chunk), context, struct {
        fn chunk(shared: *const ListedContext, index: u32, _: u32) void {
            const first = @as(usize, shared.span[0]) + @as(usize, index) * reduce.slots_per_chunk;
            const end: usize = @min(shared.span[1], first + reduce.slots_per_chunk);
            const lanes = shared.lane_count;
            const wide_end = lanes / W * W;
            const from = shared.pull.from;
            const bare = shared.pull.bare;
            // From the first stretch that ends past `first`, each cut to the chunk.
            for (bare[std.sort.lowerBound(Stretch, bare, first, endOrder)..]) |stretch| {
                const start = @max(first, stretch.to);
                const stop = @min(end, @as(usize, stretch.to) + stretch.count);
                if (start >= stop) break;
                plusZero(W, shared.base, (start - stretch.to + stretch.from) * lanes, shared.out, start * lanes, (stop - start) * lanes);
            }
            const touched = shared.pull.touched;
            const touched_end = std.sort.lowerBound(u32, touched, end, order);
            for (std.sort.lowerBound(u32, touched, first, order)..touched_end) |k| {
                const entry = touched[k];
                entryLanes(W, weighted, shared, from[entry], k, entry, 0, wide_end);
                entryLanes(1, weighted, shared, from[entry], k, entry, wide_end, lanes);
            }
        }
    }.chunk);
}

/// Lanes `first .. end` of touched slot `touched`, `W` at a time.
inline fn touchedLanes(comptime W: usize, comptime weighted: bool, shared: *const JacobianContext, touched: usize, first: usize, end: usize) void {
    const slot = shared.pull.slots[touched];
    entryLanes(W, weighted, shared, slot, touched, slot, first, end);
}

/// Lanes `first .. end` of one entry, `W` at a time, into entry `to` of
/// `shared.out`: `(slot's base + conductance terms) + weight * capacitance
/// terms`, the terms those of `segment` of `shared.pull`.
inline fn entryLanes(comptime W: usize, comptime weighted: bool, shared: anytype, slot: usize, segment: usize, to: usize, first: usize, end: usize) void {
    const F = Lanes(f64, W);
    const pull = shared.pull;
    const lanes = shared.lane_count;
    const conductance = pull.conductance.terms[pull.conductance.segment_starts[segment]..pull.conductance.segment_starts[segment + 1]];
    const capacitance = pull.capacitance.terms[pull.capacitance.segment_starts[segment]..pull.capacitance.segment_starts[segment + 1]];
    assert((end - first) % W == 0);
    var lane = first;
    while (lane < end) : (lane += W) {
        var value = F.load(shared.base, laneIndex(slot, lane, lanes)) + sum(F, conductance, shared.stage, lane, lanes);
        if (weighted) value = value + F.load(shared.weights, lane) * sum(F, capacitance, shared.stage, lane, lanes);
        F.store(shared.out, laneIndex(to, lane, lanes), value);
    }
}

/// `residual` at width `W`, with or without the charge part.
fn residualAt(comptime W: usize, comptime charged: bool, pool: *exec.Pool, context: *const ResidualContext) void {
    const row_count = context.currents.slotCount();
    pool.run(@divCeil(row_count, reduce.slots_per_chunk), context, struct {
        fn chunk(shared: *const ResidualContext, index: u32, _: u32) void {
            const first = @as(usize, index) * reduce.slots_per_chunk;
            const end = @min(shared.currents.slotCount(), first + reduce.slots_per_chunk);
            assert(first < end);
            const wide_end = shared.lane_count / W * W;
            for (first..end) |row| {
                rowLanes(W, charged, shared, row, 0, wide_end);
                rowLanes(1, charged, shared, row, wide_end, shared.lane_count);
            }
        }
    }.chunk);
}

/// Lanes `first .. end` of row `row`, `W` at a time.
inline fn rowLanes(comptime W: usize, comptime charged: bool, shared: *const ResidualContext, row: usize, first: usize, end: usize) void {
    const F = Lanes(f64, W);
    const lanes = shared.lane_count;
    const currents = shared.currents.terms[shared.currents.segment_starts[row]..shared.currents.segment_starts[row + 1]];
    assert((end - first) % W == 0);
    var lane = first;
    while (lane < end) : (lane += W) {
        const at = laneIndex(row, lane, lanes);
        var value = (F.load(shared.product, at) + F.load(shared.offset, at)) + sum(F, currents, shared.stage, lane, lanes);
        if (charged) {
            const part = shared.charges.?;
            const terms = part.pull.terms[part.pull.segment_starts[row]..part.pull.segment_starts[row + 1]];
            const charge = F.load(part.offset, at) + sum(F, terms, shared.stage, lane, lanes);
            F.store(part.out, at, charge);
            value = value + (F.load(part.weights, lane) * charge + F.load(part.history, at));
        }
        F.store(shared.out, at, value);
    }
}

/// The signed sum of `terms` at lanes `lane .. lane + F.width`, from zero in term order: `reduce`'s.
inline fn sum(comptime F: type, terms: []const Term, stage: []const f64, lane: usize, lanes: u32) F.V {
    var total = F.splat(0);
    for (terms) |term| total += reduce.signed(F, F.load(stage, laneIndex(term.cell, lane, lanes)), term.negate);
    return total;
}

/// The order of two slots, for the bisection of a chunk's touched slots.
fn order(slot: usize, item: u32) std.math.Order {
    return std.math.order(slot, item);
}

/// The order of `entry` against where a stretch ends: `.lt` where it lies inside or before, so that the bisection stops there.
fn endOrder(entry: usize, stretch: Stretch) std.math.Order {
    return if (entry < @as(usize, stretch.to) + stretch.count) .lt else .gt;
}
