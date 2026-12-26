//! Names as numbers: the text of a name in; a 16-byte key that any two
//! spellings of it share out, and the rank of its first appearance. A name of
//! up to fifteen bytes is its own key in small letters, so most names are
//! compared, folded and stored without a pointer. A longer one is a hash of
//! 120 bits, which no two names of a netlist share but by intent.
//! Cites: ngspice 47 `frontend/inpcom.c` (names fold to small letters).
//!
//! Contents:
//! - `pub const Key = u128`
//! - `pub inline fn key(text: [*]const u8, start: u32, end: u32) Key`
//! - `pub fn of(name: []const u8) Key`
//! - `pub const grounds`, `pub const ground`, `pub const ground_note`, `pub fn isGround(name: Key) bool`: the reference node.
//! - `pub fn isShort(name: Key) bool`
//! - `pub fn spelled(name: *const Key) []const u8`
//! - `pub inline fn mark(name: Key) u32`
//! - `pub const Ranks = struct`: names ranked by first appearance.
//!     - `pub fn init(arena: Allocator) Allocator.Error!Ranks`
//!     - `pub fn fix(ranks: *Ranks, name: Key, id: u32) Allocator.Error!void`
//!     - `pub fn rankAll(ranks: *Ranks, names: []const Key, ids: []u32, first: []u32) Allocator.Error!void`
//!     - `pub fn find(ranks: *const Ranks, name: Key) ?u32`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

/// A name: its bytes in small letters, the first in the lowest byte and zeros
/// after them; or, past fifteen bytes, a hash under a last byte of 255. Zero
/// is no name.
pub const Key = u128;

/// The names of the reference node. The last is HSPICE's: in ngspice it is a node like any other, and `ground_note` says so.
pub const grounds = [_]Key{ of("0"), of("gnd"), ground };
pub const ground = of("ground");
pub const ground_note = "'ground' is node 0 here, as in HSPICE; ngspice has a node of its own by that name. Where node 0 is meant write 0, and else another name";

/// Names ranked by first appearance in an open table, which grows with the
/// different names and not with how often they are named: a circuit names
/// each of its nodes many times, and a table for the few stays in the cache.
pub const Ranks = struct {
    arena: Allocator,
    slots: []Key,
    ids: []u32,
    /// The slots taken.
    taken: u32 = 0,
    /// The names ranked, those fixed beforehand not counted.
    count: u32 = 0,

    /// An empty table in `arena`.
    pub fn init(arena: Allocator) Allocator.Error!Ranks {
        var ranks: Ranks = .{ .arena = arena, .slots = &.{}, .ids = &.{} };
        try ranks.grow(1 << 10);
        return ranks;
    }

    /// Gives `name` the number `id` whenever it appears; it takes no rank.
    /// The first of two gifts to one name holds.
    pub fn fix(ranks: *Ranks, name: Key, id: u32) Allocator.Error!void {
        const slot = ranks.slotOf(name);
        if (ranks.slots[slot] != 0) return;
        ranks.slots[slot] = name;
        ranks.ids[slot] = id;
        ranks.taken += 1;
        if (2 * @as(usize, ranks.taken) > ranks.slots.len) try ranks.grow(4 * ranks.slots.len);
    }

    /// Per name of `names` its number into `ids`, a new one the next rank;
    /// into `first[rank]` where in `names` that rank first stood.
    /// Asserts `first` one longer than `names`, and no empty name.
    pub fn rankAll(ranks: *Ranks, names: []const Key, ids: []u32, first: []u32) Allocator.Error!void {
        assert(ids.len == names.len);
        assert(first.len > names.len);
        assert(ranks.count == 0);
        const fixed = ranks.taken;
        var next: u32 = 0;
        for (names, ids, 0..) |name, *id, index| {
            assert(name != 0);
            const slot = ranks.slotOf(name);
            // Known or new is a select: which it is follows no pattern.
            const new = ranks.slots[slot] == 0;
            ranks.slots[slot] = name;
            const number = if (new) next else ranks.ids[slot];
            ranks.ids[slot] = number;
            id.* = number;
            first[next] = @intCast(index);
            next += @intFromBool(new);
            if (2 * @as(usize, fixed + next) > ranks.slots.len) try ranks.grow(4 * ranks.slots.len);
        }
        ranks.count = next;
        ranks.taken = fixed + next;
    }

    /// The number of `name`, or null for one that never appeared.
    pub fn find(ranks: *const Ranks, name: Key) ?u32 {
        const slot = ranks.slotOf(name);
        return if (ranks.slots[slot] == name) ranks.ids[slot] else null;
    }

    /// Moves every name into a table of `room` slots, a power of two.
    fn grow(ranks: *Ranks, room: usize) Allocator.Error!void {
        assert(std.math.isPowerOfTwo(room));
        const before = ranks.*;
        ranks.slots = try ranks.arena.alloc(Key, room);
        ranks.ids = try ranks.arena.alloc(u32, room);
        @memset(ranks.slots, 0);
        for (before.slots, before.ids) |name, id| if (name != 0) {
            const slot = ranks.slotOf(name);
            ranks.slots[slot] = name;
            ranks.ids[slot] = id;
        };
    }

    /// Where `name` stands, or the empty slot it would take.
    inline fn slotOf(ranks: *const Ranks, name: Key) usize {
        const mask = ranks.slots.len - 1;
        var slot: usize = @truncate(mixed(name));
        slot &= mask;
        while (ranks.slots[slot] != name and ranks.slots[slot] != 0) slot = (slot + 1) & mask;
        return slot;
    }
};

const Bytes = @Vector(16, u8);

/// The longest name that is its own key.
const short_max = 15;

/// Sixteen ones, then sixteen zeros: a mask of any length at an offset.
const ones: [32]u8 = @as([16]u8, @splat(0xff)) ++ @as([16]u8, @splat(0));

/// The key of `text[start..end]`, folded to small letters.
/// Asserts a byte or more, and reads up to sixteen bytes past `start`.
pub inline fn key(text: [*]const u8, start: u32, end: u32) Key {
    assert(start < end);
    const length = end - start;
    if (length > short_max) return hashed(text[start..end]);
    return @bitCast(folded(text[start..][0..16].*) & @as(Bytes, ones[16 - length ..][0..16].*));
}

/// The key of `name`, whatever follows it in memory.
pub fn of(name: []const u8) Key {
    assert(name.len > 0);
    if (name.len > short_max) return hashed(name);
    var bytes: [16]u8 = @splat(0);
    @memcpy(bytes[0..name.len], name);
    return @bitCast(folded(bytes));
}

/// Whether `name` is one of the reference node's.
pub fn isGround(name: Key) bool {
    return std.mem.findScalar(Key, &grounds, name) != null;
}

/// Whether `name` is its own spelling.
pub fn isShort(name: Key) bool {
    return name >> 120 == 0;
}

/// The bytes of a short name, in small letters; none for a long one.
pub fn spelled(name: *const Key) []const u8 {
    if (!isShort(name.*)) return "";
    return std.mem.sliceTo(std.mem.asBytes(name), 0);
}

/// Thirty-two bits of `name`: two that differ are of different names.
pub inline fn mark(name: Key) u32 {
    return @truncate(mixed(name));
}

// ---- private ----

inline fn folded(bytes: Bytes) Bytes {
    const capital = (bytes -% @as(Bytes, @splat('A'))) < @as(Bytes, @splat(26));
    return @select(u8, capital, bytes | @as(Bytes, @splat(0x20)), bytes);
}

/// Sixteen bytes at a time, each mixed in by two crossed 64-bit products.
fn hashed(name: []const u8) Key {
    assert(name.len >= 16);
    var state: u128 = name.len;
    var at: usize = 0;
    while (at < name.len) : (at += 16) {
        const block: Bytes = name[@min(at, name.len - 16)..][0..16].*;
        const low, const high = @as([2]u64, @bitCast(folded(block)));
        const a: u64 = @truncate(state);
        const b: u64 = @truncate(state >> 64);
        const one = @as(u128, low ^ a ^ 0x9E3779B97F4A7C15) * (high ^ 0xD6E8FEB86659FD93);
        const two = @as(u128, high ^ b ^ 0xA0761D6478BD642F) * (low ^ 0xE7037ED1A0B428DB);
        state = (one ^ std.math.rotl(u128, two, 64)) +% at;
    }
    return state | @as(u128, 0xff) << 120;
}

inline fn mixed(name: Key) u64 {
    const low, const high = @as([2]u64, @bitCast(name));
    const product = @as(u128, low ^ 0x9E3779B97F4A7C15) * (high ^ 0xD6E8FEB86659FD93);
    return @as(u64, @truncate(product)) ^ @as(u64, @truncate(product >> 64));
}

// ---- tests ----

const testing = std.testing;

test "two spellings of a name share a key, two names do not, short names are their own" {
    // Oracle: std's own case folding and comparison, on names of every length to forty.
    var random: std.Random.DefaultPrng = .init(20261223);
    const source = random.random();
    for (0..20_000) |_| {
        var one: [64]u8 = undefined;
        var two: [64]u8 = undefined;
        const length = 1 + source.uintLessThan(u32, 40);
        for (one[0..length], two[0..length]) |*a, *b| {
            a.* = "abYZ09_.[]"[source.uintLessThan(usize, 10)];
            b.* = if (source.boolean()) std.ascii.toUpper(a.*) else std.ascii.toLower(a.*);
        }
        one[length] = 'x';
        const name = key(&one, 0, length);
        try testing.expectEqual(name, key(&two, 0, length));
        try testing.expectEqual(name, of(two[0..length]));
        try testing.expectEqual(length <= 15, isShort(name));
        if (length <= 15) try testing.expect(std.ascii.eqlIgnoreCase(spelled(&name), one[0..length]));
        two[source.uintLessThan(u32, length)] = '#';
        try testing.expect(name != key(&two, 0, length));
    }
}

test "ranks are first appearances, and a fixed name takes none" {
    // Oracle: std's hash map counting in order.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var random: std.Random.DefaultPrng = .init(7);
    const source = random.random();
    const names = try gpa.alloc(Key, 5000);
    for (names) |*name| {
        var buffer: [32]u8 = undefined;
        name.* = of(try std.fmt.bufPrint(&buffer, "a_rather_long_net_{d}", .{source.uintLessThan(u32, 3000)}));
    }
    names[17] = of("0");
    names[4000] = of("0");
    var ranks: Ranks = try .init(gpa);
    try ranks.fix(of("0"), 1 << 31);
    const ids = try gpa.alloc(u32, names.len);
    const first = try gpa.alloc(u32, names.len + 1);
    try ranks.rankAll(names, ids, first);
    var known: std.AutoHashMapUnmanaged(Key, u32) = .empty;
    for (names, ids, 0..) |name, id, index| {
        if (name == of("0")) {
            try testing.expectEqual(@as(u32, 1 << 31), id);
            continue;
        }
        const entry = try known.getOrPut(gpa, name);
        if (!entry.found_existing) entry.value_ptr.* = known.count() - 1;
        try testing.expectEqual(entry.value_ptr.*, id);
        if (!entry.found_existing) try testing.expectEqual(index, first[id]);
        try testing.expectEqual(@as(?u32, id), ranks.find(name));
    }
    try testing.expectEqual(known.count(), ranks.count);
    try testing.expectEqual(@as(?u32, null), ranks.find(of("nobody")));
}
