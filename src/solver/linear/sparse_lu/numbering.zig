//! Minimum degree that costs about the same whatever numbers the unknowns
//! carry. The number breaks every tie for the least degree, and on a thick
//! structure ties are most of the choices: one supply mesh under 60
//! numberings costs 6.2 to 8.6 million pairs a factor (1.40x), an SRAM array
//! 6.7 to 9.7 (1.45x). A second run on the breadth-first numbering from the
//! structure's edge, whose ties follow neighbours, spreads less and is
//! usually the cheaper; the caller's own numbering, laid out by a person or
//! a generator, often is the cheapest. Both are run where the factor is
//! thick enough to repay the second, and the cheaper by counts is kept:
//! 1.29x and 1.27x over the same numberings.
//! Cites: research round 5, `check/REPORT.md` section 2; George and Liu,
//! "The evolution of the minimum degree ordering algorithm", SIAM Review
//! 31(1), 1989 (section 6: tie-breaking and the initial order);
//! docs/DECISIONS.md SO2.
//!
//! Contents:
//! - `pub const thick_ratio: u64`: the pairs per entry from which a second run repays.
//! - `pub fn order(gpa: Allocator, column_starts: []const u32, rows: []const u32, elimination: []u32) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const take = @import("core").take;
const minimum_degree = @import("minimum_degree.zig");

/// Pairs of the first order per entry of the pattern from which the second
/// run is taken. The run costs about 100 ns an entry, a factor 0.2 ns a
/// pair: at 340 pairs an entry (a supply mesh) the tenth fewer pairs it
/// saves on a poor numbering repay it in 15 factors; a chain has one
/// pair an entry and never pays it.
pub const thick_ratio: u64 = 64;

/// Passes of the search for a vertex at the structure's edge: each starts
/// where the last one ended, and the fourth no longer moves on a mesh.
const edge_passes = 4;

/// Writes `elimination[k]`, the column eliminated at step `k`, as
/// `minimum_degree.order` does on the pattern's A + A^T, trying the
/// breadth-first numbering too on a thick structure. Scratch from `gpa`,
/// freed before it returns. Asserts what `minimum_degree.order` asserts.
pub fn order(gpa: Allocator, column_starts: []const u32, rows: []const u32, elimination: []u32) Allocator.Error!void {
    const n = elimination.len;
    assert(column_starts.len == n + 1);
    const own_pairs = try minimum_degree.order(gpa, column_starts, rows, elimination);
    if (own_pairs < thick_ratio * rows.len or n == 0) return;

    const words = try gpa.alloc(u32, 4 * n + 1 + rows.len);
    defer gpa.free(words);
    var rest = words;
    const vertex_of = take(&rest, n);
    const number_of = take(&rest, n);
    const starts = take(&rest, n + 1);
    const other = take(&rest, n);
    const renamed = rest;
    breadthFirst(column_starts, rows, vertex_of, number_of);
    // The pattern under the new numbers, column by column.
    var filled: u32 = 0;
    for (vertex_of, 0..) |vertex, number| {
        starts[number] = filled;
        for (rows[column_starts[vertex]..column_starts[vertex + 1]]) |row| {
            renamed[filled] = number_of[row];
            filled += 1;
        }
    }
    starts[n] = filled;
    assert(filled == rows.len);
    const other_pairs = try minimum_degree.order(gpa, starts, renamed, other);
    if (other_pairs >= own_pairs) return;
    for (elimination, other) |*column, number| column.* = vertex_of[number];
}

// ---- private ----

/// Numbers the vertices by the reverse of a breadth-first search from a
/// vertex at the structure's edge: `vertex_of[number]` and its inverse.
/// Each part of the structure the search does not reach starts at its
/// lowest vertex.
fn breadthFirst(column_starts: []const u32, rows: []const u32, vertex_of: []u32, number_of: []u32) void {
    const n = vertex_of.len;
    const seen = number_of;
    // The first search starts at a vertex of least degree.
    var start: u32 = 0;
    for (0..n) |vertex| {
        const degree = column_starts[vertex + 1] - column_starts[vertex];
        if (degree < column_starts[start + 1] - column_starts[start]) start = @intCast(vertex);
    }
    for (0..edge_passes) |_| {
        @memset(seen, 0);
        var count: usize = 0;
        var head: usize = 0;
        var root = start;
        var lowest: usize = 0;
        while (count < n) {
            seen[root] = 1;
            vertex_of[count] = root;
            count += 1;
            while (head < count) : (head += 1) {
                const vertex = vertex_of[head];
                for (rows[column_starts[vertex]..column_starts[vertex + 1]]) |row| {
                    if (seen[row] == 1) continue;
                    seen[row] = 1;
                    vertex_of[count] = row;
                    count += 1;
                }
            }
            while (lowest < n and seen[lowest] == 1) lowest += 1;
            root = @intCast(lowest);
        }
        start = vertex_of[n - 1];
    }
    std.mem.reverse(u32, vertex_of);
    for (vertex_of, 0..) |vertex, number| number_of[vertex] = @intCast(number);
}

// ---- tests ----

const core = @import("core");
const Symbolic = @import("symbolic.zig").Symbolic;

test "the order is a permutation, no dearer than minimum degree's alone, and its dearest numbering is cheaper" {
    // Oracle: a metamorphic relation. A 64 by 64 grid under 12 random numberings: the
    // structure is one, so its cost should be. The symbolic step counts each order (checked
    // against a dense elimination in its own file); every order must cost no more than
    // plain minimum degree's on the same numbering, and the dearest must be cheaper.
    const gpa = std.testing.allocator;
    const side = 64;
    const n = side * side;
    var prng: std.Random.DefaultPrng = .init(0x61d3);
    const random = prng.random();
    var number: [n]u32 = undefined;
    for (&number, 0..) |*to, from| to.* = @intCast(from);
    var most: [2]u64 = @splat(0);
    for (0..12) |_| {
        random.shuffle(u32, &number);
        var vertex_of: [n]u32 = undefined;
        for (number, 0..) |to, from| vertex_of[to] = @intCast(from);
        var starts: [n + 1]u32 = undefined;
        var rows: [5 * n]u32 = undefined;
        var filled: u32 = 0;
        for (vertex_of, 0..) |vertex, column| {
            starts[column] = filled;
            for ([_]?usize{ vertex, if (vertex % side > 0) vertex - 1 else null, if (vertex % side + 1 < side) vertex + 1 else null, if (vertex >= side) vertex - side else null, if (vertex + side < n) vertex + side else null }) |maybe| if (maybe) |neighbour| {
                rows[filled] = number[neighbour];
                filled += 1;
            };
        }
        starts[n] = filled;
        var orders: [2][n]u32 = undefined;
        try order(gpa, &starts, rows[0..filled], &orders[0]);
        const plain_pairs = try minimum_degree.order(gpa, &starts, rows[0..filled], &orders[1]);
        var seen: [n]bool = @splat(false);
        for (orders[0]) |column| {
            try std.testing.expect(!seen[column]);
            seen[column] = true;
        }
        var pairs: [2]u64 = undefined;
        for (&pairs, &orders, &most) |*count, *one, *high| {
            const column_of_step = try gpa.dupe(u32, one);
            const step_of_row = try gpa.alloc(u32, n);
            for (one, 0..) |column, step| step_of_row[column] = @intCast(step);
            var counted: Symbolic = try .initOn(gpa, .{ .column_starts = &starts, .row_of = @ptrCast(rows[0..filled]) }, .{ .column_of_step = column_of_step, .step_of_row = step_of_row });
            defer counted.deinit(gpa);
            count.* = counted.counts.pairs;
            high.* = @max(high.*, count.*);
        }
        try std.testing.expectEqual(pairs[1], plain_pairs);
        try std.testing.expect(pairs[0] <= pairs[1]);
    }
    try std.testing.expect(most[0] < most[1]);
}
