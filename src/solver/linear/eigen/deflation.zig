//! The infinite eigenvalues of a small dense pencil taken out: `A` and `B`
//! in; a smaller pair whose `B` is regular, and whose eigenvalues are the
//! finite ones, out. Rows of `B` that elimination brings to nothing are
//! equations of `A` alone; each takes one unknown, and so an eigenvalue at
//! infinity, out of the others. What is left of `B` may be singular again,
//! where infinity had a chain, so it goes on until `B` is regular.
//! What is nothing is told by a bound on the rounding in each entry, carried
//! along, and by no size: a circuit's poles span fifteen decades, and a
//! femtofarad beside a farad is a pole at 1e15 radians a second. A pivot
//! that is no more than a thousand times its bound counts as doubtful.
//! Cites: Golub and Van Loan, 4th ed., 7.7 (deflation of a singular `B`);
//! Higham, Accuracy and Stability, 2nd ed., 3.3 (running error bounds); docs/DECISIONS.md SS8.
//!
//! Contents:
//! - `pub const unit`: the most that one rounding takes, as a share.
//! - `pub const widths`: how many elements a loop over a row takes at once.
//! - `pub const Entries = struct`: a matrix and the bounds beside it.
//!     - `pub fn subtract(entries: Entries, to: usize, other: Entries, from: usize, times: f64, share: f64, count: usize) void`
//!     - `pub fn shareOf(entries: Entries, at: usize) f64`
//! - `pub const Shrinking = struct`: the pencil on the way.
//!     - `pub fn regular(pencil: *Shrinking) error{SingularPencil}!void`

const std = @import("std");

/// The most that one rounding takes, as a share.
pub const unit = std.math.floatEps(f64) / 2;

/// How many elements of a row go side by side, the most first; the bits are those of one at a time.
pub const widths = [_]usize{ 4, 1 };

/// One matrix of a pencil under elimination, and beside each entry a bound on what rounding has put into it.
pub const Entries = struct {
    values: []f64,
    off: []f64,

    /// Row `to` less `times` the row `from` of `other`, in the first `count` columns; `times` is itself off by the share `share`.
    pub fn subtract(entries: Entries, to: usize, other: Entries, from: usize, times: f64, share: f64, count: usize) void {
        var at: usize = 0;
        inline for (widths) |width| while (at + width <= count) : (at += width) {
            const Lanes = @Vector(width, f64);
            const value, const off = .{ entries.values[to + at ..][0..width], entries.off[to + at ..][0..width] };
            const less = @as(Lanes, @splat(times)) * @as(Lanes, other.values[from + at ..][0..width].*);
            const left = @as(Lanes, value.*) - less;
            const by_off = @as(Lanes, @splat(@abs(times))) * @as(Lanes, other.off[from + at ..][0..width].*);
            off.* = @as(Lanes, off.*) + (by_off + @abs(less) * @as(Lanes, @splat(share + unit)) + @as(Lanes, @splat(unit)) * @abs(left));
            value.* = left;
        };
    }

    /// The share of entry `at` that rounding may be.
    pub fn shareOf(entries: Entries, at: usize) f64 {
        return entries.off[at] / @abs(entries.values[at]);
    }
};

/// A pencil while its infinite eigenvalues are taken out: its first `size` rows and columns.
pub const Shrinking = struct {
    a: Entries,
    b: Entries,
    stride: usize,
    size: usize,
    /// The pivots of the regular `B` that may be rounding to a thousandth or more.
    doubtful: usize = 0,
    /// Scratch: the largest entry of each row, and of each column.
    largest: [2][]f64,
    /// Whether `b` holds conductances, which stand a hundred in a row. There the error of a multiplier and that of what it multiplies are one and
    /// cancel; bounds on each grow by a third a step, until they take a leak of 1e-12 S for rounding. So none is carried by a multiplier, and
    /// eight times the rest is what may be rounding.
    is_long: bool = false,

    /// Eliminates until `B` is regular; every step is one the determinant's roots do not see.
    pub fn regular(pencil: *Shrinking) error{SingularPencil}!void {
        const stride = pencil.stride;
        const carried: f64 = if (pencil.is_long) 0 else 1;
        while (pencil.size > 0) {
            const n = pencil.size;
            pencil.doubtful = 0;
            var rank: usize = 0;
            while (rank < n and pencil.pivot(pencil.b, .{ rank, n }, .{ rank, n }, rank)) : (rank += 1) {
                const by = rank * stride;
                const own = pencil.b.shareOf(by + rank);
                pencil.doubtful += @intFromBool(own > 1e-3);
                for (rank + 1..n) |row| {
                    const at = row * stride;
                    if (pencil.b.values[at + rank] == 0) continue;
                    const times = pencil.b.values[at + rank] / pencil.b.values[by + rank];
                    const share = carried * (own + pencil.b.shareOf(at + rank));
                    pencil.b.subtract(at, pencil.b, by, times, share, n);
                    pencil.a.subtract(at, pencil.a, by, times, share, n);
                    pencil.b.values[at + rank] = 0;
                    pencil.b.off[at + rank] = 0;
                }
            }
            if (rank == n) return;
            // The rows from `rank` on are equations without `s`: each gives a column by the others, in both matrices.
            var last = n;
            while (last > rank) {
                last -= 1;
                if (!pencil.pivot(pencil.a, .{ rank, last + 1 }, .{ 0, last + 1 }, last)) return error.SingularPencil;
                const by = last * stride;
                const own = pencil.a.shareOf(by + last);
                for (0..last) |row| for ([_]Entries{ pencil.a, pencil.b }) |of| {
                    const at = row * stride;
                    if (of.values[at + last] == 0) continue;
                    of.subtract(at, pencil.a, by, of.values[at + last] / pencil.a.values[by + last], carried * (own + of.shareOf(at + last)), last);
                };
            }
            pencil.size = rank;
        }
    }

    /// Brings to row and column `to` the entry of `of`, in those rows and columns, that is most of its own row and
    /// column and more than rounding, and what may be rounding there to zero. Whether there is one.
    fn pivot(pencil: *Shrinking, of: Entries, rows: [2]usize, columns: [2]usize, to: usize) bool {
        const stride = pencil.stride;
        const by_row, const by_column = pencil.largest;
        const times: f64 = if (pencil.is_long) 8 else 1;
        @memset(by_row, 0);
        @memset(by_column, 0);
        for (rows[0]..rows[1]) |row| {
            var column = columns[0];
            inline for (widths) |width| while (column + width <= columns[1]) : (column += width) {
                const Lanes = @Vector(width, f64);
                const value, const none = .{ of.values[row * stride + column ..][0..width], @as(Lanes, @splat(0)) };
                const is_rounding = @abs(@as(Lanes, value.*)) <= @as(Lanes, @splat(times)) * @as(Lanes, of.off[row * stride + column ..][0..width].*);
                const left = @select(f64, is_rounding, none, @as(Lanes, value.*));
                value.* = left;
                by_row[row] = @max(by_row[row], @reduce(.Max, @abs(left)));
                by_column[column..][0..width].* = @max(@as(Lanes, by_column[column..][0..width].*), @abs(left));
            };
        }
        var best: f64 = 0;
        var at: [2]usize = undefined;
        for (rows[0]..rows[1]) |row| {
            var column = columns[0];
            inline for (widths) |width| while (column + width <= columns[1]) : (column += width) {
                const Lanes = @Vector(width, f64);
                const size = @abs(@as(Lanes, of.values[row * stride + column ..][0..width].*));
                // Nothing in a row or a column of nothing is no number, and so no more than the best.
                const share = size / @as(Lanes, @splat(by_row[row])) * (size / @as(Lanes, by_column[column..][0..width].*));
                if (!@reduce(.Or, share > @as(Lanes, @splat(best)))) continue;
                for (@as([width]f64, share), 0..) |one, k| if (one > best) {
                    best = one;
                    at = .{ row, column + k };
                };
            };
        }
        if (best == 0) return false;
        for ([_][]f64{ pencil.a.values, pencil.a.off, pencil.b.values, pencil.b.off }) |plane| {
            for (0..pencil.size) |k| std.mem.swap(f64, &plane[at[0] * stride + k], &plane[to * stride + k]);
            for (0..pencil.size) |k| std.mem.swap(f64, &plane[k * stride + at[1]], &plane[k * stride + to]);
        }
        return true;
    }
};
