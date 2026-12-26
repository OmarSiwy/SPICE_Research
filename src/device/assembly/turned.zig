//! Vectors turned: `count` vectors of `length` numbers in, the numbers at each
//! place of them as a vector of its own out. What replay learns is computed a
//! vector a quantity and kept a vector an element.
//! Cites: docs/DECISIONS.md RB1.
//!
//! Contents:
//! - `pub inline fn turned(comptime count: usize, comptime length: usize, from: [count]@Vector(length, f32)) [length]@Vector(count, f32)`

const std = @import("std");

/// The rows of `from` as columns: number `i` of vector `j` is number `j` of vector `i`. Both counts are powers of two.
pub inline fn turned(comptime count: usize, comptime length: usize, from: [count]@Vector(length, f32)) [length]@Vector(count, f32) {
    const half = comptime @as(usize, @max(count, length)) / 2;
    if (count < length) {
        var first: [count]@Vector(half, f32) = undefined;
        var last: [count]@Vector(half, f32) = undefined;
        inline for (&first, &last, from) |*low, *high, vector| {
            const numbers: [length]f32 = vector;
            low.* = numbers[0..half].*;
            high.* = numbers[half..].*;
        }
        return turned(count, half, first) ++ turned(count, half, last);
    }
    if (count > length) {
        var vectors: [length]@Vector(count, f32) = undefined;
        inline for (&vectors, turned(half, length, from[0..half].*), turned(half, length, from[half..].*)) |*vector, first, last| {
            vector.* = @as([half]f32, first) ++ @as([half]f32, last);
        }
        return vectors;
    }
    // As many rounds of interleaving the first half with the second, as a deck is shuffled, as the count has halvings give the transpose.
    var now = from;
    inline for (0..comptime std.math.log2_int(usize, count)) |_| {
        var next: [count]@Vector(count, f32) = undefined;
        inline for (0..half) |i| {
            next[2 * i] = @shuffle(f32, now[i], now[i + half], interleaving(count, 0));
            next[2 * i + 1] = @shuffle(f32, now[i], now[i + half], interleaving(count, half));
        }
        now = next;
    }
    return now;
}

// ---- private ----

/// The shuffle that takes `first`, `first + 1`, .. of two vectors of `length` in turn.
fn interleaving(comptime length: usize, comptime first: i32) @Vector(length, i32) {
    var mask: [length]i32 = undefined;
    for (0..length / 2) |i| {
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
