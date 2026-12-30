//! P4, the wave-order operating-point initialiser: registered item 7 of
//! build brief 2.5, mode class in its path. This file holds its graph: a
//! DC Jacobian's structure in (the system's pattern and which of its slots
//! carry a DC entry); out, the waves: the unknowns cut into the strongly
//! connected components of the DC dependency graph, each with the rows of
//! its own equations, levelled so that every component reads only itself
//! and components of earlier waves. The equations are matched to the
//! unknowns first (a zero-free diagonal, `sparse_lu.transversal`), so a
//! voltage source's node is solved by its branch row and the rails tear:
//! the node reads nothing, and the branch current, solved by the node's
//! KCL row, reads every device on it and is read by none. The operating
//! point solves the waves in order, Newton on each component with every
//! earlier wave final (`operating_point/waves.zig`), then runs ordinary
//! Newton from that point and accepts by the unchanged test, so the
//! published point is the incumbent's; only the path to it differs.
//!
//! Admitted (`plan.Item.wave_order_start`): an operating point. Fallback:
//! Newton from zero and the continuation ladder
//! (`plan.Initialiser.continuation`), which also runs when the DC graph has
//! no zero-free diagonal. Oracle (brief 4.10): P4's point against the
//! unchanged acceptance test (`tests/wave_order.zig`). The DC pattern the
//! contract does not declare (request 22) is the Jacobian's own at two
//! probe points: a slot exactly zero in every lane at both carries no DC
//! entry (a MOS gate row with no gate current). Adapted from round 3's
//! `prelayout/p3_op.py` (`wave_init`). Evidence: 4 to 9 evaluations per
//! instance on feed-forward logic and chains where the ladder took 92 to
//! 1,531 or failed; no gain on five of nine circuits (toy model, the
//! incumbent's limiting a simplified port; round 3 `audit/AUDIT.md`).
//! Kill experiment (round 3 `prelayout/REPORT.md`, P4): operating-point
//! decks; dead if evaluations fall less than 3 times or the largest
//! component holds over half the unknowns after tearing the rails. Run
//! here on the bench's cold-start cases (docs/RESEARCH.md item 7).
//! Cites: build brief 2.5 item 7 and 4.6 ("Operating-point initialiser (P4)
//! as a step before Newton"); Wei, "Large-Scale Circuit Simulation", 1982
//! (DC in analysis order, SCC contraction), opened by round 3; Duff,
//! ACM TOMS 7(3), 1981 (the matching); Tarjan, SIAM J. Comput. 1(2), 1972.
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const Error`: why a DC graph has no waves.
//! - `pub const Waves = struct`: the components and their waves.
//!     - `pub fn init(gpa: Allocator, pattern: Pattern, dc: []const bool) (Allocator.Error || Error)!Waves`
//!     - `pub fn holdsTogether(waves: Waves, gpa: Allocator, pattern: Pattern, kept: anytype) Allocator.Error!bool`
//!     - `pub fn deinit(waves: *Waves, gpa: Allocator) void`
//!     - `pub fn waveCount(waves: Waves) u32`, `pub fn blocksOf(waves: Waves, wave: u32) [2]u32`
//!     - `pub fn unknownsOf(waves: Waves, block: u32) []const u32`, `pub fn rowsOf(waves: Waves, block: u32) []const u32`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const transversal = @import("../linear/sparse_lu/root.zig").transversal;
const Pattern = core.pattern.Pattern;

/// The planner's tag for this item (`plan.Item`).
pub const item = .wave_order_start;
/// Its class (`plan.Class`): it changes Newton's path, not its acceptance.
pub const class = .mode;
/// A01's box: R2 for the Jacobians of each wave's Newton, R3 for its convergence.
pub const requires: core.requirements.Set = .initMany(&.{ .analytic_jacobians, .smoothness });

/// Why a DC graph has no waves.
pub const Error = transversal.Error;

/// The strongly connected components of a DC dependency graph, in waves.
/// Block `b` holds `unknowns[block_starts[b] .. block_starts[b + 1]]`, each
/// with the row of its equation at the same position of `rows`; wave `w`
/// holds blocks `wave_starts[w] .. wave_starts[w + 1]`, and every block
/// reads only itself and blocks of earlier waves. Owned by the caller of `init`.
pub const Waves = struct {
    block_starts: []u32,
    unknowns: []u32,
    rows: []u32,
    wave_starts: []u32,
    /// Per block, whether a later block reads it.
    read: []bool,
    /// The most unknowns one block holds.
    largest: u32,

    /// The waves of the DC graph of `pattern`: its slots where `dc` is
    /// true (one flag per slot). Caller owns the result and must `deinit`
    /// it with `gpa`; scratch comes from `gpa`. Errors: `OutOfMemory`;
    /// `StructurallySingular` when no zero-free diagonal exists (a node
    /// with no DC path), with nothing allocated.
    /// Asserts one flag per slot.
    pub fn init(gpa: Allocator, pattern: Pattern, dc: []const bool) (Allocator.Error || Error)!Waves {
        const n = pattern.unknownCount();
        assert(dc.len == pattern.slotCount());
        assert(n >= 1);
        // The DC pattern, and the row each unknown's equation is matched to.
        var kept: u32 = 0;
        for (dc) |flag| kept += @intFromBool(flag);
        const starts = try gpa.alloc(u32, @as(usize, n) + 1);
        defer gpa.free(starts);
        const rows = try gpa.alloc(u32, 2 * @as(usize, kept));
        defer gpa.free(rows);
        const column_starts = starts[0 .. n + 1];
        const dc_rows = rows[0..kept];
        var at: u32 = 0;
        for (0..n) |column| {
            column_starts[column] = at;
            for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                if (!dc[slot]) continue;
                dc_rows[at] = pattern.row_of[slot].index();
                at += 1;
            }
        }
        column_starts[n] = at;
        assert(at == kept);
        const row_of_unknown = try gpa.alloc(u32, 2 * @as(usize, n));
        defer gpa.free(row_of_unknown);
        try transversal.match(gpa, column_starts, dc_rows, row_of_unknown[0..n]);
        const unknown_of_row = row_of_unknown[n..];
        for (row_of_unknown[0..n], 0..) |row, unknown| unknown_of_row[row] = @intCast(unknown);

        const matched_rows = rows[kept..];
        try readersOf(gpa, column_starts, dc_rows, unknown_of_row, matched_rows);
        var blocks = try core.classes.stronglyConnected(gpa, .{ .column_starts = column_starts, .row_of = @ptrCast(matched_rows) });
        defer blocks.deinit(gpa);
        return levelled(gpa, blocks, column_starts, matched_rows, row_of_unknown[0..n]);
    }

    /// Whether over half of the largest block's unknowns would still hang on one another were the slots that `kept.has` refuses left out, by the
    /// matching of `waves`: asked before a new order is made, for it reads that block alone and each of its slots once. Tarjan's search, which ends
    /// where it finds such a component. Asserts the pattern of `waves`.
    pub fn holdsTogether(waves: Waves, gpa: Allocator, pattern: Pattern, kept: anytype) Allocator.Error!bool {
        const n: usize = pattern.unknownCount();
        assert(waves.unknowns.len == n);
        const block: u32 = for (0..waves.read.len) |index| {
            if (waves.block_starts[index + 1] - waves.block_starts[index] == waves.largest) break @intCast(index);
        } else unreachable;
        const members = waves.unknownsOf(block);
        const none = std.math.maxInt(u32);
        const memory = try gpa.alloc(u32, n + 5 * members.len);
        defer gpa.free(memory);
        // Per row the member it is matched to; per member its number and the lowest it reaches, the open path, the search and its next slots.
        const member_of = memory[0..n];
        @memset(member_of, none);
        for (waves.rowsOf(block), 0..) |row, member| member_of[row] = @intCast(member);
        const number = memory[n..][0..members.len];
        const low = memory[n + members.len ..][0..members.len];
        const path = memory[n + 2 * members.len ..][0..members.len];
        const search = memory[n + 3 * members.len ..][0..members.len];
        const next = memory[n + 4 * members.len ..][0..members.len];
        @memset(number, none);
        var found: u32 = 0;
        var open: u32 = 0;
        for (0..members.len) |first| {
            if (number[first] != none) continue;
            var depth: u32 = 1;
            search[0] = @intCast(first);
            next[first] = none;
            while (depth > 0) {
                const at = search[depth - 1];
                if (next[at] == none) {
                    number[at] = found;
                    low[at] = found;
                    found += 1;
                    path[open] = at;
                    open += 1;
                    next[at] = pattern.column_starts[members[at]];
                }
                const deeper: u32 = while (next[at] < pattern.column_starts[members[at] + 1]) {
                    const slot = next[at];
                    next[at] += 1;
                    const to = member_of[pattern.row_of[slot].index()];
                    if (to == none or to == at or !kept.has(slot)) continue;
                    if (number[to] == none) break to;
                    // One in a component that is closed has the highest number of all.
                    low[at] = @min(low[at], low[to]);
                } else none;
                if (deeper != none) {
                    next[deeper] = none;
                    search[depth] = deeper;
                    depth += 1;
                    continue;
                }
                depth -= 1;
                if (depth > 0) low[search[depth - 1]] = @min(low[search[depth - 1]], low[at]);
                if (low[at] != number[at]) continue;
                const top = open;
                while (true) {
                    open -= 1;
                    low[path[open]] = none;
                    if (path[open] == at) break;
                }
                if (2 * @as(u64, top - open) > members.len) return true;
            }
        }
        return false;
    }

    /// Frees the arrays with the `gpa` that made them.
    pub fn deinit(waves: *Waves, gpa: Allocator) void {
        assert(waves.unknowns.len == waves.rows.len);
        gpa.free(waves.block_starts);
        gpa.free(waves.unknowns);
        gpa.free(waves.rows);
        gpa.free(waves.wave_starts);
        gpa.free(waves.read);
        waves.* = undefined;
    }

    /// How many waves there are.
    pub fn waveCount(waves: Waves) u32 {
        assert(waves.wave_starts.len >= 1);
        return @intCast(waves.wave_starts.len - 1);
    }

    /// The blocks of `wave`: `[first, end)`.
    /// Asserts that `wave` is a wave.
    pub fn blocksOf(waves: Waves, wave: u32) [2]u32 {
        assert(wave < waves.waveCount());
        return .{ waves.wave_starts[wave], waves.wave_starts[wave + 1] };
    }

    /// The unknowns of `block`.
    /// Asserts that `block` is a block.
    pub fn unknownsOf(waves: Waves, block: u32) []const u32 {
        assert(block + 1 < waves.block_starts.len);
        return waves.unknowns[waves.block_starts[block]..waves.block_starts[block + 1]];
    }

    /// The rows of the equations of `block`'s unknowns, position by position.
    /// Asserts that `block` is a block.
    pub fn rowsOf(waves: Waves, block: u32) []const u32 {
        assert(block + 1 < waves.block_starts.len);
        return waves.rows[waves.block_starts[block]..waves.block_starts[block + 1]];
    }
};

// ---- private ----

/// The matched graph: `readers` gets, column by column of `column_starts` as `rows` has them, the unknowns whose equations read the column's,
/// ascending: an edge from each unknown to every unknown that reads it. Sorted by turning the matrix twice.
fn readersOf(gpa: Allocator, column_starts: []const u32, rows: []const u32, unknown_of_row: []const u32, readers: []u32) Allocator.Error!void {
    const n = unknown_of_row.len;
    assert(column_starts.len == n + 1);
    assert(readers.len == rows.len);
    const memory = try gpa.alloc(u32, 2 * n + 1 + rows.len);
    defer gpa.free(memory);
    const next = memory[0..n];
    const read_starts = memory[n..][0 .. n + 1];
    const read = memory[2 * n + 1 ..];
    @memset(read_starts, 0);
    for (rows) |row| read_starts[unknown_of_row[row] + 1] += 1;
    for (1..n + 1) |unknown| read_starts[unknown] += read_starts[unknown - 1];
    @memcpy(next, read_starts[0..n]);
    for (0..n) |column| for (rows[column_starts[column]..column_starts[column + 1]]) |row| {
        const at = &next[unknown_of_row[row]];
        read[at.*] = @intCast(column);
        at.* += 1;
    };
    @memcpy(next, column_starts[0..n]);
    for (0..n) |unknown| for (read[read_starts[unknown]..read_starts[unknown + 1]]) |column| {
        readers[next[column]] = @intCast(unknown);
        next[column] += 1;
    };
}

/// The blocks of `blocks` (in topological order) sorted into waves: a
/// block's wave is one past the latest wave of a block it reads, 0 for one
/// that reads none. The matched graph is `starts`/`readers`: column `c`
/// lists the unknowns whose equations read `c`.
fn levelled(gpa: Allocator, blocks: core.classes.Blocks, starts: []const u32, readers: []const u32, row_of_unknown: []const u32) Allocator.Error!Waves {
    const block_count = blocks.count();
    const n = row_of_unknown.len;
    assert(blocks.members.len == n);
    const wave_of = try gpa.alloc(u32, block_count);
    defer gpa.free(wave_of);
    @memset(wave_of, 0);
    const read = try gpa.alloc(bool, block_count);
    defer gpa.free(read);
    @memset(read, false);
    var wave_count: u32 = 0;
    // Topological order: every block a block reads comes before it.
    for (0..block_count) |block| {
        wave_count = @max(wave_count, wave_of[block] + 1);
        for (blocks.unknownsOf(@intCast(block))) |unknown| {
            for (readers[starts[unknown]..starts[unknown + 1]]) |reader| {
                const later = blocks.block_of[reader];
                if (later == block) continue;
                assert(later > block);
                wave_of[later] = @max(wave_of[later], wave_of[block] + 1);
                read[block] = true;
            }
        }
    }
    // Counting sort of the blocks by wave, topological order kept inside one.
    var waves: Waves = undefined;
    waves.wave_starts = try gpa.alloc(u32, wave_count + 1);
    errdefer gpa.free(waves.wave_starts);
    waves.block_starts = try gpa.alloc(u32, block_count + 1);
    errdefer gpa.free(waves.block_starts);
    waves.unknowns = try gpa.alloc(u32, n);
    errdefer gpa.free(waves.unknowns);
    waves.rows = try gpa.alloc(u32, n);
    errdefer gpa.free(waves.rows);
    waves.read = try gpa.alloc(bool, block_count);
    @memset(waves.wave_starts, 0);
    for (wave_of) |wave| waves.wave_starts[wave + 1] += 1;
    for (1..waves.wave_starts.len) |wave| waves.wave_starts[wave] += waves.wave_starts[wave - 1];
    errdefer gpa.free(waves.read);
    const order = try gpa.alloc(u32, block_count);
    defer gpa.free(order);
    var next = try gpa.dupe(u32, waves.wave_starts[0..wave_count]);
    defer gpa.free(next);
    for (wave_of, 0..) |wave, block| {
        order[next[wave]] = @intCast(block);
        next[wave] += 1;
    }
    var at: u32 = 0;
    waves.largest = 0;
    for (order, 0..) |block, position| {
        waves.block_starts[position] = at;
        waves.read[position] = read[block];
        const members = blocks.unknownsOf(block);
        waves.largest = @max(waves.largest, @as(u32, @intCast(members.len)));
        for (members) |unknown| {
            waves.unknowns[at] = unknown;
            waves.rows[at] = row_of_unknown[unknown];
            at += 1;
        }
    }
    waves.block_starts[block_count] = at;
    assert(at == n);
    assert(waves.wave_starts[wave_count] == block_count);
    return waves;
}

// ---- tests ----

const testing = std.testing;

/// The arrays of a pattern of `n` unknowns and `m` slots.
fn Built(comptime n: usize, comptime m: usize) type {
    return struct { starts: [n + 1]u32, rows: [m]core.UnknownId };
}

/// A pattern of `n` unknowns from its entries, `(row, column)`, each column's rows ascending.
fn patternOf(comptime n: usize, comptime entries: []const [2]u32) Built(n, entries.len) {
    var result: Built(n, entries.len) = undefined;
    var at: u32 = 0;
    for (0..n) |column| {
        result.starts[column] = at;
        for (0..n) |row| for (entries) |entry| if (entry[0] == row and entry[1] == column) {
            result.rows[at] = .from(row);
            at += 1;
        };
    }
    result.starts[n] = at;
    return result;
}

test "a chain of stages driven from a rail tears at the source and makes one wave per stage" {
    // Oracle: by hand. Unknowns 0 (the rail node), 1 to 3 (three stages, each read by
    // the next), 4 (the rail source's branch). Rows: 0 the rail's KCL (reads 0, 1, 2, 3
    // and 4: every stage hangs on it), 1 to 3 each stage's KCL (reads itself, the one
    // before, and the rail), 4 the branch row (reads 0). Matched: unknown 0 to row 4,
    // unknown 4 to row 0. Waves: {0}, {1}, {2}, {3}, {4}.
    const gpa = testing.allocator;
    const entries = [_][2]u32{
        .{ 0, 0 }, .{ 0, 1 }, .{ 0, 2 }, .{ 0, 3 }, .{ 0, 4 },
        .{ 1, 0 }, .{ 1, 1 },
        .{ 2, 0 }, .{ 2, 1 }, .{ 2, 2 },
        .{ 3, 0 }, .{ 3, 2 }, .{ 3, 3 },
        .{ 4, 0 },
    };
    const built = comptime patternOf(5, &entries);
    const pattern: Pattern = .{ .column_starts = &built.starts, .row_of = &built.rows };
    const dc: [entries.len]bool = @splat(true);
    var waves: Waves = try .init(gpa, pattern, &dc);
    defer waves.deinit(gpa);
    try testing.expectEqual(@as(u32, 5), waves.waveCount());
    for (0..5, [_]u32{ 0, 1, 2, 3, 4 }, [_]u32{ 4, 1, 2, 3, 0 }) |wave, unknown, row| {
        const blocks = waves.blocksOf(@intCast(wave));
        try testing.expectEqual(blocks[0] + 1, blocks[1]);
        try testing.expectEqualSlices(u32, &.{unknown}, waves.unknownsOf(blocks[0]));
        try testing.expectEqualSlices(u32, &.{row}, waves.rowsOf(blocks[0]));
    }
    try testing.expectEqual(@as(u32, 1), waves.largest);
    // The rail's branch current is read by nothing; every other block is read.
    try testing.expectEqualSlices(bool, &.{ true, true, true, true, false }, waves.read);
}

test "a cycle is one block, parallel blocks share a wave, and a DC-free slot cuts an edge" {
    // Oracle: by hand. Unknowns 0 and 1 read each other (a cycle); 2 and 3 each read
    // 1 only (parallel); 3 also reads 2 through a slot that carries no DC entry, so that
    // edge is cut. Blocks {0, 1}, then {2} and {3} in one wave.
    const gpa = testing.allocator;
    const entries = [_][2]u32{
        .{ 0, 0 }, .{ 1, 0 },
        .{ 0, 1 }, .{ 1, 1 }, .{ 2, 1 }, .{ 3, 1 },
        .{ 2, 2 }, .{ 3, 2 },
        .{ 3, 3 },
    };
    const built = comptime patternOf(4, &entries);
    const pattern: Pattern = .{ .column_starts = &built.starts, .row_of = &built.rows };
    var dc: [entries.len]bool = @splat(true);
    dc[7] = false; // (3, 2)
    var waves: Waves = try .init(gpa, pattern, &dc);
    defer waves.deinit(gpa);
    try testing.expectEqual(@as(u32, 2), waves.waveCount());
    try testing.expectEqualSlices(u32, &.{ 0, 1 }, waves.unknownsOf(0));
    try testing.expectEqual([2]u32{ 1, 3 }, waves.blocksOf(1));
    try testing.expectEqual(@as(u32, 2), waves.largest);
    // With the slot kept, 3 reads 2 and moves to a wave of its own.
    dc[7] = true;
    var chained: Waves = try .init(gpa, pattern, &dc);
    defer chained.deinit(gpa);
    try testing.expectEqual(@as(u32, 3), chained.waveCount());
}

test "a node with no DC entry has no waves" {
    // Oracle: by hand. Unknown 1's column and row carry nothing at DC (a capacitor-only
    // node), so no zero-free diagonal exists.
    const gpa = testing.allocator;
    const entries = [_][2]u32{ .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 } };
    const built = comptime patternOf(2, &entries);
    const pattern: Pattern = .{ .column_starts = &built.starts, .row_of = &built.rows };
    const dc = [_]bool{ true, false, false, false };
    try testing.expectError(error.StructurallySingular, Waves.init(gpa, pattern, &dc));
}
