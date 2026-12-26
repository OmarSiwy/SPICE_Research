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
//! Asked for once a climb has failed; it evaluates every device.
//! Cites: Nagel 1975 section 2.3.1 (a node needs a DC path to ground).
//!
//! Contents:
//! - `pub fn of(gpa: Allocator, circuit: *const Circuit, pool: *exec.Pool, site: assembly.Site) Allocator.Error![]core.UnknownId`
//! - `pub fn bendsPath(circuit: *const Circuit, layout: assembly.Layout, nodes: []const core.UnknownId) bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const assembly = @import("assembly");
const Circuit = core.circuit.Circuit;

/// Which way a device's partials are summed: its currents, or the volts they feel.
const Side = enum { rows, columns };

/// The points a device is asked at, one a lane.
const probe_count = 2;

/// A sum this small beside the largest of its row or column is its rounding. The gmin of a junction beside a siemens is ten times more.
const nothing = 1e-13;

/// Of a device with more nodes only single ones are asked.
// ponytail: every set of 16 nodes is 65,536 sums a device; cut a larger one by its own branches if a model ever hides a gate in it.
const nodes_searched = 16;

/// The partials of one device by the circuit's nodes it stands on: those tied together are one.
const Slopes = struct {
    nodes: []u32,
    count: u32 = 0,
    /// By row, column and probe, `size` of each of the first two; the last is ground's, wherever the device has it.
    values: []f64,
    size: usize,

    /// Room for a device of `unknowns`. The caller owns it.
    fn init(gpa: Allocator, unknowns: u32) Allocator.Error!Slopes {
        const nodes = try gpa.alloc(u32, unknowns);
        errdefer gpa.free(nodes);
        const size = unknowns + 1;
        return .{ .nodes = nodes, .values = try gpa.alloc(f64, probe_count * size * size), .size = size };
    }

    fn deinit(slopes: *Slopes, gpa: Allocator) void {
        gpa.free(slopes.nodes);
        gpa.free(slopes.values);
    }

    /// The place of entry `entry` among the device's nodes, a new one where it is; `ground` has the last.
    fn nodeOf(slopes: *Slopes, entry: u32, ground: u32) usize {
        if (entry == ground) return slopes.size - 1;
        return std.mem.findScalar(u32, slopes.nodes[0..slopes.count], entry) orelse {
            slopes.nodes[slopes.count] = entry;
            slopes.count += 1;
            return slopes.count - 1;
        };
    }

    /// Joins in `parent` every two of its nodes, ground among them, but where one is in a set that sums to nothing on `side` and the other is not.
    fn link(slopes: *const Slopes, side: Side, parent: []u32, ground: u32) void {
        const count = slopes.count;
        const last = slopes.size - 1;
        assert(last < 64); // a set is a word's bits
        // One number a node in place of its whole row or column: each entry over the largest beside it, by a weight of its own.
        var weights: [64]f64 = @splat(0);
        for (0..probe_count) |probe| for (0..slopes.size) |other| {
            var largest: f64 = 0;
            for (0..slopes.size) |node| largest = @max(largest, @abs(slopes.at(side, node, other, probe)));
            if (largest == 0) continue;
            const share = (1 + fractionOf(probe_count * other + probe)) / largest;
            for (weights[0..count], 0..) |*weight, node| weight.* += share * slopes.at(side, node, other, probe);
        };
        var together: [64]u64 = @splat(std.math.maxInt(u64));
        const all = @as(u64, 1) << @intCast(count);
        var set: u64 = 1;
        while (set < all) : (set += if (count <= nodes_searched) 1 else set) {
            var sum: f64 = 0;
            var rest = set;
            while (rest != 0) : (rest &= rest - 1) sum += weights[@ctz(rest)];
            // No number is no nothing.
            if (@abs(sum) <= nothing) for (&together, 0..) |*mask, node| {
                mask.* &= if (set >> @intCast(node) & 1 != 0) set else ~set;
            };
        }
        for (0..count) |one| for (one + 1..slopes.size) |other| {
            if (other >= count and other != last or together[one] >> @intCast(other) & 1 == 0) continue;
            join(parent, slopes.nodes[one], if (other == last) ground else slopes.nodes[other]);
        };
    }

    fn at(slopes: *const Slopes, side: Side, node: usize, other: usize, probe: usize) f64 {
        const row, const column = if (side == .rows) .{ node, other } else .{ other, node };
        return slopes.values[probe_count * (row * slopes.size + column) + probe];
    }
};

/// The unknowns of `circuit`'s nodes that no DC current holds. The
/// caller owns them. Errors: `OutOfMemory`.
pub fn of(gpa: Allocator, circuit: *const Circuit, pool: *exec.Pool, site: assembly.Site) Allocator.Error![]core.UnknownId {
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    const n = circuit.unknown_count;
    // Who passes current to whom, then who is felt against whom: per unknown, and ground last, another of its set, or itself at the set's root.
    const parents = try gpa.alloc(u32, 2 * (n + 1));
    defer gpa.free(parents);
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
    for (points, 0..) |*volts, at| {
        const spread = fractionOf(at / probe_count);
        volts.* = if (at / probe_count == n) 0 else span * if (at % probe_count == 0) spread else 1 - spread;
    }
    assembly.seedLimits(circuit, layout, &stage, points, pool);
    for ([_]core.circuit.ValuePlane{ .step_size, .iteration }) |plane| assembly.linearize(plane, circuit, layout, &stage, points, pool, .w1, site);

    for (circuit.batches, layout.offsets, layout.staged, 0..) |batch, offsets, staged, index| {
        const record = device.layoutOf(device.kindOf(batch));
        var slopes: Slopes = try .init(gpa, record.unknown_count);
        defer slopes.deinit(gpa);
        for (0..offsets.instance_count) |instance| {
            slopes.count = 0;
            @memset(slopes.values, 0);
            for (staged.outputs, 0..) |output, number| {
                if (output.plane != .g) continue;
                const cells = stage.cells[probe_count * @as(usize, layout.cell(.from(index), @intCast(number), @intCast(instance))) ..][0..probe_count];
                var buffer: [assembly.places_max]assembly.Place = undefined;
                for (assembly.placesOf(record, output, &buffer)) |place| {
                    const entries = layout.entries[offsets.first_unknown + instance ..];
                    const row = slopes.nodeOf(entries[@as(usize, place.row) * offsets.instance_count], n);
                    const column = slopes.nodeOf(entries[@as(usize, place.column.?) * offsets.instance_count], n);
                    for (cells, slopes.values[probe_count * (row * slopes.size + column) ..][0..probe_count]) |cell, *slope| slope.* += if (place.minus) -cell else cell;
                }
            }
            for (graphs, [_]Side{ .rows, .columns }) |parent, side| slopes.link(side, parent, n);
        }
    }
    var nodes: std.ArrayList(core.UnknownId) = .empty;
    errdefer nodes.deinit(gpa);
    for (0..circuit.nodeCount()) |node| for (graphs) |parent| if (rootOf(parent, @intCast(node)) != rootOf(parent, n)) {
        try nodes.append(gpa, .from(@intCast(node)));
        break;
    };
    return nodes.toOwnedSlice(gpa);
}

/// Whether one of `nodes`, ascending, is a terminal of a device that sums a
/// charge along its path (DECISIONS M6): the node's level then depends on how the sources came on.
pub fn bendsPath(circuit: *const Circuit, layout: assembly.Layout, nodes: []const core.UnknownId) bool {
    for (circuit.batches, layout.offsets) |batch, offsets| {
        if (device.layoutOf(device.kindOf(batch)).state_count == 0) continue;
        for (layout.entries[offsets.first_unknown..][0 .. @as(usize, batch.terminal_count) * offsets.instance_count]) |entry| {
            if (std.sort.binarySearch(core.UnknownId, nodes, entry, struct {
                fn order(wanted: u32, candidate: core.UnknownId) std.math.Order {
                    return std.math.order(wanted, candidate.index());
                }
            }.order) != null) return true;
        }
    }
    return false;
}

// ---- private ----

/// A fraction in [0, 1) that spreads the unknowns of a probe point: splitmix64's finaliser of `index`.
fn fractionOf(index: usize) f64 {
    var bits: u64 = (@as(u64, index) + 1) *% 0x9e37_79b9_7f4a_7c15;
    bits = (bits ^ (bits >> 30)) *% 0xbf58_476d_1ce4_e5b9;
    bits = (bits ^ (bits >> 27)) *% 0x94d0_49bb_1331_11eb;
    return @as(f64, @floatFromInt((bits ^ (bits >> 31)) >> 11)) / (1 << 53);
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

fn join(parent: []u32, one: u32, other: u32) void {
    parent[rootOf(parent, one)] = rootOf(parent, other);
}
