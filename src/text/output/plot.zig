//! Plots and the checks that decide whether a format can hold one: a deck
//! title over a `core.Result` in, nothing or a `ValidationError` out. Every
//! check is pure, so a caller can refuse a selection before any I/O. Writers
//! and `Session` import this leaf, never root.zig.
//! Cites: Touchstone 2.0 (complete S matrix, one reference per port),
//! CITIfile A.01.01 (`S[m,n]` data), and the fixed fields of fsdb.zig and
//! sst2.zig.
//!
//! Contents:
//! - `pub const Format = enum(u8) { binary, ascii, csv, touchstone, psf, fsdb, sst2, citi, print }`
//! - `pub const Selection = struct { format: Format, path: ?[]const u8 }`
//! - `pub const sst2_names_max: u32`
//! - `pub const Plot = struct` with `pub fn stride(Plot) usize`, `pub fn point(Plot, usize) []const f64`, `pub fn writeSamples(Plot, *std.Io.Writer) std.Io.Writer.Error!void`
//! - `pub const ValidationError`
//! - `pub fn validatePlot(format: Format, plot: Plot) ValidationError!void`
//! - `pub fn portCount(result: Result) ValidationError!u32`
//! - `pub fn sParameter(name: []const u8) ?[2]u32`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const Result = core.Result;

/// An output file format. `root.parseFormat` maps user names and aliases
/// to it; `write.concatenates` says which formats hold several plots.
pub const Format = enum(u8) { binary, ascii, csv, touchstone, psf, fsdb, sst2, citi, print };

/// Where and how a session writes its plots. Fixed for the session's life.
pub const Selection = struct {
    format: Format = .binary,
    /// Null keeps results in memory and writes no file.
    path: ?[]const u8 = null,
};

/// Name slots in an sst2 names record; a plot with more variables is refused.
pub const sst2_names_max: u32 = 64;

/// A result as one file shows it: the deck title over the analysis payload.
/// Borrows every slice.
pub const Plot = struct {
    title: []const u8,
    result: Result,
    /// Touchstone port reference impedances in ohms, one per port; empty is
    /// 50 ohm on every port. Other formats ignore it.
    z0: []const f64 = &.{},

    /// Returns the f64s per point: one per variable, two when complex.
    pub fn stride(self: Plot) usize {
        return self.result.stride();
    }

    /// Returns the samples of point `pt`: one f64 per variable, or a
    /// (real, imaginary) pair per variable when complex. Borrows
    /// `result.data`. Asserts that `pt < result.npoints` and that the data
    /// holds the point, as it does for a plot that passed `validatePlot`.
    pub fn point(self: Plot, pt: usize) []const f64 {
        assert(pt < self.result.npoints);
        const n = self.stride();
        assert(self.result.data.len >= (pt + 1) * n);
        return self.result.data[pt * n ..][0..n];
    }

    /// Writes every sample as it lies there, point after point.
    pub fn writeSamples(self: Plot, w: *std.Io.Writer) std.Io.Writer.Error!void {
        var stretches = self.result.stretches();
        while (stretches.next()) |of| try w.writeAll(std.mem.sliceAsBytes(self.result.data[of[0] * self.stride() .. of[1] * self.stride()]));
    }
};

/// Why a format cannot hold a plot. Nothing is written before one is found.
pub const ValidationError = error{
    /// No variables, a sample count that overflows, data whose length
    /// disagrees with the shape, or Touchstone `z0` neither empty nor one
    /// impedance per port.
    DataLengthMismatch,
    /// Touchstone or CITI given anything but the S-matrix layout it needs.
    NotSParameterData,
    /// Past fsdb's u32 counts and u16 string lengths, or sst2's name slots.
    FormatLimitExceeded,
};

/// Checks that `format` can hold `plot`: its layout, its data length, and the
/// limits of the format. Every encoder assumes a plot that passed this.
pub fn validatePlot(format: Format, plot: Plot) ValidationError!void {
    const result = plot.result;
    if (result.varnames.len == 0) return error.DataLengthMismatch;
    const samples = try sampleCount(result);
    switch (format) {
        .touchstone => {
            const ports = try portCount(result);
            if (plot.z0.len != 0 and plot.z0.len != ports) return error.DataLengthMismatch;
        },
        .citi => try citiLayout(result),
        .fsdb => {
            if (result.varnames.len > std.math.maxInt(u32) or result.npoints > std.math.maxInt(u32)) return error.FormatLimitExceeded;
            for (result.varnames) |name| if (name.len > std.math.maxInt(u16)) return error.FormatLimitExceeded;
            if (plot.title.len > std.math.maxInt(u16) or result.plotname.len > std.math.maxInt(u16)) return error.FormatLimitExceeded;
        },
        .sst2 => if (result.varnames.len > sst2_names_max) return error.FormatLimitExceeded,
        .binary, .ascii, .csv, .psf, .print => {},
    }
    if (result.data.len != samples) return error.DataLengthMismatch;
}

/// Returns the port count of a complete S matrix: complex data, `frequency`
/// first, then every `S(m,n)` in row-major order. Touchstone needs this
/// layout; columns after the S block are allowed.
pub fn portCount(result: Result) ValidationError!u32 {
    const names = result.varnames;
    if (!result.is_complex or names.len < 2 or !std.mem.eql(u8, names[0], "frequency")) return error.NotSParameterData;
    var end: usize = 1;
    while (end < names.len and sParameter(names[end]) != null) end += 1;
    const last = sParameter(names[end - 1]) orelse return error.NotSParameterData;
    const n: usize = last[0];
    if (last[1] != n) return error.NotSParameterData;
    const cells = std.math.mul(usize, n, n) catch return error.NotSParameterData;
    if (cells != end - 1) return error.NotSParameterData;
    for (names[1..end], 0..) |name, i| {
        const pair = sParameter(name).?; // The scan above stopped at the first non-S name.
        if (pair[0] != i / n + 1 or pair[1] != i % n + 1) return error.NotSParameterData;
    }
    assert(last[0] > 0);
    return last[0];
}

/// Returns the one-based port pair of an `S(m,n)` label, or null for another
/// name.
pub fn sParameter(name: []const u8) ?[2]u32 {
    if (!std.mem.startsWith(u8, name, "S(") or !std.mem.endsWith(u8, name, ")")) return null;
    const inner = name[2 .. name.len - 1];
    const separator = std.mem.indexOfScalar(u8, inner, ',') orelse return null;
    for (inner, 0..) |char, i| if (i != separator and !std.ascii.isDigit(char)) return null;
    const m = std.fmt.parseInt(u32, inner[0..separator], 10) catch return null;
    const n = std.fmt.parseInt(u32, inner[separator + 1 ..], 10) catch return null;
    if (m == 0 or n == 0) return null;
    return .{ m, n };
}

// ---- private ----

fn sampleCount(result: Result) ValidationError!usize {
    const cells = std.math.mul(usize, result.npoints, result.varnames.len) catch return error.DataLengthMismatch;
    return std.math.mul(usize, cells, if (result.is_complex) 2 else 1) catch error.DataLengthMismatch;
}

/// CITI takes complex data on `frequency` with at least one S parameter;
/// every column labelled like one must parse as one.
fn citiLayout(result: Result) ValidationError!void {
    assert(result.varnames.len > 0);
    if (!result.is_complex or !std.mem.eql(u8, result.varnames[0], "frequency")) return error.NotSParameterData;
    var found = false;
    for (result.varnames[1..]) |name| {
        if (!std.mem.startsWith(u8, name, "S(")) continue;
        _ = sParameter(name) orelse return error.NotSParameterData;
        found = true;
    }
    if (!found) return error.NotSParameterData;
}

// ---- tests ----

/// A result of `names` and no point, for the layout checks (test helper).
fn layout(is_complex: bool, names: []const []const u8) Plot {
    return .{ .title = "t", .result = .{ .plotname = "p", .varnames = names, .is_complex = is_complex, .npoints = 0, .data = &.{} } };
}

test "a format refuses a layout it cannot hold" {
    // Oracle: Touchstone 2.0 (a complete matrix on `frequency`), CITIfile (any S data on it), sst2's 64 names.
    const t = std.testing;
    const real = layout(false, &.{ "time", "v(out)" });
    try validatePlot(.csv, real);
    try t.expectError(error.NotSParameterData, validatePlot(.touchstone, real));
    try t.expectError(error.NotSParameterData, validatePlot(.citi, real));
    var huge = real;
    huge.result.npoints = std.math.maxInt(usize);
    try t.expectError(error.DataLengthMismatch, validatePlot(.binary, huge));
    const partial = layout(true, &.{ "frequency", "S(2,2)" });
    try validatePlot(.citi, partial);
    try t.expectError(error.NotSParameterData, validatePlot(.touchstone, partial));
    const complete = layout(true, &.{ "frequency", "S(1,1)", "S(1,2)", "S(2,1)", "S(2,2)" });
    try t.expectEqual(@as(u32, 2), try portCount(complete.result));
    try validatePlot(.touchstone, complete);
    const too_many_names: [65][]const u8 = @splat("v(out)");
    try t.expectError(error.FormatLimitExceeded, validatePlot(.sst2, layout(false, &too_many_names)));
    try t.expectError(error.NotSParameterData, validatePlot(.citi, layout(true, &.{ "time", "S(1,1)" })));
}

test "a port pair is two numbers from one" {
    try std.testing.expectEqual([2]u32{ 12, 3 }, sParameter("S(12,3)").?);
    for ([_][]const u8{ "S()", "S(0,1)", "S(1,)", "S(1,2,3)", "S(+1,2)", "S(4294967296,1)" }) |name| {
        try std.testing.expect(sParameter(name) == null);
        try std.testing.expectError(error.NotSParameterData, validatePlot(.citi, layout(true, &.{ "frequency", "S(1,1)", name })));
    }
}

test portCount {
    const t = std.testing;
    try t.expectEqual(@as(u32, 1), try portCount(layout(true, &.{ "frequency", "S(1,1)" }).result));
    for ([_]Plot{
        layout(false, &.{ "frequency", "S(1,1)" }),
        layout(true, &.{"frequency"}),
        layout(true, &.{ "freq", "S(1,1)" }),
        layout(true, &.{ "frequency", "S(1,1)", "S(2,1)", "S(1,2)", "S(2,2)" }),
        layout(true, &.{ "frequency", "S(1,1)", "S(1,2)", "S(2,2)" }),
        layout(true, &.{ "frequency", "S(1,2)" }),
    }) |plot| try t.expectError(error.NotSParameterData, portCount(plot.result));
}

test validatePlot {
    const t = std.testing;
    var plot: Plot = .{ .title = "t", .result = .{ .plotname = "p", .varnames = &.{ "time", "v(a)" }, .is_complex = true, .npoints = 2, .data = &.{ 0, 0, 1, 2, 3, 0, 4, 5 } } };
    try validatePlot(.binary, plot);
    try t.expectEqualSlices(f64, &.{ 3, 0, 4, 5 }, plot.point(1));
    try t.expectError(error.DataLengthMismatch, validatePlot(.binary, .{ .title = "t", .result = .{ .plotname = "p", .varnames = &.{}, .is_complex = false, .npoints = 0, .data = &.{} } }));
    const long: [std.math.maxInt(u16) + 1]u8 = @splat('x');
    plot.title = &long;
    try validatePlot(.csv, plot);
    try t.expectError(error.FormatLimitExceeded, validatePlot(.fsdb, plot));
    plot.title = "t";
    plot.result.plotname = &long;
    try t.expectError(error.FormatLimitExceeded, validatePlot(.fsdb, plot));
}

test "Touchstone z0 is empty or one impedance per port" {
    // Oracle: the Touchstone 2.0 `[Reference]` line lists one value per port.
    var plot: Plot = .{ .title = "s1p", .result = .{ .plotname = "sp", .varnames = &.{ "frequency", "S(1,1)" }, .is_complex = true, .npoints = 1, .data = &.{ 1, 0, 0.5, -0.5 } } };
    try validatePlot(.touchstone, plot);
    plot.z0 = &.{75};
    try validatePlot(.touchstone, plot);
    plot.z0 = &.{ 50, 75 };
    try std.testing.expectError(error.DataLengthMismatch, validatePlot(.touchstone, plot));
    // Other formats ignore z0.
    try validatePlot(.csv, plot);
}
