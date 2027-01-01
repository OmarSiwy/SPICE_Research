//! The circuit of a deck: its variants in; the core's circuit out, every
//! call put in place. A body is walked once per call of it and nothing of it
//! is read again: a node of its own is the first number of the call plus its
//! rank in the body, so no name is looked up. Sizes come first, from the
//! variants alone (`extent.zig`), and the builder is filled without growing.
//! Cites: ngspice 47 `frontend/subckt.c` (the names inside a call: `x1.n3`).
//!
//! Contents:
//! - `pub const hidden`: marks a node the deck does not have.
//! - `pub const Built = struct`: a circuit and what its deck calls its parts.
//! - `pub const Turn = struct`: where a device turns.
//! - `pub const Charge = struct`, `pub const Flow = struct`: where a capacitor and a coil start.
//! - `pub const Placer = struct`: puts bodies into the builder.
//!     - `pub fn device(placer: *Placer, placed: elaborate.Placed, terminals: []const NodeId, place: Place, named: bool) Error!void`
//!     - `pub fn own(placer: *Placer, place: Place) Allocator.Error!NodeId`, `pub fn inPath(placer: *Placer, name: []const u8) Allocator.Error![]const u8`
//!     - `pub fn nameAt(placer: *Placer, place: Place) Allocator.Error![]const u8`
//!     - `pub fn fault(placer: *Placer, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Allocator.Error!void`
//! - `pub const Nodes = struct`: the nodes of one call.
//!     - `pub fn of(nodes: Nodes, at: u32) NodeId`, `pub fn numbered(nodes: Nodes, node: u32) NodeId`
//!     - `pub fn pair(nodes: Nodes, at: u32) [2]NodeId`
//! - `pub const Wire = struct`: what stands before a coupled coil.
//! - `pub fn build(gpa: Allocator, elaborator: *Elaborator) Notes.Error!Built`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const engine = @import("device");
const behaviour = @import("behaviour.zig");
const coupling_module = @import("coupling.zig");
const elaborate = @import("elaborate.zig");
const extents_of = @import("extent.zig");
const line_module = @import("line.zig");
const models = @import("models.zig");
const names = @import("reader").names;
const outlines = @import("reader").outline;
const starts_module = @import("starts.zig");
const ohms_min = @import("passive.zig").ohms_min;
const templates = @import("reader").template;
const Builder = core.circuit.Builder;
const Circuit = core.circuit.Circuit;
const Elaborator = elaborate.Elaborator;
const NodeId = core.circuit.NodeId;
const Code = @import("reader").notes.Code;
const joins = @import("joining.zig");
const ladders_module = @import("ladder.zig");
const naming = @import("naming.zig");
const Notes = @import("reader").notes.Notes;
const Place = @import("reader").cursor.Place;
const Port = @import("ports.zig").Port;
const Reached = @import("reached.zig").Reached;
const Source = @import("source.zig").Source;
const Stand = starts_module.Stand;
const Variant = elaborate.Variant;
const Error = Notes.Error;

/// Before the name of a node the deck does not have, which no deck can write:
/// the control of a current source, and where the current of a source is felt.
pub const hidden = 1;

/// The circuit, and what the deck calls its parts. The lists and names live
/// as long as the job.
pub const Built = struct {
    circuit: Circuit,
    names: naming.Names,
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
    /// What the `.ic` and `.nodeset` cards of its calls say.
    stands: []const Stand,
    /// The sources that are ports, as they were placed.
    ports: []const Port,
    /// How many of its elements an option put at its nodes.
    shunts: usize,
    /// Per card of the reader its row of `Circuit.parts`; `none` for one that no element has.
    card_parts: []const u32,
    /// The batch of its coils, their first field the henries.
    coil_batch: ?u32,
};

/// A device turns where `node` rises through `volts`, and back once it has fallen `band` below. `start`: what a
/// transient without an operating point starts the node at.
pub const Turn = struct { node: NodeId, volts: f64, band: f64 = 0, start: f64 = 0 };

/// A capacitor that starts with `volts` between its nodes.
pub const Charge = struct { ends: [2]NodeId, volts: f64, farads: f64 };

/// An unknown of the circuit that starts at `value`: a coil's current, or the node that stands for one.
pub const Flow = struct { unknown: core.UnknownId, value: f64 };

/// What a body's elements are put into, and where it stands: for the files that put some of them.
pub const Placer = struct {
    arena: Allocator,
    elaborator: *const Elaborator,
    extents: []const extents_of.Extent,
    builder: *Builder,
    cards: []const engine.ProductionCard,
    coil: ?engine.Card(.lrs),
    line: ?engine.Card(.line),
    globals: []NodeId,
    touched: []const bool,
    /// The nodes handed to the calls that are open, the innermost last.
    ports: std.ArrayList(NodeId) = .empty,
    /// The path of the call at hand in small letters, a point after each name; behind it the name `inPath` made last.
    path: std.ArrayList(u8) = .empty,
    sources: std.ArrayList(naming.Named) = .empty,
    signals: std.ArrayList(Source) = .empty,
    /// The names of the passive elements, where the settings ask for them.
    resistors: std.ArrayList([]const u8) = .empty,
    shares: std.ArrayList(f64) = .empty,
    grounded: std.ArrayList([]const u8) = .empty,
    coupling: std.ArrayList([]const u8) = .empty,
    /// Per card the names of its elements, and last the coils', the lines' and the shunts'.
    lists: []std.ArrayList([]const u8) = &.{},
    parted: bool = false,
    turns: std.ArrayList(Turn) = .empty,
    charges: std.ArrayList(Charge) = .empty,
    flows: std.ArrayList(Flow) = .empty,
    begun: std.ArrayList(Begun) = .empty,
    stands: std.ArrayList(Stand) = .empty,
    /// Of the body at hand, per coupled coil what stands before it.
    wires: std.ArrayList(Wire) = .empty,
    impedances: std.ArrayList(Port) = .empty,
    /// Of the body at hand, the node of each row of `Variant.inner`.
    inner: std.ArrayList(NodeId) = .empty,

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

        try placer.inner.resize(placer.arena, variant.inner.len);
        for (placer.inner.items, variant.inner, 0..) |*node, one, nth| node.* = try placer.marked(one.place, nth);
        for (placer.inner.items, variant.inner) |node, one| if (one.letter == 0) {
            try placer.putFormula(one.placed, .{ node, core.circuit.ground }, nodes, one.place);
            try placer.hide(one.placed.card);
        };

        // Asked once a body: for each of a million elements it was 2% of reading them.
        const noted = Reached.behind(&placer.elaborator.evaluator);
        const resistors = template.of('r');
        for (resistors.node, variant.values[0], resistors.place, 0..) |at, ohms, place, which| {
            const a, const b = nodes.pair(at);
            if (variant.carried[0].len != 0 and try placer.carries(variant.carried[0], which, .{ a, b }, nodes, place)) continue;
            if (a == b) continue; // no current ever flows in it
            // ngspice takes a smaller one for this.
            const least = if (@abs(ohms) < ohms_min) ohms_min else ohms;
            if (!(least > 0) or !std.math.isFinite(least)) {
                try placer.fault(.unsupported, place, "{e} ohms: the engine takes a positive resistance", .{ohms});
            } else {
                placer.builder.resistor(a, b, least);
                // One of the least is not as large as its card says.
                if (noted) |list| if (least == ohms) try list.toSpot(&variant.values[0][which], .resistors, placer.builder.resistors.len());
                if (!placer.elaborator.settings.names) continue;
                try placer.resistors.append(placer.elaborator.kept, try placer.nameAt(place));
                try placer.shares.append(placer.elaborator.kept, if (variant.shares.len > 0) variant.shares[which] else 1);
            }
        }
        const capacitors = template.of('c');
        for (capacitors.node, variant.values[1], capacitors.place, 0..) |at, farads, place, which| {
            const a, const b = nodes.pair(at);
            if (variant.carried[1].len != 0 and try placer.carries(variant.carried[1], which, .{ a, b }, nodes, place)) continue;
            if (a == b) continue;
            if (!std.math.isFinite(farads)) try placer.fault(.value, place, "{e} farads", .{farads});
            placer.builder.capacitor(a, b, farads);
            const is_grounded = a == core.circuit.ground or b == core.circuit.ground;
            if (noted) |list| try list.toSpot(&variant.values[1][which], if (is_grounded) .grounded else .coupling, if (is_grounded) placer.builder.grounded.len() else placer.builder.coupling.len());
            if (!placer.elaborator.settings.names) continue;
            const names_of = if (is_grounded) &placer.grounded else &placer.coupling;
            try names_of.append(placer.elaborator.kept, try placer.nameAt(place));
        }
        const coils = template.of('l');
        const coupled = &variant.coupled;
        try placer.wires.resize(placer.arena, coupled.count);
        for (coils.node, variant.values[2], coils.place, 0..) |at, henries, place, which| {
            const rank = if (coupled.count > 0) coupled.ranks[which] else outlines.none;
            // One of no henries is a wire whose current is known; coupled to another it has no ratio to it.
            if (!(henries >= 0) or (henries == 0 and rank != outlines.none) or !std.math.isFinite(henries)) {
                try placer.fault(.value, place, "{e} henries: a coil has an inductance above zero, or of zero where no K names it", .{henries});
            }
            var ends = nodes.pair(at);
            ends[1] = try placer.metered(variant, 'l', which, ends[1]);
            if (rank != outlines.none) {
                placer.wires.items[rank] = try coupling_module.putWire(placer, ends, place, coupled);
                ends[0] = placer.wires.items[rank].behind;
            }
            placer.coil.?.instance(placer.builder, ends, .{ .l = henries, .rs = 0 });
            // What couples two coils hangs on both.
            if (noted) |list| if (rank == outlines.none) try list.toSpot(&variant.values[2][which], .coils, placer.lists[placer.cards.len].items.len + 1);
            // The current of a coupled coil is its wire's, what the coil in it carries no one's.
            const name = try placer.nameAt(place);
            try placer.lists[placer.cards.len].append(placer.elaborator.kept, if (rank == outlines.none) name else try placer.elaborator.kept.print("{c}{s}", .{ hidden, name }));
        }
        for (coupled.shares) |share| {
            const wire, const volts = .{ placer.wires.items[share.coil], placer.wires.items[share.other].volts };
            const ends: [2]NodeId = if (share.amount > 0) .{ wire.minus, wire.behind } else .{ wire.behind, wire.minus };
            try placer.device(.{ .card = coupled.source, .parallel = @abs(share.amount) * coupled.scale() }, &.{ ends[0], ends[1], volts, core.circuit.ground }, wire.place, false);
        }
        try starts_module.put(placer, variant, nodes);
        const ladders = template.of('u');
        for (ladders.node, ladders.tail, ladders.place) |at, tail, place| try ladders_module.put(placer, variant.ladders[tail], .{ nodes.of(at), nodes.of(at + 1) }, nodes.of(at + 2), place);
        for (line_module.letters, variant.lines) |letter, made| {
            const lines = template.of(letter);
            for (lines.node, lines.tail, lines.place) |at, tail, place| {
                placer.line.?.instance(placer.builder, nodes.pair(at) ++ nodes.pair(at + 2), made[tail]);
                try placer.lists[placer.cards.len + 1].append(placer.elaborator.kept, try placer.nameAt(place));
            }
        }
        try placer.putSources(variant, nodes);
        for (elaborate.device_letters) |letter| if (template.of(letter).place.len != 0) try placer.putDevices(variant, letter, nodes);

        const calls = template.of('x');
        for (calls.node, calls.tail, calls.place) |at, tail, place| {
            const called = variant.calls[tail];
            const held = placer.ports.items.len;
            for (placer.extents[called].ports, 0..) |_, port| try placer.ports.append(placer.arena, nodes.of(@intCast(at + port)));
            const above = placer.path.items.len;
            placer.path.items.len = (try placer.inPath(files.wordAt(place))).len;
            try placer.path.append(placer.arena, '.');
            try placer.put(called, held);
            placer.path.shrinkRetainingCapacity(above);
            placer.ports.shrinkRetainingCapacity(held);
        }
        try starts_module.stand(placer, variant, nodes);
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
        var followers: []const behaviour.Follower = if (rows.place.len > 0) try behaviour.followersOf(placer.arena, variant) else &.{};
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
            // They stand in line behind it.
            while (followers.len > 0 and followers[0].placed.sensed == row) : (followers = followers[1..]) {
                const one = followers[0];
                const felt = try placer.own(one.place);
                const a, const b = .{ nodes.of(one.node), try placer.metered(variant, one.letter, one.row, nodes.of(one.node + 1)) };
                if (one.letter == 'w') try placer.putSwitch(one.placed, .{ a, b }, .{ felt, minus }, one.place) else try placer.device(one.placed, &.{ a, b, felt, minus }, one.place, one.letter == 'h');
                minus = felt;
            }
            try placer.putSource(source, plus, try placer.metered(variant, 'v', row, minus), .{ .name = try placer.nameAt(place), .place = place, .drives = false, .ends = nodes.pair(at) });
            if (Reached.behind(&placer.elaborator.evaluator)) |list| try list.toSpot(&variant.sources[row], .sources, placer.sources.items.len);
        }
        const currents = variant.template.of('i');
        for (currents.node, variant.currents, variant.drivers, currents.place, 0..) |at, source, driver, place, row| {
            const control = try placer.own(place);
            const a, const b = nodes.pair(at);
            try placer.device(driver, &.{ a, b, control, ground }, place, false);
            try placer.putSource(source, control, ground, .{ .name = try placer.nameAt(place), .place = place, .drives = true, .ends = .{ a, b } });
            if (Reached.behind(&placer.elaborator.evaluator)) |list| try list.toSpot(&variant.currents[row], .sources, placer.sources.items.len);
        }
    }

    fn putSource(placer: *Placer, source: Source, plus: NodeId, minus: NodeId, named: naming.Named) Error!void {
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
        placer.sources.appendAssumeCapacity(named);
        placer.signals.appendAssumeCapacity(source);
    }

    /// A node of the reader's own for the element at `place`.
    pub fn own(placer: *Placer, place: Place) Allocator.Error!NodeId {
        return placer.builder.node(try placer.arena.print("{c}{s}", .{ hidden, try placer.inPath(placer.elaborator.outline.files.wordAt(place)) }));
    }

    fn putDevices(placer: *Placer, variant: *const Variant, letter: u8, nodes: Nodes) Error!void {
        const rows = variant.template.of(letter);
        for (rows.node, rows.tail, rows.place, 0..) |at, tail, place, row| {
            const placed = variant.devices[letter - 'a'][tail];
            if (placed.sensed != outlines.none) continue; // placed with the source it follows
            if (placed.is_formula) {
                try placer.putFormula(placed, .{ nodes.of(at), try placer.metered(variant, letter, row, nodes.of(at + 1)) }, nodes, place);
                continue;
            }
            // A card's nodes past the terminals of its model are ground; a terminal past those of its card is a temperature,
            // ground too where the card does not heat itself, or a port of a deck's own module that nothing else is at.
            const count = extents_of.terminalsOf(placer.elaborator, placed);
            var terminals: [engine.contract.unknowns_max]NodeId = undefined;
            const written = @min(count, extents_of.writtenOf(placer.elaborator, letter, placed));
            for (terminals[0..written], 0..) |*terminal, node| terminal.* = nodes.of(@intCast(at + node));
            if (letter == 'e') terminals[1] = try placer.metered(variant, letter, row, terminals[1]);
            for (terminals[written..count], written..) |*terminal, nth| terminal.* = if (placer.cards[placed.card].grounded >> @intCast(nth) & 1 == 1) core.circuit.ground else if (nth == written) try placer.own(place) else try placer.marked(place, nth);
            // An N may name it all the same: ngspice leaves such a node to the others on it.
            if (letter == 'n') {
                try @import("modules.zig").refuseTied(placer, placed, terminals[0..count], place);
                const is_named = terminals[count - 1] != core.circuit.ground;
                placer.cards[placed.card].tie(terminals[0..count]);
                if (is_named and terminals[count - 1] == core.circuit.ground) for (models.cold_readers) |kind| if (std.mem.eql(u8, kind, engine.nameOf(placer.cards[placed.card].kind)))
                    try placer.fault(.unsupported, place, "a card of {s} without self-heating takes its temperature from the node it names in ngspice, and here it cannot: write 0 for that node, or heat the card by 'shmod' and 'rth0'", .{kind});
            }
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

    /// Puts the card that stands for a resistor or a capacitor, or beside it, where `carried`, which is not empty, has one; whether it stands for it.
    fn carries(placer: *Placer, carried: []const elaborate.Placed, row: usize, ends: [2]NodeId, nodes: Nodes, place: Place) Error!bool {
        if (carried[row].card == outlines.none) return false;
        // No current ever flows between a node and itself.
        const placed = carried[row];
        if (placed.is_formula) try placer.putFormula(placed, ends, nodes, place) else try placer.device(placed, (&[4]NodeId{ ends[0], ends[1], ends[0], ends[1] })[0..engine.layoutOf(placer.elaborator.cards.rows.items[placed.card].model.kind.?).terminal_count], place, false);
        return !placed.is_beside;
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

    /// Where element `row` of `letter` ends that would end at `minus`: behind an ammeter, if a formula follows its current.
    fn metered(placer: *Placer, variant: *const Variant, letter: u8, row: usize, minus: NodeId) Error!NodeId {
        for (variant.inner, placer.inner.items, 0..) |one, volts, nth| if (one.letter == letter and one.row == row) {
            const felt = try placer.marked(one.place, variant.inner.len + nth);
            try placer.device(one.placed, &.{ volts, core.circuit.ground, felt, minus }, one.place, true);
            try placer.hide(one.placed.card);
            return felt;
        };
        return minus;
    }

    /// The `nth` of the nodes of the reader's own that formulas want in a body, for the element at `place`.
    fn marked(placer: *Placer, place: Place, nth: usize) Allocator.Error!NodeId {
        return placer.builder.node(try placer.arena.print("{c}{s}#{d:0>5}", .{ hidden, try placer.inPath(placer.elaborator.outline.files.wordAt(place)), nth }));
    }

    /// Marks the last element of card `card` as the reader's own: no result names it.
    fn hide(placer: *Placer, card: u32) Allocator.Error!void {
        const name = &placer.lists[card].items[placer.lists[card].items.len - 1];
        name.* = try placer.elaborator.kept.print("{c}{s}", .{ hidden, name.* });
    }

    /// One element of a card; `named`: a result names a current of it.
    pub fn device(placer: *Placer, placed: elaborate.Placed, terminals: []const NodeId, place: Place, named: bool) Error!void {
        // A module of the deck's own that stops a run is told by its element.
        if (named or placer.elaborator.settings.names or engine.isBrought(placer.cards[placed.card].kind)) try placer.lists[placed.card].append(placer.elaborator.kept, try placer.nameAt(place));
        // The number of devices is the one value an element has beside its card.
        const several = [1]engine.Parameter{.{ .name = "mfactor", .value = placed.parallel }};
        placer.cards[placed.card].instance(placer.builder, terminals, several[0..@intFromBool(placed.parallel != 1)]) catch |err|
            try placer.fault(.card, place, "the engine refuses m={d}: {t}", .{ placed.parallel, err });
    }

    /// `name` after the path of the call, in small letters. Valid until the next.
    pub fn inPath(placer: *Placer, name: []const u8) Allocator.Error![]const u8 {
        const above = placer.path.items.len;
        try placer.path.appendSlice(placer.arena, name);
        const whole = placer.path.items;
        _ = std.ascii.lowerString(whole[above..], whole[above..]);
        // Not `shrinkRetainingCapacity`, which writes over the name in a checked build.
        placer.path.items.len = above;
        return whole;
    }

    /// The name of the element at `place`, its path before it, kept.
    pub fn nameAt(placer: *Placer, place: Place) Allocator.Error![]const u8 {
        return placer.elaborator.kept.dupe(u8, try placer.inPath(placer.elaborator.outline.files.wordAt(place)));
    }

    pub fn fault(placer: *Placer, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Allocator.Error!void {
        return placer.elaborator.evaluator.notes.fault(&placer.elaborator.outline.files, code, place, format, arguments);
    }
};

/// The nodes of one call as the circuit numbers them.
pub const Nodes = struct {
    placer: *const Placer,
    template: *const templates.Template,
    ranks: []const u32,
    first: u32,
    base: usize,

    /// Node `at` of the template's list.
    pub inline fn of(nodes: Nodes, at: u32) NodeId {
        return nodes.numbered(nodes.template.nodes[at]);
    }

    /// The node that the template numbers `node`.
    pub inline fn numbered(nodes: Nodes, node: u32) NodeId {
        if (node < templates.inner_bit) {
            const rank = if (nodes.ranks.len == 0) node else nodes.ranks[node];
            // A call may name a node nothing touches; nothing inside asks for it either.
            return if (rank == outlines.none) core.circuit.ground else .from(nodes.first + rank);
        }
        if (node == templates.ground) return core.circuit.ground;
        if (node & ~(templates.inner_bit - 1) == templates.inner_bit) return nodes.placer.inner.items[node & ~templates.inner_bit];
        if (node & templates.global_bit != 0) return nodes.placer.globals[node & ~templates.global_bit];
        const port = nodes.base + (node & ~templates.port_bit);
        assert(port < nodes.placer.ports.items.len);
        return nodes.placer.ports.items[port];
    }

    pub inline fn pair(nodes: Nodes, at: u32) [2]NodeId {
        return .{ nodes.of(at), nodes.of(at + 1) };
    }
};

/// What stands before a coupled coil; `instance` is the wire's own among those of its card.
pub const Wire = struct { behind: NodeId, volts: NodeId, minus: NodeId, place: Place, instance: u32 };

/// `Flow` before the circuit stands: instance `instance` of list `list`.
const Begun = struct { list: u32, instance: u32, amperes: f64 };

const Sizes = struct { resistors: u64 = 0, capacitors: u64 = 0, coils: u64 = 0, lines: u64 = 0, sources: u64 = 0, waveforms: u64 = 0 };

/// The most bytes of a global node's name.
const global_bytes = 16;

/// Builds the circuit of an elaborator that has run. The caller owns the
/// circuit, which takes the elaborator's cards, and must `deinit` it. Errors: `Refused` where a value or a node is
/// none the engine takes, `OutOfMemory`.
pub fn build(gpa: Allocator, elaborator: *Elaborator) Error!Built {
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
    const settings = &elaborator.settings;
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
        for (variant.inner) |one| counts[one.placed.card] += times;
        if (variant.coupled.count > 0) {
            counts[variant.coupled.wire] += times * variant.coupled.count;
            counts[variant.coupled.source] += times * (variant.coupled.shares.len + if (variant.coupled.is_tight) 0 else variant.coupled.count);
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
        for (line_module.letters) |letter| sizes.lines += times * variant.template.of(letter).place.len;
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
    var batches: u64 = @as(u64, @intFromBool(sizes.coils > 0)) + @intFromBool(sizes.lines > 0) + @intFromBool(elaborator.shunt != outlines.none);
    for (counts) |count| batches += @intFromBool(count > 0);

    var builder: Builder = try .init(gpa, .{
        .nodes = try fit(node_count),
        .name_bytes = try fit(name_bytes),
        .voltage_sources = try fit(sizes.sources),
        .waveform_values = try fit(sizes.waveforms),
        .resistors = try fit(sizes.resistors + if (settings.shunt > 0) node_count else 0),
        .capacitors = try fit(sizes.capacitors + if (settings.shunt_farads > 0) node_count else 0),
        .batches = try fit(batches),
    });
    errdefer builder.deinit();
    builder.adopt(&elaborator.cards.words);
    const cards = try gpa.alloc(engine.ProductionCard, counts.len);
    defer gpa.free(cards);
    const joining = try joins.of(arena, elaborator.cards.rows.items, counts);
    // Asked for only where a card is put together in it.
    const room = if (elaborator.cards.holds) try gpa.create([core.circuit.held_words_max]f64) else undefined;
    defer if (elaborator.cards.holds) gpa.destroy(room);
    for (elaborator.cards.rows.items, counts, joining.of, cards) |*card, count, group, *made| {
        if (count == 0) continue;
        const joint = if (group == outlines.none) null else &joining.groups[group];
        made.* = try engine.productionCardAmong(&builder, card.model.kind.?, card.whole(room), try fit(count), if (joint) |own| .{ .joint = &own.joint, .instance_count = own.instances, .held = .{ .card = card.words, .moved = card.moved } } else null);
    }
    var placer: Placer = .{
        .arena = arena,
        .elaborator = elaborator,
        .extents = extents,
        .builder = &builder,
        .cards = cards,
        .coil = if (sizes.coils > 0) try engine.card(&builder, .lrs, .{}, try fit(sizes.coils)) else null,
        .line = if (sizes.lines > 0) try engine.card(&builder, .line, .{}, try fit(sizes.lines)) else null,
        .globals = globals,
        .touched = touched,
    };
    const kept = elaborator.kept;
    try placer.sources.ensureTotalCapacity(kept, @intCast(sizes.sources));
    try placer.signals.ensureTotalCapacity(kept, @intCast(sizes.sources));
    placer.lists = try gpa.alloc(std.ArrayList([]const u8), counts.len + 3);
    defer gpa.free(placer.lists);
    @memset(placer.lists, .empty);
    try placer.put(top, 0);
    // The option's elements, at each node the deck has. A table is filled whole, so the shunts' is opened once these are known.
    var written: u32 = 0;
    for (builder.name_starts[0..builder.node_count]) |start| written += @intFromBool(builder.name_bytes[start] != hidden);
    const shunt = if (elaborator.shunt == outlines.none) null else opened: {
        const row = &elaborator.cards.rows.items[elaborator.shunt];
        try placer.lists[counts.len + 2].appendNTimes(kept, &.{hidden}, written);
        break :opened try engine.productionCard(&builder, row.model.kind.?, row.whole(room), written);
    };
    for (0..builder.node_count) |node| {
        if (builder.name_bytes[builder.name_starts[node]] == hidden) continue;
        const ends = [2]NodeId{ .from(node), core.circuit.ground };
        if (shunt) |card| {
            card.instance(&builder, &(ends ++ ends), &.{}) catch |err| return notes.refuse(files, .card, elaborator.outline.scopes.items[0].place, "the engine refuses a shunt: {t}", .{err});
        } else if (settings.shunt > 0) builder.resistor(ends[0], ends[1], 1 / settings.shunt);
        if (settings.shunt_farads > 0) builder.capacitor(ends[0], ends[1], settings.shunt_farads);
    }
    try notes.settled();
    var circuit = try builder.finish();
    errdefer circuit.deinit();
    circuit.kelvin = settings.temperature - elaborate.absolute_zero;
    const part_of = try arena.alloc(usize, placer.lists.len);
    const devices = try joins.named(kept, &circuit, counts, .{ sizes.coils > 0, sizes.lines > 0, shunt != null }, placer.lists, part_of);
    const card_parts = try kept.alloc(u32, counts.len);
    for (card_parts, counts, part_of[0..counts.len]) |*row, count, part| row.* = if (count > 0) @intCast(part) else outlines.none;
    for (placer.begun.items) |begun| {
        const part = circuit.parts[part_of[begun.list]];
        const batch = circuit.batches[part.batch];
        // A coil and an ammeter have one unknown beside their nodes: the current.
        try placer.flows.append(kept, .{ .unknown = batch.unknownOf(batch.terminal_count, part.first + begun.instance), .value = begun.amperes });
    }
    return .{ .circuit = circuit, .signals = placer.signals.items, .parted = placer.parted, .turns = placer.turns.items, .charges = placer.charges.items, .flows = placer.flows.items, .stands = placer.stands.items, .ports = placer.impedances.items, .card_parts = card_parts, .coil_batch = if (sizes.coils > 0) circuit.parts[part_of[counts.len]].batch else null, .shunts = written * (@as(usize, @intFromBool(settings.shunt > 0)) + @intFromBool(settings.shunt_farads > 0)), .names = .{
        .sources = placer.sources.items,
        .resistors = placer.resistors.items,
        .shares = placer.shares.items,
        .grounded = placer.grounded.items,
        .coupling = placer.coupling.items,
        .devices = devices,
        .has_shunts = settings.shunt > 0 or settings.shunt_farads > 0,
    } };
}

// ---- private ----

/// `count` as the engine numbers things.
fn fit(count: u64) error{OutOfMemory}!u32 {
    return std.math.cast(u32, count) orelse error.OutOfMemory;
}
