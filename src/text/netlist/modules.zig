//! The modules of Verilog-A that a deck brings, as its cards use them: a `.model` whose type is one of them in, the engine's model with its values
//! out; an `N` element of one in, its card and its nodes out. A module's names are its own: nothing of what ngspice does to the cards of its own
//! models, no second spelling, no level, no scale of a length, is done to them here.
//! Cites: ESpice `docs/using/devices.md` ("Your own Verilog-A"); ngspice 47 `osdi/osdisetup.c` for `m`, `temp` and `dtemp`.
//!
//! Contents:
//! - `pub fn modelOf(cards: *Cards, evaluator: *Evaluator, found: Found) Error!?*const Model`
//! - `pub fn elementAt(elaborator: *Elaborator, place: Place, parallel: f64, bound: *bool) Error!?Placed`
//! - `pub fn refuseTied(placer: *Placer, placed: Placed, nodes: []const NodeId, place: Place) Allocator.Error!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const device = @import("device");
const cards_module = @import("cards.zig");
const left_out = @import("left_out.zig");
const names = @import("reader").names;
const absolute_zero = @import("settings.zig").absolute_zero;
const Cards = cards_module.Cards;
const Found = cards_module.Found;
const Model = cards_module.Model;
const Cursor = @import("reader").cursor.Cursor;
const Elaborator = @import("elaborate.zig").Elaborator;
const Evaluator = @import("reader").expression.Evaluator;
const Place = @import("reader").cursor.Place;
const Placed = @import("elaborate.zig").Placed;
const Placer = @import("place.zig").Placer;
const NodeId = @import("core").circuit.NodeId;
const ground = @import("core").circuit.ground;
const Reached = @import("reached.zig").Reached;
const Error = @import("reader").notes.Notes.Error;

/// What of an `N` element is the reader's where its module has no parameter of that name: devices side by side, and its temperature.
const Own = enum { m, temp, dtemp };

/// The model that the card of `found` gives where its type is a module of the deck's own; null for any other type.
pub fn modelOf(cards: *Cards, evaluator: *Evaluator, found: Found) Error!?*const Model {
    const outline = evaluator.outline;
    if (outline.modules.count() == 0) return null;
    var cursor = outline.files.at(outline.models.items[found.row].place);
    const card = cursor.nextPlace();
    const module = outline.modules.get(cursor.name()) orelse return null;
    const caller = evaluator.enter(found.frame);
    defer evaluator.leave(caller);
    const before = evaluator.drawFor(.model, outline.models.items[found.row].name);
    defer evaluator.giveBack(before);
    const from = evaluator.notedCount();
    var list: std.ArrayList(device.Parameter) = .empty;
    var words: std.ArrayList(left_out.Worded) = .empty;
    while (cursor.item()) |item| {
        if (item.key == 0) return evaluator.refuse(.form, item.place, "a value without a name", .{});
        const name = writtenAt(outline.files.at(item.place));
        if (left_out.wordAt(evaluator, cursor)) |at| {
            try words.append(cards.arena, .{ .name = name, .at = at });
            cursor.skipUnbroken();
            continue;
        }
        try list.append(cards.arena, .{ .name = name, .value = try evaluator.value(&cursor) });
        evaluator.becomes(.{ .parameter = name }, 0);
    }
    const made = try cards.own(module.kind, 'n', list.items, card);
    if (words.items.len > 0) try left_out.tell(cards, evaluator, made, words.items);
    if (Reached.behind(evaluator)) |reached| try reached.toModel(from, made, 0);
    // One that moves is no other of the same values: its first entry is its own.
    if (made.is_moved) made.hash ^= from + 1;
    try cards.evaluated.put(cards.arena, found, made);
    return made;
}

/// The `N` element at `place`, `name nodes... model [key=value ...]`, `parallel` times over, where its model is of a module of the deck's own; null
/// where it is of another. Refuses one that names no model at all. `bound` is raised where its model is written in a body around its own.
pub fn elementAt(elaborator: *Elaborator, place: Place, parallel: f64, bound: *bool) Error!?Placed {
    const outline = elaborator.outline;
    const evaluator = &elaborator.evaluator;
    const cards = &elaborator.cards;
    const arena = elaborator.arena;
    var cursor = outline.files.behind(place, 1);
    var ahead = cursor;
    // Its nodes are those before its model's name.
    var nodes: usize = 0;
    while (true) : (nodes += 1) {
        const word = ahead.nodeName();
        if (evaluator.knowsModel(word)) break;
        if (word == 0) return elaborator.refuse(.unknown, place, "no word of this element is a .model, nor a module: '.hdl \"file.va\"' brings one in Verilog-A", .{});
    }
    if (outline.modules.count() == 0) return null;
    for (0..nodes) |_| _ = cursor.nodeName();
    while (cursor.take(')')) {}
    const named = cursor.nextPlace();
    const found = try cards.choose(evaluator, cursor.name(), null) orelse return null;
    const model = try cards.evaluate(evaluator, found);
    const kind = model.kind orelse return null;
    if (!device.isBrought(kind)) return null;
    bound.* = bound.* or (found.frame != evaluator.watched and found.frame.scope != 0);

    const from = evaluator.notedCount();
    var placed: Placed = .{ .card = 0, .parallel = parallel };
    var own_degrees: ?f64 = null;
    var warmer: f64 = 0;
    var geometry: std.ArrayList(device.Parameter) = .empty;
    while (cursor.item()) |item| {
        if (item.key == 0) return elaborator.refuse(.form, item.place, "a value without a name behind '{s}': write 'parameter=value'; its nodes stand before it", .{device.nameOf(kind)});
        const name = writtenAt(outline.files.at(item.place));
        const value = try evaluator.value(&cursor);
        if (std.meta.stringToEnum(Own, names.spelled(&item.key))) |own| if (!try cards.has(elaborator.gpa, kind, name)) {
            switch (own) {
                .m => if (value > 0) {
                    placed.parallel = value * parallel;
                } else return elaborator.refuse(.value, item.place, "m={e} devices side by side", .{value}),
                .temp => own_degrees = value,
                .dtemp => warmer = value,
            }
            continue;
        };
        evaluator.becomes(.{ .geometry = @intCast(geometry.items.len) }, 0);
        try geometry.append(arena, .{ .name = name, .value = value });
    }
    // Its own temperature leaves no room for a difference.
    const degrees = own_degrees orelse elaborator.settings.temperature + warmer;
    if (!(degrees > absolute_zero)) return elaborator.refuse(.value, place, "a temperature of {d} degrees Celsius", .{degrees});
    try elaborator.settings.tell(arena, &geometry, degrees);
    const ports = device.layoutOf(kind).terminal_count;
    if (nodes > ports) return elaborator.refuse(.unsupported, named, "{s} has {d} nodes and this element names {d}", .{ device.nameOf(kind), ports, nodes });
    const module = outline.modules.get(names.of(device.nameOf(kind)[device.Brought.mark.len..])).?;
    if (elaborator.settings.noise) if (device.tabled(kind)) |noise| return elaborator.refuse(.unsupported, named, "this program refuses it: the noise '{s}' of {s} is a table over frequency, which it does not read yet, and the whole would come out too low", .{ noise, device.nameOf(kind) });
    if (nodes < ports and module.asks_ports)
        return elaborator.refuse(.unsupported, named, "this program refuses it: {s} asks which of its {d} nodes are connected ('$port_connected'), the device that VerA writes is told that all are, and this element names {d}", .{ device.nameOf(kind), ports, nodes });
    placed.nodes = @intCast(nodes);
    placed.card = try cards.add(model, geometry.items, place);
    if (Reached.behind(evaluator)) |reached| reached.toCard(from, placed.card, geometry.items);
    return placed;
}

/// Refuses the element at `place` where its card, of a module of the deck's own, joins two of its terminals by a wire, or one with ground, and the
/// deck has different `nodes` there: the engine merges what lies within a device and no node of the circuit's, and would leave the wire out.
pub fn refuseTied(placer: *Placer, placed: Placed, nodes: []const NodeId, place: Place) Allocator.Error!void {
    const card = &placer.elaborator.cards.rows.items[placed.card];
    const kind = card.model.kind.?;
    if (!device.isBrought(kind)) return;
    var buffer: [device.contract.unknowns_max]u8 = undefined;
    const merges = device.mergesOf(kind, card.words, buffer[0..device.layoutOf(kind).unknown_count]);
    for (nodes, merges.roots[0..nodes.len], 0..) |node, root, terminal| {
        if (merges.grounded >> @intCast(terminal) & 1 == 1) {
            if (node != ground) return placer.fault(.unsupported, place, "{s} holds its node {d} at ground under this card, and this program builds no wire from there to a node of the deck: write 0 for that node", .{ device.nameOf(kind), terminal + 1 });
        } else if (node != nodes[root]) return placer.fault(.unsupported, place, "{s} joins its nodes {d} and {d} by a wire under this card, and this program builds none between two nodes of the deck: write one node for both", .{ device.nameOf(kind), root + 1, terminal + 1 });
    }
}

// ---- private ----

/// The name that `item`, where its card has `name=value`, opens with.
fn writtenAt(item: Cursor) []const u8 {
    return item.text[item.at .. std.mem.findAnyPos(u8, item.text[0..item.end], item.at, " \t\r\n=").?];
}
