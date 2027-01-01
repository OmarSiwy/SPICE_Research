//! What a body's formulas follow inside its calls: a node, `v(x1.n)`, or the current of an element, `i(v.x1.v2)`. The rows of
//! `Variant.inner` that name such in; their nodes in the circuit out. A call's nodes have numbers once it is placed, so a body that
//! looks into one places its calls before its own elements; and the ammeter of a current stands beside an element of another body, whose
//! variant many calls share, so the placer has it at hand while it goes through them.
//! Cites: ngspice 47 `frontend/subckt.c` (the names inside a call: `x1.n`, `v.x1.v2`); ESpice `docs/learn/subcircuits.md`.
//!
//! Contents:
//! - `pub const Watched = struct`: an element whose current is asked for.
//! - `pub fn isAsked(variant: *const Variant) bool`
//! - `pub fn watch(placer: *Placer, variant: *const Variant) Allocator.Error!void`
//! - `pub fn metered(placer: *Placer, place: Place, minus: NodeId) Notes.Error!NodeId`
//! - `pub fn tellShared(elaborator: *Elaborator, variant: *const Variant, name: []const u8, place: Place) Allocator.Error!void`
//! - `pub fn nodeOf(placer: *Placer, one: Inner, first: u32, watched: []const Watched) Allocator.Error!NodeId`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const names = @import("reader").names;
const Elaborator = @import("elaborate.zig").Elaborator;
const Inner = @import("elaborate.zig").Inner;
const Key = names.Key;
const NodeId = core.circuit.NodeId;
const Notes = @import("reader").notes.Notes;
const Place = @import("reader").cursor.Place;
const Placed = @import("elaborate.zig").Placed;
const Placer = @import("place.zig").Placer;
const Variant = @import("elaborate.zig").Variant;

/// The element `called` by its path from the body that `above` bytes of the path lead to. `volts` is to be its amperes, by the H `placed`
/// that senses between `felt` and where the element would end; `is_met`: it stands there.
pub const Watched = struct { called: Key, above: usize, volts: NodeId, felt: NodeId, placed: Placed, place: Place, is_met: bool = false };

/// Whether a formula of the body follows what stands inside a call.
pub fn isAsked(variant: *const Variant) bool {
    return for (variant.inner) |one| {
        if (one.inside != 0) break true;
    } else false;
}

/// Before the calls of `variant` are placed: has the placer look for each element inside them whose current a formula follows.
pub fn watch(placer: *Placer, variant: *const Variant) Allocator.Error!void {
    for (variant.inner, 0..) |one, nth| if (one.inside != 0 and one.letter != 0) try placer.watched.append(placer.arena, .{
        .called = one.inside,
        .above = placer.path.items.len,
        .volts = try placer.marked(one.place, nth),
        .felt = try placer.marked(one.place, variant.inner.len + nth),
        .placed = one.placed,
        .place = one.place,
    });
}

/// Where the element at `place` of the body at hand ends that would end at `minus`: behind an ammeter for each formula outside that follows
/// its current.
pub fn metered(placer: *Placer, place: Place, minus: NodeId) Notes.Error!NodeId {
    var end = minus;
    const word = placer.elaborator.outline.files.wordAt(place);
    for (placer.watched.items) |*one| {
        const name = (try placer.inPath(word))[one.above..];
        const lettered = try placer.arena.print("{c}.{s}", .{ word[0], name });
        if (names.of(name) != one.called and names.of(lettered) != one.called) continue;
        try placer.device(one.placed, &.{ one.volts, core.circuit.ground, one.felt, end }, one.place, true);
        try placer.hide(one.placed.card);
        one.is_met = true;
        end = one.felt;
    }
    return end;
}

/// The node of `one`, of the body at hand, whose nodes and those of its calls are numbered from `first` on; `watched` is what it had looked
/// for. Ground, and told, where there is none.
pub fn nodeOf(placer: *Placer, one: Inner, first: u32, watched: []const Watched) Allocator.Error!NodeId {
    if (one.letter != 0) {
        for (watched) |known| if (known.called == one.inside) {
            if (known.is_met) return known.volts;
            break;
        };
        try placer.fault(.unknown, one.place, "its formula follows the current of '{s}', and no V, E, H, L or B inside a call of this body is called so", .{spelledAt(placer, one)});
        return core.circuit.ground;
    }
    // ponytail: all nodes behind the body's first, a name at a time; a table of their names if a body ever asks for hundreds.
    const builder = placer.builder;
    for (first..builder.node_count) |node| {
        const name = builder.name_bytes[builder.name_starts[node]..builder.name_starts[node + 1]];
        if (name.len > placer.path.items.len and names.of(name[placer.path.items.len..]) == one.inside) return .from(node);
    }
    try placer.fault(.unknown, one.place, "its formula follows '{s}', and no call of this body has a node of this name; those that a subcircuit's card lists are its caller's", .{spelledAt(placer, one)});
    return core.circuit.ground;
}

/// Refuses a node `name` of the body of `variant`, at `place`, that is one inside a call: ngspice and ESpice have one node for the two.
pub fn tellShared(elaborator: *Elaborator, variant: *const Variant, name: []const u8, place: Place) Allocator.Error!void {
    if (!try holds(elaborator, variant, name)) return;
    try elaborator.evaluator.notes.fault(&elaborator.outline.files, .unsupported, place, "'{s}' is a node inside a call, and an element outside of it at one is not built: list it on the .subckt, or follow it by a formula", .{name});
}

// ---- private ----

/// Whether `name`, a path from the body of `variant`, is a node of a body it calls.
fn holds(elaborator: *Elaborator, variant: *const Variant, name: []const u8) Allocator.Error!bool {
    var body = variant;
    var left = name;
    while (std.mem.findScalar(u8, left, '.')) |point| {
        if (point == 0 or point + 1 == left.len) return false;
        const row = try elaborator.rowOf(body.template, 'x', names.of(left[0..point])) orelse return false;
        body = &elaborator.variants.items[body.calls[body.template.of('x').tail[row]]];
        left = left[point + 1 ..];
        if (body.template.fixedOf(elaborator.outline, names.of(left)) == null and try elaborator.rowOf(body.template, null, names.of(left)) != null) return true;
    }
    return false;
}

/// What `one` follows, as its card writes it: the key of a long name does not say.
fn spelledAt(placer: *const Placer, one: Inner) []const u8 {
    var cursor = placer.elaborator.outline.files.at(one.place);
    while (cursor.peek() != 0) {
        const start = cursor.at;
        while (std.ascii.isAlphanumeric(cursor.text[cursor.at]) or std.mem.findScalar(u8, "._#!$[]", cursor.text[cursor.at]) != null) cursor.at += 1;
        if (cursor.at == start) cursor.at += 1 else if (names.of(cursor.text[start..cursor.at]) == one.inside) return cursor.text[start..cursor.at];
    }
    return "a name inside a call";
}
