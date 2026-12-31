//! Where the words and the cards of a netlist's text are: bytes in; word
//! starts, word ends, and the first word and first letter of every card out. Text is read 64
//! bytes at a time as bit masks. A comment and the `+` that continues a card
//! vanish in the masks, so a continued card is one run of words and nothing
//! is copied, joined or folded. (`\\` at a line's end is such a `+` by then: `files.zig`.)
//! A word is a run of bytes that are neither blank nor one of `= ( ) ,`.
//! Quotes and braces are bytes of words here: a reader that meets one reads
//! the text itself (`cursor.zig`).
//! Cites: ngspice 47 `frontend/inpcom.c` `inp_stripcomments_line` (`;` and
//! `//` anywhere, `$` after a blank or a comma, none of them inside quotes);
//! ESpice `docs/using/dialects.md` (`*`, `#`, `$`, `;` open a comment line).
//!
//! Contents:
//! - `pub const padding: u32`: the newlines a text ends in.
//! - `pub const Words = struct`: the words and cards of one stretch of text.
//!     - `pub fn count(words: Words) u32`
//!     - `pub fn init(arena: Allocator, bytes: u32) Allocator.Error!Words`
//! - `pub fn find(text: [*]const u8, from: u32, to: u32, words: *Words) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

/// The newlines after the last byte of every text, so that a block, a name
/// or a number is read without asking whether it ends.
pub const padding: u32 = 128;

/// The words of a stretch of text and the first word of each of its cards.
/// Card `c` is the words `cards[c] .. cards[c + 1]`; the list ends in one
/// more entry than there are cards.
pub const Words = struct {
    starts: []u32,
    ends: []u32,
    cards: []u32,
    /// The byte each card opens with, a letter small: which card it is, kept
    /// so that a deck is counted and its dot cards are found without its text.
    letters: []u8,

    /// The cards counted.
    pub fn count(words: Words) u32 {
        return @intCast(words.letters.len);
    }

    /// Room for the most words `bytes` bytes can hold.
    pub fn init(arena: Allocator, bytes: u32) Allocator.Error!Words {
        // Offsets are written eight at a time, so eight more than there can be.
        const room = bytes / 2 + 16;
        return .{ .starts = try arena.alloc(u32, room), .ends = try arena.alloc(u32, room), .cards = try arena.alloc(u32, bytes / 2 + 2), .letters = try arena.alloc(u8, bytes / 2 + 2) };
    }
};

const Half = @Vector(32, u8);

/// 64 bytes, answering questions of all of them as one mask.
const Block = struct {
    low: Half,
    high: Half,

    fn read(text: [*]const u8) Block {
        return .{ .low = text[0..32].*, .high = text[32..64].* };
    }

    inline fn equal(block: Block, byte: u8) u64 {
        const wanted: Half = @splat(byte);
        return join(block.low == wanted, block.high == wanted);
    }

    /// Every byte up to the space is a blank, the newline too.
    inline fn blank(block: Block) u64 {
        const space: Half = @splat(' ');
        return join(block.low <= space, block.high <= space);
    }

    inline fn join(low: @Vector(32, bool), high: @Vector(32, bool)) u64 {
        return @as(u64, @as(u32, @bitCast(low))) | @as(u64, @as(u32, @bitCast(high))) << 32;
    }
};

/// Which quote is open, kept from mark to mark of one line so that a line
/// of many marks is read once.
const Quotes = struct {
    line: u32 = std.math.maxInt(u32),
    read_to: u32 = 0,
    open: u8 = 0,

    /// The bits of `marks` that no quote encloses, `line` being where the
    /// line that crosses into the block at `at` opened.
    fn outside(quotes: *Quotes, text: [*]const u8, at: u32, line: u32, newline: u64, marks: u64) u64 {
        var kept: u64 = 0;
        var left = marks;
        while (left != 0) : (left &= left - 1) {
            const mark = left & (~left +% 1);
            const place = at + @ctz(left);
            const above = newline & (mark - 1);
            const opened = if (above != 0) at + 64 - @clz(above) else line;
            if (opened != quotes.line) quotes.* = .{ .line = opened, .read_to = opened };
            for (text[quotes.read_to..place]) |byte| {
                if (quotes.open == 0) {
                    if (byte == '\'' or byte == '"') quotes.open = byte;
                } else if (byte == quotes.open) quotes.open = 0;
            }
            quotes.read_to = place;
            kept |= if (quotes.open == 0) mark else 0;
        }
        return kept;
    }
};

/// Finds the words and cards of `text[from..to]` and cuts `words` to them.
/// `from` must open a line, and the line at `to` must open a card, so that
/// no card crosses out. Offsets are from the start of `text`.
/// Asserts that `words` holds room for them.
pub fn find(text: [*]const u8, from: u32, to: u32, words: *Words) void {
    assert(from <= to);
    assert(words.starts.len >= (to - from) / 2 + 16);
    var word_open: u64 = 0; // the byte before is part of a word
    var line_open: u64 = 1; // the byte before ended a line
    var leading: u64 = 0; // only blanks since the line opened
    var separated: u64 = 1; // the byte before is a blank or a comma
    var comment: u64 = 0; // inside a comment
    var line: u32 = from; // where the line at hand opened
    var quotes: Quotes = .{};
    var starts: usize = 0;
    var ends: usize = 0;
    var cards: usize = 0;
    var at = from;
    while (at < to) : (at += 64) {
        const block: Block = .read(text + at);
        const inside: u64 = if (to - at >= 64) std.math.maxInt(u64) else (@as(u64, 1) << @intCast(to - at)) - 1;
        const newline = block.equal('\n') | ~inside;
        const blank = block.blank() | ~inside;
        const comma = block.equal(',');
        const punctuation = comma | block.equal('=') | block.equal('(') | block.equal(')');

        // The first byte of a line that is no blank: the open bit carried through the blanks.
        const opens = (newline << 1) | line_open | leading;
        const spaces = blank & ~newline;
        const carried, leading = overflow(spaces, opens & spaces);
        const first = ((carried & ~spaces) | (opens & ~spaces)) & ~newline;

        const slash = block.equal('/');
        const slashes = slash & (slash >> 1 | @as(u64, @intFromBool(text[at + 64] == '/')) << 63);
        const dollar = block.equal('$') & ((blank | comma) << 1 | separated);
        var inline_marks = (block.equal(';') | slashes | dollar) & inside;
        // Rare, and the one place a quote matters: each mark is looked at alone.
        if (inline_marks != 0) inline_marks = quotes.outside(text, at, line, newline, inline_marks);
        const marks = (first & (block.equal('*') | block.equal('#'))) | inline_marks | comment;
        // From a mark to the end of its line.
        const written = ~newline;
        const swept, comment = overflow(written, marks & written);
        const comments = ((swept ^ written) & written) | (marks & written);

        const continues = first & block.equal('+');
        const word = ~(blank | punctuation | comments | continues);
        const before = word << 1 | word_open;
        const started = word & ~before;
        const ended = ~word & before;
        starts = store(words.starts, starts, started, at);
        ends = store(words.ends, ends, ended, at);
        // The rank among the words of each byte that opens a card.
        var openings = first & ~(continues | comments);
        const rank = starts - @popCount(started);
        while (openings != 0) : (openings &= openings - 1) {
            const lower = (openings & (~openings +% 1)) - 1;
            words.cards[cards] = @intCast(rank + @popCount(started & lower));
            words.letters[cards] = std.ascii.toLower(text[at + @ctz(openings)]);
            cards += 1;
        }

        word_open = word >> 63;
        line_open = newline >> 63;
        separated = (blank | comma) >> 63;
        line = if (newline != 0) at + 64 - @clz(newline) else line;
    }
    if (ends < starts) {
        words.ends[ends] = to;
        ends += 1;
    }
    assert(starts == ends);
    words.cards[cards] = @intCast(starts);
    words.* = .{ .starts = words.starts[0..starts], .ends = words.ends[0..ends], .cards = words.cards[0 .. cards + 1], .letters = words.letters[0..cards] };
}

// ---- private ----

/// The sum of two masks and its carry, as the next block takes it.
inline fn overflow(a: u64, b: u64) struct { u64, u64 } {
    const sum, const carry = @addWithOverflow(a, b);
    return .{ sum, carry };
}

/// Appends the offset of every bit of `mask` to `out`, eight at a time:
/// the count of a block's words is no branch but the loop's own.
inline fn store(out: []u32, count: usize, mask: u64, at: u32) usize {
    var left = mask;
    const stop = count + @popCount(mask);
    assert(stop + 8 <= out.len);
    var next = count;
    while (next < stop) : (next += 8) {
        inline for (0..8) |offset| {
            out[next + offset] = at +% @ctz(left);
            left &= left -% 1;
        }
    }
    return stop;
}

// ---- tests ----

const testing = std.testing;

/// The oracle of `find`: one byte at a time, one state, the rules as
/// ngspice's reader states them. Shares no code with the masks.
fn findPlainly(arena: Allocator, text: []const u8, starts: *std.ArrayList(u32), ends: *std.ArrayList(u32), cards: *std.ArrayList(u32)) !void {
    var at: usize = 0;
    while (at < text.len) {
        const stop = std.mem.findScalarPos(u8, text, at, '\n') orelse text.len;
        defer at = stop + 1;
        var i = at;
        while (i < stop and text[i] <= ' ') i += 1;
        if (i == stop or text[i] == '*' or text[i] == '#') continue;
        if (text[i] == '+') {
            i += 1;
        } else {
            const slashes = text[i] == '/' and i + 1 < text.len and text[i + 1] == '/';
            if (text[i] == ';' or text[i] == '$' or slashes) continue;
            try cards.append(arena, @intCast(starts.items.len));
        }
        // A quote opened before a word or before a mark counts from the line's first byte.
        var open: u8 = 0;
        for (text[at..i]) |byte| assert(byte != '\'' and byte != '"');
        var word = false;
        while (i < stop) : (i += 1) {
            const byte = text[i];
            const separated = i == 0 or text[i - 1] <= ' ' or text[i - 1] == ',';
            const slashes = byte == '/' and i + 1 < text.len and text[i + 1] == '/';
            if (open == 0 and (byte == ';' or slashes or (byte == '$' and separated))) break;
            if (open == 0) {
                if (byte == '\'' or byte == '"') open = byte;
            } else if (byte == open) open = 0;
            const part = byte > ' ' and std.mem.findScalar(u8, "=(),", byte) == null;
            if (part and !word) try starts.append(arena, @intCast(i));
            if (!part and word) try ends.append(arena, @intCast(i));
            word = part;
        }
        if (word) try ends.append(arena, @intCast(i));
    }
    try cards.append(arena, @intCast(starts.items.len));
}

fn expectSame(arena: Allocator, body: []const u8, shift: u32) !void {
    const text = try arena.alloc(u8, shift + body.len + padding);
    @memset(text, '\n');
    @memcpy(text[shift..][0..body.len], body);
    const to: u32 = @intCast(shift + body.len);
    var words: Words = try .init(arena, @intCast(body.len));
    find(text.ptr, shift, to, &words);
    var starts: std.ArrayList(u32) = .empty;
    var ends: std.ArrayList(u32) = .empty;
    var cards: std.ArrayList(u32) = .empty;
    try findPlainly(arena, body, &starts, &ends, &cards);
    for ([_][]u32{ starts.items, ends.items }) |list| for (list) |*offset| {
        offset.* += shift;
    };
    try testing.expectEqualSlices(u32, starts.items, words.starts);
    try testing.expectEqualSlices(u32, ends.items, words.ends);
    try testing.expectEqualSlices(u32, cards.items, words.cards);
}

test "find joins continued cards and drops comments" {
    // Oracle: the words and cards counted by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const body = "r1 a b 1k ; c1 a\n* note\n+ m=2\n  v1 a 0 $ x\n.include 'a//b;c' // d\n";
    try expectSame(arena.allocator(), body, 0);
    var words: Words = try .init(arena.allocator(), body.len);
    const text = try std.mem.concat(arena.allocator(), u8, &.{ body, &@as([padding]u8, @splat('\n')) });
    find(text.ptr, 0, body.len, &words);
    try testing.expectEqualSlices(u32, &.{ 0, 6, 9, 11 }, words.cards);
    try testing.expectEqualStrings("rv.", words.letters);
    try testing.expectEqualStrings("2", text[words.starts[5]..words.ends[5]]);
    try testing.expectEqualStrings("'a//b;c'", text[words.starts[10]..words.ends[10]]);
}

test "find gives the plain reader's words on random text at every alignment" {
    // Oracle: `findPlainly`, one byte at a time.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var random: std.Random.DefaultPrng = .init(20261223);
    const source = random.random();
    // Few letters, so that marks meet block edges, quotes and each other often.
    const alphabet = "ab1  \t\n\n+*#$;//'\"=(),.";
    for (0..4000) |round| {
        const body = try arena.allocator().alloc(u8, source.uintLessThan(usize, 300));
        for (body) |*byte| byte.* = alphabet[source.uintLessThan(usize, alphabet.len)];
        try expectSame(arena.allocator(), body, @intCast(round % 64));
        _ = arena.reset(.retain_capacity);
    }
}
