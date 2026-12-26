//! The strongly connected components of a directed pattern: a pattern in; blocks of unknowns out, each block's members
//! ascending and each unknown's block, computed once per topology and never baked into an ordering (a solver orders a
//! block as it likes). An edge runs from each column to every row it holds (row `i` reads unknown `j`): on
//! `G`'s own pattern, the DC dependency graph P4 solves in waves. Every
//! unknown is in one; they come in topological order, so every edge runs
//! inside a component or from an earlier one to a later one.
//! Cites: build brief 4.2 ("Classes as index sets, not baked into the
//! ordering"); Tarjan, "Depth-first search and linear graph
//! algorithms", SIAM J. Comput. 1(2), 1972 (one depth-first search, here
//! with an explicit stack).
//!
//! Contents:
//! - `pub const Blocks = struct`: blocks of unknowns, both ways.
//!     - `pub fn count(blocks: Blocks) u32`
//!     - `pub fn unknownsOf(blocks: Blocks, block: u32) []const u32`
//!     - `pub fn deinit(blocks: *Blocks, gpa: Allocator) void`
//! - `pub fn stronglyConnected(gpa: Allocator, pattern: Pattern) Allocator.Error!Blocks`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Pattern = @import("pattern.zig").Pattern;

/// Blocks of unknowns, as two views of one partition: the block of each
/// unknown, and the unknowns of each block. Owned by the caller of the
/// function that made it.
pub const Blocks = struct {
    /// Per unknown: its block.
    block_of: []u32,
    /// Block `b` holds `members[starts[b] .. starts[b + 1]]`; `count() + 1` long.
    starts: []u32,
    /// The unknowns of every block, block by block, each block ascending.
    members: []u32,

    /// How many blocks there are.
    pub fn count(blocks: Blocks) u32 {
        assert(blocks.starts.len >= 1);
        assert(blocks.starts[blocks.starts.len - 1] == blocks.members.len);
        return @intCast(blocks.starts.len - 1);
    }

    /// The unknowns of `block`, ascending.
    /// Asserts that `block` is a block.
    pub fn unknownsOf(blocks: Blocks, block: u32) []const u32 {
        assert(block < blocks.count());
        return blocks.members[blocks.starts[block]..blocks.starts[block + 1]];
    }

    /// Frees the three arrays with the `gpa` that made them. Invalidates every view.
    pub fn deinit(blocks: *Blocks, gpa: Allocator) void {
        assert(blocks.members.len == blocks.block_of.len);
        gpa.free(blocks.block_of);
        gpa.free(blocks.starts);
        gpa.free(blocks.members);
        blocks.* = undefined;
    }
};

/// A discovery index no unknown has yet.
const unvisited: u32 = std.math.maxInt(u32);

/// The strongly connected components of the directed graph whose edges run
/// from each column of `pattern` to every row that column holds, in
/// topological order: an edge never runs from a later component to an
/// earlier one. Every unknown is in exactly one. Caller owns the result and
/// must `deinit` it with `gpa`; scratch comes from `gpa` and is freed
/// before return. O(n + slots), one depth-first search with its own stack.
pub fn stronglyConnected(gpa: Allocator, pattern: Pattern) Allocator.Error!Blocks {
    const n = pattern.unknownCount();
    const scratch = try gpa.alloc(u32, 4 * @as(usize, n));
    defer gpa.free(scratch);
    // Discovery index and low link per unknown; the open-path stack; the
    // search stack of (unknown, next slot to follow).
    const discovered = scratch[0..n];
    const low = scratch[n..][0..n];
    const path = scratch[2 * n ..][0..n];
    const search = scratch[3 * n ..][0..n];
    const next_slot = try gpa.alloc(u32, n);
    defer gpa.free(next_slot);
    const on_path = try gpa.alloc(bool, n);
    defer gpa.free(on_path);
    const block_of = try gpa.alloc(u32, n);
    errdefer gpa.free(block_of);
    @memset(discovered, unvisited);
    @memset(on_path, false);

    var discoveries: u32 = 0;
    var path_top: u32 = 0;
    // Tarjan emits a component after every component it reaches: reverse
    // topological order, numbered down from the last.
    var emitted: u32 = 0;
    for (0..n) |start| {
        if (discovered[start] != unvisited) continue;
        var search_top: u32 = 0;
        open(@intCast(start), pattern, discovered, low, path, &path_top, on_path, search, next_slot, &search_top, &discoveries);
        var steps: u64 = 0;
        while (search_top > 0) : (steps += 1) {
            assert(steps <= 2 * (@as(u64, n) + pattern.slotCount()));
            const unknown = search[search_top - 1];
            const slot = next_slot[unknown];
            if (slot < pattern.column_starts[unknown + 1]) {
                next_slot[unknown] = slot + 1;
                const reached = pattern.row_of[slot].index();
                if (discovered[reached] == unvisited) {
                    open(reached, pattern, discovered, low, path, &path_top, on_path, search, next_slot, &search_top, &discoveries);
                } else if (on_path[reached]) {
                    low[unknown] = @min(low[unknown], discovered[reached]);
                }
                continue;
            }
            // Every edge followed: close the unknown.
            search_top -= 1;
            if (search_top > 0) {
                const caller = search[search_top - 1];
                low[caller] = @min(low[caller], low[unknown]);
            }
            if (low[unknown] != discovered[unknown]) continue;
            while (true) {
                path_top -= 1;
                const member = path[path_top];
                on_path[member] = false;
                block_of[member] = emitted;
                if (member == unknown) break;
            }
            emitted += 1;
        }
    }
    assert(path_top == 0);
    assert(discoveries == n);
    for (block_of) |*block| block.* = emitted - 1 - block.*;
    return gather(gpa, block_of, emitted);
}

// ---- private ----

/// Pushes `unknown` on both stacks with a fresh discovery index.
fn open(unknown: u32, pattern: Pattern, discovered: []u32, low: []u32, path: []u32, path_top: *u32, on_path: []bool, search: []u32, next_slot: []u32, search_top: *u32, discoveries: *u32) void {
    assert(discovered[unknown] == unvisited);
    discovered[unknown] = discoveries.*;
    low[unknown] = discoveries.*;
    discoveries.* += 1;
    path[path_top.*] = unknown;
    path_top.* += 1;
    on_path[unknown] = true;
    search[search_top.*] = unknown;
    search_top.* += 1;
    next_slot[unknown] = pattern.column_starts[unknown];
}

/// The blocks of `block_of` (which the result takes) as members by block,
/// ascending inside each block by a counting sort.
fn gather(gpa: Allocator, block_of: []u32, block_count: u32) Allocator.Error!Blocks {
    const starts = try gpa.alloc(u32, @as(usize, block_count) + 1);
    errdefer gpa.free(starts);
    const members = try gpa.alloc(u32, block_of.len);
    errdefer gpa.free(members);
    @memset(starts, 0);
    for (block_of) |block| starts[block + 1] += 1;
    for (1..starts.len) |block| starts[block] += starts[block - 1];
    assert(starts[block_count] == members.len);
    // Each block's next free position, walking unknowns in order.
    const filled = try gpa.dupe(u32, starts[0..block_count]);
    defer gpa.free(filled);
    for (block_of, 0..) |block, unknown| {
        members[filled[block]] = @intCast(unknown);
        filled[block] += 1;
    }
    return .{ .block_of = block_of, .starts = starts, .members = members };
}

// ---- tests ----

const testing = std.testing;

test "stronglyConnected agrees with reachability both ways and orders the components" {
    // Oracle: Warshall's transitive closure of the same edges, an algorithm that
    // shares nothing with a depth-first search: i and j share a component exactly
    // when each reaches the other. Then every edge must run forwards in the order.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x5cc);
    const random = prng.random();
    for (0..40) |round| {
        const n: u32 = 1 + random.uintLessThan(u32, 24);
        const density = 0.02 + 0.2 * random.float(f64);
        var rows: std.ArrayList(@import("handles.zig").UnknownId) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(@import("handles.zig").UnknownId) = .empty;
        defer columns.deinit(gpa);
        var reach: [24][24]bool = @splat(@splat(false));
        for (0..n) |column| for (0..n) |row| {
            if (row != column and random.float(f64) >= density) continue;
            try rows.append(gpa, .from(row));
            try columns.append(gpa, .from(column));
            reach[column][row] = true;
        };
        var assembly = try @import("pattern.zig").build(gpa, n, rows.items, columns.items);
        defer assembly.deinit(gpa);
        for (0..n) |via| for (0..n) |from| for (0..n) |to| {
            reach[from][to] = reach[from][to] or (reach[from][via] and reach[via][to]);
        };
        var blocks = try stronglyConnected(gpa, assembly.pattern);
        defer blocks.deinit(gpa);
        for (0..n) |a| for (0..n) |b| {
            const together = a == b or (reach[a][b] and reach[b][a]);
            try testing.expectEqual(together, blocks.block_of[a] == blocks.block_of[b]);
        };
        for (rows.items, columns.items) |row, column| try testing.expect(blocks.block_of[column.index()] <= blocks.block_of[row.index()]);
        try testing.expectEqual(@as(usize, n), blocks.members.len);
        _ = round;
    }
}
