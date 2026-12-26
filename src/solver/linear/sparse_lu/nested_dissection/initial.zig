//! The first separator of a bisection, on its coarsest graph: the graph in,
//! a side for every vertex out. A few times, a part is grown breadth-first
//! from a random vertex until it holds about half the weight (the rest
//! within 1.2 of half), and the edge cut between it and the rest is refined
//! by Fiduccia-Mattheyses passes; the lightest cut is kept. Both sides of
//! that cut's boundary become the separator, which two-sided node
//! refinement and then one-sided passes thin.
//! Cites: Karypis and Kumar, SIAM J. Sci. Comput. 20(1), 1998, 4.1
//! (graph growing) and 4.2 (Kernighan-Lin and Fiduccia-Mattheyses gains,
//! locked vertices, rollback to the best); METIS 5 `initpart.c`
//! (`GrowBisection`, `InitSeparator`), `fm.c` (`FM_2WayCutRefine`) and
//! `separator.c` (`ConstructSeparator`), design followed.
//!
//! Contents:
//! - `pub fn separate(arena: Allocator, graph: Graph, tries: u32, workspace: *Workspace, side: []u8) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const graphs = @import("graph.zig");
const separator = @import("separator.zig");
const Graph = graphs.Graph;
const Workspace = separator.Workspace;
const Heap = @import("heap.zig").Heap;
const in_separator = graphs.in_separator;
const none = graphs.none;

/// The per-try scratch of growing and refining an edge cut.
const Scratch = struct {
    queue: []u32,
    touched: []bool,
    /// Per vertex: the edge weight to its own part, and to the other.
    internal: []i64,
    external: []i64,
    /// The vertices with an edge across the cut, and each one's index or `none`.
    boundary: []u32,
    boundary_slot: []u32,
    moved: []u32,
    swaps: []u32,
};

/// Writes a separation of `graph` into `side`: the best of `tries` grown
/// and refined edge cuts, its boundary made the separator and thinned.
/// The graph must be connected and hold at least two vertices.
pub fn separate(arena: Allocator, graph: Graph, tries: u32, workspace: *Workspace, side: []u8) Allocator.Error!void {
    const size = graph.count();
    assert(side.len == size);
    assert(size >= 2);
    assert(tries >= 1);
    const scratch: Scratch = .{
        .queue = try arena.alloc(u32, size),
        .touched = try arena.alloc(bool, size),
        .internal = try arena.alloc(i64, size),
        .external = try arena.alloc(i64, size),
        .boundary = try arena.alloc(u32, size),
        .boundary_slot = try arena.alloc(u32, size),
        .moved = try arena.alloc(u32, size),
        .swaps = try arena.alloc(u32, size),
    };
    const trial = try arena.alloc(u8, size);
    const total = graph.totalWeight();
    var best_cut: i64 = std.math.maxInt(i64);
    for (0..tries) |_| {
        grow(graph, workspace.random, total, scratch, trial);
        const cut = refineCut(graph, workspace, total, scratch, trial);
        if (cut < best_cut) {
            best_cut = cut;
            @memcpy(side, trial);
            if (cut == 0) break;
        }
    }
    assert(best_cut != std.math.maxInt(i64));

    // Both sides of the cut's boundary become the separator, read from the cut.
    @memcpy(trial, side);
    for (0..size) |index| {
        const vertex: u32 = @intCast(index);
        for (graph.adjacent(vertex)) |other| if (trial[other] != trial[vertex]) {
            side[vertex] = in_separator;
            break;
        };
    }
    var part = separator.partition(graph, side, workspace);
    separator.refine(graph, &part, workspace, .two, 1);
    separator.refine(graph, &part, workspace, .one, 4);
    assert(part.weights[in_separator] == separator.partition(graph, side, workspace).weights[in_separator]);
}

// ---- private ----

/// METIS's `GrowBisection`, one try: part A grows breadth-first from a
/// random vertex until part B is at most 1.2 times half the weight; a vertex
/// that would leave B under half over 1.2 is skipped.
fn grow(graph: Graph, random: std.Random, total: u32, scratch: Scratch, side: []u8) void {
    const size = graph.count();
    const most: u64 = @as(u64, total) * 12 / 20;
    const least: u64 = @as(u64, total) * 10 / 24;
    @memset(side, 1);
    @memset(scratch.touched, false);
    var weight_a: u64 = 0;
    var weight_b: u64 = total;
    scratch.queue[0] = random.uintLessThan(u32, size);
    scratch.touched[scratch.queue[0]] = true;
    var head: u32 = 0;
    var tail: u32 = 1;
    // The graph is connected, so the queue empties only once every vertex is taken or skipped.
    while (head < tail) {
        const vertex = scratch.queue[head];
        head += 1;
        const weight = graph.vertex_weights[vertex];
        if (weight_a > 0 and weight_b - weight < least) continue;
        side[vertex] = 0;
        weight_a += weight;
        weight_b -= weight;
        if (weight_b <= most) break;
        for (graph.adjacent(vertex)) |other| if (!scratch.touched[other]) {
            scratch.touched[other] = true;
            scratch.queue[tail] = other;
            tail += 1;
        };
    }
    assert(weight_a + weight_b == total);
    assert(weight_a > 0);
}

/// METIS's `FM_2WayCutRefine` with 10 passes: each move takes the boundary
/// vertex of the part further over its half with the best gain in cut
/// weight; a pass stops after a run without a new best cut that keeps the
/// balance, and rolls back to its best. Returns the cut's weight.
fn refineCut(graph: Graph, workspace: *Workspace, total: u32, scratch: Scratch, side: []u8) i64 {
    const size = graph.count();
    const targets = [2]i64{ total / 2, total - total / 2 };
    var weights = [2]i64{ 0, 0 };
    var cut: i64 = 0;
    var boundary_count: u32 = 0;
    @memset(scratch.boundary_slot, none);
    for (0..size) |index| {
        const vertex: u32 = @intCast(index);
        weights[side[vertex]] += graph.vertex_weights[vertex];
        scratch.internal[vertex] = 0;
        scratch.external[vertex] = 0;
        for (graph.adjacent(vertex), graph.weights(vertex)) |other, weight| {
            if (side[other] == side[vertex]) scratch.internal[vertex] += weight else scratch.external[vertex] += weight;
        }
        cut += scratch.external[vertex];
        if (scratch.external[vertex] > 0) addBoundary(scratch, &boundary_count, vertex);
    }
    cut = @divExact(cut, 2);
    const limit: u32 = @intCast(@min(@max(size / 100, 15), 100));
    const average: i64 = @min(@divTrunc(weights[0] + weights[1], 20), @divTrunc(2 * (weights[0] + weights[1]), size));
    const start_difference = @abs(targets[0] - weights[0]);
    const queues = &workspace.queues;
    @memset(scratch.moved, none);
    for (0..10) |_| {
        queues[0].reset();
        queues[1].reset();
        const initial = cut;
        var best = cut;
        var best_difference = @abs(targets[0] - weights[0]);
        var kept: u32 = 0;
        const shuffled = workspace.shuffled[0..boundary_count];
        @memcpy(shuffled, scratch.boundary[0..boundary_count]);
        graphs.permute(workspace.random, shuffled, boundary_count);
        for (shuffled) |vertex| queues[side[vertex]].insert(vertex, scratch.external[vertex] - scratch.internal[vertex]);
        var swaps: u32 = 0;
        while (swaps < size) : (swaps += 1) {
            const from: u8 = if (targets[0] - weights[0] < targets[1] - weights[1]) 0 else 1;
            const to = 1 - from;
            const vertex = queues[from].pop() orelse break;
            const gain = scratch.external[vertex] - scratch.internal[vertex];
            cut -= gain;
            weights[from] -= graph.vertex_weights[vertex];
            weights[to] += graph.vertex_weights[vertex];
            const difference = @abs(targets[0] - weights[0]);
            if ((cut < best and difference <= start_difference + @as(u64, @intCast(average))) or (cut == best and difference < best_difference)) {
                best = cut;
                best_difference = difference;
                kept = swaps + 1;
            } else if (swaps + 1 - kept > limit) {
                cut += gain;
                weights[from] += graph.vertex_weights[vertex];
                weights[to] -= graph.vertex_weights[vertex];
                break;
            }
            side[vertex] = to;
            scratch.moved[vertex] = swaps;
            scratch.swaps[swaps] = vertex;
            flip(graph, side, scratch, &boundary_count, vertex, true, queues);
        }
        for (scratch.swaps[0..swaps]) |vertex| scratch.moved[vertex] = none;
        var at = swaps;
        while (at > kept) {
            at -= 1;
            const vertex = scratch.swaps[at];
            const back = 1 - side[vertex];
            weights[side[vertex]] -= graph.vertex_weights[vertex];
            weights[back] += graph.vertex_weights[vertex];
            side[vertex] = back;
            flip(graph, side, scratch, &boundary_count, vertex, false, queues);
        }
        cut = best;
        if (kept == 0 or best == initial) break;
    }
    assert(cut >= 0);
    return cut;
}

/// The degrees and boundary after `vertex` changed sides; with `queued`,
/// the queues of the vertices not yet moved this pass follow.
fn flip(graph: Graph, side: []const u8, scratch: Scratch, boundary_count: *u32, vertex: u32, comptime queued: bool, queues: *[2]Heap) void {
    std.mem.swap(i64, &scratch.internal[vertex], &scratch.external[vertex]);
    const on_boundary = scratch.boundary_slot[vertex] != none;
    if (scratch.external[vertex] == 0 and on_boundary) removeBoundary(scratch, boundary_count, vertex);
    if (scratch.external[vertex] > 0 and !on_boundary) addBoundary(scratch, boundary_count, vertex);
    for (graph.adjacent(vertex), graph.weights(vertex)) |other, weight| {
        const delta: i64 = if (side[other] == side[vertex]) weight else -@as(i64, weight);
        scratch.internal[other] += delta;
        scratch.external[other] -= delta;
        const queue = &queues[side[other]];
        const live = queued and scratch.moved[other] == none;
        const gain = scratch.external[other] - scratch.internal[other];
        if (scratch.boundary_slot[other] != none) {
            if (scratch.external[other] == 0) {
                removeBoundary(scratch, boundary_count, other);
                if (live) queue.remove(other);
            } else if (live) queue.update(other, gain);
        } else if (scratch.external[other] > 0) {
            addBoundary(scratch, boundary_count, other);
            if (live) queue.insert(other, gain);
        }
    }
}

fn addBoundary(scratch: Scratch, count: *u32, vertex: u32) void {
    assert(scratch.boundary_slot[vertex] == none);
    scratch.boundary[count.*] = vertex;
    scratch.boundary_slot[vertex] = count.*;
    count.* += 1;
}

fn removeBoundary(scratch: Scratch, count: *u32, vertex: u32) void {
    const slot = scratch.boundary_slot[vertex];
    assert(slot != none);
    count.* -= 1;
    const last = scratch.boundary[count.*];
    scratch.boundary[slot] = last;
    scratch.boundary_slot[last] = slot;
    scratch.boundary_slot[vertex] = none;
}
