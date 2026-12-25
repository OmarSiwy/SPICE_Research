//! What a deck says of where its circuit stands: the volts of its `.ic` and `.nodeset` cards, each node once. And what a
//! circuit at rest leaves open: a loop of coils and sources, in which nothing says what current flows; ngspice finds one of
//! the many by a transient.
//! Cites: ngspice 47 `spicelib/analysis/cktload.c`, by which an `.ic` holds what a `.nodeset` only hints at; docs/DECISIONS.md NL25.
//!
//! Contents:
//! - `pub const Nodeset`: a node and the volts a card gives it.
//! - `pub const Loop = struct`: a coil whose current nothing decides at rest.
//! - `pub fn last(arena: Allocator, given: []const Nodeset) Allocator.Error![]const Nodeset`
//! - `pub fn loopOf(arena: Allocator, built: *const Built) Allocator.Error!?Loop`
//! - `pub fn others(arena: Allocator, nodesets: []const Nodeset, taken: []const Nodeset) Allocator.Error![]const Nodeset`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const run = @import("run");
const hidden = @import("place.zig").hidden;
const Built = @import("place.zig").Built;
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;

/// A node and the volts a card gives it.
pub const Nodeset = @typeInfo(@FieldType(@typeInfo(@FieldType(run.Parameters, "op")).pointer.child, "nodesets")).pointer.child;

/// A coil by which a loop of coils and voltage sources closes, and the source it lies straight across, if there is one.
pub const Loop = struct { coil: []const u8, source: ?[]const u8 };

/// What fixes the volts between two nodes at rest: a voltage source, a controlled one, an ammeter or a coil.
const Link = struct { ends: [2]NodeId, batch: u32 = no_batch, instance: u32 = 0 };

const no_batch = std.math.maxInt(u32);

/// `given` with the last one of a node that is named twice.
pub fn last(arena: Allocator, given: []const Nodeset) Allocator.Error![]const Nodeset {
    var kept: std.ArrayList(Nodeset) = .empty;
    for (given, 1..) |one, behind| {
        if (indexOf(given[behind..], one.node) == null) try kept.append(arena, one);
    }
    return kept.items;
}

/// The first coil that closes a loop of coils and sources alone; null without one. Names live as long as `built`.
pub fn loopOf(arena: Allocator, built: *const Built) Allocator.Error!?Loop {
    const circuit = &built.circuit;
    // Per node one it is tied to, and ground behind them: a node of itself is the root of all that are tied to it.
    const above = try arena.alloc(u32, circuit.nodeCount() + 1);
    for (above, 0..) |*root, node| root.* = @intCast(node);
    for (try linksOf(arena, circuit)) |link| {
        const a = rootOf(above, link.ends[0]);
        const b = rootOf(above, link.ends[1]);
        above[a] = b;
        if (a != b or link.batch == no_batch) continue;
        const sources = &circuit.voltage_sources;
        const across = for (sources.plus, sources.minus, 0..) |plus, minus, row| {
            if (plus == link.ends[0] and minus == link.ends[1] or minus == link.ends[0] and plus == link.ends[1]) break built.names.sources[row].name;
        } else null;
        return .{ .coil = std.mem.trimStart(u8, built.names.devices[link.batch][link.instance], &.{hidden}), .source = across };
    }
    return null;
}

/// Those of `nodesets` that are of no node of `taken`: an .ic says more than a .nodeset.
pub fn others(arena: Allocator, nodesets: []const Nodeset, taken: []const Nodeset) Allocator.Error![]const Nodeset {
    var kept: std.ArrayList(Nodeset) = .empty;
    for (nodesets) |one| {
        if (indexOf(taken, one.node) == null) try kept.append(arena, one);
    }
    return kept.items;
}

// ---- private ----

/// Every link of `circuit`, the coils last.
fn linksOf(arena: Allocator, circuit: *const Circuit) Allocator.Error![]const Link {
    var links: std.ArrayList(Link) = .empty;
    const sources = &circuit.voltage_sources;
    for (sources.plus, sources.minus) |plus, minus| try links.append(arena, .{ .ends = .{ plus, minus } });
    // The two terminals of a model that a current of its own goes between: an output in volts, an ammeter, a coil.
    for ([_]struct { []const u8, u8 }{ .{ "vcvs", 0 }, .{ "ccvs", 0 }, .{ "ccvs", 2 }, .{ "cccs", 2 }, .{ "lrs", 0 } }) |row| {
        for (circuit.batches, 0..) |batch, at| {
            if (!std.mem.eql(u8, @tagName(device.kindOf(batch)), row[0])) continue;
            const is_coil = row[0][0] == 'l';
            for (batch.terminal(row[1]), batch.terminal(row[1] + 1), 0..) |a, b, instance| {
                try links.append(arena, .{ .ends = .{ a, b }, .batch = if (is_coil) @intCast(at) else no_batch, .instance = @intCast(instance) });
            }
        }
    }
    return links.items;
}

fn rootOf(above: []u32, node: NodeId) u32 {
    var at: u32 = if (node == core.circuit.ground) @intCast(above.len - 1) else node.index();
    while (above[at] != at) {
        above[at] = above[above[at]];
        at = above[at];
    }
    return at;
}

fn indexOf(list: []const Nodeset, node: NodeId) ?usize {
    for (list, 0..) |one, at| if (one.node == node) return at;
    return null;
}
