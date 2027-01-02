//! What the rows of a `.variation` block do to the elements of a deck: an element as its card has it, in; its values strayed by what is drawn
//! for it, out. A parameter of a transistor's `.model` becomes the element's own, as it does where a kit draws it: then a device has a
//! card of its own, and those of one model still share the number that a row draws once for all of them.
//! A sigma is worked out with the deck's undrawn parameters and the element's own `w`, `l` and `m`, and is the same in every run.
//! Cites: ESpice `docs/using/reference.md`, `src/frontend/variant_mismatch.zig` (whom a row is drawn for, what a sigma may name).
//!
//! Contents:
//! - `pub fn device(elaborator: *Elaborator, from: usize, letter: u8, name: Key, model: *const Model, geometry: *std.ArrayList(Parameter), parallel: f64) Error!void`
//! - `pub fn element(elaborator: *Elaborator, from: usize, letter: u8, place: Place, value: f64) Error!f64`
//! - `pub fn reaches(elaborator: *const Elaborator, letter: u8) bool`
//! - `pub fn sayIdle(elaborator: *const Elaborator) Error!void`

const std = @import("std");
const Parameter = @import("device").Parameter;
const dice_module = @import("reader").dice;
const expression = @import("reader").expression;
const models = @import("models.zig");
const names = @import("reader").names;
const number = @import("reader").number;
const outlines = @import("reader").outline;
const passes = @import("reader").passes;
const variation = @import("reader").variation;
const Elaborator = @import("elaborate.zig").Elaborator;
const Key = names.Key;
const Model = @import("cards.zig").Model;
const Place = @import("reader").cursor.Place;
const Reached = @import("reached.zig").Reached;
const Stray = dice_module.Stray;
const Variation = variation.Variation;
const Error = @import("reader").notes.Notes.Error;

/// Gives the card of an element of `letter` and of the model `name` the values that its rows draw, behind those it has in `geometry`; what was
/// noted from `from` on is its own. `parallel`: its `m`.
pub fn device(elaborator: *Elaborator, from: usize, letter: u8, name: Key, model: *const Model, geometry: *std.ArrayList(Parameter), parallel: f64) Error!void {
    const evaluator = &elaborator.evaluator;
    if (evaluator.dice == null) return;
    const kind = @tagName(model.kind.?);
    for (rowsOf(elaborator), 0..) |*row, which| {
        if (if (row.letter != 0) row.letter != letter else row.model != name) continue;
        elaborator.heard |= bitOf(which);
        const at = row.sigma.?;
        const parameter = models.synonymOf(kind, row.parameter) orelse row.parameter;
        const own: ?usize = for (geometry.items, 0..) |given, nth| {
            if (std.ascii.eqlIgnoreCase(given.name, parameter)) break nth;
        } else null;
        const base = if (own) |nth| geometry.items[nth].value else model.worth(parameter) orelse
            return evaluator.refuse(.value, at, "'{s}' strays about what its .model says, and that gives it no value", .{row.parameter});
        var size: [4]expression.Argument = undefined;
        var count: usize = 0;
        for (geometry.items) |given| for ([_]Key{ names.of("w"), names.of("l") }) |side| if (names.of(given.name) == side and count < 2) {
            size[count] = .{ .name = side, .value = given.value };
            count += 1;
        };
        for ([_]Key{ names.of("m"), names.of("mult") }) |many| {
            size[count] = .{ .name = many, .value = parallel };
            count += 1;
        }
        const stray = try strayOf(elaborator, row, at, size[0..count]);
        if (!stray.is_share and hasUnits(kind, parameter)) return evaluator.refuse(.unsupported, at, "the engine has '{s}' in other units than the card: give its sigma as a share, '5%'", .{row.parameter});
        if (Reached.behind(evaluator)) |reached| {
            // A sigma that goes by a size which is drawn is another in each run.
            if (isWritten(elaborator, at)) for (reached.noted.entries.items[from..]) |entry| if (entry.into == .geometry) {
                const side = names.of(geometry.items[entry.into.geometry].name);
                reached.is_whole = reached.is_whole and side != (comptime names.of("w")) and side != (comptime names.of("l"));
            };
            const known = for (reached.noted.entries.items[from..]) |*entry| {
                if (entry.into == .geometry and entry.into.geometry == own) break entry;
            } else null;
            if (known) |entry| {
                // One that the option's scale multiplies does so once it has strayed: that is left to a reading of the deck.
                reached.is_whole = reached.is_whole and (entry.scales == 0 or elaborator.settings.scale == 1);
                try reached.addTo(entry, stray);
            } else {
                // And so is one that the model's card has moved already.
                if (own == null and model.is_moved) for (reached.noted.entries.items) |entry| if (entry.into == .model and std.ascii.eqlIgnoreCase(entry.into.model.name, parameter)) {
                    reached.is_whole = false;
                };
                try reached.noted.note(evaluator.frame, .{ .place = null, .value = base, .into = .{ .geometry = @intCast(own orelse geometry.items.len) }, .strays = try reached.noted.arena.allocator().dupe(Stray, &.{stray}) });
            }
        }
        const value = stray.from(base, evaluator.dice.?);
        if (own) |nth| geometry.items[nth].value = value else try geometry.append(elaborator.arena, .{ .name = parameter, .value = value });
    }
}

/// `value`, of the resistor, capacitor, coil or source at `place`, which is drawn for and read since `from` were noted, as its rows have it stray.
pub fn element(elaborator: *Elaborator, from: usize, letter: u8, place: Place, value: f64) Error!f64 {
    const evaluator = &elaborator.evaluator;
    var strayed = value;
    for (rowsOf(elaborator), 0..) |*row, which| {
        if (row.letter != letter) continue;
        elaborator.heard |= bitOf(which);
        const at = row.sigma orelse place;
        const known: []const u8 = if (letter == 'v' or letter == 'i') "dc" else &.{letter};
        if (!std.mem.eql(u8, row.parameter, known)) return evaluator.refuse(.unsupported, at, "of this element its '{s}' alone can stray", .{known});
        const stray = try strayOf(elaborator, row, at, &.{});
        if (Reached.behind(evaluator)) |reached| try reached.toStrayed(from, evaluator.frame, strayed, stray);
        strayed = stray.from(strayed, evaluator.dice.?);
    }
    return strayed;
}

/// Whether a row speaks of the resistors, capacitors, coils or sources of `letter`.
pub fn reaches(elaborator: *const Elaborator, letter: u8) bool {
    if (elaborator.evaluator.dice == null) return false;
    return for (rowsOf(elaborator)) |row| {
        if (row.letter == letter) break true;
    } else false;
}

/// Says which rows moved nothing.
pub fn sayIdle(elaborator: *const Elaborator) Error!void {
    const evaluator = &elaborator.evaluator;
    if (evaluator.dice == null) return;
    for (elaborator.outline.variations.items, 0..) |row, which| {
        if (elaborator.heard & bitOf(which) != 0) continue;
        try evaluator.notes.once(&elaborator.outline.files, .ignored, row.sigma.?, if (row.letter != 0) "this strays nothing: the deck has no element of this letter that can" else "this strays nothing: no element of the deck is of this .model");
    }
}

// ---- private ----

/// The bit of row `which`; those from the 64th on share one.
fn bitOf(which: usize) u64 {
    return @as(u64, 1) << @intCast(@min(which, 63));
}

fn rowsOf(elaborator: *const Elaborator) []const Variation {
    return if (elaborator.evaluator.dice.?.draw.by_units) &variation.units else elaborator.outline.variations.items;
}

/// How `row`, whose sigma stands at `at`, has a value stray: for whom it is drawn, and by how much.
fn strayOf(elaborator: *Elaborator, row: *const Variation, at: Place, size: []const expression.Argument) Error!Stray {
    const evaluator = &elaborator.evaluator;
    const parameter = names.of(row.parameter);
    // Its own number, whatever the card of the element draws.
    const hash = dice_module.pathOf(if (row.per_device) evaluator.dice.?.owner.hash else dice_module.pathOf(@backingInt(dice_module.What.model), row.model), parameter);
    var stray: Stray = .{ .owner = .{ .hash = hash }, .sigma = 1, .is_share = false };
    if (row.sigma == null) return stray;
    var cursor = elaborator.outline.files.at(at);
    _ = cursor.peek();
    if (!isWritten(elaborator, at)) {
        stray.sigma = number.read(cursor.text, &cursor.at) orelse return evaluator.refuse(.form, at, "this is no number", .{});
    } else {
        const root = elaborator.undrawn orelse made: {
            const frame = try elaborator.arena.create(expression.Frame);
            frame.* = try .init(elaborator.arena, elaborator.outline, 0, null, .unread);
            passes.give(frame, elaborator.outline, elaborator.settings.overrides);
            elaborator.undrawn = frame;
            break :made frame;
        };
        var own: expression.Frame = .{ .scope = outlines.none, .up = root, .arguments = size };
        var still = evaluator.*;
        still.frame, still.dice, still.reached, still.watched = .{ &own, null, null, null };
        stray.sigma = try still.value(&cursor);
        // A step that moves it is no run of the circuit that was noted.
        if (Reached.behind(evaluator)) |reached| reached.is_whole = reached.is_whole and elaborator.settings.overrides.len == 0;
    }
    if (cursor.peek() == '%') stray.sigma, stray.is_share = .{ stray.sigma.? / 100, true };
    if (!(stray.sigma.? >= 0)) return evaluator.refuse(.value, at, "a sigma of {d}", .{stray.sigma.?});
    return stray;
}

/// Whether the sigma at `at` is an expression, and no number.
fn isWritten(elaborator: *const Elaborator, at: Place) bool {
    var cursor = elaborator.outline.files.at(at);
    const first = cursor.peek();
    return !std.ascii.isDigit(first) and first != '.';
}

/// Whether the reader turns `parameter` of the model `kind` into the units of the engine's.
fn hasUnits(kind: []const u8, parameter: []const u8) bool {
    var probe = [1]Parameter{.{ .name = parameter, .value = 1e30 }};
    models.inUnits(kind, 4.8, &probe);
    return probe[0].value != 1e30;
}
