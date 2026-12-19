//! Round trip of the result boundary through the output layer: a
//! `core.Result` table in; `output.write` puts it in a CSV file and in a
//! binary raw file; the readers below take each file back to a table, which
//! is compared with the first one field by field. The readers follow the
//! formats' descriptions and share no code with the writers, so a writer
//! that drops, reorders or rounds a field fails here.
//! Cites: RFC 4180 §2 (records and fields); ngspice 44 manual §17.5 (raw
//! file header, then a `Binary:` body of native-endian f64).
//!
//! Contents: tests only.

const std = @import("std");
const core = @import("core");
const output = @import("output");

/// The most columns and samples a `Table` holds; the cases below stay inside.
const columns_max = 8;
const values_max = 64;

/// What a reader recovers from one file. Its slices borrow the file's bytes.
/// CSV carries no title, plot name, flags or variable types: those stay
/// empty there, and `points` counts its records.
const Table = struct {
    title: []const u8 = "",
    plotname: []const u8 = "",
    flags: []const u8 = "",
    points: usize = 0,
    columns: usize = 0,
    names: [columns_max][]const u8 = @splat(""),
    types: [columns_max][]const u8 = @splat(""),
    count: usize = 0,
    values: [values_max]f64 = @splat(0),
};

/// One table and the parts of its files no reader can derive: the CSV
/// header RFC 4180 asks for, and the type ngspice gives each variable.
const Case = struct {
    result: core.Result,
    csv_header: []const []const u8,
    raw_types: []const []const u8,
};

/// A real transient-shaped table and a complex AC-shaped one. The samples
/// are the ones a lossy writer breaks: a negative zero, the smallest
/// subnormal, a fraction with no finite decimal form, and magnitudes 600
/// decades apart.
const cases = [_]Case{
    .{
        .result = .{
            .plotname = "Transient Analysis",
            .varnames = &.{ "time", "v(out)", "i(v1)" },
            .is_complex = false,
            .npoints = 4,
            .data = &.{
                0.0,  -0.0,      5e-324,
                1e-9, 1.0 / 3.0, -2.5e-3,
                2e-9, 3.3,       1e300,
                3e-9, -1e-300,   0.1,
            },
        },
        .csv_header = &.{ "time", "v(out)", "i(v1)" },
        .raw_types = &.{ "time", "voltage", "current" },
    },
    .{
        .result = .{
            .plotname = "AC Analysis",
            .varnames = &.{ "frequency", "v(out)" },
            .is_complex = true,
            .npoints = 2,
            .data = &.{
                1e3, 0.0, 0.5,       -0.5,
                1e6, 0.0, 1.0 / 3.0, -1e-15,
            },
        },
        .csv_header = &.{ "frequency_re", "frequency_im", "v(out)_re", "v(out)_im" },
        .raw_types = &.{ "frequency", "voltage" },
    },
};

/// Why a reader gives up: the file is not the format, or it holds more than
/// a `Table` does.
const ReadError = error{ Malformed, TooLarge } || std.fmt.ParseIntError || std.fmt.ParseFloatError;

// ---- private ----

/// Writes `plot` as `format` into `tmp` through `output.write` and returns
/// the file's bytes. Caller owns returned memory and frees it with `gpa`.
/// `output.write` takes a path from the working directory, which is where
/// `std.testing.tmpDir` makes `.zig-cache/tmp/<sub_path>`.
fn writeAndRead(io: std.Io, gpa: std.mem.Allocator, tmp: std.testing.TmpDir, format: output.Format, plot: output.Plot) ![]u8 {
    const path = try gpa.print(".zig-cache/tmp/{s}/table", .{tmp.sub_path});
    defer gpa.free(path);
    try output.write(io, path, format, plot);
    return tmp.dir.readFileAlloc(io, "table", gpa, .unlimited);
}

/// Reads RFC 4180 text whose fields need no quoting: a header record of
/// names, then one record of numbers per point, each ended by a line feed.
fn readCsv(bytes: []const u8) ReadError!Table {
    var table: Table = .{};
    if (bytes.len == 0 or bytes[bytes.len - 1] != '\n') return error.Malformed;
    if (std.mem.indexOfScalar(u8, bytes, '"') != null) return error.Malformed;
    var records = std.mem.splitScalar(u8, bytes[0 .. bytes.len - 1], '\n');
    var header = std.mem.splitScalar(u8, records.first(), ',');
    while (header.next()) |name| : (table.columns += 1) {
        if (table.columns == columns_max) return error.TooLarge;
        table.names[table.columns] = name;
    }
    while (records.next()) |record| : (table.points += 1) {
        var fields = std.mem.splitScalar(u8, record, ',');
        var in_record: usize = 0;
        while (fields.next()) |field| : (in_record += 1) {
            if (table.count == values_max) return error.TooLarge;
            table.values[table.count] = try std.fmt.parseFloat(f64, field);
            table.count += 1;
        }
        if (in_record != table.columns) return error.Malformed;
    }
    return table;
}

/// Reads one plot of an ngspice binary raw file: `Key: value` lines, the
/// `Variables:` table of index, name and type, then `Binary:` and the
/// samples. The date line is read past: the writer fixes it.
fn readRaw(bytes: []const u8) ReadError!Table {
    var table: Table = .{};
    var rest = bytes;
    table.title = try headerValue(&rest, "Title: ");
    _ = try headerValue(&rest, "Date: ");
    table.plotname = try headerValue(&rest, "Plotname: ");
    table.flags = try headerValue(&rest, "Flags: ");
    table.columns = try std.fmt.parseInt(usize, try headerValue(&rest, "No. Variables: "), 10);
    table.points = try std.fmt.parseInt(usize, try headerValue(&rest, "No. Points: "), 10);
    if (table.columns > columns_max) return error.TooLarge;
    if ((try headerValue(&rest, "Variables:")).len != 0) return error.Malformed;
    for (0..table.columns) |column| {
        var fields = std.mem.splitScalar(u8, try headerValue(&rest, "\t"), '\t');
        if (try std.fmt.parseInt(usize, fields.first(), 10) != column) return error.Malformed;
        table.names[column] = fields.next() orelse return error.Malformed;
        table.types[column] = fields.next() orelse return error.Malformed;
        if (fields.next() != null) return error.Malformed;
    }
    if ((try headerValue(&rest, "Binary:")).len != 0) return error.Malformed;
    if (rest.len % @sizeOf(f64) != 0) return error.Malformed;
    table.count = rest.len / @sizeOf(f64);
    if (table.count > values_max) return error.TooLarge;
    @memcpy(std.mem.sliceAsBytes(table.values[0..table.count]), rest);
    return table;
}

/// Takes the next line off `rest` and returns what follows `key` on it.
fn headerValue(rest: *[]const u8, key: []const u8) error{Malformed}![]const u8 {
    const end = std.mem.indexOfScalar(u8, rest.*, '\n') orelse return error.Malformed;
    const line = rest.*[0..end];
    if (!std.mem.startsWith(u8, line, key)) return error.Malformed;
    rest.* = rest.*[end + 1 ..];
    return line[key.len..];
}

fn expectStrings(want: []const []const u8, got: []const []const u8) !void {
    try std.testing.expectEqual(want.len, got.len);
    for (want, got) |w, g| try std.testing.expectEqualStrings(w, g);
}

/// Bit patterns, not values: -0.0 and 0.0 differ, and so does one ulp.
fn expectSameBits(want: []const f64, got: []const f64) !void {
    const want_bits: []const u64 = @ptrCast(want);
    const got_bits: []const u64 = @ptrCast(got);
    try std.testing.expectEqualSlices(u64, want_bits, got_bits);
}

test "a result table written as CSV and as a raw file reads back field by field" {
    // Oracle: the round trip. `readCsv` and `readRaw` invert the formats as
    // RFC 4180 and the ngspice manual describe them; the numbers come back
    // through `std.fmt.parseFloat` and a byte copy, neither of which the
    // writers call.
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    for (cases) |case| {
        const plot: output.Plot = .{ .title = "rc step", .result = case.result };

        const csv_bytes = try writeAndRead(io, gpa, tmp, .csv, plot);
        defer gpa.free(csv_bytes);
        const csv = try readCsv(csv_bytes);
        try expectStrings(case.csv_header, csv.names[0..csv.columns]);
        try std.testing.expectEqual(case.result.npoints, csv.points);
        try expectSameBits(case.result.data, csv.values[0..csv.count]);

        const raw_bytes = try writeAndRead(io, gpa, tmp, .binary, plot);
        defer gpa.free(raw_bytes);
        const raw = try readRaw(raw_bytes);
        try std.testing.expectEqualStrings(plot.title, raw.title);
        try std.testing.expectEqualStrings(case.result.plotname, raw.plotname);
        try std.testing.expectEqualStrings(if (case.result.is_complex) "complex" else "real", raw.flags);
        try std.testing.expectEqual(case.result.npoints, raw.points);
        try expectStrings(case.result.varnames, raw.names[0..raw.columns]);
        try expectStrings(case.raw_types, raw.types[0..raw.columns]);
        try expectSameBits(case.result.data, raw.values[0..raw.count]);
    }
}
