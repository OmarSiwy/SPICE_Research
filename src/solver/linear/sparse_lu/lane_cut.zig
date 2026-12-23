//! The rows of a thin structure shared out to several workers: the
//! structure in its order and the work of every row in; who has which rows,
//! and which rows wait for which, out. The elimination tree is cut into
//! parts that never read each other and the few rows above them
//! (`held/tree.zig`), and a crew walks it (`held/crew.zig`). The order of
//! elimination stays, so the cut may follow the number of workers: a row does the same
//! operations wherever it is laid (docs/DECISIONS.md SO7 and SO9).
//! Cites: docs/DECISIONS.md HF6 and SO9; `research/testbed/engine/thin.hpp`.
//!
//! Contents:
//! - `pub const Shares`, `pub const Crew`, `pub const Worker`: the sets of rows, and who walks them (`held/crew.zig`).
//! - `pub const Cut = struct`: the sets, and every step's.
//!     - `pub fn init(arena: Allocator, gpa: Allocator, structure: *const Symbolic, place_of_step: []const u32, work: []const f64, workers: u32) Allocator.Error!Cut`
//!     - `pub fn mayRead(cut: *const Cut, reader: u32, source: u32) bool`
//!     - `pub fn longest(cut: *const Cut, gpa: Allocator, operations: []const u64) Allocator.Error!u64`
//! - `pub fn unitsOf(workers: u32, unknowns: u32) u32`: how many workers a structure is cut for.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const crews = @import("../held/crew.zig");
const etree = @import("etree.zig");
const trees = @import("../held/tree.zig");
const Symbolic = @import("symbolic.zig").Symbolic;

/// The sets of rows: the units, one a worker at most, then those above them, each after its branches.
pub const Shares = crews.Shares;
/// The flags the workers of one factor wait on.
pub const Crew = crews.Crew;
/// One worker's place among them.
pub const Worker = crews.Worker;

/// The steps of a structure in sets, each done by one worker in one go.
pub const Cut = struct {
    shares: Shares,
    /// Per step: its set.
    set_of: []const u32,

    /// Cuts the elimination tree of `structure`, step `k` costing `work[k]`
    /// and its row lying at `place_of_step[k]` in the matrix, for `workers`
    /// workers. Of cuts as even the one is taken whose units have rows that lie side by side, the
    /// first unit the first ones: a worker assembles a stretch of the matrix, and then eliminates it. Lives in `arena`, scratch from `gpa`. Asserts that
    /// `unitsOf` allows that many.
    pub fn init(arena: Allocator, gpa: Allocator, structure: *const Symbolic, place_of_step: []const u32, work: []const f64, workers: u32) Allocator.Error!Cut {
        const n = structure.n;
        assert(work.len == n and place_of_step.len == n);
        assert(workers >= 2 and workers == unitsOf(workers, n));
        // Under step k the later steps that L or U joins it to, whichever holds the entry; one in both stands twice.
        const starts = try gpa.alloc(u32, @as(usize, n) + 1);
        defer gpa.free(starts);
        const later = try gpa.alloc(u32, structure.lower_steps.len + structure.upper_steps.len);
        defer gpa.free(later);
        @memset(starts, 0);
        for (0..n) |step| starts[step + 1] = structure.lower_starts[step + 1] - structure.lower_starts[step];
        for (structure.upper_steps) |earlier| starts[earlier + 1] += 1;
        for (1..starts.len) |at| starts[at] += starts[at - 1];
        const filled = try gpa.dupe(u32, starts[0..n]);
        defer gpa.free(filled);
        for (0..n) |step| {
            const own = structure.lower_steps[structure.lower_starts[step]..structure.lower_starts[step + 1]];
            @memcpy(later[filled[step]..][0..own.len], own);
            filled[step] += @intCast(own.len);
            for (structure.upper_steps[structure.upper_starts[step]..structure.upper_starts[step + 1]]) |earlier| {
                later[filled[earlier]] = @intCast(step);
                filled[earlier] += 1;
            }
        }
        // The tree counts two for an entry beside what it is given.
        const extra = try gpa.alloc(f64, n);
        defer gpa.free(extra);
        for (extra, work, 0..) |*rest, own, step| rest.* = own - 2 * @as(f64, @floatFromInt(starts[step + 1] - starts[step]));
        const order = try gpa.alloc(u32, n);
        defer gpa.free(order);
        const tree: trees.Tree = try .cut(arena, gpa, starts, later, extra, .{ .starts = starts, .columns = later }, std.math.ceilPowerOfTwoAssert(u32, workers), order);
        const set_of = try arena.alloc(u32, n);
        for (order, tree.node_of) |step, node| set_of[step] = node;
        const parent = try gpa.alloc(u32, n);
        defer gpa.free(parent);
        for (order, 0..) |*same, step| same.* = @intCast(step);
        try etree.parents(gpa, starts, later, order, parent);
        const sides: Sides = .{ .nodes = tree.nodes, .parent = parent, .work = work, .place = place_of_step };
        sides.sink(order, set_of);
        try sides.orient(gpa, set_of);
        try sides.gather(gpa, set_of);
        // The order of the rows is the plan's, so of a node only its place in the tree counts from here on.
        const shares: Shares = try .init(arena, &tree, workers);
        const set_of_node = order[0..tree.nodes.len];
        for (shares.sets, 0..) |set, index| for (set.nodes) |node| {
            set_of_node[node] = @intCast(index);
        };
        for (set_of) |*set| set.* = set_of_node[set.*];
        return .{ .shares = shares, .set_of = set_of };
    }

    /// Whether a row of step `reader` may read what step `source` left: it
    /// is of its own set or of one under it, which is done by then.
    pub fn mayRead(cut: *const Cut, reader: u32, source: u32) bool {
        const over = cut.shares.sets[cut.set_of[reader]];
        const under = cut.shares.sets[cut.set_of[source]];
        return over.lo <= under.lo and under.hi <= over.hi;
    }

    /// The operations on the longest way through the sets, each worker doing
    /// its own in turn, where set `s` takes `operations[s]`.
    pub fn longest(cut: *const Cut, gpa: Allocator, operations: []const u64) Allocator.Error!u64 {
        const sets = cut.shares.sets;
        assert(operations.len == sets.len);
        const ends = try gpa.alloc(u64, sets.len + cut.shares.units);
        defer gpa.free(ends);
        const done = ends[0..sets.len];
        const free = ends[sets.len..];
        @memset(free, 0);
        for (sets, done, operations) |set, *end, own| {
            var from = free[set.owner];
            for (set.branches) |branch| from = @max(from, done[branch]);
            end.* = from + own;
            free[set.owner] = end.*;
        }
        return std.mem.max(u64, done);
    }
};

/// The most a cut whose units lie side by side may be longer than the one found first.
const longer_max = 1.02;

/// The steps on the nodes of a tree of parts, moved to where their rows lie.
const Sides = struct {
    nodes: []const trees.Node,
    /// Per step: the elimination tree above it, its work, and where its row lies.
    parent: []const u32,
    work: []const f64,
    place: []const u32,

    fn parts(sides: *const Sides) u32 {
        return @intCast((sides.nodes.len + 1) / 2);
    }

    /// Moves a step down to the lowest node over all that is eliminated into
    /// it: the tree rounds its parts to whole lines, which nothing here needs. `low` is scratch, a word a step.
    fn sink(sides: *const Sides, low: []u32, node_of: []u32) void {
        @memset(low, etree.none);
        for (node_of, sides.parent, 0..) |*node, up, step| {
            if (node.* >= sides.parts() and low[step] != etree.none) node.* = low[step];
            if (up == etree.none) continue;
            low[up] = if (low[up] == etree.none) node.* else sides.over(low[up], node.*);
        }
    }

    /// The lowest node over both.
    fn over(sides: *const Sides, a: u32, b: u32) u32 {
        var up = a;
        while (sides.nodes[up].lo > sides.nodes[b].lo or sides.nodes[up].hi < sides.nodes[b].hi) up = sides.nodes[up].parent;
        return up;
    }

    /// Turns the two branches of every node so that the one whose rows lie first is the first.
    fn orient(sides: *const Sides, gpa: Allocator, node_of: []u32) Allocator.Error!void {
        const count = sides.nodes.len;
        const sums = try gpa.alloc([2]f64, count);
        defer gpa.free(sums);
        const turned = try gpa.alloc(u32, count);
        defer gpa.free(turned);
        @memset(sums, .{ 0, 0 });
        for (node_of, sides.place) |node, place| {
            sums[node][0] += @floatFromInt(place);
            sums[node][1] += 1;
        }
        // Branches come before the node over them.
        for (sides.nodes, 0..) |node, index| if (node.children) |children| for (children) |child| {
            sums[index][0] += sums[child][0];
            sums[index][1] += sums[child][1];
        };
        turned[count - 1] = @intCast(count - 1);
        var index = count;
        while (index > 0) {
            index -= 1;
            const children = sides.nodes[index].children orelse continue;
            const to = sides.nodes[turned[index]].children.?;
            const first, const second = .{ sums[children[0]], sums[children[1]] };
            // Mean against mean, neither divided: a branch may be empty.
            const swap = first[0] * second[1] > second[0] * first[1];
            turned[children[0]] = to[@intFromBool(swap)];
            turned[children[1]] = to[@intFromBool(!swap)];
        }
        for (node_of) |*node| node.* = turned[node.*];
    }

    /// Deals the subtrees that hang from one node anew to the parts under
    /// it, each part as much of them as it had, in the order their rows lie.
    /// Kept where no longer than `longer_max` times what was.
    fn gather(sides: *const Sides, gpa: Allocator, node_of: []u32) Allocator.Error!void {
        const n = node_of.len;
        const count = sides.nodes.len;
        const part_count = sides.parts();
        const dealt = try gpa.dupe(u32, node_of);
        defer gpa.free(dealt);
        const reals = try gpa.alloc(f64, 3 * n + part_count);
        defer gpa.free(reals);
        // Per step of a part: the work under it, the sum of its rows' places and their number; roots alone are read.
        const under = reals[0..n];
        const middle = reals[n..][0..n];
        const rows = reals[2 * n ..][0..n];
        const had = reals[3 * n ..];
        @memcpy(under, sides.work);
        for (middle, sides.place) |*sum, place| sum.* = @floatFromInt(place);
        @memset(rows, 1);
        var roots: std.ArrayList(Root) = .empty;
        defer roots.deinit(gpa);
        for (node_of, sides.parent, 0..) |node, up, step| {
            if (node >= part_count) continue;
            if (up != etree.none and node_of[up] == node) {
                for ([_][]f64{ under, middle, rows }) |sums| sums[up] += sums[step];
                continue;
            }
            const from = if (up == etree.none) count - 1 else node_of[up];
            try roots.append(gpa, .{ .step = @intCast(step), .from = @intCast(from), .place = middle[step] / rows[step] });
        }
        std.sort.pdq(Root, roots.items, {}, Root.before);
        var at: usize = 0;
        while (at < roots.items.len) {
            const from = roots.items[at].from;
            var end = at;
            @memset(had, 0);
            while (end < roots.items.len and roots.items[end].from == from) : (end += 1) had[node_of[roots.items[end].step]] += under[roots.items[end].step];
            var part = sides.nodes[from].lo;
            var given: f64 = 0;
            for (roots.items[at..end]) |root| {
                while (part + 1 < sides.nodes[from].hi and given + under[root.step] / 2 > had[part]) : (part += 1) given = 0;
                dealt[root.step] = part;
                given += under[root.step];
            }
            at = end;
        }
        // Down from the roots, each a later step than all under it.
        var step = n;
        while (step > 0) {
            step -= 1;
            const up = sides.parent[step];
            if (node_of[step] < part_count and up != etree.none and node_of[up] == node_of[step]) dealt[step] = dealt[up];
        }
        if (try sides.longest(gpa, dealt) <= longer_max * try sides.longest(gpa, node_of)) @memcpy(node_of, dealt);
    }

    /// The work on the longest way from a part to the top.
    fn longest(sides: *const Sides, gpa: Allocator, node_of: []const u32) Allocator.Error!f64 {
        const ends = try gpa.alloc(f64, sides.nodes.len);
        defer gpa.free(ends);
        @memset(ends, 0);
        for (node_of, sides.work) |node, own| ends[node] += own;
        for (sides.nodes, ends) |node, *end| if (node.children) |children| {
            end.* += @max(ends[children[0]], ends[children[1]]);
        };
        return ends[ends.len - 1];
    }
};

/// The root of a subtree that one part has whole, the node it hangs from, and where its rows lie on average.
const Root = struct {
    step: u32,
    from: u32,
    place: f64,

    fn before(_: void, a: Root, b: Root) bool {
        if (a.from != b.from) return a.from < b.from;
        return if (a.place == b.place) a.step < b.step else a.place < b.place;
    }
};

/// The workers a structure of `unknowns` steps is cut for where `workers`
/// are at hand: no more than it has parts, 1 where it stays whole.
pub fn unitsOf(workers: u32, unknowns: u32) u32 {
    assert(workers >= 1);
    return @min(workers, trees.partsOf(unknowns));
}
