//! The bench entry: the registered cases in; one TSV row per region of each
//! case on standard output, for a script to diff between commits, and a
//! table per case on standard error, for a person. `-Dcase=<name>` runs one
//! case. `build.zig` builds this program from the graph's bench instance,
//! always `ReleaseFast` with the probe in; the comptime block below fails
//! the build of any other wiring.
//! Cites: build brief 4.11 ("One command"); docs/BENCH.md.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`: `zig build bench [-Dcase=<name>]`.

const std = @import("std");
const builtin = @import("builtin");
const probe = @import("probe");
const exec = @import("exec");
const cases = @import("cases");
const bottleneck = @import("bottleneck");
const options = @import("bench_options");

/// Where the two texts go.
const Writers = struct { tsv: *std.Io.Writer, table: *std.Io.Writer };

comptime {
    // A bench without the probe records nothing, and a Debug build times its safety checks.
    std.debug.assert(probe.enabled);
    std.debug.assert(builtin.mode == .fast);
}

/// Runs every case, or the one `-Dcase` names, and writes the TSV and the table.
/// Errors: `UnknownCase` when `-Dcase` names no case; the spine's and the writers'.
pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    if (options.case) |wanted| if (!registered(wanted)) {
        std.debug.print("bench: no case named '{s}'; the cases are:", .{wanted});
        for (cases.entries) |entry| std.debug.print(" {s}", .{entry.name});
        std.debug.print("\n", .{});
        return error.UnknownCase;
    };

    const workers: u32 = @intCast(@max(1, std.Thread.getCpuCount() catch 1));
    var single: exec.Pool = try .init(gpa, io, 1);
    defer single.deinit(gpa);
    var all: exec.Pool = try .init(gpa, io, workers);
    defer all.deinit(gpa);
    var tsv_buffer: [4096]u8 = undefined;
    var tsv_file = std.Io.File.stdout().writer(io, &tsv_buffer);
    const tsv = &tsv_file.interface;
    var table_buffer: [4096]u8 = undefined;
    var table_file = std.Io.File.stderr().writer(io, &table_buffer);
    const table = &table_file.interface;

    try table.print("bench: {d} workers, {t} build, machine file: {s}; {d} warm-up and {d} timed runs per case\n\n", .{
        workers, builtin.mode, bottleneck.machine.host.name, bottleneck.warm_ups, bottleneck.repeats,
    });
    try table.flush();
    try bottleneck.report.writeTsvHeader(tsv);
    const writers: Writers = .{ .tsv = tsv, .table = table };
    const pools: bottleneck.Pools = .{ .single = &single, .all = &all };
    inline for (comptime std.enums.values(cases.Tag)) |tag| {
        const name = cases.entries[@backingInt(tag)].name;
        const wanted = if (options.case) |only| std.mem.eql(u8, only, name) else true;
        if (wanted) try runCase(tag, gpa, io, pools, writers);
    }
}

// ---- private ----

/// Measures the case behind `tag` and writes its TSV rows and its table.
fn runCase(comptime tag: cases.Tag, gpa: std.mem.Allocator, io: std.Io, pools: bottleneck.Pools, writers: Writers) !void {
    const entry = cases.entries[@backingInt(tag)];
    const measurement = try bottleneck.measure(cases.Module(tag), gpa, io, pools, &bottleneck.machine);
    const summary = bottleneck.report.summarize(measurement);
    const case: bottleneck.report.Case = .{
        .name = entry.name,
        .row = entry.row,
        .size = entry.size,
        .expected = entry.expected_binding,
        .evidence = entry.evidence,
        .status = entry.status,
    };
    try bottleneck.report.writeTsv(writers.tsv, case, summary);
    try writers.tsv.flush();
    try bottleneck.report.writeTable(writers.table, case, measurement, summary);
    try writers.table.flush();
}

/// Whether a case is named `wanted`.
fn registered(wanted: []const u8) bool {
    for (cases.entries) |entry| if (std.mem.eql(u8, entry.name, wanted)) return true;
    return false;
}
