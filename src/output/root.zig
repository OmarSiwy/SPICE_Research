//! Waveform writers: plots in, files and `.meas` listings out. Every format
//! is an `encode(w, plot)` onto a `std.Io.Writer`; write.zig validates,
//! encodes and atomically replaces the file, and `Session` publishes whole
//! plots in order. Aggregation only: leaves import plot.zig, never this file.
//! Cites: none (each writer cites its format).
//!
//! Contents:
//! - `pub const Session`, `pub const Selection`, `pub const Format`, `pub const Plot`
//! - `pub const write`
//! - `pub const printMeasures`, `pub const measureValues`, `pub const measureRows`
//! - `pub fn parseFormat(s: []const u8) ?Format`

const std = @import("std");
const measure = @import("measure");
pub const Session = @import("session.zig").Session;
/// Validates, encodes and atomically replaces one file with one plot.
pub const write = @import("write.zig").write;
const plots = @import("plot.zig");

pub const Selection = plots.Selection;
pub const Format = plots.Format;
pub const Plot = plots.Plot;
/// `.meas` results in ngspice's print format.
pub const printMeasures = measure.print;
/// Every `.meas` card's value over one result; see `measure.evaluateAll`.
pub const measureValues = measure.evaluateAll;
/// Marks the rows of a result its measures were read at.
pub const measureRows = measure.rowsRead;

const format_names: std.StaticStringMap(Format) = .initComptime(.{
    .{ "binary", .binary },         .{ "raw", .binary },
    .{ "ascii", .ascii },           .{ "csv", .csv },
    .{ "touchstone", .touchstone }, .{ "snp", .touchstone },
    .{ "s2p", .touchstone },        .{ "psf", .psf },
    .{ "fsdb", .fsdb },             .{ "sst2", .sst2 },
    .{ "hspice", .sst2 },           .{ "citi", .citi },
    .{ "citifile", .citi },         .{ "print", .print },
    .{ "text", .print },
});

/// Returns the `Format` a user-facing format name or alias names, or null
/// for an unknown name so the caller owns the diagnostic.
pub fn parseFormat(s: []const u8) ?Format {
    return format_names.get(s);
}

// ---- tests ----

test "every Format arm is reachable by its own name" {
    const info = @typeInfo(Format).@"enum";
    inline for (info.field_names, info.field_values) |name, value| {
        try std.testing.expectEqual(@as(?Format, @fromBackingInt(@intCast(value))), parseFormat(name));
    }
}

test {
    _ = plots;
    _ = @import("write.zig");
    _ = @import("session.zig");
    _ = @import("rawfile.zig");
    _ = @import("ascii_raw.zig");
    _ = @import("csv.zig");
    _ = @import("spice_print.zig");
    _ = @import("touchstone.zig");
    _ = @import("citifile.zig");
    _ = @import("psf.zig");
    _ = @import("sst2.zig");
    _ = @import("fsdb.zig");
}
