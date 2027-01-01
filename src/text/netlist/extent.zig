//! How much room a deck's circuit takes, before any of it is placed: a
//! variant and the extents of those it calls in; its nodes, the bytes of
//! their names and which of its nodes an element touches out.
//! A node that no element touches is none: ngspice makes a node when a
//! device takes it, and the core refuses one that nothing holds.
//!
//! Contents:
//! - `pub const Extent = struct`: what one placing of a variant takes.
//! - `pub const ladder_mark`: the bytes that mark a node inside a line.
//! - `pub fn measure(arena: Allocator, elaborator: *const Elaborator, variant: *const Variant, extents: []const Extent, touched: []bool) Allocator.Error!Extent`
//! - `pub fn terminalsOf(elaborator: *const Elaborator, placed: elaborate.Placed) u8`
//! - `pub fn writtenOf(elaborator: *const Elaborator, letter: u8, placed: elaborate.Placed) u32`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const engine = @import("device");
const elaborate = @import("elaborate.zig");
const outlines = @import("reader").outline;
const templates = @import("reader").template;
const Elaborator = elaborate.Elaborator;
const Variant = elaborate.Variant;

/// What placing a variant once takes, all it calls included.
pub const Extent = struct {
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

/// The bytes of the name of a node inside a line, its element's not counted (`place.zig`).
pub const ladder_mark = 7;

const Marks = struct {
    own: []u32,
    ports: []bool,
    globals: []bool,

    fn touch(marks: *Marks, node: u32) void {
        if (node == templates.ground) return;
        if (node & templates.global_bit != 0) {
            marks.globals[node & ~templates.global_bit] = true;
        } else if (node & templates.port_bit != 0) {
            const port = node & ~templates.port_bit;
            assert(port < marks.ports.len);
            marks.ports[port] = true;
        } else if (node >= templates.inner_bit) {
            return; // no node of the body's
        } else if (marks.own.len != 0) marks.own[node] = 1;
    }
};

/// The extent of `variant`, those of the variants it calls being known; `touched` gets the global nodes an element is at.
pub fn measure(arena: Allocator, elaborator: *const Elaborator, variant: *const Variant, extents: []const Extent, touched: []bool) Allocator.Error!Extent {
    const template = variant.template;
    const files = &elaborator.outline.files;
    const calls = template.of('x');
    const named = template.named.len;
    // As its card lists them, for a formula may read one that no element is at.
    const ports = try arena.alloc(bool, elaborator.outline.scopes.items[template.scope].ports.len);
    @memset(ports, false);
    // With no call every node a card names is touched by it.
    const own = try arena.alloc(u32, if (calls.place.len == 0) 0 else named);
    @memset(own, 0);
    var marks: Marks = .{ .own = own, .ports = ports, .globals = touched };
    // A deck of one body and no global node has nothing to look for.
    const is_plain = own.len == 0 and ports.len == 0 and touched.len == 0;
    for (template.letters, 'a'..) |rows, letter| {
        const count = templates.references(elaborator.outline, @intCast(letter));
        if (count == 0 or is_plain) continue;
        for (rows.node) |first| for (template.nodes[first..][0..count]) |node| marks.touch(node);
    }
    // A formula follows nodes that its element is not at.
    if (!is_plain) {
        for ("befghs") |letter| for (variant.devices[letter - 'a']) |placed| for (placed.controls) |node| marks.touch(node);
        for (variant.inner) |one| for (one.placed.controls) |node| marks.touch(node);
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
    // A node of the reader's own for each current source, each current followed, each switch's control and each temperature or other node that a card leaves out.
    var inner: usize = 0;
    for ("ifhwws") |letter| {
        inner += template.of(letter).place.len;
        for (template.of(letter).place) |place| extent.bytes += files.wordAt(place).len + 1;
    }
    for ("mqn") |letter| for (template.of(letter).tail, template.of(letter).place) |tail, place| {
        const placed = variant.devices[letter - 'a'][tail];
        const left = terminalsOf(elaborator, placed) -| writtenOf(elaborator, letter, placed);
        inner += left;
        extent.bytes += left * (files.wordAt(place).len + ladder_mark);
    };
    // Behind the wire of a coupled coil one, and one whose volts are its current.
    if (variant.coupled.count > 0) for (variant.coupled.ranks, template.of('l').place) |rank, place| if (rank != outlines.none) {
        inner += 2;
        extent.bytes += 2 * files.wordAt(place).len + 3;
    };
    for (template.of('u').tail, template.of('u').place) |tail, place| {
        const nodes = variant.ladders[tail].nodes();
        inner += nodes;
        extent.bytes += nodes * (files.wordAt(place).len + ladder_mark);
    }
    // Two for each current that a formula follows, one for each part of one.
    for (variant.inner) |one| {
        const count = 1 + @as(usize, @intFromBool(one.letter != 0));
        inner += count;
        extent.bytes += count * (files.wordAt(one.place).len + ladder_mark);
    }
    // And one between a port's source and its impedance.
    for (variant.sources, template.of('v').place) |source, place| if (source.port != 0) {
        inner += 1;
        extent.bytes += files.wordAt(place).len + "#res".len;
    };
    extent.nodes += extent.own + inner;
    extent.ranks = own;
    extent.ports = ports;
    return extent;
}

/// How many terminals the model of an element has.
pub fn terminalsOf(elaborator: *const Elaborator, placed: elaborate.Placed) u8 {
    return engine.layoutOf(elaborator.cards.rows.items[placed.card].model.kind.?).terminal_count;
}

/// How many nodes the card of an element gives, ground for those it may leave out: one less than its model has terminals where
/// the last is a temperature that it does not name, and fewer yet of a module of the deck's own.
pub fn writtenOf(elaborator: *const Elaborator, letter: u8, placed: elaborate.Placed) u32 {
    return if (letter == 'n') placed.nodes else templates.references(elaborator.outline, letter);
}
