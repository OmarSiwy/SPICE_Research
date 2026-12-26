//! One card read byte by byte: where it opens in, its words, its `key=value`
//! pairs and its quoted parts out. The slow twin of `index.zig`, for the
//! cards whose shape is not fixed: a `.model`, a source's waveform, a
//! subcircuit's call. It reads over a card's continuations, the comments
//! between them and its blanks, and stops where the card does.
//! Cites: as `index.zig`.
//!
//! Contents:
//! - `pub const Place = packed struct(u64)`: a byte of a file.
//! - `pub const Called = struct`: a word and its place.
//! - `pub const Item = struct`: one `key=value` or one value alone.
//! - `pub const Cursor = struct`
//!     - `pub fn peek(cursor: *Cursor) u8`
//!     - `pub fn take(cursor: *Cursor, byte: u8) bool`
//!     - `pub fn word(cursor: *Cursor) []const u8`
//!     - `pub fn name(cursor: *Cursor) Key`
//!     - `pub fn nodeName(cursor: *Cursor) Key`
//!     - `pub fn string(cursor: *Cursor) []const u8`
//!     - `pub fn item(cursor: *Cursor) ?Item`
//!     - `pub fn skipValue(cursor: *Cursor) void`
//!     - `pub fn another(cursor: *Cursor) bool`
//!     - `pub fn skipUnbroken(cursor: *Cursor) void`
//!     - `pub fn insideName(cursor: *Cursor) ?[]const u8`
//!     - `pub fn skipEnclosed(cursor: *Cursor, open: u8, close: u8) void`
//!     - `pub fn plainNumber(cursor: Cursor) ?f64`
//!     - `pub fn place(cursor: Cursor) Place`
//!     - `pub fn nextPlace(cursor: *Cursor) Place`
//!     - `pub fn called(cursor: *Cursor) Called`

const std = @import("std");
const assert = std.debug.assert;
const names = @import("names.zig");
const number = @import("number.zig");
const Key = names.Key;

/// Byte `at` of the text of file `file`.
pub const Place = packed struct(u64) { at: u32, file: u32 };

/// A word and where it stands.
pub const Called = struct { at: Place, word: []const u8 };

/// What `item` found: a value named `key`, or alone (zero). The cursor
/// stands before the value.
pub const Item = struct { key: Key, place: Place };

/// A place inside one card.
pub const Cursor = struct {
    text: [*]const u8,
    at: u32,
    /// The bytes of the text, its padding not counted.
    end: u32,
    file: u32,

    /// The next byte of the card that is no blank and in no comment, the
    /// cursor moved to it; zero where the card has ended.
    pub fn peek(cursor: *Cursor) u8 {
        const text = cursor.text;
        while (cursor.at < cursor.end) {
            const byte = text[cursor.at];
            if (byte == '\n') {
                const next = cursor.continued() orelse return 0;
                assert(next > cursor.at);
                cursor.at = next;
            } else if (byte <= ' ') {
                cursor.at += 1;
            } else if (cursor.opensComment(cursor.at)) {
                cursor.at = cursor.lineEnd(cursor.at);
            } else return byte;
        }
        return 0;
    }

    /// Moves past `byte` when it is next, and says whether it was.
    pub fn take(cursor: *Cursor, byte: u8) bool {
        assert(byte != 0);
        const next = cursor.peek() == byte;
        cursor.at += @intFromBool(next);
        return next;
    }

    /// The next word, as `index.zig` cuts them; empty where the card ends or
    /// one of `= ( ) ,` is next.
    pub fn word(cursor: *Cursor) []const u8 {
        if (cursor.peek() == 0) return "";
        const start = cursor.at;
        while (cursor.at < cursor.end and isPart(cursor.text[cursor.at]) and !cursor.opensComment(cursor.at)) cursor.at += 1;
        return cursor.text[start..cursor.at];
    }

    /// The next word as a name; zero where there is none.
    pub fn name(cursor: *Cursor) Key {
        const found = cursor.word();
        return if (found.len == 0) 0 else names.of(found);
    }

    /// The next word as a name, over the parentheses and commas a card may
    /// write around its nodes.
    pub fn nodeName(cursor: *Cursor) Key {
        while (cursor.peek() == '(' or cursor.peek() == ')' or cursor.peek() == ',') cursor.at += 1;
        return cursor.name();
    }

    /// The next word without the quotes around it, blanks inside them kept.
    pub fn string(cursor: *Cursor) []const u8 {
        const quote = cursor.peek();
        if (quote != '"' and quote != '\'') {
            const start = cursor.at;
            while (cursor.at < cursor.end and cursor.text[cursor.at] > ' ') cursor.at += 1;
            return cursor.text[start..cursor.at];
        }
        cursor.at += 1;
        const start = cursor.at;
        while (cursor.at < cursor.end and cursor.text[cursor.at] != quote and cursor.text[cursor.at] != '\n') cursor.at += 1;
        const found = cursor.text[start..cursor.at];
        cursor.at += @intFromBool(cursor.text[cursor.at] == quote);
        return found;
    }

    /// The next `key=value`, or the next value alone; null where the card
    /// ends. The parentheses and commas between them say nothing.
    pub fn item(cursor: *Cursor) ?Item {
        while (true) switch (cursor.peek()) {
            0 => return null,
            '(', ')', ',', '=' => cursor.at += 1,
            '{', '\'', '"' => return .{ .key = 0, .place = cursor.place() },
            else => break,
        };
        const start = cursor.place();
        const found = cursor.word();
        assert(found.len > 0);
        if (cursor.assigns(found)) {
            cursor.at += 1;
            _ = cursor.peek();
            return .{ .key = names.of(found), .place = start };
        }
        cursor.at = start.at;
        return .{ .key = 0, .place = start };
    }

    /// Moves past everything up to the next `key=` or to the card's end, words without a value too: for a look at a card that
    /// is read whole elsewhere. Who reads it takes `skipUnbroken`, or a word such as `uic` is gone unseen.
    pub fn skipValue(cursor: *Cursor) void {
        var first = true;
        while (true) : (first = false) switch (cursor.peek()) {
            0 => return,
            '{' => cursor.skipEnclosed('{', '}'),
            // A parenthesis that touches what it follows is a call's or an expression's;
            // one after a blank may open the rest of the card: `level=1 (vto=0.7)`.
            '(' => if (first or cursor.text[cursor.at - 1] > ' ') cursor.skipEnclosed('(', ')') else {
                cursor.at += 1;
            },
            '\'', '"' => _ = cursor.string(),
            ')', ',', '=' => cursor.at += 1,
            else => {
                const start = cursor.at;
                const found = cursor.word();
                if (!first and cursor.assigns(found)) {
                    cursor.at = start;
                    return;
                }
            },
        };
    }

    /// Whether a list goes on, the cursor then at its next value: behind a comma, or behind a blank where a number or an
    /// expression begins, as ngspice reads `ic=1 0 2`.
    pub fn another(cursor: *Cursor) bool {
        const is_told = cursor.take(',');
        return std.mem.findScalar(u8, "0123456789.+-{'\"", cursor.peek()) != null or is_told;
    }

    /// Moves past one value where ngspice ends it on a card of several and on a call: at the first blank or comma that
    /// no bracket or quote encloses. There it drops what follows; here it is named.
    pub fn skipUnbroken(cursor: *Cursor) void {
        while (cursor.at < cursor.end and !cursor.opensComment(cursor.at)) switch (cursor.text[cursor.at]) {
            '{' => cursor.skipEnclosed('{', '}'),
            '(' => cursor.skipEnclosed('(', ')'),
            '\'', '"' => |quote| {
                cursor.at += 1;
                while (cursor.peek() != 0) {
                    cursor.at += 1;
                    if (cursor.text[cursor.at - 1] == quote) break;
                }
            },
            ',' => return,
            else => |byte| {
                if (byte <= ' ') return;
                cursor.at += 1;
            },
        };
    }

    /// The next word where it is `@device[value]`, a value inside a device,
    /// the cursor moved past it; null, the cursor on what is there, for all else.
    pub fn insideName(cursor: *Cursor) ?[]const u8 {
        if (cursor.peek() != '@') return null;
        const start = cursor.at;
        const end = std.mem.findAnyPos(u8, cursor.text[0..cursor.end], start, "] \t\r\n") orelse return null;
        if (cursor.text[end] != ']') return null;
        cursor.at = @intCast(end + 1);
        return cursor.text[start..cursor.at];
    }

    /// The number at the cursor where the value is that and no more; null for one to compute.
    pub fn plainNumber(cursor: Cursor) ?f64 {
        var at = cursor.at;
        const value = number.read(cursor.text, &at) orelse return null;
        var after = cursor;
        after.at = at;
        return if (std.mem.findScalar(u8, "+-*/^%<>=!&|?:", after.peek()) == null) value else null;
    }

    /// Where the cursor stands.
    pub fn place(cursor: Cursor) Place {
        return .{ .at = cursor.at, .file = cursor.file };
    }

    /// Where the next word stands, the cursor moved to it.
    pub fn nextPlace(cursor: *Cursor) Place {
        _ = cursor.peek();
        return cursor.place();
    }

    /// The next word and its place.
    pub fn called(cursor: *Cursor) Called {
        return .{ .at = cursor.nextPlace(), .word = cursor.word() };
    }

    // ---- private ----

    /// Whether `found`, the word just read, is a key: `=` follows, and is no
    /// half of a comparison.
    fn assigns(cursor: *Cursor, found: []const u8) bool {
        if (cursor.peek() != '=' or cursor.text[cursor.at + 1] == '=') return false;
        return std.mem.findScalar(u8, "<>!", found[found.len - 1]) == null;
    }

    /// Moves past what `open` begins and the `close` that ends it, or to the end of the card.
    pub fn skipEnclosed(cursor: *Cursor, open: u8, close: u8) void {
        var depth: u32 = 0;
        while (cursor.peek() != 0) {
            const byte = cursor.text[cursor.at];
            cursor.at += 1;
            depth += @intFromBool(byte == open);
            depth -= @intFromBool(byte == close);
            if (depth == 0) return;
        }
    }

    fn lineEnd(cursor: *const Cursor, from: u32) u32 {
        return @intCast(std.mem.findScalarPos(u8, cursor.text[0 .. cursor.end + 1], from, '\n') orelse cursor.end);
    }

    /// From the newline the cursor stands at, the byte after the `+` that
    /// continues the card; null when no line does.
    fn continued(cursor: *const Cursor) ?u32 {
        var at = cursor.at;
        while (at < cursor.end) {
            const byte = cursor.text[at];
            if (byte <= ' ') {
                at += 1;
            } else if (byte == '+') {
                return at + 1;
            } else if (byte == '*' or byte == '#' or cursor.opensComment(at)) {
                at = cursor.lineEnd(at);
            } else return null;
        }
        return null;
    }

    fn opensComment(cursor: *const Cursor, at: u32) bool {
        return switch (cursor.text[at]) {
            ';' => true,
            '/' => cursor.text[at + 1] == '/',
            '$' => at == 0 or cursor.text[at - 1] <= ' ' or cursor.text[at - 1] == ',',
            else => false,
        };
    }
};

// ---- private ----

fn isPart(byte: u8) bool {
    return byte > ' ' and byte != '=' and byte != '(' and byte != ')' and byte != ',';
}

// ---- tests ----

const testing = std.testing;
const index = @import("index.zig");

fn cursorOf(arena: std.mem.Allocator, body: []const u8) !Cursor {
    const text = try arena.alloc(u8, body.len + index.padding);
    @memset(text, '\n');
    @memcpy(text[0..body.len], body);
    return .{ .text = text.ptr, .at = 0, .end = @intCast(body.len), .file = 0 };
}

test "a card's items, over its continuations and to its end" {
    // Oracle: the items written out by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var cursor = try cursorOf(arena.allocator(), "m1 d g = 1 (w = {2 * (a+b)}\n* c=3\n\n + l=3 $ x\n+ v=max(a, b) m=1==2 k='a = b' 7\n.end");
    try testing.expectEqualStrings("m1", cursor.word());
    const keys = [_][]const u8{ "", "g", "w", "l", "v", "m", "k" };
    for (keys) |wanted| {
        const found = cursor.item().?;
        try testing.expectEqualStrings(wanted, names.spelled(&found.key));
        cursor.skipValue();
    }
    try testing.expectEqual(@as(?Item, null), cursor.item());
    try testing.expectEqual(@as(u8, 0), cursor.peek());
}

test "the cursor cuts the words the masks cut" {
    // Oracle: `index.find`, which has its own.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var random: std.Random.DefaultPrng = .init(20261223);
    const source = random.random();
    // No quote: the cursor reads quoted text with `string`, the masks do not cut inside it either way.
    const alphabet = "ab1  \t\n\n+*#$;//=(),.";
    for (0..4000) |_| {
        const gpa = arena.allocator();
        const body = try gpa.alloc(u8, source.uintLessThan(usize, 200));
        for (body) |*byte| byte.* = alphabet[source.uintLessThan(usize, alphabet.len)];
        var cursor = try cursorOf(gpa, body);
        var words: index.Words = try .init(gpa, @intCast(body.len));
        index.find(cursor.text, 0, cursor.end, &words);
        for (words.cards[0 .. words.cards.len - 1], words.cards[1..]) |first, last| {
            if (first == last) continue;
            // A card may open with punctuation, which its first word then follows on its line.
            cursor.at = words.starts[first];
            for (first..last) |word| {
                while (std.mem.findScalar(u8, "=(),", cursor.peek()) != null and cursor.peek() != 0) cursor.at += 1;
                try testing.expectEqualStrings(cursor.text[words.starts[word]..words.ends[word]], cursor.word());
            }
            while (std.mem.findScalar(u8, "=(),", cursor.peek()) != null and cursor.peek() != 0) cursor.at += 1;
            try testing.expectEqual(@as(u8, 0), cursor.peek());
        }
        _ = arena.reset(.retain_capacity);
    }
}
