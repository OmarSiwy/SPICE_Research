//! One graph of nested dissection's hierarchy: vertices with weights, each
//! edge listed at both ends with its weight. The finest graph of a part
//! weighs each vertex by the columns it stands for (graph compression) and
//! each edge one; a coarser vertex weighs what its members do, and an edge
//! between two coarse vertices what the edges between their members do.
//! Plain data, read by every stage of a bisection; no stage writes a graph
//! another built. The sides a vertex can take are here too.
//! Cites: Karypis and Kumar, SIAM J. Sci. Comput. 20(1), 1998, 3 (the
//! weighted coarse graph); METIS 5 `struct.h` `graph_t` (xadj, adjncy,
//! adjwgt, vwgt), design only.
//!
//! Contents:
//! - `pub const side_a`, `side_b`, `in_separator`: the sides of a vertex.
//! - `pub const Graph = struct`: one level, with weights.
//!     - `pub fn count(graph: Graph) u32`
//!     - `pub fn adjacent(graph: Graph, vertex: u32) []const u32`
//!     - `pub fn weights(graph: Graph, vertex: u32) []const u32`
//!     - `pub fn totalWeight(graph: Graph) u32`
//!     - `pub fn components(graph: Graph, label: []u32, queue: []u32) u32`
//! - `pub const none: u32`: no vertex.
//! - `pub fn permute(random: std.Random, items: []u32, shuffles: u32) void`

const std = @import("std");
const assert = std.debug.assert;

/// Part A of a bisection.
pub const side_a: u8 = 0;
/// Part B.
pub const side_b: u8 = 1;
/// The separator: no edge joins A to B except through it.
pub const in_separator: u8 = 2;

/// No vertex.
pub const none: u32 = std.math.maxInt(u32);

/// One level of a bisection's hierarchy. Vertex `v`'s neighbours are
/// `neighbours[starts[v]..starts[v + 1]]`, each once, never `v` itself, and
/// `edge_weights` runs beside them. Vertex weights sum to at most 2^30: a
/// part never holds more columns than the order does.
pub const Graph = struct {
    starts: []u32,
    neighbours: []u32,
    edge_weights: []u32,
    vertex_weights: []u32,

    /// The vertices.
    pub fn count(graph: Graph) u32 {
        return @intCast(graph.vertex_weights.len);
    }

    /// The neighbours of `vertex`.
    pub fn adjacent(graph: Graph, vertex: u32) []const u32 {
        return graph.neighbours[graph.starts[vertex]..graph.starts[vertex + 1]];
    }

    /// The weights of the edges `adjacent(vertex)` lists, in its order.
    pub fn weights(graph: Graph, vertex: u32) []const u32 {
        return graph.edge_weights[graph.starts[vertex]..graph.starts[vertex + 1]];
    }

    /// The vertex weights' sum: the columns the graph stands for.
    pub fn totalWeight(graph: Graph) u32 {
        var total: u32 = 0;
        for (graph.vertex_weights) |weight| total += weight;
        assert(total >= graph.count());
        return total;
    }

    /// Labels each vertex with its component and lists the vertices
    /// component by component in `queue`, each in breadth-first order from
    /// its lowest vertex; returns the component count.
    pub fn components(graph: Graph, label: []u32, queue: []u32) u32 {
        const size = graph.count();
        assert(label.len == size);
        assert(queue.len >= size);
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

/// Mixes `items` in place by `shuffles` exchanges of two random runs of four
/// (n exchanges of single items below ten items): METIS's
/// `irandArrayPermute`. Below about n / 2 exchanges part of the order
/// survives; coarsening uses n / 8, so about a third of the vertices keep
/// their place and the input's locality.
pub fn permute(random: std.Random, items: []u32, shuffles: u32) void {
    const size: u32 = @intCast(items.len);
    if (size < 10) {
        for (0..size) |_| {
            const left = random.uintLessThan(u32, size);
            const right = random.uintLessThan(u32, size);
            std.mem.swap(u32, &items[left], &items[right]);
        }
        return;
    }
    for (0..shuffles) |_| {
        const left = random.uintLessThan(u32, size - 3);
        const right = random.uintLessThan(u32, size - 3);
        std.mem.swap(u32, &items[left], &items[right + 2]);
        std.mem.swap(u32, &items[left + 1], &items[right + 3]);
        std.mem.swap(u32, &items[left + 2], &items[right]);
        std.mem.swap(u32, &items[left + 3], &items[right + 1]);
    }
}
