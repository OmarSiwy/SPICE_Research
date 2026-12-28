//! Transistors of one kernel and of several cards, side by side: the cards of
//! a batch in; the table a kernel's `mixed` entry reads (`abi.Chunk.mixed`),
//! every constant once a lane, for any `width` of its elements, out. Cards of
//! one `.model` that differ in width, area or stress differ in 12 to 40 of
//! BSIM4's 234 constants, so a table is the first card's, spread over the
//! lanes once a range, and those few written over it for every vector; of a
//! batch of a few transistors every vector's table is kept.
//! Every lane computes with its own card's numbers, so its bits are those of
//! the element alone (docs/DECISIONS.md UC2).
//!
//! Contents:
//! - `pub const width`: the elements of one table.
//! - `pub const Table`: one table, a constant's lanes together.
//! - `pub const Mixture = struct`: what a batch's cards differ in.
//!     - `pub fn init(arena: Allocator, batch: Batch, first_word: usize, constants: usize, limits_by_card: bool) Allocator.Error!Mixture`
//!     - `pub fn serves(mixture: *const Mixture, batch: Batch) bool`
//!     - `pub fn spread(mixture: *const Mixture, table: *Table) void`
//!     - `pub fn kept(mixture: *const Mixture, element: usize) ?[*]const @Vector(width, f64)`
//!     - `pub fn fill(mixture: *const Mixture, table: *Table, parts: [width]u32) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Batch = core.circuit.Batch;
const Part = core.circuit.Part;

/// The elements of one table: a register of 256 bits. Eight would be two of them, and as many instructions a transistor.
pub const width = 4;

/// One table: the lanes of constant `k` at `k`, as `abi.Chunk.mixed` has them.
pub const Table = [constants_max]@Vector(width, f64);

/// The constants of a batch's cards that are not the same in all of them, card by card.
pub const Mixture = struct {
    /// The cards it was made of, whose place in memory tells a batch with others.
    parts: []const Part,
    /// The whole batch as if all of it had the first card, which is so where no constant differs.
    whole: [1]Part,
    /// Per instance its card's row in `parts`.
    part_of: []const u32,
    /// The first card's constants.
    base: []const f64,
    /// Which constants differ, whole vectors of them: the last one again where they do not fill one.
    which: []const u16,
    /// Those of every card, a row of `which.len` a card.
    values: []const f64,
    /// The table of each vector of the batch in its own order, one behind the other; empty where they pass `ready_max`.
    ready: []const @Vector(width, f64),
    /// Whether some card is held as another's (`core.circuit.Moved`), so that no kernel can read it behind its `card`.
    has_held: bool,
    /// Whether the model limits a point by its card's words, which no table holds, an element at a time.
    limits_by_card: bool,

    /// What the cards of `batch` differ in among their `constants` words from `first_word` on. Slices live in `arena`
    /// or are the batch's. Asserts that a model which limits by its card's words has them whole. A walk over all cards on one thread: 2,000 instructions a card of BSIM4, 0.3% of a run of
    /// 10,444 of them. Asserts several cards.
    pub fn init(arena: Allocator, batch: Batch, first_word: usize, constants: usize, limits_by_card: bool) Allocator.Error!Mixture {
        assert(batch.parts.len > 1 and batch.part_of.len == batch.instance_count);
        assert(constants <= constants_max);
        const base = batch.card[first_word..][0..constants];
        var differs: [constants_max]bool = @splat(false);
        var has_held = false;
        var compared: ?[*]const f64 = null;
        for (batch.parts) |part| {
            // Those of one `.model` are held by the same card.
            if (compared != part.card.ptr) for (differs[0..constants], base, part.card[first_word..][0..constants]) |*is, first, own| {
                // By their bits: a zero is not a minus zero.
                is.* = is.* or @as(u64, @bitCast(first)) != @as(u64, @bitCast(own));
            };
            compared = part.card.ptr;
            has_held = has_held or part.moved.which.len > 0;
            for (inTable(part.moved, first_word).which) |word| differs[word - first_word] = true;
        }
        const count = std.mem.countScalar(bool, differs[0..constants], true);
        const which = try arena.alloc(u16, std.mem.alignForward(usize, count, width));
        var found: usize = 0;
        for (differs[0..constants], 0..) |is, constant| if (is) {
            which[found] = @intCast(constant);
            found += 1;
        };
        if (count > 0) @memset(which[count..], which[count - 1]);
        var column_of: [constants_max]u16 = undefined;
        for (which[0..count], 0..) |constant, column| column_of[constant] = @intCast(column);
        const values = try arena.alloc(f64, which.len * batch.parts.len);
        for (batch.parts, 0..) |part, row| {
            const own = values[row * which.len ..][0..which.len];
            for (own, which) |*value, constant| value.* = part.card[first_word + constant];
            const moved = inTable(part.moved, first_word);
            for (moved.which, moved.words) |word, value| own[column_of[word - first_word]] = value;
            if (count > 0) @memset(own[count..], own[count - 1]);
        }
        var mixture: Mixture = .{
            .parts = batch.parts,
            .whole = .{.{ .card = batch.card, .batch = batch.parts[0].batch, .first = 0, .count = batch.instance_count }},
            .part_of = batch.part_of,
            .base = base,
            .which = which,
            .values = values,
            .ready = &.{},
            .has_held = has_held,
            .limits_by_card = limits_by_card,
        };
        assert(!(has_held and limits_by_card));
        const vectors = @divCeil(batch.instance_count, width);
        if (count == 0 or vectors * constants * @sizeOf(@Vector(width, f64)) > ready_max) return mixture;
        const ready = try arena.alloc(@Vector(width, f64), vectors * constants);
        for (0..vectors) |vector| {
            const table = ready[vector * constants ..][0..constants];
            mixture.spread(table);
            var parts: [width]u32 = undefined;
            for (&parts, vector * width..) |*part, instance| part.* = batch.part_of[@min(instance, batch.instance_count - 1)];
            mixture.fill(table, parts);
        }
        mixture.ready = ready;
        return mixture;
    }

    /// Whether `batch` still has the cards the mixture was made of: a search that moves a card puts others in their place.
    pub fn serves(mixture: *const Mixture, batch: Batch) bool {
        return mixture.parts.ptr == batch.parts.ptr;
    }

    /// The table of the vector of the batch that starts at `element`, where tables are kept and a vector starts there.
    pub fn kept(mixture: *const Mixture, element: usize) ?[*]const @Vector(width, f64) {
        if (mixture.ready.len == 0 or element % width != 0) return null;
        return mixture.ready[element / width * mixture.base.len ..].ptr;
    }

    /// The first card's constants in every lane of `table`, which `fill` then writes over.
    pub fn spread(mixture: *const Mixture, table: []@Vector(width, f64)) void {
        for (table[0..mixture.base.len], mixture.base) |*lanes, constant| lanes.* = @splat(constant);
    }

    /// Makes lane `k` of `table`, which was `spread`, the constants of card `parts[k]`: rows of four turned to columns.
    pub fn fill(mixture: *const Mixture, table: []@Vector(width, f64), parts: [width]u32) void {
        const V = @Vector(width, f64);
        var rows: [width][*]const f64 = undefined;
        for (&rows, parts) |*row, part| row.* = mixture.values[part * mixture.which.len ..][0..mixture.which.len].ptr;
        const constants = table[0..mixture.base.len];
        var at: usize = 0;
        while (at < mixture.which.len) : (at += width) {
            const a: V, const b: V, const c: V, const d: V = .{ rows[0][at..][0..width].*, rows[1][at..][0..width].*, rows[2][at..][0..width].*, rows[3][at..][0..width].* };
            const ab_low = @shuffle(f64, a, b, [_]i32{ 0, -1, 2, -3 });
            const ab_high = @shuffle(f64, a, b, [_]i32{ 1, -2, 3, -4 });
            const cd_low = @shuffle(f64, c, d, [_]i32{ 0, -1, 2, -3 });
            const cd_high = @shuffle(f64, c, d, [_]i32{ 1, -2, 3, -4 });
            const which = mixture.which[at..][0..width];
            constants[which[0]] = @shuffle(f64, ab_low, cd_low, [_]i32{ 0, 1, -1, -2 });
            constants[which[1]] = @shuffle(f64, ab_high, cd_high, [_]i32{ 0, 1, -1, -2 });
            constants[which[2]] = @shuffle(f64, ab_low, cd_low, [_]i32{ 2, 3, -3, -4 });
            constants[which[3]] = @shuffle(f64, ab_high, cd_high, [_]i32{ 2, 3, -3, -4 });
        }
    }
};

/// The constants the largest kernel's table may have: 529 today.
const constants_max = 1024;

/// The bytes of tables a batch may keep: 32 transistors of BSIM4, the most that a level-2 cache holds beside their columns and their matrix.
const ready_max = 64 * 1024;

// ---- private ----

/// Of what a card has otherwise than the one it is held by, that from `first_word` on.
fn inTable(moved: core.circuit.Moved, first_word: usize) core.circuit.Moved {
    const from = std.sort.lowerBound(u16, moved.which, first_word, struct {
        fn order(word: usize, at: u16) std.math.Order {
            return std.math.order(word, at);
        }
    }.order);
    return .{ .which = moved.which[from..], .words = moved.words[from..] };
}

// ---- tests ----

const testing = std.testing;

test "a table holds in every lane the constants of its own card, whichever cards stand side by side" {
    // Oracle: the cards themselves, read by index.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const first_word = 3;
    const constants = 21;
    var random: std.Random.DefaultPrng = .init(20261228);
    // How many of the constants differ: none, less than a vector, whole vectors, all.
    for ([_]usize{ 0, 1, 4, 7, constants }) |differing| {
        var words: [6][first_word + constants]f64 = undefined;
        for (&words, 0..) |*card, row| for (card, 0..) |*word, at| {
            word.* = @floatFromInt(at);
            // Words before the table differ too, and are not looked at.
            if (at < first_word or at - first_word < differing) word.* += @floatFromInt(1000 * row);
        };
        // A zero and its negative are two numbers.
        if (differing > 0) words[1][first_word] = -0.0;
        var parts: [6]Part = undefined;
        for (&parts, &words, 0..) |*part, *card, row| part.* = .{ .card = card, .batch = 0, .first = @intCast(row), .count = 1 };
        const part_of = [_]u32{ 0, 1, 2, 3, 4, 5 };
        var batch: Batch = undefined;
        batch.parts = &parts;
        batch.part_of = &part_of;
        batch.instance_count = 6;
        batch.card = &words[0];
        // The same cards once more, all but the last held by the second: its words, and what each has otherwise.
        var held = parts;
        for (held[0..5], words[0..5]) |*part, own| {
            var which: std.ArrayList(u16) = .empty;
            var moved: std.ArrayList(f64) = .empty;
            for (own, words[1], 0..) |word, other, at| if (@as(u64, @bitCast(word)) != @as(u64, @bitCast(other))) {
                try which.append(arena.allocator(), @intCast(at));
                try moved.append(arena.allocator(), word);
            };
            part.card = &words[1];
            part.moved = .{ .which = which.items, .words = moved.items };
        }
        for ([2][]const Part{ &parts, &held }) |of| {
            batch.parts = of;
            const mixture: Mixture = try .init(arena.allocator(), batch, first_word, constants, false);
            try testing.expectEqual(std.mem.alignForward(usize, differing, width), mixture.which.len);
            var table: Table = undefined;
            mixture.spread(&table);
            for (0..40) |_| {
                var beside: [width]u32 = undefined;
                for (&beside) |*part| part.* = random.random().uintLessThan(u32, 6);
                mixture.fill(&table, beside);
                for (table[0..constants], first_word..) |lanes, word| for (@as([width]f64, lanes), beside) |value, part| {
                    try testing.expectEqual(@as(u64, @bitCast(words[part][word])), @as(u64, @bitCast(value)));
                };
            }
        }
    }
}
