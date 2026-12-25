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
//! factor. Sources that share nodes are a tree: every node but the one the order takes
//! last leaves with a source, where the order would take the first of them. A row that reads
//! other columns too, a controlled source's, goes before those. What is not such a source, a
//! node that only sources hold among them, keeps the pivots it was matched to.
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

    fn rowsOf(given: Given, column: usize) []const u32 {
        return given.rows[given.column_starts[column]..given.column_starts[column + 1]];
    }

    fn columnsOf(given: Given, row: usize) []const u32 {
        return given.columns_of_row[given.row_starts[row]..given.row_starts[row + 1]];
    }

    /// Whether node `node` is still an unknown: its column and its own row both wait for the order.
    fn waits(given: Given, node: u32) bool {
        return given.led[node] == 0 and given.led[given.column_of_row[node]] == 0;
    }
};

/// The sources of one pattern that are eliminated in pairs.
pub const Pairs = struct {
    sources: []Source,
    /// Per vertex, whether the ordering is to see its row as its own: a source's, or one of its nodes'.
    natural: []bool,

    /// Finds them; null where there are none, or where they close a loop,
    /// which no order solves. Caller owns the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, given: Given) Allocator.Error!?Pairs {
        const n = given.row_of_column.len;
        var sources: std.ArrayList(Source) = .empty;
        defer sources.deinit(gpa);
        for (0..n) |column| {
            if (given.led[column] == 1 or std.mem.findScalar(u32, given.rowsOf(column), @intCast(column)) != null) continue;
            if (sourceOf(given, @intCast(column))) |source| try sources.append(gpa, source);
        }
        if (sources.items.len == 0) return null;
        // A tree has no loop: each source joins two nodes not joined yet, or one to what is known, once.
        const root_of = try gpa.alloc(u32, n);
        defer gpa.free(root_of);
        for (root_of, 0..) |*root, vertex| root.* = @intCast(vertex);
        const natural = try gpa.alloc(bool, n);
        errdefer gpa.free(natural);
        @memset(natural, false);
        const known = try gpa.alloc(bool, n);
        defer gpa.free(known);
        @memset(known, false);
        const sound = for (sources.items) |source| {
            const a = find(root_of, source.ends[0]);
            const b = if (source.ends[1] == none) none else find(root_of, source.ends[1]);
            if (a == b or known[a] and (b == none or known[b])) break false;
            if (b == none) known[a] = true else {
                root_of[a] = b;
                known[b] = known[a] or known[b];
            }
            natural[source.current] = true;
            for (source.ends) |end| if (end != none) {
                natural[end] = true;
            };
        } else true;
        // The matching must not have led out of them.
        const closed = for (natural, given.row_of_column) |own, row| {
            if (own and !natural[row]) break false;
        } else true;
        if (!sound or !closed) {
            gpa.free(natural);
            return null;
        }
        return .{ .sources = try sources.toOwnedSlice(gpa), .natural = natural };
    }

    /// Frees both lists with the `gpa` that made them.
    pub fn deinit(pairs: *Pairs, gpa: Allocator) void {
        gpa.free(pairs.sources);
        gpa.free(pairs.natural);
        pairs.* = undefined;
    }

    /// Puts the pairs into `order`, the columns not led in the order made on
    /// their own diagonals, and their pivot rows into `row_of_column`.
    /// Scratch from `gpa`. Asserts that `order` holds every natural column.
    pub fn arrange(pairs: *const Pairs, gpa: Allocator, given: Given, order: []u32, row_of_column: []u32) Allocator.Error!void {
        const n = row_of_column.len;
        const count = pairs.sources.len;
        const words = try gpa.alloc(u32, 5 * n + 1 + 2 * order.len + 6 * count);
        defer gpa.free(words);
        var rest = words;
        const place = take(&rest, n);
        const starts = take(&rest, n + 1);
        const paired = take(&rest, n);
        const stack = take(&rest, n);
        // Per place in the order its first tree, and per tree the next at that place.
        const first_tree = take(&rest, order.len);
        const out = take(&rest, order.len);
        const next_tree = take(&rest, count);
        const at_node = take(&rest, 2 * count);
        const tree_starts = take(&rest, count);
        const chosen = take(&rest, count);
        const node_of = take(&rest, count);
        const seen = take(&rest, n);
        assert(rest.len == 0);
        @memset(place, none);
        for (order, 0..) |column, k| place[column] = @intCast(k);
        @memset(starts, 0);
        for (pairs.sources) |source| for (source.ends) |end| if (end != none) {
            starts[end + 1] += 1;
        };
        for (1..n + 1) |k| starts[k] += starts[k - 1];
        @memcpy(stack, starts[0..n]);
        for (pairs.sources, 0..) |source, k| for (source.ends) |end| if (end != none) {
            at_node[stack[end]] = @intCast(k);
            stack[end] += 1;
        };
        @memset(first_tree, none);
        @memset(paired, 0);
        @memset(seen, 0);

        var trees: u32 = 0;
        var made: u32 = 0;
        // From what is known already, then from the node the order takes last of each tree.
        for (0..count + order.len) |k| {
            const from = made;
            var earliest: u32 = none;
            var depth: usize = 1;
            if (k < count) {
                const source = pairs.sources[k];
                if (source.ends[1] != none) continue;
                chosen[made] = @intCast(k);
                node_of[made] = source.ends[0];
                made += 1;
                seen[source.current] = 1;
                stack[0] = source.ends[0];
            } else {
                stack[0] = order[order.len - 1 - (k - count)];
                if (!pairs.natural[stack[0]] or paired[stack[0]] == 1) continue;
                // It stays, on its own row.
                earliest = place[stack[0]];
                if (starts[stack[0] + 1] > starts[stack[0]]) row_of_column[stack[0]] = stack[0];
            }
            while (depth > 0) {
                depth -= 1;
                const node = stack[depth];
                for (at_node[starts[node]..starts[node + 1]]) |index| {
                    const source = pairs.sources[index];
                    if (seen[source.current] == 1) continue;
                    seen[source.current] = 1;
                    chosen[made] = index;
                    node_of[made] = source.ends[@intFromBool(source.ends[0] == node)];
                    stack[depth] = node_of[made];
                    made += 1;
                    depth += 1;
                }
            }
            if (made == from) continue;
            for (chosen[from..made], node_of[from..made]) |index, node| {
                const current = pairs.sources[index].current;
                row_of_column[current] = node;
                row_of_column[node] = current;
                paired[current] = 1;
                paired[node] = 1;
                // Every column that reads the source, its nodes among them, comes after it.
                for (given.columnsOf(current)) |column| earliest = @min(earliest, place[column]);
            }
            tree_starts[trees] = from;
            next_tree[trees] = first_tree[earliest];
            first_tree[earliest] = trees;
            trees += 1;
        }
        assert(made == count);

        var put: usize = 0;
        for (order, 0..) |column, k| {
            var tree = first_tree[k];
            while (tree != none) : (tree = next_tree[tree]) {
                const end = if (tree + 1 < trees) tree_starts[tree + 1] else made;
                // The furthest from the node that stays first.
                var pair = end;
                while (pair > tree_starts[tree]) {
                    pair -= 1;
                    out[put..][0..2].* = .{ pairs.sources[chosen[pair]].current, node_of[pair] };
                    put += 2;
                }
            }
            if (paired[column] == 1) continue;
            out[put] = column;
            put += 1;
        }
        assert(put == order.len);
        @memcpy(order, out);
    }
};

/// No vertex: ground, or a node whose potential is known by then.
const none: u32 = std.math.maxInt(u32);

/// The current of a source and the nodes it ties; the second is `none` where only one is still unknown.
const Source = struct { current: u32, ends: [2]u32 };

// ---- private ----

/// The source whose current `column` is: one or two nodes, still unknown and with a diagonal, hold
/// it in their rows and are held in its own. Null for anything else.
fn sourceOf(given: Given, column: u32) ?Source {
    var source: Source = .{ .current = column, .ends = @splat(none) };
    var count: usize = 0;
    for (given.rowsOf(column)) |row| {
        if (!given.waits(row) or std.mem.findScalar(u32, given.columnsOf(column), row) == null) continue;
        if (count == 2 or std.mem.findScalar(u32, given.rowsOf(row), row) == null) return null;
        source.ends[count] = row;
        count += 1;
    }
    return if (count == 0) null else source;
}

/// The root of `vertex`, its path halved on the way.
fn find(root_of: []u32, vertex: u32) u32 {
    var at = vertex;
    while (root_of[at] != at) {
        root_of[at] = root_of[root_of[at]];
        at = root_of[at];
    }
    return at;
}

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
