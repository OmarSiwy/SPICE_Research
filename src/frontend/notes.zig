//! What a reader tells its user: a code, a place and a sentence in; the file
//! and line in the user's words out. A refusal stops the deck once the stage
//! at hand has said all it has to say, so that a deck with three faults is
//! told of three; a warning stops nothing.
//!
//! Contents:
//! - `pub const Code = enum`: what a note is about.
//! - `pub const Note = struct`
//! - `pub const Notes = struct`
//!     - `pub const Error = Allocator.Error || error{Refused}`
//!     - `pub fn init(gpa: Allocator) Notes`
//!     - `pub fn deinit(notes: *Notes) void`
//!     - `pub fn refuse(notes: *Notes, files: *const Files, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Error`
//!     - `pub fn fault(notes: *Notes, files: *const Files, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Allocator.Error!void`
//!     - `pub fn warn(notes: *Notes, files: *const Files, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Allocator.Error!void`
//!     - `pub fn once(notes: *Notes, files: *const Files, code: Code, place: Place, text: []const u8) Allocator.Error!void`
//!     - `pub fn take(notes: *Notes, others: *const Notes) Allocator.Error!void`
//!     - `pub fn settled(notes: *const Notes) error{Refused}!void`
//!     - `pub fn write(notes: *const Notes, writer: *std.Io.Writer) std.Io.Writer.Error!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const Files = @import("files.zig").Files;
const Place = @import("cursor.zig").Place;

/// What a note is about. Tests and tools match these, never the sentence.
pub const Code = enum {
    /// A file that is not there or cannot be read.
    file,
    /// A card cut short, or one whose words are not where they must be.
    form,
    /// An `.ends`, `.endif` or `.endl` with nothing open, or one missing.
    structure,
    /// An element or a dot card this reader or the engine does not know.
    unsupported,
    /// A name no card defines: a model, a subcircuit, a parameter, a node, a source.
    unknown,
    /// A value that is no number, or one the engine cannot take.
    value,
    /// An expression that cannot be read or never ends.
    expression,
    /// A card the engine's model refuses.
    card,
    /// Something read and set aside.
    ignored,
    /// Something the circuit leaves open, and how it was closed.
    unsettled,
};

/// One thing said.
pub const Note = struct { code: Code, refused: bool, path: []const u8, line: u32, text: []const u8 };

/// Everything said about one deck. Outlives it.
pub const Notes = struct {
    arena: std.heap.ArenaAllocator,
    rows: std.ArrayList(Note) = .empty,
    refusals: u32 = 0,
    warnings: u32 = 0,

    /// `Refused`: the deck cannot run, and a row says why.
    pub const Error = Allocator.Error || error{Refused};

    /// None yet. The caller owns them and must `deinit`.
    pub fn init(gpa: Allocator) Notes {
        return .{ .arena = .init(gpa) };
    }

    /// Frees every sentence.
    pub fn deinit(notes: *Notes) void {
        notes.arena.deinit();
        notes.* = undefined;
    }

    /// Says why the deck cannot run and leaves the card at hand; always an error, for `return`.
    pub fn refuse(notes: *Notes, files: *const Files, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Error {
        try notes.fault(files, code, place, format, arguments);
        return error.Refused;
    }

    /// Says why the deck cannot run and goes on, to say what else there is; `settled` then fails.
    pub fn fault(notes: *Notes, files: *const Files, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Allocator.Error!void {
        @branchHint(.cold);
        notes.refusals += 1;
        try notes.append(files, code, true, notes.refusals, place, format, arguments);
    }

    /// Says something that stops nothing.
    pub fn warn(notes: *Notes, files: *const Files, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Allocator.Error!void {
        @branchHint(.cold);
        // A deck of many runs says each thing once.
        const before = notes.rows.items.len;
        try notes.append(files, code, false, notes.warnings + 1, place, format, arguments);
        if (notes.rows.items.len > before) {
            const last = notes.rows.items[before];
            for (notes.rows.items[0..before]) |known| if (known.line == last.line and known.code == last.code and std.mem.eql(u8, known.text, last.text) and std.mem.eql(u8, known.path, last.path)) {
                notes.rows.items.len = before;
                return;
            };
        }
        notes.warnings += 1;
    }

    /// `warn` with a sentence that is said of the first place alone, however many it holds of.
    pub fn once(notes: *Notes, files: *const Files, code: Code, place: Place, text: []const u8) Allocator.Error!void {
        for (notes.rows.items) |note| if (std.mem.eql(u8, note.text, text)) return;
        try notes.warn(files, code, place, "{s}", .{text});
    }

    /// Takes over what `others`, of a later run of the deck, say and these do not yet.
    pub fn take(notes: *Notes, others: *const Notes) Allocator.Error!void {
        const arena = notes.arena.allocator();
        for (others.rows.items) |other| {
            for (notes.rows.items) |known| {
                if (known.line == other.line and std.mem.eql(u8, known.text, other.text) and std.mem.eql(u8, known.path, other.path)) break;
            } else {
                const count = if (other.refused) &notes.refusals else &notes.warnings;
                count.* += 1;
                if (count.* > kept_max) continue;
                try notes.rows.append(arena, .{ .code = other.code, .refused = other.refused, .path = try arena.dupe(u8, other.path), .line = other.line, .text = try arena.dupe(u8, other.text) });
            }
        }
    }

    /// The end of a stage: an error when anything was refused in it.
    pub fn settled(notes: *const Notes) error{Refused}!void {
        if (notes.refusals != 0) return error.Refused;
    }

    /// Writes every note as `path:line: refused: sentence`, a line each.
    pub fn write(notes: *const Notes, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        for (notes.rows.items) |note| try writer.print("{s}:{d}: {s}: {s}\n", .{ note.path, note.line, if (note.refused) "refused" else "warning", note.text });
        for ([_]struct { u32, []const u8 }{ .{ notes.refusals, "refused" }, .{ notes.warnings, "warnings" } }) |total| {
            if (total[0] > kept_max) try writer.print("{d} more {s}\n", .{ total[0] - kept_max, total[1] });
        }
    }

    // ---- private ----

    fn append(notes: *Notes, files: *const Files, code: Code, refused: bool, rank: u32, place: Place, comptime format: []const u8, arguments: anytype) Allocator.Error!void {
        if (rank > kept_max) return;
        const arena = notes.arena.allocator();
        const text = try arena.print(format, arguments);
        const line = files.line(place);
        // A model that a hundred transistors name is wrong once.
        for (notes.rows.items) |note| if (note.line == line and std.mem.eql(u8, note.text, text)) return;
        try notes.rows.append(arena, .{ .code = code, .refused = refused, .path = try arena.dupe(u8, files.rows.items[place.file].path), .line = line, .text = text });
    }
};

/// The most notes of a kind kept: a deck of a million wrong cards says it twenty times.
const kept_max = 20;
