//! One bisection of nested dissection: a connected graph with vertex and
//! edge weights in; a side for every vertex out (part A, part B or the
//! separator) such that no edge joins the two parts, the separator light
//! and each part within 3/5 of the weight. Multilevel, as METIS's node
//! bisection: the graph is coarsened by matching down to about a hundred
//! vertices, a separator is found there (the best of several grown edge
//! cuts, its separator thinned by two-sided then one-sided node moves),
//! and it is carried back level by level, balanced and refined by
//! one-sided node Fiduccia-Mattheyses at every level. A graph of 5,000 vertices or
//! more is first coarsened four levels, the rest of the hierarchy is built
//! five times over from there, each with its own random matchings, and the
//! lightest of the five separators goes on up. With `separators` above one
//! the whole bisection runs that many times and the lightest is kept.
//! Deterministic: every random choice draws from a generator seeded by the caller.
//! Cites: Karypis and Kumar, SIAM J. Sci. Comput. 20(1), 1998 (the
//! multilevel scheme); METIS 5 `ometis.c` (`MlevelNodeBisectionMultiple`,
//! `MlevelNodeBisectionL2`, `MlevelNodeBisectionL1`), `coarsen.c`
//! (`CoarsenGraph`, `CoarsenGraphNlevels`) and `srefine.c`
//! (`Refine2WayNode`, `Project2WayNodePartition`), design followed: the
//! thresholds 1,000/2,000 and 5,000, 4 levels, 5 runs, 7 tries, the
//! coarsening targets and stop rules, 10 refinement passes.
//!
//! Contents:
//! - `pub fn bisect(arena: Allocator, finest: Graph, sides: []u8, seed: u64, separators: u32, compressed: bool) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const graphs = @import("graph.zig");
const coarsening = @import("coarsen.zig");
const initial = @import("initial.zig");
const separator = @import("separator.zig");
const Graph = graphs.Graph;
const Workspace = separator.Workspace;
const in_separator = graphs.in_separator;

/// Initial bisections tried on the coarsest graph (METIS's `LARGENIPARTS`).
const tries_large = 7;
/// Refinement passes per level (METIS's `niter`).
const passes = 10;
/// How uncoarsening refines each level: one-sided node moves, METIS's
/// default for orderings (`SEP1SIDED`). Two-sided passes gave 1.0 to 1.26
/// times the pairs on round 4's sky130 blocks (docs/DECISIONS.md OR2).
const uncoarsening_sides: separator.Sides = .one;
/// A coarsening level must shrink the graph below this fraction of the one before.
const shrink_numerator = 85;
const shrink_denominator = 100;

/// A graph and its hierarchy of coarser ones: `levels[0]` the graph,
/// `maps[l]` each vertex of `levels[l]`'s vertex in `levels[l + 1]`.
const Hierarchy = struct {
    levels: [levels_max]Graph,
    maps: [levels_max][]u32,
    depth: u32,

    /// Each level at least shrinks by 15%, so 2^30 vertices take at most 128.
    const levels_max = 128;

    fn coarsest(hierarchy: *const Hierarchy) Graph {
        return hierarchy.levels[hierarchy.depth - 1];
    }
};

/// Writes a separation of `finest` into `sides`: the lightest of
/// `separators` multilevel bisections. `compressed` says the graph's
/// vertices stand for columns merged by compression (METIS then bisects
/// small graphs at the top level once and lets refinement run longer).
/// The graph must be connected and hold at least two vertices.
pub fn bisect(arena: Allocator, finest: Graph, sides: []u8, seed: u64, separators: u32, compressed: bool) Allocator.Error!void {
    const size = finest.count();
    assert(sides.len == size);
    assert(size >= 2);
    assert(separators >= 1);
    var prng: std.Random.DefaultPrng = .init(seed);
    var workspace: Workspace = try .init(arena, size, prng.random(), compressed);
    const once = separators == 1 or size < @as(u32, if (compressed) 1000 else 2000);
    if (once) return levelTwo(arena, finest, tries_large, &workspace, sides);

    const trial = try arena.alloc(u8, size);
    var best: u32 = std.math.maxInt(u32);
    for (0..separators) |_| {
        try levelTwo(arena, finest, tries_large, &workspace, trial);
        const weight = separator.partition(finest, trial, &workspace).weights[in_separator];
        if (weight < best) {
            best = weight;
            @memcpy(sides, trial);
        }
        if (best == 0) break;
    }
    assert(best != std.math.maxInt(u32));
}

// ---- private ----

/// METIS's `MlevelNodeBisectionL2`: below 5,000 vertices one multilevel
/// bisection; above, four levels of coarsening, five bisections of the
/// coarser graph, the lightest separator projected and refined back up.
fn levelTwo(arena: Allocator, graph: Graph, tries: u32, workspace: *Workspace, side: []u8) Allocator.Error!void {
    const size = graph.count();
    if (size < 5000) return levelOne(arena, graph, tries, workspace, side);

    var hierarchy: Hierarchy = undefined;
    try coarsenFrom(arena, graph, @max(100, size / 30), 4, workspace.random, &hierarchy);
    const coarse = hierarchy.coarsest();
    const best = try arena.alloc(u8, coarse.count());
    const trial = try arena.alloc(u8, coarse.count());
    var best_weight: u32 = std.math.maxInt(u32);
    for (0..5) |_| {
        try levelOne(arena, coarse, tries * 7 / 10, workspace, trial);
        const weight = separator.partition(coarse, trial, workspace).weights[in_separator];
        if (weight < best_weight) {
            best_weight = weight;
            @memcpy(best, trial);
        }
        if (best_weight == 0) break;
    }
    try uncoarsen(arena, &hierarchy, best, workspace, side);
}

/// METIS's `MlevelNodeBisectionL1`: coarsen to 40 to 100 vertices (an
/// eighth of the graph), separate the coarsest graph (half the tries when
/// it reached that size), refine back up.
fn levelOne(arena: Allocator, graph: Graph, tries: u32, workspace: *Workspace, side: []u8) Allocator.Error!void {
    const size = graph.count();
    const target = std.math.clamp(size / 8, 40, 100);
    var hierarchy: Hierarchy = undefined;
    try coarsenFrom(arena, graph, target, Hierarchy.levels_max - 1, workspace.random, &hierarchy);
    const coarse = hierarchy.coarsest();
    const coarse_side = try arena.alloc(u8, coarse.count());
    const coarse_tries = @max(1, if (coarse.count() <= target) tries / 2 else tries);
    if (coarse.count() >= 2) {
        try initial.separate(arena, coarse, coarse_tries, workspace, coarse_side);
    } else @memset(coarse_side, graphs.side_a);
    try uncoarsen(arena, &hierarchy, coarse_side, workspace, side);
}

/// METIS's `CoarsenGraph` (`levels` unbounded) and `CoarsenGraphNlevels`:
/// coarsen at least once, then while the graph is above `target`, each
/// level shrank it by 15% and it keeps more than half an edge a vertex.
/// The first level matches at random when every edge weighs the same, by
/// heavy edge otherwise; later levels by heavy edge. No coarse vertex
/// weighs more than 1.5 times the target's share of the total.
fn coarsenFrom(arena: Allocator, graph: Graph, target: u32, levels: u32, random: std.Random, hierarchy: *Hierarchy) Allocator.Error!void {
    assert(levels >= 1);
    assert(levels < Hierarchy.levels_max);
    hierarchy.levels[0] = graph;
    hierarchy.depth = 1;
    if (graph.count() < 2) return;
    const weight_max: u32 = @intCast(@as(u64, graph.totalWeight()) * 3 / (2 * @as(u64, target)));
    const uniform = for (graph.edge_weights) |weight| {
        if (weight != graph.edge_weights[0]) break false;
    } else true;
    var matching: coarsening.Matching = if (uniform) .random else .heavy_edge;
    while (hierarchy.depth <= levels) {
        const fine = hierarchy.levels[hierarchy.depth - 1];
        const map = try arena.alloc(u32, fine.count());
        const coarse = try coarsening.coarsen(arena, fine, map, weight_max, matching, random);
        matching = .heavy_edge;
        hierarchy.maps[hierarchy.depth - 1] = map;
        hierarchy.levels[hierarchy.depth] = coarse;
        hierarchy.depth += 1;
        const shrank = @as(u64, coarse.count()) * shrink_denominator < @as(u64, fine.count()) * shrink_numerator;
        if (coarse.count() <= target or !shrank or coarse.neighbours.len <= coarse.count() / 2 or coarse.count() < 2) break;
    }
    assert(hierarchy.depth >= 2);
}

/// METIS's `Refine2WayNode`: from the coarsest level's sides, each finer
/// level takes its coarse vertex's side, is balanced and refined; the
/// finest level's sides land in `side`.
fn uncoarsen(arena: Allocator, hierarchy: *const Hierarchy, coarsest_side: []u8, workspace: *Workspace, side: []u8) Allocator.Error!void {
    assert(coarsest_side.len == hierarchy.coarsest().count());
    assert(side.len == hierarchy.levels[0].count());
    var coarse_side = coarsest_side;
    var level = hierarchy.depth - 1;
    while (level > 0) {
        level -= 1;
        const fine = hierarchy.levels[level];
        const fine_side = if (level == 0) side else try arena.alloc(u8, fine.count());
        for (fine_side, hierarchy.maps[level]) |*at, coarse| at.* = coarse_side[coarse];
        var part = separator.partition(fine, fine_side, workspace);
        separator.balance(fine, &part, workspace);
        separator.refine(fine, &part, workspace, uncoarsening_sides, passes);
        coarse_side = fine_side;
    }
    if (hierarchy.depth == 1) @memcpy(side, coarsest_side);
}
