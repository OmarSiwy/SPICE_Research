//! The wires of a circuit that next to nothing holds: the slopes of its devices as the last iteration left them in; per unknown the wire it is on out.
//! Two nodes on a milli-ohm share a row of 1e3 S, whose last digit is 1e-13 S, so what holds both by less is lost in the matrix. Links join in
//! the order of their strength: resistors, and what a device passes both ways. One of less than `share` of the strongest link on either
//! side joins nothing, and what does not end with ground is such a wire. The tables are made once; a look costs a few numbers a device.
//! Cites: docs/DECISIONS.md C18 (the graphs of what holds a node at all), C19.
//!
//! Contents:
//! - `pub const none`: an unknown of no such wire.
//! - `pub const share`: how much weaker than another a link may be before it is lost beside that.
//! - `pub const Which = enum`: whether nodes alone count.
//! - `pub const Wires = struct`: the tables, and what the last look found.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, voltage: []const bool) Allocator.Error!Wires`
//!     - `pub fn deinit(wires: *Wires) void`
//!     - `pub fn entry(wires: *const Wires, index: usize, unknown: usize, instance: usize) u32`
//!     - `pub fn find(wires: *Wires, cells: []const f64, lane: usize, lanes: usize, which: Which) Allocator.Error!usize`
//! - `pub fn unknownOf(node: core.circuit.NodeId, ground: u32) u32`: a node's unknown, or `ground`.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const assembly = @import("assembly");
const Circuit = core.circuit.Circuit;

/// An unknown of no such wire.
pub const none = std.math.maxInt(u32);

/// A link of less than this share of the strongest on either side says nothing in a matrix that has both: seven digits are left of it.
pub const share = 1e-9;

/// Whether nodes alone count where no wire is: their rows hide nothing, but nothing may hold them.
pub const Which = enum { hidden, all };

/// The tables of one circuit, and the wires of the last look.
pub const Wires = struct {
    arena: std.heap.ArenaAllocator,
    circuit: *const Circuit,
    layout: assembly.Layout,
    voltage: []const bool,
    /// Whether resistors and ideal sources tie every node to ground, each by no less than `share` of the strongest: then there is nothing to look for.
    never: bool,
    /// Per batch its pairs, and the terms of all.
    pairs: []const []const Pair,
    ranks: usize,
    terms: []const Term,
    /// Per unknown and ground the wire it is on or `none`, and per wire one of its nodes.
    of: []u32,
    first: std.ArrayList(u32) = .empty,
    /// Per wire the first of those that pass current to each other, by links too weak to make them one: itself where there are none.
    groups: std.ArrayList(u32) = .empty,
    /// Those links.
    between: std.ArrayList(Link) = .empty,
    /// The sets with the ideal sources joined, before any look; the sets and the strongest link of each in one.
    sourced: []u32,
    parent: []u32,
    strongest: []f64,
    links: std.ArrayList(Link) = .empty,
    /// The devices' links that held every node at the last short look that found it so: the next one asks those alone.
    holding: std.ArrayList(Holding) = .empty,
    /// How many sets `sourced` has, and the strongest resistor.
    sets: u32,
    strongest_resistor: f64,
    /// More siemens than a device passes: at first a junction's at a hundred amperes.
    device_most: f64 = 1e4,

    /// Makes the tables; `voltage` says which unknowns are no currents. Everything lives in an arena on `gpa` until `deinit`. `layout`, open, and
    /// `circuit` outlive it.
    pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, voltage: []const bool) Allocator.Error!Wires {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena_state.deinit();
        const arena = arena_state.allocator();
        const n = circuit.unknown_count;
        const numbers = try arena.alloc(u32, 3 * (n + 1));
        const sourced = numbers[0 .. n + 1];
        const parent = numbers[n + 1 ..][0 .. n + 1];
        for (sourced, 0..) |*of_one, index| of_one.* = @intCast(index);
        var sets: u32 = n + 1;
        for (circuit.voltage_sources.plus, circuit.voltage_sources.minus) |a, b| sets -= @intFromBool(joined(sourced, unknownOf(a, n), unknownOf(b, n)));
        // A source's own current is no level.
        sets -= @intCast(circuit.voltage_sources.plus.len);
        var strongest_resistor: f64 = 0;
        for (circuit.resistors.siemens) |siemens| strongest_resistor = @max(strongest_resistor, @abs(siemens));
        const never = areTied(circuit, sourced, parent, share * strongest_resistor);
        var terms: std.ArrayList(Term) = .empty;
        const pairs = try arena.alloc([]const Pair, circuit.batches.len);
        var ranks: usize = 0;
        for (pairs, 0..) |*of_batch, index| {
            of_batch.* = if (never) &.{} else try pairsOf(arena, circuit, layout, index, &terms);
            ranks = @max(ranks, of_batch.len);
        }
        const strongest = try arena.alloc(f64, n + 1);
        var holding: std.ArrayList(Holding) = .empty;
        if (!never) try holding.ensureTotalCapacity(arena, n + 1);
        return .{ .arena = arena_state, .circuit = circuit, .layout = layout, .voltage = voltage, .never = never, .pairs = pairs, .ranks = ranks, .terms = terms.items, .of = numbers[2 * (n + 1) ..], .sourced = sourced, .parent = parent, .strongest = strongest, .sets = sets, .strongest_resistor = strongest_resistor, .holding = holding };
    }

    /// Frees the tables.
    pub fn deinit(wires: *Wires) void {
        wires.arena.deinit();
        wires.* = undefined;
    }

    /// The unknown behind local unknown `unknown` of an instance, the unknown count for ground.
    pub fn entry(wires: *const Wires, index: usize, unknown: usize, instance: usize) u32 {
        const offsets = wires.layout.offsets[index];
        return wires.layout.entries[offsets.first_unknown + unknown * offsets.instance_count + instance];
    }

    /// Finds the wires where lane `lane` of `lanes` staged `cells`, nodes alone among them as `which` says; returns how many, `of` and `first` naming them. Allocates only on the first look.
    pub fn find(wires: *Wires, cells: []const f64, lane: usize, lanes: usize, which: Which) Allocator.Error!usize {
        if (wires.never or which == .hidden and wires.areHeld(cells, lane, lanes)) return 0;
        const arena = wires.arena.allocator();
        const n: u32 = wires.circuit.unknown_count;
        @memcpy(wires.parent, wires.sourced);
        @memset(wires.strongest, 0);
        wires.links.clearRetainingCapacity();
        wires.between.clearRetainingCapacity();
        var strongest_device: f64 = 0;
        const resistors = wires.circuit.resistors;
        for (resistors.a, resistors.b, resistors.siemens) |a, b, siemens| {
            try wires.links.append(arena, .{ .a = unknownOf(a, n), .b = unknownOf(b, n), .siemens = @abs(siemens) });
        }
        for (wires.pairs, 0..) |pairs, index| for (0..wires.layout.offsets[index].instance_count) |instance| for (pairs) |pair| {
            const element = instance * lanes + lane;
            const siemens = wires.strength(pair, cells, element, lanes);
            const a = wires.entry(index, pair.a, instance);
            const b = wires.entry(index, pair.b, instance);
            if (!(siemens > 0) or a == b) continue;
            // A branch's own current ties the two sides of an ideal one, which has no conductance whose digits could hide another.
            if (a != n and !wires.voltage[a] or b != n and !wires.voltage[b]) {
                try wires.join(arena, .{ .a = a, .b = b, .siemens = std.math.inf(f64) });
                continue;
            }
            try wires.links.append(arena, .{ .a = a, .b = b, .siemens = siemens });
            strongest_device = @max(strongest_device, siemens);
        };
        wires.device_most = device_growth * strongest_device;
        // What passes beside the strongest of all passes in any order.
        var weak: usize = 0;
        for (wires.links.items) |link| {
            if (link.siemens >= share * @max(strongest_device, wires.strongest_resistor)) {
                try wires.join(arena, link);
            } else {
                wires.links.items[weak] = link;
                weak += 1;
            }
        }
        const rest = wires.links.items[0..weak];
        std.mem.sortUnstable(Link, rest, {}, struct {
            fn before(_: void, one: Link, other: Link) bool {
                return one.siemens > other.siemens;
            }
        }.before);
        for (rest) |link| try wires.join(arena, link);
        return wires.name(arena, which);
    }

    // ---- private ----

    /// Whether links that no other could hide tie every unknown to ground: most circuits, and told as soon as one set is left. The strongest link there
    /// may be is a resistor's or `device_most`.
    fn areHeld(wires: *Wires, cells: []const f64, lane: usize, lanes: usize) bool {
        const n: u32 = wires.circuit.unknown_count;
        const parent = wires.parent;
        @memcpy(parent, wires.sourced);
        var left = wires.sets;
        const least = share * @max(wires.device_most, wires.strongest_resistor);
        if (wires.holding.items.len > 0) {
            const still = for (wires.holding.items) |link| {
                const siemens = wires.strength(link.pair, cells, @as(usize, link.instance) * lanes + lane, lanes);
                if (!(siemens >= least and siemens <= wires.device_most)) break false;
            } else true;
            if (still) return true;
            wires.holding.clearRetainingCapacity();
        }
        const resistors = wires.circuit.resistors;
        for (resistors.a, resistors.b, resistors.siemens) |a, b, siemens| {
            if (@abs(siemens) >= least) left -= @intFromBool(joined(parent, unknownOf(a, n), unknownOf(b, n)));
        }
        // The first pair of every device, then the second: a node hangs on few of them, and what is joined is not asked.
        for (0..wires.ranks) |rank| for (wires.pairs, 0..) |pairs, index| {
            if (rank >= pairs.len) continue;
            const pair = pairs[rank];
            for (0..wires.layout.offsets[index].instance_count) |instance| {
                const a = rootOf(parent, wires.entry(index, pair.a, instance));
                const b = rootOf(parent, wires.entry(index, pair.b, instance));
                if (a == b) continue;
                const element = instance * lanes + lane;
                const siemens = wires.strength(pair, cells, element, lanes);
                if (!(siemens >= least)) continue;
                // Stronger than was thought: this look says nothing.
                if (siemens > wires.device_most) {
                    wires.holding.clearRetainingCapacity();
                    return false;
                }
                parent[a] = b;
                left -= 1;
                wires.holding.appendAssumeCapacity(.{ .pair = pair, .instance = @intCast(instance) });
                if (left == 1) return true;
            }
        };
        if (left == 1) return true;
        wires.holding.clearRetainingCapacity();
        return false;
    }

    /// Numbers the sets that do not end with ground. A node alone has no row that hides what holds it: where there is nothing else no level is hidden.
    /// Beside a wire it may hang on that.
    fn name(wires: *Wires, arena: Allocator, which: Which) Allocator.Error!usize {
        const n: usize = wires.circuit.unknown_count;
        const ground = rootOf(wires.parent, @intCast(n));
        wires.first.clearRetainingCapacity();
        if (which == .hidden) for (0..n) |unknown| {
            const root = rootOf(wires.parent, @intCast(unknown));
            if (root != ground and wires.strongest[root] != 0) break;
        } else return 0;
        @memset(wires.of, none);
        for (0..n) |unknown| {
            const root = rootOf(wires.parent, @intCast(unknown));
            if (root == ground or wires.of[root] != none or !wires.voltage[unknown]) continue;
            wires.of[root] = @intCast(wires.first.items.len);
            try wires.first.append(arena, @intCast(unknown));
        }
        // From the roots to the rest: a root's own name is written over by itself.
        for (0..n + 1) |unknown| wires.of[unknown] = wires.of[rootOf(wires.parent, @intCast(unknown))];
        try wires.groups.resize(arena, wires.first.items.len);
        const groups = wires.groups.items;
        for (groups, 0..) |*group, wire| group.* = @intCast(wire);
        for (wires.between.items) |link| {
            const a = wires.of[link.a];
            const b = wires.of[link.b];
            if (a != none and b != none) _ = joined(groups, a, b);
        }
        for (groups, 0..) |*group, wire| group.* = rootOf(groups, @intCast(wire));
        return groups.len;
    }

    /// How strongly `pair` links its two unknowns in element `element` of its batch: what passes both ways.
    fn strength(wires: *const Wires, pair: Pair, cells: []const f64, element: usize, lanes: usize) f64 {
        var sums: [2]f64 = undefined;
        for (&sums, [_]u32{ pair.first, pair.second }, [_]u32{ pair.second, pair.end }) |*sum, from, to| {
            sum.* = 0;
            for (wires.terms[from..to]) |term| {
                const cell = cells[@as(usize, term.cell) * lanes + element];
                sum.* += if (term.minus) -cell else cell;
            }
        }
        return @min(@abs(sums[0]), @abs(sums[1]));
    }

    /// Joins the two ends of `link` unless it is lost beside the strongest link of either; what ends with ground has no strength of its own.
    fn join(wires: *Wires, arena: Allocator, link: Link) Allocator.Error!void {
        const a = rootOf(wires.parent, link.a);
        const b = rootOf(wires.parent, link.b);
        if (a == b) return;
        const held = rootOf(wires.parent, wires.circuit.unknown_count);
        const most = @max(if (a == held) 0 else wires.strongest[a], if (b == held) 0 else wires.strongest[b]);
        if (link.siemens < share * most) {
            // Through it the digits that the stronger side lacks are lacking on the other too, whatever little holds that one.
            if (a == held or b == held) return;
            wires.strongest[a], wires.strongest[b] = .{ most, most };
            return wires.between.append(arena, link);
        }
        wires.parent[a] = b;
        wires.strongest[b] = @max(most, if (std.math.isInf(link.siemens)) 0 else link.siemens);
    }
};

/// A device's link: a pair of its batch, and the instance.
const Holding = struct { pair: Pair, instance: u32 };

/// How much stronger than at the last full look the devices of a circuit are thought to become: one that is stronger still is met by the next.
const device_growth = 100;

/// A pair of unknowns that pass current to each other, and how strongly.
const Link = struct { a: u32, b: u32, siemens: f64 };

/// One staged slope that enters an entry of a device's own matrix: its cell for the batch's first instance.
const Term = struct { cell: u32, minus: bool };

/// Two unknowns of a device with a slope either way: the terms of the one entry, then those of the other, up to where the next pair's begin.
const Pair = struct { a: u8, b: u8, first: u32, second: u32, end: u32 };

/// A node's unknown, which is its number, or `ground`.
pub fn unknownOf(node: core.circuit.NodeId, ground: u32) u32 {
    return if (node == .none) ground else node.index();
}

// ---- private ----

/// Whether resistors of no less than `least` tie every node to ground, on top of `sourced`. `parent` is scratch.
fn areTied(circuit: *const Circuit, sourced: []const u32, parent: []u32, least: f64) bool {
    const n = circuit.unknown_count;
    // Each joins two sets at most, so fewer than the nodes cannot.
    if (circuit.resistors.a.len + circuit.voltage_sources.plus.len < circuit.nodeCount()) return false;
    @memcpy(parent, sourced);
    for (circuit.resistors.a, circuit.resistors.b, circuit.resistors.siemens) |a, b, siemens| {
        if (@abs(siemens) >= least) _ = joined(parent, unknownOf(a, n), unknownOf(b, n));
    }
    return for (0..circuit.nodeCount()) |node| {
        if (rootOf(parent, @intCast(node)) != rootOf(parent, n)) break false;
    } else true;
}

/// The pairs of a device's unknowns, of batch `index`, whose slopes may link them, each entry of its matrix by the staged slopes that enter it, appended to `terms`.
fn pairsOf(arena: Allocator, circuit: *const Circuit, layout: assembly.Layout, index: usize, terms: *std.ArrayList(Term)) Allocator.Error![]const Pair {
    const record = device.layoutOf(device.kindOf(circuit.batches[index]));
    const outputs = layout.staged[index].outputs;
    const width: usize = record.unknown_count;
    // Counted, then filled: the terms of entry `k` lie at `ends[k - 1] .. ends[k]`.
    const ends = try arena.alloc(u32, width * width + 1);
    @memset(ends, 0);
    var buffer: [assembly.places_max]assembly.Place = undefined;
    for (outputs) |output| if (output.plane == .g) for (assembly.placesOf(record, output, &buffer)) |place| {
        ends[@as(usize, place.row) * width + place.column.? + 1] += 1;
    };
    for (ends[1..], ends[0 .. ends.len - 1]) |*end, before| end.* += before;
    const by_entry = try arena.alloc(Term, ends[ends.len - 1]);
    for (outputs, 0..) |output, number| if (output.plane == .g) for (assembly.placesOf(record, output, &buffer)) |place| {
        const entry = @as(usize, place.row) * width + place.column.?;
        by_entry[ends[entry]] = .{ .cell = layout.cell(.from(index), @intCast(number), 0), .minus = place.minus };
        ends[entry] += 1;
    };
    const termsOf = struct {
        fn of(all: []const Term, filled: []const u32, entry: usize) []const Term {
            return all[if (entry == 0) 0 else filled[entry - 1]..filled[entry]];
        }
    }.of;
    var pairs: std.ArrayList(Pair) = try .initCapacity(arena, width * (width - @min(width, 1)) / 2);
    try terms.ensureUnusedCapacity(arena, by_entry.len);
    for (0..width) |a| for (0..a) |b| {
        const one = termsOf(by_entry, ends, a * width + b);
        const other = termsOf(by_entry, ends, b * width + a);
        if (one.len == 0 or other.len == 0) continue;
        const first: u32 = @intCast(terms.items.len);
        terms.appendSliceAssumeCapacity(one);
        terms.appendSliceAssumeCapacity(other);
        pairs.appendAssumeCapacity(.{ .a = @intCast(a), .b = @intCast(b), .first = first, .second = first + @as(u32, @intCast(one.len)), .end = @intCast(terms.items.len) });
    };
    return pairs.items;
}

/// Joins the sets of `a` and `b`; returns whether they were two.
fn joined(parent: []u32, a: u32, b: u32) bool {
    const one = rootOf(parent, a);
    const other = rootOf(parent, b);
    parent[one] = other;
    return one != other;
}

/// The root of `one`'s set, every second link on the way shortened.
fn rootOf(parent: []u32, one: u32) u32 {
    var at = one;
    while (parent[at] != at) {
        parent[at] = parent[parent[at]];
        at = parent[at];
    }
    assert(at < parent.len);
    return at;
}
