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
//!     - `pub const Work = struct`: what each step costs.
//!     - `pub fn init(arena: Allocator, gpa: Allocator, structure: *const Symbolic, place_of_step: []const u32, work: Work, workers: u32) Allocator.Error!Cut`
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

    /// Per step the operations it takes: among the alike rows of its level, and with no fellow.
    pub const Work = struct { among: []const f64, alone: []const f64 };

    /// Cuts the elimination tree of `structure`, step `k` costing `work`'s `k`th
    /// and its row lying at `place_of_step[k]` in the matrix, for `workers`
    /// workers. Of cuts as even the one is taken whose units have rows that lie side by side, the
    /// first unit the first ones: a worker assembles a stretch of the matrix, and then eliminates it. Lives in `arena`, scratch from `gpa`. Asserts that
    /// `unitsOf` allows that many.
    pub fn init(arena: Allocator, gpa: Allocator, structure: *const Symbolic, place_of_step: []const u32, work: Work, workers: u32) Allocator.Error!Cut {
        const n = structure.n;
        assert(work.among.len == n and work.alone.len == n and place_of_step.len == n);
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
        for (extra, work.among, 0..) |*rest, own, step| rest.* = own - 2 * @as(f64, @floatFromInt(starts[step + 1] - starts[step]));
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
        try sides.stretch(gpa, set_of);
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

/// The most a cut along the matrix may be longer than the one found first:
/// what it saves is the lines that two cores would hand to each other, 40% of a
/// chain's rows without it.
const longer_max = 1.15;

/// The steps on the nodes of a tree of parts, moved to where their rows lie.
const Sides = struct {
    nodes: []const trees.Node,
    /// Per step: the elimination tree above it, its work, and where its row lies.
    parent: []const u32,
    work: Cut.Work,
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

    /// Cuts anew where the rows lie: the parts are stretches of the matrix of
    /// even work, and a step is the lowest node's over all the stretches that its subtree
    /// has rows in. Rows numbered along a wire leave the few steps above every
    /// stretch's end to the nodes over the parts, rows numbered at random nearly all. Kept in `node_of`
    /// where no longer than `longer_max` times what was.
    fn stretch(sides: *const Sides, gpa: Allocator, node_of: []u32) Allocator.Error!void {
        const n = node_of.len;
        const words = try gpa.alloc(u32, 3 * n);
        defer gpa.free(words);
        const first, const last, const dealt = .{ words[0..n], words[n..][0..n], words[2 * n ..] };
        const by_place = try gpa.alloc(f64, n);
        defer gpa.free(by_place);
        var all: f64 = 0;
        for (sides.place, sides.work.among) |place, own| {
            by_place[place] = own;
            all += own;
        }
        // `dealt` holds the part of every place until the steps have it.
        const share = all / @as(f64, @floatFromInt(sides.parts()));
        var before: f64 = 0;
        for (dealt, by_place) |*part, own| {
            part.* = @min(sides.parts() - 1, @as(u32, @intFromFloat((before + own / 2) / share)));
            before += own;
        }
        for (first, last, sides.place) |*low, *high, place| {
            low.* = dealt[place];
            high.* = dealt[place];
        }
        for (sides.parent, 0..) |up, step| if (up != etree.none) {
            first[up] = @min(first[up], first[step]);
            last[up] = @max(last[up], last[step]);
        };
        for (dealt, first, last) |*node, low, high| node.* = sides.over(low, high);
        if (try sides.longest(gpa, dealt) <= longer_max * try sides.longest(gpa, node_of)) @memcpy(node_of, dealt);
    }

    /// The work on the longest way from a part to the top. The few rows above the parts find no fellows.
    fn longest(sides: *const Sides, gpa: Allocator, node_of: []const u32) Allocator.Error!f64 {
        const ends = try gpa.alloc(f64, sides.nodes.len);
        defer gpa.free(ends);
        @memset(ends, 0);
        for (node_of, sides.work.among, sides.work.alone) |node, among, alone| ends[node] += if (node < sides.parts()) among else alone;
        for (sides.nodes, ends) |node, *end| if (node.children) |children| {
            end.* += @max(ends[children[0]], ends[children[1]]);
        };
        return ends[ends.len - 1];
    }
};

/// The workers a structure of `unknowns` steps is cut for where `workers`
/// are at hand: no more than it has parts, 1 where it stays whole.
pub fn unitsOf(workers: u32, unknowns: u32) u32 {
    assert(workers >= 1);
    return @min(workers, trees.partsOf(unknowns));
}
