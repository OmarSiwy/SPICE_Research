//! What a deck says of where its circuit stands: the volts of its `.ic` and `.nodeset` cards, each node once. And what a
//! circuit at rest leaves open: a loop of coils and sources, in which nothing says what current flows; ngspice finds one of
//! the many by a transient.
//! Cites: ngspice 47 `spicelib/analysis/cktload.c`, by which an `.ic` holds what a `.nodeset` only hints at; docs/DECISIONS.md NL25.
//!
//! Contents:
//! - `pub const Nodeset`: a node and the volts a card gives it.
//! - `pub const Loop = struct`: a coil whose current nothing decides at rest.
//! - `pub const Told = struct`, `pub const Stand = struct`, `pub const Pair = struct`: what a card gives a node.
//! - `pub fn next(evaluator: *Evaluator, cursor: *Cursor) Error!?Pair`
//! - `pub fn of(elaborator: *Elaborator, template: *const Template) Error![]const Told`
//! - `pub fn put(placer: *Placer, variant: *const Variant, nodes: Nodes) Allocator.Error!void`
//! - `pub fn stand(placer: *Placer, variant: *const Variant, nodes: Nodes) Allocator.Error!void`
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
const names = @import("reader").names;
const outlines = @import("reader").outline;
const placing = @import("place.zig");
const Built = placing.Built;
const Charge = placing.Charge;
const Cursor = @import("reader").cursor.Cursor;
const Elaborator = @import("elaborate.zig").Elaborator;
const Evaluator = @import("reader").expression.Evaluator;
const Nodes = placing.Nodes;
const Notes = @import("reader").notes.Notes;
const Place = @import("reader").cursor.Place;
const Placer = placing.Placer;
const Template = @import("reader").template.Template;
const Variant = @import("elaborate.zig").Variant;
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const hidden = placing.hidden;
const Error = Notes.Error;

/// Said once a deck of an `ic` that counts for nothing.
pub const idle_note = "an element's 'ic' counts in a .tran with 'uic' alone, here and in ngspice: this one starts from its operating point";

/// A node and the volts a card gives it.
pub const Nodeset = @typeInfo(@FieldType(@typeInfo(@FieldType(run.Parameters, "op")).pointer.child, "nodesets")).pointer.child;

/// A coil by which a loop of coils and voltage sources closes, and the source it lies straight across, if there is one.
pub const Loop = struct { coil: []const u8, source: ?[]const u8 };

/// What a card inside a subcircuit gives node `node` of its body; `is_held`: an `.ic`, no `.nodeset`.
pub const Told = struct { node: u32, volts: f64, is_held: bool, card: Place };

/// The same of a node of the circuit.
pub const Stand = struct { given: Nodeset, is_held: bool, card: Place };

/// What stands at `at`: `v(word)=volts`.
pub const Pair = struct { at: Place, word: []const u8, volts: f64 };

/// What fixes the volts between two nodes at rest: a voltage source, a controlled one, an ammeter or a coil.
const Link = struct { ends: [2]NodeId, batch: u32 = no_batch, instance: u32 = 0 };

const no_batch = std.math.maxInt(u32);

/// The next `v(node)=value` of the `.ic` or `.nodeset` at `cursor`; null where it ends.
pub fn next(evaluator: *Evaluator, cursor: *Cursor) Error!?Pair {
    while (cursor.take(',')) {}
    if (cursor.peek() == 0) return null;
    const form = "this card is 'v(node)=value ...'";
    const start = cursor.place();
    const first = cursor.name();
    if (first == comptime names.of("all")) return evaluator.refuse(.unsupported, start, "'all' is not read: a node is given its volts by its name, and " ++ form, .{});
    if (first != (comptime names.of("v")) or !cursor.take('(')) return evaluator.refuse(.form, start, form, .{});
    const at = cursor.nextPlace();
    const word = cursor.word();
    if (!cursor.take(')') or !cursor.take('=')) return evaluator.refuse(.form, start, form, .{});
    return .{ .at = at, .word = word, .volts = try evaluator.value(cursor) };
}

/// What the cards of the body of `template` say, worked out with the values of the call at hand.
pub fn of(elaborator: *Elaborator, template: *const Template) Error![]const Told {
    var list: std.ArrayList(Told) = .empty;
    for (elaborator.outline.scopes.items[template.scope].starts.items) |card| {
        var cursor = elaborator.outline.files.at(card.rest);
        while (next(&elaborator.evaluator, &cursor) catch |err| if (err == error.OutOfMemory) return err else null) |pair| {
            const node = (if (pair.word.len > 0) try elaborator.nodeOf(template, names.of(pair.word)) else null) orelse {
                try elaborator.evaluator.notes.fault(&elaborator.outline.files, .unknown, pair.at, "no element of this subcircuit is at a node called '{s}'", .{pair.word});
                continue;
            };
            try list.append(elaborator.arena, .{ .node = node, .volts = pair.volts, .is_held = card.kind == .initial, .card = card.card });
        }
    }
    return list.items;
}

/// Notes where the capacitors and coils of `variant`, just placed, start, and the nodes its cards name; its coils are the last in
/// the list of them all.
pub fn put(placer: *Placer, variant: *const Variant, nodes: Nodes) Allocator.Error!void {
    if (variant.starts.items.len == 0) return;
    const capacitors = variant.template.of('c');
    const coupled = &variant.coupled;
    const coils: u32 = @intCast(placer.cards.len);
    const first = placer.lists[coils].items.len - variant.template.of('l').place.len;
    const amperes = try placer.arena.alloc(f64, coupled.count);
    @memset(amperes, 0);
    for (variant.starts.items) |start| if (start.letter == 'c') {
        const ends = nodes.pair(capacitors.node[start.row]);
        if (ends[0] != ends[1]) try placer.charges.append(placer.elaborator.kept, .{ .ends = ends, .volts = start.value, .farads = variant.values[1][start.row] });
    } else if (coupled.count > 0 and coupled.ranks[start.row] != outlines.none) {
        amperes[coupled.ranks[start.row]] = start.value;
    } else {
        try placer.begun.append(placer.arena, .{ .list = coils, .instance = @intCast(first + start.row), .amperes = start.value });
    };
    // A coupled coil's current is its wire's; the coil itself carries what the others add as well.
    for (coupled.ranks, 0..) |rank, row| if (rank != outlines.none) {
        const wire = placer.wires.items[rank];
        var whole = amperes[rank];
        for (coupled.shares) |share| whole += if (share.coil == rank) share.amount * amperes[share.other] else 0;
        try placer.begun.append(placer.arena, .{ .list = coils, .instance = @intCast(first + row), .amperes = whole });
        try placer.begun.append(placer.arena, .{ .list = coupled.wire, .instance = wire.instance, .amperes = amperes[rank] });
        try placer.flows.append(placer.elaborator.kept, .{ .unknown = Circuit.unknownOf(wire.volts), .value = amperes[rank] / coupled.scale() });
    };
}

/// Notes what the cards of `variant` say of its nodes: behind what it calls, for of two the last holds, and that is to be the outer one.
pub fn stand(placer: *Placer, variant: *const Variant, nodes: Nodes) Allocator.Error!void {
    for (variant.told) |one| {
        const node = nodes.numbered(one.node);
        if (node != core.circuit.ground) try placer.stands.append(placer.elaborator.kept, .{ .given = .{ .node = node, .volts = one.volts }, .is_held = one.is_held, .card = one.card });
    }
}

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
    while (above[at] != at) at = above[at];
    return at;
}

fn indexOf(list: []const Nodeset, node: NodeId) ?usize {
    for (list, 0..) |one, at| if (one.node == node) return at;
    return null;
}
