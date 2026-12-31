//! Which lanes a limiter moved, asked where the points still lie in cache:
//! the iterates and the evaluated points of a range of one batch's elements
//! in; per lane whether some element was evaluated at a branch voltage other
//! than its iterate's, or has an iterate that is not a number, out. A
//! vector of elements that kept every bit, nearly all of them, costs one
//! comparison an unknown.
//! Cites: docs/DECISIONS.md SC4 (what is refused), SC6 (what a rebuilt
//! terminal is) and SC9; ngspice `niiter.c` (`CKTnoncon`).
//!
//! Contents:
//! - `pub const Flags = struct`: where a batch's elements report, and which lane each is.
//! - `pub inline fn mark(flags: Flags, iterate: [*]const [*]const f64, point: [*]const [*]const f64, first: usize, end: usize) bool`

const std = @import("std");
const assert = std.debug.assert;

/// Where the elements of one batch report. Element `e` of its columns is an
/// element of lane `e % lanes.len`, or of `elements[e] % lanes.len` where they were taken together.
pub const Flags = struct {
    /// One flag a lane, only ever set here, so that chunks may share it.
    lanes: []bool,
    elements: ?[]const u32 = null,
    unknown_count: u8,
};

/// Elements compared at a time, and what is left over by fours: a batch of a few transistors has no eight.
const widths = .{ 8, 4 };

/// Sets the flag of every lane that has an element in `first .. end` whose
/// point, over its unknowns' columns, is not its iterate; a terminal that
/// rounding alone moved (`rebuilt`) has not moved. Returns whether any point is another number than its iterate, by rounding too. Safe beside itself on
/// other elements: a flag is stored atomically. Inline, for most batches of a small circuit are one element, and a call is as long as
/// what it does for that. Allocates nothing.
/// Asserts that there is a lane and an unknown.
pub inline fn mark(flags: Flags, iterate: [*]const [*]const f64, point: [*]const [*]const f64, first: usize, end: usize) bool {
    assert(flags.lanes.len >= 1);
    assert(flags.unknown_count >= 1);
    var element = first;
    var differs = false;
    inline for (widths) |width| while (element + width <= end) : (element += width) {
        const V = @Vector(width, f64);
        var differ: @Vector(width, bool) = @splat(false);
        for (iterate[0..flags.unknown_count], point[0..flags.unknown_count]) |at, evaluated| {
            // `!=` is true on NaN, so an iterate that is no number is looked at.
            differ = @select(bool, @as(V, at[element..][0..width].*) != @as(V, evaluated[element..][0..width].*), @as(@Vector(width, bool), @splat(true)), differ);
        }
        if (!@reduce(.Or, differ)) continue;
        differs = true;
        for (element..element + width) |one| _ = markOne(flags, iterate, point, one);
    };
    while (element < end) : (element += 1) differs = markOne(flags, iterate, point, element) or differs;
    return differs;
}

// ---- private ----

/// Flags the lane of `element` if it moved, and says whether its point is another number than its iterate.
fn markOne(flags: Flags, iterate: [*]const [*]const f64, point: [*]const [*]const f64, element: usize) bool {
    var differs = false;
    for (iterate[0..flags.unknown_count], point[0..flags.unknown_count]) |at, evaluated| {
        if (at[element] == evaluated[element]) continue;
        differs = true;
        if (rebuilt(flags.unknown_count, iterate, point, at[element], evaluated[element], element)) continue;
        const lane = (if (flags.elements) |taken| taken[element] else element) % flags.lanes.len;
        @atomicStore(bool, &flags.lanes[lane], true, .monotonic);
        break;
    }
    return differs;
}

/// Whether `value`, evaluated at `evaluated`, was moved by rounding alone. A
/// limit hook may write a terminal as another plus the branch voltage
/// between them; where it moved neither, that gives `base + (value -
/// base)`, whose two roundings need not give the value back. So the exact
/// value of that expression, over a terminal that kept its bits, is no move.
fn rebuilt(unknown_count: usize, iterate: [*]const [*]const f64, point: [*]const [*]const f64, value: f64, evaluated: f64, element: usize) bool {
    for (iterate[0..unknown_count], point[0..unknown_count]) |at, over| {
        const base = at[element];
        if (over[element] == base and evaluated == base + (value - base)) return true;
    }
    return false;
}

// ---- tests ----

test "a moved element flags its lane alone, a rebuilt terminal none, at every place in a vector" {
    // Oracle: SC6 by hand. Three terminals: the third is 0.3 over a base of 1.1, and
    // 1.1 + (0.3 - 1.1) is not 0.3 in doubles; 0.31 is no such sum; a NaN always flags.
    const testing = std.testing;
    const count = 21;
    const rounded = @as(f64, 1.1) + (@as(f64, 0.3) - @as(f64, 1.1));
    try testing.expect(rounded != 0.3);
    var iterate: [3][count]f64 = .{ @splat(1.1), @splat(0.7), @splat(0.3) };
    const at: [3][*]const f64 = .{ &iterate[0], &iterate[1], &iterate[2] };
    for ([_]f64{ 0.3, rounded, 0.31, std.math.nan(f64) }, [_]bool{ false, false, true, true }) |value, moves| for (0..count) |element| for ([_]usize{ 1, 2, 5 }) |lane_count| {
        iterate[2] = @splat(0.3);
        var point = iterate;
        point[2][element] = value;
        if (std.math.isNan(value)) iterate[2][element] = value;
        const evaluated: [3][*]const f64 = .{ &point[0], &point[1], &point[2] };
        var lanes: [5]bool = @splat(false);
        // In two calls, as two chunks of a batch run.
        const flags: Flags = .{ .lanes = lanes[0..lane_count], .unknown_count = 3 };
        const differs = [2]bool{ mark(flags, &at, &evaluated, 0, 9), mark(flags, &at, &evaluated, 9, count) };
        for (differs, [2]bool{ element < 9, element >= 9 }) |any, here| try testing.expectEqual(here and value != 0.3, any);
        for (lanes[0..lane_count], 0..) |flag, lane| try testing.expectEqual(moves and element % lane_count == lane, flag);
    };
}
