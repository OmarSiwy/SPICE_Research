//! The files of a deck: a path in; its text, once however often it is named,
//! cut into pieces whose words are found on the pool out. A piece is a
//! quarter of a megabyte, so that it and its words stay in a worker's own
//! cache, and opens with a card, so that no card is in two. How a file is cut
//! depends on its bytes alone, so that every worker count finds the same.
//!
//! Contents:
//! - `pub const Piece = struct`: a stretch of a file and its words.
//! - `pub const File = struct`: a file read.
//! - `pub const Files = struct`
//!     - `pub const Error`
//!     - `pub fn copied(files: *const Files, arena: Allocator) Allocator.Error!Files`
//!     - `pub fn open(files: *Files, arena: Allocator, io: std.Io, pool: *exec.Pool, path: []const u8) Error!u32`
//!     - `pub fn add(files: *Files, arena: Allocator, pool: *exec.Pool, path: []const u8, body: []const u8) Allocator.Error!u32`
//!     - `pub fn at(files: *const Files, place: Place) Cursor`
//!     - `pub fn wordAt(files: *const Files, place: Place) []const u8`
//!     - `pub inline fn behind(files: *const Files, place: Place, comptime count: usize) Cursor`
//!     - `pub fn line(files: *const Files, place: Place) u32`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const cursor = @import("cursor.zig");
const index = @import("index.zig");
const Cursor = cursor.Cursor;
const Place = cursor.Place;
const Words = index.Words;

/// The cards of `text[from..to]` of one file.
pub const Piece = struct { file: u32, from: u32, to: u32, words: Words };

/// A file read: its text, `padding` newlines after it, and its pieces, rows
/// `first_piece .. first_piece + pieces` of `Files.pieces`.
pub const File = struct { path: []const u8, text: [*]const u8, bytes: u32, first_piece: u32, pieces: u32 };

/// Every file of a deck, in the order they were first named.
pub const Files = struct {
    rows: std.ArrayList(File) = .empty,
    pieces: std.ArrayList(Piece) = .empty,
    named: std.StringHashMapUnmanaged(u32) = .empty,
    /// Where a value ends that ends before its card does, by its place: `Walker.cut`.
    ends: std.AutoHashMapUnmanaged(Place, u32) = .empty,

    /// Why a file was not read.
    pub const Error = Allocator.Error || std.Io.File.OpenError || std.Io.File.LengthError || std.Io.File.ReadPositionalError || error{TooLarge};

    /// A table of the same files in `arena`, which grows by itself; the texts are shared.
    pub fn copied(files: *const Files, arena: Allocator) Allocator.Error!Files {
        return .{ .rows = try files.rows.clone(arena), .pieces = try files.pieces.clone(arena), .named = try files.named.clone(arena), .ends = try files.ends.clone(arena) };
    }

    /// The row of the file at `path`, read and indexed when it is new. Its
    /// text lives in `arena`. Errors: the system's, and `TooLarge` past 4 GB.
    pub fn open(files: *Files, arena: Allocator, io: std.Io, pool: *exec.Pool, path: []const u8) Error!u32 {
        if (files.named.get(path)) |known| return known;
        var file = try std.Io.Dir.cwd().openFile(io, path, .{});
        defer file.close(io);
        const length = std.math.cast(u32, try file.length(io)) orelse return error.TooLarge;
        if (length > std.math.maxInt(u32) - index.padding) return error.TooLarge;
        const text = try arena.alignedAlloc(u8, .@"64", length + index.padding);
        const got = try file.readPositionalAll(io, text[0..length], 0);
        @memset(text[got..], '\n');
        return files.append(arena, pool, try arena.dupe(u8, path), text.ptr, @intCast(got));
    }

    /// The row of a text in memory, known as `path`, copied into `arena`.
    pub fn add(files: *Files, arena: Allocator, pool: *exec.Pool, path: []const u8, body: []const u8) Allocator.Error!u32 {
        const text = try arena.alignedAlloc(u8, .@"64", body.len + index.padding);
        @memcpy(text[0..body.len], body);
        @memset(text[body.len..], '\n');
        return files.append(arena, pool, try arena.dupe(u8, path), text.ptr, @intCast(body.len));
    }

    /// A cursor at `place`. A value that ends before its card does ends its cursor.
    pub fn at(files: *const Files, place: Place) Cursor {
        const file = files.rows.items[place.file];
        assert(place.at <= file.bytes);
        // Asked before the table is, which asks it itself, but later: 11 instructions a card, 0.8% of reading a row of resistors.
        const end = if (files.ends.count() == 0) null else files.ends.get(place);
        return .{ .text = file.text, .at = place.at, .end = end orelse file.bytes, .file = place.file };
    }

    /// The word at `place`, as the deck writes it.
    pub fn wordAt(files: *const Files, place: Place) []const u8 {
        var cursor_there = files.at(place);
        return cursor_there.word();
    }

    /// A cursor behind the first `count` words of the card at `place`, a name and nodes.
    pub inline fn behind(files: *const Files, place: Place, comptime count: usize) Cursor {
        var there = files.at(place);
        inline for (0..count) |_| _ = there.nodeName();
        return there;
    }

    /// The line of `place`, counted from one: for messages, it reads the file up to there.
    pub fn line(files: *const Files, place: Place) u32 {
        return @intCast(1 + std.mem.countScalar(u8, files.rows.items[place.file].text[0..place.at], '\n'));
    }

    // ---- private ----

    /// Appends the row of a text and finds its words, a piece a chunk.
    fn append(files: *Files, arena: Allocator, pool: *exec.Pool, path: []const u8, text: [*]u8, bytes: u32) Allocator.Error!u32 {
        joinLines(text[0..bytes]);
        const row: u32 = @intCast(files.rows.items.len);
        const first: u32 = @intCast(files.pieces.items.len);
        var from: u32 = 0;
        while (from < bytes) {
            const to = cut(text, from, bytes);
            assert(to > from);
            try files.pieces.append(arena, .{ .file = row, .from = from, .to = to, .words = try .init(arena, to - from) });
            from = to;
        }
        const pieces = files.pieces.items[first..];
        try files.rows.append(arena, .{ .path = path, .text = text, .bytes = bytes, .first_piece = first, .pieces = @intCast(pieces.len) });
        try files.named.put(arena, path, row);
        const task: Task = .{ .text = text, .pieces = pieces };
        pool.run(@intCast(pieces.len), &task, Task.find);
        return row;
    }
};

/// The bytes of a piece, about: with its words it stays within 512 KB of cache.
const piece_bytes: u32 = 1 << 18;

const Task = struct {
    text: [*]const u8,
    pieces: []Piece,

    fn find(task: *const Task, piece: u32, worker: u32) void {
        _ = worker;
        const row = &task.pieces[piece];
        index.find(task.text, row.from, row.to, &row.words);
    }
};

// ---- private ----

/// Writes `\\` at a line's end, which has the next line go on (`inpcom.c`, `chk_for_line_continuation`), as the `+` that
/// says so there. No byte more or less and no line: every place stays what it was. A comment's own is none.
fn joinLines(text: []u8) void {
    var from: usize = 0;
    // For one byte the search goes by vectors, for two it does not: 9 instructions a byte of every deck, 2.7 times all of its reading.
    while (std.mem.findScalarPos(u8, text, from, '\\')) |at| {
        from = at + 1;
        if (from == text.len or text[from] != '\\') continue;
        var stop = at + 2;
        while (stop < text.len and text[stop] != '\n' and text[stop] <= ' ') stop += 1;
        if (stop == text.len or text[stop] != '\n') continue;
        const opened = if (std.mem.findScalarLast(u8, text[0..at], '\n')) |before| before + 1 else 0;
        const first = std.mem.trimStart(u8, text[opened..at], " \t");
        if (first.len > 0 and std.mem.findScalar(u8, "*#$", first[0]) != null) continue;
        @memset(text[at..stop], ' ');
        text[stop - 1 ..][0..2].* = "\n+".*;
        from = stop;
    }
}

/// Where the piece from `from` ends: the first line past its size that opens a card.
fn cut(text: [*]const u8, from: u32, bytes: u32) u32 {
    if (bytes - from <= piece_bytes) return bytes;
    var at = from + piece_bytes;
    while (true) {
        at = @intCast(std.mem.findScalarPos(u8, text[0..bytes], at, '\n') orelse return bytes);
        at += 1;
        var first = at;
        while (first < bytes and text[first] <= ' ') first += 1;
        if (first == bytes) return bytes;
        // A comment is no card, and nothing says a `+` does not follow it.
        if (std.mem.findScalar(u8, "+*#$;/", text[first]) == null) return at;
        at = first;
    }
}

// ---- tests ----

const testing = std.testing;

test "a file cut into pieces has the cards of the file whole" {
    // Oracle: `index.find` over the whole text at once.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var body: std.ArrayList(u8) = .empty;
    defer body.deinit(gpa);
    for (0..60_000) |k| try body.print(gpa, "r{d} a{d} b\n* c\n\n + {d}k ; x\n", .{ k, k, k });
    for ([_]u32{ 1, 3 }) |workers| {
        var pool: exec.Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        var files: Files = .{};
        const row = try files.add(arena.allocator(), &pool, "deck", body.items);
        try testing.expect(files.rows.items[row].pieces > 3);
        var whole: Words = try .init(arena.allocator(), @intCast(body.items.len));
        const text = files.rows.items[row].text;
        index.find(text, 0, @intCast(body.items.len), &whole);
        var word: u32 = 0;
        var card: u32 = 0;
        for (files.pieces.items) |piece| {
            try testing.expectEqualSlices(u32, whole.starts[word..][0..piece.words.starts.len], piece.words.starts);
            try testing.expectEqualStrings(whole.letters[card..][0..piece.words.count()], piece.words.letters);
            for (piece.words.cards[0..piece.words.count()], whole.cards[card..][0..piece.words.count()]) |here, there| try testing.expectEqual(there, here + word);
            word += @intCast(piece.words.starts.len);
            card += piece.words.count();
        }
        try testing.expectEqual(whole.count(), card);
        try testing.expectEqual(@as(u32, 5), files.line(.{ .at = text_line: {
            break :text_line @intCast(std.mem.find(u8, body.items, "r1 ").?);
        }, .file = row }));
    }
}
