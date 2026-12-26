//! One coarsening step of a bisection: a graph in; the next coarser graph
//! and each vertex's coarse vertex out. Vertices are visited in a random
//! order biased toward low degree; each unmatched one is matched with an
//! unmatched neighbour (the first one, while every edge weighs the same;
//! across the heaviest edge after), within a weight cap. When more than a
//! tenth stay unmatched, pairs two hops apart are matched too: leaves of
//! one vertex, then vertices with identical neighbours, then any two that
//! share a neighbour. Matched pairs contract to one vertex; parallel edges
//! merge with their weights summed.
//! Cites: Karypis and Kumar, SIAM J. Sci. Comput. 20(1), 1998, 3.1
//! (random and heavy-edge matching); METIS 5 `coarsen.c` (`Match_RM`,
//! `Match_SHEM`, `Match_2Hop`, `Match_2HopAny`, `Match_2HopAll`,
//! `CreateCoarseGraph`), design followed: the degree-biased visit, the cap,
//! the 2-hop trigger at a tenth unmatched and its three stages.
//!
//! Contents:
//! - `pub const Matching = enum`: which neighbour a vertex takes.
//! - `pub fn coarsen(arena: Allocator, fine: Graph, map: []u32, weight_max: u32, matching: Matching, random: std.Random) Allocator.Error!Graph`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const graphs = @import("graph.zig");
const Graph = graphs.Graph;
const none = graphs.none;

/// Which unmatched neighbour a vertex is matched with: the first one, or
/// the one across the heaviest edge. The first serves a graph whose edges
/// all weigh the same, where heavy edges say nothing.
pub const Matching = enum { random, heavy_edge };

/// The coarser graph of `fine` and, in `map`, each fine vertex's coarse
/// vertex. A vertex below `weight_max` is matched only with a neighbour
/// that keeps the pair within it; two-hop pairs ignore the cap, as METIS's
/// do. Coarse vertices are numbered in the order of their lowest member.
/// The fine graph must have no vertex without neighbours.
pub fn coarsen(arena: Allocator, fine: Graph, map: []u32, weight_max: u32, matching: Matching, random: std.Random) Allocator.Error!Graph {
    const size = fine.count();
    assert(map.len == size);
    assert(size >= 2);
    const partner = try arena.alloc(u32, size);
    const visit = try arena.alloc(u32, size);
    try visitOrder(arena, fine, random, visit);

    @memset(partner, none);
    var unmatched: u32 = 0;
    for (visit) |vertex| {
        if (partner[vertex] != none) continue;
        var best = vertex;
        const own = fine.vertex_weights[vertex];
        if (own < weight_max) {
            assert(fine.adjacent(vertex).len > 0);
            var heaviest: u32 = 0;
            for (fine.adjacent(vertex), fine.weights(vertex)) |other, weight| {
                if (partner[other] != none or own + fine.vertex_weights[other] > weight_max) continue;
                if (matching == .random) {
                    best = other;
                    break;
                }
                if (weight > heaviest) {
                    best = other;
                    heaviest = weight;
                }
            }
            // Light and alone: left for the two-hop matching.
            if (best == vertex and 2 * own < weight_max) {
                unmatched += 1;
                continue;
            }
        }
        partner[vertex] = best;
        partner[best] = vertex;
    }
    if (unmatched > size / 10) try matchTwoHops(arena, fine, visit, partner, &unmatched);

    var coarse_count: u32 = 0;
    for (partner, 0..) |*other, index| {
        const vertex: u32 = @intCast(index);
        if (other.* == none) other.* = vertex;
        if (vertex <= other.*) {
            map[vertex] = coarse_count;
            map[other.*] = coarse_count;
            coarse_count += 1;
        }
    }
    const coarse = try contract(arena, fine, partner, map, coarse_count);
    assert(coarse.totalWeight() == fine.totalWeight());
    return coarse;
}

// ---- private ----

/// METIS's visit order: a random order (`permute`, n / 8 exchanges),
/// stably sorted by the square root of one plus the degree, capped at four
/// times the average degree.
fn visitOrder(arena: Allocator, fine: Graph, random: std.Random, visit: []u32) Allocator.Error!void {
    const size = fine.count();
    const mixed = try arena.alloc(u32, size);
    for (mixed, 0..) |*vertex, index| vertex.* = @intCast(index);
    graphs.permute(random, mixed, size / 8);
    const cap: u32 = 4 * @as(u32, @intCast(fine.neighbours.len / size));
    const buckets = try arena.alloc(u32, cap + 2);
    @memset(buckets, 0);
    for (mixed) |vertex| buckets[keyOf(fine, vertex, cap) + 1] += 1;
    for (1..buckets.len) |at| buckets[at] += buckets[at - 1];
    for (mixed) |vertex| {
        const key = keyOf(fine, vertex, cap);
        visit[buckets[key]] = vertex;
        buckets[key] += 1;
    }
    assert(buckets[cap] == size);
}

fn keyOf(fine: Graph, vertex: u32, cap: u32) u32 {
    const degree: u32 = @intCast(fine.adjacent(vertex).len);
    return @min(std.math.sqrt(1 + degree), cap);
}

/// METIS's `Match_2Hop`: leaves first (`any` below degree 2), then equal
/// neighbour lists (`all` below 64), then shared neighbours below degree 3
/// and of any degree while more than 15% and 20% stay unmatched.
fn matchTwoHops(arena: Allocator, fine: Graph, visit: []const u32, partner: []u32, unmatched: *u32) Allocator.Error!void {
    const size = fine.count();
    try matchShared(arena, fine, visit, partner, unmatched, 2);
    try matchEqual(arena, fine, visit, partner, unmatched, 64);
    if (unmatched.* > 3 * size / 20) try matchShared(arena, fine, visit, partner, unmatched, 3);
    if (unmatched.* > size / 5) try matchShared(arena, fine, visit, partner, unmatched, size);
}

/// Matches unmatched vertices below `degree_max` that share a neighbour:
/// under each vertex, its unmatched low-degree neighbours in visit order,
/// paired from both ends.
fn matchShared(arena: Allocator, fine: Graph, visit: []const u32, partner: []u32, unmatched: *u32, degree_max: u32) Allocator.Error!void {
    const size = fine.count();
    const starts = try arena.alloc(u32, size + 1);
    @memset(starts, 0);
    for (0..size) |index| {
        const vertex: u32 = @intCast(index);
        if (partner[vertex] != none or fine.adjacent(vertex).len >= degree_max) continue;
        for (fine.adjacent(vertex)) |other| starts[other + 1] += 1;
    }
    for (1..size + 1) |at| starts[at] += starts[at - 1];
    const listed = try arena.alloc(u32, starts[size]);
    const cursor = try arena.alloc(u32, size);
    @memcpy(cursor, starts[0..size]);
    for (visit) |vertex| {
        if (partner[vertex] != none or fine.adjacent(vertex).len >= degree_max) continue;
        for (fine.adjacent(vertex)) |other| {
            listed[cursor[other]] = vertex;
            cursor[other] += 1;
        }
    }
    for (visit) |hub| {
        const under = listed[starts[hub]..starts[hub + 1]];
        if (under.len < 2) continue;
        var high = under.len;
        for (under, 0..) |low_vertex, low| {
            if (low >= high) break;
            if (partner[low_vertex] != none) continue;
            while (high > low + 1) {
                high -= 1;
                const high_vertex = under[high];
                if (partner[high_vertex] != none) continue;
                partner[low_vertex] = high_vertex;
                partner[high_vertex] = low_vertex;
                unmatched.* -= 2;
                break;
            }
        }
    }
}

/// Matches unmatched vertices of degree 2 to `degree_max` whose neighbour
/// lists are equal: candidates sorted by a key of their neighbours' sum
/// and degree, each compared with the next ones of the same key.
fn matchEqual(arena: Allocator, fine: Graph, visit: []const u32, partner: []u32, unmatched: *u32, degree_max: u32) Allocator.Error!void {
    const Candidate = struct { key: u64, rank: u32, vertex: u32 };
    var count: usize = 0;
    for (visit) |vertex| {
        const degree = fine.adjacent(vertex).len;
        count += @intFromBool(partner[vertex] == none and degree > 1 and degree < degree_max);
    }
    const candidates = try arena.alloc(Candidate, count);
    var written: usize = 0;
    for (visit, 0..) |vertex, rank| {
        const degree = fine.adjacent(vertex).len;
        if (partner[vertex] != none or degree <= 1 or degree >= degree_max) continue;
        var sum: u64 = 0;
        for (fine.adjacent(vertex)) |other| sum += other;
        candidates[written] = .{ .key = sum * degree_max + degree, .rank = @intCast(rank), .vertex = vertex };
        written += 1;
    }
    assert(written == count);
    // Equal keys keep the visit order.
    std.sort.pdq(Candidate, candidates, {}, struct {
        fn less(_: void, left: Candidate, right: Candidate) bool {
            return left.key < right.key or (left.key == right.key and left.rank < right.rank);
        }
    }.less);
    const mark = try arena.alloc(u32, fine.count());
    @memset(mark, none);
    for (candidates, 0..) |first, at| {
        if (partner[first.vertex] != none) continue;
        for (fine.adjacent(first.vertex)) |other| mark[other] = first.vertex;
        for (candidates[at + 1 ..]) |second| {
            if (second.key != first.key) break;
            if (partner[second.vertex] != none) continue;
            const same = for (fine.adjacent(second.vertex)) |other| {
                if (mark[other] != first.vertex) break false;
            } else true;
            if (!same) continue;
            partner[first.vertex] = second.vertex;
            partner[second.vertex] = first.vertex;
            unmatched.* -= 2;
            break;
        }
    }
}

/// The coarse graph of a matching: each pair's weights summed, each coarse
/// neighbour listed once with the weights of the edges it stands for.
fn contract(arena: Allocator, fine: Graph, partner: []const u32, map: []const u32, coarse_count: u32) Allocator.Error!Graph {
    const coarse: Graph = .{
        .starts = try arena.alloc(u32, coarse_count + 1),
        .neighbours = try arena.alloc(u32, fine.neighbours.len),
        .edge_weights = try arena.alloc(u32, fine.neighbours.len),
        .vertex_weights = try arena.alloc(u32, coarse_count),
    };
    // The slot of each coarse neighbour in the list being written; older slots are stale.
    const slot = try arena.alloc(u32, coarse_count);
    @memset(slot, none);
    var written: u32 = 0;
    var coarse_vertex: u32 = 0;
    for (partner, 0..) |other, index| {
        const vertex: u32 = @intCast(index);
        if (vertex > other) continue;
        assert(map[vertex] == coarse_vertex);
        const start = written;
        coarse.starts[coarse_vertex] = start;
        const members = [2]u32{ vertex, other };
        var weight: u32 = 0;
        for (members[0..if (other == vertex) 1 else 2]) |member| {
            weight += fine.vertex_weights[member];
            for (fine.adjacent(member), fine.weights(member)) |neighbour, edge_weight| {
                const target = map[neighbour];
                if (target == coarse_vertex) continue;
                if (slot[target] == none or slot[target] < start) {
                    slot[target] = written;
                    coarse.neighbours[written] = target;
                    coarse.edge_weights[written] = edge_weight;
                    written += 1;
                } else coarse.edge_weights[slot[target]] += edge_weight;
            }
        }
        coarse.vertex_weights[coarse_vertex] = weight;
        coarse_vertex += 1;
    }
    assert(coarse_vertex == coarse_count);
    coarse.starts[coarse_count] = written;
    return .{
        .starts = coarse.starts,
        .neighbours = coarse.neighbours[0..written],
        .edge_weights = coarse.edge_weights[0..written],
        .vertex_weights = coarse.vertex_weights,
    };
}

// ---- tests ----

test "coarsening a ladder merges parallel edges and keeps every weight" {
    // Oracle: conservation, counted by hand. A ladder of 2 by 8 vertices (8 rungs, 14
    // rails, 22 edges) matches at most 8 pairs, so the coarse graph has 8 to 15
    // vertices and weighs 16; contracting a pair can join two coarse vertices by two
    // fine edges, which must become one edge weighing 2. So the coarse edge weights,
    // counted at both ends, sum to twice the fine edges that join different pairs, and
    // no coarse vertex lists a neighbour twice or itself.
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const length = 8;
    const size = 2 * length;
    var neighbours: std.ArrayList(u32) = .empty;
    const starts = try allocator.alloc(u32, size + 1);
    for (0..size) |vertex| {
        starts[vertex] = @intCast(neighbours.items.len);
        const rail = vertex / length;
        const at = vertex % length;
        try neighbours.append(allocator, @intCast((1 - rail) * length + at));
        if (at > 0) try neighbours.append(allocator, @intCast(vertex - 1));
        if (at + 1 < length) try neighbours.append(allocator, @intCast(vertex + 1));
    }
    starts[size] = @intCast(neighbours.items.len);
    const fine: Graph = .{
        .starts = starts,
        .neighbours = neighbours.items,
        .edge_weights = try allocator.alloc(u32, neighbours.items.len),
        .vertex_weights = try allocator.alloc(u32, size),
    };
    @memset(fine.vertex_weights, 1);
    @memset(fine.edge_weights, 1);
    var prng: std.Random.DefaultPrng = .init(3);
    const map = try allocator.alloc(u32, size);
    const coarse = try coarsen(allocator, fine, map, 3, .random, prng.random());
    try std.testing.expect(coarse.count() >= length);
    try std.testing.expect(coarse.count() < size);
    try std.testing.expectEqual(@as(u32, size), coarse.totalWeight());
    var crossing: u32 = 0;
    for (0..size) |vertex| for (fine.adjacent(@intCast(vertex))) |other| {
        crossing += @intFromBool(map[vertex] != map[other]);
    };
    var listed: u32 = 0;
    var doubled: u32 = 0;
    for (0..coarse.count()) |vertex| {
        const adjacent = coarse.adjacent(@intCast(vertex));
        for (adjacent, coarse.weights(@intCast(vertex)), 0..) |other, weight, at| {
            try std.testing.expect(other != vertex);
            for (adjacent[at + 1 ..]) |later| try std.testing.expect(later != other);
            listed += weight;
            doubled += @intFromBool(weight > 1);
        }
    }
    try std.testing.expectEqual(crossing, listed);
    try std.testing.expect(doubled > 0);
}
