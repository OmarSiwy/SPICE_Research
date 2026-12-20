//! P1 and P2, bypass at bit-equal keys: registered item 6 of build brief
//! 2.5, exact class. One device batch's evaluation inputs in, as key
//! columns of one word per element (an element is an instance in one
//! lane); out, the elements whose staged outputs must be written this
//! iteration and, for each, the element whose evaluation it reads. P1
//! (`changed`): an element whose key is bitwise the one it was last
//! evaluated at keeps its staged outputs, the first Newton iterate
//! included, which is 33 to 43% of evaluations and never eligible in
//! ESpice's rule. P2 (`representatives`): elements with bitwise equal keys
//! read one evaluation, the first element's. At bit-equal keys the shared
//! evaluation is bitwise the member's own: no tolerance, no correction.
//! The device stage applies both to a batch (`assembly`'s `bypass.zig`).
//!
//! The key is the model row (one per batch: a batch is one card), the
//! unknowns the evaluation reads, the instance fields and the held values
//! (the committed state, and a limiting device's previous point). On BSIM4
//! a whole-`Instance` key fails in transient (65 to 86% of equal-voltage
//! pairs differ in bytes after two commits), which is why the key holds the
//! inputs and not the instance record. The per-instance charges are
//! evaluated with the rest of the outputs, so they are re-read exactly
//! (decision 6.12's default; a latch-free charge output from VerA would
//! make them cheaper, brief 4.4).
//!
//! Admitted (`plan.Item.bit_equal_bypass`): duplicate device states
//! (`Features.duplicate_state_fraction` above 0). Fallback: every instance
//! evaluated (`plan.Bypass.none`). Oracle (brief 4.10): bitwise against
//! evaluating every instance (`tests/bypass.zig`). Adapted from round 3's
//! `prelayout/p1_dedup.py` (its exact-bits rows). Evidence: 13 times fewer
//! evaluations on an SRAM, 2.1 times on an inverter chain (round 3's 6
//! times, corrected by its audit), nothing on analog; toy model.
//! Kill experiments (round 3 `prelayout/REPORT.md`): P1, dead if evaluated
//! instances fall under 30% or a deck leaves tolerance; P2, dead if
//! exact-bit duplicates are under 30% once P1 is on, or if the hash and
//! gather exceed 10% of one evaluation. Run here on the bench's cases
//! (docs/RESEARCH.md section 6).
//! Cites: build brief 2.5 item 6, 4.2 (instance classes), 4.4 and decision
//! 6.11 (bit-equal keys by default); round 4 `audit/AUDIT.md`, change 21.
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub fn tableLength(element_count: u32) u32`: the hash table `representatives` needs.
//! - `pub fn changed(keys: []const []const f64, last: []const []f64, differ: []bool, pending: []u32) u32`
//! - `pub fn representatives(keys: []const []const f64, elements: []const u32, table: []u32, representative: []u32) u32`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");

/// The planner's tag for this item (`plan.Item`).
pub const item = .bit_equal_bypass;
/// Its class (`plan.Class`): the same operations' results, read once.
pub const class = .exact;
/// Nothing of the formulation: what it needs is of the device contract
/// (the declared inputs of an evaluation, brief 4.4).
pub const requires: core.requirements.Set = .empty;

/// The empty slot of the hash table.
const empty = std.math.maxInt(u32);

/// The lanes of the word comparison.
const lanes = 4;

/// The slots of the hash table `representatives` needs for
/// `element_count` elements: a power of two at least twice the count, so
/// a probe run stays short.
pub fn tableLength(element_count: u32) u32 {
    const length = std.math.ceilPowerOfTwoAssert(u32, @max(2, 2 * element_count));
    assert(length >= 2 * element_count);
    return length;
}

/// P1. Writes into `pending`, ascending, every element flagged in
/// `differ` (an input moved that `keys` does not hold) or whose key
/// differs from `last` in some word (bits compared, so `-0.0` differs from
/// `0.0` and a NaN equals only its own bits), returns how many, and then
/// makes `last` the current keys. `keys[word][element]` is one word of one
/// element's key; `last` holds the keys the staged outputs belong to.
/// `differ` is one flag per element, and is left as the union. Allocates nothing.
/// Asserts that every column holds one word per element.
pub fn changed(keys: []const []const f64, last: []const []f64, differ: []bool, pending: []u32) u32 {
    const element_count = differ.len;
    assert(keys.len == last.len);
    assert(pending.len >= element_count);
    for (keys, last) |key, previous| {
        assert(key.len == element_count);
        assert(previous.len == element_count);
        differWords(key, previous, differ);
    }
    // Always store, advance by the flag: an element index is never past the count.
    var count: u32 = 0;
    for (differ, 0..) |flag, element| {
        pending[count] = @intCast(element);
        count += @intFromBool(flag);
    }
    assert(count <= element_count);
    return count;
}

/// P2. For each of `elements` (ascending), writes into `representative`
/// the first of them whose key is bitwise its own (itself when none is
/// earlier), and returns how many distinct keys there are.
/// `keys[word][element]` is one word of one element's key. `table` is
/// scratch of `tableLength(elements.len)` slots. Allocates nothing.
/// Asserts the sizes and that `elements` ascend.
pub fn representatives(keys: []const []const f64, elements: []const u32, table: []u32, representative: []u32) u32 {
    assert(representative.len == elements.len);
    assert(table.len == tableLength(@intCast(elements.len)));
    assert(keys.len >= 1);
    @memset(table, empty);
    // At least two slots, so the shift is at most 63.
    const shift: u6 = @intCast(64 - @as(u32, std.math.log2_int(u32, @intCast(table.len))));
    const mask = table.len - 1;
    var distinct: u32 = 0;
    for (elements, representative, 0..) |element, *chosen, position| {
        if (position > 0) assert(elements[position - 1] < element);
        var slot: usize = @intCast(hashOf(keys, element) >> shift);
        // Open addressing over a table at most half full: a run ends at an empty slot.
        for (0..table.len) |_| {
            const held = table[slot];
            if (held == empty) {
                table[slot] = @intCast(position);
                chosen.* = element;
                distinct += 1;
                break;
            }
            if (equal(keys, elements[held], element)) {
                chosen.* = elements[held];
                break;
            }
            slot = (slot + 1) & mask;
        } else unreachable;
    }
    assert(distinct <= elements.len);
    assert(elements.len == 0 or distinct >= 1);
    return distinct;
}

// ---- private ----

/// Sets `differ[e]` where the bits of `key[e]` and `previous[e]` differ,
/// leaves it as it was elsewhere, and copies `key` into `previous`, in one
/// pass. Explicit vectors with a scalar tail, the tail the oracle of the
/// vector part (both compare bits).
fn differWords(key: []const f64, previous: []f64, differ: []bool) void {
    assert(key.len == differ.len);
    assert(previous.len == differ.len);
    const Bits = @Vector(lanes, u64);
    const whole = differ.len - differ.len % lanes;
    var element: usize = 0;
    while (element < whole) : (element += lanes) {
        const now: Bits = @bitCast(key[element..][0..lanes].*);
        const then: Bits = @bitCast(previous[element..][0..lanes].*);
        const flags: @Vector(lanes, bool) = differ[element..][0..lanes].*;
        const set: @Vector(lanes, bool) = @splat(true);
        differ[element..][0..lanes].* = @select(bool, now != then, set, flags);
        previous[element..][0..lanes].* = key[element..][0..lanes].*;
    }
    for (key[whole..], previous[whole..], differ[whole..]) |now, *then, *flag| {
        flag.* = flag.* or @as(u64, @bitCast(now)) != @as(u64, @bitCast(then.*));
        then.* = now;
    }
}

/// A 64-bit hash of the bits of one element's key.
fn hashOf(keys: []const []const f64, element: u32) u64 {
    var hash: u64 = 0x9e37_79b9_7f4a_7c15;
    for (keys) |key| {
        hash = (hash ^ @as(u64, @bitCast(key[element]))) *% 0xbf58_476d_1ce4_e5b9;
        hash ^= hash >> 29;
    }
    return hash *% 0x94d0_49bb_1331_11eb;
}

/// Whether two elements' keys are bitwise equal.
fn equal(keys: []const []const f64, a: u32, b: u32) bool {
    for (keys) |key| {
        if (@as(u64, @bitCast(key[a])) != @as(u64, @bitCast(key[b]))) return false;
    }
    return true;
}

// ---- tests ----

const testing = std.testing;

test "representatives names the first bit-equal key, keeping -0.0, 0.0 and NaN payloads apart" {
    // Oracle: a quadratic scan of every earlier element, comparing bits, on keys
    // drawn from a small set of values (so duplicates are common) with both zeros
    // and two NaN payloads among them.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x6a55);
    const random = prng.random();
    const values = [_]f64{ 0.0, -0.0, 1.5, @bitCast(@as(u64, 0x7ff8_0000_0000_0001)), @bitCast(@as(u64, 0x7ff8_0000_0000_0002)) };
    for ([_]u32{ 0, 1, 7, 300 }) |count| for ([_]usize{ 1, 3 }) |word_count| {
        const words = try gpa.alloc(f64, word_count * count);
        defer gpa.free(words);
        for (words) |*word| word.* = values[random.uintLessThan(usize, values.len)];
        var keys: [3][]const f64 = undefined;
        for (keys[0..word_count], 0..) |*key, word| key.* = words[word * count ..][0..count];
        const elements = try gpa.alloc(u32, count);
        defer gpa.free(elements);
        for (elements, 0..) |*element, index| element.* = @intCast(index);
        const table = try gpa.alloc(u32, tableLength(count));
        defer gpa.free(table);
        const representative = try gpa.alloc(u32, count);
        defer gpa.free(representative);
        const distinct = representatives(keys[0..word_count], elements, table, representative);
        var expected_distinct: u32 = 0;
        for (0..count) |element| {
            const first = for (0..element + 1) |earlier| {
                if (equal(keys[0..word_count], @intCast(earlier), @intCast(element))) break earlier;
            } else unreachable;
            try testing.expectEqual(first, representative[element]);
            expected_distinct += @intFromBool(first == element);
        }
        try testing.expectEqual(expected_distinct, distinct);
    };
}

test "changed lists the elements with a differing word at every length, and keeps the current keys" {
    // Oracle: a scalar loop over elements and words comparing bits, at every length
    // from 0 to three vector widths and beyond, so every tail of the vector loop runs.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x6a56);
    const random = prng.random();
    for (0..3 * lanes + 2) |count| {
        const now = try gpa.alloc(f64, 2 * count);
        defer gpa.free(now);
        const then = try gpa.alloc(f64, 2 * count);
        defer gpa.free(then);
        for (now, then) |*a, *b| {
            a.* = @floatFromInt(random.uintLessThan(u8, 2));
            b.* = if (random.boolean()) a.* else -a.*;
        }
        const expected = try gpa.alloc(bool, count);
        defer gpa.free(expected);
        for (expected, 0..) |*flag, element| {
            const a0: u64 = @bitCast(now[element]);
            const b0: u64 = @bitCast(then[element]);
            const a1: u64 = @bitCast(now[count + element]);
            const b1: u64 = @bitCast(then[count + element]);
            flag.* = a0 != b0 or a1 != b1;
        }
        const keys = [_][]const f64{ now[0..count], now[count..] };
        const last = [_][]f64{ then[0..count], then[count..] };
        const differ = try gpa.alloc(bool, count);
        defer gpa.free(differ);
        @memset(differ, false);
        const pending = try gpa.alloc(u32, count);
        defer gpa.free(pending);
        const found = changed(&keys, &last, differ, pending);
        var at: u32 = 0;
        for (expected, 0..) |flag, element| if (flag) {
            try testing.expectEqual(@as(u32, @intCast(element)), pending[at]);
            at += 1;
        };
        try testing.expectEqual(at, found);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(now), std.mem.sliceAsBytes(then));
    }
}

test "changed finds nothing the second time the same keys arrive" {
    // Oracle: P1's own definition: a key equal to the last one is not pending.
    var words = [_]f64{ 1, 2, -0.0 };
    var previous = [_]f64{ 0, 0, 0 };
    const keys = [_][]const f64{&words};
    const last = [_][]f64{&previous};
    var differ: [3]bool = @splat(false);
    var pending: [3]u32 = undefined;
    try testing.expectEqual(@as(u32, 3), changed(&keys, &last, &differ, &pending));
    differ = @splat(false);
    try testing.expectEqual(@as(u32, 0), changed(&keys, &last, &differ, &pending));
    words[1] = 2.5;
    try testing.expectEqual(@as(u32, 1), changed(&keys, &last, &differ, &pending));
    try testing.expectEqual(@as(u32, 1), pending[0]);
    // An element flagged by another input is pending with an unchanged key.
    differ = .{ false, false, true };
    try testing.expectEqual(@as(u32, 1), changed(&keys, &last, &differ, &pending));
    try testing.expectEqual(@as(u32, 2), pending[0]);
}
