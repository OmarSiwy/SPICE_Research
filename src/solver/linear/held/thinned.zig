//! Sparse factors with their small entries left out as they are made: a
//! matrix and its elimination order in, the two sweeps that stand for its
//! inverse out. Here is what a factor is, and the one of a whole Newton
//! matrix: it has an `L U` while its pivots stay on the diagonal, and one under
//! 1e-3 of its row's largest entry, ngspice's own bound, refuses it. It is made
//! by one worker and swept by one. The factor of a symmetric matrix of
//! branches is made in `nodes.zig`.
//!
//! Both are computed in f64 in a working row or column of their own and
//! stored in f32: nothing is ever eliminated in place in a stored pattern.
//! Cites: Saad, 1994 (ILUT); `research/testbed/engine/sparse_factor.cpp`;
//! docs/DECISIONS.md HF2 and HF6.
//!
//! Contents:
//! - `pub const Sweeps = struct`: a factor as its two sweeps, by sets of the tree's nodes.
//!     - `pub fn deinit(sweeps: *Sweeps) void`
//!     - `pub fn apply(sweeps: *const Sweeps, w: []f32) void`
//! - `pub const Sides = struct`: one set's part of both.
//! - `pub const Rows = struct`: sparse rows or columns.
//!     - `pub fn init(gpa: Allocator, n: usize, entries: usize) Allocator.Error!Rows`
//!     - `pub fn deinit(rows: *Rows, gpa: Allocator) void`
//!     - `pub fn add(rows: *Rows, gpa: Allocator, other: u32, value: f64) Allocator.Error!void`
//!     - `pub fn end(rows: *Rows) void`
//! - `pub fn whole(gpa: Allocator, structure: *const Structure, plane: []const f64, lane: usize, lanes: usize, cut: f64) Allocator.Error!?Sweeps`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const crews = @import("crew.zig");
const Shares = crews.Shares;
const Structure = @import("structure.zig").Structure;
const Side = @import("slices.zig").Side;

/// A factor `L D U` with unit triangles as its two sweeps, each cut into
/// the sets of `shares`: going down L every set after its branches, going up after what is over it.
pub const Sweeps = struct {
    /// Holds the shares and the inverse; every set's sides are in an arena of its own.
    arena: std.heap.ArenaAllocator,
    shares: Shares,
    sides: []Sides,
    /// `1 / D`.
    inverse: []const f32,
    /// Entries the two sweeps read, and the products its making took.
    entries: u32,
    products: u64,

    /// Frees the factor.
    pub fn deinit(sweeps: *Sweeps) void {
        for (sweeps.sides) |*sides| sides.arena.deinit();
        sweeps.arena.deinit();
        sweeps.* = undefined;
    }

    /// `w = (L D U)^-1 w` in place, on this thread. Asserts the vector's zero past the unknowns.
    pub fn apply(sweeps: *const Sweeps, w: []f32) void {
        const n = sweeps.inverse.len;
        assert(w.len > n and w[n] == 0);
        for (sweeps.sides) |sides| sides.down.sweep(w);
        for (w[0..n], sweeps.inverse) |*value, inverse| value.* *= inverse;
        var set = sweeps.sides.len;
        while (set > 0) {
            set -= 1;
            sweeps.sides[set].up.sweep(w);
        }
    }
};

/// One set's part of both sweeps.
pub const Sides = struct { arena: std.heap.ArenaAllocator, down: Side, up: Side };

/// Sparse rows, or columns, each ascending: list `k` is `starts[k] .. starts[k + 1]`.
pub const Rows = struct {
    starts: std.ArrayList(u32) = .empty,
    others: std.ArrayList(u32) = .empty,
    values: std.ArrayList(f32) = .empty,

    /// Room for `n` lists of `entries` in all. Caller owns the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, n: usize, entries: usize) Allocator.Error!Rows {
        var rows: Rows = .{};
        errdefer rows.deinit(gpa);
        try rows.starts.ensureTotalCapacityPrecise(gpa, n + 1);
        try rows.others.ensureTotalCapacity(gpa, entries);
        try rows.values.ensureTotalCapacity(gpa, entries);
        rows.starts.appendAssumeCapacity(0);
        return rows;
    }

    /// Frees them.
    pub fn deinit(rows: *Rows, gpa: Allocator) void {
        rows.starts.deinit(gpa);
        rows.others.deinit(gpa);
        rows.values.deinit(gpa);
    }

    /// Adds an entry to the list in the making.
    pub fn add(rows: *Rows, gpa: Allocator, other: u32, value: f64) Allocator.Error!void {
        try rows.others.append(gpa, other);
        try rows.values.append(gpa, @floatCast(value));
    }

    /// Ends the list in the making.
    pub fn end(rows: *Rows) void {
        rows.starts.appendAssumeCapacity(@intCast(rows.others.items.len));
    }
};

/// The end of a list, or no step.
const none = std.math.maxInt(u32);

/// The least a pivot may be of its row's largest entry.
const pivot_share = 1e-3;

/// The steps still to be eliminated from a row, least first.
const Heap = struct {
    items: std.ArrayList(u32) = .empty,

    fn push(heap: *Heap, gpa: Allocator, step: u32) Allocator.Error!void {
        try heap.items.append(gpa, step);
        const all = heap.items.items;
        var at = all.len - 1;
        while (at > 0) {
            const parent = (at - 1) / 2;
            if (all[parent] <= all[at]) break;
            std.mem.swap(u32, &all[parent], &all[at]);
            at = parent;
        }
    }

    fn pop(heap: *Heap) ?u32 {
        const last = heap.items.pop() orelse return null;
        const all = heap.items.items;
        if (all.len == 0) return last;
        const least = all[0];
        all[0] = last;
        var at: usize = 0;
        while (true) {
            var child = 2 * at + 1;
            if (child >= all.len) break;
            if (child + 1 < all.len and all[child + 1] < all[child]) child += 1;
            if (all[at] <= all[child]) break;
            std.mem.swap(u32, &all[at], &all[child]);
            at = child;
        }
        return least;
    }
};

/// The thinned factor of lane `lane` of `plane`, a Newton matrix on the
/// pattern, by rows; null where a pivot leaves the diagonal. An entry of L
/// is left out under `cut`, one of U under `cut` of its row's pivot: on a
/// symmetric matrix the same ones. Caller owns the result and must `deinit` it.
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
    return try sweepsOf(gpa, structure, &lower, &upper, pivots, products);
}

// ---- private ----

/// A factor made by rows as one worker's sweeps.
fn sweepsOf(gpa: Allocator, structure: *const Structure, lower: *const Rows, upper: *const Rows, pivots: []const f64, products: u64) Allocator.Error!Sweeps {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const memory = arena.allocator();
    const rows = try gpa.alloc(u32, pivots.len);
    defer gpa.free(rows);
    for (rows, 0..) |*row, k| row.* = @intCast(k);
    const inverse = try memory.alloc(f32, pivots.len);
    for (inverse, pivots) |*value, pivot| value.* = @floatCast(1 / pivot);
    const shares: Shares = try .init(memory, &structure.tree, 1);
    const sides = try memory.alloc(Sides, 1);
    var own: std.heap.ArenaAllocator = .init(gpa);
    errdefer own.deinit();
    const down: Side = try .init(own.allocator(), gpa, structure.n, rows, lower.starts.items, lower.others.items, lower.values.items, .down);
    const up: Side = try .init(own.allocator(), gpa, structure.n, rows, upper.starts.items, upper.others.items, upper.values.items, .up);
    sides[0] = .{ .arena = own, .down = down, .up = up };
    const entries: u32 = @intCast(lower.others.items.len + upper.others.items.len);
    // Last: the arena is copied into the result, so nothing may allocate after it.
    return .{ .arena = arena, .shares = shares, .sides = sides, .inverse = inverse, .entries = entries, .products = products };
}
