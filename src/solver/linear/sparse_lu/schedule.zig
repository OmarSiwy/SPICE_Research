//! The schedule of the two rounding-class solve forms (`solve_forms.zig`)
//! for one factor structure: its symbolic part, built once per topology and
//! shared by every lane. The pivot blocks are the fundamental supernodes,
//! amalgamated while some entry of L joins the next one, the merged block
//! is at most `block_width_cap` wide and its L triangle at least half full
//! (relaxed supernodes), with wider supernodes cut at the cap; each block's
//! level is one past the deepest block its rows gather from. The factors of
//! the partitioned inverses are greedy in step order: a step joins the open
//! factor unless the factor's inverse would gain an entry L or U lacks.
//! Cites: research F1 and X1 (pivot blocks inverted, levels counted by
//! supernode), G1 (the width cap on amalgamated blocks: at most 64 columns
//! leave 25 to 126 levels per triangle at 20 to 46% more entries on six
//! designs); Alvarado and Schreiber, SIAM J. Sci. Comput. 14(2), 1993 (L1:
//! the no-fill partition and its greedy rule); Ashcraft and Grimes 1989
//! (relaxed supernode amalgamation).
//!
//! Contents:
//! - `pub const block_width_cap: u32`: the widest pivot block.
//! - `pub const Counts = struct`: what a schedule's depth and storage are.
//! - `pub const Schedule = struct`: blocks, levels, rows outside each block, factors.
//!     - `pub fn init(gpa: Allocator, symbolic: *const Symbolic) Allocator.Error!Schedule`
//!     - `pub fn deinit(schedule: *Schedule, gpa: Allocator) void`
//! - `pub inline fn triangleRow(i: usize) usize`, `pub inline fn upperRow(i: usize, width: usize) usize`: where a row of a dense inverted triangle starts.
//! - `pub fn firstAtLeast(items: []const u32, value: usize) usize`: a lower bound in an ascending list.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Symbolic = @import("symbolic.zig").Symbolic;

/// The widest pivot block, in steps (G1: blocks of at most 64 columns
/// leave 25 to 126 levels per triangle at 20 to 46% more entries on six designs).
pub const block_width_cap: u32 = 64;

/// What a schedule's solves cost in depth and in stored entries.
pub const Counts = struct {
    /// Pivot blocks, and the widest one in steps.
    blocks: u32,
    widest_block: u32,
    /// Levels of the forward and of the backward sweep over blocks.
    forward_levels: u32,
    backward_levels: u32,
    /// Entries of both dense inverted triangles of every block, per lane.
    block_entries: u64,
    /// Factors of the partitioned inverses of L and of U.
    lower_factors: u32,
    upper_factors: u32,
};

/// The symbolic part of the inverted-block and inverse-product forms for
/// one factor structure: the pivot blocks and their levels, the rows of L
/// and U outside each row's block, and the partitions of both inverses.
/// Built once per structure and shared by every lane.
pub const Schedule = struct {
    n: u32,
    /// Block `b` holds steps `block_starts[b] .. block_starts[b + 1]`.
    block_starts: []const u32,
    block_of_step: []const u32,
    /// Block `b`'s inverted triangles start at these entries of the block
    /// planes: the strict lower triangle of L's inverse by rows, then U's
    /// inverse with its diagonal by rows.
    lower_block_starts: []const u32,
    upper_block_starts: []const u32,
    /// The blocks in forward level order; level `v` is `forward_blocks[forward_level_starts[v] ..]`.
    forward_level_starts: []const u32,
    forward_blocks: []const u32,
    backward_level_starts: []const u32,
    backward_blocks: []const u32,
    /// Row `r`'s entries of L in columns before its block, by column:
    /// their entries in the lower plane and their columns' steps.
    lower_row_starts: []const u32,
    lower_row_entries: []const u32,
    lower_row_steps: []const u32,
    /// Row `r`'s entries of U in columns after its block, by column.
    upper_row_starts: []const u32,
    upper_row_entries: []const u32,
    upper_row_steps: []const u32,
    /// Factor `p` of L's partitioned inverse holds steps
    /// `lower_factor_starts[p] .. lower_factor_starts[p + 1]`; likewise U's.
    lower_factor_starts: []const u32,
    upper_factor_starts: []const u32,
    counts: Counts,
    /// Every array above, one allocation.
    slab: []u32,

    /// The schedule of `symbolic`'s structure. Caller owns the result and
    /// must `deinit` it with `gpa`. Errors: `OutOfMemory`, nothing held.
    pub fn init(gpa: Allocator, symbolic: *const Symbolic) Allocator.Error!Schedule {
        const n = symbolic.n;
        assert(n >= 1);
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const lower_rows = try transpose(arena, n, symbolic.lower_starts, symbolic.lower_steps);
        const upper_rows = try transpose(arena, n, symbolic.upper_starts, symbolic.upper_steps);

        const block_starts = try cutBlocks(arena, symbolic);
        const block_count: u32 = @intCast(block_starts.len - 1);
        const block_of_step = try arena.alloc(u32, n);
        const lower_block_starts = try arena.alloc(u32, block_count + 1);
        const upper_block_starts = try arena.alloc(u32, block_count + 1);
        lower_block_starts[0] = 0;
        upper_block_starts[0] = 0;
        var widest: u32 = 0;
        for (0..block_count) |block| {
            const width = block_starts[block + 1] - block_starts[block];
            widest = @max(widest, width);
            @memset(block_of_step[block_starts[block]..block_starts[block + 1]], @intCast(block));
            lower_block_starts[block + 1] = lower_block_starts[block] + width * (width - 1) / 2;
            upper_block_starts[block + 1] = upper_block_starts[block] + width * (width + 1) / 2;
        }

        // The rows outside each row's block: L's before it, U's after it.
        const lower_outside = try outside(arena, lower_rows, block_starts, block_of_step, .before);
        const upper_outside = try outside(arena, upper_rows, block_starts, block_of_step, .after);
        const forward = try levels(arena, lower_outside, block_starts, block_of_step, .forward);
        const backward = try levels(arena, upper_outside, block_starts, block_of_step, .backward);
        const lower_factor_starts = try partitionLower(arena, symbolic, lower_rows);
        const upper_factor_starts = try partitionUpper(arena, symbolic, upper_rows);

        const parts = [_][]const u32{
            block_starts,                block_of_step,          lower_block_starts,      upper_block_starts,
            forward.starts,              forward.blocks,         backward.starts,         backward.blocks,
            lower_outside.starts,        lower_outside.entries,  lower_outside.steps,     upper_outside.starts,
            upper_outside.entries,       upper_outside.steps,    lower_factor_starts,     upper_factor_starts,
        };
        var total: usize = 0;
        for (parts) |part| total += part.len;
        const slab = try gpa.alloc(u32, total);
        var taken: [parts.len][]const u32 = undefined;
        var at: usize = 0;
        for (parts, &taken) |part, *copy| {
            @memcpy(slab[at..][0..part.len], part);
            copy.* = slab[at..][0..part.len];
            at += part.len;
        }
        return .{
            .n = n,
            .block_starts = taken[0],
            .block_of_step = taken[1],
            .lower_block_starts = taken[2],
            .upper_block_starts = taken[3],
            .forward_level_starts = taken[4],
            .forward_blocks = taken[5],
            .backward_level_starts = taken[6],
            .backward_blocks = taken[7],
            .lower_row_starts = taken[8],
            .lower_row_entries = taken[9],
            .lower_row_steps = taken[10],
            .upper_row_starts = taken[11],
            .upper_row_entries = taken[12],
            .upper_row_steps = taken[13],
            .lower_factor_starts = taken[14],
            .upper_factor_starts = taken[15],
            .counts = .{
                .blocks = block_count,
                .widest_block = widest,
                .forward_levels = @intCast(forward.starts.len - 1),
                .backward_levels = @intCast(backward.starts.len - 1),
                .block_entries = @as(u64, lower_block_starts[block_count]) + upper_block_starts[block_count],
                .lower_factors = @intCast(lower_factor_starts.len - 1),
                .upper_factors = @intCast(upper_factor_starts.len - 1),
            },
            .slab = slab,
        };
    }

    /// Frees the schedule's arrays with the `gpa` that allocated them.
    pub fn deinit(schedule: *Schedule, gpa: Allocator) void {
        gpa.free(schedule.slab);
        schedule.* = undefined;
    }
};

/// A block amalgamates the next supernode while the merged block's L
/// triangle holds at least this share of entries (G1's relaxed supernodes).
const relaxed_numerator = 1;
const relaxed_denominator = 2;

/// Lists by row of a triangle's entries, each row's by ascending column.
const Rows = struct { starts: []u32, entries: []u32, steps: []u32 };

/// Which side of its block a row's kept entries lie on.
const Side = enum { before, after };
/// Which sweep a level count is for.
const Sweep = enum { forward, backward };

/// The level of every block and the blocks bucketed by level.
const Levels = struct { starts: []u32, blocks: []u32 };

/// Where row `i` of a strict lower triangle stored by rows starts.
pub inline fn triangleRow(i: usize) usize {
    return i * (i -% 1) / 2;
}

/// Where row `i` of an upper triangle with its diagonal, `width` wide and stored by rows, starts.
pub inline fn upperRow(i: usize, width: usize) usize {
    return i * width - i * (i -% 1) / 2;
}

/// The first position of an ascending list whose value is at least `value`.
pub fn firstAtLeast(items: []const u32, value: usize) usize {
    var low: usize = 0;
    var high: usize = items.len;
    while (low < high) {
        const middle = low + (high - low) / 2;
        if (items[middle] < value) low = middle + 1 else high = middle;
    }
    return low;
}

comptime {
    assert(block_width_cap >= 1);
    assert(relaxed_numerator <= relaxed_denominator);
}

// ---- private ----






/// Whether ascending `small` is a subset of ascending `large`.
fn subset(small: []const u32, large: []const u32) bool {
    if (small.len > large.len) return false;
    var at: usize = 0;
    for (small) |value| {
        while (at < large.len and large[at] < value) at += 1;
        if (at == large.len or large[at] != value) return false;
        at += 1;
    }
    return true;
}

/// Whether ascending `items` holds `value`.
fn holds(items: []const u32, value: u32) bool {
    const at = firstAtLeast(items, value);
    return at < items.len and items[at] == value;
}

/// The row lists of a triangle stored by columns.
fn transpose(arena: Allocator, n: u32, starts: []const u32, steps: []const u32) Allocator.Error!Rows {
    const row_starts = try arena.alloc(u32, n + 1);
    @memset(row_starts, 0);
    for (steps) |row| row_starts[row + 1] += 1;
    for (1..n + 1) |row| row_starts[row] += row_starts[row - 1];
    const cursor = try arena.dupe(u32, row_starts[0..n]);
    const entries = try arena.alloc(u32, steps.len);
    const columns = try arena.alloc(u32, steps.len);
    for (0..n) |column| for (starts[column]..starts[column + 1]) |entry| {
        const row = steps[entry];
        entries[cursor[row]] = @intCast(entry);
        columns[cursor[row]] = @intCast(column);
        cursor[row] += 1;
    };
    return .{ .starts = row_starts, .entries = entries, .steps = columns };
}

/// The pivot blocks: fundamental supernodes wider than the cap cut at
/// it; a block takes the next supernode while some entry of L joins them,
/// the merged block is at most the cap wide, and its L triangle holds at
/// least the relaxed share of entries.
fn cutBlocks(arena: Allocator, symbolic: *const Symbolic) Allocator.Error![]u32 {
    var starts: std.ArrayList(u32) = .empty;
    const supernodes = symbolic.supernode_starts;
    var begin: u32 = 0;
    var end: u32 = 0;
    var inside: u64 = 0;
    for (0..supernodes.len - 1) |supernode| {
        const next_begin = supernodes[supernode];
        const next_end = supernodes[supernode + 1];
        assert(next_begin == end);
        const width: u64 = next_end - next_begin;
        const merged: u64 = next_end - begin;
        if (end > begin and merged <= block_width_cap) {
            var joining: u64 = 0;
            for (begin..end) |step| {
                const column = symbolic.lower_steps[symbolic.lower_starts[step]..symbolic.lower_starts[step + 1]];
                joining += firstAtLeast(column, next_end) - firstAtLeast(column, next_begin);
            }
            const held = inside + joining + width * (width - 1) / 2;
            if (joining > 0 and held * relaxed_denominator >= merged * (merged - 1) / 2 * relaxed_numerator) {
                end = next_end;
                inside = held;
                continue;
            }
        }
        // Close the open block, then open the next supernode's, cut at the cap.
        if (end > begin) try starts.append(arena, begin);
        begin = next_begin;
        while (next_end - begin > block_width_cap) : (begin += block_width_cap) try starts.append(arena, begin);
        end = next_end;
        const open: u64 = end - begin;
        inside = open * (open - 1) / 2;
    }
    try starts.append(arena, begin);
    try starts.append(arena, symbolic.n);
    return starts.items;
}

/// Each row's entries in columns before its block (`.before`, of L) or
/// after it (`.after`, of U), by ascending column.
fn outside(arena: Allocator, rows: Rows, block_starts: []const u32, block_of_step: []const u32, comptime side: Side) Allocator.Error!Rows {
    const n = block_of_step.len;
    const starts = try arena.alloc(u32, n + 1);
    starts[0] = 0;
    var count: usize = 0;
    for (0..n) |row| {
        const all = rows.steps[rows.starts[row]..rows.starts[row + 1]];
        const block = block_of_step[row];
        count += switch (side) {
            .before => firstAtLeast(all, block_starts[block]),
            .after => all.len - firstAtLeast(all, block_starts[block + 1]),
        };
        starts[row + 1] = @intCast(count);
    }
    const entries = try arena.alloc(u32, count);
    const steps = try arena.alloc(u32, count);
    for (0..n) |row| {
        const first = rows.starts[row];
        const all = rows.steps[first..rows.starts[row + 1]];
        const block = block_of_step[row];
        const kept_begin = switch (side) {
            .before => 0,
            .after => firstAtLeast(all, block_starts[block + 1]),
        };
        const kept = starts[row + 1] - starts[row];
        @memcpy(entries[starts[row]..starts[row + 1]], rows.entries[first + kept_begin ..][0..kept]);
        @memcpy(steps[starts[row]..starts[row + 1]], rows.steps[first + kept_begin ..][0..kept]);
    }
    return .{ .starts = starts, .entries = entries, .steps = steps };
}

/// The blocks by level: a block's level is one past the deepest block its
/// rows gather from, earlier blocks for the forward sweep and later ones
/// for the backward sweep.
fn levels(arena: Allocator, gathered: Rows, block_starts: []const u32, block_of_step: []const u32, comptime sweep: Sweep) Allocator.Error!Levels {
    const block_count = block_starts.len - 1;
    const level_of_block = try arena.alloc(u32, block_count);
    var deepest: u32 = 0;
    for (0..block_count) |index| {
        const block = switch (sweep) {
            .forward => index,
            .backward => block_count - 1 - index,
        };
        var level: u32 = 0;
        for (block_starts[block]..block_starts[block + 1]) |row| for (gathered.steps[gathered.starts[row]..gathered.starts[row + 1]]) |step| {
            level = @max(level, level_of_block[block_of_step[step]] + 1);
        };
        level_of_block[block] = level;
        deepest = @max(deepest, level);
    }
    const starts = try arena.alloc(u32, deepest + 2);
    @memset(starts, 0);
    for (level_of_block) |level| starts[level + 1] += 1;
    for (1..starts.len) |level| starts[level] += starts[level - 1];
    const cursor = try arena.dupe(u32, starts[0 .. deepest + 1]);
    const blocks = try arena.alloc(u32, block_count);
    for (level_of_block, 0..) |level, block| {
        blocks[cursor[level]] = @intCast(block);
        cursor[level] += 1;
    }
    return .{ .starts = starts, .blocks = blocks };
}

/// L's partitioned inverse, greedily: step `j` joins the open factor
/// unless some column `k` of it with an entry in row `j` lacks part of
/// column `j` (the inverse would gain an entry). The column nearest `j`
/// is tested; any other that holds the nearest is covered by it, since the
/// factor is already closed (Alvarado and Schreiber's no-fill rule).
fn partitionLower(arena: Allocator, symbolic: *const Symbolic, rows: Rows) Allocator.Error![]u32 {
    var starts: std.ArrayList(u32) = .empty;
    try starts.append(arena, 0);
    var open: u32 = 0;
    for (1..symbolic.n) |j| {
        const column = columnOf(symbolic.lower_starts, symbolic.lower_steps, j);
        const row = rows.steps[rows.starts[j]..rows.starts[j + 1]];
        const inside = row[firstAtLeast(row, open)..];
        var closed = true;
        if (inside.len > 0) {
            const nearest = inside[inside.len - 1];
            const nearest_column = columnOf(symbolic.lower_starts, symbolic.lower_steps, nearest);
            closed = subset(column, nearest_column[firstAtLeast(nearest_column, j + 1)..]);
            for (inside[0 .. inside.len - 1]) |k| {
                if (!closed) break;
                const k_column = columnOf(symbolic.lower_starts, symbolic.lower_steps, k);
                if (!holds(k_column, nearest)) closed = subset(column, k_column[firstAtLeast(k_column, j + 1)..]);
            }
        }
        if (!closed) {
            open = @intCast(j);
            try starts.append(arena, open);
        }
    }
    try starts.append(arena, symbolic.n);
    return starts.items;
}

/// U's partitioned inverse, greedily from the last step down: step `i`
/// joins the open factor unless some column `k` of it with an entry in row
/// `i` lacks part of column `i`; the nearest column covers the others that
/// hold it, as in `partitionLower`.
fn partitionUpper(arena: Allocator, symbolic: *const Symbolic, rows: Rows) Allocator.Error![]u32 {
    var bounds: std.ArrayList(u32) = .empty;
    const n = symbolic.n;
    try bounds.append(arena, n);
    var open_end: u32 = n;
    var i: u32 = n - 1;
    while (i > 0) {
        i -= 1;
        const column = columnOf(symbolic.upper_starts, symbolic.upper_steps, i);
        const row = rows.steps[rows.starts[i]..rows.starts[i + 1]];
        const inside = row[0..firstAtLeast(row, open_end)];
        var closed = true;
        if (inside.len > 0) {
            const nearest = inside[0];
            const nearest_column = columnOf(symbolic.upper_starts, symbolic.upper_steps, nearest);
            closed = subset(column, nearest_column[0..firstAtLeast(nearest_column, i)]);
            for (inside[1..]) |k| {
                if (!closed) break;
                const k_column = columnOf(symbolic.upper_starts, symbolic.upper_steps, k);
                if (!holds(k_column, nearest)) closed = subset(column, k_column[0..firstAtLeast(k_column, i)]);
            }
        }
        if (!closed) {
            open_end = i + 1;
            try bounds.append(arena, open_end);
        }
    }
    try bounds.append(arena, 0);
    std.mem.reverse(u32, bounds.items);
    return bounds.items;
}

fn columnOf(starts: []const u32, steps: []const u32, step: usize) []const u32 {
    return steps[starts[step]..starts[step + 1]];
}
