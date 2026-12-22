//! The elimination tree of a pivot sequence and its postorder: a pattern
//! and the step each column and each row takes in; each step's parent in
//! the elimination tree of the matched pattern made symmetric (`B + B^T`,
//! `B` the columns moved onto their pivot rows), and an order of the steps
//! that keeps every subtree contiguous, out. Every entry of L and U lies
//! on a path of that tree (George and Ng: LU's fill is within the
//! Cholesky fill of `B + B^T`, whose entries join a step to an ancestor),
//! so any order that keeps each step after its descendants has the same L
//! and U, relabelled: the postorder changes no count of the factor, only
//! which steps sit next to each other. Next to each other is what a
//! supernode needs, and a subtree is what one worker can factor alone.
//! Cites: Liu, "The role of elimination trees in sparse factorization",
//! SIAM J. Matrix Anal. Appl. 11(1), 1990 (the tree, path compression, the
//! postorder); George and Ng, "Symbolic factorization for sparse Gaussian
//! elimination with partial pivoting", SIAM J. Sci. Stat. Comput. 8(6),
//! 1987; Davis, "Direct Methods for Sparse Linear Systems", 2006,
//! `cs_etree` and `cs_post`.
//!
//! Contents:
//! - `pub const none: u32`: a root's parent.
//! - `pub fn parents(gpa: Allocator, column_starts: []const u32, step_of_slot: []const u32, column_of_step: []const u32, parent: []u32) Allocator.Error!void`
//! - `pub fn postorder(gpa: Allocator, parent: []const u32, order: []u32) Allocator.Error!void`
//! - `pub fn postorderSteps(gpa: Allocator, column_starts: []const u32, rows: []const u32, column_of_step: []u32, step_of_row: []u32) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const take = @import("core").take;

/// The parent of a root.
pub const none: u32 = std.math.maxInt(u32);

/// Writes each step's parent in the elimination tree of `B + B^T`, where
/// column `column_of_step[k]` of the pattern is `B`'s column `k` and slot
/// `s`'s row is `B`'s row `step_of_slot[s]`; `none` for a root. Liu's
/// algorithm with path compression, O(nnz alpha). Scratch from `gpa`.
/// Asserts the sizes and that every parent is a later step.
pub fn parents(gpa: Allocator, column_starts: []const u32, step_of_slot: []const u32, column_of_step: []const u32, parent: []u32) Allocator.Error!void {
    const n = parent.len;
    assert(column_of_step.len == n);
    assert(column_starts.len == n + 1);
    const words = try gpa.alloc(u32, 2 * n + 1 + step_of_slot.len);
    defer gpa.free(words);
    var rest = words;
    const ancestor = take(&rest, n);
    const starts = take(&rest, n + 1);
    const earlier = take(&rest, step_of_slot.len);
    // Each off-diagonal entry (a, b) of B joins min(a, b) below max(a, b):
    // listed under the larger step, by a counting sort.
    @memset(starts, 0);
    for (column_of_step, 0..) |column, step| for (step_of_slot[column_starts[column]..column_starts[column + 1]]) |row| {
        if (row != step) starts[@max(row, step) + 1] += 1;
    };
    for (1..n + 1) |at| starts[at] += starts[at - 1];
    @memcpy(ancestor, starts[0..n]);
    for (column_of_step, 0..) |column, step| for (step_of_slot[column_starts[column]..column_starts[column + 1]]) |row| {
        if (row == step) continue;
        const later = @max(row, step);
        earlier[ancestor[later]] = @intCast(@min(row, step));
        ancestor[later] += 1;
    };
    @memset(parent, none);
    @memset(ancestor, none);
    for (0..n) |step| for (earlier[starts[step]..starts[step + 1]]) |first| {
        // Climb from `first` to the root of its tree so far, pointing every
        // step passed at `step`; a root other than `step` takes it as parent.
        var at = first;
        var climbs: usize = 0;
        while (ancestor[at] != none and ancestor[at] != step) : (climbs += 1) {
            assert(climbs <= n);
            const next = ancestor[at];
            ancestor[at] = @intCast(step);
            at = next;
        }
        if (ancestor[at] == none) {
            ancestor[at] = @intCast(step);
            parent[at] = @intCast(step);
        }
    };
    if (std.debug.runtime_safety) for (parent, 0..) |up, step| assert(up == none or up > step);
}

/// Writes a postorder of the forest `parent` (`order[k]` is the step the
/// postorder puts `k`-th): children in ascending order before their
/// parent, the roots in ascending order, so a subtree's steps are
/// contiguous and each step follows its descendants. Scratch from `gpa`.
/// Asserts that every step is placed once.
pub fn postorder(gpa: Allocator, parent: []const u32, order: []u32) Allocator.Error!void {
    const n = parent.len;
    assert(order.len == n);
    const words = try gpa.alloc(u32, 3 * n);
    defer gpa.free(words);
    var rest = words;
    const first_child = take(&rest, n);
    const next_sibling = take(&rest, n);
    const stack = take(&rest, n);
    @memset(first_child, none);
    // Children linked in descending order, so each list ascends.
    var step = n;
    while (step > 0) {
        step -= 1;
        const up = parent[step];
        if (up == none) continue;
        next_sibling[step] = first_child[up];
        first_child[up] = @intCast(step);
    }
    var placed: usize = 0;
    for (parent, 0..) |up, root| {
        if (up != none) continue;
        // Depth first: a step is placed once its last child is.
        var depth: usize = 0;
        stack[0] = @intCast(root);
        while (true) {
            const top = stack[depth];
            if (first_child[top] != none) {
                const child = first_child[top];
                first_child[top] = next_sibling[child];
                depth += 1;
                stack[depth] = child;
                continue;
            }
            order[placed] = top;
            placed += 1;
            if (depth == 0) break;
            depth -= 1;
        }
    }
    assert(placed == n);
}

/// Renumbers the steps of a pivot sequence (`column_of_step`, and
/// `step_of_row` its rows' steps, for the pattern `column_starts`,
/// `rows`) in the postorder of their elimination tree, in place: the same
/// L and U, relabelled, with each subtree's steps contiguous. Scratch from
/// `gpa`. Asserts that the result is a permutation of the steps.
pub fn postorderSteps(gpa: Allocator, column_starts: []const u32, rows: []const u32, column_of_step: []u32, step_of_row: []u32) Allocator.Error!void {
    const n = column_of_step.len;
    assert(step_of_row.len == n);
    const words = try gpa.alloc(u32, 3 * n + rows.len);
    defer gpa.free(words);
    var rest = words;
    const parent = take(&rest, n);
    const order = take(&rest, n);
    const step_of_old = take(&rest, n);
    const step_of_slot = take(&rest, rows.len);
    for (step_of_slot, rows) |*step, row| step.* = step_of_row[row];
    try parents(gpa, column_starts, step_of_slot, column_of_step, parent);
    try postorder(gpa, parent, order);
    for (order, 0..) |old, new| step_of_old[old] = @intCast(new);
    // `parent` is free now: the columns in their new order.
    for (parent, order) |*column, old| column.* = column_of_step[old];
    @memcpy(column_of_step, parent);
    for (step_of_row) |*step| step.* = step_of_old[step.*];
    if (std.debug.runtime_safety) for (column_of_step, 0..) |column, step| assert(column < n and step < n);
}

// ---- tests ----

const testing = std.testing;

/// LU fill without pivoting of the `n` by `n` boolean matrix `filled` (row
/// major, the diagonal set), in place; returns nnz(L + U).
fn fill(n: usize, filled: []bool) u64 {
    for (0..n) |k| for (k + 1..n) |i| if (filled[i * n + k]) for (k + 1..n) |j| {
        if (filled[k * n + j]) filled[i * n + j] = true;
    };
    var count: u64 = 0;
    for (filled[0 .. n * n]) |here| count += @intFromBool(here);
    return count;
}

test "the parents are the Cholesky fill's of B + B^T, and the postorder keeps L and U entry for entry" {
    // Oracle: dense boolean elimination. The parent of step k is the first row below k
    // in column k of the Cholesky fill of B + B^T; the postorder must place every step
    // after its descendants, keep each subtree contiguous, and give an LU fill whose
    // entries are the original's relabelled (George and Ng), on random unsymmetric
    // patterns with a random pivot sequence.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xe7ee);
    const random = prng.random();
    for (0..60) |trial| {
        const n: usize = 1 + trial % 37;
        var present: [37 * 37]bool = undefined;
        for (0..n * n) |at| present[at] = at % (n + 1) == 0 or random.float(f64) < 0.08;
        // The pattern by columns, rows numbered as steps (B itself).
        var starts: [38]u32 = undefined;
        var rows: [37 * 37]u32 = undefined;
        var count: u32 = 0;
        for (0..n) |column| {
            starts[column] = count;
            for (0..n) |row| if (present[row * n + column]) {
                rows[count] = @intCast(row);
                count += 1;
            };
        }
        starts[n] = count;
        var identity: [37]u32 = undefined;
        for (identity[0..n], 0..) |*step, at| step.* = @intCast(at);
        var parent: [37]u32 = undefined;
        try parents(gpa, starts[0 .. n + 1], rows[0..count], identity[0..n], parent[0..n]);
        var cholesky: [37 * 37]bool = undefined;
        for (0..n) |i| for (0..n) |j| {
            cholesky[i * n + j] = present[i * n + j] or present[j * n + i];
        };
        _ = fill(n, cholesky[0 .. n * n]);
        for (0..n) |k| {
            var first: u32 = none;
            for (k + 1..n) |i| if (cholesky[i * n + k]) {
                first = @intCast(i);
                break;
            };
            try testing.expectEqual(first, parent[k]);
        }

        var order: [37]u32 = undefined;
        try postorder(gpa, parent[0..n], order[0..n]);
        var new_of: [37]u32 = undefined;
        for (order[0..n], 0..) |old, new| new_of[old] = @intCast(new);
        var size: [37]u32 = @splat(1);
        for (0..n) |k| if (parent[k] != none) {
            size[parent[k]] += size[k];
        };
        for (0..n) |k| {
            if (parent[k] != none) try testing.expect(new_of[k] < new_of[parent[k]]);
            // A subtree is the size of its root's block ending at the root.
            for (0..n) |other| {
                var up: u32 = @intCast(other);
                while (up != none and up != k) up = parent[up];
                const inside = up == k;
                const at = new_of[other];
                try testing.expectEqual(inside, at <= new_of[k] and at + size[k] > new_of[k]);
            }
        }
        var before: [37 * 37]bool = undefined;
        @memcpy(before[0 .. n * n], present[0 .. n * n]);
        _ = fill(n, before[0 .. n * n]);
        var after: [37 * 37]bool = undefined;
        for (0..n) |i| for (0..n) |j| {
            after[new_of[i] * n + new_of[j]] = present[i * n + j];
        };
        _ = fill(n, after[0 .. n * n]);
        for (0..n) |i| for (0..n) |j| try testing.expectEqual(before[i * n + j], after[new_of[i] * n + new_of[j]]);
    }
}
