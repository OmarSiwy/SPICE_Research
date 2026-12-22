//! The vertex separator of one level and its refinement: a graph and a side
//! for every vertex in; the same sides with a lighter separator (or better
//! balanced parts) out, still a separation (no edge joins part A to part
//! B). Node-based Fiduccia-Mattheyses: a separator vertex moves into a part
//! and pulls its neighbours on the other side into the separator, at a
//! gain of its own weight less theirs; each pass takes the best gain from
//! one priority queue per side (two-sided) or from one side's alone,
//! alternating (one-sided), keeps the parts within 3/5 of the weight,
//! stops after a run without a new best and rolls back to the best it saw.
//! The balance pass moves separator vertices into the lighter part first.
//! Cites: Hendrickson and Rothberg, "Improving the run time and quality of
//! nested dissection ordering", SIAM J. Sci. Comput. 20(2), 1998 (node
//! refinement); METIS 5 `sfm.c` (`FM_2WayNodeRefine2Sided`,
//! `FM_2WayNodeRefine1Sided`, `FM_2WayNodeBalance`) and `srefine.c`
//! (`Compute2WayNodePartitionParams`), design followed: the gains, the
//! queue rules, the stop rule and the 0.6 balance of `ufactor` 200.
//!
//! Contents:
//! - `pub const Workspace = struct`: the scratch of every pass, sized once per bisection.
//!     - `pub fn init(arena: Allocator, capacity: u32, random: std.Random, compressed: bool) Allocator.Error!Workspace`
//! - `pub const Partition = struct`: a level's sides, part weights and separator.
//! - `pub fn partition(graph: Graph, side: []u8, workspace: *Workspace) Partition`
//! - `pub const Sides = enum`: which parts a refinement pass moves into.
//! - `pub fn refine(graph: Graph, part: *Partition, workspace: *Workspace, comptime sides: Sides, passes: u32) void`
//! - `pub fn balance(graph: Graph, part: *Partition, workspace: *Workspace) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const graphs = @import("graph.zig");
const Heap = @import("heap.zig").Heap;
const Graph = graphs.Graph;
const in_separator = graphs.in_separator;
const none = graphs.none;

/// The scratch of every refinement pass of one bisection, sized for its
/// finest graph and reused at every level.
pub const Workspace = struct {
    queues: [2]Heap,
    /// Per vertex during a pass: `unmoved`, `queued_toward[s]` (pulled into
    /// the separator and queued toward side s alone), or the swap that moved it.
    moved: []u32,
    /// The vertex each swap moved.
    swaps: []u32,
    /// The vertices each swap pulled into the separator, swap by swap: a
    /// vertex is pulled at most twice a pass (once queued, once moved).
    pulled: []u32,
    pulled_starts: []u32,
    /// Per vertex: the weight of its neighbours in part A, and in part B;
    /// kept for separator vertices only.
    towards: [2][]u32,
    /// The separator's vertices, and each vertex's index in that list or `none`.
    members: []u32,
    member_slot: []u32,
    shuffled: []u32,
    random: std.Random,
    /// The graph was compressed: METIS lets refinement run longer then.
    compressed: bool,

    /// Scratch for graphs of at most `capacity` vertices, from `arena`.
    pub fn init(arena: Allocator, capacity: u32, random: std.Random, compressed: bool) Allocator.Error!Workspace {
        return .{
            .queues = .{ try .init(arena, capacity), try .init(arena, capacity) },
            .moved = try arena.alloc(u32, capacity),
            .swaps = try arena.alloc(u32, capacity),
            .pulled = try arena.alloc(u32, 2 * @as(usize, capacity)),
            .pulled_starts = try arena.alloc(u32, @as(usize, capacity) + 1),
            .towards = .{ try arena.alloc(u32, capacity), try arena.alloc(u32, capacity) },
            .members = try arena.alloc(u32, capacity),
            .member_slot = try arena.alloc(u32, capacity),
            .shuffled = try arena.alloc(u32, capacity),
            .random = random,
            .compressed = compressed,
        };
    }
};

/// One level's sides with what every pass reads of them: the weights of
/// part A, part B and the separator, and the separator's members and
/// their weights toward each part (views into the workspace).
pub const Partition = struct {
    side: []u8,
    weights: [3]u32,
    towards: [2][]u32,
    members: []u32,
    member_slot: []u32,
    member_count: u32,
};

/// Which parts a refinement pass moves separator vertices into.
pub const Sides = enum { two, one };

/// `moved` of a vertex nothing has touched this pass.
const unmoved: u32 = none;
/// `moved` of a vertex pulled into the separator and queued toward side `s` alone.
const queued_toward = [2]u32{ none - 1, none - 2 };

/// How a move keeps the queues: both sides' (two-sided), the one side's
/// (one-sided), or the balance pass's one queue with no rollback log.
const Mode = enum { two_sided, one_sided, balance };

/// The partition `side` gives `graph`: part weights, the separator's
/// members and their weights toward each part. Asserts that `side` is a
/// separation: no edge joins part A to part B.
pub fn partition(graph: Graph, side: []u8, workspace: *Workspace) Partition {
    const size = graph.count();
    assert(side.len == size);
    assert(workspace.moved.len >= size);
    var part: Partition = .{
        .side = side,
        .weights = .{ 0, 0, 0 },
        .towards = .{ workspace.towards[0][0..size], workspace.towards[1][0..size] },
        .members = workspace.members[0..size],
        .member_slot = workspace.member_slot[0..size],
        .member_count = 0,
    };
    for (0..size) |index| {
        const vertex: u32 = @intCast(index);
        part.weights[side[vertex]] += graph.vertex_weights[vertex];
        part.member_slot[vertex] = none;
        if (side[vertex] != in_separator) {
            if (std.debug.runtime_safety) for (graph.adjacent(vertex)) |other| assert(side[other] == side[vertex] or side[other] == in_separator);
            continue;
        }
        addMember(&part, vertex);
        setTowards(graph, &part, vertex);
    }
    return part;
}

/// Bounded passes of node Fiduccia-Mattheyses on `part` (METIS's
/// `niter`). Two-sided: each move takes the better of the two queues'
/// tops. One-sided: twice as many passes, each moving into one part only,
/// the lighter first. A pass ends after a run of moves without a new best
/// separator weight and rolls back to its best; refinement ends after a
/// pass (a pair, one-sided) that found no better separator. Never makes
/// the separator heavier; asserts that it stays a separation.
pub fn refine(graph: Graph, part: *Partition, workspace: *Workspace, comptime sides: Sides, passes: u32) void {
    const size = graph.count();
    assert(part.side.len == size);
    const bad = badWeight(part.weights[0] + part.weights[1] + part.weights[2]);
    const start_weight = part.weights[in_separator];
    var to: u8 = if (part.weights[0] < part.weights[1]) 1 else 0;
    const pass_count = if (sides == .two) passes else 2 * passes;
    for (0..pass_count) |pass| {
        if (sides == .one) to = 1 - to;
        const queue_count: usize = if (sides == .two) 2 else 1;
        for (workspace.queues[0..queue_count]) |*queue| queue.reset();
        @memset(workspace.moved[0..size], unmoved);
        const initial = part.weights[in_separator];
        var best = initial;
        var kept: u32 = 0;
        var best_difference = absoluteDifference(part.weights[0], part.weights[1]);
        const shuffled = workspace.shuffled[0..part.member_count];
        @memcpy(shuffled, part.members[0..part.member_count]);
        graphs.permute(workspace.random, shuffled, part.member_count);
        for (shuffled) |vertex| {
            if (sides == .two) {
                workspace.queues[0].insert(vertex, gainToward(graph, part, vertex, 0));
                workspace.queues[1].insert(vertex, gainToward(graph, part, vertex, 1));
            } else workspace.queues[0].insert(vertex, gainToward(graph, part, vertex, to));
        }
        const limit: u32 = if (sides == .two)
            (if (workspace.compressed) @min(5 * part.member_count, 400) else @min(2 * part.member_count, 300))
        else
            (if (workspace.compressed) @min(5 * part.member_count, 500) else @min(3 * part.member_count, 300));
        const stall_max: u32 = if (sides == .two) 2 * limit else 3 * limit;

        var swaps: u32 = 0;
        workspace.pulled_starts[0] = 0;
        while (swaps < size) : (swaps += 1) {
            var into: u8 = to;
            var vertex: u32 = undefined;
            if (sides == .two) {
                const tops = [2]?u32{ workspace.queues[0].top(), workspace.queues[1].top() };
                if (tops[0] != null and tops[1] != null) {
                    const gains = [2]i64{ workspace.queues[0].topKey(), workspace.queues[1].topKey() };
                    into = if (gains[0] > gains[1]) 0 else if (gains[0] < gains[1]) 1 else @intCast(pass % 2);
                    if (part.weights[into] + graph.vertex_weights[tops[into].?] > bad) into = 1 - into;
                } else if (tops[0] == null and tops[1] == null) {
                    break;
                } else if (tops[0] != null and part.weights[0] + graph.vertex_weights[tops[0].?] <= bad) {
                    into = 0;
                } else if (tops[1] != null and part.weights[1] + graph.vertex_weights[tops[1].?] <= bad) {
                    into = 1;
                } else break;
                vertex = workspace.queues[into].pop().?;
                if (workspace.moved[vertex] == unmoved) workspace.queues[1 - into].remove(vertex);
            } else {
                vertex = workspace.queues[0].pop() orelse break;
                if (part.weights[into] + graph.vertex_weights[vertex] > bad) break;
            }
            const pulled_at = workspace.pulled_starts[swaps];
            if (pulled_at + graph.adjacent(vertex).len >= workspace.pulled.len) break;
            const other = 1 - into;
            const gain = @as(i64, graph.vertex_weights[vertex]) - part.towards[other][vertex];
            const after: u32 = @intCast(@as(i64, part.weights[in_separator]) - gain);
            const difference = absoluteDifference(part.weights[into] + graph.vertex_weights[vertex], part.weights[other] - part.towards[other][vertex]);
            if (after < best or (after == best and difference < best_difference)) {
                best = after;
                kept = swaps + 1;
                best_difference = difference;
            } else if (swaps + 1 - kept > stall_max or (swaps + 1 - kept > limit and 10 * @as(u64, after) > 11 * @as(u64, best))) break;
            workspace.swaps[swaps] = vertex;
            workspace.moved[vertex] = swaps;
            const mode: Mode = if (sides == .two) .two_sided else .one_sided;
            workspace.pulled_starts[swaps + 1] = move(graph, part, workspace, vertex, into, mode, pulled_at);
            assert(part.weights[in_separator] == after);
        }
        rollBack(graph, part, workspace, swaps, kept);
        assert(part.weights[in_separator] == best);
        const stalled = kept == 0 or best >= initial;
        if (stalled and (sides == .two or pass % 2 == 1)) break;
    }
    assert(part.weights[in_separator] <= start_weight);
}

/// METIS's balance pass: when the heavier part is past 3/5 of the parts'
/// weight and the two differ by more than three average vertices, separator
/// vertices move into the lighter part, best gain first, until it is the
/// heavier or no move that keeps it within the bound gains anything.
pub fn balance(graph: Graph, part: *Partition, workspace: *Workspace) void {
    const size = graph.count();
    assert(part.side.len == size);
    const parts = part.weights[0] + part.weights[1];
    if (@max(part.weights[0], part.weights[1]) < badWeight(parts)) return;
    const total = parts + part.weights[in_separator];
    if (absoluteDifference(part.weights[0], part.weights[1]) < 3 * total / size) return;
    const to: u8 = if (part.weights[0] < part.weights[1]) 0 else 1;
    const other = 1 - to;
    const queue = &workspace.queues[0];
    queue.reset();
    @memset(workspace.moved[0..size], unmoved);
    const shuffled = workspace.shuffled[0..part.member_count];
    @memcpy(shuffled, part.members[0..part.member_count]);
    graphs.permute(workspace.random, shuffled, part.member_count);
    for (shuffled) |vertex| queue.insert(vertex, gainToward(graph, part, vertex, to));
    const start_weight = part.weights[in_separator];
    for (0..size) |_| {
        const vertex = queue.pop() orelse break;
        workspace.moved[vertex] = 0;
        const gain = gainToward(graph, part, vertex, to);
        const bad = badWeight(part.weights[0] + part.weights[1]);
        if (part.weights[to] > part.weights[other]) break;
        if (gain < 0 and part.weights[other] < bad) break;
        if (part.weights[to] + graph.vertex_weights[vertex] > bad) continue;
        _ = move(graph, part, workspace, vertex, to, .balance, 0);
    }
    assert(part.weights[0] + part.weights[1] + part.weights[in_separator] == total);
    if (part.weights[in_separator] > start_weight) assert(part.weights[0] + part.weights[1] < parts);
}

// ---- private ----

/// The heavier part's bound: 0.5 times METIS's 1.2 (`ufactor` 200) of `total`.
fn badWeight(total: u32) u32 {
    return @intCast(@as(u64, total) * 3 / 5);
}

fn absoluteDifference(left: u32, right: u32) u32 {
    return if (left > right) left - right else right - left;
}

/// The separator weight saved by moving separator vertex `vertex` into part `to`.
fn gainToward(graph: Graph, part: *const Partition, vertex: u32, to: u8) i64 {
    assert(part.side[vertex] == in_separator);
    return @as(i64, graph.vertex_weights[vertex]) - part.towards[1 - to][vertex];
}

fn setTowards(graph: Graph, part: *Partition, vertex: u32) void {
    part.towards[0][vertex] = 0;
    part.towards[1][vertex] = 0;
    for (graph.adjacent(vertex)) |other| if (part.side[other] != in_separator) {
        part.towards[part.side[other]][vertex] += graph.vertex_weights[other];
    };
}

fn addMember(part: *Partition, vertex: u32) void {
    assert(part.member_slot[vertex] == none);
    part.members[part.member_count] = vertex;
    part.member_slot[vertex] = part.member_count;
    part.member_count += 1;
}

fn removeMember(part: *Partition, vertex: u32) void {
    const slot = part.member_slot[vertex];
    assert(slot != none);
    part.member_count -= 1;
    const last = part.members[part.member_count];
    part.members[slot] = last;
    part.member_slot[last] = slot;
    part.member_slot[vertex] = none;
}

/// Moves separator vertex `vertex` into part `to`: its neighbours in the
/// other part join the separator (logged from `pulled_at` unless
/// balancing), and every gain the queues hold stays current. Returns the
/// log's new end.
fn move(graph: Graph, part: *Partition, workspace: *Workspace, vertex: u32, to: u8, comptime mode: Mode, pulled_at: u32) u32 {
    assert(part.side[vertex] == in_separator);
    const other = 1 - to;
    const weight = graph.vertex_weights[vertex];
    var pulled_end = pulled_at;
    removeMember(part, vertex);
    part.weights[in_separator] -= weight;
    part.weights[to] += weight;
    part.side[vertex] = to;
    for (graph.adjacent(vertex)) |neighbour| {
        if (part.side[neighbour] == in_separator) {
            const old_gain = gainToward(graph, part, neighbour, other);
            part.towards[to][neighbour] += weight;
            if (mode == .two_sided) {
                const state = workspace.moved[neighbour];
                if (state == unmoved or state == queued_toward[other]) workspace.queues[other].update(neighbour, old_gain - weight);
            }
            continue;
        }
        if (part.side[neighbour] != other) continue;
        // Pulled into the separator.
        if (mode != .balance) {
            workspace.pulled[pulled_end] = neighbour;
            pulled_end += 1;
        }
        const pulled_weight = graph.vertex_weights[neighbour];
        part.side[neighbour] = in_separator;
        part.weights[other] -= pulled_weight;
        part.weights[in_separator] += pulled_weight;
        addMember(part, neighbour);
        part.towards[0][neighbour] = 0;
        part.towards[1][neighbour] = 0;
        for (graph.adjacent(neighbour)) |next| {
            if (part.side[next] != in_separator) {
                part.towards[part.side[next]][neighbour] += graph.vertex_weights[next];
                continue;
            }
            const old_gain = gainToward(graph, part, next, to);
            part.towards[other][next] -= pulled_weight;
            switch (mode) {
                .two_sided => {
                    const state = workspace.moved[next];
                    if (state == unmoved or state == queued_toward[to]) workspace.queues[to].update(next, old_gain + pulled_weight);
                },
                .one_sided => workspace.queues[0].update(next, old_gain + pulled_weight),
                .balance => if (workspace.moved[next] == unmoved) workspace.queues[0].update(next, old_gain + pulled_weight),
            }
        }
        switch (mode) {
            .two_sided => if (workspace.moved[neighbour] == unmoved) {
                workspace.queues[to].insert(neighbour, gainToward(graph, part, neighbour, to));
                workspace.moved[neighbour] = queued_toward[to];
            },
            .one_sided, .balance => workspace.queues[0].insert(neighbour, gainToward(graph, part, neighbour, to)),
        }
    }
    return pulled_end;
}

/// Undoes swaps `kept .. swaps` in reverse: each moved vertex back into the
/// separator, then the vertices it pulled back into the part they left.
fn rollBack(graph: Graph, part: *Partition, workspace: *Workspace, swaps: u32, kept: u32) void {
    assert(kept <= swaps);
    var at = swaps;
    while (at > kept) {
        at -= 1;
        const vertex = workspace.swaps[at];
        const to = part.side[vertex];
        assert(to != in_separator);
        const other = 1 - to;
        const weight = graph.vertex_weights[vertex];
        part.weights[in_separator] += weight;
        part.weights[to] -= weight;
        part.side[vertex] = in_separator;
        addMember(part, vertex);
        part.towards[0][vertex] = 0;
        part.towards[1][vertex] = 0;
        for (graph.adjacent(vertex)) |neighbour| {
            if (part.side[neighbour] == in_separator) {
                part.towards[to][neighbour] -= weight;
            } else part.towards[part.side[neighbour]][vertex] += graph.vertex_weights[neighbour];
        }
        for (workspace.pulled[workspace.pulled_starts[at]..workspace.pulled_starts[at + 1]]) |pulled| {
            assert(part.side[pulled] == in_separator);
            const pulled_weight = graph.vertex_weights[pulled];
            part.side[pulled] = other;
            part.weights[other] += pulled_weight;
            part.weights[in_separator] -= pulled_weight;
            removeMember(part, pulled);
            for (graph.adjacent(pulled)) |next| if (part.side[next] == in_separator) {
                part.towards[other][next] += pulled_weight;
            };
        }
    }
}

// ---- tests ----

const testing = std.testing;

/// A `width` by `height` grid's five-point graph, every weight one.
fn gridGraph(arena: Allocator, width: u32, height: u32) !Graph {
    const size = width * height;
    const graph: Graph = .{
        .starts = try arena.alloc(u32, size + 1),
        .neighbours = try arena.alloc(u32, 4 * size),
        .edge_weights = try arena.alloc(u32, 4 * size),
        .vertex_weights = try arena.alloc(u32, size),
    };
    @memset(graph.vertex_weights, 1);
    @memset(graph.edge_weights, 1);
    var written: u32 = 0;
    for (0..height) |y| for (0..width) |x| {
        const at: u32 = @intCast(x + width * y);
        graph.starts[at] = written;
        const candidates = [_]?u32{
            if (y > 0) at - width else null,
            if (x > 0) at - 1 else null,
            if (x + 1 < width) at + 1 else null,
            if (y + 1 < height) at + width else null,
        };
        for (candidates) |maybe| if (maybe) |other| {
            graph.neighbours[written] = other;
            written += 1;
        };
    };
    graph.starts[size] = written;
    return graph;
}

test "refinement thins a thick separator of a grid to a column and keeps it a separation" {
    // Oracle: the grid's geometry. On a 20 by 9 grid split at columns 8 to 11 (a
    // four-column separator, 36 vertices) the best separator is one column of 9;
    // two-sided refinement must reach a separator of at most 9 + 2, and
    // `partition` asserts on every call that no edge joins A to B. The one-sided
    // passes and the balance pass keep it a separation too.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const width = 20;
    const height = 9;
    const graph = try gridGraph(arena.allocator(), width, height);
    var prng: std.Random.DefaultPrng = .init(1);
    var workspace: Workspace = try .init(arena.allocator(), graph.count(), prng.random(), false);
    inline for (.{ Sides.two, Sides.one }) |sides| {
        const side = try arena.allocator().alloc(u8, graph.count());
        for (side, 0..) |*at, vertex| {
            const x = vertex % width;
            at.* = if (x < 8) 0 else if (x < 12) in_separator else 1;
        }
        var part = partition(graph, side, &workspace);
        try testing.expectEqual(@as(u32, 36), part.weights[in_separator]);
        refine(graph, &part, &workspace, sides, 10);
        try testing.expect(part.weights[in_separator] <= height + 2);
        balance(graph, &part, &workspace);
        const again = partition(graph, side, &workspace);
        try testing.expectEqual(part.weights, again.weights);
    }
}

test "the balance pass moves weight into the lighter part" {
    // Oracle: the bound. A 30 by 5 grid split at column 3 has parts of 15 and 130
    // (past 3/5 of 145); one balance pass must leave the heavier part lighter
    // than it was and the parts within the bound, the separator still a separation.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const width = 30;
    const graph = try gridGraph(arena.allocator(), width, 5);
    var prng: std.Random.DefaultPrng = .init(2);
    var workspace: Workspace = try .init(arena.allocator(), graph.count(), prng.random(), false);
    const side = try arena.allocator().alloc(u8, graph.count());
    for (side, 0..) |*at, vertex| {
        const x = vertex % width;
        at.* = if (x < 3) 0 else if (x == 3) in_separator else 1;
    }
    var part = partition(graph, side, &workspace);
    try testing.expectEqual(@as(u32, 130), part.weights[1]);
    balance(graph, &part, &workspace);
    _ = partition(graph, side, &workspace);
    try testing.expect(part.weights[1] < 130);
    try testing.expect(part.weights[0] > 15);
}
