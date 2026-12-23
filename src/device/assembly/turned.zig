//! Vectors turned: `count` vectors of `length` numbers in, the numbers at each
//! place of them as a vector of its own out. What is computed a vector a
//! quantity is kept a transistor at a time, and one number at a time the way
//! between cost as much as the evaluation.
//! Cites: docs/DECISIONS.md RB1, GA4.
//!
//! Contents:
//! - `pub inline fn turned(comptime T: type, comptime count: usize, comptime length: usize, from: [count]@Vector(length, T)) [length]@Vector(count, T)`

const std = @import("std");

/// The rows of `from` as columns: number `i` of vector `j` is number `j` of vector `i`.
pub inline fn turned(comptime T: type, comptime count: usize, comptime length: usize, from: [count]@Vector(length, T)) [length]@Vector(count, T) {
    if (count == 8 and length == 8) {
        // Three rounds of interleaving the first half with the second, as a deck is shuffled, give the transpose.
        const low = comptime interleaving(0);
        const high = comptime interleaving(4);
        var now = from;
        inline for (0..3) |_| {
            var next: [8]@Vector(8, T) = undefined;
            inline for (0..4) |i| {
                next[2 * i] = @shuffle(T, now[i], now[i + 4], low);
                next[2 * i + 1] = @shuffle(T, now[i], now[i + 4], high);
            }
            now = next;
        }
        return now;
    }
    if (count == 4 and length == 8) {
        // The first and the third, the second and the fourth, then these two: a vector holds two columns.
        const low = comptime interleaving(0);
        const high = comptime interleaving(4);
        var columns: [length]@Vector(count, T) = undefined;
        inline for (.{ low, high }, 0..) |half, h| {
            const odd = @shuffle(T, from[0], from[2], half);
            const even = @shuffle(T, from[1], from[3], half);
            inline for (.{ low, high }, 0..) |part, p| {
                const pair: [8]T = @shuffle(T, odd, even, part);
                columns[4 * h + 2 * p] = pair[0..4].*;
                columns[4 * h + 2 * p + 1] = pair[4..8].*;
            }
        }
        return columns;
    }
    var out: [length][count]T = undefined;
    inline for (0..count) |i| {
        const numbers: [length]T = from[i];
        inline for (0..length) |j| out[j][i] = numbers[j];
    }
    var vectors: [length]@Vector(count, T) = undefined;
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
    inline for (.{ f32, f64 }) |T| inline for (.{ 1, 2, 4, 8 }) |count| {
        var from: [count]@Vector(8, T) = undefined;
        for (&from, 0..) |*vector, i| {
            var numbers: [8]T = undefined;
            for (&numbers, 0..) |*number, j| number.* = @floatFromInt(10 * i + j);
            vector.* = numbers;
        }
        const columns = turned(T, count, 8, from);
        for (columns, 0..) |column, j| for (@as([count]T, column), 0..) |number, i| {
            try std.testing.expectEqual(@as(T, @floatFromInt(10 * i + j)), number);
        };
        try std.testing.expectEqual(from, turned(T, 8, count, columns));
    };
}
