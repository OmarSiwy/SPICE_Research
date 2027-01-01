//! What of a `.model` is left out: words that are no numbers, a maker's name or a process; what a later release than the card's knows.
//! A card's parameters in; those that are its model's, and what is said of the others, out.
//! Cites: ESpice `src/frontend/net_cards.zig` `bindKv`, which refuses a word where its model takes a number and passes over the others.
//!
//! Contents:
//! - `pub const Worded = struct`
//! - `pub inline fn wordAt(evaluator: *const Evaluator, from: Cursor) ?Place`
//! - `pub fn tell(cards: *Cards, evaluator: *Evaluator, model: *const Model, words: []const Worded) Error!void`
//! - `pub fn without(parameters: []device.Parameter, name: []const u8) []device.Parameter`
//! - `pub fn ofRelease(cards: *Cards, evaluator: *Evaluator, files: *const Files, card: Place, parameters: []device.Parameter, version: f64) Error![]device.Parameter`

const std = @import("std");
const device = @import("device");
const models = @import("models.zig");
const names = @import("reader").names;
const Cards = @import("cards.zig").Cards;
const Cursor = @import("reader").cursor.Cursor;
const Error = @import("reader").notes.Notes.Error;
const Evaluator = @import("reader").expression.Evaluator;
const Files = @import("reader").files.Files;
const Model = @import("cards.zig").Model;
const Place = @import("reader").cursor.Place;

/// A `name=word` of a `.model`, and where the word stands.
pub const Worded = struct { name: []const u8, at: Place };

/// Where the word stands that `from`, behind a `name=`, has in a number's place: one in double quotes, or a name that no parameter has and
/// that calls nothing; null for a value. Its first byte is asked first, for nearly all of a card are numbers: reading each to its end was 0.8% of a deck.
pub inline fn wordAt(evaluator: *const Evaluator, from: Cursor) ?Place {
    const opens = from.text[from.at];
    return if (std.ascii.isAlphabetic(opens) or opens == '"') namedAt(evaluator, from) else null;
}

/// Says that the `words` of a card are left out, and refuses one that stands where `model` takes a number.
pub fn tell(cards: *Cards, evaluator: *Evaluator, model: *const Model, words: []const Worded) Error!void {
    var named: std.ArrayList(u8) = .empty;
    for (words) |word| {
        const is_number = if (model.kind) |kind| try cards.has(cards.arena, kind, models.synonymOf(device.nameOf(kind), word.name) orelse word.name) else true;
        // It says that there is no parameter of this name.
        if (is_number) _ = try evaluator.parameter(names.of(evaluator.outline.files.wordAt(word.at)), word.at);
        try named.print(cards.arena, "{s}'{s}'", .{ if (named.items.len == 0) "" else ", ", word.name });
    }
    try evaluator.notes.once(&evaluator.outline.files, .ignored, model.place, try cards.arena.print("{s} of this .model: a word and no number, and nothing that {s} has: left out", .{ named.items, device.nameOf(model.kind.?) }));
}

/// `parameters`, in place, without those called `name`.
pub fn without(parameters: []device.Parameter, name: []const u8) []device.Parameter {
    var kept: usize = 0;
    for (parameters) |parameter| {
        parameters[kept] = parameter;
        kept += @intFromBool(!std.ascii.eqlIgnoreCase(parameter.name, name));
    }
    return parameters[0..kept];
}

/// The card of a BSIM3 with its `version` in it, and at 3.1 without what ngspice's of that release does not know.
pub fn ofRelease(cards: *Cards, evaluator: *Evaluator, files: *const Files, card: Place, parameters: []device.Parameter, version: f64) Error![]device.Parameter {
    var kept = parameters;
    // `b3v1ld.c` has no such model, and gives the channel no charge at all.
    if (version < 3.15) for (parameters) |parameter| if (std.ascii.eqlIgnoreCase(parameter.name, "capmod") and parameter.value > 2) return evaluator.refuse(.unsupported, card, "BSIM3 of version 3.1 has 'capmod' 0 to 2", .{});
    var names_of = std.mem.tokenizeScalar(u8, models.since_3_2, ' ');
    if (version < 3.15) while (names_of.next()) |name| {
        const before = kept.len;
        kept = without(kept, name);
        if (kept.len != before) try evaluator.notes.warn(files, .ignored, card, "'{s}' of this .model is left out, as ngspice does at version 3.1", .{name});
    };
    return std.mem.concat(cards.arena, device.Parameter, &.{ kept, &.{.{ .name = "version", .value = version }} });
}

// ---- private ----

fn namedAt(evaluator: *const Evaluator, from: Cursor) ?Place {
    var cursor = from;
    _ = cursor.take('"');
    const place = cursor.nextPlace();
    const word = cursor.word();
    const length = for (word, 0..) |byte, k| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_') break k;
    } else word.len;
    if (length == 0 or !std.ascii.isAlphabetic(word[0]) or (length == word.len and cursor.peek() == '(')) return null;
    return if (evaluator.knowsParameter(names.of(word[0..length]))) null else place;
}
