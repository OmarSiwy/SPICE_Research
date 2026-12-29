//! A circuit with other values on some of its cards: the circuit, and per card that changes a card like it and what is asked of
//! it, in; its parts and batches with those cards, and nothing else copied, out. A card of BSIM4 is 12 KB, of which a run moves some
//! hundred words: each is set up in one room, which stays in a core's first cache, and held by the words it has otherwise than a card that all
//! runs read (`core.circuit.Moved`). Copied whole, 666 of them took half the cycles of sixteen workers.
//! Cites: docs/DECISIONS.md KR16 and UC2.
//!
//! Contents:
//! - `pub const Like = struct`: a card told by another one.
//!     - `pub fn of(arena: Allocator, circuit: *const Circuit, row: u32, first: *?[]const f64) Allocator.Error!Like`
//! - `pub const Exchange = struct`
//!     - `pub fn init(arena: Allocator, circuit: *const Circuit) Allocator.Error!Exchange`
//!     - `pub fn change(exchange: *Exchange, row: u32, like: *const Like, parameters: []const device.Parameter) Allocator.Error!bool`
//!     - `pub fn finish(exchange: *Exchange) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const differing = @import("cards.zig").differing;
const Batch = core.circuit.Batch;
const Circuit = core.circuit.Circuit;
const Moved = core.circuit.Moved;
const Part = core.circuit.Part;
const held_words_max = core.circuit.held_words_max;

/// The card of a part: the words of `card`, but for those that are `moved`. An empty `card` is of one that has to stay whole: a
/// batch's only one, which kernels read where it lies, and one of a model that limits by its card.
pub const Like = struct {
    card: []const f64 = &.{},
    moved: Moved = .{},

    /// The card of part `row` of `circuit`, told by `first`, the first one of its `.model` that was asked for, or by the one it is held by
    /// there. What it takes lives in `arena`, the cards are the circuit's.
    pub fn of(arena: Allocator, circuit: *const Circuit, row: u32, first: *?[]const f64) Allocator.Error!Like {
        const part = &circuit.parts[row];
        const batch = circuit.batches[part.batch];
        if (batch.parts.len == 1 or part.card.len > held_words_max or device.layoutOf(device.kindOf(batch)).limits_by_card) return .{};
        if (part.moved.which.len > 0) return .{ .card = part.card, .moved = part.moved };
        if (first.* == null or first.*.?.len != part.card.len) first.* = part.card;
        var room: [held_words_max]u16 = undefined;
        return .{ .card = first.*.?, .moved = try movedOf(arena, first.*.?, part.card, &room) };
    }
};

/// The cards of a run while they are changed. The rest stay the circuit's, and none is read by its batch, which may hold several.
pub const Exchange = struct {
    arena: Allocator,
    parts: []Part,
    batches: []Batch,
    /// Whether a part has its new card.
    is_done: []bool,
    /// Where a card is set up, and the one whose words it has between two.
    room: *[held_words_max]f64,
    places: *[held_words_max]u16,
    resting: []const f64 = &.{},

    /// All that a run has of its own lives in `arena`; the rest is `circuit`'s, which must outlive it.
    pub fn init(arena: Allocator, circuit: *const Circuit) Allocator.Error!Exchange {
        const exchange: Exchange = .{
            .arena = arena,
            .parts = try arena.dupe(Part, circuit.parts),
            .batches = try arena.dupe(Batch, circuit.batches),
            .is_done = try arena.alloc(bool, circuit.parts.len),
            .room = try arena.create([held_words_max]f64),
            .places = try arena.create([held_words_max]u16),
        };
        @memset(exchange.is_done, false);
        return exchange;
    }

    /// Gives the card of part `row`, which is `like`, other `parameters`; false where it then has another shape or refuses them, and the
    /// exchange is of no use. Those of one `like.card` one after the other copy it once. Asserts that the part has its old card.
    pub fn change(exchange: *Exchange, row: u32, like: *const Like, parameters: []const device.Parameter) Allocator.Error!bool {
        const own = &exchange.parts[row];
        const batch = &exchange.batches[own.batch];
        assert(!exchange.is_done[row]);
        exchange.is_done[row] = true;
        if (like.card.len == 0) {
            assert(own.moved.which.len == 0);
            const card = try exchange.arena.dupe(f64, own.card);
            device.changeCardAll(batch.*, card, parameters) catch return false;
            own.card = card;
            if (own.first == 0) batch.card = card;
            return true;
        }
        const card = exchange.room[0..like.card.len];
        if (exchange.resting.ptr != like.card.ptr) @memcpy(card, like.card);
        exchange.resting = like.card;
        for (like.moved.which, like.moved.words) |at, word| card[at] = word;
        device.changeCardAll(batch.*, card, parameters) catch return false;
        own.card, own.moved = .{ like.card, try movedOf(exchange.arena, like.card, card, exchange.places) };
        // The first of a batch speaks for it, and whole.
        if (own.first == 0) batch.card = try exchange.arena.dupe(f64, card);
        for (own.moved.which) |at| card[at] = like.card[at];
        return true;
    }

    /// Gives the batches the parts, in the order in which the circuit's have theirs.
    pub fn finish(exchange: *Exchange) Allocator.Error!void {
        for (exchange.batches) |*batch| if (batch.part_of.len > 0) {
            batch.parts = try exchange.arena.dupe(Part, batch.parts);
        };
        for (exchange.parts, 0..) |*part, row| {
            const batch = &exchange.batches[part.batch];
            if (batch.part_of.len == 0) batch.parts = exchange.parts[row..][0..1] else @constCast(&batch.parts[batch.part_of[part.first]]).* = part.*;
        }
    }
};

// ---- private ----

/// The words of `card` where `first` has others, in `arena`; `room` is for their places meanwhile.
fn movedOf(arena: Allocator, first: []const f64, card: []const f64, room: *[held_words_max]u16) Allocator.Error!Moved {
    const which = try arena.dupe(u16, differing(first, card, room));
    const words = try arena.alloc(f64, which.len);
    for (words, which) |*word, at| word.* = card[at];
    return .{ .which = which, .words = words };
}
