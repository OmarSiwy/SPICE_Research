//! The row update of dense elimination, packed: a row, a multiplier and a
//! source row in; the row less the multiple out, a full vector at a time.
//! Each element is one rounded product and one rounded difference, so the
//! bits are the plain loop's. Zig 0.17.1 leaves that loop scalar.
//! Cites: research round 5, `audit-linear/REPORT.md` section 3, item 6
//! (2.1 times on `solveDense`); docs/DECISIONS.md SO9.
//!
//! Contents:
//! - `pub fn subtractScaled(target: []f64, multiplier: f64, source: []const f64) void`
//! - `pub fn subtractScaledSumming(target: []f64, terms: []f64, multiplier: f64, source: []const f64) void`

const std = @import("std");
const assert = std.debug.assert;
const tileWidth = @import("sparse_lu/front.zig").tileWidth;

/// `target -= multiplier source`. Asserts rows of one length, which do not overlap.
pub fn subtractScaled(target: []f64, multiplier: f64, source: []const f64) void {
    assert(target.len == source.len);
    const width = comptime tileWidth(f64);
    const V = @Vector(width, f64);
    const factor: V = @splat(multiplier);
    const whole = target.len / width * width;
    var at: usize = 0;
    while (at < whole) : (at += width) {
        target[at..][0..width].* = @as(V, target[at..][0..width].*) - factor * @as(V, source[at..][0..width].*);
    }
    for (target[whole..], source[whole..]) |*value, from| value.* -= multiplier * from;
}

/// `subtractScaled`, with each update's magnitude added to `terms`.
/// Asserts rows of one length, which do not overlap.
pub fn subtractScaledSumming(target: []f64, terms: []f64, multiplier: f64, source: []const f64) void {
    assert(target.len == source.len);
    assert(terms.len == source.len);
    const width = comptime tileWidth(f64);
    const V = @Vector(width, f64);
    const factor: V = @splat(multiplier);
    const whole = target.len / width * width;
    var at: usize = 0;
    while (at < whole) : (at += width) {
        const update = factor * @as(V, source[at..][0..width].*);
        target[at..][0..width].* = @as(V, target[at..][0..width].*) - update;
        terms[at..][0..width].* = @as(V, terms[at..][0..width].*) + @abs(update);
    }
    for (target[whole..], terms[whole..], source[whole..]) |*value, *term, from| {
        const update = multiplier * from;
        value.* -= update;
        term.* += @abs(update);
    }
}

// ---- tests ----

test "both updates are bitwise the plain loop at every length around a vector" {
    // Oracle: the scalar loop, on random rows of 0 to 3 vectors and a tail.
    var prng: std.Random.DefaultPrng = .init(0x70e);
    const random = prng.random();
    for (0..28) |length| {
        var rows: [4][28]f64 = undefined;
        for (&rows) |*row| for (row) |*value| {
            value.* = random.float(f64) - 0.5;
        };
        const source = rows[0][0..length];
        const multiplier = random.float(f64) * 3 - 1.5;
        var want = rows[1];
        var want_terms = rows[2];
        for (want[0..length], want_terms[0..length], source) |*value, *term, from| {
            value.* -= multiplier * from;
            term.* += @abs(multiplier * from);
        }
        rows[3] = rows[1];
        subtractScaled(rows[1][0..length], multiplier, source);
        subtractScaledSumming(rows[3][0..length], rows[2][0..length], multiplier, source);
        try std.testing.expectEqualSlices(u64, @ptrCast(&want), @ptrCast(&rows[1]));
        try std.testing.expectEqualSlices(u64, @ptrCast(&want), @ptrCast(&rows[3]));
        try std.testing.expectEqualSlices(u64, @ptrCast(&want_terms), @ptrCast(&rows[2]));
    }
}
