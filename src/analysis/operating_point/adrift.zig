//! The nodes of a circuit that no DC current holds: a circuit in; their
//! unknowns, ascending, out. A level is held where a current can come to the
//! node from ground, and where some current feels it against ground: two graphs,
//! and a node that is off ground in either is adrift. The ends of every resistor
//! and source are together in both. Of a device two unknowns are, unless a
//! set of its nodes that has one of them alone comes to nothing at two probe
//! points: its currents add up to none, whatever the volts (a gate, or one with its inner
//! nodes behind its own resistance), or moving it as a whole moves
//! no current (the ends of a current source, or a pair it reads against each other).
//! The currents of an island sum to one value whatever its
//! level, so an operating point's equations lack one: only its charge says
//! where it stands (docs/DECISIONS.md C13, C18).
//! Asked for once a climb has failed, and again at the point it ended on if nothing else helped; it evaluates every device.
//! Cites: Nagel 1975 section 2.3.1 (a node needs a DC path to ground).
//!
//! Contents:
//! - `pub const Trait = enum`: what a device is asked for.
//! - `pub fn of(gpa: Allocator, circuit: *const Circuit, pool: *exec.Pool, site: assembly.Site, at: ?[]const f64) Allocator.Error![]core.UnknownId`
//! - `pub const no_island`: an unknown that belongs to none.
//! - `pub fn islandsOf(gpa: Allocator, circuit: *const Circuit, voltage: []const bool, pool: *exec.Pool, site: assembly.Site, at: ?[]const f64) Allocator.Error![]u32`
//! - `pub fn areFelt(gpa: Allocator, circuit: *const Circuit, islands: []const u32, pool: *exec.Pool, site: assembly.Site, at: ?[]const f64) Allocator.Error!bool`
//! - `pub fn knownOf(gpa: Allocator, circuit: *const Circuit) Allocator.Error![]bool`: the nodes that ideal sources alone hold.
//! - `pub fn told(gpa: Allocator, circuit: *const Circuit, pool: *exec.Pool, site: assembly.Site, records: []const Record, asked: bool) Allocator.Error![]const core.UnknownId`
//! - `pub fn atDevice(gpa: Allocator, circuit: *const Circuit, nodes: []const core.UnknownId, trait: Trait) Allocator.Error!?core.UnknownId`
//! - `pub fn byOrder(gpa: Allocator, circuit: *const Circuit, nodes: []const core.UnknownId) Allocator.Error!?core.UnknownId`
//! - `pub fn rootOf(parent: []u32, one: u32) u32`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const assembly = @import("assembly");
const Circuit = core.circuit.Circuit;
const Record = @import("nonlinear").continuation.Record;

/// What a device is asked for by the nodes at its terminals: whether it is evaluated anew in every iteration, remembers something from point to
/// point, or sums a charge along its path by its card (`device.chargeOfPath`), so that a node's level can depend on how the sources came on.
pub const Trait = enum { curve, memory, path };

/// An unknown that belongs to no island.
pub const no_island = std.math.maxInt(u32);

/// Which way a device's partials are summed: its currents, or the volts they feel.
const Side = enum { rows, columns };

/// The points a device is asked at, one a lane.
const probe_count = 2;

/// A sum this small beside the largest of its row or column is its rounding. The gmin of a junction beside a siemens is ten times more.
const nothing = 1e-13;

/// Of a device with more nodes only single ones are asked.
// ponytail: every set of 16 nodes, ground among them, is 32,768 sums a device; cut a larger one by its own branches if a model ever hides a gate in it.
const nodes_searched = 16;

/// The partials of one device by the circuit's nodes it stands on: those tied together are one.
const Slopes = struct {
    /// Ground first, wherever the device has it, then its nodes as they are met.
    nodes: []u32,
    count: u32 = 1,
    /// By row, column and probe, `nodes.len` of each of the first two.
    values: []f64,

    /// Room for a device of `unknowns`. The caller owns it.
    fn init(gpa: Allocator, unknowns: u32, ground: u32) Allocator.Error!Slopes {
        const nodes = try gpa.alloc(u32, unknowns + 1);
        errdefer gpa.free(nodes);
        nodes[0] = ground;
        assert(nodes.len < 64); // a set is a word's bits
        return .{ .nodes = nodes, .values = try gpa.alloc(f64, probe_count * nodes.len * nodes.len) };
    }

    fn deinit(slopes: *Slopes, gpa: Allocator) void {
        gpa.free(slopes.nodes);
        gpa.free(slopes.values);
    }

    /// The place of entry `entry` among the device's nodes, a new one where it is new.
    fn nodeOf(slopes: *Slopes, entry: u32) usize {
        return std.mem.findScalar(u32, slopes.nodes[0..slopes.count], entry) orelse {
            slopes.nodes[slopes.count] = entry;
            slopes.count += 1;
            return slopes.count - 1;
        };
    }

    /// Joins in `parent` every two of its nodes, but where one is in a set that sums to nothing on `side` and the other is not. Where the smallest
    /// of such sets share a node, which of them moves with it hangs on the rest of the circuit: `choices` then keeps them.
    fn link(slopes: *const Slopes, gpa: Allocator, side: Side, parent: []u32, choices: *Choices) Allocator.Error!void {
        const nodes = slopes.nodes[0..slopes.count];
        // One number a node in place of its whole row or column: each entry over the largest beside it, by a weight of its own.
        var weights: [64]f64 = @splat(0);
        for (0..probe_count) |probe| for (0..nodes.len) |other| {
            var largest: f64 = 0;
            for (0..nodes.len) |node| largest = @max(largest, @abs(slopes.at(side, node, other, probe)));
            if (largest == 0) continue;
            const share = (1 + fractionOf(probe_count * other + probe)) / largest;
            for (weights[0..nodes.len], 0..) |*weight, node| weight.* += share * slopes.at(side, node, other, probe);
        };
        // Every set without ground: the rest of a device's nodes, ground with it, sums to nothing where it does.
        var together: [64]u64 = @splat(std.math.maxInt(u64));
        const first_set = choices.sets.items.len;
        var shared: u64 = 0;
        var seen: u64 = 0;
        var set: u64 = 2;
        while (set >> @intCast(nodes.len - 1) <= 1) : (set += if (nodes.len <= nodes_searched) 2 else set) {
            var sum: f64 = 0;
            var rest = set;
            while (rest != 0) : (rest &= rest - 1) sum += weights[@ctz(rest)];
            // No number is no nothing.
            if (!(@abs(sum) <= nothing)) continue;
            for (together[0..nodes.len], 0..) |*mask, node| mask.* &= if (set >> @intCast(node) & 1 != 0) set else ~set;
            // The rest of a set without a smaller one sums to nothing as well, and the smaller come first.
            for (choices.sets.items[first_set..]) |smaller| {
                if (smaller & ~set == 0) break;
            } else {
                shared |= seen & set;
                seen |= set;
                try choices.sets.append(gpa, set);
            }
        }
        for (nodes, together[0..nodes.len], 0..) |one, mask, at_one| for (nodes[0..at_one], 0..) |other, at_other| {
            if (mask >> @intCast(at_other) & 1 != 0) join(parent, one, other);
        };
        if (shared == 0) return choices.sets.shrinkRetainingCapacity(first_set);
        try choices.rows.append(gpa, .{ .side = side, .first_node = @intCast(choices.nodes.items.len), .first_set = @intCast(first_set) });
        try choices.nodes.appendSlice(gpa, nodes);
    }

    fn at(slopes: *const Slopes, side: Side, node: usize, other: usize, probe: usize) f64 {
        const row, const column = if (side == .rows) .{ node, other } else .{ other, node };
        return slopes.values[probe_count * (row * slopes.nodes.len + column) + probe];
    }
};

/// The devices whose smallest sets share a node, as a source of gain one has them: v(x) = v(a) + v(b) lets x move with a and with b.
const Choices = struct {
    /// `first_node` and `first_set` say where in the two lists its own begin; they end where the next one's do.
    const Row = struct { side: Side, first_node: u32, first_set: u32 };

    rows: std.ArrayList(Row) = .empty,
    nodes: std.ArrayList(u32) = .empty,
    /// Bit `k` is node `k` of the row.
    sets: std.ArrayList(u64) = .empty,

    fn deinit(choices: *Choices, gpa: Allocator) void {
        choices.rows.deinit(gpa);
        choices.nodes.deinit(gpa);
        choices.sets.deinit(gpa);
    }

    /// Joins to ground, from what is held outwards until nothing changes, each node of a row all of whose sets have a held one in them; then those of a row
    /// that no set without one parts, for they move together: an ammeter's two ends, where a copy of its current of gain one goes to a node that is held.
    fn settle(choices: *const Choices, graphs: *const [2][]u32, ground: u32) void {
        const count = choices.rows.items.len;
        var changed = true;
        // Each turn holds one more node. Forwards and backwards by turns: a chain is then done in two, whichever way it is written.
        var backwards = false;
        while (changed) : (backwards = !backwards) {
            changed = false;
            for (0..count) |turn| {
                const open = choices.openOf(graphs, ground, if (backwards) count - 1 - turn else turn);
                var may_move: u64 = 0;
                for (open.sets) |set| if (set & ~open.free == 0) {
                    may_move |= set;
                };
                var held = open.free & ~may_move;
                while (held != 0) : (held &= held - 1) {
                    join(open.parent, open.nodes[@ctz(held)], ground);
                    changed = true;
                }
            }
        }
        for (0..count) |at| {
            const open = choices.openOf(graphs, ground, at);
            for (open.nodes, 0..) |node, bit| {
                var together = if (open.free >> @intCast(bit) & 1 != 0) open.free else 0;
                for (open.sets) |set| if (set & ~open.free == 0) {
                    together &= if (set >> @intCast(bit) & 1 != 0) set else ~set;
                };
                while (together != 0) : (together &= together - 1) join(open.parent, node, open.nodes[@ctz(together)]);
            }
        }
    }

    /// Row `at`: its graph, its nodes and sets, and which of its nodes are off ground so far.
    fn openOf(choices: *const Choices, graphs: *const [2][]u32, ground: u32, at: usize) struct { parent: []u32, nodes: []const u32, sets: []const u64, free: u64 } {
        const rows = choices.rows.items;
        const row = rows[at];
        const last = at + 1 == rows.len;
        const parent = graphs[@backingInt(row.side)];
        const nodes = choices.nodes.items[row.first_node..if (last) choices.nodes.items.len else rows[at + 1].first_node];
        var free: u64 = 0;
        for (nodes, 0..) |node, bit| free |= @as(u64, @intFromBool(rootOf(parent, node) != rootOf(parent, ground))) << @intCast(bit);
        return .{ .parent = parent, .nodes = nodes, .sets = choices.sets.items[row.first_set..if (last) choices.sets.items.len else rows[at + 1].first_set], .free = free };
    }
};

/// The unknowns of `circuit`'s nodes that no DC current holds: whatever the
/// volts, or with a point `at` (its unknowns, then ground) there, where a
/// conductance may be nothing that is some elsewhere. The caller owns them. Errors: `OutOfMemory`.
pub fn of(gpa: Allocator, circuit: *const Circuit, pool: *exec.Pool, site: assembly.Site, at: ?[]const f64) Allocator.Error![]core.UnknownId {
    const n = circuit.unknown_count;
    const parents = try graphsOf(gpa, circuit, pool, site, at);
    defer gpa.free(parents);
    var nodes: std.ArrayList(core.UnknownId) = .empty;
    errdefer nodes.deinit(gpa);
    for (0..circuit.nodeCount()) |node| for ([_][]u32{ parents[0 .. n + 1], parents[n + 1 ..] }) |parent| if (rootOf(parent, @intCast(node)) != rootOf(parent, n)) {
        try nodes.append(gpa, .from(@intCast(node)));
        break;
    };
    return nodes.toOwnedSlice(gpa);
}

/// Per unknown of `circuit` the island it belongs to, named by its first unknown, or `no_island`: the nodes no current reaches from ground, together where
/// one passes between them, and of the others those that nobody feels, together where they are felt against each other. A current (`voltage` false) belongs
/// to none. With a point `at` as `of` reads it. The caller owns it. Errors: `OutOfMemory`.
pub fn islandsOf(gpa: Allocator, circuit: *const Circuit, voltage: []const bool, pool: *exec.Pool, site: assembly.Site, at: ?[]const f64) Allocator.Error![]u32 {
    const n = circuit.unknown_count;
    const parents = try graphsOf(gpa, circuit, pool, site, at);
    defer gpa.free(parents);
    const islands = try gpa.alloc(u32, n);
    errdefer gpa.free(islands);
    // Per graph and root the first unknown that was met there.
    const first = try gpa.alloc(u32, 2 * (n + 1));
    defer gpa.free(first);
    @memset(first, no_island);
    for (islands, voltage, 0..) |*island, is_voltage, unknown| {
        island.* = no_island;
        if (is_voltage) for ([_]usize{ 0, n + 1 }) |graph| {
            const parent = parents[graph..][0 .. n + 1];
            const own = rootOf(parent, @intCast(unknown));
            if (own == rootOf(parent, n)) continue;
            if (first[graph + own] == no_island) first[graph + own] = @intCast(unknown);
            island.* = first[graph + own];
            break;
        };
    }
    return islands;
}

/// Whether something outside of `islands` (`islandsOf` at the same point) feels the level of one of them, as a transistor does its gate's: else the rest of the
/// circuit stands where it would stand without them. Errors: `OutOfMemory`.
pub fn areFelt(gpa: Allocator, circuit: *const Circuit, islands: []const u32, pool: *exec.Pool, site: assembly.Site, at: ?[]const f64) Allocator.Error!bool {
    const n = circuit.unknown_count;
    const parents = try graphsOf(gpa, circuit, pool, site, at);
    defer gpa.free(parents);
    const parent = parents[n + 1 ..];
    return for (islands, 0..) |island, unknown| {
        if (island != no_island and rootOf(parent, @intCast(unknown)) == rootOf(parent, n)) break true;
    } else false;
}

/// Per unknown of `circuit`, then ground, whether ideal sources alone hold it against ground: its volts are known whatever the rest does. What a linear device makes of
/// them is then a known current and no path: a current source is such a pair. The caller owns it. Errors: `OutOfMemory`.
pub fn knownOf(gpa: Allocator, circuit: *const Circuit) Allocator.Error![]bool {
    const n = circuit.unknown_count;
    const parent = try gpa.alloc(u32, n + 1);
    defer gpa.free(parent);
    for (parent, 0..) |*of_one, index| of_one.* = @intCast(index);
    const sources = circuit.voltage_sources;
    for (sources.plus, sources.minus) |a, b| join(parent, if (a == .none) n else a.index(), if (b == .none) n else b.index());
    const known = try gpa.alloc(bool, n + 1);
    for (known, 0..) |*is, unknown| is.* = rootOf(parent, @intCast(unknown)) == rootOf(parent, n);
    return known;
}

/// The nodes the user of `records` is told of: those `of` finds whatever the
/// volts where one of them needed it, or it is `asked`; else the first that
/// strayed at its point. The caller owns them. Errors: `OutOfMemory`.
pub fn told(gpa: Allocator, circuit: *const Circuit, pool: *exec.Pool, site: assembly.Site, records: []const Record, asked: bool) Allocator.Error![]const core.UnknownId {
    if (asked or for (records) |record| (if (record.adrift) break true) else false) return of(gpa, circuit, pool, site, null);
    const stray = for (records) |record| (if (record.stray) |node| break node) else return &.{};
    return gpa.dupe(core.UnknownId, &.{.from(stray)});
}

/// One of `nodes`, ascending, that is a terminal of a device with `trait`, or null. No device is evaluated: what a transistor does at a few volts drawn for it
/// does not say what it does at others, where it is shut or a junction of its own drowns its gate (DECISIONS C14). Errors: `OutOfMemory`.
pub fn atDevice(gpa: Allocator, circuit: *const Circuit, nodes: []const core.UnknownId, trait: Trait) Allocator.Error!?core.UnknownId {
    if (nodes.len == 0) return null; // a card is not looked into for nobody
    for (circuit.batches) |batch| {
        if (!switch (trait) {
            .curve => batch.plane == .iteration,
            .memory => device.layoutOf(device.kindOf(batch)).state_count > 0,
            .path => try device.chargeOfPath(gpa, batch),
        }) continue;
        for (batch.terminals) |terminal| {
            const place = std.sort.binarySearch(core.UnknownId, nodes, Circuit.unknownOf(terminal), struct {
                fn order(wanted: core.UnknownId, candidate: core.UnknownId) std.math.Order {
                    return if (wanted == .none) .gt else std.math.order(wanted.index(), candidate.index());
                }
            }.order);
            if (place) |at| return nodes[at];
        }
    }
    return null;
}

/// One of `nodes` whose level can hang on the order in which the sources come on, or null: at a device that sums its charge along the way, where two sources or
/// more give volts. Errors: `OutOfMemory`.
pub fn byOrder(gpa: Allocator, circuit: *const Circuit, nodes: []const core.UnknownId) Allocator.Error!?core.UnknownId {
    var sources_on: usize = 0;
    for (circuit.voltage_sources.volts) |volts| sources_on += @intFromBool(volts != 0);
    return if (sources_on > 1) atDevice(gpa, circuit, nodes, .path) else null;
}

/// The root of `one`'s set, every second link on the way shortened.
pub fn rootOf(parent: []u32, one: u32) u32 {
    var at = one;
    while (parent[at] != at) {
        parent[at] = parent[parent[at]];
        at = parent[at];
    }
    assert(at < parent.len);
    return at;
}

// ---- private ----

/// The two graphs of `circuit`, one behind the other, over its unknowns and then ground: who passes current to whom, then who is felt against whom.
/// An entry names another of its set, or itself at the set's root. The caller owns them.
fn graphsOf(gpa: Allocator, circuit: *const Circuit, pool: *exec.Pool, site: assembly.Site, at: ?[]const f64) Allocator.Error![]u32 {
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    const n = circuit.unknown_count;
    const parents = try gpa.alloc(u32, 2 * (n + 1));
    errdefer gpa.free(parents);
    const graphs = [2][]u32{ parents[0 .. n + 1], parents[n + 1 ..] };
    for (graphs) |parent| {
        for (parent, 0..) |*of_one, index| of_one.* = @intCast(index);
        for ([_][2][]const core.circuit.NodeId{ .{ circuit.resistors.a, circuit.resistors.b }, .{ circuit.voltage_sources.plus, circuit.voltage_sources.minus } }) |ends| {
            for (ends[0], ends[1]) |a, b| join(parent, if (a == .none) n else a.index(), if (b == .none) n else b.index());
        }
    }
    var stage: assembly.Stage = try .init(gpa, circuit, layout, probe_count, .none);
    defer stage.deinit(gpa);
    const points = try gpa.alloc(f64, probe_count * @as(usize, layout.entry_count));
    defer gpa.free(points);
    var span: f64 = 1;
    for (circuit.voltage_sources.volts) |volts| span = @max(span, @abs(volts));
    for (points, 0..) |*volts, place| {
        const spread = fractionOf(place / probe_count);
        volts.* = if (at) |point| point[place / probe_count] else if (place / probe_count == n) 0 else span * if (place % probe_count == 0) spread else 1 - spread;
    }
    assembly.seedLimits(circuit, layout, &stage, points, pool);
    for ([_]core.circuit.ValuePlane{ .step_size, .iteration }) |plane| assembly.linearize(plane, circuit, layout, &stage, points, pool, .w1, site);

    const known = try knownOf(gpa, circuit);
    defer gpa.free(known);
    var choices: Choices = .{};
    defer choices.deinit(gpa);
    for (circuit.parts) |part| {
        const index = part.batch;
        const batch, const offsets, const staged = .{ circuit.batches[index], layout.offsets[index], layout.staged[index] };
        const record = device.layoutOf(device.kindOf(batch));
        var slopes: Slopes = try .init(gpa, record.unknown_count, n);
        defer slopes.deinit(gpa);
        for (part.first..part.first + part.count) |instance| {
            slopes.count = 1;
            @memset(slopes.values, 0);
            for (staged.outputs, 0..) |output, number| {
                if (output.plane != .g) continue;
                const cells = stage.cells[probe_count * @as(usize, layout.cell(.from(index), @intCast(number), @intCast(instance))) ..][0..probe_count];
                var buffer: [assembly.places_max]assembly.Place = undefined;
                for (assembly.placesOf(record, output, &buffer)) |place| {
                    const entries = layout.entries[offsets.first_unknown + instance ..];
                    const by = entries[@as(usize, place.column.?) * offsets.instance_count];
                    if (batch.plane == .step_size and known[by]) continue;
                    const row = slopes.nodeOf(entries[@as(usize, place.row) * offsets.instance_count]);
                    const column = slopes.nodeOf(by);
                    for (cells, slopes.values[probe_count * (row * slopes.nodes.len + column) ..][0..probe_count]) |cell, *slope| slope.* += if (place.minus) -cell else cell;
                }
            }
            for (graphs, [_]Side{ .rows, .columns }) |parent, side| try slopes.link(gpa, side, parent, &choices);
        }
    }
    choices.settle(&graphs, n);
    return parents;
}

/// A fraction in [0, 1) that spreads the unknowns of a probe point: splitmix64's finaliser of `index`.
fn fractionOf(index: usize) f64 {
    var bits: u64 = (@as(u64, index) + 1) *% 0x9e37_79b9_7f4a_7c15;
    bits = (bits ^ (bits >> 30)) *% 0xbf58_476d_1ce4_e5b9;
    bits = (bits ^ (bits >> 27)) *% 0x94d0_49bb_1331_11eb;
    return @as(f64, @floatFromInt((bits ^ (bits >> 31)) >> 11)) / (1 << 53);
}

fn join(parent: []u32, one: u32, other: u32) void {
    parent[rootOf(parent, one)] = rootOf(parent, other);
}
