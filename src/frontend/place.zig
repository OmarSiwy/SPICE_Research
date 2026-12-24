//! The circuit of a deck: its variants in; the core's circuit out, every
//! call put in place. A body is walked once per call of it and nothing of it
//! is read again: a node of its own is the first number of the call plus its
//! rank in the body, so no name is looked up. Sizes come first, from the
//! variants alone, and the builder is filled without growing.
//! A node that no element touches is none: ngspice makes a node when a
//! device takes it, and the core refuses one that nothing holds.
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
//! - `pub fn build(gpa: Allocator, elaborator: *const Elaborator) Notes.Error!Built`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const engine = @import("device");
const elaborate = @import("elaborate.zig");
const names = @import("names.zig");
const outlines = @import("outline.zig");
const templates = @import("template.zig");
const Builder = core.circuit.Builder;
const Circuit = core.circuit.Circuit;
const Elaborator = elaborate.Elaborator;
const NodeId = core.circuit.NodeId;
const Code = @import("notes.zig").Code;
const Notes = @import("notes.zig").Notes;
const Place = @import("cursor.zig").Place;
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
    /// The nodes whose volts a formula gives.
    given: []const NodeId,
};

/// A device turns where `node` rises through `volts`, and back once it has fallen `band` below. `start`: what a
/// transient without an operating point starts the node at.
pub const Turn = struct { node: NodeId, volts: f64, band: f64 = 0, start: f64 = 0 };

/// What placing a variant once takes, all it calls included.
const Extent = struct {
    times: u64 = 0,
    nodes: u64 = 0,
    /// The bytes of its nodes' names, the path before them not counted.
    bytes: u64 = 0,
    /// Its own nodes that an element touches, and per own node its rank among
    /// them; empty where every one is.
    own: u32 = 0,
    ranks: []const u32 = &.{},
    /// Which of its ports an element inside touches.
    ports: []const bool = &.{},
};

const Sizes = struct { resistors: u64 = 0, capacitors: u64 = 0, coils: u64 = 0, sources: u64 = 0, waveforms: u64 = 0 };

const Marks = struct {
    own: []u32,
    ports: []bool,
    globals: []bool,

    fn touch(marks: *Marks, node: u32) void {
        if (node == templates.ground) return;
        if (node & templates.global_bit != 0) {
            marks.globals[node & ~templates.global_bit] = true;
        } else if (node & templates.port_bit != 0) {
            marks.ports[node & ~templates.port_bit] = true;
        } else if (marks.own.len != 0) marks.own[node] = 1;
    }
};

const Placer = struct {
    arena: Allocator,
    elaborator: *const Elaborator,
    extents: []const Extent,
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
    given: std.ArrayList(NodeId) = .empty,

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
        for (coils.node, variant.values[2], coils.place) |at, henries, place| {
            if (!(henries > 0) or !std.math.isFinite(henries)) try placer.fault(.value, place, "{e} henries: the engine takes a positive inductance", .{henries});
            placer.coil.?.instance(placer.builder, nodes.pair(at), .{ .l = henries, .rs = 0 });
            try placer.lists[placer.lists.len - 1].append(placer.elaborator.kept, try placer.nameAt(place));
        }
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
            const plus, var minus = nodes.pair(at);
            if (plus == minus) {
                try placer.fault(.value, place, "both ends of this source are one node", .{});
                continue;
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
            // A card's nodes past the terminals of its model are ground; a terminal past those of its card is a temperature.
            const count = terminalsOf(placer.elaborator, placed);
            var terminals: [5]NodeId = undefined;
            const written = @min(count, templates.references(letter));
            for (terminals[0..written], 0..) |*terminal, node| terminal.* = nodes.of(@intCast(at + node));
            if (count > written) terminals[written] = try placer.own(place);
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
        const gives_volts = layout.unknown_count > layout.terminal_count;
        if (gives_volts) try placer.given.appendSlice(placer.elaborator.kept, &ends);
        try placer.device(placed, &terminals, place, gives_volts);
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
        return nodes.placer.ports.items[nodes.base + (node & ~templates.port_bit)];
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
    const extents = try gpa.alloc(Extent, variants.len);
    defer gpa.free(extents);
    @memset(extents, .{});
    const globals = try arena.alloc(NodeId, elaborator.outline.globals.items.len);
    const touched = try gpa.alloc(bool, globals.len);
    defer gpa.free(touched);
    @memset(touched, false);
    for (order) |row| extents[row] = try measure(arena, elaborator, &variants[row], extents, touched);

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
    var opened: usize = 0;
    for (placer.lists, 0..) |list, card| {
        const is = if (card < counts.len) counts[card] > 0 else sizes.coils > 0;
        if (is) devices[opened] = list.items;
        opened += @intFromBool(is);
    }
    assert(opened == devices.len);
    return .{ .circuit = circuit, .signals = placer.signals.items, .parted = placer.parted, .turns = placer.turns.items, .given = placer.given.items, .names = .{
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

/// The extent of `variant`, those of the variants it calls being known.
fn measure(arena: Allocator, elaborator: *const Elaborator, variant: *const Variant, extents: []const Extent, touched: []bool) Allocator.Error!Extent {
    const template = variant.template;
    const files = &elaborator.outline.files;
    const calls = template.of('x');
    const named = template.named.len;
    const ports = try arena.alloc(bool, portsOf(variant));
    @memset(ports, false);
    // With no call every node a card names is touched by it.
    const own = try arena.alloc(u32, if (calls.place.len == 0) 0 else named);
    @memset(own, 0);
    var marks: Marks = .{ .own = own, .ports = ports, .globals = touched };
    // A deck of one body and no global node has nothing to look for.
    const is_plain = own.len == 0 and ports.len == 0 and touched.len == 0;
    for (template.letters, 'a'..) |rows, letter| {
        const count = templates.references(@intCast(letter));
        if (count == 0 or is_plain) continue;
        for (rows.node) |first| for (template.nodes[first..][0..count]) |node| marks.touch(node);
    }
    // A formula follows nodes that its element is not at.
    if (!is_plain) {
        for ("beg") |letter| for (variant.devices[letter - 'a']) |placed| for (placed.controls) |node| marks.touch(node);
        for (variant.carried) |list| for (list) |placed| for (placed.controls) |node| marks.touch(node);
    }
    var extent: Extent = .{};
    for (calls.node, calls.tail) |first, tail| {
        const called = &extents[variant.calls[tail]];
        for (called.ports, template.nodes[first..][0..called.ports.len]) |inside, node| if (inside) marks.touch(node);
    }
    for (calls.place, calls.tail) |place, tail| {
        const called = &extents[variant.calls[tail]];
        extent.nodes += called.nodes;
        extent.bytes += called.bytes + called.nodes * (files.wordAt(place).len + 1);
    }
    for (own) |*rank| {
        const is = rank.* != 0;
        rank.* = if (is) extent.own else outlines.none;
        extent.own += @intFromBool(is);
    }
    if (own.len == 0) extent.own = @intCast(named);
    for (0..named) |node| {
        if (own.len == 0 or own[node] != outlines.none) extent.bytes += template.spelling(files, @intCast(node)).len;
    }
    // A node of the reader's own for each current source, each current followed, each switch's control and each temperature.
    var inner: usize = 0;
    for ("ifhwws") |letter| {
        inner += template.of(letter).place.len;
        for (template.of(letter).place) |place| extent.bytes += files.wordAt(place).len + 1;
    }
    for (template.of('m').tail, template.of('m').place) |tail, place| {
        if (terminalsOf(elaborator, variant.devices['m' - 'a'][tail]) <= templates.references('m')) continue;
        inner += 1;
        extent.bytes += files.wordAt(place).len + 1;
    }
    extent.nodes += extent.own + inner;
    extent.ranks = own;
    extent.ports = ports;
    return extent;
}

/// How many terminals the model of an element has.
fn terminalsOf(elaborator: *const Elaborator, placed: elaborate.Placed) u8 {
    return engine.layoutOf(elaborator.cards.rows.items[placed.card].model.kind.?).terminal_count;
}

/// The nodes the card of the body of `variant` lists: the greatest its elements name, one more.
fn portsOf(variant: *const Variant) usize {
    if (variant.template.scope == 0) return 0;
    var count: usize = 0;
    for (variant.template.nodes) |node| {
        if (node & (templates.global_bit | templates.port_bit) == templates.port_bit) count = @max(count, (node & ~templates.port_bit) + 1);
    }
    return count;
}
