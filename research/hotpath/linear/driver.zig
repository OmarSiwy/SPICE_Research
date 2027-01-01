//! The `linear` hot-path audit's driver. Three uses, one process each:
//! `case <description> <analysis> [key=value...]` runs one analysis of a
//! circuit through the spine under a counting allocator and prints its
//! regions, allocations by call site and page faults; `kernels <description>
//! [name...]` times the linear solver's bodies on that circuit's Jacobian
//! pattern (`kernels.zig`); `pattern <description> <file>` writes that pattern
//! for the variants' driver (`variants_main.zig`). Text out, one record a line, tab-separated.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const run = @import("run");
const bottleneck = @import("bottleneck");
const description = @import("description.zig");
const kernels = @import("kernels.zig");
const Counting = @import("counting.zig").Counting;
const Circuit = core.circuit.Circuit;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len < 3) return error.Usage;
    const text = try std.Io.Dir.cwd().readFileAlloc(io, arguments[2], arena, .limited(1 << 30));
    const census = try description.count(text);
    const parsed = try description.parse(arena, text, census);
    var circuit = try description.build(gpa, parsed, census);
    defer circuit.deinit();
    if (std.mem.eql(u8, arguments[1], "pattern")) return kernels.dump(gpa, io, &circuit, arguments[3]);
    if (std.mem.eql(u8, arguments[1], "kernels")) return kernels.run(gpa, io, &circuit, arguments[3..]);
    if (!std.mem.eql(u8, arguments[1], "case")) return error.Usage;
    try runCase(gpa, io, arena, &circuit, parsed, arguments[3..]);
}

// ---- private ----

/// The knobs of a case, `key=value`; what an analysis does not use is ignored.
const Knobs = struct {
    workers: u32 = 1,
    repeats: u32 = 1,
    /// Nodes in description order (unknown indices).
    output: u32 = 0,
    source: u32 = 0,
    source2: u32 = 1,
    points: u32 = 20,
    start: f64 = 1e6,
    stop: f64 = 1e9,
    step: f64 = 0.01,
    period: f64 = 1e-9,
    steps: u32 = 100,
    harmonics: u16 = 8,
    alternating: u32 = 0,
    sites: u32 = 0,
};

fn runCase(gpa: Allocator, io: std.Io, arena: Allocator, circuit: *const Circuit, parsed: description.Parsed, arguments: []const []const u8) !void {
    var knobs: Knobs = .{};
    var overrides: run.Session = undefined;
    overrides.overrides = .{};
    for (arguments[1..]) |argument| if (!set(&knobs, argument) and !pin(&overrides.overrides, argument)) return error.Usage;
    var session = try sessionOf(arena, circuit, parsed, arguments[0], knobs);
    session.overrides = overrides.overrides;
    var pool: exec.Pool = try .init(gpa, io, knobs.workers);
    defer pool.deinit(gpa);
    for (0..knobs.repeats) |repeat| {
        var counting: Counting = .{ .backing = gpa };
        const counted = counting.allocator();
        var results: std.heap.ArenaAllocator = .init(counted);
        defer results.deinit();
        const rows = bottleneck.ledgerRows(session);
        var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), rows);
        defer ledger.deinit(gpa);
        const before = std.posix.getrusage(0);
        const started: std.Io.Timestamp = .now(io, .awake);
        const report = try run.run(counted, results.allocator(), io, &pool, &ledger, session);
        const nanoseconds: i64 = @intCast(started.durationTo(.now(io, .awake)).nanoseconds);
        const after = std.posix.getrusage(0);
        const steps = report.steps[0];
        const result = report.results[0];
        std.debug.print("run\t{d}\t{s}\tns\t{d}\tstatus\t{t}\tpoints\t{d}\tcolumns\t{d}\tsteps\t{d}\trejected\t{d}\titerations\t{d}\tunknowns\t{d}\tminflt\t{d}\tmaxrss_kb\t{d}\tuser_us\t{d}\tsys_us\t{d}\n", .{
            repeat,                       arguments[0], nanoseconds,                                                                             report.statuses[0],                                                                      result.npoints, result.varnames.len, steps.accepted, steps.rejected, steps.iterations, circuit.unknown_count,
            after.minflt - before.minflt, after.maxrss, (after.utime.sec - before.utime.sec) * 1_000_000 + after.utime.usec - before.utime.usec, (after.stime.sec - before.stime.sec) * 1_000_000 + after.stime.usec - before.stime.usec,
        });
        std.debug.print("krylov\t{any}\n", .{report.krylov[0]});
        for (report.continuation) |record| std.debug.print("continuation\t{any}\t{any}\n", .{ record.converged_on, record.iterations });
        for (report.refusals) |refusal| if (refusal) |why| std.debug.print("refusal\t{any}\n", .{why});
        std.debug.print("alloc\tcalls\t{d}\tresizes\t{d}\tbytes\t{d}\tpeak\t{d}\n", .{ counting.calls.load(.monotonic), counting.resizes.load(.monotonic), counting.bytes.load(.monotonic), counting.peak.load(.monotonic) });
        if (knobs.sites > 0) counting.report(knobs.sites);
        for (std.enums.values(probe.Region)) |region| {
            var sum: probe.Totals = .{};
            for (0..rows) |row| {
                const totals = ledger.totals(.from(row), region);
                sum.calls += totals.calls;
                sum.items += totals.items;
                sum.nanoseconds += totals.nanoseconds;
            }
            if (sum.calls > 0) std.debug.print("region\t{t}\t{d}\t{d}\t{d}\n", .{ region, sum.calls, sum.items, sum.nanoseconds });
        }
        var hash: std.hash.Wyhash = .init(0);
        hash.update(std.mem.sliceAsBytes(result.data));
        std.debug.print("answer\t{x}\n", .{hash.final()});
    }
}

fn set(knobs: *Knobs, argument: []const u8) bool {
    inline for (@typeInfo(Knobs).@"struct".field_names) |name| {
        if (std.mem.startsWith(u8, argument, name ++ "=")) {
            const text = argument[name.len + 1 ..];
            const Field = @FieldType(Knobs, name);
            @field(knobs, name) = switch (@typeInfo(Field)) {
                .float => std.fmt.parseFloat(Field, text) catch return false,
                else => std.fmt.parseInt(Field, text, 10) catch return false,
            };
            return true;
        }
    }
    return false;
}

fn pin(overrides: anytype, argument: []const u8) bool {
    const Overrides = @TypeOf(overrides.*);
    inline for (@typeInfo(Overrides).@"struct".field_names) |name| {
        const Value = @typeInfo(@FieldType(Overrides, name)).optional.child;
        if (@typeInfo(Value) == .@"enum" and std.mem.startsWith(u8, argument, name ++ "=")) {
            @field(overrides, name) = std.meta.stringToEnum(Value, argument[name.len + 1 ..]) orelse return false;
            return true;
        }
    }
    return false;
}

fn Row(comptime field: []const u8) type {
    return @typeInfo(@FieldType(run.Parameters, field)).pointer.child;
}

fn sessionOf(arena: Allocator, circuit: *const Circuit, parsed: description.Parsed, analysis: []const u8, knobs: Knobs) !run.Session {
    var parameters: run.Parameters = undefined;
    inline for (@typeInfo(run.Parameters).@"struct".field_names) |field| @field(parameters, field) = &.{};
    parameters.op = try arena.dupe(Row("op"), &.{.{}});
    parameters.pss = try arena.dupe(Row("pss"), &.{.{ .period = knobs.period, .steps = knobs.steps, .harmonics = knobs.harmonics }});
    const sweep = .{ .points = knobs.points, .start = knobs.start, .stop = knobs.stop };
    const Sweep = @FieldType(Row("ac"), "sweep");
    const decades: Sweep = .{ .points = sweep.points, .start = sweep.start, .stop = sweep.stop };
    var tag: u16 = undefined;
    const eql = std.mem.eql;
    if (eql(u8, analysis, "given")) {
        tag = switch (parsed.analysis) {
            .op => run.tagOf("op"),
            .tran => |row| tag: {
                parameters.tran = try arena.dupe(Row("tran"), &.{.{ .end = row.end, .print_step = row.print_step }});
                break :tag run.tagOf("tran");
            },
            .dc => |row| tag: {
                parameters.dc = try arena.dupe(Row("dc"), &.{.{ .swept = .{ .source = .from(row.source) }, .start = row.start, .stop = row.stop, .step = row.step }});
                break :tag run.tagOf("dc");
            },
            .ac => |row| tag: {
                parameters.ac = try arena.dupe(Row("ac"), &.{.{ .drives = try arena.dupe(std.meta.Child(@FieldType(Row("ac"), "drives")), &.{.{ .source = .from(row.source) }}), .sweep = .{ .points = row.per_decade, .start = row.start, .stop = row.stop } }});
                break :tag run.tagOf("ac");
            },
        };
    } else if (eql(u8, analysis, "tran")) {
        parameters.tran = try arena.dupe(Row("tran"), &.{.{ .end = knobs.stop, .print_step = knobs.step }});
        tag = run.tagOf("tran");
    } else if (eql(u8, analysis, "dc")) {
        parameters.dc = try arena.dupe(Row("dc"), &.{.{ .swept = .{ .source = .from(knobs.source) }, .start = knobs.start, .stop = knobs.stop, .step = knobs.step }});
        tag = run.tagOf("dc");
    } else if (eql(u8, analysis, "ac")) {
        parameters.ac = try arena.dupe(Row("ac"), &.{.{ .drives = try arena.dupe(std.meta.Child(@FieldType(Row("ac"), "drives")), &.{.{ .source = .from(knobs.source) }}), .sweep = decades }});
        tag = run.tagOf("ac");
    } else if (eql(u8, analysis, "noise")) {
        parameters.noise = try arena.dupe(Row("noise"), &.{.{ .output = .from(knobs.output), .source = .from(knobs.source), .sweep = decades }});
        tag = run.tagOf("noise");
    } else if (eql(u8, analysis, "sp")) {
        parameters.sp = try arena.dupe(Row("sp"), &.{.{ .ports = .{ .from(knobs.source), .from(knobs.source2) }, .sweep = decades }});
        tag = run.tagOf("sp");
    } else if (eql(u8, analysis, "tf")) {
        parameters.tf = try arena.dupe(Row("tf"), &.{.{ .output = .from(knobs.output), .source = .from(knobs.source) }});
        tag = run.tagOf("tf");
    } else if (eql(u8, analysis, "pz")) {
        parameters.pz = try arena.dupe(Row("pz"), &.{.{ .output = .from(knobs.output), .source = .from(knobs.source) }});
        tag = run.tagOf("pz");
    } else if (eql(u8, analysis, "sens")) {
        parameters.sens = try arena.dupe(Row("sens"), &.{.{ .output = .from(knobs.output), .alternating = if (knobs.alternating != 0) .{ .source = .from(knobs.source), .sweep = decades } else null }});
        tag = run.tagOf("sens");
    } else if (eql(u8, analysis, "pss")) {
        tag = run.tagOf("pss");
    } else if (eql(u8, analysis, "pac")) {
        parameters.pac = try arena.dupe(Row("pac"), &.{.{ .source = .from(knobs.source), .sweep = decades }});
        tag = run.tagOf("pac");
    } else if (eql(u8, analysis, "pnoise")) {
        parameters.pnoise = try arena.dupe(Row("pnoise"), &.{.{ .output = .from(knobs.output), .sweep = decades }});
        tag = run.tagOf("pnoise");
    } else return error.UnknownAnalysis;
    const queries = try arena.dupe(core.Query, &.{.{ .analysis = tag, .params = 0 }});
    return .{ .circuit = circuit, .queries = queries, .parameters = parameters, .machine = &bottleneck.machine };
}
