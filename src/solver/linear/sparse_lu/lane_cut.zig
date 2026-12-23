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
//!     - `pub fn init(arena: Allocator, gpa: Allocator, structure: *const Symbolic, work: []const f64, workers: u32) Allocator.Error!Cut`
//!     - `pub fn mayRead(cut: *const Cut, reader: u32, source: u32) bool`
//!     - `pub fn longest(cut: *const Cut, gpa: Allocator, operations: []const u64) Allocator.Error!u64`
//! - `pub fn unitsOf(workers: u32, unknowns: u32) u32`: how many workers a structure is cut for.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const crews = @import("../held/crew.zig");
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

    /// Cuts the elimination tree of `structure`, step `k` costing `work[k]`,
    /// for `workers` workers. Lives in `arena`, scratch from `gpa`. Asserts that
    /// `unitsOf` allows that many.
    pub fn init(arena: Allocator, gpa: Allocator, structure: *const Symbolic, work: []const f64, workers: u32) Allocator.Error!Cut {
        const n = structure.n;
        assert(work.len == n);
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
        const shares: Shares = try .init(arena, &tree, workers);
        const set_of_node = try gpa.alloc(u32, tree.nodes.len);
        defer gpa.free(set_of_node);
        for (shares.sets, 0..) |set, index| for (set.nodes) |node| {
            set_of_node[node] = @intCast(index);
        };
        const set_of = try arena.alloc(u32, n);
        for (order, tree.node_of) |step, node| set_of[step] = set_of_node[node];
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

/// The workers a structure of `unknowns` steps is cut for where `workers`
/// are at hand: no more than it has parts, 1 where it stays whole.
pub fn unitsOf(workers: u32, unknowns: u32) u32 {
    assert(workers >= 1);
    return @min(workers, trees.partsOf(unknowns));
}
