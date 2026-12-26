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
//! - `pub const idle_note`: said of an `ic` without `uic`.
//! - `pub fn settle(arena: Allocator, circuit: *const Circuit, charges: []const Charge, values: []f64) Allocator.Error!bool`: what the capacitors' own `ic` make of a start under `uic`.
//! - `pub fn others(arena: Allocator, nodesets: []const Nodeset, taken: []const Nodeset) Allocator.Error![]const Nodeset`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const run = @import("run");
const hidden = @import("place.zig").hidden;
const Built = @import("place.zig").Built;
const Charge = @import("place.zig").Charge;
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;

/// Said once a deck of an `ic` that counts for nothing.
pub const idle_note = "an element's 'ic' counts in a .tran with 'uic' alone, here and in ngspice: this one starts from its operating point";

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

/// Moves the nodes in `values`, where an `.ic` and `uic` have them, so that on every node lies the charge that ngspice puts there
/// by the capacitors' own `ic`, and no more is needed: the first step is told the sum on a node and not each capacitor's
/// part. One that says nothing has the volts of its nodes. So `sum C (v_a - v_b) = sum C ic` at every node, which conjugate
/// gradients solve over the circuit's capacitors from `values` on; a group of them that hangs on nothing keeps its mean.
/// False where that does not come to an end, as with capacitors below zero, or hundreds in series whose sizes lie decades
/// apart and next to none to ground. A step a node for a chain of equal ones, some hundred for an extracted net of any size.
pub fn settle(arena: Allocator, circuit: *const Circuit, charges: []const Charge, values: []f64) Allocator.Error!bool {
    const grounded, const coupling = .{ &circuit.grounded_capacitors, &circuit.coupling_capacitors };
    var columns: [4][]f64 = undefined;
    for (&columns) |*column| {
        column.* = try arena.alloc(f64, circuit.nodeCount());
        @memset(column.*, 0);
    }
    const lacks, const farads, const along, const moved = columns;
    for (charges) |charge| {
        const missing = charge.farads * (charge.volts - voltsOf(values, charge.ends[0]) + voltsOf(values, charge.ends[1]));
        if (charge.ends[0] != core.circuit.ground) lacks[charge.ends[0].index()] += missing;
        if (charge.ends[1] != core.circuit.ground) lacks[charge.ends[1].index()] -= missing;
    }
    for (grounded.node, grounded.farads) |node, size| farads[node.index()] += @abs(size);
    for (coupling.a, coupling.b, coupling.farads) |a, b, size| {
        farads[a.index()] += @abs(size);
        farads[b.index()] += @abs(size);
    }
    var first: f64 = 0;
    var before: f64 = 0;
    for (0..20 * lacks.len + 100) |round| {
        var worst: f64 = 0;
        var weight: f64 = 0;
        for (lacks, farads) |charge, size| if (size > 0) {
            worst = @max(worst, @abs(charge / size));
            weight += charge * charge / size;
        };
        if (round == 0) first = worst;
        if (worst <= 1e-13 * first) return true;
        for (along, lacks, farads) |*way, charge, size| way.* = (if (size > 0) charge / size else 0) + if (round == 0) 0 else weight / before * way.*;
        before = weight;
        @memset(moved, 0);
        for (grounded.node, grounded.farads) |node, size| moved[node.index()] += size * along[node.index()];
        for (coupling.a, coupling.b, coupling.farads) |a, b, size| {
            const charge = size * (along[a.index()] - along[b.index()]);
            moved[a.index()] += charge;
            moved[b.index()] -= charge;
        }
        var bend: f64 = 0;
        for (along, moved) |way, charge| bend += way * charge;
        if (!(bend > 0)) return false;
        for (values[0..lacks.len], lacks, along, moved) |*volts, *charge, way, gone| {
            volts.* += weight / bend * way;
            charge.* -= weight / bend * gone;
        }
    }
    return false;
}

// ---- private ----

fn voltsOf(values: []const f64, node: NodeId) f64 {
    return if (node == core.circuit.ground) 0 else values[node.index()];
}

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
