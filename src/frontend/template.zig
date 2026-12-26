//! The elements of one body as columns: its cards in; per letter one row a
//! card, its nodes as numbers and its plain value out. Everything that needs
//! a parameter or a model is left as a place in the text. A body is read
//! once, however often it is called, and what follows the nodes of a
//! transistor or a call is ranked like a name: two cards that end in the
//! same text mean the same, so the later stages read each text once.
//! The stretches of a body are read side by side: a first pass counts each,
//! which says where its rows go.
//! Cites: ngspice 47 `spicelib/parser/inp2*.c` for the nodes of each letter,
//! `frontend/subckt.c` (`.global` nodes and ground are no subcircuit's own).
//!
//! Contents:
//! - `pub const ground: u32`, `pub const global_bit: u32`, `pub const port_bit: u32`, `pub const inner_bit: u32`: nodes that are no body's own.
//! - `pub const Rows = struct`: the cards of one letter.
//! - `pub const Template = struct`
//!     - `pub fn of(template: *const Template, letter: u8) *const Rows`
//!     - `pub fn numberOf(template: *const Template, outline: *const Outline, name: Key) ?u32`
//!     - `pub fn spelling(template: *const Template, files: *const Files, node: u32) []const u8`
//! - `pub fn references(letter: u8) u32`: the nodes a card of that letter names.
//! - `pub fn isForm(name: Key) bool`: whether it opens a controlled source's other forms.
//! - `pub fn isLinear(letter: u8, name: Key) bool`: whether it is the word that says a controlled source is a linear one.
//! - `pub fn read(arena: Allocator, scratch: Allocator, outline: *const Outline, pool: *exec.Pool, notes: *Notes, scope: u32, apart: bool) Notes.Error!Template`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const cursors = @import("cursor.zig");
const names = @import("names.zig");
const number = @import("number.zig");
const outlines = @import("outline.zig");
const Files = @import("files.zig").Files;
const Words = @import("index.zig").Words;
const Notes = @import("notes.zig").Notes;
const Key = names.Key;
const Outline = outlines.Outline;
const Place = cursors.Place;

/// The reference node, as every body numbers it.
pub const ground: u32 = std.math.maxInt(u32);

/// Set in the number of a `.global` node, whose row the rest is.
pub const global_bit: u32 = 1 << 31;

/// Set in the number of a node the body's own card lists, whose rank there the rest is.
pub const port_bit: u32 = 1 << 30;

/// Set in the number of a node of the reader's own that a formula follows: the rest is its row of `Variant.inner`.
pub const inner_bit: u32 = 1 << 29;

/// The cards of one letter, in the deck's order.
pub const Rows = struct {
    place: []Place = &.{},
    /// Where in `Template.nodes` the card's nodes begin.
    node: []u32 = &.{},
    /// For R, C, L, V and I the value; NaN for a card that is more than its
    /// nodes and a number, to be read at its place. For X the nodes it names.
    value: []f64 = &.{},
    /// Whether any value is NaN.
    has_text: bool = false,
    /// For the other letters what follows the nodes, by rank, and the first
    /// row of each rank.
    tail: []u32 = &.{},
    first: []u32 = &.{},
};

/// The elements of one body.
pub const Template = struct {
    scope: u32,
    letters: [26]Rows,
    /// Per node a card names, its number: a node of this body by rank of
    /// first appearance, or one of the marked ones above.
    nodes: []u32,
    /// Per node of this body where it is first named.
    named: []Place,

    /// The rows of `letter`, a small one.
    pub fn of(template: *const Template, letter: u8) *const Rows {
        return &template.letters[letter - 'a'];
    }

    /// The number of the node called `name` in this body; null where no card is at one.
    // ponytail: one node after the other, each of a formula's; a table by name if a body ever has thousands of both.
    pub fn numberOf(template: *const Template, outline: *const Outline, name: Key) ?u32 {
        if (name == ground_key) return ground;
        for (outline.globals.items, 0..) |other, row| if (other == name) return global_bit | @as(u32, @intCast(row));
        for (outline.scopes.items[template.scope].ports, 0..) |other, port| if (other == name) return port_bit | @as(u32, @intCast(port));
        for (0..template.named.len) |node| if (names.of(template.spelling(&outline.files, @intCast(node))) == name) return @intCast(node);
        return null;
    }

    /// The name of the body's own node `node`, as the deck first writes it.
    pub fn spelling(template: *const Template, files: *const Files, node: u32) []const u8 {
        return files.wordAt(template.named[node]);
    }
};

/// A name and the number it has whatever its rank.
const Fixed = struct { Key, u32 };

const ground_key = names.of("0");
const off_key = names.of("off");
const table_key = names.of("table");

/// The words that open a controlled source's other forms, where a linear one names its third node.
const forms: std.StaticStringMap(void) = .initComptime(.{
    .{"value"}, .{"vol"},         .{"cur"},   .{"poly"},  .{"table"}, .{"laplace"}, .{"pole"}, .{"delay"}, .{"pwl"},
    .{"freq"},  .{"vcr"},         .{"vccap"}, .{"opamp"}, .{"npwl"},  .{"ppwl"},    .{"and"},  .{"nand"},  .{"or"},
    .{"nor"},   .{"transformer"}, .{"vcvs"},  .{"vccs"},
});

/// What one stretch holds; after the sums, where its rows begin.
const Tally = struct {
    /// Per letter, and last those that open with none.
    cards: [27]u32 = @splat(0),
    nodes: u32 = 0,
    /// The first card of the stretch that is cut short or no element, one more than its row; zero for none.
    fault: u32 = 0,
    /// A bit per letter with a card that is more than a number.
    texts: u32 = 0,
};

/// The columns every stretch writes its own rows of.
const Reader = struct {
    outline: *const Outline,
    scope: u32,
    stretches: []const outlines.Stretch,
    tallies: []Tally,
    letters: [26]Rows = @splat(.{}),
    references: []Key = &.{},
    named: []Place = &.{},
    tails: [26][]Key = @splat(&.{}),
    /// Per card thirty-two bits of its own name.
    marks: [26][]u32 = @splat(&.{}),

    fn count(reader: *const Reader, stretch: u32, worker: u32) void {
        _ = worker;
        const row = reader.stretches[stretch];
        const words = reader.outline.files.pieces.items[row.piece].words;
        var tally: Tally = .{};
        for (words.letters[row.first..row.last]) |letter| tally.cards[@min(letter -% 'a', 26)] += 1;
        for (tally.cards[0..26], 'a'..) |cards, letter| tally.nodes += cards * references(@intCast(letter));
        if (tally.cards['x' - 'a'] != 0) {
            const text = reader.outline.files.rows.items[reader.outline.files.pieces.items[row.piece].file].text;
            for (row.first..row.last) |card| {
                if (words.letters[card] == 'x') tally.nodes += calledNodes(text, words, words.cards[card], words.cards[card + 1]);
            }
        }
        reader.tallies[stretch] = tally;
    }

    fn fill(reader: *const Reader, stretch: u32, worker: u32) void {
        _ = worker;
        const row = reader.stretches[stretch];
        const piece = reader.outline.files.pieces.items[row.piece];
        const words = piece.words;
        const text = reader.outline.files.rows.items[piece.file].text;
        var next = reader.tallies[stretch];
        for (words.letters[row.first..row.last], row.first..) |letter, card| {
            const first = words.cards[card];
            const stop = words.cards[card + 1];
            if (letter -% 'a' >= 26) {
                next.fault = if (next.fault == 0) @intCast(card + 1) else next.fault;
                continue;
            }
            const rows = &reader.letters[letter - 'a'];
            const own = next.cards[letter - 'a'];
            next.cards[letter - 'a'] += 1;
            const place: Place = .{ .at = words.starts[first], .file = piece.file };
            rows.place[own] = place;
            reader.marks[letter - 'a'][own] = names.mark(names.key(text, words.starts[first], words.ends[first]));
            rows.node[own] = next.nodes;
            const nodes = if (letter == 'x') calledNodes(text, words, first, stop) else references(letter);
            var given = nodes;
            if (letter == 'q' and (first + 5 >= stop or reader.isModel(names.key(text, words.starts[first + 4], words.ends[first + 4])))) given = 3;
            // Three nodes and a model, then nothing, a `key=` or `off`.
            if (letter == 'm' and first + 4 < stop and (first + 5 >= stop or assigned(text, words.ends[first + 5]) or
                (words.ends[first + 5] - words.starts[first + 5] == 3 and names.key(text, words.starts[first + 5], words.ends[first + 5]) == off_key and
                    reader.isModel(names.key(text, words.starts[first + 4], words.ends[first + 4]))))) given = 3;
            if (letter == 'n') given = for (first + 2..@max(first + 2, @min(stop, first + nodes + 2))) |word| {
                if (reader.isModel(names.key(text, words.starts[word], words.ends[word]))) break @intCast(word - first - 1);
            } else 4;
            // The word that may stand between a linear source's two pairs of nodes.
            var said: u32 = 0;
            if ((letter == 'e' or letter == 'g') and first + 3 < stop) {
                const third = names.key(text, words.starts[first + 3], words.ends[first + 3]);
                if (isLinear(letter, third)) said = 1 else if (isForm(third)) given = 2;
            }
            // Something follows the nodes of every card but a source's: a value, a model, a name.
            const whole = first + given + said + 1 + @intFromBool(letter != 'v' and letter != 'i') <= stop;
            if (!whole) {
                next.fault = if (next.fault == 0) @intCast(card + 1) else next.fault;
                given = 0;
            }
            for (reader.references[next.nodes..][0..nodes], reader.named[next.nodes..][0..nodes], first + 1..) |*reference, *named, nth| {
                const there = nth < first + 1 + given;
                const word = if (nth > first + 2) nth + said else nth;
                reference.* = if (there) names.key(text, words.starts[word], words.ends[word]) else ground_key;
                named.* = if (there) .{ .at = words.starts[word], .file = piece.file } else place;
            }
            next.nodes += nodes;
            if (hasValue(letter)) {
                const value = if (whole) plainValue(text, words, letter, first + 3, stop) else 0;
                rows.value[own] = value;
                next.texts |= @as(u32, @intFromBool(std.math.isNan(value))) << @intCast(letter - 'a');
            } else {
                if (letter == 'x') rows.value[own] = @floatFromInt(nodes);
                // Nodes count where the card's meaning hangs on them: a switch and a table may be formulas of them, and one
                // transistor's three are another's fourth missing.
                const behind = first + 1 + given + said;
                const is_table = (letter == 'e' or letter == 'g') and given == 4 and whole and names.key(text, words.starts[behind], words.ends[behind]) == table_key;
                const from = if (letter == 's' or is_table) first + 1 else behind;
                const tail = if (whole) names.key(text, words.starts[from], words.ends[stop - 1]) else ground_key;
                reader.tails[letter - 'a'][own] = tail ^ @as(Key, if (letter == 'm' or letter == 'n') given else 0) << 124;
            }
        }
        reader.tallies[stretch].fault = next.fault;
        reader.tallies[stretch].texts = next.texts;
    }

    /// Refuses the first card of each stretch that could not be read.
    fn tellFaults(reader: *const Reader, notes: *Notes) Notes.Error!void {
        for (reader.stretches, reader.tallies) |stretch, tally| {
            if (tally.fault == 0) continue;
            const piece = reader.outline.files.pieces.items[stretch.piece];
            const place: Place = .{ .at = piece.words.starts[piece.words.cards[tally.fault - 1]], .file = piece.file };
            const letter = piece.words.letters[tally.fault - 1];
            if (std.ascii.isAlphabetic(letter))
                try notes.fault(&reader.outline.files, .form, place, "this card ends before its nodes and what follows them", .{})
            else
                try notes.fault(&reader.outline.files, .unsupported, place, "no element's name opens with '{c}'", .{letter});
        }
        return notes.settled();
    }

    /// Refuses an element whose name one before it in this body has.
    fn refuseTwin(reader: *const Reader, scratch: Allocator, notes: *Notes) Notes.Error!void {
        const files = &reader.outline.files;
        for (&reader.letters, &reader.marks) |*rows, marks| {
            if (marks.len < 2) continue;
            // Rows, one more than each; as many slots again stay empty.
            const slots = try scratch.alloc(u32, std.math.ceilPowerOfTwoAssert(usize, 2 * marks.len));
            defer scratch.free(slots);
            @memset(slots, 0);
            for (marks, 0..) |mark, row| {
                var slot = mark & (slots.len - 1);
                while (slots[slot] != 0) : (slot = (slot + 1) & (slots.len - 1)) {
                    const before = slots[slot] - 1;
                    if (marks[before] != mark) continue;
                    const there, const here = .{ rows.place[before], rows.place[row] };
                    const word = files.wordAt(here);
                    if (names.of(files.wordAt(there)) != names.of(word)) continue;
                    return notes.refuse(files, .structure, here, "'{s}' is there already, at {s}:{d}: an element has a name of its own", .{ word, files.rows.items[there.file].path, files.line(there) });
                }
                slots[slot] = @intCast(row + 1);
            }
        }
    }

    /// Whether `name` is a model where this body is written.
    fn isModel(reader: *const Reader, name: Key) bool {
        var scope = reader.scope;
        while (scope != outlines.none) : (scope = reader.outline.scopes.items[scope].up) {
            if (reader.outline.scopes.items[scope].models.contains(name)) return true;
        }
        return false;
    }
};

/// The nodes a card of `letter` names, where the letter fixes them: for Q
/// the substrate counted; none for X and for a letter that names no element.
pub fn references(letter: u8) u32 {
    return switch (letter) {
        'r', 'c', 'l', 'v', 'i', 'd', 'b', 'f', 'h', 'w' => 2,
        'j', 'z', 'u' => 3,
        'm', 'q', 'e', 'g', 's', 't', 'o', 'y' => 4,
        // As many as its model has, which is no more.
        'n' => 5,
        else => 0,
    };
}

/// Whether `name`, where a linear controlled source names its third node, opens another form of it.
pub fn isForm(name: Key) bool {
    return forms.has(names.spelled(&name));
}

/// Whether `name`, where the source `letter` names what it follows, only says that it is a linear one.
pub fn isLinear(letter: u8, name: Key) bool {
    return name == switch (letter) {
        'e' => comptime names.of("vcvs"),
        'g' => comptime names.of("vccs"),
        'f' => comptime names.of("cccs"),
        'h' => comptime names.of("ccvs"),
        else => return false,
    };
}

/// Reads the cards of `scope`. `apart`: elements of one text are not one,
/// for each is worked out with numbers of its own. The template lives in
/// `arena`; what is not kept is asked of `scratch`. Errors: `Refused`, once every stretch was read, and `OutOfMemory`.
pub fn read(arena: Allocator, scratch: Allocator, outline: *const Outline, pool: *exec.Pool, notes: *Notes, scope: u32, apart: bool) Notes.Error!Template {
    const stretches = outline.scopes.items[scope].stretches.items;
    const tallies = try scratch.alloc(Tally, stretches.len);
    defer scratch.free(tallies);
    var reader: Reader = .{ .outline = outline, .scope = scope, .stretches = stretches, .tallies = tallies };
    pool.run(@intCast(stretches.len), &reader, Reader.count);

    // Where each stretch's rows and nodes go: the sum of those before it.
    var total: Tally = .{};
    for (tallies) |*tally| {
        const own = tally.*;
        tally.* = total;
        for (&total.cards, own.cards) |*sum, cards| sum.* += cards;
        total.nodes += own.nodes;
    }
    assert(total.nodes < inner_bit);
    var tail_count: usize = 0;
    for (total.cards[0..26], 'a'..) |cards, letter| tail_count += if (hasValue(@intCast(letter))) 0 else cards;
    reader.references = try scratch.alloc(Key, total.nodes);
    defer scratch.free(reader.references);
    reader.named = try scratch.alloc(Place, total.nodes);
    defer scratch.free(reader.named);
    const tail_keys = try scratch.alloc(Key, tail_count);
    defer scratch.free(tail_keys);
    var next_tail: usize = 0;
    var card_count: usize = 0;
    for (total.cards[0..26]) |cards| card_count += cards;
    const marks = try scratch.alloc(u32, card_count);
    defer scratch.free(marks);
    var next_mark: usize = 0;
    for (&reader.letters, &reader.tails, &reader.marks, total.cards[0..26], 'a'..) |*rows, *tails, *own, cards, letter| {
        own.* = marks[next_mark..][0..cards];
        next_mark += cards;
        rows.place = try arena.alloc(Place, cards);
        rows.node = try arena.alloc(u32, cards);
        if (hasValue(@intCast(letter)) or letter == 'x') rows.value = try arena.alloc(f64, cards);
        if (hasValue(@intCast(letter))) continue;
        tails.* = tail_keys[next_tail..][0..cards];
        next_tail += cards;
    }
    assert(next_tail == tail_count);
    pool.run(@intCast(stretches.len), &reader, Reader.fill);
    try reader.tellFaults(notes);
    try reader.refuseTwin(scratch, notes);
    for (tallies) |tally| for (&reader.letters, 0..) |*rows, letter| {
        rows.has_text = rows.has_text or tally.texts >> @intCast(letter) & 1 != 0;
    };

    for (&reader.letters, &reader.tails) |*rows, tails| if (tails.len != 0) {
        rows.tail = try arena.alloc(u32, tails.len);
        if (apart) {
            for (rows.tail, 0..) |*tail, row| tail.* = @intCast(row);
            rows.first = rows.tail;
        } else rows.first = try rank(arena, scratch, &.{}, tails, rows.tail, null);
    };
    // Calls that end in one text are read once, and the first alone is held against its subcircuit.
    const calls = &reader.letters['x' - 'a'];
    for (calls.value, calls.tail, calls.place) |count, tail, place| {
        const before = calls.value[calls.first[tail]];
        if (count != before) try notes.fault(&outline.files, .form, place, "this call names {d} nodes, and a call of the same before it {d}", .{ count, before });
    }
    try notes.settled();
    var fixed: std.ArrayList(Fixed) = .empty;
    defer fixed.deinit(scratch);
    const scope_ports = outline.scopes.items[scope].ports;
    // The word `ground` is looked for once the names are known, and they are ranked anew where it is one of them.
    const is_told = std.mem.findScalar(Key, outline.globals.items, names.ground) != null or std.mem.findScalar(Key, scope_ports, names.ground) != null;
    for (names.grounds) |name| if (name != names.ground or is_told) try fixed.append(scratch, .{ name, ground });
    for (outline.globals.items, 0..) |name, row| try fixed.append(scratch, .{ name, global_bit | @as(u32, @intCast(row)) });
    for (scope_ports, 0..) |name, port| try fixed.append(scratch, .{ name, port_bit | @as(u32, @intCast(port)) });
    const nodes = try arena.alloc(u32, total.nodes);
    var used: ?u32 = null;
    var first = try rank(arena, scratch, fixed.items, reader.references, nodes, &used);
    if (used) |word| if (word != ground) {
        try notes.once(&outline.files, .ignored, reader.named[first[word]], names.ground_note);
        try fixed.append(scratch, .{ names.ground, ground });
        first = try rank(arena, scratch, fixed.items, reader.references, nodes, &used);
    };
    const named = try arena.alloc(Place, first.len);
    for (named, first) |*place, reference| place.* = reader.named[reference];
    return .{ .scope = scope, .letters = reader.letters, .nodes = nodes, .named = named };
}

// ---- private ----

/// Whether a card of `letter` is, at its plainest, two nodes and a number.
fn hasValue(letter: u8) bool {
    return switch (letter) {
        'r', 'c', 'l', 'v', 'i' => true,
        else => false,
    };
}

/// The nodes of a call: its words between its own name and the last one
/// before its parameters, which is the subcircuit's.
fn calledNodes(text: [*]const u8, words: Words, first: u32, stop: u32) u32 {
    var last = first + 1;
    while (last < stop) : (last += 1) {
        if (assigned(text, words.ends[last])) break;
        if (words.ends[last] - words.starts[last] == 7 and names.key(text, words.starts[last], words.ends[last]) == comptime names.of("params:")) break;
    }
    return last - @min(last, first + 2);
}

/// Whether a `=` follows the word that ends at `end`, blanks between them or not.
fn assigned(text: [*]const u8, end: u32) bool {
    var at = end;
    while (text[at] == ' ' or text[at] == '\t') at += 1;
    return text[at] == '=' and text[at + 1] != '=';
}

/// The value of a card that is no more than its nodes and a number, `dc`
/// before a source's or not; NaN for every other, which is read again. A
/// source of no value stands at zero, as in ngspice.
fn plainValue(text: [*]const u8, words: Words, letter: u8, after: u32, stop: u32) f64 {
    if (after == stop) return 0;
    var word = after;
    if ((letter == 'v' or letter == 'i') and stop == after + 2 and names.key(text, words.starts[word], words.ends[word]) == comptime names.of("dc")) word += 1;
    if (word + 1 != stop) return std.math.nan(f64);
    var at = words.starts[word];
    const value = number.read(text, &at) orelse return std.math.nan(f64);
    // A word that goes on after its number is an expression; one past the greatest number is refused by who reads it again.
    return if (at == words.ends[word] and std.math.isFinite(value)) value else std.math.nan(f64);
}

/// Ranks `keys` into `ids`, those of `fixed` apart, and returns per rank the
/// first of `keys` that has it, in `arena`. `word`: what `ground` got, null where no key is that.
fn rank(arena: Allocator, scratch: Allocator, fixed: []const Fixed, keys: []const Key, ids: []u32, word: ?*?u32) Allocator.Error![]u32 {
    var held: std.heap.ArenaAllocator = .init(scratch);
    defer held.deinit();
    var ranks: names.Ranks = try .init(held.allocator());
    for (fixed) |pair| try ranks.fix(pair[0], pair[1]);
    const first = try held.allocator().alloc(u32, keys.len + 1);
    try ranks.rankAll(keys, ids, first);
    if (word) |found| found.* = ranks.find(names.ground);
    return arena.dupe(u32, first[0..ranks.count]);
}

// ---- tests ----

const testing = std.testing;
const walk = @import("walk.zig").walk;

/// Reads the body `scope` of the deck `body` on `workers` workers.
fn readDeck(arena: Allocator, body: []const u8, workers: u32, scope: u32, notes: *Notes) !Template {
    var pool: exec.Pool = try .init(testing.allocator, testing.io, workers);
    defer pool.deinit(testing.allocator);
    const outline = try arena.create(Outline);
    outline.* = .{};
    try walk(outline, arena, testing.io, &pool, notes, try outline.files.add(arena, &pool, "deck", body));
    const template = try read(arena, testing.allocator, outline, &pool, notes, scope, false);
    if (template.named.len > 0) try testing.expectEqualStrings("Alpha", template.spelling(&outline.files, 0));
    return template;
}

test "a body's cards become columns" {
    // Oracle: the rows written by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: Notes = .init(testing.allocator);
    defer notes.deinit();
    const deck =
        \\title
        \\.global vdd
        \\.model n nmos level=1
        \\.model q1 npn
        \\.subckt cell a y
        \\m1 Alpha a gnd 0 n w=1u l=1u
        \\m2 y a vdd 0 n W=1U L=1U
        \\m3 y a vdd q1 off
        \\r1 (y, alpha) 2k
        \\+ ; c
        \\r2 y a {rr} tc1=1
        \\q1 y a 0 q1 2
        \\q2 y a 0 y q1 2
        \\v1 y 0 dc 1.8
        \\v2 y 0 pulse(0 1)
        \\x1 y a other w = 2
        \\e1 y 0 value={v(a)}
        \\.ends
    ;
    const template = try readDeck(arena.allocator(), deck, 1, 1, &notes);
    const vdd = global_bit | 0;
    const a = port_bit | 0;
    const y = port_bit | 1;
    try testing.expectEqualSlices(u32, &.{ 0, a, ground, ground, y, a, vdd, ground, y, a, vdd, ground, y, 0, y, a, y, a, ground, ground, y, a, ground, y, y, ground, y, ground, y, a, y, ground, ground, ground }, template.nodes);
    try testing.expectEqualSlices(u32, &.{ 0, 0, 1 }, template.of('m').tail);
    try testing.expectEqualSlices(u32, &.{ 0, 0 }, template.of('q').tail);
    try testing.expectEqual(@as(f64, 2000), template.of('r').value[0]);
    try testing.expect(std.math.isNan(template.of('r').value[1]));
    try testing.expectEqual(@as(f64, 1.8), template.of('v').value[0]);
    try testing.expect(std.math.isNan(template.of('v').value[1]));
    try testing.expectEqual(@as(f64, 2), template.of('x').value[0]);
    try testing.expectEqual(@as(usize, 1), template.named.len);
}

test "the workers do not show in the columns" {
    // Oracle: one worker's columns; the deck is of several pieces.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var notes: Notes = .init(gpa);
    defer notes.deinit();
    var body: std.ArrayList(u8) = .empty;
    defer body.deinit(gpa);
    try body.appendSlice(gpa, "t\nrfirst Alpha b 1\n");
    for (0..30_000) |k| try body.print(gpa, "r{d} n{d} n{d} {d}\nm{d} n{d} n{d} 0 0 mod w={d}u\n", .{ k, k, k + 1, k + 1, k, k, k / 2, k % 7 });
    const one = try readDeck(arena.allocator(), body.items, 1, 0, &notes);
    const four = try readDeck(arena.allocator(), body.items, 4, 0, &notes);
    try testing.expectEqualDeep(one, four);
    try testing.expectEqual(@as(usize, 30_003), one.named.len);
    try testing.expectEqual(@as(usize, 7), one.of('m').first.len);
}

test "a card cut short is refused by its line" {
    // Oracle: by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ "t\nr1 a b 1\nm1 a b\n", "t\nr1 a b 1\nr2 a b\n", "t\nr1 a b 1\nx1\n", "t\nr1 a b 1\n%x a b 1\n", "t\nr1 a b 1\nd1 a b\n" }) |deck| {
        var notes: Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, readDeck(arena.allocator(), deck, 1, 0, &notes));
        try testing.expectEqual(@as(u32, 3), notes.rows.items[0].line);
    }
}
