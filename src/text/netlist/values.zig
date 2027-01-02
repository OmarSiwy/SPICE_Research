//! The values of a body's resistors, capacitors, coils and sources: a
//! template's rows and the values its call gives in; a number each out, and
//! beside it what an element is more than one. Every element passes here, so
//! a plain number costs a look and a card is read where there is more.
//! Cites: `passive.zig` and `source.zig`, which read the cards.
//!
//! Contents:
//! - `pub const Beside = struct`: what elements are more than a value.
//! - `pub fn passives(elaborator: *Elaborator, template: *const Template, letter: u8, parallel: f64, beside: Beside, moved: []const passes.Override) Error![]const f64`
//! - `pub fn sourcesOf(elaborator: *Elaborator, rows: *const templates.Rows) Error![]const source.Source`

const std = @import("std");
const behaviour = @import("behaviour.zig");
const elaborate = @import("elaborate.zig");
const formulas = @import("reader").formula;
const names = @import("reader").names;
const passes = @import("reader").passes;
const passive = @import("passive.zig");
const source = @import("source.zig");
const templates = @import("reader").template;
const variation = @import("variation.zig");
const unlessRefused = @import("reader").notes.unlessRefused;
const absolute_zero = elaborate.absolute_zero;
const Alternating = elaborate.Alternating;
const Elaborator = elaborate.Elaborator;
const Placed = elaborate.Placed;
const Reached = @import("reached.zig").Reached;
const Start = elaborate.Start;
const Stray = @import("reader").dice.Stray;
const Template = templates.Template;
const Error = @import("reader").notes.Notes.Error;

/// Where `passives` puts what an element is more than its value: without noise, at another temperature, with 1/f noise, a card in its place, the share of its
/// card's ohms, where it starts, another value for small signals.
pub const Beside = struct { quiet: *std.ArrayList(u32), warm: *std.ArrayList(behaviour.Warm), flickering: *std.ArrayList(behaviour.Flickering), carried: *[]Placed, shares: *[]const f64, starts: *std.ArrayList(Start), alternating: *std.ArrayList(Alternating) };

/// What stands for an infinite resistance: its conductance is lost beside any other.
const open_ohms = 1e300;

/// The values of R, C or L: the template's own column where every one is a plain number.
/// `beside` gets what they are more than a value; one that `moved` names has the value from there, and all else from its card.
pub fn passives(elaborator: *Elaborator, template: *const Template, letter: u8, parallel: f64, beside: Beside, moved: []const passes.Override) Error![]const f64 {
    const rows = template.of(letter);
    const are_astray = strays(elaborator);
    const are_varied = variation.reaches(elaborator, letter);
    if (!rows.has_text and parallel == 1 and !are_astray and !are_varied and moved.len == 0) return rows.value;
    const values = try elaborator.arena.dupe(f64, rows.value);
    const of_cards: []f64 = if (letter == 'r' and elaborator.settings.names) try elaborator.arena.alloc(f64, values.len) else &.{};
    @memset(of_cards, 1);
    if (of_cards.len > 0) beside.shares.* = of_cards;
    for (values, rows.place, 0..) |*value, place, row| {
        var formula: formulas.Formula = .{};
        const name = if (moved.len > 0 or are_astray or are_varied or std.math.isNan(value.*)) names.of(elaborator.outline.files.wordAt(place)) else 0;
        const before = elaborator.evaluator.drawFor(.element, name);
        defer elaborator.evaluator.giveBack(before);
        const from = elaborator.evaluator.notedCount();
        var moved_to: ?f64 = null;
        for (moved) |override| if (override.target == .element and override.name == name) {
            moved_to = override.value;
        };
        // Inlined here, where every element passes, though a run by the list calls it too: 0.5% of reading a deck of calls.
        if (moved_to != null or std.math.isNan(value.*)) if (@call(.always_inline, passive.read, .{ &elaborator.evaluator, &elaborator.cards, letter, place, passive.Surroundings{ .settings = &elaborator.settings, .moved_to = moved_to }, &formula })) |read| {
            if (read.start) |start| try beside.starts.append(elaborator.arena, .{ .letter = letter, .row = @intCast(row), .value = start });
            if (read.is_charge or formulas.isFollowing(read.amount)) {
                if (beside.carried.len == 0) beside.carried.* = try behaviour.places(elaborator.arena, values.len);
                beside.carried.*[row] = try unlessRefused(behaviour.passiveAt(elaborator, template, letter, place, read, &formula, parallel, from), beside.carried.*[row]);
                value.* = 1;
                continue;
            }
            value.* = read.amount;
            if (read.alternating) |ohms| {
                // Open at rest, where its width comes to nothing, or a short, it still has a small signal to carry.
                if (read.amount >= 0) value.* = std.math.clamp(read.amount, passive.ohms_min, open_ohms);
                try beside.alternating.append(elaborator.arena, .{ .row = @intCast(row), .share = ohms / value.* });
            }
            if (of_cards.len > 0) of_cards[row] = read.share;
            const heat = (read.celsius - absolute_zero) / (elaborator.settings.temperature - absolute_zero);
            if (read.alternating != null and elaborator.settings.noise and (read.quiet or heat != 1 or read.flicker != null)) try elaborator.evaluator.notes.fault(&elaborator.outline.files, .unsupported, place, "beside a '.noise' a resistor with another value for small signals has the circuit's temperature and the noise of that", .{});
            if (read.quiet or heat <= 0) try beside.quiet.append(elaborator.arena, @intCast(row)) else if (read.flicker) |flicker|
                try beside.flickering.append(elaborator.arena, .{ .row = @intCast(row), .celsius = read.celsius, .parallel = flicker.parallel * parallel, .of = flicker })
            else if (letter == 'r' and heat != 1) try beside.warm.append(elaborator.arena, .{ .row = @intCast(row), .heat = heat });
        } else |err| switch (err) {
            error.Refused => value.* = 1, // it is in the notes, and the next card may have more to say
            error.OutOfMemory => return err,
        };
        const alone = value.*;
        if (are_astray) value.* = try astray(elaborator, value.*, from);
        if (are_varied) value.* = try unlessRefused(variation.element(elaborator, from, letter, place, value.*), 1);
        // One that a sweep moves has its value from there. A resistor with a second value is left to a reading of the whole deck: the list would move one alone.
        if (Reached.behind(&elaborator.evaluator)) |reached| if (moved_to == null and !(letter == 'r' and hasOther(beside.alternating.items, row))) try reached.toElement(from, @intFromPtr(value), if (letter == 'c') alone * parallel else alone / parallel);
        value.* = if (letter == 'c') value.* * parallel else value.* / parallel;
        if (of_cards.len > 0 and alone != 0) of_cards[row] *= value.* / alone;
    }
    return values;
}

/// What the cards of the voltage or current sources of `rows` say.
pub fn sourcesOf(elaborator: *Elaborator, rows: *const templates.Rows) Error![]const source.Source {
    const made = try elaborator.arena.alloc(source.Source, rows.place.len);
    for (made, rows.value, rows.place) |*into, value, place| {
        const before = elaborator.evaluator.drawFor(.element, names.of(elaborator.outline.files.wordAt(place)));
        defer elaborator.evaluator.giveBack(before);
        const from = elaborator.evaluator.notedCount();
        into.* = .{ .constant = value };
        if (std.math.isNan(value)) {
            var cursor = elaborator.outline.files.behind(place, 3);
            into.* = try unlessRefused(source.read(&elaborator.evaluator, &cursor, elaborator.settings.clock), .{ .constant = 0 });
        }
        const rest = into.constant orelse continue;
        if (strays(elaborator)) into.constant = try astray(elaborator, rest, from);
        const letter = std.ascii.toLower(elaborator.outline.files.wordAt(place)[0]);
        if (variation.reaches(elaborator, letter)) into.constant = try unlessRefused(variation.element(elaborator, from, letter, place, into.constant.?), rest);
        // One with a shape stands at rest where that says.
        if (Reached.behind(&elaborator.evaluator)) |reached| if (into.shape == null) try reached.toElement(from, @intFromPtr(into), rest);
    }
    return made;
}

// ---- private ----

/// Whether the resistor of `row`, the last one read, has another value for small signals.
fn hasOther(alternating: []const Alternating, row: usize) bool {
    return alternating.len > 0 and alternating[alternating.len - 1].row == row;
}

/// Whether every element strays by a share of itself (`.mc runs sigma`).
fn strays(elaborator: *const Elaborator) bool {
    const dice = elaborator.evaluator.dice orelse return false;
    return dice.draw.sigma != 0;
}

/// `value`, of the element that is drawn for and read since `from` were noted, by as much as it strays.
fn astray(elaborator: *Elaborator, value: f64, from: usize) Error!f64 {
    const dice = elaborator.evaluator.dice.?;
    const stray: Stray = .{ .owner = dice.owner };
    if (Reached.behind(&elaborator.evaluator)) |reached| try reached.toStrayed(from, elaborator.evaluator.frame, value, stray);
    return stray.from(value, dice);
}
