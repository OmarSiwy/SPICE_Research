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
//! the same way, and nothing the held solver does knows of a current. A
//! current is as good as the volts it is read from; Newton's own test of it stands.
//! Controlled, its row reads third nodes or its current enters their rows, and it goes the same way with weights: `v_b` is
//! `v_a` and a gain times what is read, and `b`'s row goes to those rows too. The matrix the factor is made of has neither, to stay one of branches.
//! Refused, by its number: a current that reads another, a coil with third nodes, and a loop of sources, by their ends or by what they read.
//! Cites: docs/DECISIONS.md HF13 and HF17; Ho, Ruehli and Brennan (1975), whose
//! modified nodal analysis has these currents.
//!
//! Contents:
//! - `pub const Found = union(enum)`: what a matrix's currents come to.
//! - `pub const Taken = struct`: one pattern's.
//!     - `pub fn init(gpa: Allocator, matrix: Pattern, numbers: ?[]const u32, voltage: []const bool, ideal_end: u32) Allocator.Error!Found`
//!     - `pub fn deinit(taken: *Taken) void`
//!     - `pub fn order(taken: *const Taken, gpa: Allocator, unknown_of: []const u32) Allocator.Error![]u32`
//!     - `pub fn enter(taken: *const Taken, pool: *exec.Pool, plane: []const f64, lanes: usize, coupled: bool, weights: []f64, out: []f64) void`
//! - `pub const Passive = struct`: a matrix without the devices' state, of the nodes that stay.
//!     - `pub fn of(passive: *const Passive) system.Passive`
//! - `pub const Space = struct`: one batch's matrix and vectors.
//!     - `pub fn init(gpa: Allocator, taken: *const Taken, lanes: usize) Allocator.Error!Space`, `pub fn deinit(space: *Space, gpa: Allocator) void`
//!     - `pub fn enter(space: *Space, pool: *exec.Pool, values: system.Values) system.Values`
//!     - `pub fn enterSide(space: *Space, plane: []const f64, rhs: []const f64) []f64`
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
    /// The third nodes, branch by branch; the shares of the rows and columns that leave with weights; the slots that go by them.
    thirds: []const Third,
    terms: []const Term,
    scaled: []const Scaled,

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
        var thirds: std.ArrayList(Third) = .empty;
        defer thirds.deinit(gpa);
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
            // An end is held by the current and holds it.
            if (branch_of[other] == none and std.mem.findScalar(UnknownId, matrix.row_of[matrix.column_starts[row]..matrix.column_starts[row + 1]], .from(column)) == null) {
                try thirds.append(gpa, .{ .node = other, .slot = @intCast(slot), .reads = reads, .next = branch.third });
                branch.third = @intCast(thirds.items.len - 1);
                continue;
            }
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
            if (branch.nodes[0] == none or (if (branch.diagonal != none) branch.third != none else branch.number >= ideal_end)) break branch.number;
            if (branch.diagonal != none) try coils.append(memory, .{ .branch = branch }) else try sources.append(memory, .{ .branch = branch });
        } else try hang(gpa, sources.items, thirds.items, n);
        if (refused orelse if (branches.items.len + sources.items.len == n) branches.items[0].number else null) |number| {
            arena.deinit();
            return .{ .refused = number };
        }

        // Numbers for the nodes that stay, and for the others the number of the node they are tied to.
        const at = try memory.alloc(u32, n);
        @memset(at, 0);
        for (branches.items) |branch| at[branch.current] = none;
        const source_of = branch_of;
        @memset(source_of, none);
        for (sources.items, 0..) |*source, k| {
            at[source.node()] = none;
            source_of[source.node()] = @intCast(k);
        }
        const unknowns = try memory.alloc(u32, n - branches.items.len - sources.items.len);
        var count: u32 = 0;
        for (at, 0..) |*own, unknown| if (own.* != none) {
            unknowns[count] = numberOf(numbers, unknown);
            own.* = count;
            count += 1;
        };
        assert(count == unknowns.len);
        var shares: Shares = .{ .memory = memory, .at = at, .source_of = source_of, .sources = sources.items };
        for (sources.items) |*source| try shares.of(source, thirds.items);

        // Every slot goes to the entry of its two ends, or by their shares; a coil brings four more.
        const slot_count: usize = matrix.slotCount();
        const ends = try gpa.alloc(UnknownId, 2 * (slot_count + 4 * coils.items.len));
        defer gpa.free(ends);
        const rows = ends[0 .. ends.len / 2];
        const columns = ends[ends.len / 2 ..];
        for (0..n) |column| for (matrix.column_starts[column]..matrix.column_starts[column + 1]) |slot| {
            rows[slot] = idOf(at[matrix.row_of[slot].index()]);
            columns[slot] = idOf(at[column]);
            if (thirds.items.len > 0) try shares.feed(@intCast(slot), matrix.row_of[slot].index(), @intCast(column));
        };
        for (coils.items, 0..) |*coil, k| for (0..4) |place| {
            rows[slot_count + 4 * k + place] = idOf(stayOf(at, coil.branch.nodes[place / 2]));
            columns[slot_count + 4 * k + place] = idOf(stayOf(at, coil.branch.nodes[place % 2]));
            try shares.feed(@intCast(slot_count + 4 * k + place), coil.branch.nodes[place / 2], coil.branch.nodes[place % 2]);
        };
        const located = try core.pattern.locate(memory, gpa, count, .{ .{ .rows = rows, .columns = columns }, .{ .rows = shares.rows.items, .columns = shares.columns.items } });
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

        for (shares.scaled.items, located.slots[ends.len / 2 ..]) |*scaled, entry| scaled.entry = entry;

        // The rows of the nodes that leave, from which their sources' currents are read.
        const row_starts = try memory.alloc(u32, sources.items.len + 1);
        @memset(row_starts, 0);
        var row_slots: std.MultiArrayList(struct { source: u32, slot: u32, column: u32 }) = .empty;
        defer row_slots.deinit(gpa);
        for (0..n) |column| for (matrix.column_starts[column]..matrix.column_starts[column + 1]) |slot| {
            const k = source_of[matrix.row_of[slot].index()];
            if (k == none or slot == sources.items[k].branch.into[sources.items[k].gone]) continue;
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
        // The arena is copied into the result, so nothing may allocate after it.
        return .{ .taken = .{
            .thirds = try memory.dupe(Third, thirds.items),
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
            .terms = shares.terms.items,
            .scaled = shares.scaled.items,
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
    /// matrix's pattern, `lanes` adjacent ones an entry in both; and the weights
    /// of the terms, nothing for those of third nodes where it is not `coupled`.
    pub fn enter(taken: *const Taken, pool: *exec.Pool, plane: []const f64, lanes: usize, coupled: bool, weights: []f64, out: []f64) void {
        assert(plane.len == taken.matrix.slotCount() * lanes);
        assert(out.len == taken.from.len * lanes);
        // Scalar: the slots are loads by index, which no target here gathers faster. Shared, for it is the whole matrix at every iteration.
        const Copy = struct { from: []const u32, plane: []const f64, lanes: usize, out: []f64 };
        pool.run(@intCast(@divCeil(taken.from.len, entries_a_part)), &Copy{ .from = taken.from, .plane = plane, .lanes = lanes, .out = out }, struct {
            fn part(copy: *const Copy, index: u32, _: u32) void {
                const first = @as(usize, index) * entries_a_part;
                for (copy.from[first..@min(first + entries_a_part, copy.from.len)], first..) |slot, entry| for (0..copy.lanes) |lane| {
                    copy.out[entry * copy.lanes + lane] = copy.plane[slot * copy.lanes + lane];
                };
            }
        }.part);
        for (taken.unfed) |entry| @memset(out[entry * lanes ..][0..lanes], 0);
        for (taken.more) |feed| for (0..lanes) |lane| {
            out[laneIndex(feed.entry, lane, lanes)] += plane[laneIndex(feed.slot, lane, lanes)];
        };
        for (taken.coils) |*coil| for (0..lanes) |lane| for (coil.entries, 0..) |row, into| for (row, 0..) |entry, across| {
            if (entry != none) out[laneIndex(entry, lane, lanes)] -= coil.siemens(plane, lane, lanes, into, across);
        };
        for (0..lanes) |lane| {
            for (taken.terms, 0..) |*term, k| {
                const times = if (term.third and !coupled) 0 else if (term.times == none) 1 else weights[laneIndex(term.times, lane, lanes)];
                weights[laneIndex(k, lane, lanes)] = -times * plane[laneIndex(term.over, lane, lanes)] / plane[laneIndex(term.under, lane, lanes)];
            }
            for (taken.scaled) |*scaled| {
                const place = scaled.slot -% taken.matrix.slotCount();
                var value = if (scaled.slot < taken.matrix.slotCount()) plane[laneIndex(scaled.slot, lane, lanes)] else -taken.coils[place / 4].siemens(plane, lane, lanes, place % 4 / 2, place % 2);
                for (scaled.terms) |term| if (term != none) {
                    value *= weights[laneIndex(term, lane, lanes)];
                };
                out[laneIndex(scaled.entry, lane, lanes)] += value;
            }
        }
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
        const values = try gpa.alloc(f64, passive.taken.matrix.slotCount() + passive.taken.terms.len);
        defer gpa.free(values);
        const plane = values[0..passive.taken.matrix.slotCount()];
        try passive.inner.fill(passive.inner.context, gpa, pool, lane, weight, plane);
        passive.taken.enter(pool, plane, 1, false, values[plane.len..], out);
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
    /// The weights of the terms, as `enter` left them.
    weights: []f64,
    passive: Passive = undefined,

    /// The vectors of `lanes` lanes on `taken`, which it borrows. Caller owns it and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, taken: *const Taken, lanes: usize) Allocator.Error!Space {
        const sizes = [_]usize{ taken.from.len * lanes, taken.unknowns.len * lanes, taken.sources.len * lanes, taken.at.len, taken.terms.len * lanes };
        const memory = try gpa.alloc(f64, sizes[0] + sizes[1] + sizes[2] + sizes[3] + sizes[4]);
        const after = memory[sizes[0]..];
        return .{ .taken = taken, .lanes = lanes, .memory = memory, .plane = memory[0..sizes[0]], .side = after[0..sizes[1]], .offsets = after[sizes[1]..][0..sizes[2]], .aside = after[sizes[1] + sizes[2] ..][0..sizes[3]], .weights = after[sizes[1] + sizes[2] + sizes[3] ..] };
    }

    /// Frees the vectors.
    pub fn deinit(space: *Space, gpa: Allocator) void {
        gpa.free(space.memory);
        space.* = undefined;
    }

    /// `values`, on the matrix's pattern, as those of the nodes that stay. Valid until the next, or until `space` moves.
    pub fn enter(space: *Space, pool: *exec.Pool, values: system.Values) system.Values {
        var own = values;
        own.jacobian = space.plane;
        own.unknowns = space.taken.unknowns;
        space.taken.enter(pool, values.jacobian, space.lanes, true, space.weights, space.plane);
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
                var known = rhs[laneIndex(branch.current, lane, lanes)];
                var at = branch.third;
                while (at != none) : (at = taken.thirds[at].next) {
                    const third = &taken.thirds[at];
                    if (third.reads and third.on != none) known -= plane[laneIndex(third.slot, lane, lanes)] * space.offsets[laneIndex(third.on, lane, lanes)];
                }
                space.offsets[laneIndex(k, lane, lanes)] = base + known / plane[laneIndex(branch.across[source.gone], lane, lanes)];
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
            for (taken.sources) |*source| for (source.rows[0]..source.rows[1]) |k| {
                out[laneIndex(taken.terms[k].stay, lane, lanes)] += space.weights[laneIndex(k, lane, lanes)] * aside[source.node()];
            };
        }
        return out;
    }

    /// Lane `lane`'s whole solution in the place of its right-hand side in
    /// `rhs`, from the nodes' that the held solver left in what `enterSide` gave.
    pub fn leave(space: *Space, plane: []const f64, lane: usize, rhs: []f64) void {
        const taken = space.taken;
        const lanes = space.lanes;
        const x = space.aside;
        for (x, taken.at) |*value, own| value.* = if (own == none) 0 else space.side[laneIndex(own, lane, lanes)];
        for (taken.sources, 0..) |*source, k| {
            for (source.columns[0]..source.columns[1]) |term| x[source.node()] += space.weights[laneIndex(term, lane, lanes)] * space.side[laneIndex(taken.terms[term].stay, lane, lanes)];
            x[source.node()] += space.offsets[laneIndex(k, lane, lanes)];
        }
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

/// What a worker copies at a time: some microseconds, for a meeting costs one.
const entries_a_part = 1 << 14;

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
    /// The first of its third nodes.
    third: u32 = none,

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
const Coil = struct {
    branch: Branch,
    entries: [2][2]u32 = undefined,
    /// What the volts at its end `across` take from the row of its end `into`.
    fn siemens(coil: *const Coil, plane: []const f64, lane: usize, lanes: usize, into: usize, across: usize) f64 {
        return plane[laneIndex(coil.branch.into[into], lane, lanes)] * plane[laneIndex(coil.branch.across[across], lane, lanes)] / plane[laneIndex(coil.branch.diagonal, lane, lanes)];
    }
};

/// An ideal source; the node at its end `gone` leaves the matrix for the other's sake,
/// which itself is gone where source `on` took it. Where that takes `weighted` shares, the terms of its row and of its column.
const Source = struct {
    branch: Branch,
    gone: u1 = 0,
    on: u32 = none,
    weighted: bool = false,
    rows: [2]u32 = @splat(0),
    columns: [2]u32 = @splat(0),

    fn node(source: *const Source) u32 {
        return source.branch.nodes[source.gone];
    }
};

/// A node that a branch reads, or whose row its current enters, and that is no end of it; gone where source `on` took it; and the branch's next.
const Third = struct { node: u32, slot: u32, reads: bool, next: u32, on: u32 = none };

/// A share of a row or column that leaves, for node `stay`: slot `over` by slot `under`, the sign turned, of term `times`.
const Term = struct { stay: u32, over: u32, under: u32, times: u32, third: bool };

/// Slot `slot`, or a coil's place past them, times the terms of its row and column, added to entry `entry`.
const Scaled = struct { slot: u32, terms: [2]u32, entry: u32 = none };

/// The shares of what leaves, as they are found.
const Shares = struct {
    memory: Allocator,
    at: []u32,
    source_of: []const u32,
    sources: []const Source,
    terms: std.ArrayList(Term) = .empty,
    scaled: std.ArrayList(Scaled) = .empty,
    rows: std.ArrayList(UnknownId) = .empty,
    columns: std.ArrayList(UnknownId) = .empty,

    /// Those of the node `source` takes, after the sources before it.
    fn of(shares: *Shares, source: *Source, thirds: []Third) Allocator.Error!void {
        const branch = &source.branch;
        const partner = branch.nodes[1 - source.gone];
        source.on = stayOf(shares.source_of, partner);
        source.weighted = branch.third != none or source.on != none and shares.sources[source.on].weighted;
        if (!source.weighted) {
            shares.at[source.node()] = stayOf(shares.at, partner);
            return;
        }
        for ([_]*[2]u32{ &source.rows, &source.columns }, [_][2]u32{ branch.into, branch.across }, [_]bool{ false, true }) |span, slots, reads| {
            span[0] = @intCast(shares.terms.items.len);
            if (partner != none) try shares.add(partner, reads, slots[1 - source.gone], slots[source.gone], false);
            var at = branch.third;
            while (at != none) : (at = thirds[at].next) {
                const third = &thirds[at];
                third.on = shares.source_of[third.node];
                if (third.reads == reads) try shares.add(third.node, reads, third.slot, slots[source.gone], true);
            }
            span[1] = @intCast(shares.terms.items.len);
        }
    }

    fn add(shares: *Shares, node: u32, reads: bool, over: u32, under: u32, third: bool) Allocator.Error!void {
        var k: u32 = 0;
        while (shares.get(node, reads, k)) |own| : (k += 1) try shares.terms.append(shares.memory, .{ .stay = own[0], .over = over, .under = under, .times = own[1], .third = third });
    }

    /// Share `k` of `node`'s column (`reads`) or row, the node that stays and the term: itself with none, or one of its own; null past the last.
    fn get(shares: *const Shares, node: u32, reads: bool, k: u32) ?[2]u32 {
        const source = stayOf(shares.source_of, node);
        if (source == none or !shares.sources[source].weighted) return if (k == 0 and stayOf(shares.at, node) != none) .{ shares.at[node], none } else null;
        const span = if (reads) shares.sources[source].columns else shares.sources[source].rows;
        return if (span[0] + k < span[1]) .{ shares.terms.items[span[0] + k].stay, span[0] + k } else null;
    }

    /// Slot `slot`, of row `row` and column `column`, by their shares, where one of the two has a term.
    fn feed(shares: *Shares, slot: u32, row: u32, column: u32) Allocator.Error!void {
        var i: u32 = 0;
        while (shares.get(row, false, i)) |a| : (i += 1) {
            var j: u32 = 0;
            while (shares.get(column, true, j)) |b| : (j += 1) {
                if (a[1] == none and b[1] == none) return;
                try shares.scaled.append(shares.memory, .{ .slot = slot, .terms = .{ a[1], b[1] } });
                try shares.rows.append(shares.memory, .from(a[0]));
                try shares.columns.append(shares.memory, .from(b[0]));
            }
        }
    }
};

/// Slot `slot` of the matrix, added to entry `entry` of what stays.
const Feed = struct { entry: u32, slot: u32 };

/// A node that is ground, held or not there; an unknown without an entry.
const none = std.math.maxInt(u32);

// ---- private ----

/// Puts `sources` in an order in which each hangs on a node known before it:
/// the ones with an end that is held, then what hangs on those, then, tree by
/// tree, the rest on one node each that stays, a third node before another; one whose third node
/// is open waits a turn. Returns the number of the current that closes a loop, or null.
fn hang(gpa: Allocator, sources: []Source, thirds: []const Third, unknown_count: usize) Allocator.Error!?u32 {
    // The sources at each node, as lists: a source's next at its first end, then at its second.
    const words = try gpa.alloc(u32, unknown_count + 2 * sources.len);
    defer gpa.free(words);
    const first_at = words[0..unknown_count];
    const next_at = words[unknown_count..];
    @memset(first_at, none);
    for (sources, 0..) |*source, k| for (source.branch.nodes, 0..) |node, end| if (node != none) {
        next_at[2 * k + end] = first_at[node];
        first_at[node] = @intCast(2 * k + end);
    };
    const known = try gpa.alloc(bool, unknown_count);
    defer gpa.free(known);
    for (known, first_at) |*own, link| own.* = link == none;
    const placed = try gpa.alloc(bool, sources.len);
    defer gpa.free(placed);
    @memset(placed, false);
    var hung: std.ArrayList(Source) = try .initCapacity(gpa, sources.len);
    defer hung.deinit(gpa);
    // Every known end first, then a tree for each node that stays: whatever hangs on what was placed is placed next. The first turn may only say which nodes stay.
    for (0..sources.len + 1) |turn| {
        const before = hung.items.len;
        if (before == sources.len) break;
        for (0..2 * sources.len + thirds.len) |root| {
            const stays = if (root < sources.len or root >= sources.len + thirds.len) none else thirds[root - sources.len].node;
            const k = if (stays == none) root % (sources.len + thirds.len) else first_at[stays] / 2;
            if (k >= sources.len or placed[k]) continue;
            const nodes = sources[k].branch.nodes;
            if ((nodes[1] == none or known[nodes[0]] or known[nodes[1]]) != (root < sources.len)) continue;
            if (root >= sources.len) known[if (stays == none) nodes[0] else stays] = true;
            var looked = hung.items.len;
            if (hangOne(sources, k, thirds, placed, known, &hung)) |loop| return loop;
            while (looked < hung.items.len) : (looked += 1) {
                for (hung.items[looked].branch.nodes) |node| {
                    if (node == none) continue;
                    var link = first_at[node];
                    while (link != none) : (link = next_at[link]) {
                        if (!placed[link / 2]) if (hangOne(sources, link / 2, thirds, placed, known, &hung)) |loop| return loop;
                    }
                }
            }
        }
        if (turn > 0 and hung.items.len == before) return sources[std.mem.findScalar(bool, placed, false).?].branch.number;
    }
    @memcpy(sources, hung.items);
    return null;
}

/// Hangs source `k` on its known end: its other node goes, and is known; not yet where a third node is open. Returns its current's number where both are.
fn hangOne(sources: []Source, k: usize, thirds: []const Third, placed: []bool, known: []bool, hung: *std.ArrayList(Source)) ?u32 {
    const nodes = sources[k].branch.nodes;
    const first = known[nodes[0]];
    const second = nodes[1] == none or known[nodes[1]];
    if (first and second) return sources[k].branch.number;
    assert(first or second);
    var at = sources[k].branch.third;
    while (at != none) : (at = thirds[at].next) if (!known[thirds[at].node]) return null;
    placed[k] = true;
    var source = sources[k];
    source.gone = @intFromBool(first);
    known[source.node()] = true;
    hung.appendAssumeCapacity(source);
    return null;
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
