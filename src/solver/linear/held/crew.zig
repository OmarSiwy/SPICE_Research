//! The workers of one held solve and how they wait for each other: a tree
//! of parts and a number of workers in; which rows and which nodes each has,
//! a meeting of all, and a walk over the tree out. A meeting is a barrier in
//! which worker 0 alone does something with what the others left; a walk
//! gives every set of nodes to its owner once the sets it waits for are
//! done, up the tree or down it. There are three waits a direction and they
//! are short, so nobody goes back to the pool between them: the crew takes
//! one run of the pool a solve and waits on its own flags, as the window of
//! time steps does.
//!
//! On one worker nothing waits and no flag is touched.
//! Cites: `research/testbed/engine/team.hpp`, `parts.hpp` (`Shares`);
//! docs/DECISIONS.md HF6.
//!
//! Contents:
//! - `pub const Set = struct`: nodes one worker does in one go.
//! - `pub const Shares = struct`: the tree shared out to units, one a worker at most.
//!     - `pub fn init(arena: Allocator, tree: *const Tree, units: u32) Allocator.Error!Shares`
//! - `pub const Crew = struct`: the flags.
//!     - `pub fn init(gpa: Allocator, parts: u32) Allocator.Error!Crew`, `pub fn deinit(crew: *Crew, gpa: Allocator) void`
//!     - `pub fn begin(crew: *Crew, pool: *const exec.Pool, size: u32) void`, `pub fn end(crew: *Crew, worker: *const Worker) void`
//! - `pub const Worker = struct`: one worker's place in the crew.
//!     - `pub fn of(crew: *Crew, index: u32) Worker`
//!     - `pub fn units(worker: *const Worker, shares: *const Shares) Span`
//!     - `pub fn meet(worker: *Worker, context: anytype, comptime alone: anytype) void`
//!     - `pub fn walk(worker: *Worker, shares: *const Shares, comptime way: Way, context: anytype, comptime visit: anytype) void`
//! - `pub const Way = enum`: up the tree or down it.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const trees = @import("tree.zig");
const Tree = trees.Tree;
const Span = trees.Span;
const Flag = exec.Flag;

/// Nodes that one worker does in one go: a unit, a run of parts with every
/// node that lies wholly over them, or one node over more than one unit.
pub const Set = struct {
    /// Ascending, and their rows, runs joined.
    nodes: []const u32,
    spans: []const Span,
    row_count: u32,
    /// The parts under it.
    lo: u32,
    hi: u32,
    /// The unit whose worker does it.
    owner: u32,
    /// The sets it waits for going up, and going down.
    branches: []const u32,
    over: []const u32,
};

/// The tree shared out to `units`: the sets, the units first, each after
/// its branches, and the rows each unit owns outside the sweeps.
pub const Shares = struct {
    units: u32,
    sets: []const Set,
    /// Unit `u`'s rows: `owned[u]`, runs joined, ascending.
    owned: []const []const Span,

    /// Lives in `arena`. Asserts no more units than parts.
    pub fn init(arena: Allocator, tree: *const Tree, units: u32) Allocator.Error!Shares {
        assert(units >= 1 and units <= tree.parts);
        const set_of = try arena.alloc(u32, tree.nodes.len);
        var sets: std.ArrayList(Draft) = .empty;
        for (0..units) |unit| try sets.append(arena, .{ .lo = cutOf(tree.parts, @intCast(unit), units), .hi = cutOf(tree.parts, @intCast(unit + 1), units), .owner = @intCast(unit) });
        for (tree.nodes, set_of, 0..) |node, *set, index| {
            set.* = for (sets.items[0..units], 0..) |unit, at| {
                if (node.lo >= unit.lo and node.hi <= unit.hi) break @intCast(at);
            } else blk: {
                // The unit of its last part does a node over several.
                const owner: u32 = for (sets.items[0..units], 0..) |unit, at| {
                    if (node.hi > unit.lo and node.hi <= unit.hi) break @intCast(at);
                } else unreachable;
                try sets.append(arena, .{ .lo = node.lo, .hi = node.hi, .owner = owner });
                break :blk @intCast(sets.items.len - 1);
            };
            const draft = &sets.items[set.*];
            try draft.nodes.append(arena, @intCast(index));
            try join(arena, &draft.spans, node.rows);
        }
        for (tree.nodes, 0..) |node, index| {
            const child = set_of[index];
            if (node.parent == no_parent or set_of[node.parent] == child) continue;
            const parent = set_of[node.parent];
            try once(arena, &sets.items[parent].branches, child);
            try once(arena, &sets.items[child].over, parent);
        }
        const made = try arena.alloc(Set, sets.items.len);
        for (made, sets.items) |*set, draft| {
            var row_count: u32 = 0;
            for (draft.spans.items) |span| row_count += span.to - span.from;
            set.* = .{ .nodes = draft.nodes.items, .spans = draft.spans.items, .row_count = row_count, .lo = draft.lo, .hi = draft.hi, .owner = draft.owner, .branches = draft.branches.items, .over = draft.over.items };
        }
        const owned = try arena.alloc([]const Span, units);
        for (owned, made[0..units]) |*spans, unit| {
            const all = try arena.dupe(Span, tree.spans[tree.span_starts[unit.lo]..tree.span_starts[unit.hi]]);
            std.sort.pdq(Span, all, {}, struct {
                fn before(_: void, a: Span, b: Span) bool {
                    return a.from < b.from;
                }
            }.before);
            var joined: std.ArrayList(Span) = .empty;
            for (all) |span| try join(arena, &joined, span);
            spans.* = joined.items;
        }
        return .{ .units = units, .sets = made, .owned = owned };
    }
};

/// The flags the workers of one lane's solves wait on. Rounds only grow,
/// from solve to solve.
pub const Crew = struct {
    /// Worker `w` raises `arrived[w]`; worker 0 answers with `go`.
    arrived: []Flag,
    go: Flag = .{},
    /// Per set: raised when a walk is through with it.
    done: []Flag,
    size: u32 = 1,
    io: std.Io = undefined,
    awake: bool = false,
    round: u64 = 0,
    walks: u64 = 0,

    /// The flags for up to `parts` workers. Caller owns the result and must
    /// `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, parts: u32) Allocator.Error!Crew {
        const flags = try gpa.alloc(Flag, if (parts == 1) 0 else 3 * @as(usize, parts) - 1);
        @memset(flags, .{});
        return .{ .arrived = flags[0..if (parts == 1) 0 else parts], .done = flags[if (parts == 1) 0 else parts..] };
    }

    /// Frees the flags.
    pub fn deinit(crew: *Crew, gpa: Allocator) void {
        gpa.free(crew.arrived.ptr[0 .. crew.arrived.len + crew.done.len]);
        crew.* = undefined;
    }

    /// Before a run of `pool` with `size` workers, who sleep where they may not poll. Asserts a flag for each.
    pub fn begin(crew: *Crew, pool: *const exec.Pool, size: u32) void {
        assert(size == 1 or size <= crew.arrived.len);
        crew.size = size;
        crew.io = pool.io;
        crew.awake = pool.awake();
    }

    /// After the run: takes over how far `worker`, any of them, has counted.
    pub fn end(crew: *Crew, worker: *const Worker) void {
        crew.round = worker.round;
        crew.walks = worker.walks;
    }
};

/// Which way a walk goes: every set after its branches, or before them.
pub const Way = enum { up, down };

/// One worker's place in the crew for one run. Every worker makes the same
/// meetings and walks in the same order.
pub const Worker = struct {
    crew: *Crew,
    index: u32,
    round: u64,
    walks: u64,

    /// Worker `index` at the start of a run.
    pub fn of(crew: *Crew, index: u32) Worker {
        assert(index < crew.size);
        return .{ .crew = crew, .index = index, .round = crew.round, .walks = crew.walks };
    }

    /// The units this worker has.
    pub fn units(worker: *const Worker, shares: *const Shares) Span {
        return .{ .from = cutOf(shares.units, worker.index, worker.crew.size), .to = cutOf(shares.units, worker.index + 1, worker.crew.size) };
    }

    /// Returns once every worker is here and worker 0 has run
    /// `alone(context)`, which sees all they wrote before and whose writes they see after.
    pub inline fn meet(worker: *Worker, context: anytype, comptime alone: anytype) void {
        const crew = worker.crew;
        if (crew.size == 1) return alone(context);
        worker.round += 1;
        if (worker.index != 0) {
            crew.arrived[worker.index].raise(crew.io, worker.round);
            return crew.go.waitAtWork(crew.io, crew.awake, worker.round);
        }
        for (crew.arrived[1..crew.size]) |*flag| flag.waitAtWork(crew.io, crew.awake, worker.round);
        alone(context);
        crew.go.raise(crew.io, worker.round);
    }

    /// Calls `visit(context, set)` for every set this worker does, each once
    /// the sets it waits for are done.
    pub inline fn walk(worker: *Worker, shares: *const Shares, comptime way: Way, context: anytype, comptime visit: anytype) void {
        const own = worker.units(shares);
        worker.walks += 1;
        const set_count: u32 = @intCast(shares.sets.len);
        for (0..2) |turn| {
            // A worker's units come before the nodes over them going up, and after them going down.
            if ((turn == 0) == (way == .up)) {
                for (own.from..own.to) |set| worker.one(shares, way, @intCast(set), context, visit);
                continue;
            }
            for (0..set_count - shares.units) |k| {
                const set: u32 = if (way == .up) shares.units + @as(u32, @intCast(k)) else set_count - 1 - @as(u32, @intCast(k));
                const owner = shares.sets[set].owner;
                if (owner >= own.from and owner < own.to) worker.one(shares, way, set, context, visit);
            }
        }
    }

    // ---- private ----

    inline fn one(worker: *Worker, shares: *const Shares, comptime way: Way, index: u32, context: anytype, comptime visit: anytype) void {
        const crew = worker.crew;
        if (crew.size == 1) return visit(context, index);
        const set = &shares.sets[index];
        for (if (way == .up) set.branches else set.over) |other| crew.done[other].waitAtWork(crew.io, crew.awake, worker.walks);
        visit(context, index);
        crew.done[index].raise(crew.io, worker.walks);
    }
};

const no_parent = std.math.maxInt(u32);

/// A set in the making.
const Draft = struct {
    nodes: std.ArrayList(u32) = .empty,
    spans: std.ArrayList(Span) = .empty,
    lo: u32,
    hi: u32,
    owner: u32,
    branches: std.ArrayList(u32) = .empty,
    over: std.ArrayList(u32) = .empty,
};

// ---- private ----

/// Where share `index` of `count` begins when `size` share them.
fn cutOf(count: u32, index: u32, size: u32) u32 {
    return @intCast(@as(u64, count) * index / size);
}

fn once(arena: Allocator, list: *std.ArrayList(u32), value: u32) Allocator.Error!void {
    if (std.mem.findScalar(u32, list.items, value) == null) try list.append(arena, value);
}

fn join(arena: Allocator, list: *std.ArrayList(Span), span: Span) Allocator.Error!void {
    if (span.from == span.to) return;
    if (list.items.len > 0 and list.items[list.items.len - 1].to == span.from) {
        list.items[list.items.len - 1].to = span.to;
        return;
    }
    try list.append(arena, span);
}
