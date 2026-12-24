//! The matrix of branches a held factor is made of: a conductance and a
//! capacitance plane on one pattern in, a symmetric matrix with nothing
//! positive off its diagonal and no negative row sum out, which has a thinned
//! `L D L'` whatever is left out of it. Between two unknowns only the smaller
//! of the two directions of a conductance counts; what a row and its column
//! leave over is the branch to ground. The row and column of a current, which
//! is no node, are left as they are for `taken.zig`, which takes them out.
//! Cites: docs/DECISIONS.md HF2; Meijerink and van der Vorst (1977).
//!
//! Contents:
//! - `pub fn branches(gpa: Allocator, pattern: Pattern, voltage: []const bool, conductance: []const f64, capacitance: []const f64, weight: f64, entry_of: ?[]const u32, out: []f64) Allocator.Error!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const Pattern = core.pattern.Pattern;

/// A conductance to ground on every unknown, in siemens: a node that only
/// gates and open switches touch has none at an infinite step.
const floor_siemens = 1e-12;

/// The matrix of branches behind `conductance` and `weight` times
/// `capacitance`, both on `pattern`, one value an entry of the matrix that
/// is factored into `out` (`entry_of` a slot, or the slot itself). Only node
/// voltages have branches; one whose other end is not in the matrix goes to its diagonal.
/// A current's entries are both planes' sum.
pub fn branches(gpa: Allocator, pattern: Pattern, voltage: []const bool, conductance: []const f64, capacitance: []const f64, weight: f64, entry_of: ?[]const u32, out: []f64) Allocator.Error!void {
    const n: usize = pattern.unknownCount();
    const sums = try gpa.alloc(f64, 5 * n);
    defer gpa.free(sums);
    @memset(sums, 0);
    const diagonal = sums[0..n];
    // What each row and each column leaves over: the branch to ground, by either direction.
    const row_sums = [2][]f64{ sums[n..][0..n], sums[2 * n ..][0..n] };
    const column_sums = [2][]f64{ sums[3 * n ..][0..n], sums[4 * n ..] };
    // The slot of (c, r) while the columns go by: `r`'s rows are met in the order of `c`.
    const cursors = try gpa.dupe(u32, pattern.column_starts[0..n]);
    defer gpa.free(cursors);
    @memset(out, 0);
    for (0..n) |column| {
        for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const row = pattern.row_of[slot].index();
            if (!voltage[row] or !voltage[column]) {
                const entry = if (entry_of) |entries| entries[slot] else slot;
                if (entry < out.len) out[entry] = conductance[slot] + weight * capacitance[slot];
                continue;
            }
            for ([_][]const f64{ conductance, capacitance }, row_sums, column_sums) |values, by_row, by_column| {
                by_row[row] += values[slot];
                by_column[column] += values[slot];
            }
            if (row == column) continue;
            const cursor = &cursors[row];
            while (cursor.* < pattern.column_starts[row + 1] and pattern.row_of[cursor.*].index() < column) cursor.* += 1;
            const mirrored = cursor.* < pattern.column_starts[row + 1] and pattern.row_of[cursor.*].index() == column;
            const back: [2]f64 = if (mirrored) .{ conductance[cursor.*], capacitance[cursor.*] } else .{ 0, 0 };
            const branch = branchOf(.{ -conductance[slot], -back[0] }, .{ -capacitance[slot], -back[1] }, weight);
            diagonal[row] += branch;
            if (!mirrored) diagonal[column] += branch;
            const entry = if (entry_of) |entries| entries[slot] else slot;
            if (entry < out.len) out[entry] = -branch;
        }
    }
    for (0..n) |unknown| {
        if (!voltage[unknown]) continue;
        const own = diagonal[unknown] + floor_siemens + branchOf(.{ row_sums[0][unknown], column_sums[0][unknown] }, .{ row_sums[1][unknown], column_sums[1][unknown] }, weight);
        for (pattern.column_starts[unknown]..pattern.column_starts[unknown + 1]) |slot| {
            if (pattern.row_of[slot].index() != unknown) continue;
            const entry = if (entry_of) |entries| entries[slot] else slot;
            if (entry < out.len) out[entry] = own;
        }
    }
}

// ---- private ----

/// One branch by the two directions its ends give it: the smaller
/// conductance, and the mean capacitance at the step's weight.
fn branchOf(conductance: [2]f64, capacitance: [2]f64, weight: f64) f64 {
    return @max(0, @min(conductance[0], conductance[1])) + @max(0, weight * 0.5 * (capacitance[0] + capacitance[1]));
}

// ---- tests ----

const testing = std.testing;

test "a channel leaves its output conductance, a transconductance nothing, a held node a branch to ground" {
    // Oracle: by hand. Unknowns 0 (drain), 1 (gate), 2 (a held node), 3 (its source's
    // branch). A channel from drain to the held node: row 0 is (g + 0, 5, -(g + 5)) with
    // g = 2 S, its source's row the negative; the smaller direction between 0 and 2 is 2,
    // between 0 and 1 nothing. Capacitances of 3 F between 0 and 1 and 4 F from 1 to
    // ground at weight 10. A charge of the held node moves with 1 alone, 2 F with no entry
    // back: half of it is a branch, the rest column 1's to ground. Only 0 and 1 are factored.
    const gpa = testing.allocator;
    const rows = [_]core.UnknownId{ .from(0), .from(1), .from(2), .from(0), .from(1), .from(2), .from(0), .from(2), .from(3), .from(2) };
    const columns = [_]core.UnknownId{ .from(0), .from(0), .from(0), .from(1), .from(1), .from(1), .from(2), .from(2), .from(2), .from(3) };
    var built = try core.pattern.build(gpa, 4, &rows, &columns);
    defer built.deinit(gpa);
    const conductance = [_]f64{ 2, 0, -2, 5, 0, -5, -7, 7, 1, 1 };
    const capacitance = [_]f64{ 3, -3, 0, -3, 7, -2, 0, 0, 0, 0 };
    // Slots by column: 0: (0, 1, 2); 1: (0, 1, 2); 2: (0, 2, 3); 3: (2). Entries of 0 and 1's four slots first.
    const none = std.math.maxInt(u32);
    const entry_of = [_]u32{ 0, 1, 4, 2, 3, 5, 6, 7, none, none };
    var out: [4]f64 = undefined;
    try branches(gpa, built.pattern, &.{ true, true, true, false }, &conductance, &capacitance, 10, &entry_of, &out);
    // Row 0: 2 to the held node, 30 to the gate. Row 1: 30, 10 to the held node, and to
    // ground the mean of its row's 4 F and its column's 2 F.
    const want = [4]f64{ 32 + floor_siemens, -30, -30, 70 + floor_siemens };
    for (want, out) |expected, value| try testing.expectApproxEqAbs(expected, value, 1e-12);
}
