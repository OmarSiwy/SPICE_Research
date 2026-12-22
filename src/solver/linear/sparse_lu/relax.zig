//! Relaxed supernodes: a frozen structure in, the same order and pivot
//! sequence with wider supernodes out. Consecutive fundamental supernodes,
//! each the parent of the one before it, are merged while the pairs the
//! merged shape costs stay within `growth` of the fundamental columns'
//! (each column's L entries times the steps that name it); then the
//! columns of each merged supernode are padded to one shape (the dense
//! triangle of its steps over the union of their rows below), and the
//! order is walked again, so a later column that reaches a padded one
//! takes the fill the padding spreads. A padded entry is computed, not
//! assumed: it is a sum of products of which every one has a zero factor,
//! so it is zero, and every other entry receives the products it received
//! before plus some that are zero. A replay on the relaxed structure is
//! therefore the replay on the fundamental one up to the sign of a zero
//! (decision K25, the class of A1): the same pivots, the same failures,
//! the same estimates. Wider supernodes are what the supernode-panel
//! update (`tile.zig`) needs: longer source runs and wider tiles.
//! Cites: Ashcraft and Grimes, "The influence of relaxed supernode
//! partitions on the multifrontal method", ACM TOMS 15(4), 1989; CHOLMOD
//! `cholmod_super.c` (child into parent, a bound on what a merge costs);
//! SuperLU `relax_snode` (relaxed supernodes for LU); Demmel et al. 1999.
//!
//! Contents:
//! - `pub const growth_max`: the pair growth a merge may cost.
//! - `pub fn relax(gpa: Allocator, fundamental: *const Symbolic, growth: f64) Allocator.Error!?Symbolic`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const symbolic_step = @import("symbolic.zig");
const Symbolic = symbolic_step.Symbolic;
const Walk = symbolic_step.Walk;

/// The pair growth a merge may cost: measured on the bench's structures
/// (docs/BENCH.md section 23).
pub const growth_max = 0.25;

/// The structure of `fundamental`'s order and pivot sequence with its
/// supernodes amalgamated while a merged supernode's estimated pairs stay
/// within `1 + growth` times its fundamental columns' (`partition`), or
/// null when no two of them merge. Allocates
/// the result from `gpa`, which the caller owns and must `deinit` with it,
/// and frees its scratch before it returns. Errors: `OutOfMemory`.
/// Asserts that the result keeps the order and the pivot sequence.
pub fn relax(gpa: Allocator, fundamental: *const Symbolic, growth: f64) Allocator.Error!?Symbolic {
    assert(growth >= 0);
    const n = fundamental.n;
    const group_starts = try partition(gpa, fundamental, growth);
    defer gpa.free(group_starts);
    if (group_starts.len - 1 == fundamental.counts.supernodes) return null;

    const row_of_step = try gpa.alloc(u32, n);
    defer gpa.free(row_of_step);
    for (fundamental.step_of_row, 0..) |step, row| row_of_step[step] = @intCast(row);
    const rows = try gpa.alloc(u32, fundamental.step_of_slot.len);
    defer gpa.free(rows);
    for (rows, fundamental.step_of_slot) |*row, step| row.* = row_of_step[step];
    const column_of_step = try gpa.dupe(u32, fundamental.column_of_step);
    errdefer gpa.free(column_of_step);
    const step_of_row = try gpa.dupe(u32, fundamental.step_of_row);
    errdefer gpa.free(step_of_row);
    const below = try gpa.alloc(u32, n);
    defer gpa.free(below);
    const seen = try gpa.alloc(u32, n);
    defer gpa.free(seen);
    @memset(seen, 0);

    // Padding changes L after a step's walk, so nothing is cut.
    var walk: Walk = try .init(gpa, n, Walk.never);
    defer walk.deinit(gpa);
    for (group_starts[0 .. group_starts.len - 1], group_starts[1..], 1..) |first, end, group| {
        const last = end - 1;
        for (first..end) |step_index| {
            const step: u32 = @intCast(step_index);
            walk.begin(step);
            const column = column_of_step[step];
            const reached = walk.reach(rows[fundamental.column_starts[column]..fundamental.column_starts[column + 1]], step_of_row, step);
            try walk.reserve(gpa, reached.len + (last - step));
            for (reached) |row| if (step_of_row[row] < step) walk.upper_steps.appendAssumeCapacity(step_of_row[row]);
            for (reached) |row| if (step_of_row[row] > step) walk.lower_rows.appendAssumeCapacity(row);
            // The triangle of the group below this step, padded: a later
            // step of the group that reaches this one reaches them all.
            for (step + 1..end) |inside| {
                if (walk.mark[row_of_step[inside]] != step + 1) walk.lower_rows.appendAssumeCapacity(row_of_step[inside]);
            }
        }
        // The rows below the group, the union of its columns', then every
        // column padded to the triangle below it and that union.
        var count: usize = 0;
        for (walk.lower_rows.items[walk.lower_starts[first]..]) |row| {
            if (step_of_row[row] <= last or seen[row] == group) continue;
            seen[row] = @intCast(group);
            below[count] = row;
            count += 1;
        }
        const width: usize = end - first;
        walk.lower_rows.shrinkRetainingCapacity(walk.lower_starts[first]);
        try walk.lower_rows.ensureUnusedCapacity(gpa, width * (width - 1) / 2 + width * count);
        for (first..end) |step| {
            walk.lower_starts[step] = @intCast(walk.lower_rows.items.len);
            for (step + 1..end) |inside| walk.lower_rows.appendAssumeCapacity(row_of_step[inside]);
            walk.lower_rows.appendSliceAssumeCapacity(below[0..count]);
        }
    }
    const relaxed = try walk.finish(gpa, fundamental.column_starts, rows, column_of_step, step_of_row, null);
    assert(relaxed.counts.nonzeros >= fundamental.counts.nonzeros);
    assert(relaxed.counts.supernodes <= group_starts.len - 1);
    return relaxed;
}

// ---- private ----

/// Where each merged supernode starts, then `n`: consecutive fundamental
/// supernodes merged greedily in step order while the next holds the
/// parent of the group's last step (the first row below the group), every
/// row below the group is in the next or below it (so the merge pads the
/// group's columns and not the next's: child into parent, as CHOLMOD and
/// SuperLU merge), and the merged shape costs at most `1 + growth` times
/// the pairs of the
/// fundamental columns. A column's pairs are its L entries times the U
/// entries naming it; in the merged shape a step is named by every target
/// that names an earlier step of the group (a target reaches the rest of
/// a supernode from its first step), estimated as the most any of them
/// was. Fill the padding spreads to later columns is not counted. Caller
/// owns the result.
fn partition(gpa: Allocator, fundamental: *const Symbolic, growth: f64) Allocator.Error![]u32 {
    const n = fundamental.n;
    const uses = try gpa.alloc(u32, n);
    defer gpa.free(uses);
    @memset(uses, 0);
    for (fundamental.upper_steps) |step| uses[step] += 1;
    var starts: std.ArrayList(u32) = .empty;
    errdefer starts.deinit(gpa);
    // The rows below the open group, ascending steps, and a scratch for the merge.
    var group_below: std.ArrayList(u32) = .empty;
    defer group_below.deinit(gpa);
    var merged: std.ArrayList(u32) = .empty;
    defer merged.deinit(gpa);
    var group_first: u32 = 0;
    var group_pairs: f64 = 0;
    for (0..fundamental.counts.supernodes) |supernode| {
        const first = fundamental.supernode_starts[supernode];
        const last = fundamental.supernode_starts[supernode + 1] - 1;
        const rows = lowerOf(fundamental, last);
        var pairs: f64 = 0;
        for (first..last + 1) |step| pairs += @floatFromInt(@as(u64, uses[step]) * lowerOf(fundamental, @intCast(step)).len);
        const joins = supernode > 0 and group_below.items.len > 0 and group_below.items[0] <= last and joined: {
            // The rows below the merged group: the group's below `last`, and this supernode's.
            merged.clearRetainingCapacity();
            try merged.ensureTotalCapacity(gpa, group_below.items.len + rows.len);
            var at: usize = 0;
            for (rows) |row| {
                while (at < group_below.items.len and group_below.items[at] < row) : (at += 1) {
                    if (group_below.items[at] > last) merged.appendAssumeCapacity(group_below.items[at]);
                }
                if (at < group_below.items.len and group_below.items[at] == row) at += 1;
                merged.appendAssumeCapacity(row);
            }
            for (group_below.items[at..]) |row| if (row > last) merged.appendAssumeCapacity(row);
            // A row below the group that is not below this supernode would
            // pad this supernode's columns too, and every target of theirs.
            if (merged.items.len != rows.len) break :joined false;
            var shaped: f64 = 0;
            var named: u32 = 0;
            for (group_first..last + 1) |step| {
                named = @max(named, uses[step]);
                shaped += @floatFromInt(@as(u64, named) * (last - step + merged.items.len));
            }
            break :joined shaped <= (1 + growth) * (group_pairs + pairs);
        };
        if (joins) {
            std.mem.swap(std.ArrayList(u32), &group_below, &merged);
            group_pairs += pairs;
        } else {
            try starts.append(gpa, first);
            group_first = first;
            group_pairs = pairs;
            group_below.clearRetainingCapacity();
            try group_below.appendSlice(gpa, rows);
        }
    }
    try starts.append(gpa, n);
    assert(starts.items[0] == 0);
    return starts.toOwnedSlice(gpa);
}

/// The steps of L's column at `step`, ascending.
fn lowerOf(symbolic: *const Symbolic, step: u32) []const u32 {
    return symbolic.lower_steps[symbolic.lower_starts[step]..symbolic.lower_starts[step + 1]];
}

// ---- tests ----

const testing = std.testing;
const core = @import("core");
const Lanes = core.lanes.Lanes;
const replay = @import("replay.zig");

/// The position of L's entry (`row`, `step`) in `symbolic`'s lower plane, or null.
fn lowerEntry(symbolic: *const Symbolic, row: u32, step: u32) ?usize {
    const steps = lowerOf(symbolic, step);
    const at = std.sort.binarySearch(u32, steps, row, struct {
        fn order(key: u32, item: u32) std.math.Order {
            return std.math.order(key, item);
        }
    }.order) orelse return null;
    return symbolic.lower_starts[step] + at;
}

/// The position of U's entry (`step`, `column`) in `symbolic`'s upper plane, or null.
fn upperEntry(symbolic: *const Symbolic, step: u32, column: u32) ?usize {
    const steps = symbolic.upper_steps[symbolic.upper_starts[column]..symbolic.upper_starts[column + 1]];
    const at = std.sort.binarySearch(u32, steps, step, struct {
        fn order(key: u32, item: u32) std.math.Order {
            return std.math.order(key, item);
        }
    }.order) orelse return null;
    return symbolic.upper_starts[column] + at;
}

test "a replay on the relaxed structure is the fundamental one's up to the sign of a zero, its padding zero" {
    // Oracle: the column walk (`replay.refactorLanes`) on the fundamental structure. The
    // relaxed structure must keep the order and the pivot sequence and hold every
    // fundamental entry; its replay must give each of them the same value (== , so a
    // zero may change sign), every padded entry zero, the same pivots, the same failure
    // and bitwise the same estimates. Grids under minimum degree and nested dissection
    // have supernodes to merge; values are dominant or not, so some factors fail.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x7e1a);
    const random = prng.random();
    var merged: u32 = 0;
    for (0..24) |draw| {
        const side: u32 = 6 + @as(u32, @intCast(draw % 10));
        const n = side * side;
        var rows: std.ArrayList(core.UnknownId) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(core.UnknownId) = .empty;
        defer columns.deinit(gpa);
        for (0..n) |column| for (0..n) |row| {
            const distance = if (row > column) row - column else column - row;
            const neighbour = distance == side or (distance == 1 and row / side == column / side);
            if (distance == 0 or neighbour or random.float(f64) < 0.002) {
                try rows.append(gpa, .from(row));
                try columns.append(gpa, .from(column));
            }
        };
        var assembly = try core.pattern.build(gpa, n, rows.items, columns.items);
        defer assembly.deinit(gpa);
        var fundamental: Symbolic = try .init(gpa, assembly.pattern, if (draw % 2 == 0) .nested_dissection else .minimum_degree);
        defer fundamental.deinit(gpa);
        var relaxed = (try relax(gpa, &fundamental, if (draw % 4 < 2) 4 else growth_max)) orelse continue;
        defer relaxed.deinit(gpa);
        merged += 1;
        try testing.expectEqualSlices(u32, fundamental.column_of_step, relaxed.column_of_step);
        try testing.expectEqualSlices(u32, fundamental.step_of_row, relaxed.step_of_row);
        try testing.expect(relaxed.counts.supernodes < fundamental.counts.supernodes);

        const values = try gpa.alloc(f64, fundamental.step_of_slot.len);
        defer gpa.free(values);
        const dominant = draw % 3 != 0;
        for (values, fundamental.step_of_slot, 0..) |*value, step, slot| {
            const own = dominant and fundamental.column_of_step[step] == columnOf(&fundamental, slot);
            value.* = if (own) 8 else 2 * random.float(f64) - 1;
        }
        const Planes = struct { lower: []f64, upper: []f64, diagonal: []f64, work: []f64 };
        var planes: [2]Planes = undefined;
        var estimates: [2][2]f64 = undefined;
        var failed: [2]bool = undefined;
        for (&planes, &estimates, &failed, [2]*const Symbolic{ &fundamental, &relaxed }) |*made, *estimate, *flag, structure| {
            made.* = .{
                .lower = try gpa.alloc(f64, structure.lower_steps.len),
                .upper = try gpa.alloc(f64, structure.upper_steps.len),
                .diagonal = try gpa.alloc(f64, n),
                .work = try gpa.alloc(f64, n),
            };
            flag.* = replay.refactorLanes(Lanes(f64, 1), structure, values, made.*, estimate[0..1], estimate[1..2], n, 1, 0, 1e-3, 1e-13);
        }
        defer for (planes) |made| inline for (.{ made.lower, made.upper, made.diagonal, made.work }) |plane| gpa.free(plane);
        try testing.expectEqual(failed[0], failed[1]);
        if (failed[0]) continue;
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(&estimates[0]), std.mem.sliceAsBytes(&estimates[1]));
        for (planes[0].diagonal, planes[1].diagonal) |a, b| try testing.expect(a == b);
        var fundamental_lower: usize = 0;
        var fundamental_upper: usize = 0;
        for (0..n) |step_index| {
            const step: u32 = @intCast(step_index);
            for (lowerOf(&relaxed, step), relaxed.lower_starts[step]..) |row, at| {
                const value = planes[1].lower[at];
                if (lowerEntry(&fundamental, row, step)) |original| {
                    try testing.expect(planes[0].lower[original] == value);
                    fundamental_lower += 1;
                } else try testing.expect(value == 0);
            }
            for (relaxed.upper_steps[relaxed.upper_starts[step]..relaxed.upper_starts[step + 1]], relaxed.upper_starts[step]..) |earlier, at| {
                const value = planes[1].upper[at];
                if (upperEntry(&fundamental, earlier, step)) |original| {
                    try testing.expect(planes[0].upper[original] == value);
                    fundamental_upper += 1;
                } else try testing.expect(value == 0);
            }
        }
        try testing.expectEqual(fundamental.lower_steps.len, fundamental_lower);
        try testing.expectEqual(fundamental.upper_steps.len, fundamental_upper);
    }
    try testing.expect(merged >= 12);
}

/// The column of the pattern slot `slot` lies in.
fn columnOf(symbolic: *const Symbolic, slot: usize) u32 {
    return @intCast(std.sort.upperBound(u32, symbolic.column_starts, slot, struct {
        fn order(key: usize, item: u32) std.math.Order {
            return std.math.order(key, item);
        }
    }.order) - 1);
}
