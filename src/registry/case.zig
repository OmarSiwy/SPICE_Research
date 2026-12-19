//! The contract of a bench case file (`bench/<name>.zig`): what a known case
//! must declare, and the row the registry keeps of it.
//! Cites: build brief 4.11 ("Known cases live in `bench/`");
//! docs/ARCHITECTURE.md section 6.4.
//!
//! Contents:
//! - `pub const required`: the declarations every bench case has.
//! - `pub fn Entry(comptime Analysis: type) type`: the registry's row of one case.
//! - `pub fn entry(comptime M: type, comptime path: []const u8, comptime Analysis: type) Entry(Analysis)`

const std = @import("std");
const probe = @import("probe");
const conform = @import("conform.zig");

/// The declarations every bench case has.
pub const required = [_]conform.Required{
    .{ .name = "name", .signature = "pub const name: []const u8", .shape = .text },
    .{ .name = "row", .signature = "pub const row: []const u8", .shape = .text },
    .{ .name = "size", .signature = "pub const size: u32", .shape = .count },
    .{ .name = "analysis", .signature = "pub const analysis = .<file in src/analysis>", .shape = .link },
    .{ .name = "binding", .signature = "pub const binding: probe.Region", .shape = .{ .tag_of = probe.Region } },
    .{ .name = "build", .signature = "pub fn build", .shape = .function },
};

/// The registry's row of one case. `Analysis` is the tag enum of the
/// analysis registry.
pub fn Entry(comptime Analysis: type) type {
    return struct {
        name: []const u8,
        /// The win-table row the case stands for.
        row: []const u8,
        /// Its size, in the row's own unit.
        size: u32,
        analysis: Analysis,
        /// The region the research says should bind.
        binding: probe.Region,
    };
}

/// Checks the file at `path` against `required` and returns its row. A file
/// that does not conform fails the build with a message naming `path`.
pub fn entry(comptime M: type, comptime path: []const u8, comptime Analysis: type) Entry(Analysis) {
    comptime conform.conform(M, path, &required, Analysis);
    return .{
        .name = M.name,
        .row = M.row,
        .size = M.size,
        .analysis = conform.linkedTag(Analysis, M.analysis),
        .binding = M.binding,
    };
}
