//! The `.variation` block: its cards in; a row a value that is drawn, with where its sigma stands and whom it is drawn for, out.
//! A row is a draw like an `agauss` of the deck: `.mc` draws it, and the elements it reaches say what it moves
//! (`netlist/variation.zig`).
//! Cites: HSPICE's `.VARIATION` as ESpice reads it (`docs/using/reference.md`, `src/frontend/reader_sweeps.zig`).
//!
//! Contents:
//! - `pub const Variation = struct`: a value that is drawn.
//! - `pub const units`: what is drawn for where a deck says nothing.
//! - `pub const Block = struct`: an open block.
//!     - `pub fn turn(block: *Block, word: []const u8) bool`
//!     - `pub fn read(block: *const Block, outline: *Outline, arena: Allocator, notes: *Notes, card: Place) Notes.Error!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const names = @import("names.zig");
const Key = names.Key;
const Notes = @import("notes.zig").Notes;
const Outline = @import("outline.zig").Outline;
const Place = @import("cursor.zig").Place;

/// Parameter `parameter` of every element of `letter`, or for no letter of every one of the `.model` called `model`, strays by a normal number:
/// one a device, or one for all of a model.
pub const Variation = struct {
    letter: u8 = 0,
    model: Key = 0,
    parameter: []const u8,
    /// Where its sigma stands, which a `%` behind it makes a share of the value; null for one unit of it.
    sigma: ?Place,
    per_device: bool = true,
};

/// A volt, an ohm and an ampere: the sigmas of a deck that says none, where one is asked for.
pub const units = [_]Variation{
    .{ .letter = 'r', .parameter = "r", .sigma = null },
    .{ .letter = 'v', .parameter = "dc", .sigma = null },
    .{ .letter = 'i', .parameter = "dc", .sigma = null },
};

/// What the rows of an open block are of. A row in none of its parts is a model's.
pub const Block = struct {
    is_local: bool = false,
    is_element: bool = false,

    /// Opens or ends the part that `word`, a dot card in small letters, names; false where it names none.
    pub fn turn(block: *Block, word: []const u8) bool {
        const Part = enum { @".local_variation", @".global_variation", @".element_variation", @".end_element_variation", @".end_local_variation", @".end_global_variation" };
        switch (std.meta.stringToEnum(Part, word) orelse return false) {
            .@".local_variation" => block.* = .{ .is_local = true },
            .@".global_variation" => block.* = .{},
            .@".element_variation" => block.is_element = true,
            .@".end_element_variation" => block.is_element = false,
            .@".end_local_variation", .@".end_global_variation" => {},
        }
        return true;
    }

    /// Reads the row at `card`, `type model name=sigma ...` or `letter name=sigma ...`, into `outline`.
    pub fn read(block: *const Block, outline: *Outline, arena: Allocator, notes: *Notes, card: Place) Notes.Error!void {
        const files = &outline.files;
        var cursor = files.at(card);
        const word = cursor.word();
        if (std.ascii.eqlIgnoreCase(word, "option")) return notes.warn(files, .ignored, card, "an option of a .variation is not read: every row of it is drawn", .{});
        var row: Variation = .{ .parameter = "", .sigma = null, .per_device = block.is_local or block.is_element };
        if (block.is_element) row.letter = std.ascii.toLower(word[0]) else {
            row.model = cursor.name();
            if (row.model == 0) return notes.refuse(files, .form, card, "a row of a .variation is 'type model name=sigma ...', and among elements 'letter name=sigma ...'", .{});
        }
        var count: u32 = 0;
        while (cursor.item()) |item| : (count += 1) {
            if (item.key == 0) return notes.refuse(files, .form, item.place, "a row of a .variation says what varies by 'name=sigma'", .{});
            row.parameter = try std.ascii.allocLowerString(arena, files.wordAt(item.place));
            row.sigma = cursor.place();
            cursor.skipUnbroken();
            if (cursor.peek() == '%') cursor.at += 1;
            try outline.variations.append(arena, row);
        }
        if (count == 0) return notes.refuse(files, .form, card, "a row of a .variation says what varies by 'name=sigma'", .{});
    }
};
