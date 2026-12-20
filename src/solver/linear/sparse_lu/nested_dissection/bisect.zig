//! One bisection of nested dissection: a connected graph with vertex and
//! edge weights in; a side for every vertex out (part A, part B or the
//! separator) such that no edge joins the two parts, the separator light
//! and the parts balanced within 11/20. Multilevel: the graph is coarsened
//! by heavy-edge matching (visited in a fixed shuffle, no coarse vertex
//! above 1.5 times its share of the coarsest graph) until it is small;
//! there a part is grown greedily to half the weight from each of a few
//! seeds, its edge cut refined, and the lighter side of the cut's boundary
//! taken as the separator; the separator is carried back level by level,
//! each time improved by bounded Fiduccia-Mattheyses passes that move one
//! separator vertex into a part and pull its neighbours on the other side
//! into the separator. Edge weights count the finest graph's edges, so a
//! cut across few lines wins over one across many. Deterministic.
//! Cites: Karypis and Kumar, "A fast and high quality multilevel scheme
//! for partitioning irregular graphs", SIAM J. Sci. Comput. 20(1), 1998, 3
//! (coarsening by heavy-edge matching, projection), 4.1 (greedy graph
//! growing), 4.2 (gains, locked vertices, a pass that stops after a run
//! without improvement and rolls back to its best); the separator
//! refinement is ported from ESpice `development` `src/solver/nd.zig` at
//! a5364cd, weighted here.
//!
//! Contents:
//! - `pub const side_a`, `side_b`, `in_separator`: the sides.
//! - `pub const Graph = struct`: one level, with weights.
//!     - `pub fn count(graph: Graph) u32`, `pub fn adjacent(graph: Graph, vertex: u32) []const u32`, `pub fn weights(graph: Graph, vertex: u32) []const u32`
//!     - `pub fn components(graph: Graph, label: []u32, queue: []u32) u32`
//! - `pub fn bisect(arena: Allocator, finest: Graph, sides: []u32) Allocator.Error!void`
//! - `pub fn weightsOf(graph: Graph, side: []const u32) [3]u64`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

/// Part A.
pub const side_a: u32 = 0;
/// Part B.
pub const side_b: u32 = 1;
/// The separator.
pub const in_separator: u32 = 2;

/// One level of a bisection's hierarchy: a graph with weights. The finest
/// level's weights are one; a coarser vertex weighs what its members do, and
/// an edge between two coarse vertices what the edges between their members do.
pub const Graph = struct {
    starts: []u32,
    neighbours: []u32,
    edge_weights: []u32,
    vertex_weights: []u32,

    pub fn count(graph: Graph) u32 {
        return @intCast(graph.vertex_weights.len);
    }

    pub fn adjacent(graph: Graph, vertex: u32) []const u32 {
        return graph.neighbours[graph.starts[vertex]..graph.starts[vertex + 1]];
    }

    pub fn weights(graph: Graph, vertex: u32) []const u32 {
        return graph.edge_weights[graph.starts[vertex]..graph.starts[vertex + 1]];
    }

    /// Labels each vertex with its component and lists the vertices
    /// component by component in `queue`; returns the component count.
    pub fn components(graph: Graph, label: []u32, queue: []u32) u32 {
        const size = graph.count();
        @memset(label, none);
        var tail: u32 = 0;
        var found: u32 = 0;
        for (0..size) |root| {
            if (label[root] != none) continue;
            label[root] = found;
            queue[tail] = @intCast(root);
            var head = tail;
            tail += 1;
            while (head < tail) : (head += 1) {
                for (graph.adjacent(queue[head])) |other| if (label[other] == none) {
                    label[other] = found;
                    queue[tail] = other;
                    tail += 1;
                };
            }
            found += 1;
        }
        assert(tail == size);
        return found;
    }
};
/// No vertex.
const none: u32 = std.math.maxInt(u32);
/// Coarsening stops at this many vertices, or when a level shrinks by less than a tenth.
const coarsest_size: u32 = 96;
/// Initial bisections tried on the coarsest graph, from seeds spread over it.
const initial_tries = 8;
/// Refinement passes per level, and moves without a new best before a pass stops.
const refine_passes = 8;
const refine_stall = 64;
/// A move may grow a part to the larger of its weight at the start and 11/20 of the whole.
const balance_numerator = 11;
const balance_denominator = 20;

/// Writes a side for every vertex of `finest` (`side_a`, `side_b` or
/// `in_separator`) such that no edge joins the two parts: coarsen, split the
/// coarsest, then carry the separator back, refining it at every level.
/// The graph must be connected.
pub fn bisect(arena: Allocator, finest: Graph, sides: []u32) Allocator.Error!void {
    assert(sides.len == finest.count());
    // At most 64 levels: each shrinks by a tenth at least.
    var levels: [64]Graph = undefined;
    var maps: [64][]u32 = undefined;
    levels[0] = finest;
    var depth: usize = 1;
    while (levels[depth - 1].count() > coarsest_size and depth < levels.len) {
        const fine = levels[depth - 1];
        const map = try arena.alloc(u32, fine.count());
        const coarse = try coarsen(arena, fine, map);
        if (10 * coarse.count() > 9 * fine.count()) break;
        maps[depth - 1] = map;
        levels[depth] = coarse;
        depth += 1;
    }

    var side = try arena.alloc(u32, levels[depth - 1].count());
    try initialSeparator(arena, levels[depth - 1], side);
    var level = depth - 1;
    while (level > 0) {
        level -= 1;
        const fine_side = if (level == 0) sides else try arena.alloc(u32, levels[level].count());
        for (fine_side, maps[level]) |*fine, coarse| fine.* = side[coarse];
        side = fine_side;
        try refine(arena, levels[level], side);
    }
    if (depth == 1) @memcpy(sides, side);
}

/// The weights of the two parts and the separator.
pub fn weightsOf(graph: Graph, side: []const u32) [3]u64 {
    var totals: [3]u64 = .{ 0, 0, 0 };
    for (side, graph.vertex_weights) |at, weight| totals[at] += weight;
    return totals;
}

// ---- private ----

/// The next coarser graph: heavy-edge matching, visiting vertices by
/// ascending degree, each matched with its unmatched neighbour across the
/// heaviest edge, or left alone; `map` receives each vertex's coarse vertex.
fn coarsen(arena: Allocator, fine: Graph, map: []u32) Allocator.Error!Graph {
    const size = fine.count();
    assert(map.len == size);
    // Visit order: a shuffle with a fixed seed, so the order is the same on every run.
    const visit = try arena.alloc(u32, size);
    for (visit, 0..) |*vertex, index| vertex.* = @intCast(index);
    var prng: std.Random.DefaultPrng = .init(0x6e64 +% size);
    prng.random().shuffle(u32, visit);
    var total: u64 = 0;
    for (fine.vertex_weights) |weight| total += weight;
    // No coarse vertex outweighs 1.5 times its share of the coarsest graph.
    const weight_max = @max(1, 3 * total / (2 * coarsest_size));

    const partner = try arena.alloc(u32, size);
    @memset(partner, none);
    @memset(map, none);
    var coarse_count: u32 = 0;
    for (visit) |vertex| {
        if (partner[vertex] != none) continue;
        var best = vertex;
        var heaviest: u32 = 0;
        for (fine.adjacent(vertex), fine.weights(vertex)) |other, weight| {
            if (partner[other] != none or weight <= heaviest) continue;
            if (fine.vertex_weights[vertex] + fine.vertex_weights[other] > weight_max) continue;
            best = other;
            heaviest = weight;
        }
        partner[vertex] = best;
        partner[best] = vertex;
        map[vertex] = coarse_count;
        map[best] = coarse_count;
        coarse_count += 1;
    }

    // Members of each coarse vertex: one or two fine vertices.
    const first_member = try arena.alloc(u32, coarse_count);
    for (visit) |vertex| {
        if (partner[vertex] == vertex or vertex < partner[vertex]) first_member[map[vertex]] = vertex;
    }
    const coarse: Graph = .{
        .starts = try arena.alloc(u32, coarse_count + 1),
        .neighbours = try arena.alloc(u32, fine.neighbours.len),
        .edge_weights = try arena.alloc(u32, fine.neighbours.len),
        .vertex_weights = try arena.alloc(u32, coarse_count),
    };
    // The slot of each coarse neighbour in the current coarse vertex's list.
    const slot = try arena.alloc(u32, coarse_count);
    @memset(slot, none);
    var written: u32 = 0;
    for (first_member, 0..) |member, coarse_vertex| {
        coarse.starts[coarse_vertex] = written;
        const members = [2]u32{ member, partner[member] };
        const member_count: usize = if (partner[member] == member) 1 else 2;
        var weight: u32 = 0;
        for (members[0..member_count]) |fine_vertex| {
            weight += fine.vertex_weights[fine_vertex];
            for (fine.adjacent(fine_vertex), fine.weights(fine_vertex)) |other, edge_weight| {
                const target = map[other];
                if (target == coarse_vertex) continue;
                if (slot[target] == none or slot[target] < coarse.starts[coarse_vertex]) {
                    slot[target] = written;
                    coarse.neighbours[written] = target;
                    coarse.edge_weights[written] = edge_weight;
                    written += 1;
                } else coarse.edge_weights[slot[target]] += edge_weight;
            }
        }
        coarse.vertex_weights[coarse_vertex] = weight;
    }
    coarse.starts[coarse_count] = written;
    return .{
        .starts = coarse.starts,
        .neighbours = coarse.neighbours[0..written],
        .edge_weights = coarse.edge_weights[0..written],
        .vertex_weights = coarse.vertex_weights,
    };
}

/// A separator of the coarsest graph: from each of a few seeds spread over
/// it, a part grown greedily to half the weight (each step takes the
/// boundary vertex that adds the most edge weight inside), the edge cut
/// refined, and the lighter side of the cut's boundary as the separator,
/// refined in turn; the lightest separator is kept. Edge weights count the
/// finest graph's edges, so a cut across few lines wins over one across many.
fn initialSeparator(arena: Allocator, graph: Graph, best: []u32) Allocator.Error!void {
    const size = graph.count();
    const side = try arena.alloc(u32, size);
    const gain = try arena.alloc(i64, size);
    var total: u64 = 0;
    for (graph.vertex_weights) |weight| total += weight;
    var best_weight: u64 = std.math.maxInt(u64);
    for (0..@min(initial_tries, size)) |try_index| {
        grow(graph, @intCast(try_index * size / initial_tries), side, gain, total);
        try refineCut(arena, graph, side, gain);
        // The lighter boundary of the cut becomes the separator.
        var boundary: [2]u64 = .{ 0, 0 };
        for (side, 0..) |at, vertex| {
            for (graph.adjacent(@intCast(vertex))) |other| if (side[other] != at) {
                boundary[at] += graph.vertex_weights[vertex];
                break;
            };
        }
        const cut_side: u32 = if (boundary[side_a] <= boundary[side_b]) side_a else side_b;
        for (0..size) |vertex| if (side[vertex] == cut_side) {
            for (graph.adjacent(@intCast(vertex))) |other| if (side[other] == 1 - cut_side) {
                side[vertex] = in_separator;
                break;
            };
        };
        try refine(arena, graph, side);
        const totals = weightsOf(graph, side);
        if (totals[side_a] == 0 or totals[side_b] == 0) continue;
        const weight = totals[in_separator] * total + @max(totals[side_a], totals[side_b]);
        if (weight < best_weight) {
            best_weight = weight;
            @memcpy(best, side);
        }
    }
    // A graph no cut splits: everything in one part.
    if (best_weight == std.math.maxInt(u64)) @memset(best, side_a);
}

/// Grows part A from `seed` until it holds half of `total`: each step
/// takes the vertex outside it with the most edge weight into A less its
/// weight out (`gain`), the first on a tie; a disconnected rest is taken in
/// order. The rest is part B.
fn grow(graph: Graph, seed: u32, side: []u32, gain: []i64, total: u64) void {
    const size = graph.count();
    @memset(side, side_b);
    // Gain of a vertex of B joining A: edges to A minus edges to B.
    for (gain, 0..) |*at, vertex| {
        var out: i64 = 0;
        for (graph.weights(@intCast(vertex))) |weight| out += weight;
        at.* = -out;
    }
    var grown: u64 = 0;
    var next = seed;
    var steps: u32 = 0;
    while (2 * grown < total and steps < size) : (steps += 1) {
        side[next] = side_a;
        grown += graph.vertex_weights[next];
        for (graph.adjacent(next), graph.weights(next)) |other, weight| gain[other] += 2 * @as(i64, weight);
        // The best boundary vertex of B, else the first vertex of B.
        var pick = none;
        var first = none;
        for (side, gain, 0..) |at, vertex_gain, vertex| {
            if (at != side_b) continue;
            if (first == none) first = @intCast(vertex);
            const touches = for (graph.adjacent(@intCast(vertex))) |other| {
                if (side[other] == side_a) break true;
            } else false;
            if (touches and (pick == none or vertex_gain > gain[pick])) pick = @intCast(vertex);
        }
        next = if (pick != none) pick else first;
        if (next == none) break;
    }
}

/// Bounded Fiduccia-Mattheyses passes on an edge cut between parts A and B:
/// each move takes the unlocked vertex whose move lowers the cut most and
/// keeps both parts within the balance; each pass is rolled back to the
/// lightest cut it saw. `gain` is scratch.
fn refineCut(arena: Allocator, graph: Graph, side: []u32, gain: []i64) Allocator.Error!void {
    const size = graph.count();
    const lock = try arena.alloc(u32, size);
    const log = try arena.alloc(u32, size);
    @memset(lock, 0);
    var totals = weightsOf(graph, side);
    assert(totals[in_separator] == 0);
    const whole = totals[side_a] + totals[side_b];
    const part_max = @max(@max(totals[side_a], totals[side_b]), whole * balance_numerator / balance_denominator);
    for (1..refine_passes + 1) |pass| {
        const epoch: u32 = @intCast(pass);
        for (gain, 0..) |*at, vertex| {
            at.* = 0;
            for (graph.adjacent(@intCast(vertex)), graph.weights(@intCast(vertex))) |other, weight| {
                at.* += if (side[other] == side[vertex]) -@as(i64, weight) else weight;
            }
        }
        var cut: i64 = 0;
        var best_cut: i64 = 0;
        var best_log: usize = 0;
        var log_len: usize = 0;
        var stall: u32 = 0;
        while (log_len < size and stall < refine_stall) {
            var pick = none;
            for (side, 0..) |at, vertex| {
                if (lock[vertex] == epoch) continue;
                const weight = graph.vertex_weights[vertex];
                if (totals[1 - at] + weight > part_max or totals[at] <= weight) continue;
                if (pick == none or gain[vertex] > gain[pick]) pick = @intCast(vertex);
            }
            if (pick == none) break;
            const from = side[pick];
            cut -= gain[pick];
            side[pick] = 1 - from;
            totals[from] -= graph.vertex_weights[pick];
            totals[1 - from] += graph.vertex_weights[pick];
            lock[pick] = epoch;
            log[log_len] = pick;
            log_len += 1;
            for (graph.adjacent(pick), graph.weights(pick)) |other, weight| {
                gain[other] += if (side[other] == from) 2 * @as(i64, weight) else -2 * @as(i64, weight);
            }
            gain[pick] = -gain[pick];
            if (cut < best_cut) {
                best_cut = cut;
                best_log = log_len;
                stall = 0;
            } else stall += 1;
        }
        while (log_len > best_log) {
            log_len -= 1;
            side[log[log_len]] = 1 - side[log[log_len]];
        }
        totals = weightsOf(graph, side);
        if (best_cut == 0) break;
    }
}

/// Thins the separator (a member with no neighbour in one part joins the
/// other), then runs bounded refinement passes on it: each move takes the
/// unlocked separator vertex whose move into a part leaves the lightest
/// separator, pulling its neighbours on the other side into the separator;
/// each pass is rolled back to the best separator it saw (the lightest,
/// then the lighter larger part). Keeps `side` a separation throughout.
fn refine(arena: Allocator, graph: Graph, side: []u32) Allocator.Error!void {
    const size = graph.count();
    assert(side.len == size);
    inline for (.{ .{ side_b, side_a }, .{ side_a, side_b } }) |pair| for (side, 0..) |*at, vertex| if (at.* == in_separator) {
        for (graph.adjacent(@intCast(vertex))) |other| {
            if (side[other] == pair[0]) break;
        } else at.* = pair[1];
    };

    const separator = try arena.alloc(u32, size);
    const position = try arena.alloc(u32, size);
    const lock = try arena.alloc(u32, size);
    const log = try arena.alloc(u32, size + 1);
    @memset(lock, 0);
    var totals = weightsOf(graph, side);
    const whole = totals[side_a] + totals[side_b] + totals[in_separator];
    const part_max = @max(@max(totals[side_a], totals[side_b]), whole * balance_numerator / balance_denominator);
    var separator_count = listSeparator(side, separator, position);
    for (1..refine_passes + 1) |pass| {
        const epoch: u32 = @intCast(pass);
        const start_separator = totals[in_separator];
        const start_larger = @max(totals[side_a], totals[side_b]);
        var best_separator = start_separator;
        var best_larger = start_larger;
        var best_log: usize = 0;
        var log_len: usize = 0;
        var stall: u32 = 0;
        var moves: u32 = 0;
        while (moves < size and stall < refine_stall) : (moves += 1) {
            var pick = none;
            var pick_to: u32 = side_a;
            var pick_separator: u64 = std.math.maxInt(u64);
            var pick_larger: u64 = std.math.maxInt(u64);
            for (separator[0..separator_count]) |vertex| {
                if (lock[vertex] == epoch) continue;
                inline for (.{ side_a, side_b }) |to| {
                    const other = 1 - to;
                    var pulled: u64 = 0;
                    for (graph.adjacent(vertex)) |neighbour| {
                        if (side[neighbour] == other) pulled += graph.vertex_weights[neighbour];
                    }
                    const grown = totals[to] + graph.vertex_weights[vertex];
                    const left = totals[in_separator] - graph.vertex_weights[vertex] + pulled;
                    const larger = @max(grown, totals[other] - pulled);
                    if (grown <= part_max and pulled < totals[other] and
                        (left < pick_separator or (left == pick_separator and larger < pick_larger)))
                    {
                        pick = vertex;
                        pick_to = to;
                        pick_separator = left;
                        pick_larger = larger;
                    }
                }
            }
            if (pick == none) break;
            if (log_len + 1 + graph.adjacent(pick).len > log.len) break;
            const other = 1 - pick_to;
            log[log_len] = pick | in_separator << 30;
            log_len += 1;
            lock[pick] = epoch;
            // Out of the separator's list by swapping in its last member.
            separator_count -= 1;
            const last = separator[separator_count];
            separator[position[pick]] = last;
            position[last] = position[pick];
            side[pick] = pick_to;
            totals[in_separator] -= graph.vertex_weights[pick];
            totals[pick_to] += graph.vertex_weights[pick];
            for (graph.adjacent(pick)) |neighbour| if (side[neighbour] == other) {
                log[log_len] = neighbour | other << 30;
                log_len += 1;
                side[neighbour] = in_separator;
                totals[other] -= graph.vertex_weights[neighbour];
                totals[in_separator] += graph.vertex_weights[neighbour];
                separator[separator_count] = neighbour;
                position[neighbour] = separator_count;
                separator_count += 1;
            };
            const larger = @max(totals[side_a], totals[side_b]);
            if (totals[in_separator] < best_separator or (totals[in_separator] == best_separator and larger < best_larger)) {
                best_separator = totals[in_separator];
                best_larger = larger;
                best_log = log_len;
                stall = 0;
            } else stall += 1;
        }
        // Undo every move after the best.
        while (log_len > best_log) {
            log_len -= 1;
            const logged = log[log_len];
            side[logged & (1 << 30) - 1] = logged >> 30;
        }
        totals = weightsOf(graph, side);
        separator_count = listSeparator(side, separator, position);
        assert(totals[in_separator] == best_separator);
        if (best_separator == start_separator and best_larger == start_larger) break;
    }
}

/// Lists the separator's members and each one's position in the list; returns their count.
fn listSeparator(side: []const u32, separator: []u32, position: []u32) u32 {
    var count: u32 = 0;
    for (side, 0..) |at, vertex| if (at == in_separator) {
        separator[count] = @intCast(vertex);
        position[vertex] = count;
        count += 1;
    };
    return count;
}
