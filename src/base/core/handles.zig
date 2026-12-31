//! Typed handles: a table kind in, a distinct 4-byte index type out. A handle
//! of one kind does not coerce to another, and the top `u32` value is the
//! sentinel `none`, so "no row" costs no extra byte.
//! Cites: build brief 4.2; the `zig` skill's zero-cost.md, "Layout".
//!
//! Contents:
//! - `pub const index_max: u32`: the largest row index a handle can name.
//! - `pub const UnknownId`: a row or column of the system matrix.
//! - `pub const SlotId`: one structural nonzero of the pattern.
//! - `pub const CellId`: one staging cell.
//! - `pub const QueryId`: one requested analysis.
//! - `pub fn Handle(comptime kind: []const u8) type`: the handle type of one table.
//!     - `none`: the sentinel.
//!     - `pub const kind_name`: `kind`, for messages.
//!     - `pub inline fn from(row: usize) Self`: the handle of a row.
//!     - `pub inline fn index(handle: Self) u32`: the row of a handle.

const std = @import("std");
const assert = std.debug.assert;

/// The largest row index a handle can name; one below the sentinel.
pub const index_max: u32 = std.math.maxInt(u32) - 1;

/// A row or column of the system matrix.
pub const UnknownId = Handle("unknown");
/// One structural nonzero of the sparsity pattern, in CSC order.
pub const SlotId = Handle("slot");
/// One staging cell: where a device writes one contribution.
pub const CellId = Handle("cell");
/// One requested analysis: a row of the query table.
pub const QueryId = Handle("query");

/// The handle type of the table named `kind`. Two calls with the same `kind`
/// return the same type; different kinds never coerce into each other.
pub fn Handle(comptime kind: []const u8) type {
    return enum(u32) {
        /// No row. Tables never hold a row at this index.
        none = std.math.maxInt(u32),
        _,

        const Self = @This();

        /// The table this handle indexes. Declaring it is what makes each
        /// kind its own type: an enum that does not read `kind` would be one
        /// type for every kind (the comptime block below checks).
        pub const kind_name = kind;

        /// The handle of row `row`.
        /// Asserts that `row` is at most `index_max`.
        pub inline fn from(row: usize) Self {
            assert(row <= index_max);
            return @fromBackingInt(@as(u32, @intCast(row)));
        }

        /// The row this handle names.
        /// Asserts that the handle is not `none`.
        pub inline fn index(handle: Self) u32 {
            assert(handle != .none);
            return @backingInt(handle);
        }
    };
}

comptime {
    assert(@sizeOf(UnknownId) == 4);
    assert(@sizeOf(?u32) == 8);
    assert(UnknownId != SlotId);
    assert(Handle("unknown") == UnknownId);
}

// ---- tests ----

test Handle {
    // Oracle: the raw `u32` a handle is declared to be, read back through `@backingInt`.
    const id: UnknownId = .from(7);
    try std.testing.expectEqual(@as(u32, 7), id.index());
    try std.testing.expectEqual(@as(u32, 7), @backingInt(id));
    try std.testing.expect(id != .none);
    try std.testing.expectEqual(@as(u32, std.math.maxInt(u32)), @backingInt(UnknownId.none));
    try std.testing.expectEqual(index_max, UnknownId.from(index_max).index());
    try std.testing.expectEqualStrings("slot", SlotId.kind_name);
}
