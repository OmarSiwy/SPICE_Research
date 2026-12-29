//! The factor of a whole Newton matrix with its small entries left out as
//! they are made: a matrix and its elimination order in, the two sweeps that
//! stand for its inverse out. It has an `L U` while its pivots stay on the diagonal, and one under
//! 1e-3 of its row's largest entry, ngspice's own bound, refuses it. It is made
//! by one worker and swept by one; the rest of a solve behind it is the crew's
//! (`gcr.zig`). The factor of a symmetric matrix of
//! branches is made in `nodes.zig`.
//!
//! Both are computed in f64 in a working row or column of their own and
//! stored in f32: nothing is ever eliminated in place in a stored pattern.
//! Cites: Saad, 1994 (ILUT); `research/testbed/engine/sparse_factor.cpp`;
//! docs/DECISIONS.md HF2 and HF6.
//!
//! Contents:
//! - `pub fn whole(gpa: Allocator, structure: *const Structure, plane: []const f64, lane: usize, lanes: usize, cut: f64) Allocator.Error!?Sweeps`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Structure = @import("structure.zig").Structure;
const Heap = @import("heap.zig").Heap;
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
    var lower: Rows = try .init(gpa, n, structure.slots.len);
    defer lower.deinit(gpa);
    var upper: Rows = try .init(gpa, n, structure.slots.len);
    defer upper.deinit(gpa);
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
    return try .whole(gpa, structure, &lower, &upper, pivots, products);
}
