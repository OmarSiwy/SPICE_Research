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

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var prng: std.Random.DefaultPrng = .init(5);
    for ([_]bool{ false, true }) |random| for ([_]u32{ 500, 5000, 50000 }) |stages| {
        const n = stages + 4;
        var rows: std.ArrayList(U) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(U) = .empty;
        defer columns.deinit(gpa);
        for (0..2) |plane| for (0..2) |polarity| for (0..stages) |k| {
            _ = plane;
            const in: U = .from(if (k == 0) 1 else if (random) 2 + prng.random().uintLessThan(usize, k) else 1 + k);
            const rail: U = if (polarity == 0) .none else .from(0);
            const ends = [4]U{ .from(2 + k), in, rail, rail };
            for (ends) |row| for (ends) |column| {
                try rows.append(gpa, row);
                try columns.append(gpa, column);
            };
        };
        var least = [2]f64{ 1e9, 1e9 };
        for (0..9) |_| {
            var made: [2]core.pattern.Assembly = undefined;
            const t: [3]std.Io.Timestamp = .{ .now(init.io, .awake), blk: {
                made[0] = try core.pattern.build(gpa, n, rows.items, columns.items);
                break :blk .now(init.io, .awake);
            }, blk: {
                made[1] = try build(gpa, n, rows.items, columns.items);
                break :blk .now(init.io, .awake);
            } };
            for (0..2) |k| least[k] = @min(least[k], @as(f64, @floatFromInt(t[k].durationTo(t[k + 1]).nanoseconds)) / 1e6);
            const same = std.mem.eql(u32, made[0].pattern.column_starts, made[1].pattern.column_starts) and std.mem.eql(U, made[0].pattern.row_of, made[1].pattern.row_of) and
                std.mem.eql(u32, made[0].slot_map.segment_starts, made[1].slot_map.segment_starts) and std.mem.eql(u8, std.mem.sliceAsBytes(made[0].slot_map.cell_of), std.mem.sliceAsBytes(made[1].slot_map.cell_of));
            if (!same) return error.Differs;
            for (&made) |*each| each.deinit(gpa);
        }
        std.debug.print("{s} of {d} transistors, {d} contributions: two passes {d:.2} ms, one pass and small sorts {d:.2}, x{d:.2}, same bytes\n", .{ if (random) "random" else "chain", 2 * stages, rows.items.len, least[0], least[1], least[1] / least[0] });
    };
}
