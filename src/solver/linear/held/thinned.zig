//! The factor of a whole Newton matrix with its small entries left out as
//! they are made: a matrix and its elimination order in, the two sweeps that
//! stand for its inverse out. It has an `L U` while its pivots stay on the diagonal, and one under
//! 1e-3 of its row's largest entry, ngspice's own bound, refuses it. It is made
//! by one worker and swept by one; the rest of a solve behind it is the crew's
//! (`gcr.zig`). The next one is made on its pattern by its numbers alone, a
//! tenth of the work. The factor of a symmetric matrix of branches is made in `nodes.zig`.
//!
//! Both are computed in f64 in a working row or column of their own and
//! stored in f32: nothing is ever eliminated in place in a stored pattern (docs/DECISIONS.md O-NV).
//! Cites: Saad, 1994 (ILUT); `research/testbed/engine/sparse_factor.cpp`;
//! docs/DECISIONS.md HF2, HF6 and HF19.
//!
//! Contents:
//! - `pub fn whole(gpa: Allocator, structure: *const Structure, plane: []const f64, lane: usize, lanes: usize, cut: f64) Allocator.Error!?Sweeps`
//! - `pub fn refill(gpa: Allocator, structure: *const Structure, plane: []const f64, lane: usize, lanes: usize, made: *Sweeps) Allocator.Error!bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Structure = @import("structure.zig").Structure;
const Heap = @import("../sparse_lu/root.zig").heap.Heap;
const Rows = @import("rows.zig").Rows;
const Sweeps = @import("sweeps.zig").Sweeps;

/// The end of a list, or no step.
const none = std.math.maxInt(u32);

/// The least a pivot may be of its row's largest entry.
const pivot_share = 1e-3;

/// The thinned factor of lane `lane` of `plane`, a Newton matrix on the
/// pattern, by rows; null where a pivot leaves the diagonal. An entry of L
/// is left out under `cut`, one of U under `cut` of its row's pivot: on a
/// symmetric matrix the same ones. Caller owns the result and must `deinit` it with `gpa`.
pub fn whole(gpa: Allocator, structure: *const Structure, plane: []const f64, lane: usize, lanes: usize, cut: f64) Allocator.Error!?Sweeps {
    const n: usize = structure.n;
    assert(plane.len == @as(usize, structure.slot_count) * lanes);
    var taken = false;
    var lower: Rows = try .init(gpa, n, structure.slots.len);
    defer if (!taken) lower.deinit(gpa);
    var upper: Rows = try .init(gpa, n, structure.slots.len);
    defer if (!taken) upper.deinit(gpa);
    const mark = try gpa.alloc(u32, n);
    defer gpa.free(mark);
    @memset(mark, none);
    const reals = try gpa.alloc(f64, 2 * n);
    defer gpa.free(reals);
    const dense = reals[0..n];
    const pivots = reals[n..];
    var below: Heap = .{};
    defer below.items.deinit(gpa);
    var above: std.ArrayList(u32) = .empty;
    defer above.deinit(gpa);
    var products: u64 = 0;
    for (0..n) |i| {
        above.clearRetainingCapacity();
        dense[i] = 0;
        mark[i] = @intCast(i);
        for (structure.columns[structure.row_starts[i]..structure.row_starts[i + 1]], structure.slots[structure.row_starts[i]..structure.row_starts[i + 1]]) |j, slot| {
            mark[j] = @intCast(i);
            dense[j] = plane[slot * lanes + lane];
            if (j < i) try below.push(gpa, j) else if (j > i) try above.append(gpa, j);
        }
        while (below.pop()) |k| {
            const entry = dense[k] / pivots[k];
            if (@abs(entry) < cut) continue;
            try lower.add(gpa, k, entry);
            const from = upper.starts.items[k];
            const end = upper.starts.items[k + 1];
            // The rows of U are kept over their pivots, as the sweep reads them.
            for (upper.others.items[from..end], upper.values.items[from..end]) |j, value| {
                if (mark[j] != i) {
                    mark[j] = @intCast(i);
                    dense[j] = 0;
                    if (j < i) try below.push(gpa, j) else try above.append(gpa, j);
                }
                dense[j] -= dense[k] * value;
            }
            products += end - from;
        }
        const pivot = dense[i];
        var largest = @abs(pivot);
        for (above.items) |j| largest = @max(largest, @abs(dense[j]));
        if (!std.math.isFinite(pivot) or !(@abs(pivot) > pivot_share * largest)) return null;
        pivots[i] = pivot;
        std.sort.pdq(u32, above.items, {}, std.sort.asc(u32));
        for (above.items) |j| if (dense[j] != 0 and @abs(dense[j]) >= cut * @abs(pivot)) try upper.add(gpa, j, dense[j] / pivot);
        lower.end();
        upper.end();
    }
    const made: Sweeps = try .whole(gpa, structure, lower, upper, pivots, products);
    taken = true;
    return made;
}

/// Makes `made`, which `whole` made, again of lane `lane` of `plane` by its numbers alone: an entry left out then stays out, whatever it
/// has become, so no row is searched, thinned or sorted. False where a pivot leaves the diagonal; `made` is then no factor and only to be freed.
/// A row is worked out in `dense`, this worker's own, and its finished numbers alone are stored (DECISIONS O-NV). Scalar: every entry has a place of its own.
pub fn refill(gpa: Allocator, structure: *const Structure, plane: []const f64, lane: usize, lanes: usize, made: *Sweeps) Allocator.Error!bool {
    const n: usize = structure.n;
    assert(plane.len == @as(usize, structure.slot_count) * lanes);
    const reals = try gpa.alloc(f64, 2 * n);
    defer gpa.free(reals);
    const dense = reals[0..n];
    const inverse = reals[n..];
    const own = made.alone.?;
    // Named once: a store into the numbers would else have every list read anew.
    const lower = own.lower.starts.items;
    const upper = own.upper.starts.items;
    const befores = own.lower.others.items;
    const afters = own.upper.others.items;
    const factors = own.lower.values.items;
    const values = own.upper.values.items;
    for (0..n) |i| {
        const below = befores[lower[i]..lower[i + 1]];
        const above = afters[upper[i]..upper[i + 1]];
        // Elsewhere `dense` holds what earlier rows and entries left out have put there, which nobody reads.
        for (below) |j| dense[j] = 0;
        for (above) |j| dense[j] = 0;
        dense[i] = 0;
        const from = structure.row_starts[i];
        const end = structure.row_starts[i + 1];
        for (structure.columns[from..end], structure.slots[from..end]) |j, slot| dense[j] = plane[slot * lanes + lane];
        for (below, factors[lower[i]..lower[i + 1]]) |k, *factor| {
            const over = dense[k];
            for (afters[upper[k]..upper[k + 1]], values[upper[k]..upper[k + 1]]) |j, value| dense[j] -= over * value;
            factor.* = @floatCast(over * inverse[k]);
        }
        const pivot = dense[i];
        const one = 1 / pivot;
        var largest: f64 = 0;
        for (above, values[upper[i]..upper[i + 1]]) |j, *value| {
            largest = @max(largest, @abs(dense[j]));
            value.* = @floatCast(dense[j] * one);
        }
        if (!std.math.isFinite(pivot) or !(@abs(pivot) > pivot_share * largest)) return false;
        inverse[i] = one;
    }
    for (made.inverse, inverse) |*value, one| value.* = @floatCast(one);
    own.sides[0].down.refill(lower, factors);
    own.sides[0].up.refill(upper, values);
    return true;
}
