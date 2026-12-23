//! Sparse rows or columns written one list after another: entries in, the
//! lists out. What a thinned factor is made in and what its sweeps are laid out from.
//! Cites: `research/testbed/engine/sparse_factor.hpp`; docs/DECISIONS.md HF2.
//!
//! Contents:
//! - `pub const Rows = struct`: the lists.
//!     - `pub fn init(gpa: Allocator, n: usize, entries: usize) Allocator.Error!Rows`
//!     - `pub fn deinit(rows: *Rows, gpa: Allocator) void`
//!     - `pub fn add(rows: *Rows, gpa: Allocator, other: u32, value: f64) Allocator.Error!void`
//!     - `pub fn end(rows: *Rows) void`

const std = @import("std");
const Allocator = std.mem.Allocator;

/// Sparse rows, or columns, each ascending: list `k` is `starts[k] .. starts[k + 1]`.
pub const Rows = struct {
    starts: std.ArrayList(u32) = .empty,
    others: std.ArrayList(u32) = .empty,
    values: std.ArrayList(f32) = .empty,

    /// Room for `n` lists of `entries` in all. Caller owns the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, n: usize, entries: usize) Allocator.Error!Rows {
        var rows: Rows = .{};
        errdefer rows.deinit(gpa);
        try rows.starts.ensureTotalCapacityPrecise(gpa, n + 1);
        try rows.others.ensureTotalCapacity(gpa, entries);
        try rows.values.ensureTotalCapacity(gpa, entries);
        rows.starts.appendAssumeCapacity(0);
        return rows;
    }

    /// Frees them.
    pub fn deinit(rows: *Rows, gpa: Allocator) void {
        rows.starts.deinit(gpa);
        rows.others.deinit(gpa);
        rows.values.deinit(gpa);
    }

    /// Adds an entry to the list in the making.
    pub fn add(rows: *Rows, gpa: Allocator, other: u32, value: f64) Allocator.Error!void {
        try rows.others.append(gpa, other);
        try rows.values.append(gpa, @floatCast(value));
    }

    /// Ends the list in the making.
    pub fn end(rows: *Rows) void {
        rows.starts.appendAssumeCapacity(@intCast(rows.others.items.len));
    }
};
