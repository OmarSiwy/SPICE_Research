//! Sources of voltage in the pivot sequence: the current of an ideal source
//! between two nodes has no diagonal, so it is eliminated as a pair with one of them. A
//! pattern whose zero-free diagonal is matched in; the currents to pair and
//! which rows an ordering may see on their own diagonals out; then, from
//! the order made on that symmetric pattern, the one with the pairs in it.
//!
//! A source between nodes `a` and `b` holds a 1 in the row of its current at
//! both. Taken early, `a` with that row and the current with `a`'s, it makes one
//! node of the two, at pivots of 1. Were `b` first, its own conductance, some 1e-4,
//! would stand beside that 1 in its column and be refused by SPICE's `pivrel` at every
//! factor. So a column goes after the pairs of all the sources it reads, a controlled
//! source's other columns too. Sources that share nodes are a tree: the nodes are given
//! one each in the order's sequence, by the search that finds the zero-free diagonal
//! (`transversal.zig`), so the node the order takes last keeps its own row.
//! Cites: docs/DECISIONS.md SO13; Bunch and Kaufman 1977, whose pivots of two by two these are, known beforehand.
//!
//! Contents:
//! - `pub const Given = struct`: a pattern by columns and by rows, its matching, and the columns already taken.
//! - `pub const Pairs = struct`: the sources of one pattern.
//!     - `pub fn init(gpa: Allocator, given: Given) Allocator.Error!?Pairs`
//!     - `pub fn deinit(pairs: *Pairs, gpa: Allocator) void`
//!     - `pub fn arrange(pairs: *const Pairs, gpa: Allocator, given: Given, order: []u32, row_of_column: []u32) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const take = @import("core").take;
const augment = @import("transversal.zig").augment;

/// A pattern by columns and by rows, the row each column was matched to and
/// back, and per column whether it leads the order already.
pub const Given = struct {
    column_starts: []const u32,
    rows: []const u32,
    row_starts: []const u32,
    columns_of_row: []const u32,
    row_of_column: []const u32,
    column_of_row: []const u32,
    led: []const u32,

    fn holds(given: Given, row: u32, column: u32) bool {
        return std.mem.findScalar(u32, given.rows[given.column_starts[column]..given.column_starts[column + 1]], row) != null;
    }

    /// Whether node `node` is still an unknown: its column and its own row both wait for the order.
    fn waits(given: Given, node: u32) bool {
        return given.led[node] == 0 and given.led[given.column_of_row[node]] == 0;
    }

    /// Whether `node` is an end of the source of `current`: each holds the other, and it waits.
    fn ends(given: Given, node: u32, current: u32) bool {
        return given.waits(node) and given.holds(node, current) and given.holds(current, node);
    }

    /// Whether `column` is the current of a source: no diagonal, and one or two ends, which have theirs.
    fn isSource(given: Given, column: u32) bool {
        if (given.led[column] == 1 or given.holds(column, column)) return false;
        var count: usize = 0;
        for (given.columns_of_row[given.row_starts[column]..given.row_starts[column + 1]]) |node| {
            if (!given.ends(node, column)) continue;
            if (!given.holds(node, node)) return false;
            count += 1;
        }
        return count == 1 or count == 2;
    }
};

/// The sources of one pattern that are eliminated in pairs.
pub const Pairs = struct {
    /// Per vertex, whether the ordering is to see its row as its own: a source's, or one of its nodes'.
    natural: []bool,
    /// The sources at node `k`: `currents[starts[k] .. starts[k + 1]]`; and how many there are in all.
    starts: []u32,
    currents: []u32,
    count: usize,

    /// Finds them; null where there are none, or more of them than nodes to
    /// pair with, which a controlled source's other columns can make solvable. Caller owns the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, given: Given) Allocator.Error!?Pairs {
        const n = given.row_of_column.len;
        const natural = try gpa.alloc(bool, n);
        for (natural, 0..) |*own, column| own.* = given.isSource(@intCast(column));
        var pairs: Pairs = .{ .natural = natural, .starts = &.{}, .currents = &.{}, .count = std.mem.countScalar(bool, natural, true) };
        errdefer pairs.deinit(gpa);
        if (pairs.count == 0) {
            pairs.deinit(gpa);
            return null;
        }
        var currents: std.ArrayList(u32) = .empty;
        errdefer currents.deinit(gpa);
        pairs.starts = try gpa.alloc(u32, n + 1);
        for (pairs.starts[0..n], 0..) |*start, node| {
            start.* = @intCast(currents.items.len);
            for (given.rows[given.column_starts[node]..given.column_starts[node + 1]]) |row| {
                if (natural[row] and given.ends(@intCast(node), row)) try currents.append(gpa, row);
            }
        }
        pairs.starts[n] = @intCast(currents.items.len);
        pairs.currents = try currents.toOwnedSlice(gpa);

        // Whether each can have a node of its own, asked of those with one source first: a hub that holds a thousand then searches once.
        const words = try gpa.alloc(u32, 6 * n);
        defer gpa.free(words);
        var asked: usize = 0;
        for ([_]bool{ true, false }) |one| for (pairs.starts[0..n], pairs.starts[1..], 0..) |from, to, node| {
            if ((to == from + 1) != one) continue;
            words[5 * n + asked] = @intCast(node);
            asked += 1;
        };
        var sound = pairs.share(words[5 * n ..], words[0 .. 5 * n]);
        for (natural, pairs.starts[0..n], pairs.starts[1..]) |*own, from, to| own.* = own.* or to > from;
        // Nor may the matching have led out of them.
        for (natural, given.row_of_column) |own, row| sound = sound and (!own or natural[row]);
        if (sound) return pairs;
        pairs.deinit(gpa);
        return null;
    }

    /// Frees the lists with the `gpa` that made them.
    pub fn deinit(pairs: *Pairs, gpa: Allocator) void {
        gpa.free(pairs.natural);
        gpa.free(pairs.starts);
        gpa.free(pairs.currents);
        pairs.* = undefined;
    }

    /// Puts the pairs into `order`, the columns not led in the order made on
    /// their own diagonals, and their pivot rows into `row_of_column`.
    /// Scratch from `gpa`. Asserts that `order` holds every natural column.
    pub fn arrange(pairs: *const Pairs, gpa: Allocator, given: Given, order: []u32, row_of_column: []u32) Allocator.Error!void {
        const n = row_of_column.len;
        const words = try gpa.alloc(u32, 8 * n + order.len);
        defer gpa.free(words);
        const shared = pairs.share(order, words[0 .. 5 * n]);
        assert(shared); // `init` found that they can be
        const source_of = words[0..n];
        const node_of = words[n .. 2 * n];
        for (pairs.natural, row_of_column, source_of, node_of, 0..) |own, *row, source, node, column| {
            if (own) row.* = if (source != none) source else if (node != none) node else @intCast(column);
        }

        // A column after the pairs of every source it, or the current paired with it, reads: down to those that read none that waits.
        const seen = words[5 * n .. 6 * n];
        const next = words[6 * n .. 7 * n];
        const stack = words[7 * n .. 8 * n];
        const out = words[8 * n ..];
        @memset(seen, 0);
        @memcpy(next, given.column_starts[0..n]);
        var put: usize = 0;
        for (order) |from| {
            if (seen[from] == 1 or node_of[from] != none) continue;
            seen[from] = 1;
            stack[0] = from;
            var depth: usize = 1;
            while (depth > 0) {
                const top = stack[depth - 1];
                const before = search: for ([_]u32{ top, source_of[top] }) |column| {
                    if (column == none) continue;
                    while (next[column] < given.column_starts[column + 1]) {
                        const node = node_of[given.rows[next[column]]];
                        next[column] += 1;
                        if (node != none and seen[node] == 0) break :search node;
                    }
                } else none;
                if (before != none) {
                    seen[before] = 1;
                    stack[depth] = before;
                    depth += 1;
                    continue;
                }
                depth -= 1;
                for ([_]u32{ source_of[top], top }) |column| if (column != none) {
                    out[put] = column;
                    put += 1;
                };
            }
        }
        assert(put == order.len);
        @memcpy(order, out);
    }

    /// Gives each source a node, the nodes asked in the sequence of `order`: the first `n` of `words` are then each node's
    /// source, the next `n` each source's node, `none` where there is none. False where a source is left without.
    fn share(pairs: *const Pairs, order: []const u32, words: []u32) bool {
        const n = pairs.natural.len;
        @memset(words, none);
        var rest = words;
        const source_of = take(&rest, n);
        const node_of = take(&rest, n);
        const visited = take(&rest, n);
        const reached_from = take(&rest, n);
        const queue = take(&rest, n);
        assert(rest.len == 0);
        var shared: usize = 0;
        for (order) |node| {
            if (pairs.starts[node + 1] == pairs.starts[node]) continue;
            shared += @intFromBool(augment(pairs.starts, pairs.currents, source_of, node_of, visited, reached_from, queue, node));
        }
        return shared == pairs.count;
    }
};

/// No vertex: a node without a source, or a column that is none.
const none: u32 = std.math.maxInt(u32);

// ---- tests ----

const testing = std.testing;
const core = @import("core");
const symbolic = @import("symbolic.zig");
const pivot = @import("pivot.zig");

/// A square matrix by its entries, those at one place summed.
const Entries = struct {
    gpa: Allocator,
    rows: std.ArrayList(core.UnknownId) = .empty,
    columns: std.ArrayList(core.UnknownId) = .empty,
    values: std.ArrayList(f64) = .empty,

    fn deinit(entries: *Entries) void {
        entries.rows.deinit(entries.gpa);
        entries.columns.deinit(entries.gpa);
        entries.values.deinit(entries.gpa);
    }

    fn add(entries: *Entries, row: usize, column: usize, value: f64) !void {
        try entries.rows.append(entries.gpa, .from(row));
        try entries.columns.append(entries.gpa, .from(column));
        try entries.values.append(entries.gpa, value);
    }

    /// A conductance between two nodes, or from `a` to ground where they are one.
    fn conductance(entries: *Entries, a: usize, b: usize, siemens: f64) !void {
        try entries.add(a, a, siemens);
        if (a == b) return;
        try entries.add(b, b, siemens);
        try entries.add(a, b, -siemens);
        try entries.add(b, a, -siemens);
    }

    /// The steps at which a pivoted factor on `ordering` leaves the planned row, and the pairs planned.
    fn left(entries: *Entries, n: u32, ordering: symbolic.Ordering) ![2]u64 {
        const gpa = entries.gpa;
        var assembled = try core.pattern.build(gpa, n, entries.rows.items, entries.columns.items);
        defer assembled.deinit(gpa);
        const plane = try gpa.alloc(f64, assembled.pattern.slotCount());
        defer gpa.free(plane);
        const map = assembled.slot_map;
        for (plane, map.segment_starts[0..plane.len], map.segment_starts[1..]) |*value, from, to| {
            value.* = 0;
            for (map.cell_of, 0..) |cell, k| {
                if (cell.index() >= from and cell.index() < to) value.* += entries.values.items[k];
            }
        }
        var planned: symbolic.Symbolic = try .init(gpa, assembled.pattern, ordering);
        defer planned.deinit(gpa);
        var fresh = try pivot.factor(gpa, &planned, @as([]const f64, plane), 0, 1, .of(.{}), null);
        defer fresh.deinit(gpa);
        return .{ fresh.deviations.len, planned.counts.pairs };
    }
};

test "a circuit with ammeters keeps every planned pivot, and costs little more than without them" {
    // Oracle: the threshold rule of the pivoted factor, which says at which step it left the plan; and the plan of the same
    // circuit with each source's two nodes made one, which is what an ammeter means. A grid of conductances from 1 uS
    // to 1 mS with ammeters on branches of its nodes, alone, several on a node and in a row, one to ground, and a
    // controlled source that reads one of its nodes.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x0a);
    const random = prng.random();
    const side = 12;
    const nodes = side * side;
    for (0..6) |_| {
        var with: Entries = .{ .gpa = gpa };
        defer with.deinit();
        var without: Entries = .{ .gpa = gpa };
        defer without.deinit();
        const siemens = struct {
            fn of(from: std.Random) f64 {
                return 1e-6 * std.math.pow(f64, 1000, from.float(f64));
            }
        }.of;
        for (0..nodes) |node| for ([_]usize{ 0, 1, side }) |step| {
            if (step == 1 and node % side == side - 1 or node + step >= nodes) continue;
            const g = siemens(random);
            try with.conductance(node, node + step, g);
            try without.conductance(node, node + step, g);
        };
        // Node, then current, two unknowns an ammeter: hung on a node of the grid or on the ammeter before it.
        const ammeters = 60;
        var merged: [ammeters]usize = undefined;
        for (0..ammeters) |k| {
            const node = nodes + 2 * k;
            const on = if (k > 0 and random.boolean()) node - 2 else random.uintLessThan(usize, nodes);
            const far = random.uintLessThan(usize, nodes);
            const g = siemens(random);
            try with.conductance(node, far, g);
            merged[k] = if (on < nodes) on else merged[k - 1];
            try without.conductance(merged[k], far, g);
            for ([2]usize{ node, on }, [2]f64{ 1, -1 }) |end, sign| {
                try with.add(end, node + 1, sign);
                try with.add(node + 1, end, sign);
            }
        }
        const n: u32 = nodes + 2 * ammeters + 3;
        // To ground, a current alone; and an output driven by a voltage of the grid.
        try with.add(n - 3, 7, 1);
        try with.add(7, n - 3, 1);
        try with.conductance(n - 2, 5, 1e-4);
        for ([2]usize{ n - 2, 11 }, [2]f64{ 1, -1 }) |end, sign| {
            try with.add(end, n - 1, sign);
            try with.add(n - 1, end, sign);
        }
        try with.add(n - 1, 40, -2);
        for ([_]symbolic.Ordering{ .minimum_degree, .nested_dissection, .independent_sets }) |ordering| {
            const steps, const pairs = try with.left(n, ordering);
            const least = (try without.left(nodes, ordering))[1];
            try testing.expectEqual(@as(u64, 0), steps);
            // Sixty ammeters on 144 nodes add 0 to 58% here.
            try testing.expect(pairs < 2 * least);
        }
    }
}

test "forty sources on a hub keep the plan whichever number it has, and more sources than nodes are left to the matching" {
    // Oracle: the threshold rule, as above. Then a controlled source whose output is a node that a source to ground holds already: two
    // currents, each read elsewhere, and one node: solvable by the column the controlled one reads. What is asked there is a sequence, which
    // `Symbolic.init` holds to be one pivot a row and a column.
    const gpa = testing.allocator;
    const sources = 40;
    for ([_]usize{ 0, sources }) |hub| {
        var entries: Entries = .{ .gpa = gpa };
        defer entries.deinit();
        for (0..sources + 1) |node| try entries.conductance(node, node, if (node == hub) 1e-3 else 1e-6);
        for (0..sources) |k| for ([2]usize{ k + @intFromBool(hub == 0), hub }, [2]f64{ 1, -1 }) |end, sign| {
            try entries.add(end, sources + 1 + k, sign);
            try entries.add(sources + 1 + k, end, sign);
        };
        try testing.expectEqual(@as(u64, 0), (try entries.left(2 * sources + 1, .minimum_degree))[0]);
        const held = 2 * sources + 1;
        for ([_]usize{ held, held + 1, held + 2 }) |node| try entries.conductance(node, node, 1e-3);
        try entries.conductance(held, held + 1, 1e-3);
        try entries.conductance(held + 1, held + 2, 1e-3);
        for ([_]usize{ held + 3, held + 4 }) |current| {
            try entries.add(held, current, 1);
            try entries.add(current, held, 1);
        }
        try entries.add(held + 4, held + 1, -2);
        try entries.add(held + 1, held + 3, 0.5);
        try entries.add(held + 2, held + 4, 0.5);
        var crowded = try core.pattern.build(gpa, held + 5, entries.rows.items, entries.columns.items);
        defer crowded.deinit(gpa);
        var planned: symbolic.Symbolic = try .init(gpa, crowded.pattern, .minimum_degree);
        planned.deinit(gpa);
    }
}
