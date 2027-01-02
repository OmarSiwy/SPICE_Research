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
//!     - `pub fn put(exchange: *Exchange, row: u32, card: []const f64, moved: Moved) Allocator.Error!void`
//!     - `pub fn finish(exchange: *Exchange) Allocator.Error!void`
//! - `pub const Hoard = struct`: cards that several runs ask for.
//!     - `pub fn init(arena: Allocator, families: usize) Allocator.Error!Hoard`
//!     - `pub fn find(hoard: *const Hoard, family: u64, parameters: []const device.Parameter) ?*const Hoard.Kept`
//!     - `pub fn keep(hoard: *const Hoard, family: u64, parameters: []const device.Parameter, part: *const Part) Allocator.Error!void`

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
/// batch's only one, which kernels read where it lies.
pub const Like = struct {
    card: []const f64 = &.{},
    moved: Moved = .{},

    /// The card of part `row` of `circuit`, told by `first`, the first one of its `.model` that was asked for, or by the one it is held by
    /// there. What it takes lives in `arena`, the cards are the circuit's.
    pub fn of(arena: Allocator, circuit: *const Circuit, row: u32, first: *?[]const f64) Allocator.Error!Like {
        const part = &circuit.parts[row];
        const batch = circuit.batches[part.batch];
        if (batch.parts.len == 1 or part.card.len > held_words_max) return .{};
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

    /// Gives part `row` the card of another of the same values: the words of `card`, but for those that are `moved`. Both outlive the run.
    pub fn put(exchange: *Exchange, row: u32, card: []const f64, moved: Moved) Allocator.Error!void {
        const own = &exchange.parts[row];
        assert(!exchange.is_done[row]);
        exchange.is_done[row] = true;
        own.card, own.moved = .{ card, moved };
        if (own.first == 0) exchange.batches[own.batch].card = if (moved.which.len == 0) card else try exchange.arena.dupe(f64, own.words(exchange.room));
        // The room had another card between two of this one's kind.
        exchange.resting = &.{};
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

/// Cards that several runs ask for with the same values, set up once: where a number has few values a size has few cards, however many runs and
/// transistors there are. All workers read it and put cards in it, and none waits: of two that set up one card both have it.
pub const Hoard = struct {
    /// Asked by several workers at once.
    arena: Allocator,
    slots: []std.atomic.Value(?*const Kept),

    /// A card: of whom it is, by its values, which the whole size has in common, and by those that a run moves.
    pub const Kept = struct { family: u64, values: []const f64, card: []const f64, moved: Moved };

    /// How many slots are looked at for a card, and the most there are.
    const steps_max = 16;
    const slots_max = 1 << 16;

    /// An empty one, in `arena`, with room for the cards of three numbers of three values of `families` sizes.
    pub fn init(arena: Allocator, families: usize) Allocator.Error!Hoard {
        const slots = try arena.alloc(std.atomic.Value(?*const Kept), @min(slots_max, std.math.ceilPowerOfTwoAssert(usize, 64 * @max(1, families))));
        for (slots) |*slot| slot.* = .init(null);
        return .{ .arena = arena, .slots = slots };
    }

    /// The card of `family` with `parameters`; null where nobody has set it up.
    pub fn find(hoard: *const Hoard, family: u64, parameters: []const device.Parameter) ?*const Kept {
        const at = hoard.placeOf(family, parameters);
        for (0..steps_max) |step| {
            const kept = hoard.slots[(at + step) % hoard.slots.len].load(.acquire) orelse return null;
            if (isOf(kept, family, parameters)) return kept;
        }
        return null;
    }

    /// Keeps the card of `part`, which was set up with `parameters`. Where there is no room, or another was quicker, nothing is kept.
    pub fn keep(hoard: *const Hoard, family: u64, parameters: []const device.Parameter, part: *const Part) Allocator.Error!void {
        const at = hoard.placeOf(family, parameters);
        const own = for (0..steps_max) |step| {
            const slot = &hoard.slots[(at + step) % hoard.slots.len];
            const there = slot.load(.acquire) orelse break slot;
            if (isOf(there, family, parameters)) return;
        } else return;
        const arena = hoard.arena;
        const values = try arena.alloc(f64, parameters.len);
        for (values, parameters) |*value, parameter| value.* = parameter.value;
        const kept = try arena.create(Kept);
        // One held by others' words has those of the circuit, which outlives this; a whole one is the run's.
        const is_held = part.moved.which.len > 0;
        kept.* = .{ .family = family, .values = values, .card = if (is_held) part.card else try arena.dupe(f64, part.card), .moved = .{ .which = try arena.dupe(u16, part.moved.which), .words = try arena.dupe(f64, part.moved.words) } };
        _ = own.cmpxchgStrong(null, kept, .release, .monotonic);
    }

    // ---- private ----

    fn placeOf(hoard: *const Hoard, family: u64, parameters: []const device.Parameter) usize {
        var hash = family;
        for (parameters) |parameter| hash = std.hash.Wyhash.hash(hash, std.mem.asBytes(&parameter.value));
        return @intCast(hash % hoard.slots.len);
    }

    fn isOf(kept: *const Kept, family: u64, parameters: []const device.Parameter) bool {
        if (kept.family != family or kept.values.len != parameters.len) return false;
        return for (kept.values, parameters) |value, parameter| {
            if (@as(u64, @bitCast(value)) != @as(u64, @bitCast(parameter.value))) break false;
        } else true;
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
