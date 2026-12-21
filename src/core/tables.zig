//! SoA tables sized once: a row type and a capacity in, one array per field
//! out. A table never grows after `init`, so a slice of a column stays valid
//! for the table's life and a full table is a bug, not a reallocation.
//! Cites: build brief 4.2; the `assertions` skill, "Put a bound on everything".
//!
//! Contents:
//! - `pub fn Table(comptime Row: type, comptime Id: type) type`: the table of `Row` indexed by `Id`.
//!     - `pub fn init(gpa: Allocator, capacity: u32) Allocator.Error!Self`
//!     - `pub fn deinit(table: *Self, gpa: Allocator) void`
//!     - `pub fn append(table: *Self, row: Row) Id`
//!     - `pub fn column(table: Self, comptime field: Field) []FieldType(field)`
//!     - `pub fn len(table: Self) u32`
//!     - `pub const Field`, `pub fn FieldType(comptime field: Field) type`
//! - `pub fn take(rest: anytype, len: usize) @TypeOf(rest.*)`: the next `len` entries of a buffer sized once.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const handles = @import("handles.zig");

/// A table of `Row`, one array per field, whose rows are named by `Id` (a
/// `Handle`). `capacity` is fixed by `init`; `rows.len <= capacity` always.
pub fn Table(comptime Row: type, comptime Id: type) type {
    return struct {
        rows: std.MultiArrayList(Row),
        /// The row count this table was sized for.
        capacity: u32,

        const Self = @This();

        /// The fields of `Row`, as the argument of `column`.
        pub const Field = std.MultiArrayList(Row).Field;

        /// The element type of the column `field`.
        pub fn FieldType(comptime field: Field) type {
            return @FieldType(Row, @tagName(field));
        }

        /// Allocates every column for `capacity` rows; the table starts empty.
        /// Caller owns the table and must `deinit` it with `gpa`.
        /// Asserts that `capacity` is at most `handles.index_max`.
        pub fn init(gpa: Allocator, capacity: u32) Allocator.Error!Self {
            assert(capacity <= handles.index_max);
            var rows: std.MultiArrayList(Row) = .empty;
            try rows.setCapacity(gpa, capacity);
            assert(rows.capacity >= capacity);
            return .{ .rows = rows, .capacity = capacity };
        }

        /// Frees every column. Invalidates every slice `column` returned.
        pub fn deinit(table: *Self, gpa: Allocator) void {
            assert(table.rows.len <= table.capacity);
            table.rows.deinit(gpa);
            table.* = undefined;
        }

        /// Appends `row` and returns its handle. Never allocates.
        /// Asserts that the table is not full.
        pub fn append(table: *Self, row: Row) Id {
            assert(table.rows.len < table.capacity);
            const id: Id = .from(table.rows.len);
            table.rows.appendAssumeCapacity(row);
            assert(table.rows.len == id.index() + 1);
            return id;
        }

        /// The column `field`, one element per row, indexed by `Id.index()`.
        /// Valid until `deinit`; `append` does not move it.
        pub fn column(table: Self, comptime field: Field) []FieldType(field) {
            return table.rows.items(field);
        }

        /// Rows appended so far.
        pub fn len(table: Self) u32 {
            assert(table.rows.len <= table.capacity);
            return @intCast(table.rows.len);
        }
    };
}

/// The first `len` entries of `rest`, a slice of one allocation sized once
/// for every plane it holds; `rest` advances past them. `rest` is a pointer
/// to a slice.
/// Asserts that `rest` holds `len` entries.
pub fn take(rest: anytype, len: usize) @TypeOf(rest.*) {
    assert(rest.len >= len);
    const taken = rest.*[0..len];
    rest.* = rest.*[len..];
    assert(taken.len == len);
    return taken;
}

// ---- tests ----

const TestId = handles.Handle("test_row");
const TestRow = struct { weight: f64, owner: TestId, flags: u8 };

test Table {
    // Oracle: the rows appended, read back column by column; columns must not move on append.
    const gpa = std.testing.allocator;
    var table: Table(TestRow, TestId) = try .init(gpa, 3);
    defer table.deinit(gpa);
    const weights_before = table.column(.weight).ptr;

    const first = table.append(.{ .weight = 1.5, .owner = .none, .flags = 1 });
    const second = table.append(.{ .weight = -2.0, .owner = first, .flags = 0 });
    try std.testing.expectEqual(@as(u32, 0), first.index());
    try std.testing.expectEqual(@as(u32, 1), second.index());
    try std.testing.expectEqual(@as(u32, 2), table.len());
    try std.testing.expectEqual(@as(u32, 3), table.capacity);
    try std.testing.expectEqual(weights_before, table.column(.weight).ptr);
    try std.testing.expectEqualSlices(f64, &.{ 1.5, -2.0 }, table.column(.weight));
    try std.testing.expectEqual(first, table.column(.owner)[second.index()]);
    try std.testing.expectEqual(@as(usize, 1), @sizeOf(Table(TestRow, TestId).FieldType(.flags)));
}

test "Table.init leaks nothing when an allocation fails" {
    // Oracle: std.testing.checkAllAllocationFailures, which fails each allocation in turn.
    try std.testing.checkAllAllocationFailures(std.testing.allocator, initAndDeinit, .{});
}

test take {
    // Oracle: the buffer's own entries, read back by position.
    var buffer = [_]u32{ 1, 2, 3, 4, 5 };
    var rest: []u32 = &buffer;
    try std.testing.expectEqualSlices(u32, &.{ 1, 2 }, take(&rest, 2));
    try std.testing.expectEqualSlices(u32, &.{3}, take(&rest, 1));
    try std.testing.expectEqualSlices(u32, &.{ 4, 5 }, rest);
}

fn initAndDeinit(gpa: Allocator) !void {
    var table: Table(TestRow, TestId) = try .init(gpa, 16);
    defer table.deinit(gpa);
    _ = table.append(.{ .weight = 0, .owner = .none, .flags = 0 });
}
