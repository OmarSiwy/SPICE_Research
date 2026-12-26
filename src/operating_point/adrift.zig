//! The nodes of a circuit that no DC current holds: a circuit in; their
//! unknowns, ascending, out. The ends of every resistor and source belong
//! together, and of a device every unknown that carries a current and whose
//! voltage moves one: not a gate, which carries none, nor the ends of a
//! current source, which move none unless it reads the node it feeds. (Of a
//! device with several pairs of controls it is not asked which moves what: a
//! node fed by its own voltage against a floating one and by another's
//! against ground counts as held.) What is not together with ground is
//! adrift. The currents of such an island sum to one value whatever its
//! level, so an operating point's equations lack one: only its charge says
//! where it stands (docs/DECISIONS.md C13).
//! Asked for once a climb has failed; it reads every device.
//! Cites: Nagel 1975 section 2.3.1 (a node needs a DC path to ground).
//!
//! Contents:
//! - `pub fn of(gpa: Allocator, circuit: *const Circuit) Allocator.Error![]core.UnknownId`
//! - `pub fn bendsPath(circuit: *const Circuit, layout: assembly.Layout, nodes: []const core.UnknownId) bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const assembly = @import("assembly");
const Circuit = core.circuit.Circuit;

/// The unknowns of `circuit`'s nodes without a DC path to ground. The
/// caller owns them. Errors: `OutOfMemory`.
pub fn of(gpa: Allocator, circuit: *const Circuit) Allocator.Error![]core.UnknownId {
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    const n = circuit.unknown_count;
    // Per unknown, then ground, another of its set, or itself at the set's root.
    const parent = try gpa.alloc(u32, n + 1);
    defer gpa.free(parent);
    for (parent, 0..) |*of_one, index| of_one.* = @intCast(index);
    for ([_][2][]const core.circuit.NodeId{ .{ circuit.resistors.a, circuit.resistors.b }, .{ circuit.voltage_sources.plus, circuit.voltage_sources.minus } }) |ends| {
        for (ends[0], ends[1]) |a, b| join(parent, if (a == .none) n else a.index(), if (b == .none) n else b.index());
    }
    for (circuit.batches, layout.offsets) |batch, offsets| {
        var memory: [64]u64 = undefined;
        const rows = memory[0 .. batch.terminal_count + batch.internal_count];
        device.dcPatternOf(batch, rows);
        var columns: u64 = 0;
        for (rows) |row| columns |= row;
        for (0..offsets.instance_count) |instance| {
            var first: ?u32 = null;
            const entries = layout.entries[offsets.first_unknown + instance ..];
            for (0..rows.len) |unknown| {
                const at = entries[unknown * offsets.instance_count];
                // By any of the terminals on its node: a controlled source that reads the node it feeds is a conductance.
                var carries, var moves = .{ false, false };
                for (rows, 0..) |row, other| if (entries[other * offsets.instance_count] == at) {
                    carries = carries or row != 0;
                    moves = moves or columns >> @intCast(other) & 1 != 0;
                };
                if (!carries or !moves) continue;
                if (first) |other| join(parent, other, at) else first = at;
            }
        }
    }
    var nodes: std.ArrayList(core.UnknownId) = .empty;
    errdefer nodes.deinit(gpa);
    for (0..circuit.nodeCount()) |node| {
        if (rootOf(parent, @intCast(node)) != rootOf(parent, n)) try nodes.append(gpa, .from(@intCast(node)));
    }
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
