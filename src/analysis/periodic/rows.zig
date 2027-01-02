//! A matrix by rows, for its product with the samples of a period: a pattern
//! by columns in; which slots and columns each row has, and one row of
//! `y = A x` at every sample, out. A row's samples lie side by side in its
//! values, in `x` and in `y`, so a row reads each run of them from end to end,
//! where `matrix.apply` goes through the whole matrix once for every few
//! lanes. The bytes are that one's: each row adds its terms in ascending column order.
//! Cites: docs/DECISIONS.md P23.
//!
//! Contents:
//! - `pub const Rows = struct`: a pattern by rows.
//!     - `pub fn init(gpa: Allocator, pattern: Pattern) Allocator.Error!Rows`
//!     - `pub fn ofColumns(gpa: Allocator, pattern: Pattern) Allocator.Error!Rows`
//!     - `pub fn deinit(rows: *Rows, gpa: Allocator) void`
//!     - `pub fn times(rows: Rows, row: usize, values: []const f64, x: []const f64, y: []f64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Pattern = core.pattern.Pattern;

/// A pattern by rows: row `r` has the entries `starts[r] .. starts[r + 1]`, their columns ascending.
pub const Rows = struct {
    starts: []const u32,
    slots: []const u32,
    columns: []const u32,

    /// Deals the slots of `pattern` to their rows. Caller owns the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, pattern: Pattern) Allocator.Error!Rows {
        const n: usize = pattern.unknownCount();
        const count: usize = pattern.slotCount();
        const memory = try gpa.alloc(u32, n + 1 + 2 * count);
        // One place on, so that filling a row moves its start to where the next one begins.
        const next, const slots, const columns = .{ memory[1..][0..n], memory[n + 1 ..][0..count], memory[n + 1 + count ..] };
        @memset(memory[0 .. n + 1], 0);
        for (pattern.row_of) |row| {
            if (row.index() + 1 < n) next[row.index() + 1] += 1;
        }
        for (1..n) |row| next[row] += next[row - 1];
        for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const place = &next[pattern.row_of[slot].index()];
            slots[place.*] = @intCast(slot);
            columns[place.*] = @intCast(column);
            place.* += 1;
        };
        assert(n == 0 or next[n - 1] == count);
        return .{ .starts = memory[0 .. n + 1], .slots = slots, .columns = columns };
    }

    /// The transpose's: row `r` is column `r` of `pattern`, whose slots stand in order. Caller owns the result and must `deinit` it with `gpa`.
    pub fn ofColumns(gpa: Allocator, pattern: Pattern) Allocator.Error!Rows {
        const n: usize = pattern.unknownCount();
        const count: usize = pattern.slotCount();
        const memory = try gpa.alloc(u32, n + 1 + 2 * count);
        const starts, const slots, const columns = .{ memory[0 .. n + 1], memory[n + 1 ..][0..count], memory[n + 1 + count ..] };
        @memcpy(starts, pattern.column_starts);
        for (slots, columns, pattern.row_of, 0..) |*slot, *column, row, at| slot.*, column.* = .{ @intCast(at), row.index() };
        return .{ .starts = starts, .slots = slots, .columns = columns };
    }

    /// Frees the lists with the `gpa` that `init` used.
    pub fn deinit(rows: *Rows, gpa: Allocator) void {
        gpa.free(rows.starts.ptr[0 .. rows.starts.len + 2 * rows.slots.len]);
        rows.* = undefined;
    }

    /// `y`, row `row` of `A x` at every sample: `values[slot * S + sample]` and `x[column * S + sample]` in, `S` values out.
    /// Allocates nothing. Asserts whole columns.
    pub fn times(rows: Rows, row: usize, values: []const f64, x: []const f64, y: []f64) void {
        const samples = y.len;
        assert(values.len == rows.slots.len * samples);
        assert(x.len % samples == 0);
        @memset(y, 0);
        for (rows.slots[rows.starts[row]..rows.starts[row + 1]], rows.columns[rows.starts[row]..rows.starts[row + 1]]) |slot, column| {
            const a = values[@as(usize, slot) * samples ..][0..samples];
            const b = x[@as(usize, column) * samples ..][0..samples];
            var at: usize = 0;
            inline for (.{ 8, 1 }) |width| {
                const F = core.lanes.Lanes(f64, width);
                while (at + width <= samples) : (at += width) F.store(y, at, F.load(y, at) + F.load(a, at) * F.load(b, at));
            }
        }
    }
};
