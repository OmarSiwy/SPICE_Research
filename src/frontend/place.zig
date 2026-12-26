//! The circuit of a deck: its variants in; the core's circuit out, every
//! call put in place. A body is walked once per call of it and nothing of it
//! is read again: a node of its own is the first number of the call plus its
//! rank in the body, so no name is looked up. Sizes come first, from the
//! variants alone (`extent.zig`), and the builder is filled without growing.
//! Cites: ngspice 47 `frontend/subckt.c` (the names inside a call: `x1.n3`).
//!
//! Contents:
//! - `pub const Named = struct`: a source in its place.
//! - `pub const hidden`: marks a node the deck does not have.
//! - `pub const Names = struct`: what the deck calls the elements the core numbers.
//!     - `pub fn of(all: *const Names, called: []const u8) ?Part`
//!     - `pub fn find(all: *const Names, name: []const u8) ?struct { u32, u32 }`
//! - `pub const Built = struct`: a circuit and what its deck calls its parts.
//! - `pub const Turn = struct`: where a device turns.
//! - `pub const Charge = struct`, `pub const Flow = struct`: where a capacitor and a coil start.
//! - `pub fn build(gpa: Allocator, elaborator: *const Elaborator) Notes.Error!Built`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const engine = @import("device");
const coupling_module = @import("coupling.zig");
const elaborate = @import("elaborate.zig");
const extents_of = @import("extent.zig");
const names = @import("names.zig");
const outlines = @import("outline.zig");
const templates = @import("template.zig");
const Builder = core.circuit.Builder;
const Circuit = core.circuit.Circuit;
const Elaborator = elaborate.Elaborator;
const NodeId = core.circuit.NodeId;
const Code = @import("notes.zig").Code;
const Ladder = @import("ladder.zig").Ladder;
const Notes = @import("notes.zig").Notes;
const Place = @import("cursor.zig").Place;
const Port = @import("ports.zig").Port;
const Source = @import("source.zig").Source;
const Variant = elaborate.Variant;
const Error = Notes.Error;

/// A source: its name with the path of its call, in small letters, and its
/// card. `drives`: a current source, whose row of the circuit's table is the
/// voltage that drives it.
pub const Named = struct { name: []const u8, place: Place, drives: bool };

/// Before the name of a node the deck does not have, which no deck can write:
/// the control of a current source, and where the current of a source is felt.
pub const hidden = 1;

/// What the deck calls the elements the core numbers, each with the path of
/// its call. The passive elements' lists are empty unless an analysis names them.
pub const Names = struct {
    sources: []const Named,
    resistors: []const []const u8 = &.{},
    grounded: []const []const u8 = &.{},
    coupling: []const []const u8 = &.{},
    /// Per batch of the circuit its instances; empty for a batch nobody asks of.
    devices: []const []const []const u8 = &.{},

    /// An element, and which of its values or noises.
    pub const Part = struct { name: []const u8, part: []const u8, drives: bool = false };

    /// The element the core calls `v3`, `r0`, `c1`, `cc2`, `batch2.0.4`,
    /// `diode.2.0.white` or `r1.thermal`; null for what is no element's.
    pub fn of(all: *const Names, called: []const u8) ?Part {
        var parts = std.mem.splitScalar(u8, called, '.');
        const head = parts.first();
        const letters = head.len - std.mem.trimEnd(u8, head, "0123456789").len;
        const kind = head[0 .. head.len - letters];
        const row = std.fmt.parseInt(u32, head[kind.len..], 10) catch null;
        const rest = parts.rest();
        if (row) |at| {
            if (std.mem.eql(u8, kind, "v")) return if (at < all.sources.len) .{ .name = all.sources[at].name, .part = rest, .drives = all.sources[at].drives } else null;
            for ([_]struct { []const u8, []const []const u8 }{ .{ "r", all.resistors }, .{ "c", all.grounded }, .{ "cc", all.coupling } }) |table| {
                if (std.mem.eql(u8, kind, table[0])) return if (at < table[1].len) .{ .name = table[1][at], .part = rest } else null;
            }
        }
        // `batch<b>.<instance>.<unknown>`, or `<model>.<b>.<instance>.<field>`.
        const batch = if (row != null and std.mem.eql(u8, kind, "batch")) row.? else std.fmt.parseInt(u32, parts.next() orelse return null, 10) catch return null;
        const instance = std.fmt.parseInt(u32, parts.next() orelse return null, 10) catch return null;
        if (batch >= all.devices.len or instance >= all.devices[batch].len) return null;
        return .{ .name = all.devices[batch][instance], .part = parts.rest() };
    }

    /// The batch and the instance of the device its deck calls `name`, in
    /// small letters: `x1.m1`, or `m.x1.m1` as ngspice has it. Null for no
    /// device. It reads every name: for the few a deck asks after.
    pub fn find(all: *const Names, name: []const u8) ?struct { u32, u32 } {
        const leaf = if (std.mem.findScalarLast(u8, name, '.')) |point| point + 1 else 0;
        // Only a call's name goes before a point, and that starts with an 'x'.
        const lettered = leaf > 2 and name[1] == '.' and name[0] != 'x' and leaf < name.len and name[0] == name[leaf];
        const plain = if (lettered) name[2..] else name;
        for (all.devices, 0..) |batch, row| for (batch, 0..) |known, instance| {
            if (std.mem.eql(u8, known, plain)) return .{ @intCast(row), @intCast(instance) };
        };
        return null;
    }
};

/// The circuit, and what the deck calls its parts. The lists and names live
/// as long as the job.
pub const Built = struct {
    circuit: Circuit,
    names: Names,
    /// Per source its card's values.
    signals: []const Source,
    /// Whether a source stands elsewhere at rest than where its shape starts,
    /// so that the analyses at rest need a circuit of their own.
    parted: bool,
    /// Where its switches turn.
    turns: []const Turn,
    /// Where its capacitors and coils start, under `uic`.
    charges: []const Charge,
    flows: []const Flow,
    /// The sources that are ports, as they were placed.
    ports: []const Port,
};

/// A device turns where `node` rises through `volts`, and back once it has fallen `band` below. `start`: what a
/// transient without an operating point starts the node at.
pub const Turn = struct { node: NodeId, volts: f64, band: f64 = 0, start: f64 = 0 };

/// A capacitor that starts with `volts` between its nodes; `place` is its card.
pub const Charge = struct { ends: [2]NodeId, volts: f64, place: Place };

/// An unknown of the circuit, a coil's current, that starts at `amperes`.
pub const Flow = struct { unknown: core.circuit.UnknownId, amperes: f64 };

/// `instance` is the wire's own among those of its card.
const Wire = struct { behind: NodeId, volts: NodeId, minus: NodeId, place: Place, instance: u32 };

/// `Flow` before the circuit stands: instance `instance` of list `list`.
const Begun = struct { list: u32, instance: u32, amperes: f64 };

const Sizes = struct { resistors: u64 = 0, capacitors: u64 = 0, coils: u64 = 0, sources: u64 = 0, waveforms: u64 = 0 };

const Placer = struct {
    arena: Allocator,
    elaborator: *const Elaborator,
    extents: []const extents_of.Extent,
    builder: *Builder,
    cards: []const engine.ProductionCard,
    coil: ?engine.Card(.lrs),
    globals: []NodeId,
    touched: []const bool,
    /// The nodes handed to the calls that are open, the innermost last.
    ports: std.ArrayList(NodeId) = .empty,
    /// The path of the call at hand, a point after each name.
    path: std.ArrayList(u8) = .empty,
    /// The name `inPath` made last.
    spelled: std.ArrayList(u8) = .empty,
    sources: std.ArrayList(Named) = .empty,
    signals: std.ArrayList(Source) = .empty,
    /// The names of the passive elements, where the settings ask for them.
    resistors: std.ArrayList([]const u8) = .empty,
    grounded: std.ArrayList([]const u8) = .empty,
    coupling: std.ArrayList([]const u8) = .empty,
    /// Per card the names of its elements, and last the coils'.
    lists: []std.ArrayList([]const u8) = &.{},
    parted: bool = false,
    turns: std.ArrayList(Turn) = .empty,
    charges: std.ArrayList(Charge) = .empty,
    begun: std.ArrayList(Begun) = .empty,
    /// Of the body at hand, per coupled coil what stands before it.
    wires: std.ArrayList(Wire) = .empty,
    impedances: std.ArrayList(Port) = .empty,

    /// Places variant `row`, its ports at `base` of `placer.ports`. It calls
    /// itself once a level, and the elaborator bounds the levels.
    fn put(placer: *Placer, row: u32, base: usize) Error!void {
        const variant = &placer.elaborator.variants.items[row];
        const template = variant.template;
        const extent = &placer.extents[row];
        const files = &placer.elaborator.outline.files;
        const first = placer.builder.node_count;
        for (0..template.named.len) |node| {
            if (extent.ranks.len != 0 and extent.ranks[node] == outlines.none) continue;
            _ = placer.builder.node(try placer.inPath(template.spelling(files, @intCast(node))));
        }
        if (base == 0 and placer.path.items.len == 0) try placer.putGlobals();
        const nodes: Nodes = .{ .placer = placer, .template = template, .ranks = extent.ranks, .first = first, .base = base };

        const resistors = template.of('r');
        for (resistors.node, variant.values[0], resistors.place, 0..) |at, ohms, place, which| {
            const a, const b = nodes.pair(at);
            if (try placer.carries(variant.carried[0], which, .{ a, b }, nodes, place)) continue;
            if (a == b) continue; // no current ever flows in it
            // ngspice takes a smaller one for this.
            const least = if (@abs(ohms) < ohms_min) ohms_min else ohms;
            if (!(least > 0) or !std.math.isFinite(least)) {
                try placer.fault(.unsupported, place, "{e} ohms: the engine takes a positive resistance", .{ohms});
            } else {
                placer.builder.resistor(a, b, least);
                if (placer.elaborator.settings.names) try placer.resistors.append(placer.elaborator.kept, try placer.nameAt(place));
            }
        }
        const capacitors = template.of('c');
        for (capacitors.node, variant.values[1], capacitors.place, 0..) |at, farads, place, which| {
            const a, const b = nodes.pair(at);
            if (try placer.carries(variant.carried[1], which, .{ a, b }, nodes, place)) continue;
            if (a == b) continue;
            if (!std.math.isFinite(farads)) try placer.fault(.value, place, "{e} farads", .{farads});
            placer.builder.capacitor(a, b, farads);
            if (!placer.elaborator.settings.names) continue;
            const names_of = if (a == core.circuit.ground or b == core.circuit.ground) &placer.grounded else &placer.coupling;
            try names_of.append(placer.elaborator.kept, try placer.nameAt(place));
        }
        const coils = template.of('l');
        const coupled = &variant.coupled;
        const coils_before = placer.lists[placer.lists.len - 1].items.len;
        try placer.wires.resize(placer.arena, coupled.count);
        for (coils.node, variant.values[2], coils.place, 0..) |at, henries, place, which| {
            const rank = if (coupled.count > 0) coupled.ranks[which] else outlines.none;
            // One of no henries is a wire whose current is known; coupled to another it has no ratio to it.
            if (!(henries >= 0) or (henries == 0 and rank != outlines.none) or !std.math.isFinite(henries)) {
                try placer.fault(.value, place, "{e} henries: a coil has an inductance above zero, or of zero where no K names it", .{henries});
            }
            var ends = nodes.pair(at);
            if (rank != outlines.none) {
                placer.wires.items[rank] = try placer.putWire(coupled, ends, place);
                ends[0] = placer.wires.items[rank].behind;
            }
            placer.coil.?.instance(placer.builder, ends, .{ .l = henries, .rs = 0 });
            // The current of a coupled coil is its wire's, what the coil in it carries no one's.
            const name = try placer.nameAt(place);
            try placer.lists[placer.lists.len - 1].append(placer.elaborator.kept, if (rank == outlines.none) name else try placer.elaborator.kept.print("{c}{s}", .{ hidden, name }));
        }
        for (coupled.shares) |share| {
            const wire, const volts = .{ placer.wires.items[share.coil], placer.wires.items[share.other].volts };
            const ends: [2]NodeId = if (share.amount > 0) .{ wire.minus, wire.behind } else .{ wire.behind, wire.minus };
            try placer.device(.{ .card = coupled.source, .parallel = @abs(share.amount) * coupling_module.sensed }, &.{ ends[0], ends[1], volts, core.circuit.ground }, wire.place, false);
        }
        if (variant.starts.items.len > 0) try placer.begin(variant, nodes, coils_before);
        const lines = template.of('u');
        for (lines.node, lines.tail, lines.place) |at, tail, place| try placer.putLadder(variant.ladders[tail], .{ nodes.of(at), nodes.of(at + 1) }, nodes.of(at + 2), place);
        try placer.putSources(variant, nodes);
        for (elaborate.device_letters) |letter| try placer.putDevices(variant, letter, nodes);

        const calls = template.of('x');
        for (calls.node, calls.tail, calls.place) |at, tail, place| {
            const called = variant.calls[tail];
            const held = placer.ports.items.len;
            for (placer.extents[called].ports, 0..) |_, port| try placer.ports.append(placer.arena, nodes.of(@intCast(at + port)));
            const above = placer.path.items.len;
            try placer.path.appendSlice(placer.arena, files.wordAt(place));
            try placer.path.append(placer.arena, '.');
            try placer.put(called, held);
            placer.path.shrinkRetainingCapacity(above);
            placer.ports.shrinkRetainingCapacity(held);
        }
    }

    fn putGlobals(placer: *Placer) Error!void {
        for (placer.globals, placer.touched, placer.elaborator.outline.globals.items) |*id, is, *name| {
            const short = names.spelled(name);
            // ponytail: a global of sixteen letters or more is named by its rank; keep its place in the outline if anyone minds.
            var buffer: [global_bytes]u8 = undefined;
            const spelled = if (short.len > 0) short else std.fmt.bufPrint(&buffer, "global#{d}", .{id - placer.globals.ptr}) catch unreachable;
            id.* = if (is) placer.builder.node(spelled) else core.circuit.ground;
        }
    }

    /// The voltage sources, then the current sources: each a voltage source
    /// from ground to a node of its own, whose volts one card turns into amperes.
    fn putSources(placer: *Placer, variant: *const Variant, nodes: Nodes) Error!void {
        const ground = core.circuit.ground;
        const rows = variant.template.of('v');
        for (rows.node, variant.sources, rows.place, 0..) |at, source, place, row| {
            var plus, var minus = nodes.pair(at);
            if (plus == minus) {
                try placer.fault(.value, place, "both ends of this source are one node", .{});
                continue;
            }
            if (source.port != 0) {
                try placer.impedances.append(placer.elaborator.kept, .{ .number = source.port, .source = @intCast(placer.sources.items.len), .plus = plus, .minus = minus, .ohms = source.ohms });
                // The source itself, behind its impedance, holds a node ngspice calls so.
                const inner = placer.builder.node(try placer.arena.print("{s}#res", .{try placer.inPath(placer.elaborator.outline.files.wordAt(place))}));
                try placer.device(variant.carried[3][row], &.{ plus, inner, plus, inner }, place, false);
                plus = inner;
            }
            // Whoever follows this source's current stands in line behind it.
            for ("fhw") |letter| {
                const followers = variant.template.of(letter);
                for (followers.tail, followers.place, followers.node) |tail, there, first| {
                    const placed = variant.devices[letter - 'a'][tail];
                    if (placed.sensed != row) continue;
                    const felt = try placer.own(there);
                    const a, const b = nodes.pair(first);
                    if (letter == 'w') try placer.putSwitch(placed, .{ a, b }, .{ felt, minus }, there) else try placer.device(placed, &.{ a, b, felt, minus }, there, letter == 'h');
                    minus = felt;
                }
            }
            try placer.putSource(source, plus, minus, place, false);
        }
        const currents = variant.template.of('i');
        for (currents.node, variant.currents, variant.drivers, currents.place) |at, source, driver, place| {
            const control = try placer.own(place);
            const a, const b = nodes.pair(at);
            try placer.device(driver, &.{ a, b, control, ground }, place, false);
            try placer.putSource(source, control, ground, place, true);
        }
    }

    fn putSource(placer: *Placer, source: Source, plus: NodeId, minus: NodeId, place: Place, drives: bool) Error!void {
        const waveform = core.circuit.waveform;
        const settings = &placer.elaborator.settings;
        var values: [8]f64 = undefined;
        const shape = source.shape orelse waveform.Shape{ .constant = source.constant orelse 0 };
        // Where it stands at time zero: what the core solves an operating point at.
        const start = switch (shape) {
            .pwl => |corners| waveform.value(.pwl, &.{ 1, corners[0].time, corners[0].volts }, 0),
            else => start: {
                shape.store(values[0..shape.parameterCount()]);
                break :start waveform.value(shape, values[0..shape.parameterCount()], 0);
            },
        };
        const rest = source.constant orelse start;
        placer.parted = placer.parted or (settings.clock != null and settings.rests and rest != start);
        if (settings.clock != null and shape != .constant) placer.builder.voltageWaveform(plus, minus, shape) else placer.builder.voltageSource(plus, minus, rest);
        placer.sources.appendAssumeCapacity(.{ .name = try placer.nameAt(place), .place = place, .drives = drives });
        placer.signals.appendAssumeCapacity(source);
    }

    /// The wire before a coupled coil between `ends`: its current is the coil's, and the node `volts` stands for it.
    fn putWire(placer: *Placer, coupled: *const coupling_module.Coupled, ends: [2]NodeId, place: Place) Error!Wire {
        const behind = try placer.own(place);
        const volts = placer.builder.node(try placer.arena.print("{c}{c}{s}", .{ hidden, hidden, try placer.inPath(placer.elaborator.outline.files.wordAt(place)) }));
        const instance = try fit(placer.lists[coupled.wire].items.len);
        try placer.device(.{ .card = coupled.wire, .parallel = 1 }, &.{ core.circuit.ground, volts, ends[0], behind }, place, true);
        try placer.device(.{ .card = coupled.source, .parallel = coupling_module.sensed }, &.{ volts, core.circuit.ground, volts, core.circuit.ground }, place, false);
        return .{ .behind = behind, .volts = volts, .minus = ends[1], .place = place, .instance = instance };
    }

    /// Notes where the capacitors and coils of `variant` start; its coils stand from `first` on in the list of them all.
    fn begin(placer: *Placer, variant: *const Variant, nodes: Nodes, first: usize) Allocator.Error!void {
        const capacitors = variant.template.of('c');
        const coupled = &variant.coupled;
        const kept = placer.elaborator.kept;
        const coils: u32 = @intCast(placer.lists.len - 1);
        const amperes = try placer.arena.alloc(f64, coupled.count);
        @memset(amperes, 0);
        for (variant.starts.items) |start| if (start.letter == 'c') {
            const ends = nodes.pair(capacitors.node[start.row]);
            if (ends[0] != ends[1]) try placer.charges.append(kept, .{ .ends = ends, .volts = start.value, .place = capacitors.place[start.row] });
        } else if (coupled.count > 0 and coupled.ranks[start.row] != outlines.none) {
            amperes[coupled.ranks[start.row]] = start.value;
        } else {
            try placer.begun.append(placer.arena, .{ .list = coils, .instance = @intCast(first + start.row), .amperes = start.value });
        };
        // A coupled coil's current is its wire's; the coil itself carries what the others add as well.
        if (std.mem.allEqual(f64, amperes, 0)) return;
        for (coupled.ranks, 0..) |rank, row| if (rank != outlines.none) {
            const wire = placer.wires.items[rank];
            var whole = amperes[rank];
            for (coupled.shares) |share| {
                if (share.coil == rank) whole += share.amount * amperes[share.other];
            }
            try placer.begun.append(placer.arena, .{ .list = coils, .instance = @intCast(first + row), .amperes = whole });
            try placer.begun.append(placer.arena, .{ .list = coupled.wire, .instance = wire.instance, .amperes = amperes[rank] });
            try placer.charges.append(kept, .{ .ends = .{ wire.volts, core.circuit.ground }, .volts = amperes[rank] / coupling_module.sensed, .place = wire.place });
        };
    }

    /// The resistors and capacitors, or diodes, of a line between `ends` over `ground`, from both ends to its middle.
    fn putLadder(placer: *Placer, ladder: Ladder, ends: [2]NodeId, ground: NodeId, place: Place) Error!void {
        const name = try placer.nameAt(place);
        var outer = ends;
        var size: f64 = 1;
        for (0..ladder.steps) |step| {
            const is_middle = step + 1 == ladder.steps;
            var inner: [2]NodeId = undefined;
            for (0..2) |side| {
                inner[side] = if (is_middle and side == 1) inner[0] else placer.builder.node(try placer.arena.print("{c}{s}#{d:0>5}", .{ hidden, name, 2 * step + side }));
                placer.builder.resistor(outer[side], inner[side], ladder.ohms * size);
                if (placer.elaborator.settings.names) try placer.resistors.append(placer.elaborator.kept, try placer.elaborator.kept.print("{s}#r{s}{d}", .{ name, if (side == 0) "lo" else "hi", step + 1 }));
                if (is_middle and side == 1) continue;
                if (ladder.diodes.len != 0) {
                    try placer.device(.{ .card = ladder.diodes[step], .parallel = 1 }, &.{ inner[side], ground }, place, false);
                    continue;
                }
                placer.builder.capacitor(inner[side], ground, ladder.farads * size);
                const list = if (ground == core.circuit.ground) &placer.grounded else &placer.coupling;
                if (placer.elaborator.settings.names) try list.append(placer.elaborator.kept, name);
            }
            outer = inner;
            size *= ladder.growth;
        }
    }

    /// A node of the reader's own for the element at `place`.
    fn own(placer: *Placer, place: Place) Allocator.Error!NodeId {
        const name = try placer.inPath(placer.elaborator.outline.files.wordAt(place));
        const marked = try placer.arena.alloc(u8, name.len + 1);
        marked[0] = hidden;
        @memcpy(marked[1..], name);
        return placer.builder.node(marked);
    }

    fn putDevices(placer: *Placer, variant: *const Variant, letter: u8, nodes: Nodes) Error!void {
        const rows = variant.template.of(letter);
        for (rows.node, rows.tail, rows.place) |at, tail, place| {
            const placed = variant.devices[letter - 'a'][tail];
            if (placed.sensed != outlines.none) continue; // placed with the source it follows
            if (placed.is_formula) {
                try placer.putFormula(placed, nodes.pair(at), nodes, place);
                continue;
            }
            // A card's nodes past the terminals of its model are ground; a terminal past those of its card is a temperature,
            // ground too where the card does not heat itself.
            const count = extents_of.terminalsOf(placer.elaborator, placed);
            var terminals: [5]NodeId = undefined;
            const written = @min(count, templates.references(letter));
            for (terminals[0..written], 0..) |*terminal, node| terminal.* = nodes.of(@intCast(at + node));
            if (count > written) terminals[written] = if (placer.cards[placed.card].grounded >> @intCast(written) & 1 == 1) core.circuit.ground else try placer.own(place);
            if (letter == 's') try placer.putSwitch(placed, terminals[0..2].*, terminals[2..4].*, place) else try placer.device(placed, terminals[0..count], place, letter == 'e');
        }
    }

    /// A switch between `ends`, and the source of gain 1 that makes one node of its control: what is between two nodes
    /// (`sense`), or the current of an ammeter there. A transient ends a step where that node turns the switch.
    // ponytail: two unknowns a switch; a watched difference of two nodes in the core if a deck ever has thousands.
    fn putSwitch(placer: *Placer, placed: elaborate.Placed, ends: [2]NodeId, sense: [2]NodeId, place: Place) Error!void {
        const ground = core.circuit.ground;
        const control = try placer.own(place);
        try placer.device(.{ .card = placed.lead, .parallel = 1 }, &.{ control, ground, sense[0], sense[1] }, place, true);
        try placer.device(placed, &.{ ends[0], ends[1], control, ground }, place, false);
        const card = placer.elaborator.cards.rows.items[placed.card];
        const middle = card.model.worth("vt") orelse 0;
        const half = card.model.worth("vh") orelse 0;
        // ngspice starts a switch from a control of 0 there, and a W that is ON closed whatever its control.
        const start = if (card.geometry.len > 0 and std.mem.eql(u8, card.geometry[0].name, "ic")) middle else 0;
        try placer.turns.append(placer.elaborator.kept, .{ .node = control, .volts = middle + @abs(half), .band = @max(0, 2 * half), .start = start });
        // A band that turns the switch on entry does so from below as well.
        if (half < 0) try placer.turns.append(placer.elaborator.kept, .{ .node = control, .volts = middle + half, .start = start });
    }

    /// Puts the card that stands for a resistor or a capacitor where `carried` has one; whether it has.
    fn carries(placer: *Placer, carried: []const elaborate.Placed, row: usize, ends: [2]NodeId, nodes: Nodes, place: Place) Error!bool {
        if (carried.len == 0 or carried[row].card == outlines.none) return false;
        // No current ever flows between a node and itself.
        const placed = carried[row];
        if (placed.is_formula) try placer.putFormula(placed, ends, nodes, place) else try placer.device(placed, &.{ ends[0], ends[1], ends[0], ends[1] }, place, false);
        return true;
    }

    /// A source that computes a formula: its two ends, the nodes it follows, and ground for the rest.
    fn putFormula(placer: *Placer, placed: elaborate.Placed, ends: [2]NodeId, nodes: Nodes, place: Place) Error!void {
        const layout = engine.layoutOf(placer.elaborator.cards.rows.items[placed.card].model.kind.?);
        var terminals: [10]NodeId = @splat(core.circuit.ground);
        assert(layout.terminal_count == terminals.len);
        terminals[0..2].* = ends;
        for (terminals[2..][0..placed.controls.len], placed.controls) |*terminal, control| terminal.* = nodes.numbered(control);
        // One that gives volts solves for its current.
        try placer.device(placed, &terminals, place, layout.unknown_count > layout.terminal_count);
    }

    /// One element of a card; `named`: a result names a current of it.
    fn device(placer: *Placer, placed: elaborate.Placed, terminals: []const NodeId, place: Place, named: bool) Error!void {
        if (named or placer.elaborator.settings.names) try placer.lists[placed.card].append(placer.elaborator.kept, try placer.nameAt(place));
        // The number of devices is the one value an element has beside its card.
        const several = [1]engine.Parameter{.{ .name = "mfactor", .value = placed.parallel }};
        placer.cards[placed.card].instance(placer.builder, terminals, several[0..@intFromBool(placed.parallel != 1)]) catch |err|
            try placer.fault(.card, place, "the engine refuses m={d}: {t}", .{ placed.parallel, err });
    }

    /// `name` after the path of the call, in small letters. Valid until the next.
    fn inPath(placer: *Placer, name: []const u8) Allocator.Error![]const u8 {
        placer.spelled.clearRetainingCapacity();
        try placer.spelled.appendSlice(placer.arena, placer.path.items);
        try placer.spelled.appendSlice(placer.arena, name);
        _ = std.ascii.lowerString(placer.spelled.items, placer.spelled.items);
        return placer.spelled.items;
    }

    /// The name of the element at `place`, its path before it, kept.
    fn nameAt(placer: *Placer, place: Place) Allocator.Error![]const u8 {
        return placer.elaborator.kept.dupe(u8, try placer.inPath(placer.elaborator.outline.files.wordAt(place)));
    }

    fn fault(placer: *Placer, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Allocator.Error!void {
        return placer.elaborator.evaluator.notes.fault(&placer.elaborator.outline.files, code, place, format, arguments);
    }
};

/// The nodes of one call as the circuit numbers them.
const Nodes = struct {
    placer: *const Placer,
    template: *const templates.Template,
    ranks: []const u32,
    first: u32,
    base: usize,

    /// Node `at` of the template's list.
    inline fn of(nodes: Nodes, at: u32) NodeId {
        return nodes.numbered(nodes.template.nodes[at]);
    }

    /// The node that the template numbers `node`.
    inline fn numbered(nodes: Nodes, node: u32) NodeId {
        if (node & (templates.global_bit | templates.port_bit) == 0) {
            const rank = if (nodes.ranks.len == 0) node else nodes.ranks[node];
            // A call may name a node nothing touches; nothing inside asks for it either.
            return if (rank == outlines.none) core.circuit.ground else .from(nodes.first + rank);
        }
        if (node == templates.ground) return core.circuit.ground;
        if (node & templates.global_bit != 0) return nodes.placer.globals[node & ~templates.global_bit];
        const port = nodes.base + (node & ~templates.port_bit);
        assert(port < nodes.placer.ports.items.len);
        return nodes.placer.ports.items[port];
    }

    inline fn pair(nodes: Nodes, at: u32) [2]NodeId {
        return .{ nodes.of(at), nodes.of(at + 1) };
    }
};

/// The most bytes of a global node's name.
const global_bytes = 16;

/// The least resistance, as ngspice reads one.
const ohms_min = 1e-12;

/// Builds the circuit of an elaborator that has run. The caller owns the
/// circuit and must `deinit` it. Errors: `Refused` where a value or a node is
/// none the engine takes, `OutOfMemory`.
pub fn build(gpa: Allocator, elaborator: *const Elaborator) Error!Built {
    const arena = elaborator.arena;
    const variants = elaborator.variants.items;
    const order = elaborator.order.items;
    const notes = elaborator.evaluator.notes;
    const files = &elaborator.outline.files;
    const extents = try gpa.alloc(extents_of.Extent, variants.len);
    defer gpa.free(extents);
    @memset(extents, .{});
    const globals = try arena.alloc(NodeId, elaborator.outline.globals.items.len);
    const touched = try gpa.alloc(bool, globals.len);
    defer gpa.free(touched);
    @memset(touched, false);
    for (order) |row| extents[row] = try extents_of.measure(arena, elaborator, &variants[row], extents, touched);

    // How often each body is placed, and so how many elements each card and each table takes.
    const top = order[order.len - 1];
    extents[top].times = 1;
    const counts = try gpa.alloc(u64, elaborator.cards.rows.items.len);
    defer gpa.free(counts);
    @memset(counts, 0);
    var sizes: Sizes = .{};
    for (0..order.len) |back| {
        const row = order[order.len - 1 - back];
        const variant = &variants[row];
        const times = extents[row].times;
        for (variant.template.of('x').tail) |tail| extents[variant.calls[tail]].times += times;
        for (elaborate.device_letters) |letter| {
            for (variant.template.of(letter).tail) |tail| {
                const placed = variant.devices[letter - 'a'][tail];
                counts[placed.card] += times;
                if (placed.lead != outlines.none) counts[placed.lead] += times;
            }
        }
        if (variant.coupled.count > 0) {
            counts[variant.coupled.wire] += times * variant.coupled.count;
            counts[variant.coupled.source] += times * (variant.coupled.count + variant.coupled.shares.len);
        }
        for (variant.template.of('u').tail) |tail| {
            const line = &variant.ladders[tail];
            sizes.resistors += times * 2 * line.steps;
            if (line.diodes.len == 0) sizes.capacitors += times * line.nodes();
            for (line.diodes, 1..) |card, step| counts[card] += times * @as(u64, if (step == line.steps) 1 else 2);
        }
        // A current source is a voltage source and what it drives.
        sizes.sources += times * variant.currents.len;
        for (variant.drivers) |driver| counts[driver.card] += times;
        for (variant.carried) |list| for (list) |placed| if (placed.card != outlines.none) {
            counts[placed.card] += times;
        };
        for (variant.currents) |source| sizes.waveforms += times * if (source.shape) |shape| shape.parameterCount() else 0;
        for ("rclv", [_]*u64{ &sizes.resistors, &sizes.capacitors, &sizes.coils, &sizes.sources }) |letter, size| size.* += times * variant.template.of(letter).place.len;
        for (variant.sources) |source| sizes.waveforms += times * if (source.shape) |shape| shape.parameterCount() else 0;
    }
    var name_bytes = extents[top].bytes;
    var node_count = extents[top].nodes;
    for (touched) |is| {
        node_count += @intFromBool(is);
        name_bytes += if (is) global_bytes else 0;
    }
    if (node_count == 0) return notes.refuse(files, .form, elaborator.outline.scopes.items[0].place, "the circuit has no node but ground; an element on the first line is read as the title", .{});
    var batches: u64 = @intFromBool(sizes.coils > 0);
    for (counts) |count| batches += @intFromBool(count > 0);
    if (batches > std.math.maxInt(u16)) return notes.refuse(files, .card, elaborator.cards.rows.items[0].place, "{d} different device cards: the engine takes {d}", .{ batches, std.math.maxInt(u16) });

    var builder: Builder = try .init(gpa, .{
        .nodes = try fit(node_count),
        .name_bytes = try fit(name_bytes),
        .voltage_sources = try fit(sizes.sources),
        .waveform_values = try fit(sizes.waveforms),
        .resistors = try fit(sizes.resistors + if (elaborator.settings.shunt > 0) node_count else 0),
        .capacitors = try fit(sizes.capacitors + if (elaborator.settings.shunt_farads > 0) node_count else 0),
        .batches = @intCast(batches),
    });
    errdefer builder.deinit();
    const cards = try gpa.alloc(engine.ProductionCard, counts.len);
    defer gpa.free(cards);
    for (elaborator.cards.rows.items, counts, cards) |*card, count, *made| {
        if (count > 0) made.* = try engine.productionCard(&builder, card.model.kind.?, card.words, try fit(count));
    }
    var placer: Placer = .{
        .arena = arena,
        .elaborator = elaborator,
        .extents = extents,
        .builder = &builder,
        .cards = cards,
        .coil = if (sizes.coils > 0) try engine.card(&builder, .lrs, .{}, try fit(sizes.coils)) else null,
        .globals = globals,
        .touched = touched,
    };
    const kept = elaborator.kept;
    try placer.sources.ensureTotalCapacity(kept, @intCast(sizes.sources));
    try placer.signals.ensureTotalCapacity(kept, @intCast(sizes.sources));
    placer.lists = try gpa.alloc(std.ArrayList([]const u8), counts.len + 1);
    defer gpa.free(placer.lists);
    @memset(placer.lists, .empty);
    try placer.put(top, 0);
    const settings = &elaborator.settings;
    for (0..builder.node_count) |node| {
        if (builder.name_bytes[builder.name_starts[node]] == hidden) continue;
        if (settings.shunt > 0) builder.resistor(.from(node), core.circuit.ground, 1 / settings.shunt);
        if (settings.shunt_farads > 0) builder.capacitor(.from(node), core.circuit.ground, settings.shunt_farads);
    }
    try notes.settled();
    var circuit = try builder.finish();
    errdefer circuit.deinit();
    // The batches as they were opened: every card an element uses, then the coils.
    const devices = try kept.alloc([]const []const u8, circuit.batches.len);
    const batch_of = try arena.alloc(usize, placer.lists.len);
    var opened: usize = 0;
    for (placer.lists, batch_of, 0..) |list, *batch, card| {
        batch.* = opened;
        const is = if (card < counts.len) counts[card] > 0 else sizes.coils > 0;
        if (is) devices[opened] = list.items;
        opened += @intFromBool(is);
    }
    assert(opened == devices.len);
    const flows = try kept.alloc(Flow, placer.begun.items.len);
    for (flows, placer.begun.items) |*flow, begun| {
        const batch = circuit.batches[batch_of[begun.list]];
        // A coil and an ammeter have one unknown beside their nodes: the current.
        flow.* = .{ .unknown = batch.unknownOf(batch.terminal_count, begun.instance), .amperes = begun.amperes };
    }
    return .{ .circuit = circuit, .signals = placer.signals.items, .parted = placer.parted, .turns = placer.turns.items, .charges = placer.charges.items, .flows = flows, .ports = placer.impedances.items, .names = .{
        .sources = placer.sources.items,
        .resistors = placer.resistors.items,
        .grounded = placer.grounded.items,
        .coupling = placer.coupling.items,
        .devices = devices,
    } };
}

// ---- private ----

/// `count` as the engine numbers things.
fn fit(count: u64) error{OutOfMemory}!u32 {
    return std.math.cast(u32, count) orelse error.OutOfMemory;
}
