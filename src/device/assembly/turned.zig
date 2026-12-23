//! Vectors turned: `count` vectors of `length` numbers in, the numbers at each
//! place of them as a vector of its own out. What replay learns is computed a
//! vector a quantity and kept a vector an element.
//! Cites: docs/DECISIONS.md RB1.
//!
//! Contents:
//! - `pub inline fn turned(comptime count: usize, comptime length: usize, from: [count]@Vector(length, f32)) [length]@Vector(count, f32)`

const std = @import("std");

/// The rows of `from` as columns: number `i` of vector `j` is number `j` of vector `i`.
pub inline fn turned(comptime count: usize, comptime length: usize, from: [count]@Vector(length, f32)) [length]@Vector(count, f32) {
    if (count == 8 and length == 8) {
        // Three rounds of interleaving the first half with the second, as a deck is shuffled, give the transpose.
        const low = comptime interleaving(0);
        const high = comptime interleaving(4);
        var now = from;
        inline for (0..3) |_| {
            var next: [8]@Vector(8, f32) = undefined;
            inline for (0..4) |i| {
                next[2 * i] = @shuffle(f32, now[i], now[i + 4], low);
                next[2 * i + 1] = @shuffle(f32, now[i], now[i + 4], high);
            }
            now = next;
        }
        return now;
    }
    var out: [length][count]f32 = undefined;
    inline for (0..count) |i| {
        const numbers: [length]f32 = from[i];
        inline for (0..length) |j| out[j][i] = numbers[j];
    }
    var vectors: [length]@Vector(count, f32) = undefined;
    inline for (&vectors, out) |*vector, numbers| vector.* = numbers;
    return vectors;
}

// ---- private ----

/// The shuffle that takes `first`, `first + 1`, .. of two vectors in turn.
fn interleaving(comptime first: i32) @Vector(8, i32) {
    var mask: [8]i32 = undefined;
    for (0..4) |i| {
        mask[2 * i] = first + @as(i32, @intCast(i));
        mask[2 * i + 1] = ~(first + @as(i32, @intCast(i)));
    }
    return mask;
}

// ---- tests ----

test turned {
    // Oracle: the definition, number by number, at every width a pack has.
    inline for (.{ 1, 2, 4, 8 }) |count| {
        var from: [count]@Vector(8, f32) = undefined;
        for (&from, 0..) |*vector, i| {
            var numbers: [8]f32 = undefined;
            for (&numbers, 0..) |*number, j| number.* = @floatFromInt(10 * i + j);
            vector.* = numbers;
        }
        const columns = turned(count, 8, from);
        for (columns, 0..) |column, j| for (@as([count]f32, column), 0..) |number, i| {
            try std.testing.expectEqual(@as(f32, @floatFromInt(10 * i + j)), number);
        };
        try std.testing.expectEqual(from, turned(8, count, columns));
    }
}
