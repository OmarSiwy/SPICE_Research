//! Sparse factors with their small entries left out as they are made: a
//! matrix and its elimination order in, the two sweeps that stand for its
//! inverse out. Two kinds. A symmetric matrix of branches (no entry off the
//! diagonal above zero, no row sum below it) has such an `L D L'` whatever is
//! left out (Meijerink and van der Vorst, 1977). A whole Newton matrix has an
//! `L U` while its pivots stay on the diagonal; one under 1e-3 of its row's
//! largest entry, ngspice's own bound, refuses it.
//!
//! Both are computed in f64 in a working row or column of their own and
//! stored in f32: nothing is ever eliminated in place in a stored pattern.
//! Cites: Saad, 1994 (ILUT); `research/testbed/engine/sparse_factor.cpp`;
//! docs/DECISIONS.md HF2.
//!
//! Contents:
//! - `pub const Sweeps = struct`: a factor as its two sweeps.
//!     - `pub fn deinit(sweeps: *Sweeps) void`
//!     - `pub fn apply(sweeps: *const Sweeps, w: []f32) void`
//! - `pub fn symmetric(gpa: Allocator, structure: *const Structure, values: []const f64, cut: f64) Allocator.Error!?Sweeps`
//! - `pub fn whole(gpa: Allocator, structure: *const Structure, plane: []const f64, lane: usize, lanes: usize, cut: f64) Allocator.Error!?Sweeps`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Structure = @import("structure.zig").Structure;
const Side = @import("slices.zig").Side;

/// A factor `L D U` with unit triangles as its two sweeps.
pub const Sweeps = struct {
    arena: std.heap.ArenaAllocator,
    down: Side,
    up: Side,
    /// `1 / D`.
    inverse: []const f32,
    /// Entries the two sweeps read, and the products its making took.
    entries: u32,
    products: u64,

    /// Frees the factor.
    pub fn deinit(sweeps: *Sweeps) void {
        sweeps.arena.deinit();
        sweeps.* = undefined;
    }

    /// `w = (L D U)^-1 w` in place. Asserts the vector's zero past the unknowns.
    pub fn apply(sweeps: *const Sweeps, w: []f32) void {
        const n = sweeps.inverse.len;
        assert(w.len == n + 1 and w[n] == 0);
        sweeps.down.sweep(w);
        for (w[0..n], sweeps.inverse) |*value, inverse| value.* *= inverse;
        sweeps.up.sweep(w);
    }
};

/// Sparse rows, or columns, in the making.
const Rows = struct {
    starts: std.ArrayList(u32) = .empty,
    others: std.ArrayList(u32) = .empty,
    values: std.ArrayList(f32) = .empty,

    fn init(gpa: Allocator, n: usize, entries: usize) Allocator.Error!Rows {
        var rows: Rows = .{};
        errdefer rows.deinit(gpa);
        try rows.starts.ensureTotalCapacityPrecise(gpa, n + 1);
        try rows.others.ensureTotalCapacity(gpa, entries);
        try rows.values.ensureTotalCapacity(gpa, entries);
        rows.starts.appendAssumeCapacity(0);
        return rows;
    }

    fn deinit(rows: *Rows, gpa: Allocator) void {
        rows.starts.deinit(gpa);
        rows.others.deinit(gpa);
        rows.values.deinit(gpa);
    }

    fn add(rows: *Rows, gpa: Allocator, other: u32, value: f64) Allocator.Error!void {
        try rows.others.append(gpa, other);
        try rows.values.append(gpa, @floatCast(value));
    }

    fn end(rows: *Rows) void {
        rows.starts.appendAssumeCapacity(@intCast(rows.others.items.len));
    }
};

/// The least a pivot may be of its row's largest entry.
const pivot_share = 1e-3;

/// The end of a list, or no step.
const none = std.math.maxInt(u32);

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

/// The thinned factor of the symmetric matrix whose lower triangle and
/// diagonal `values`, one a slot of the pattern, holds at `structure`'s
/// slots; null where a pivot is not positive. Left-looking, by columns: an
/// entry of L under `cut` is left out as soon as its column is made. Caller
/// owns the result and must `deinit` it.
pub fn symmetric(gpa: Allocator, structure: *const Structure, values: []const f64, cut: f64) Allocator.Error!?Sweeps {
    const n: usize = structure.n;
    assert(values.len == structure.slot_count);
    var columns: Rows = try .init(gpa, n, 2 * structure.lower_rows.len);
    defer columns.deinit(gpa);
    const words = try gpa.alloc(u32, 4 * n);
    defer gpa.free(words);
    // Column `k` of L waits in the list of the row it meets next; `at[k]` is its place there.
    const first = words[0..n];
    const next = words[n..][0..n];
    const at = words[2 * n ..][0..n];
    const mark = words[3 * n ..];
    @memset(first, none);
    @memset(mark, none);
    const reals = try gpa.alloc(f64, 2 * n);
    defer gpa.free(reals);
    const dense = reals[0..n];
    const pivots = reals[n..];
    var touched: std.ArrayList(u32) = .empty;
    defer touched.deinit(gpa);
    var products: u64 = 0;
    for (0..n) |j| {
        touched.clearRetainingCapacity();
        var pivot = values[structure.diagonal[j]];
        for (structure.lower_starts[j]..structure.lower_starts[j + 1]) |k| {
            const i = structure.lower_rows[k];
            mark[i] = @intCast(j);
            dense[i] = values[structure.lower_slots[k]];
            try touched.append(gpa, i);
        }
        var k = first[j];
        while (k != none) {
            const after = next[k];
            const from = at[k];
            const end = columns.starts.items[k + 1];
            const scaled = @as(f64, columns.values.items[from]) * pivots[k];
            pivot -= scaled * columns.values.items[from];
            for (columns.others.items[from + 1 .. end], columns.values.items[from + 1 .. end]) |i, value| {
                if (mark[i] != j) {
                    mark[i] = @intCast(j);
                    dense[i] = 0;
                    try touched.append(gpa, i);
                }
                dense[i] -= scaled * value;
            }
            products += end - from;
            wait(first, next, at, columns.others.items, k, from + 1, end);
            k = after;
        }
        if (!(pivot > 0) or !std.math.isFinite(pivot)) return null;
        pivots[j] = pivot;
        std.sort.pdq(u32, touched.items, {}, std.sort.asc(u32));
        const start: u32 = @intCast(columns.others.items.len);
        for (touched.items) |i| {
            const entry = dense[i] / pivot;
            if (@abs(entry) >= cut and entry != 0) try columns.add(gpa, i, entry);
        }
        columns.end();
        wait(first, next, at, columns.others.items, @intCast(j), start, @intCast(columns.others.items.len));
    }
    // L by rows for the way down, by columns for the way up.
    var rows = try transposed(gpa, &columns, n);
    defer rows.deinit(gpa);
    return try sweepsOf(gpa, &rows, &columns, pivots, products);
}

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
    return try sweepsOf(gpa, &lower, &upper, pivots, products);
}


// ---- private ----

/// Puts column `k`, whose entries from `from` to `end` are still to be met, into the list of the next row it meets.
fn wait(first: []u32, next: []u32, at: []u32, others: []const u32, k: u32, from: u32, end: u32) void {
    if (from == end) return;
    const row = others[from];
    at[k] = from;
    next[k] = first[row];
    first[row] = k;
}

/// `rows` by its other index, each list ascending.
fn transposed(gpa: Allocator, rows: *const Rows, n: usize) Allocator.Error!Rows {
    var made: Rows = try .init(gpa, n, rows.others.items.len);
    errdefer made.deinit(gpa);
    made.starts.items.len = n + 1;
    const starts = made.starts.items;
    @memset(starts, 0);
    for (rows.others.items) |other| starts[other + 1] += 1;
    for (0..n) |i| starts[i + 1] += starts[i];
    const cursors = try gpa.dupe(u32, starts[0..n]);
    defer gpa.free(cursors);
    made.others.items.len = rows.others.items.len;
    made.values.items.len = rows.others.items.len;
    for (0..n) |j| for (rows.starts.items[j]..rows.starts.items[j + 1]) |k| {
        const cursor = &cursors[rows.others.items[k]];
        made.others.items[cursor.*] = @intCast(j);
        made.values.items[cursor.*] = rows.values.items[k];
        cursor.* += 1;
    };
    return made;
}

fn sweepsOf(gpa: Allocator, lower: *const Rows, upper: *const Rows, pivots: []const f64, products: u64) Allocator.Error!Sweeps {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const memory = arena.allocator();
    const down: Side = try .init(memory, gpa, lower.starts.items, lower.others.items, lower.values.items, .down);
    const up: Side = try .init(memory, gpa, upper.starts.items, upper.others.items, upper.values.items, .up);
    const inverse = try memory.alloc(f32, pivots.len);
    for (inverse, pivots) |*value, pivot| value.* = @floatCast(1 / pivot);
    const entries: u32 = @intCast(lower.others.items.len + upper.others.items.len);
    // Last: the arena is copied into the result, so nothing may allocate after it.
    return .{ .arena = arena, .down = down, .up = up, .inverse = inverse, .entries = entries, .products = products };
}
