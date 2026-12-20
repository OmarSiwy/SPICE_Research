//! The bench entry: the registered cases in; one TSV row per region of each
//! case on standard output, for a script to diff between commits, and a
//! table per case on standard error, for a person. `-Dcase=<name>` runs one
//! case. `build.zig` builds this program from the graph's bench instance,
//! always `ReleaseFast` with the probe in; the comptime block below fails
//! the build of any other wiring. A runnable case with a lane that does not
//! complete fails the run with `error.IncompleteCase`, after every case has
//! written its report; a known-gap case may fail its lanes.
//! Cites: build brief 4.11 ("One command"); docs/BENCH.md.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`: `zig build bench [-Dcase=<name>] [-- <case>... workers=<n> width=<w>]`.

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
/// Errors: `UnknownCase` when `-Dcase` or an argument names no case;
/// `InvalidWorkers` when `workers=` is not a positive integer; `InvalidWidth`
/// when `width=` names no `exec.Width`; `InvalidPin` when a pin names no
/// value of its plan field; `IncompleteCase`
/// when a runnable case has a lane that did not complete; the spine's and the writers'.
pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    // Arguments after `--` choose at run time, so one build of the bench
    // serves every case: case names, `workers=<n>` for the full pool's size
    // (default: the cores the process may use), `width=w1|w2|w4|w8` to
    // pin the lane width, and `linear=`, `preconditioner=`, `ordering=` or
    // `solve_form=` with a value of that plan field to pin it.
    var chosen: std.ArrayList([]const u8) = .empty;
    var workers: u32 = @intCast(@max(1, std.Thread.getCpuCount() catch 1));
    var overrides = bottleneck.pins;
    for ((try init.minimal.args.toSlice(init.arena.allocator()))[1..]) |argument| {
        if (std.mem.startsWith(u8, argument, "workers=")) {
            workers = std.fmt.parseInt(u32, argument["workers=".len..], 10) catch return error.InvalidWorkers;
            if (workers == 0) return error.InvalidWorkers;
        } else if (std.mem.startsWith(u8, argument, "width=")) {
            overrides.lane_width = std.meta.stringToEnum(exec.Width, argument["width=".len..]) orelse return error.InvalidWidth;
        } else if (try pinned(&overrides, argument)) {
            // A pin of the linear solver, its preconditioner's float, the ordering or the solve form.
        } else if (registered(argument)) {
            try chosen.append(init.arena.allocator(), argument);
        } else return unknown(argument);
    }
    if (options.case) |wanted| if (!registered(wanted)) return unknown(wanted);

    var single: exec.Pool = try .init(gpa, io, 1);
    defer single.deinit(gpa);
    var all: exec.Pool = try .init(gpa, io, workers);
    defer all.deinit(gpa);
    // A worker spins about as long as waking a sleeping one costs on this host.
    if (bottleneck.machine.host.pool_wake_microseconds) |wake| all.spin_nanoseconds = @intFromFloat(wake.value * std.time.ns_per_us);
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
    var incomplete: u32 = 0;
    inline for (comptime std.enums.values(cases.Tag)) |tag| {
        const name = cases.entries[@backingInt(tag)].name;
        const built = if (options.case) |only| std.mem.eql(u8, only, name) else true;
        const wanted = built and (chosen.items.len == 0 or named(chosen.items, name));
        if (wanted and !try runCase(tag, gpa, io, pools, writers, overrides)) {
            std.debug.print("bench: case '{s}' is runnable and a lane did not complete\n", .{name});
            incomplete += 1;
        }
    }
    if (incomplete > 0) return error.IncompleteCase;
}

// ---- private ----

/// Pins the plan field `argument` names (`<field>=<value>`, one of
/// `linear`, `preconditioner`, `ordering`, `solve_form`); false when it
/// names none of them. `InvalidPin` when the value is no value of the field.
fn pinned(overrides: *@TypeOf(bottleneck.pins), argument: []const u8) error{InvalidPin}!bool {
    inline for (.{ "linear", "preconditioner", "ordering", "solve_form" }) |field| {
        if (std.mem.startsWith(u8, argument, field ++ "=")) {
            const Value = @typeInfo(@FieldType(@TypeOf(bottleneck.pins), field)).optional.child;
            @field(overrides, field) = std.meta.stringToEnum(Value, argument[field.len + 1 ..]) orelse return error.InvalidPin;
            return true;
        }
    }
    return false;
}

/// Measures the case behind `tag` and writes its TSV rows and its table.
/// Returns false when the case is runnable and a lane did not complete.
fn runCase(comptime tag: cases.Tag, gpa: std.mem.Allocator, io: std.Io, pools: bottleneck.Pools, writers: Writers, overrides: @TypeOf(bottleneck.pins)) !bool {
    const entry = cases.entries[@backingInt(tag)];
    const measurement = try bottleneck.measure(cases.Module(tag), gpa, io, pools, &bottleneck.machine, overrides);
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
    return entry.status != .runnable or measurement.outcome.failed == 0;
}

/// Whether a case is named `wanted`.
fn registered(wanted: []const u8) bool {
    for (cases.entries) |entry| if (std.mem.eql(u8, entry.name, wanted)) return true;
    return false;
}

/// Whether `names` holds `name`.
fn named(names: []const []const u8, name: []const u8) bool {
    for (names) |candidate| if (std.mem.eql(u8, candidate, name)) return true;
    return false;
}

/// Prints the cases there are and refuses `wanted`.
fn unknown(wanted: []const u8) error{UnknownCase} {
    std.debug.print("bench: no case named '{s}'; the cases are:", .{wanted});
    for (cases.entries) |entry| std.debug.print(" {s}", .{entry.name});
    std.debug.print("\n", .{});
    return error.UnknownCase;
}
