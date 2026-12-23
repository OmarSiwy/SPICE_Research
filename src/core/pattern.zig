//! The sparsity pattern and the slot map of pull-style assembly: one (row,
//! column) pair per staged contribution in, the CSC pattern, the staging
//! cell of every contribution and the cell segment of every slot out.
//! Devices write `stage[cell_of[k]]`; each matrix slot then sums its own
//! segment in a fixed order. That is deterministic, needs no float atomics,
//! and a ground contribution needs no branch: its cell lies past the last
//! segment and is never read.
//! Cites: build brief 4.2 and 4.3; the idea of ESpice `src/device/kernels.zig`
//! `ReduceKernel` (docs/PROVENANCE.md); the `spice-engine` skill, step 1.
//!
//! Contents:
//! - `pub const Pattern = struct`: the CSC structure of the system matrix.
//!     - `pub fn unknownCount(pattern: Pattern) u32`, `pub fn slotCount(pattern: Pattern) u32`
//! - `pub const SlotMap = struct`: the staging layout that feeds the pattern.
//!     - `pub fn cellCount(map: SlotMap) u32`, `pub fn summedCellCount(map: SlotMap) u32`
//! - `pub const Assembly = struct`: an owned `Pattern` and `SlotMap`.
//!     - `pub fn deinit(assembly: *Assembly, gpa: Allocator) void`
//! - `pub fn build(gpa: Allocator, unknown_count: u32, rows: []const UnknownId, columns: []const UnknownId) Allocator.Error!Assembly`
//! - `pub const Ends = struct`: the rows and columns of a list of contributions.
//! - `pub const Located = struct`: a pattern and the slot of every contribution.
//! - `pub fn locate(memory: Allocator, gpa: Allocator, unknown_count: u32, lists: [2]Ends) Allocator.Error!Located`
//! - `pub const Subset = struct`: a pattern made of some slots of another.
//! - `pub fn subset(memory: Allocator, gpa: Allocator, outer: Pattern, slots: []u32) Allocator.Error!Subset`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const handles = @import("handles.zig");
const UnknownId = handles.UnknownId;
const CellId = handles.CellId;

/// The structure of the system matrix in compressed sparse column form.
/// Column `c` owns slots `column_starts[c] .. column_starts[c + 1]`, and
/// `row_of` is strictly ascending inside a column. Views into an `Assembly`.
pub const Pattern = struct {
    /// One offset per column plus the slot count; `unknownCount() + 1` long.
    column_starts: []const u32,
    /// The row of each slot.
    row_of: []const UnknownId,

    /// Rows, and columns, of the matrix.
    pub fn unknownCount(pattern: Pattern) u32 {
        assert(pattern.column_starts.len >= 1);
        return @intCast(pattern.column_starts.len - 1);
    }

    /// Structural nonzeros.
    pub fn slotCount(pattern: Pattern) u32 {
        assert(pattern.column_starts[pattern.column_starts.len - 1] == pattern.row_of.len);
        return @intCast(pattern.row_of.len);
    }
};

/// Where contributions are staged and which cells each slot sums.
/// Slot `s` is the sum, in ascending cell order, of staging cells
/// `segment_starts[s] .. segment_starts[s + 1]`; inside a segment the cells
/// keep the order of their contributions. Views into an `Assembly`.
pub const SlotMap = struct {
    /// One offset per slot plus the summed cell count; `slotCount() + 1` long.
    segment_starts: []const u32,
    /// The staging cell of contribution `k`. A contribution with a ground
    /// row or column gets a cell at or past `summedCellCount()`.
    cell_of: []const CellId,

    /// Staging cells a device batch writes: one per contribution.
    pub fn cellCount(map: SlotMap) u32 {
        return @intCast(map.cell_of.len);
    }

    /// Staging cells some slot reads; the cells past it hold ground contributions.
    pub fn summedCellCount(map: SlotMap) u32 {
        const summed = map.segment_starts[map.segment_starts.len - 1];
        assert(summed <= map.cell_of.len);
        return summed;
    }
};

/// The pattern and slot map of one topology, with the memory behind them.
pub const Assembly = struct {
    pattern: Pattern,
    slot_map: SlotMap,

    /// Frees all four arrays with the `gpa` that `build` allocated them from.
    /// Invalidates `pattern` and `slot_map`.
    pub fn deinit(assembly: *Assembly, gpa: Allocator) void {
        gpa.free(assembly.pattern.column_starts);
        gpa.free(assembly.pattern.row_of);
        gpa.free(assembly.slot_map.segment_starts);
        gpa.free(assembly.slot_map.cell_of);
        assembly.* = undefined;
    }
};

/// A pattern made of some slots of another (`subset`), and the slot of the
/// outer pattern each of its slots lies at.
pub const Subset = struct {
    pattern: Pattern,
    outer_slots: []const u32,
};

/// Builds the pattern and slot map of a matrix of `unknown_count` unknowns.
/// Contribution `k` adds into entry (`rows[k]`, `columns[k]`); `none` in
/// either marks a ground contribution, which is staged but never summed.
/// O(contributions + unknowns) time; allocates the four result arrays and
/// four scratch arrays, all from `gpa`, and frees the scratch before it
/// returns. Caller owns the result and must `deinit` it with `gpa`.
/// Asserts that `rows` and `columns` have equal length, at most
/// `handles.index_max`, and that every handle is `none` or below `unknown_count`.
pub fn build(
    gpa: Allocator,
    unknown_count: u32,
    rows: []const UnknownId,
    columns: []const UnknownId,
) Allocator.Error!Assembly {
    assert(rows.len == columns.len);
    assert(rows.len <= handles.index_max);
    assert(unknown_count <= handles.index_max);
    const contribution_count: u32 = @intCast(rows.len);

    // Two stable counting sorts give the order (column, row, contribution);
    // ground contributions carry the key `unknown_count` and sort last.
    const order = try gpa.alloc(u32, contribution_count);
    defer gpa.free(order);
    const scratch = try gpa.alloc(u32, contribution_count);
    defer gpa.free(scratch);
    const counts = try gpa.alloc(u32, @as(usize, unknown_count) + 2);
    defer gpa.free(counts);
    // Each contribution's row and column as sort keys, read once.
    const keys = try gpa.alloc(u32, 2 * @as(usize, contribution_count));
    defer gpa.free(keys);
    const row_keys = keys[0..contribution_count];
    const column_keys = keys[contribution_count..];
    for (rows, columns, row_keys, column_keys) |row, column, *row_key, *column_key| {
        const ground = row == .none or column == .none;
        row_key.* = if (ground) unknown_count else row.index();
        column_key.* = if (ground) unknown_count else column.index();
        assert(row_key.* <= unknown_count);
        assert(column_key.* <= unknown_count);
    }

    for (scratch, 0..) |*k, i| k.* = @intCast(i);
    sortByKey(order, scratch, counts, row_keys);
    sortByKey(scratch, order, counts, column_keys);
    const sorted = scratch;

    var slot_count: u32 = 0;
    var summed_count: u32 = 0;
    for (sorted, 0..) |k, position| {
        if (column_keys[k] == unknown_count) break;
        summed_count += 1;
        slot_count += @intFromBool(position == 0 or !sameEntry(row_keys, column_keys, k, sorted[position - 1]));
    }

    const column_starts = try gpa.alloc(u32, @as(usize, unknown_count) + 1);
    errdefer gpa.free(column_starts);
    const row_of = try gpa.alloc(UnknownId, slot_count);
    errdefer gpa.free(row_of);
    const segment_starts = try gpa.alloc(u32, @as(usize, slot_count) + 1);
    errdefer gpa.free(segment_starts);
    const cell_of = try gpa.alloc(CellId, contribution_count);
    errdefer gpa.free(cell_of);

    @memset(column_starts, 0);
    var slot: u32 = 0;
    for (sorted, 0..) |k, position| {
        cell_of[k] = .from(position);
        if (position >= summed_count) continue;
        if (position == 0 or !sameEntry(row_keys, column_keys, k, sorted[position - 1])) {
            row_of[slot] = rows[k];
            segment_starts[slot] = @intCast(position);
            column_starts[columns[k].index() + 1] += 1;
            slot += 1;
        }
    }
    segment_starts[slot_count] = summed_count;
    for (column_starts[1..], column_starts[0..unknown_count]) |*end, start| end.* += start;

    assert(slot == slot_count);
    assert(column_starts[unknown_count] == slot_count);
    return .{
        .pattern = .{ .column_starts = column_starts, .row_of = row_of },
        .slot_map = .{ .segment_starts = segment_starts, .cell_of = cell_of },
    };
}

/// The rows and columns of a list of contributions, `none` for ground.
pub const Ends = struct {
    rows: []const UnknownId,
    columns: []const UnknownId,
};

/// A pattern and the slot of every contribution (`locate`).
pub const Located = struct {
    pattern: Pattern,
    /// One a contribution, `maxInt(u32)` for ground's.
    slots: []u32,
};

/// The pattern `build` gives the contributions of `lists` together, and
/// each one's slot in it, the first list's and then the second's: for a
/// caller that needs no staging order. Most contributions hit an entry
/// another has hit, so none of them is sorted: they are dealt to their
/// columns, a mark a row tells which of its column's rows it is, and only
/// the rows new to a column are sorted. A third of the time of `build` and
/// of reading the slots off its map (`research/campaign/last/columns.zig`).
/// O(contributions + unknowns) time, a column of `m` rows `m log m`.
/// The pattern lives in `memory`, the slots in `gpa` (the caller frees
/// them), scratch in `gpa`. Asserts what `build` asserts.
pub fn locate(memory: Allocator, gpa: Allocator, unknown_count: u32, lists: [2]Ends) Allocator.Error!Located {
    const none: u32 = std.math.maxInt(u32);
    const contribution_count = lists[0].rows.len + lists[1].rows.len;
    assert(contribution_count <= handles.index_max);
    assert(unknown_count <= handles.index_max);
    const slots = try gpa.alloc(u32, contribution_count);
    errdefer gpa.free(slots);

    // The contributions dealt to their columns: each one's row and place in the lists.
    const Entry = struct { place: u32, row: u32 };
    const ends = try gpa.alloc(u32, @as(usize, unknown_count) + 1);
    defer gpa.free(ends);
    @memset(ends, 0);
    for (lists) |list| {
        assert(list.rows.len == list.columns.len);
        for (list.rows, list.columns) |row, column| {
            if (row != .none and column != .none) ends[column.index() + 1] += 1;
        }
    }
    for (ends[1..], ends[0..unknown_count]) |*end, start| end.* += start;
    const dealt = try gpa.alloc(Entry, ends[unknown_count]);
    defer gpa.free(dealt);
    var place: u32 = 0;
    for (lists) |list| for (list.rows, list.columns) |row, column| {
        if (row == .none or column == .none) {
            slots[place] = none;
        } else {
            assert(row.index() < unknown_count);
            // Each column's start moves to its end, the next one's start.
            const at = &ends[column.index()];
            dealt[at.*] = .{ .place = place, .row = row.index() };
            at.* += 1;
        }
        place += 1;
    };

    // Per row, the last column that held it and which of that column's rows it was.
    const Mark = struct { column: u32, local: u32 };
    const marks = try gpa.alloc(Mark, unknown_count);
    defer gpa.free(marks);
    @memset(marks, .{ .column = none, .local = 0 });
    // A column's rows as they were met, each above its number there, so that one word sorts both.
    const met = try gpa.alloc(u64, unknown_count);
    defer gpa.free(met);
    const slot_of_met = try gpa.alloc(u32, unknown_count);
    defer gpa.free(slot_of_met);
    var row_of: std.ArrayList(UnknownId) = .empty;
    defer row_of.deinit(gpa);
    const column_starts = try memory.alloc(u32, @as(usize, unknown_count) + 1);
    errdefer memory.free(column_starts);
    var start: u32 = 0;
    for (ends[0..unknown_count], 0..) |end, column| {
        const first: u32 = @intCast(row_of.items.len);
        column_starts[column] = first;
        var count: u32 = 0;
        for (dealt[start..end]) |*entry| {
            const mark = &marks[entry.row];
            if (mark.column != column) {
                mark.* = .{ .column = @intCast(column), .local = count };
                met[count] = @as(u64, entry.row) << 32 | count;
                count += 1;
            }
            entry.row = mark.local;
        }
        std.sort.pdq(u64, met[0..count], {}, std.sort.asc(u64));
        try row_of.ensureUnusedCapacity(gpa, count);
        for (met[0..count], first..) |word, slot| {
            slot_of_met[@as(u32, @truncate(word))] = @intCast(slot);
            row_of.appendAssumeCapacity(.from(@as(u32, @intCast(word >> 32))));
        }
        for (dealt[start..end]) |entry| slots[entry.place] = slot_of_met[entry.row];
        start = end;
    }
    column_starts[unknown_count] = @intCast(row_of.items.len);
    return .{ .pattern = .{ .column_starts = column_starts, .row_of = try memory.dupe(UnknownId, row_of.items) }, .slots = slots };
}

/// The pattern of the slots of `outer` that `slots` names, in `outer`'s
/// order, so rows stay ascending within a column: what `build` gives the
/// contributions that hit them, without sorting them again. Each entry of
/// `slots` then names the slot of the subset it hit; `maxInt(u32)`, a
/// ground contribution's, names none and stays.
/// The result lives in `memory`, scratch in `gpa`.
/// Asserts that every named slot lies inside `outer`.
pub fn subset(memory: Allocator, gpa: Allocator, outer: Pattern, slots: []u32) Allocator.Error!Subset {
    const none: u32 = std.math.maxInt(u32);
    const inner_of = try gpa.alloc(u32, outer.slotCount());
    defer gpa.free(inner_of);
    @memset(inner_of, none);
    for (slots) |slot| {
        if (slot == none) continue;
        assert(slot < outer.slotCount());
        inner_of[slot] = 0;
    }
    var count: u32 = 0;
    for (inner_of) |inner| count += @intFromBool(inner == 0);
    const n = outer.unknownCount();
    const column_starts = try memory.alloc(u32, @as(usize, n) + 1);
    const row_of = try memory.alloc(UnknownId, count);
    const outer_slots = try memory.alloc(u32, count);
    var next: u32 = 0;
    column_starts[0] = 0;
    for (0..n) |column| {
        for (outer.column_starts[column]..outer.column_starts[column + 1]) |slot| {
            if (inner_of[slot] == none) continue;
            inner_of[slot] = next;
            row_of[next] = outer.row_of[slot];
            outer_slots[next] = @intCast(slot);
            next += 1;
        }
        column_starts[column + 1] = next;
    }
    assert(next == count);
    for (slots) |*slot| {
        if (slot.* != none) slot.* = inner_of[slot.*];
    }
    return .{ .pattern = .{ .column_starts = column_starts, .row_of = row_of }, .outer_slots = outer_slots };
}

// ---- private ----

/// Whether contributions `a` and `b` add into the same matrix entry.
fn sameEntry(row_keys: []const u32, column_keys: []const u32, a: u32, b: u32) bool {
    return row_keys[a] == row_keys[b] and column_keys[a] == column_keys[b];
}

/// Stable counting sort of the contribution indices `in` into `out` by
/// `keys`, whose largest value is `counts.len - 2`: a ground contribution's
/// key, so after the column pass every ground contribution is at the end.
fn sortByKey(out: []u32, in: []const u32, counts: []u32, keys: []const u32) void {
    assert(out.len == in.len);
    assert(keys.len == in.len);
    @memset(counts, 0);
    for (in) |k| counts[keys[k] + 1] += 1;
    for (counts[1..], counts[0 .. counts.len - 1]) |*end, start| end.* += start;
    for (in) |k| {
        out[counts[keys[k]]] = k;
        counts[keys[k]] += 1;
    }
    assert(counts[counts.len - 2] == in.len);
}

// ---- tests ----

const testing = std.testing;

test "build on two resistors and ground matches the hand-worked pattern" {
    // Oracle: worked by hand. R1 between unknowns 0 and 1, R2 from unknown 1 to ground.
    // Contributions in stamp order: R1 (0,0) (0,1) (1,0) (1,1); R2 (1,1) (1,g) (g,1) (g,g).
    const gpa = testing.allocator;
    const g: UnknownId = .none;
    const a: UnknownId = .from(0);
    const b: UnknownId = .from(1);
    var assembly = try build(gpa, 2, &.{ a, a, b, b, b, b, g, g }, &.{ a, b, a, b, b, g, b, g });
    defer assembly.deinit(gpa);

    try testing.expectEqualSlices(u32, &.{ 0, 2, 4 }, assembly.pattern.column_starts);
    try testing.expectEqualSlices(UnknownId, &.{ a, b, a, b }, assembly.pattern.row_of);
    try testing.expectEqualSlices(u32, &.{ 0, 1, 2, 3, 5 }, assembly.slot_map.segment_starts);
    // Column 0 holds contributions 0 and 2; column 1 holds 1, then 3 and 4 in stamp order.
    try testing.expectEqualSlices(CellId, &.{
        .from(0), .from(2), .from(1), .from(3), .from(4), .from(5), .from(6), .from(7),
    }, assembly.slot_map.cell_of);
    try testing.expectEqual(@as(u32, 2), assembly.pattern.unknownCount());
    try testing.expectEqual(@as(u32, 4), assembly.pattern.slotCount());
    try testing.expectEqual(@as(u32, 8), assembly.slot_map.cellCount());
    try testing.expectEqual(@as(u32, 5), assembly.slot_map.summedCellCount());
}

test "pull assembly through the slot map equals push assembly into a dense matrix, bitwise" {
    // Oracle: a dense matrix accumulated in contribution order (`dense[r][c] += v`), an
    // independent route that uses no pattern. Equal bits also prove the in-segment order.
    const gpa = testing.allocator;
    const n = 9;
    var prng: std.Random.DefaultPrng = .init(0x51a7);
    const random = prng.random();
    for ([_]u32{ 0, 1, 7, 64, 500 }) |contribution_count| {
        const rows = try gpa.alloc(UnknownId, contribution_count);
        defer gpa.free(rows);
        const columns = try gpa.alloc(UnknownId, contribution_count);
        defer gpa.free(columns);
        const values = try gpa.alloc(f64, contribution_count);
        defer gpa.free(values);
        var dense: [n][n]f64 = @splat(@splat(0));
        var touched: [n][n]bool = @splat(@splat(false));
        for (rows, columns, values) |*row, *column, *value| {
            row.* = if (random.uintLessThan(u32, 5) == 0) .none else .from(random.uintLessThan(u32, n));
            column.* = if (random.uintLessThan(u32, 5) == 0) .none else .from(random.uintLessThan(u32, n));
            value.* = (random.float(f64) - 0.5) * std.math.pow(f64, 10, @floatFromInt(random.intRangeAtMost(i32, -12, 12)));
            if (row.* == .none or column.* == .none) continue;
            dense[row.index()][column.index()] += value.*;
            touched[row.index()][column.index()] = true;
        }

        var assembly = try build(gpa, n, rows, columns);
        defer assembly.deinit(gpa);
        const stage = try gpa.alloc(f64, assembly.slot_map.cellCount());
        defer gpa.free(stage);
        for (values, assembly.slot_map.cell_of) |value, cell| stage[cell.index()] = value;

        var touched_count: u32 = 0;
        for (touched) |row| for (row) |flag| {
            touched_count += @intFromBool(flag);
        };
        try testing.expectEqual(touched_count, assembly.pattern.slotCount());
        for (0..n) |column| {
            const first = assembly.pattern.column_starts[column];
            const end = assembly.pattern.column_starts[column + 1];
            for (first..end) |slot| {
                const row = assembly.pattern.row_of[slot].index();
                if (slot > first) try testing.expect(row > assembly.pattern.row_of[slot - 1].index());
                var sum: f64 = 0;
                for (stage[assembly.slot_map.segment_starts[slot]..assembly.slot_map.segment_starts[slot + 1]]) |x| sum += x;
                try testing.expect(touched[row][column]);
                try testing.expectEqual(@as(u64, @bitCast(dense[row][column])), @as(u64, @bitCast(sum)));
            }
        }
    }
}

test "build leaks nothing when an allocation fails" {
    // Oracle: std.testing.checkAllAllocationFailures, which fails each allocation in turn.
    try testing.checkAllAllocationFailures(testing.allocator, buildAndDeinit, .{});
}

fn buildAndDeinit(gpa: Allocator) !void {
    const only: UnknownId = .from(0);
    var assembly = try build(gpa, 1, &.{ only, .none, only }, &.{ only, only, only });
    defer assembly.deinit(gpa);
}

fn locateAndFree(gpa: Allocator) !void {
    const located = try locate(gpa, gpa, 2, .{ .{ .rows = &.{ .from(1), .from(0) }, .columns = &.{ .from(1), .from(1) } }, .{ .rows = &.{.none}, .columns = &.{.from(0)} } });
    gpa.free(located.pattern.column_starts);
    gpa.free(located.pattern.row_of);
    gpa.free(located.slots);
}

test "locate gives the pattern of build and the slot whose segment holds each contribution" {
    // Oracle: `build` on the two lists end to end: the slot of contribution `k` is the one whose
    // segment holds `cell_of[k]`. Random lists with duplicates and ground, one column long
    // enough for the sort's other arm, empty columns, and an empty first or second list.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x10ca7e);
    const random = prng.random();
    for (0..40) |trial| {
        const n: u32 = 1 + random.uintLessThan(u32, 90);
        const count = random.uintLessThan(u32, 700);
        const rows = try gpa.alloc(UnknownId, count);
        defer gpa.free(rows);
        const columns = try gpa.alloc(UnknownId, count);
        defer gpa.free(columns);
        for (rows, columns) |*row, *column| {
            row.* = if (random.uintLessThan(u32, 6) == 0) .none else .from(random.uintLessThan(u32, n));
            column.* = switch (random.uintLessThan(u32, 6)) {
                0 => .none,
                1 => .from(n / 2),
                else => .from(random.uintLessThan(u32, n)),
            };
        }
        const cut = switch (trial % 4) {
            0 => 0,
            1 => count,
            else => random.uintAtMost(u32, count),
        };
        var assembly = try build(gpa, n, rows, columns);
        defer assembly.deinit(gpa);
        const located = try locate(gpa, gpa, n, .{ .{ .rows = rows[0..cut], .columns = columns[0..cut] }, .{ .rows = rows[cut..], .columns = columns[cut..] } });
        defer gpa.free(located.pattern.column_starts);
        defer gpa.free(located.pattern.row_of);
        defer gpa.free(located.slots);
        try testing.expectEqualSlices(u32, assembly.pattern.column_starts, located.pattern.column_starts);
        try testing.expectEqualSlices(UnknownId, assembly.pattern.row_of, located.pattern.row_of);
        const starts = assembly.slot_map.segment_starts;
        for (located.slots, assembly.slot_map.cell_of) |slot, cell| {
            if (slot == std.math.maxInt(u32)) {
                try testing.expect(cell.index() >= assembly.slot_map.summedCellCount());
            } else try testing.expect(starts[slot] <= cell.index() and cell.index() < starts[slot + 1]);
        }
    }
    try testing.checkAllAllocationFailures(gpa, locateAndFree, .{});
}

test "subset of the slots some contributions hit is the pattern build gives them" {
    // Oracle: `build` itself on the subset's contributions, an independent route that
    // sorts them afresh. Random entries of a 9-unknown matrix, a third of them to
    // ground; the subset is a random half of them, each looked up in the full pattern.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x5b5e7);
    const random = prng.random();
    for (0..20) |_| {
        var rows: [60]UnknownId = undefined;
        var columns: [60]UnknownId = undefined;
        for (&rows, &columns) |*row, *column| {
            row.* = if (random.uintLessThan(u8, 3) == 0) .none else .from(random.uintLessThan(u32, 9));
            column.* = .from(random.uintLessThan(u32, 9));
        }
        var full = try build(gpa, 9, &rows, &columns);
        defer full.deinit(gpa);
        const half = rows.len / 2;
        var expected = try build(gpa, 9, rows[0..half], columns[0..half]);
        defer expected.deinit(gpa);
        // The full pattern's slot of each of the first half's contributions.
        var slots: [half]u32 = undefined;
        for (&slots, full.slot_map.cell_of[0..half]) |*slot, position| {
            slot.* = std.math.maxInt(u32);
            for (0..full.pattern.slotCount()) |at| {
                if (position.index() >= full.slot_map.segment_starts[at] and position.index() < full.slot_map.segment_starts[at + 1]) slot.* = @intCast(at);
            }
        }
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const got = try subset(arena.allocator(), gpa, full.pattern, &slots);
        try testing.expectEqualSlices(u32, expected.pattern.column_starts, got.pattern.column_starts);
        try testing.expectEqualSlices(UnknownId, expected.pattern.row_of, got.pattern.row_of);
        for (got.outer_slots, got.pattern.row_of) |outer, row| try testing.expectEqual(full.pattern.row_of[outer], row);
        // Each contribution's subset slot is the one build gave it.
        for (slots, expected.slot_map.cell_of[0..half], rows[0..half]) |slot, position, row| {
            if (row == .none) {
                try testing.expectEqual(@as(u32, std.math.maxInt(u32)), slot);
                continue;
            }
            try testing.expect(position.index() >= expected.slot_map.segment_starts[slot]);
            try testing.expect(position.index() < expected.slot_map.segment_starts[slot + 1]);
        }
    }
}
