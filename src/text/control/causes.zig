//! The cards about a spread, `.dcmatch`, `.dcsens` and `.acmatch`: each with the output it is about, in; what it came to, as it is printed beside its
//! plot, out.
//! Cites: HSPICE's cards of these names as ESpice has them (`docs/using/analyses.md`).
//!
//! Contents:
//! - `pub const Cause = struct`: a number that is drawn.
//! - `pub const Told = struct`: what a card came to.
//!     - `pub fn write(told: *const Told, writer: *std.Io.Writer) std.Io.Writer.Error!void`
//! - `pub const Card = struct`: a card and the output it is about.
//! - `pub fn isOf(kind: outlines.Control.Kind) bool`
//! - `pub fn readRest(evaluator: *Evaluator, cursor: *Cursor) Error!void`
//! - `pub fn read(evaluator: *Evaluator, arena: Allocator) Error![]const Card`

const std = @import("std");
const Allocator = std.mem.Allocator;
const names = @import("reader").names;
const outlines = @import("reader").outline;
const plots = @import("plots.zig");
const Cursor = @import("reader").cursor.Cursor;
const Evaluator = @import("reader").expression.Evaluator;
const Output = @import("reader").passes.Output;
const Place = @import("reader").cursor.Place;
const Error = @import("reader").notes.Notes.Error;

/// A number that is drawn: its name, what the output moves by per sigma of it, and its part of the whole.
pub const Cause = struct { name: []const u8, value: f64, share: f64 };

/// What a card came to, as it is printed beside its plot.
pub const Told = struct {
    /// The card as it is written, and which step of the deck it is of.
    card: []const u8,
    label: []const u8,
    /// The most of them that are printed, by rank, and the part of sigma^2 that each makes.
    causes: []const Cause,
    drawn: u32,
    /// Runs in all, and whole circuits among them.
    runs: u32,
    circuits: u32,
    /// Of an output at rest; null for a card that has no one sigma.
    spread: ?struct { mean: f64, sigma: f64, off: f64, ends: [2]f64 },

    /// Prints them, a cause a line.
    pub fn write(told: *const Told, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.print("\n{s}{s}{s}: {d} number{s} drawn, {d} moves, {d} whole circuits\n", .{ told.card, if (told.label.len > 0) ", " else "", told.label, told.drawn, if (told.drawn == 1) "" else "s", told.runs - told.circuits, told.circuits });
        if (told.spread) |spread| {
            try writer.print("  {s:<24} {e:.6}\n  {s:<24} {e:.6} (known to {d:.1}%)\n", .{ "mean", spread.mean, "sigma", spread.sigma, 100 * spread.off });
            try writer.print("  {s:<24} {e:.6}\n  {s:<24} {e:.6}\n", .{ "at -3 sigmas", spread.ends[0], "at +3 sigmas", spread.ends[1] });
        }
        if (told.causes.len == 0) return;
        try writer.print("  {s:<24} {s:<14} {s}\n", .{ "by", "per sigma", "part" });
        for (told.causes) |cause| try writer.print("  {s:<24} {e:<14.6} {d:.1}%\n", .{ cause.name, cause.value, 100 * cause.share });
    }
};

/// A card and the output it is about.
pub const Card = struct { row: u32, kind: outlines.Control.Kind, place: Place, written: []const u8, output: Output };

/// Whether `kind` is a card of this file.
pub fn isOf(kind: outlines.Control.Kind) bool {
    return kind == .dcmatch or kind == .dcsens or kind == .acmatch;
}

/// Reads what stands behind the output on such a card: HSPICE's words about its listing. Every cause is given out, so they do nothing.
pub fn readRest(evaluator: *Evaluator, cursor: *Cursor) Error!void {
    while (cursor.item()) |item| {
        const Word = enum { threshold, file, interval, virtual_sensitivity, virtual_sens, sens_threshold, perturbation, groupbydevice };
        _ = std.meta.stringToEnum(Word, std.mem.sliceTo(&spelledOf(evaluator, item), 0)) orelse return evaluator.refuse(.form, item.place, "behind the output of this card 'name=value' of HSPICE's listing may stand, and nothing else", .{});
        cursor.skipUnbroken();
        try evaluator.notes.once(&evaluator.outline.files, .ignored, item.place, "what this says of a listing does nothing: every cause has its column");
    }
}

/// The cards of this kind that a deck has.
pub fn read(evaluator: *Evaluator, arena: Allocator) Error![]const Card {
    var cards: std.ArrayList(Card) = .empty;
    const outline = evaluator.outline;
    for (outline.controls.items, 0..) |control, row| if (isOf(control.kind)) {
        var cursor = outline.files.at(control.rest);
        const at = cursor.nextPlace();
        const word = cursor.word();
        const letter = if (word.len == 1) std.ascii.toLower(word[0]) else 0;
        const one, const other = try plots.outputNames(evaluator, &cursor, at, letter);
        var columns: [2][]const u8 = .{ "", "" };
        for (&columns, [_][]const u8{ one.word, other.word }) |*column, name| {
            if (name.len > 0 and !(letter == 'v' and names.isGround(names.of(name)))) column.* = try plots.columnOf(evaluator, arena, letter, name);
        }
        const text = outline.files.at(control.card);
        const written = try arena.dupe(u8, text.text[text.at..cursor.at]);
        try cards.append(arena, .{ .row = @intCast(row), .kind = control.kind, .place = control.card, .written = written, .output = .{ .control = if (control.kind == .acmatch) @intCast(row) else null, .columns = columns } });
    };
    return cards.items;
}

// ---- private ----

fn spelledOf(evaluator: *const Evaluator, item: @import("reader").cursor.Item) [32]u8 {
    var buffer: [32]u8 = @splat(0);
    if (item.key == 0) return buffer;
    const word = evaluator.outline.files.wordAt(item.place);
    _ = std.ascii.lowerString(&buffer, word[0..@min(word.len, buffer.len - 1)]);
    return buffer;
}
