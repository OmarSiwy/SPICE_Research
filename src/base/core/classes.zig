//! Classes of a circuit as index sets: a circuit, or a directed pattern, in;
//! blocks of unknowns out, each block's members ascending and each
//! unknown's block, computed once per topology and never baked into an
//! ordering (a solver orders a block as it likes). Two classes:
//! - mesh blocks: the supply meshes a torn solver factors on their own. A
//!   mesh block is a connected component of the circuit's linear network
//!   (its resistors and voltage sources; a source joins its two terminals
//!   and its branch unknown) that holds a supply (a constant source, or a
//!   resistor to ground) and at least `unknowns_min` unknowns. A device
//!   terminal on the network belongs to its component (a tap on a rail),
//!   but no device joins two components, and no capacitor does
//!   (docs/DECISIONS.md TK1).
//! - strongly connected components of a directed pattern, an edge running
//!   from each column to every row it holds (row `i` reads unknown `j`): on
//!   `G`'s own pattern, the DC dependency graph P4 solves in waves. Every
//!   unknown is in one; they come in topological order, so every edge runs
//!   inside a component or from an earlier one to a later one.
//! The coupling capacitors, the third class the brief names, are already a
//! table of the circuit (`Circuit.coupling_capacitors`).
//! Cites: build brief 4.2 ("Classes as index sets, not baked into the
//! ordering"); round 3 `netlists/lib.py` and round 4 `bigdesigns/lib.py`
//! (`Ckt.assemble`: the mesh is what a supply pin reaches through resistors
//! without crossing a device); Tarjan, "Depth-first search and linear graph
//! algorithms", SIAM J. Comput. 1(2), 1972 (one depth-first search, here
//! with an explicit stack).
//!
//! Contents:
//! - `pub const Blocks = struct`: blocks of unknowns, both ways.
//!     - `pub const outside: u32`: the block of an unknown in none.
//!     - `pub fn count(blocks: Blocks) u32`
//!     - `pub fn unknownsOf(blocks: Blocks, block: u32) []const u32`
//!     - `pub fn deinit(blocks: *Blocks, gpa: Allocator) void`
//! - `pub fn meshBlocks(gpa: Allocator, circuit: *const Circuit, unknowns_min: u32) Allocator.Error!Blocks`
//! - `pub fn stronglyConnected(gpa: Allocator, pattern: Pattern) Allocator.Error!Blocks`
//! - `pub fn knownOf(gpa: Allocator, circuit: *const Circuit) Allocator.Error![]bool`: the nodes that ideal sources alone hold.
//! - `pub fn find(parent: []u32, unknown: u32) u32`, `pub fn join(parent: []u32, size: []u32, a: u32, b: u32) void`: sets of unknowns.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Circuit = @import("circuit.zig").Circuit;
const ground = @import("circuit.zig").ground;
const Pattern = @import("pattern.zig").Pattern;

/// Blocks of unknowns, as two views of one partition: the block of each
/// unknown, and the unknowns of each block. Owned by the caller of the
/// function that made it.
pub const Blocks = struct {
    /// Per unknown: its block, or `outside`.
    block_of: []u32,
    /// Block `b` holds `members[starts[b] .. starts[b + 1]]`; `count() + 1` long.
    starts: []u32,
    /// The unknowns of every block, block by block, each block ascending.
    members: []u32,

    /// The block of an unknown that is in none.
    pub const outside: u32 = std.math.maxInt(u32);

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
        assert(blocks.members.len <= blocks.block_of.len);
        gpa.free(blocks.block_of);
        gpa.free(blocks.starts);
        gpa.free(blocks.members);
        blocks.* = undefined;
    }
};

/// A discovery index no unknown has yet.
const unvisited: u32 = std.math.maxInt(u32);
/// The label of a component that is a block but has no number yet.
const pending: u32 = std.math.maxInt(u32) - 1;

comptime {
    // A block number is below the unknown count, which is at most `index_max`.
    assert(pending > @import("handles.zig").index_max - 1);
    assert(pending != Blocks.outside);
}

/// The mesh blocks of `circuit`: the components of its linear network that
/// hold a supply and at least `unknowns_min` unknowns, numbered in the
/// order of their lowest unknown. Caller owns the result and must `deinit`
/// it with `gpa`; scratch comes from `gpa` and is freed before return.
/// Asserts that `unknowns_min >= 1`.
pub fn meshBlocks(gpa: Allocator, circuit: *const Circuit, unknowns_min: u32) Allocator.Error!Blocks {
    assert(unknowns_min >= 1);
    const n = circuit.unknown_count;
    const scratch = try gpa.alloc(u32, 2 * @as(usize, n));
    defer gpa.free(scratch);
    const parent = scratch[0..n];
    const size = scratch[n..];
    const supplied = try gpa.alloc(bool, n);
    defer gpa.free(supplied);
    for (parent, 0..) |*root, unknown| root.* = @intCast(unknown);
    @memset(size, 1);
    @memset(supplied, false);

    // The network: every resistor and source; a supply marks its unknowns.
    const resistors = circuit.resistors;
    for (resistors.a, resistors.b) |a, b| {
        if (a == ground or b == ground) {
            supplied[(if (a == ground) b else a).index()] = true;
            continue;
        }
        join(parent, size, a.index(), b.index());
    }
    const sources = circuit.voltage_sources;
    for (sources.plus, sources.minus, sources.shapes, 0..) |plus, minus, shape, k| {
        const branch: u32 = @intCast(sources.first_branch.index() + k);
        supplied[branch] = supplied[branch] or shape == .constant;
        for ([_]@TypeOf(plus){ plus, minus }) |terminal| {
            if (terminal != ground) join(parent, size, branch, terminal.index());
        }
    }

    // Per root: whether its component holds a supply, then whether it is a
    // block; `size` then holds per root its label: `pending` until its
    // lowest unknown numbers it, or `outside`.
    for (supplied, 0..) |flag, unknown| {
        const root = find(parent, @intCast(unknown));
        supplied[root] = supplied[root] or flag;
    }
    for (0..n) |unknown| {
        if (find(parent, @intCast(unknown)) != unknown) continue;
        size[unknown] = if (supplied[unknown] and size[unknown] >= unknowns_min) pending else Blocks.outside;
    }
    const block_of = try gpa.alloc(u32, n);
    errdefer gpa.free(block_of);
    var block_count: u32 = 0;
    var member_count: u32 = 0;
    for (block_of, 0..) |*block, unknown| {
        const label = &size[find(parent, @intCast(unknown))];
        if (label.* == pending) {
            label.* = block_count;
            block_count += 1;
        }
        block.* = label.*;
        member_count += @intFromBool(label.* != Blocks.outside);
    }
    assert(block_count <= member_count);
    return gather(gpa, block_of, block_count, member_count);
}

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
    return gather(gpa, block_of, emitted, n);
}

/// Per unknown of `circuit`, then ground, whether ideal sources alone hold it against ground: its volts are known whatever the rest does. What a linear device makes of
/// them is then a known current and no path: a current source is such a pair. The caller owns it. Errors: `OutOfMemory`.
pub fn knownOf(gpa: Allocator, circuit: *const Circuit) Allocator.Error![]bool {
    const n = circuit.unknown_count;
    const scratch = try gpa.alloc(u32, 2 * (@as(usize, n) + 1));
    defer gpa.free(scratch);
    const parent, const size = .{ scratch[0 .. n + 1], scratch[n + 1 ..] };
    for (parent, 0..) |*root, unknown| root.* = @intCast(unknown);
    @memset(size, 1);
    const sources = circuit.voltage_sources;
    for (sources.plus, sources.minus) |a, b| join(parent, size, if (a == ground) n else a.index(), if (b == ground) n else b.index());
    const known = try gpa.alloc(bool, n + 1);
    for (known, 0..) |*is, unknown| is.* = find(parent, @intCast(unknown)) == find(parent, n);
    return known;
}

/// The root of `unknown`'s set among sets joined by `join`, halving the path on the way. Every unknown begins as its own parent.
pub fn find(parent: []u32, unknown: u32) u32 {
    var at = unknown;
    var steps: usize = 0;
    while (parent[at] != at) : (steps += 1) {
        assert(steps < parent.len);
        parent[at] = parent[parent[at]];
        at = parent[at];
    }
    return at;
}

/// Joins the sets of `a` and `b`, the smaller under the larger. `size` begins as one an unknown.
pub fn join(parent: []u32, size: []u32, a: u32, b: u32) void {
    var root_a = find(parent, a);
    var root_b = find(parent, b);
    if (root_a == root_b) return;
    if (size[root_a] < size[root_b]) std.mem.swap(u32, &root_a, &root_b);
    parent[root_b] = root_a;
    size[root_a] += size[root_b];
    assert(find(parent, b) == root_a);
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
fn gather(gpa: Allocator, block_of: []u32, block_count: u32, member_count: u32) Allocator.Error!Blocks {
    const starts = try gpa.alloc(u32, @as(usize, block_count) + 1);
    errdefer gpa.free(starts);
    const members = try gpa.alloc(u32, member_count);
    errdefer gpa.free(members);
    @memset(starts, 0);
    for (block_of) |block| {
        if (block != Blocks.outside) starts[block + 1] += 1;
    }
    for (1..starts.len) |block| starts[block] += starts[block - 1];
    assert(starts[block_count] == member_count);
    // Each block's next free position, walking unknowns in order.
    const filled = try gpa.dupe(u32, starts[0..block_count]);
    defer gpa.free(filled);
    for (block_of, 0..) |block, unknown| {
        if (block == Blocks.outside) continue;
        members[filled[block]] = @intCast(unknown);
        filled[block] += 1;
    }
    return .{ .block_of = block_of, .starts = starts, .members = members };
}

// ---- tests ----

const testing = std.testing;
const Builder = @import("circuit.zig").Builder;
const NodeId = @import("circuit.zig").NodeId;

test "meshBlocks finds the supplied networks a hand count gives, taps included" {
    // Oracle: the circuit's components counted by hand from its construction.
    // Two supply grids of `side` x `side` points (one fed by a constant source,
    // one by a resistor to ground), a pulse-driven RC wire (no supply), a
    // two-node network tied by a constant source (three unknowns with its
    // branch, below a threshold of four),
    // and a device batch bridging every grid with every wire. Each grid is
    // one block of side^2 unknowns (plus the source's branch for the first);
    // the devices, the coupling capacitors and the wire join nothing.
    const gpa = testing.allocator;
    const side = 6;
    const grid = side * side;
    var points: [2][grid]NodeId = undefined;
    var wire: [8]NodeId = undefined;
    var small: [2]NodeId = undefined;
    var circuit = built: {
        var builder: Builder = try .init(gpa, .{
            .nodes = 2 * grid + 8 + 2,
            .voltage_sources = 3,
            .waveform_values = 7,
            .resistors = 2 * 2 * side * (side - 1) + 8 + 1 + 1,
            .capacitors = 4,
            .batches = 1,
        });
        errdefer builder.deinit();
        for (&points) |*plane| for (plane, 0..) |*point, index| {
            point.* = builder.node("");
            if (index % side > 0) builder.resistor(plane[index - 1], point.*, 0.5);
            if (index >= side) builder.resistor(plane[index - side], point.*, 0.5);
        };
        builder.voltageSource(points[0][0], ground, 1.8);
        builder.resistor(points[1][grid - 1], ground, 0.1);
        for (&wire, 0..) |*node, index| {
            node.* = builder.node("");
            if (index > 0) builder.resistor(wire[index - 1], node.*, 50);
        }
        builder.voltageWaveform(wire[0], ground, .{ .pulse = .{ .low = 0, .high = 1, .delay = 0, .rise = 1e-12, .fall = 1e-12, .width = 1e-9, .period = 2e-9 } });
        small = .{ builder.node(""), builder.node("") };
        builder.resistor(small[0], small[1], 1);
        builder.voltageSource(small[0], ground, 1);
        builder.capacitor(points[0][3], wire[2], 1e-15);
        builder.capacitor(points[1][3], wire[5], 1e-15);
        builder.capacitor(wire[7], ground, 1e-15);
        builder.capacitor(points[0][grid - 1], points[1][0], 1e-15);
        const bridge = try builder.batch(.{ .kind = 1, .terminal_count = 3, .field_count = 1, .plane = .iteration, .card = &.{0} }, 2);
        builder.instance(bridge, &.{ points[0][7], wire[4], points[1][7] }, &.{1});
        builder.instance(bridge, &.{ points[1][9], wire[6], small[1] }, &.{1});
        break :built try builder.finish();
    };
    defer circuit.deinit();

    var blocks = try meshBlocks(gpa, &circuit, 4);
    defer blocks.deinit(gpa);
    try testing.expectEqual(@as(u32, 2), blocks.count());
    const first_branch = circuit.voltage_sources.first_branch.index();
    try testing.expectEqual(@as(usize, grid + 1), blocks.unknownsOf(0).len);
    try testing.expectEqual(@as(usize, grid), blocks.unknownsOf(1).len);
    for (points[0]) |point| try testing.expectEqual(@as(u32, 0), blocks.block_of[point.index()]);
    for (points[1]) |point| try testing.expectEqual(@as(u32, 1), blocks.block_of[point.index()]);
    try testing.expectEqual(@as(u32, 0), blocks.block_of[first_branch]);
    for (wire) |node| try testing.expectEqual(Blocks.outside, blocks.block_of[node.index()]);
    for (small) |node| try testing.expectEqual(Blocks.outside, blocks.block_of[node.index()]);
    try testing.expectEqual(Blocks.outside, blocks.block_of[first_branch + 1]);

    // At a threshold of 3 the tied pair and its source's branch are a third block.
    var loose = try meshBlocks(gpa, &circuit, 3);
    defer loose.deinit(gpa);
    try testing.expectEqual(@as(u32, 3), loose.count());
    try testing.expectEqualSlices(u32, &.{ small[0].index(), small[1].index(), first_branch + 2 }, loose.unknownsOf(2));
}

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
