//! D-A3s: the pattern of a matrix by one counting pass over columns and a small sort inside each, against the core's two
//! counting passes (`core.pattern.build`). The same bytes out, checked. ms, the least of 9, by size.
//!
//!   columns     contributions as a device batch gives them: 4 x 4 of G and of C a transistor, supplies in the matrix
//!
//! `chain`: inverters in a row, numbered along it. `random`: gates driven from anywhere, as after a flat netlist's names.
//! A column with over 32 contributions, a supply's, is sorted by counting its rows, which costs a pass over the unknowns.
const std = @import("std");
const core = @import("core");
const Allocator = std.mem.Allocator;
const U = core.UnknownId;

/// `core.pattern.build` with the second pass replaced. Ground sorts last, as there.
fn build(gpa: Allocator, n: u32, rows: []const U, columns: []const U) !core.pattern.Assembly {
    const count: u32 = @intCast(rows.len);
    const starts = try gpa.alloc(u32, @as(usize, n) + 2);
    defer gpa.free(starts);
    const Entry = packed struct(u64) { place: u32, row: u32 };
    const sorted = try gpa.alloc(Entry, count);
    defer gpa.free(sorted);
    @memset(starts, 0);
    for (rows, columns) |row, column| starts[if (row == .none or column == .none) n else column.index()] += 1;
    var top: u32 = 0;
    for (starts) |*start| {
        const here = start.*;
        start.* = top;
        top += here;
    }
    for (rows, columns, 0..) |row, column, k| {
        const ground = row == .none or column == .none;
        const at = &starts[if (ground) n else column.index()];
        sorted[at.*] = .{ .place = @intCast(k), .row = if (ground) n else row.index() };
        at.* += 1;
    }
    // `starts[c]` is now the end of column c.
    const summed = starts[n - 1];
    var row_counts: ?[]u32 = null;
    defer if (row_counts) |made| gpa.free(made);
    var spare: []Entry = &.{};
    defer gpa.free(spare);
    var from: u32 = 0;
    for (starts[0..n]) |end| {
        const column = sorted[from..end];
        from = end;
        if (column.len > 32) {
            if (row_counts == null) row_counts = try gpa.alloc(u32, @as(usize, n) + 1);
            if (spare.len < column.len) {
                gpa.free(spare);
                spare = &.{};
                spare = try gpa.alloc(Entry, column.len);
            }
            const at = row_counts.?;
            @memset(at, 0);
            for (column) |entry| at[entry.row + 1] += 1;
            for (at[1..], at[0..n]) |*later, before| later.* += before;
            for (column) |entry| {
                spare[at[entry.row]] = entry;
                at[entry.row] += 1;
            }
            @memcpy(column, spare[0..column.len]);
            continue;
        }
        if (column.len < 2) continue;
        // Row above place in one word, so a tie keeps the contributions' order.
        for (1..column.len) |k| {
            const moving: u64 = @bitCast(column[k]);
            var at = k;
            while (at > 0 and @as(u64, @bitCast(column[at - 1])) > moving) : (at -= 1) column[at] = column[at - 1];
            column[at] = @bitCast(moving);
        }
    }
    var slots: u32 = 0;
    from = 0;
    for (starts[0..n]) |end| {
        var last: u32 = std.math.maxInt(u32);
        for (sorted[from..end]) |entry| {
            slots += @intFromBool(entry.row != last);
            last = entry.row;
        }
        from = end;
    }
    const column_starts = try gpa.alloc(u32, @as(usize, n) + 1);
    const row_of = try gpa.alloc(U, slots);
    const segment_starts = try gpa.alloc(u32, @as(usize, slots) + 1);
    const cell_of = try gpa.alloc(@typeInfo(@FieldType(core.pattern.SlotMap, "cell_of")).pointer.child, count);
    var slot: u32 = 0;
    from = 0;
    for (starts[0..n], 0..) |end, column| {
        column_starts[column] = slot;
        var last: u32 = std.math.maxInt(u32);
        for (sorted[from..end], from..) |entry, position| {
            cell_of[entry.place] = .from(position);
            if (entry.row == last) continue;
            last = entry.row;
            row_of[slot] = .from(entry.row);
            segment_starts[slot] = @intCast(position);
            slot += 1;
        }
        from = end;
    }
    for (sorted[summed..], summed..) |entry, position| cell_of[entry.place] = .from(position);
    column_starts[n] = slot;
    segment_starts[slot] = summed;
    return .{ .pattern = .{ .column_starts = column_starts, .row_of = row_of }, .slot_map = .{ .segment_starts = segment_starts, .cell_of = cell_of } };
}

/// What the matrix's builder makes of `core.pattern.build` (`unionSlots` of technique/charge_flux_mna.zig): the slot of each contribution.
fn slotsOfSorted(gpa: Allocator, assembled: core.pattern.Assembly) ![]u32 {
    const map = assembled.slot_map;
    const slots = try gpa.alloc(u32, map.cell_of.len);
    @memset(slots, none);
    for (0..assembled.pattern.slotCount()) |slot| {
        for (map.segment_starts[slot]..map.segment_starts[slot + 1]) |position| slots[position] = @intCast(slot);
    }
    const by_position = try gpa.dupe(u32, slots);
    defer gpa.free(by_position);
    for (slots, map.cell_of) |*slot, position| slot.* = by_position[position.index()];
    return slots;
}

const none: u32 = std.math.maxInt(u32);
const Marked = struct { pattern: core.pattern.Pattern, slots: []u32 };

/// The same pattern and slots, with no duplicate sorted: contributions dealt to their columns, and in each column a mark a
/// row that says which of the column's rows it is. Only the rows that are new are sorted.
fn marked(gpa: Allocator, n: u32, rows: []const U, columns: []const U) !Marked {
    const Entry = struct { place: u32, row: u32 };
    const Mark = struct { column: u32, local: u32 };
    const starts = try gpa.alloc(u32, @as(usize, n) + 1);
    defer gpa.free(starts);
    const slots = try gpa.alloc(u32, rows.len);
    @memset(starts, 0);
    for (rows, columns) |row, column| {
        if (row != .none and column != .none) starts[column.index()] += 1;
    }
    var top: u32 = 0;
    for (starts) |*start| {
        const here = start.*;
        start.* = top;
        top += here;
    }
    const dealt = try gpa.alloc(Entry, top);
    defer gpa.free(dealt);
    for (rows, columns, 0..) |row, column, k| {
        if (row == .none or column == .none) {
            slots[k] = none;
            continue;
        }
        const at = &starts[column.index()];
        dealt[at.*] = .{ .place = @intCast(k), .row = row.index() };
        at.* += 1;
    }
    const marks = try gpa.alloc(Mark, n);
    defer gpa.free(marks);
    @memset(marks, .{ .column = none, .local = 0 });
    // A new row and its number in the column, in one word that sorts by row.
    const fresh = try gpa.alloc(u64, n);
    defer gpa.free(fresh);
    const rank = try gpa.alloc(u32, n);
    defer gpa.free(rank);
    const column_starts = try gpa.alloc(u32, @as(usize, n) + 1);
    var row_of: std.ArrayList(U) = try .initCapacity(gpa, top / 2 + 1);
    var from: u32 = 0;
    for (starts[0..n], 0..) |end, column| {
        const first: u32 = @intCast(row_of.items.len);
        column_starts[column] = first;
        var count: u32 = 0;
        for (dealt[from..end]) |*entry| {
            const mark = &marks[entry.row];
            if (mark.column != column) {
                mark.* = .{ .column = @intCast(column), .local = count };
                fresh[count] = @as(u64, entry.row) << 32 | count;
                count += 1;
            }
            entry.row = mark.local;
        }
        const list = fresh[0..count];
        if (count <= 32) {
            if (count > 1) for (1..count) |k| {
                const moving = list[k];
                var at = k;
                while (at > 0 and list[at - 1] > moving) : (at -= 1) list[at] = list[at - 1];
                list[at] = moving;
            };
        } else std.sort.pdq(u64, list, {}, std.sort.asc(u64));
        try row_of.ensureUnusedCapacity(gpa, count);
        for (list, first..) |word, slot| {
            rank[@as(u32, @truncate(word))] = @intCast(slot);
            row_of.appendAssumeCapacity(.from(@as(u32, @intCast(word >> 32))));
        }
        for (dealt[from..end]) |entry| slots[entry.place] = rank[entry.row];
        from = end;
    }
    column_starts[n] = @intCast(row_of.items.len);
    return .{ .pattern = .{ .column_starts = column_starts, .row_of = try row_of.toOwnedSlice(gpa) }, .slots = slots };
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var prng: std.Random.DefaultPrng = .init(5);
    for ([_]bool{ false, true }) |random| for ([_]u32{ 500, 5000, 50000 }) |stages| {
        const n = stages + 4;
        var rows: std.ArrayList(U) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(U) = .empty;
        defer columns.deinit(gpa);
        for (0..2) |_| for (0..2) |polarity| for (0..stages) |k| {
            const in: U = .from(if (k == 0) 1 else if (random) 2 + prng.random().uintLessThan(usize, k) else 1 + k);
            const rail: U = if (polarity == 0) .none else .from(0);
            const ends = [4]U{ .from(2 + k), in, rail, rail };
            for (ends) |row| for (ends) |column| {
                try rows.append(gpa, row);
                try columns.append(gpa, column);
            };
        };
        const names = [_][]const u8{ "as the core does", "one pass and small sorts", "marks" };
        var least: [names.len]f64 = @splat(1e9);
        for (0..9) |_| {
            var made: [2]core.pattern.Assembly = undefined;
            var slots: [2][]u32 = undefined;
            for (0..2) |k| {
                const from: std.Io.Timestamp = .now(init.io, .awake);
                made[k] = if (k == 0) try core.pattern.build(gpa, n, rows.items, columns.items) else try build(gpa, n, rows.items, columns.items);
                slots[k] = try slotsOfSorted(gpa, made[k]);
                least[k] = @min(least[k], since(init.io, from));
            }
            const from: std.Io.Timestamp = .now(init.io, .awake);
            const other = try marked(gpa, n, rows.items, columns.items);
            least[2] = @min(least[2], since(init.io, from));
            for ([_]core.pattern.Pattern{ made[1].pattern, other.pattern }, [_][]const u32{ slots[1], other.slots }) |pattern, one| {
                if (!std.mem.eql(u32, made[0].pattern.column_starts, pattern.column_starts) or !std.mem.eql(U, made[0].pattern.row_of, pattern.row_of) or !std.mem.eql(u32, slots[0], one)) return error.Differs;
            }
            for (&made, slots) |*each, one| {
                each.deinit(gpa);
                gpa.free(one);
            }
            gpa.free(other.pattern.column_starts);
            gpa.free(other.pattern.row_of);
            gpa.free(other.slots);
        }
        std.debug.print("{s} of {d} transistors, {d} contributions:", .{ if (random) "random" else "chain", 2 * stages, rows.items.len });
        for (names, least) |name, time| std.debug.print(" {s} {d:.2} ms x{d:.2};", .{ name, time, time / least[0] });
        std.debug.print(" the same pattern and slots\n", .{});
    };
}

fn since(io: std.Io, from: std.Io.Timestamp) f64 {
    return @as(f64, @floatFromInt(from.durationTo(.now(io, .awake)).nanoseconds)) / 1e6;
}
