//! The unknowns that are currents, taken out of a Newton matrix before a
//! held solve and read back after it: a matrix's pattern and which of its
//! unknowns are nodes in; the matrix and right-hand side of the nodes that
//! stay, and the whole solution made of theirs, out.
//!
//! A branch between nodes `a` and `b` with a current `i` of its own has the
//! row `p v_a + q v_b + d i = r`, and `i` enters the rows of `a` and `b`
//! alone. With a diagonal, `-w L` for a coil at the step's weight `w`, `i`
//! is eliminated, and the four entries of its nodes take the conductance
//! `1 / (w L)`. An ideal source has none: `v_b` is `v_a` and a known
//! difference, so the two columns are one, and the two rows add up to one in
//! which `i` cancels. Where the source's other end is held already
//! (`reduction.zig`), its node leaves the matrix as ground does. Both are
//! exact, so the held factor and the matrix it steers the solve of are made
//! the same way, and nothing the held solver does knows of a current but its
//! stop: a current is read through its node's conductance, and Newton tests
//! one near zero on a picoampere, so there the volts have to be better.
//! Refused, by the current's number: one whose row reads another current or
//! a third node (coupled coils, controlled sources), and a loop of sources.
//! Cites: docs/DECISIONS.md HF13; Ho, Ruehli and Brennan (1975), whose
//! modified nodal analysis has these currents.
//!
//! Contents:
//! - `pub const Found = union(enum)`: what a matrix's currents come to.
//! - `pub const Taken = struct`: one pattern's.
//!     - `pub fn init(gpa: Allocator, matrix: Pattern, numbers: ?[]const u32, voltage: []const bool, ideal_end: u32) Allocator.Error!Found`
//!     - `pub fn deinit(taken: *Taken) void`
//!     - `pub fn order(taken: *const Taken, gpa: Allocator, unknown_of: []const u32) Allocator.Error![]u32`
//!     - `pub fn enter(taken: *const Taken, plane: []const f64, lanes: usize, out: []f64) void`
//! - `pub const Passive = struct`: a matrix without the devices' state, of the nodes that stay.
//!     - `pub fn of(passive: *const Passive) system.Passive`
//! - `pub const Space = struct`: one batch's matrix and vectors.
//!     - `pub fn init(gpa: Allocator, taken: *const Taken, lanes: usize) Allocator.Error!Space`, `pub fn deinit(space: *Space, gpa: Allocator) void`
//!     - `pub fn enter(space: *Space, values: system.Values) system.Values`
//!     - `pub fn enterSide(space: *Space, plane: []const f64, rhs: []const f64) []f64`
//!     - `pub fn least(space: *const Space, values: system.Values, accuracy: core.Accuracy, share: f64, lane: usize) f64`
//!     - `pub fn leave(space: *Space, plane: []const f64, lane: usize, rhs: []f64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const system = @import("../system.zig");
const laneIndex = core.lanes.laneIndex;
const Pattern = core.pattern.Pattern;
const UnknownId = core.UnknownId;

/// What a matrix's currents come to: there are none, they can be taken out,
/// or the one of that number in the whole system stands in the way.
pub const Found = union(enum) { nothing, taken: Taken, refused: u32 };

/// The currents of one pattern. Immutable; every slice but `matrix` lives in `arena`.
pub const Taken = struct {
    arena: std.heap.ArenaAllocator,
    /// The matrix's own pattern, borrowed.
    matrix: Pattern,
    /// The matrix of the nodes that stay, and each one's number in the whole system.
    pattern: Pattern,
    unknowns: []const u32,
    /// Per unknown of the matrix, the one it is among those that stay: a node
    /// a source ties to another is that one; `none` for a current and for a node tied to a held one.
    at: []const u32,
    /// Per entry that stays the slot it is, then what else feeds some, and the ones no slot does.
    from: []const u32,
    more: []const Feed,
    unfed: []const u32,
    coils: []const Coil,
    /// In an order in which a source's staying end is known before it.
    sources: []const Source,
    /// Source `k`'s gone node's row without the source's current: `row_starts[k] .. row_starts[k + 1]`.
    row_starts: []const u32,
    row_slots: []const u32,
    row_columns: []const u32,

    /// Sorts the currents of `matrix`, whose unknown `k` is `numbers[k]` of
    /// the whole system (or `k`), a node where `voltage` says so, by the whole
    /// system's numbers; a current under `ideal_end` is an ideal source's.
    /// The caller owns what was taken and must `deinit` it; it borrows
    /// `matrix`. Scratch from `gpa`.
    pub fn init(gpa: Allocator, matrix: Pattern, numbers: ?[]const u32, voltage: []const bool, ideal_end: u32) Allocator.Error!Found {
        const n: usize = matrix.unknownCount();
        const branch_of = try gpa.alloc(u32, n);
        defer gpa.free(branch_of);
        var branches: std.ArrayList(Branch) = .empty;
        defer branches.deinit(gpa);
        for (branch_of, 0..) |*branch, unknown| {
            branch.* = none;
            if (voltage[numberOf(numbers, unknown)]) continue;
            branch.* = @intCast(branches.items.len);
            try branches.append(gpa, .{ .current = @intCast(unknown), .number = numberOf(numbers, unknown) });
        }
        if (branches.items.len == 0) return .nothing;
        for (0..n) |column| for (matrix.column_starts[column]..matrix.column_starts[column + 1]) |slot| {
            const row = matrix.row_of[slot].index();
            const reads = branch_of[row] != none;
            if (!reads and branch_of[column] == none) continue;
            const branch = &branches.items[if (reads) branch_of[row] else branch_of[column]];
            if (row == column) {
                branch.diagonal = @intCast(slot);
                continue;
            }
            const other: u32 = @intCast(if (reads) column else row);
            const end = if (branch_of[other] == none) branch.end(other) else null;
            const slots = if (reads) &branch.across else &branch.into;
            slots[end orelse return .{ .refused = branch.number }] = @intCast(slot);
        };

        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const memory = arena.allocator();
        var coils: std.ArrayList(Coil) = .empty;
        var sources: std.ArrayList(Source) = .empty;
        const refused = for (branches.items) |branch| {
            var known = branch.nodes[0] != none and (branch.diagonal != none or branch.number < ideal_end);
            for (branch.nodes, branch.across, branch.into) |node, across, into| known = known and (node == none) == (across == none) and (node == none) == (into == none);
            if (!known) break branch.number;
            if (branch.diagonal != none) try coils.append(memory, .{ .branch = branch }) else try sources.append(memory, .{ .branch = branch });
        } else try hang(gpa, sources.items, n);
        if (refused orelse if (branches.items.len + sources.items.len == n) branches.items[0].number else null) |number| {
            arena.deinit();
            return .{ .refused = number };
        }

        // Numbers for the nodes that stay, and for the others the number of the node they are tied to.
        const at = try memory.alloc(u32, n);
        @memset(at, 0);
        for (branches.items) |branch| at[branch.current] = none;
        for (sources.items) |*source| at[source.node()] = none;
        const unknowns = try memory.alloc(u32, n - branches.items.len - sources.items.len);
        var count: u32 = 0;
        for (at, 0..) |*own, unknown| if (own.* != none) {
            unknowns[count] = numberOf(numbers, unknown);
            own.* = count;
            count += 1;
        };
        assert(count == unknowns.len);
        for (sources.items) |*source| at[source.node()] = stayOf(at, source.branch.nodes[1 - source.gone]);

        // Every slot goes to the entry of its two ends; a coil brings four more.
        const slot_count: usize = matrix.slotCount();
        const ends = try gpa.alloc(UnknownId, 2 * (slot_count + 4 * coils.items.len));
        defer gpa.free(ends);
        const rows = ends[0 .. ends.len / 2];
        const columns = ends[ends.len / 2 ..];
        for (0..n) |column| for (matrix.column_starts[column]..matrix.column_starts[column + 1]) |slot| {
            rows[slot] = idOf(at[matrix.row_of[slot].index()]);
            columns[slot] = idOf(at[column]);
        };
        for (coils.items, 0..) |*coil, k| for (0..4) |place| {
            rows[slot_count + 4 * k + place] = idOf(stayOf(at, coil.branch.nodes[place / 2]));
            columns[slot_count + 4 * k + place] = idOf(stayOf(at, coil.branch.nodes[place % 2]));
        };
        const located = try core.pattern.locate(memory, gpa, count, .{ .{ .rows = rows, .columns = columns }, .{ .rows = &.{}, .columns = &.{} } });
        defer gpa.free(located.slots);
        for (coils.items, 0..) |*coil, k| for (0..4) |place| {
            coil.entries[place / 2][place % 2] = located.slots[slot_count + 4 * k + place];
        };
        const from = try memory.alloc(u32, located.pattern.slotCount());
        @memset(from, none);
        var more: std.ArrayList(Feed) = .empty;
        for (located.slots[0..slot_count], 0..) |entry, slot| {
            if (entry == none) continue;
            if (from[entry] == none) from[entry] = @intCast(slot) else try more.append(memory, .{ .entry = entry, .slot = @intCast(slot) });
        }
        var unfed: std.ArrayList(u32) = .empty;
        for (from, 0..) |*slot, entry| if (slot.* == none) {
            slot.* = 0;
            try unfed.append(memory, @intCast(entry));
        };

        // The rows of the nodes that leave, from which their sources' currents are read.
        const source_of = branch_of;
        @memset(source_of, none);
        for (sources.items, 0..) |*source, k| source_of[source.node()] = @intCast(k);
        for (sources.items) |*source| source.on = stayOf(source_of, source.branch.nodes[1 - source.gone]);
        const row_starts = try memory.alloc(u32, sources.items.len + 1);
        @memset(row_starts, 0);
        var row_slots: std.MultiArrayList(struct { source: u32, slot: u32, column: u32 }) = .empty;
        defer row_slots.deinit(gpa);
        for (0..n) |column| for (matrix.column_starts[column]..matrix.column_starts[column + 1]) |slot| {
            const k = source_of[matrix.row_of[slot].index()];
            if (k == none or slot == sources.items[k].branch.into[sources.items[k].gone]) continue;
            if (sources.items[k].node() == column) sources.items[k].diagonal = @intCast(slot);
            row_starts[k + 1] += 1;
            try row_slots.append(gpa, .{ .source = k, .slot = @intCast(slot), .column = @intCast(column) });
        };
        for (row_starts[1..], row_starts[0..sources.items.len]) |*end, start| end.* += start;
        const lists = try memory.alloc(u32, 2 * row_slots.len);
        const cursors = try gpa.dupe(u32, row_starts[0..sources.items.len]);
        defer gpa.free(cursors);
        for (row_slots.items(.source), row_slots.items(.slot), row_slots.items(.column)) |k, slot, column| {
            lists[cursors[k]] = slot;
            lists[row_slots.len + cursors[k]] = column;
            cursors[k] += 1;
        }
        // Last: the arena is copied into the result, so nothing may allocate after it.
        return .{ .taken = .{
            .arena = arena,
            .matrix = matrix,
            .pattern = located.pattern,
            .unknowns = unknowns,
            .at = at,
            .from = from,
            .more = more.items,
            .unfed = unfed.items,
            .coils = coils.items,
            .sources = sources.items,
            .row_starts = row_starts,
            .row_slots = lists[0..row_slots.len],
            .row_columns = lists[row_slots.len..],
        } };
    }

    /// Frees everything it holds.
    pub fn deinit(taken: *Taken) void {
        taken.arena.deinit();
        taken.* = undefined;
    }

    /// The nodes that stay in the order `unknown_of` eliminates the matrix's
    /// unknowns in; one that stands for several where the last of them stands,
    /// since it has all their entries. Caller owns it.
    pub fn order(taken: *const Taken, gpa: Allocator, unknown_of: []const u32) Allocator.Error![]u32 {
        assert(unknown_of.len == taken.at.len);
        const seen = try gpa.alloc(bool, taken.unknowns.len);
        defer gpa.free(seen);
        @memset(seen, false);
        const steps = try gpa.alloc(u32, taken.unknowns.len);
        var left = steps.len;
        var step = unknown_of.len;
        while (step > 0) {
            step -= 1;
            const own = taken.at[unknown_of[step]];
            if (own == none or seen[own]) continue;
            seen[own] = true;
            left -= 1;
            steps[left] = own;
        }
        assert(left == 0);
        return steps;
    }

    /// The values of the nodes that stay into `out`, of `plane`'s on the
    /// matrix's pattern, `lanes` adjacent ones an entry in both.
    pub fn enter(taken: *const Taken, plane: []const f64, lanes: usize, out: []f64) void {
        assert(plane.len == taken.matrix.slotCount() * lanes);
        assert(out.len == taken.from.len * lanes);
        // Scalar: the slots are loads by index, which no target here gathers faster.
        for (taken.from, 0..) |slot, entry| for (0..lanes) |lane| {
            out[entry * lanes + lane] = plane[slot * lanes + lane];
        };
        for (taken.unfed) |entry| @memset(out[entry * lanes ..][0..lanes], 0);
        for (taken.more) |feed| for (0..lanes) |lane| {
            out[laneIndex(feed.entry, lane, lanes)] += plane[laneIndex(feed.slot, lane, lanes)];
        };
        for (taken.coils) |*coil| for (0..lanes) |lane| {
            const ohms = plane[laneIndex(coil.branch.diagonal, lane, lanes)];
            for (coil.entries, coil.branch.into) |row, into| for (row, coil.branch.across) |entry, across| {
                if (entry != none) out[laneIndex(entry, lane, lanes)] -= plane[laneIndex(into, lane, lanes)] * plane[laneIndex(across, lane, lanes)] / ohms;
            };
        };
    }
};

/// The matrix without the devices' state that `inner` gives on the whole
/// pattern, as one of the nodes that stay: still a matrix of branches, since
/// nodes tied together add theirs up and a coil brings one.
pub const Passive = struct {
    taken: *const Taken,
    inner: system.Passive,

    /// It as the linear purpose asks it. Borrows `passive`.
    pub fn of(passive: *const Passive) system.Passive {
        return .{ .context = passive, .fill = fill };
    }

    // ---- private ----

    fn fill(context: *const anyopaque, gpa: Allocator, pool: *exec.Pool, lane: usize, weight: f64, out: []f64) Allocator.Error!void {
        const passive: *const Passive = @ptrCast(@alignCast(context));
        const plane = try gpa.alloc(f64, passive.taken.matrix.slotCount());
        defer gpa.free(plane);
        try passive.inner.fill(passive.inner.context, gpa, pool, lane, weight, plane);
        passive.taken.enter(plane, 1, out);
    }
};

/// What one batch keeps: the matrix and right-hand side of the nodes that
/// stay, and how far each source's gone node lies from the node it is tied to.
pub const Space = struct {
    taken: *const Taken,
    lanes: usize,
    /// All of it: `plane` and `side` of the nodes that stay, and an offset a source, `lanes` adjacent ones each; one lane's vector on the matrix's unknowns.
    memory: []f64,
    plane: []f64,
    side: []f64,
    offsets: []f64,
    aside: []f64,
    passive: Passive = undefined,

    /// The vectors of `lanes` lanes on `taken`, which it borrows. Caller owns it and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, taken: *const Taken, lanes: usize) Allocator.Error!Space {
        const sizes = [_]usize{ taken.from.len * lanes, taken.unknowns.len * lanes, taken.sources.len * lanes, taken.at.len };
        const memory = try gpa.alloc(f64, sizes[0] + sizes[1] + sizes[2] + sizes[3]);
        const after = memory[sizes[0]..];
        return .{ .taken = taken, .lanes = lanes, .memory = memory, .plane = memory[0..sizes[0]], .side = after[0..sizes[1]], .offsets = after[sizes[1]..][0..sizes[2]], .aside = after[sizes[1] + sizes[2] ..] };
    }

    /// Frees the vectors.
    pub fn deinit(space: *Space, gpa: Allocator) void {
        gpa.free(space.memory);
        space.* = undefined;
    }

    /// `values`, on the matrix's pattern, as those of the nodes that stay. Valid until the next, or until `space` moves.
    pub fn enter(space: *Space, values: system.Values) system.Values {
        var own = values;
        own.jacobian = space.plane;
        own.unknowns = space.taken.unknowns;
        space.taken.enter(values.jacobian, space.lanes, space.plane);
        if (values.passive) |inner| {
            space.passive = .{ .taken = space.taken, .inner = inner };
            own.passive = space.passive.of();
        }
        return own;
    }

    /// The right-hand side of the nodes that stay for `rhs`, the matrix's, whose values are `plane`: the held solver's to write its answer in.
    pub fn enterSide(space: *Space, plane: []const f64, rhs: []const f64) []f64 {
        const taken = space.taken;
        const lanes = space.lanes;
        const aside = space.aside;
        const out = space.side;
        @memset(out, 0);
        for (0..lanes) |lane| {
            for (aside, 0..) |*value, unknown| value.* = rhs[laneIndex(unknown, lane, lanes)];
            for (taken.sources, 0..) |*source, k| {
                const branch = &source.branch;
                const base = if (source.on == none) 0 else space.offsets[laneIndex(source.on, lane, lanes)];
                space.offsets[laneIndex(k, lane, lanes)] = base + rhs[laneIndex(branch.current, lane, lanes)] / plane[laneIndex(branch.across[source.gone], lane, lanes)];
            }
            for (taken.sources, 0..) |*source, k| {
                // A source at its value ties its nodes by an exact zero, and the column is not read.
                const offset = space.offsets[laneIndex(k, lane, lanes)];
                if (offset == 0) continue;
                const node = source.node();
                for (taken.matrix.column_starts[node]..taken.matrix.column_starts[node + 1]) |slot| aside[taken.matrix.row_of[slot].index()] -= plane[laneIndex(slot, lane, lanes)] * offset;
            }
            for (taken.coils) |*coil| {
                const amperes = aside[coil.branch.current] / plane[laneIndex(coil.branch.diagonal, lane, lanes)];
                for (coil.branch.nodes, coil.branch.into) |node, into| if (node != none) {
                    aside[node] -= plane[laneIndex(into, lane, lanes)] * amperes;
                };
            }
            for (taken.at, aside) |own, value| if (own != none) {
                out[laneIndex(own, lane, lanes)] += value;
            };
        }
        return out;
    }

    /// How little lane `lane`'s update may be taken to reach, in units of
    /// Newton's test, so that a stop at `share` of it leaves every current a
    /// tenth of its own test: one, or less where a current is small.
    /// `values` are the matrix's own. A node's row is taken for three times its diagonal.
    pub fn least(space: *const Space, values: system.Values, accuracy: core.Accuracy, share: f64, lane: usize) f64 {
        const taken = space.taken;
        const lanes = space.lanes;
        var highest: f64 = 0;
        for (taken.unknowns) |unknown| highest = @max(highest, @abs(values.iterate[laneIndex(unknown, lane, lanes)]));
        const volts = share * (accuracy.reltol * highest + accuracy.vntol);
        var reach: f64 = 1;
        for (taken.coils) |*coil| reach = @min(reach, spare * testOf(values, accuracy, &coil.branch, lane, lanes) * @abs(values.jacobian[laneIndex(coil.branch.diagonal, lane, lanes)]) / (2 * volts));
        for (taken.sources) |*source| if (source.diagonal != none) {
            reach = @min(reach, spare * testOf(values, accuracy, &source.branch, lane, lanes) / (3 * volts * @abs(values.jacobian[laneIndex(source.diagonal, lane, lanes)])));
        };
        return reach;
    }

    /// Lane `lane`'s whole solution in the place of its right-hand side in
    /// `rhs`, from the nodes' that the held solver left in what `enterSide` gave.
    pub fn leave(space: *Space, plane: []const f64, lane: usize, rhs: []f64) void {
        const taken = space.taken;
        const lanes = space.lanes;
        const x = space.aside;
        for (x, taken.at) |*value, own| value.* = if (own == none) 0 else space.side[laneIndex(own, lane, lanes)];
        for (taken.sources, 0..) |*source, k| x[source.node()] += space.offsets[laneIndex(k, lane, lanes)];
        for (taken.coils) |*coil| {
            var volts = rhs[laneIndex(coil.branch.current, lane, lanes)];
            for (coil.branch.nodes, coil.branch.across) |node, across| if (node != none) {
                volts -= plane[laneIndex(across, lane, lanes)] * x[node];
            };
            x[coil.branch.current] = volts / plane[laneIndex(coil.branch.diagonal, lane, lanes)];
        }
        // The last source first: the row of a node reads the currents of the sources that hang on it.
        var k = taken.sources.len;
        while (k > 0) {
            k -= 1;
            const source = &taken.sources[k];
            var amperes = rhs[laneIndex(source.node(), lane, lanes)];
            for (taken.row_starts[k]..taken.row_starts[k + 1]) |entry| amperes -= plane[laneIndex(taken.row_slots[entry], lane, lanes)] * x[taken.row_columns[entry]];
            x[source.branch.current] = amperes / plane[laneIndex(source.branch.into[source.gone], lane, lanes)];
        }
        for (x, 0..) |value, unknown| rhs[laneIndex(unknown, lane, lanes)] = value;
    }
};

/// A branch whose current is an unknown.
const Branch = struct {
    current: u32,
    /// The current's number in the whole system.
    number: u32,
    /// The slot of its diagonal, `none` for an ideal source.
    diagonal: u32 = none,
    /// Its nodes in the matrix, the first there always; per node, the slot
    /// of the branch's row in the node's column, and of the current in the node's row.
    nodes: [2]u32 = @splat(none),
    across: [2]u32 = @splat(none),
    into: [2]u32 = @splat(none),

    /// Which of its two ends `node` is, taking a free one; null for a third node.
    fn end(branch: *Branch, node: u32) ?usize {
        for (&branch.nodes, 0..) |*own, at| {
            if (own.* == none) own.* = node;
            if (own.* == node) return at;
        }
        return null;
    }
};

/// A branch with a diagonal, and the entries its conductance enters, by the row's end and the column's.
const Coil = struct { branch: Branch, entries: [2][2]u32 = undefined };

/// An ideal source; the node at its end `gone` leaves the matrix for the other's sake,
/// which itself is gone where source `on` took it.
const Source = struct {
    branch: Branch,
    gone: u1 = 0,
    on: u32 = none,
    /// The slot of the gone node's diagonal.
    diagonal: u32 = none,

    fn node(source: *const Source) u32 {
        return source.branch.nodes[source.gone];
    }
};

/// Slot `slot` of the matrix, added to entry `entry` of what stays.
const Feed = struct { entry: u32, slot: u32 };

/// A node that is ground, held or not there; an unknown without an entry.
const none = std.math.maxInt(u32);

// ---- private ----

/// Puts `sources` in an order in which each hangs on a node known before it:
/// the ones with an end that is held, then what hangs on those, then, tree by
/// tree, the rest on one node each that stays. Returns the number of the current of a source
/// whose ends are both known, a loop, or null. A pass over the rest for every link of the longest chain.
fn hang(gpa: Allocator, sources: []Source, unknown_count: usize) Allocator.Error!?u32 {
    const known = try gpa.alloc(bool, unknown_count);
    defer gpa.free(known);
    @memset(known, false);
    var hung: usize = 0;
    while (hung < sources.len) {
        const before = hung;
        for (before..sources.len) |index| {
            const nodes = sources[index].branch.nodes;
            const first = known[nodes[0]];
            const second = nodes[1] == none or known[nodes[1]];
            if (first and second) return sources[index].branch.number;
            if (!first and !second) continue;
            sources[index].gone = @intFromBool(first);
            known[sources[index].node()] = true;
            std.mem.swap(Source, &sources[index], &sources[hung]);
            hung += 1;
        }
        if (hung == before) known[sources[hung].branch.nodes[0]] = true;
    }
    return null;
}

/// The share of a current's test that the solve may leave it off by.
const spare = 0.1;

/// Newton's test of `branch`'s current at the iterate, in amperes.
fn testOf(values: system.Values, accuracy: core.Accuracy, branch: *const Branch, lane: usize, lanes: usize) f64 {
    return accuracy.reltol * @abs(values.iterate[laneIndex(branch.number, lane, lanes)]) + accuracy.abstol;
}

fn numberOf(numbers: ?[]const u32, unknown: usize) u32 {
    return if (numbers) |own| own[unknown] else @intCast(unknown);
}

fn stayOf(at: []const u32, node: u32) u32 {
    return if (node == none) none else at[node];
}

fn idOf(own: u32) UnknownId {
    return if (own == none) .none else .from(own);
}
