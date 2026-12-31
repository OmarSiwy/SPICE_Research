//! Calls of subcircuits: the cards of a body's `X` elements in, the variant
//! each calls out. What stands on a card is worked out where the card is, what
//! the body adds to it where the body is asked for it.
//! Cites: ngspice 47 `frontend/numparam/xpressn.c` (`nupa_subcktcall`: the order of a call's values).
//!
//! Contents:
//! - `pub fn of(elaborator: *Elaborator, template: *const Template, parallel: f64) Error![]const u32`

const std = @import("std");
const expression = @import("../reader/expression.zig");
const names = @import("../reader/names.zig");
const outlines = @import("../reader/outline.zig");
const walk = @import("../reader/walk.zig");
const pathOf = @import("../reader/dice.zig").pathOf;
const Elaborator = @import("elaborate.zig").Elaborator;
const Frame = expression.Frame;
const Notes = @import("../reader/notes.zig").Notes;
const unlessRefused = @import("../reader/notes.zig").unlessRefused;
const Place = @import("../reader/cursor.zig").Place;
const Template = @import("../reader/template.zig").Template;
const Error = Notes.Error;

/// Per different text of a call the variant it calls, `none` for one that is refused.
pub fn of(elaborator: *Elaborator, template: *const Template, parallel: f64) Error![]const u32 {
    const rows = template.of('x');
    const made = try elaborator.arena.alloc(u32, rows.first.len);
    for (made, rows.first) |*into, row| {
        into.* = try unlessRefused(at(elaborator, template.scope, rows.place[row], @intFromFloat(rows.value[row]), parallel), outlines.none);
    }
    return made;
}

// ---- private ----

/// `name nodes... subcircuit [params:] [key=value ...]` at `place`, `nodes` of them.
fn at(elaborator: *Elaborator, from: u32, place: Place, nodes: u32, parallel: f64) Error!u32 {
    const evaluator = &elaborator.evaluator;
    const files = &elaborator.outline.files;
    var cursor = files.at(place);
    _ = cursor.word();
    for (0..nodes) |_| _ = cursor.nodeName();
    while (cursor.take(')')) {}
    const named = cursor.nextPlace();
    const scope = elaborator.outline.subcircuit(from, cursor.nodeName()) orelse return elaborator.refuse(.unknown, named, "no .subckt is called this", .{});
    const body = &elaborator.outline.scopes.items[scope];
    if (body.ports.len != nodes) return elaborator.refuse(.form, place, "this call names {d} nodes and its subcircuit {d}", .{ nodes, body.ports.len });
    const frame = try elaborator.arena.create(Frame);
    frame.* = try .init(elaborator.arena, elaborator.outline, scope, evaluator.frame, .absent);
    const called = names.of(files.wordAt(place));
    if (evaluator.reached != null) try frame.note(elaborator.arena);
    frame.path = pathOf(evaluator.frame.path, called);
    const before = evaluator.drawFor(.element, called);
    defer evaluator.giveBack(before);
    const drawn = if (evaluator.dice) |dice| dice.count else 0;
    // What stands on this card for each of the body's parameters.
    const given = try elaborator.arena.alloc(?Place, frame.states.len);
    @memset(given, null);
    var together = parallel;
    while (cursor.item()) |item| {
        if (item.key == 0) {
            if (cursor.name() == comptime names.of("params:")) continue;
            return elaborator.refuse(.form, item.place, "a value without its name", .{});
        }
        if (!body.parameters.contains(item.key)) {
            if (item.key == comptime names.of("m")) {
                const value = try evaluator.value(&cursor);
                if (!(value > 0)) return elaborator.refuse(.value, item.place, "m={e} calls side by side", .{value});
                together = parallel * value;
                continue;
            }
            try evaluator.notes.warn(files, .ignored, item.place, "the subcircuit has no parameter '{s}': left out, as ngspice does", .{names.spelled(&item.key)});
            cursor.skipUnbroken();
            continue;
        }
        given[body.parameters.getIndex(item.key).?] = cursor.place();
        cursor.skipUnbroken();
    }
    // ngspice's order (`nupa_subcktcall`): the plain numbers, the body's own defaults among them; then what is computed, in
    // the order of the body's parameters. Each names those before it, whatever the caller calls so, and else the caller's.
    for (given, body.parameters.values(), frame.values, frame.states) |here, default, *value, *state| {
        value.* = files.at(here orelse default).plainNumber() orelse continue;
        state.* = .known;
    }
    {
        const caller = evaluator.frame;
        defer evaluator.frame = caller;
        evaluator.frame = frame;
        for (given, frame.values, frame.states, 0..) |here, *value, *state, row| if (state.* == .absent) {
            var value_at = files.at(here orelse continue);
            value.* = try evaluator.value(&value_at);
            if (evaluator.reached != null) frame.moved[row] = evaluator.moves;
            // Another body takes this one's place, and its parameters are in other rows.
            if (!body.has_choices) evaluator.becomes(.{ .argument = .{ .frame = frame, .row = @intCast(row) } }, 0);
            try evaluator.noneLeft(&value_at);
            state.* = .known;
        };
    }
    // The rest is the body's to work out, when it is asked for.
    for (given, frame.states) |here, *state| {
        if (here == null) state.* = .unread;
    }
    if (body.has_choices) try choose(elaborator, frame, given);
    const made = try elaborator.call(frame, together, place);
    // A value drawn on the card itself: its variant is this call's alone.
    if (evaluator.dice) |dice| if (dice.count != drawn) {
        elaborator.variants.items[made].drew = true;
    };
    return made;
}

/// Puts `frame`, of a body with conditions, into the body that this one is with the values `given` on its call.
fn choose(elaborator: *Elaborator, frame: *Frame, given: []const ?Place) Error!void {
    const parameters = &elaborator.outline.scopes.items[frame.scope].parameters;
    var arguments: std.ArrayList(expression.Argument) = .empty;
    for (given, parameters.keys(), frame.values) |here, name, value| {
        if (here != null) try arguments.append(elaborator.arena, .{ .name = name, .value = value });
    }
    const path = frame.path;
    const scope = try walk.answered(elaborator.outline, elaborator.deck, elaborator.io, elaborator.pool, &elaborator.evaluator, frame.scope, arguments.items);
    frame.* = try walk.frameOf(&elaborator.evaluator, elaborator.outline, scope, arguments.items);
    frame.path = path;
}
