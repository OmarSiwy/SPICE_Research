//! The core's side of the comparison with ngspice: one circuit description
//! that `compare.py` wrote (the same description it writes the ngspice deck
//! from) in; the times of one process, its counts and its answers out, as
//! text `compare.py` reads. The circuit is built through the core's public
//! builder and run through the spine (`run.run`) on this host's machine
//! file, as the bench runs a case, so the planner chooses as it would for a
//! caller. Nothing of the core is changed or bypassed.
//!
//! Usage: `vs-driver <description> <answers> workers=<n> repeats=<n> [<plan field>=<value>...] [accuracy.<option>=<number>...] [published=updated|linearised]`,
//! a plan field pinned as `zig build bench` pins one (`initialiser=continuation`),
//! an option of `core.Accuracy` set by its name (`accuracy.itl1=200`), the
//! point a transient publishes named (docs/DECISIONS.md SC7).
//! The first run of the process is cold (`run_ns` lists every run in order).
//!
//! The description is `description.zig`'s, which states its lines.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const probe = @import("probe");
const run = @import("run");
const bottleneck = @import("bottleneck");
const description = @import("description.zig");
const Circuit = core.circuit.Circuit;

/// The most runs one process may time.
const repeats_max = 64;
/// The most rows of a session's ledger: one query and its prerequisites.
const rows_max = 8;
/// One process's measurement.
const Timed = struct {
    parse_ns: u64,
    build_ns: u64,
    run_ns: [repeats_max]u64,
    repeats: u32,
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len < 5) return error.Usage;
    const workers = try std.fmt.parseInt(u32, valueOf(arguments[3], "workers=") orelse return error.Usage, 10);
    const repeats = try std.fmt.parseInt(u32, valueOf(arguments[4], "repeats=") orelse return error.Usage, 10);
    if (workers == 0 or repeats == 0 or repeats > repeats_max) return error.Usage;

    const text = try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], arena, .limited(1 << 30));
    var timed: Timed = .{ .parse_ns = 0, .build_ns = 0, .run_ns = @splat(0), .repeats = repeats };

    // Parse: the description into plain data. Build: the circuit through the core's builder.
    const parse_start: std.Io.Timestamp = .now(io, .awake);
    const parsed = try description.parse(arena, text);
    const built: std.Io.Timestamp = .now(io, .awake);
    timed.parse_ns = elapsed(parse_start, built);
    var circuit = try description.build(gpa, parsed);
    defer circuit.deinit();
    timed.build_ns = elapsed(built, .now(io, .awake));
    const analysis = parsed.analysis;

    var pool: exec.Pool = try .init(gpa, io, workers);
    defer pool.deinit(gpa);
    var session = try sessionOf(arena, &circuit, analysis, parsed.nodesets);
    for (arguments[5..]) |argument| {
        if (!pin(&session.overrides, argument) and !try option(&session.accuracy, argument) and !try publish(arena, &session, argument)) return error.Usage;
    }

    var last: ?run.Report = null;
    var regions: [probe.region_count]probe.Totals = undefined;
    // Per row of the session (the query, then the prerequisites it names): the
    // nanoseconds of every region together and the evaluations, of the first run.
    var rows: [rows_max][2]u64 = @splat(.{ 0, 0 });
    var runs_arena: std.heap.ArenaAllocator = .init(gpa);
    defer runs_arena.deinit();
    for (0..repeats) |repeat| {
        _ = runs_arena.reset(.retain_capacity);
        var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), bottleneck.ledgerRows(session));
        defer ledger.deinit(gpa);
        const started: std.Io.Timestamp = .now(io, .awake);
        const report = try run.run(gpa, runs_arena.allocator(), io, &pool, &ledger, session);
        timed.run_ns[repeat] = elapsed(started, .now(io, .awake));
        if (repeat == 0) regions = sumRegions(&ledger, bottleneck.ledgerRows(session), &rows);
        if (repeat + 1 == repeats) last = report;
    }

    var buffer: [1 << 16]u8 = undefined;
    var file = try std.Io.Dir.cwd().createFile(io, arguments[2], .{});
    defer file.close(io);
    var writer = file.writer(io, &buffer);
    try writeAnswers(&writer.interface, &circuit, timed, last.?, &regions, parsed.watched, workers);
    if (probe.enabled) for (rows[0..bottleneck.ledgerRows(session)], 0..) |row, index| {
        try writer.interface.print("ledger_row {d} {d} {d}\n", .{ index, row[0], row[1] });
    };
    try writer.interface.flush();
}

// ---- private ----

/// Pins the plan field `argument` names (`<field>=<value>`, any enum or
/// count of `plan.Overrides`, as `zig build bench` pins one); false when it names none.
fn pin(overrides: anytype, argument: []const u8) bool {
    const Overrides = @TypeOf(overrides.*);
    inline for (@typeInfo(Overrides).@"struct".field_names) |name| {
        const Value = @typeInfo(@FieldType(Overrides, name)).optional.child;
        if (Value == u32 and std.mem.startsWith(u8, argument, name ++ "=")) {
            @field(overrides, name) = std.fmt.parseInt(u32, argument[name.len + 1 ..], 10) catch return false;
            return true;
        }
        if (@typeInfo(Value) == .@"enum" and std.mem.startsWith(u8, argument, name ++ "=")) {
            @field(overrides, name) = std.meta.stringToEnum(Value, argument[name.len + 1 ..]) orelse return false;
            return true;
        }
    }
    return false;
}

/// Sets the option of `core.Accuracy` that `argument` names
/// (`accuracy.<option>=<number>`); false when it names none.
fn option(accuracy: *core.Accuracy, argument: []const u8) !bool {
    const value = valueOf(argument, "accuracy.") orelse return false;
    inline for (@typeInfo(core.Accuracy).@"struct".field_names) |name| {
        if (std.mem.startsWith(u8, value, name ++ "=")) {
            const text = value[name.len + 1 ..];
            @field(accuracy, name) = switch (@typeInfo(@FieldType(core.Accuracy, name))) {
                .float => try std.fmt.parseFloat(f64, text),
                .int => try std.fmt.parseInt(@FieldType(core.Accuracy, name), text, 10),
                else => return false,
            };
            return true;
        }
    }
    return false;
}

/// Asks the session's transient for the point `argument` names
/// (`published=<point>`); false when it names none or there is no transient.
fn publish(arena: Allocator, session: *run.Session, argument: []const u8) !bool {
    const name = valueOf(argument, "published=") orelse return false;
    const Row = @typeInfo(@TypeOf(session.parameters.tran)).pointer.child;
    const rows = try arena.dupe(Row, session.parameters.tran);
    for (rows) |*row| row.published = std.meta.stringToEnum(@typeInfo(@TypeOf(row.published)).optional.child, name) orelse return false;
    session.parameters.tran = rows;
    return rows.len > 0;
}

fn valueOf(argument: []const u8, key: []const u8) ?[]const u8 {
    return if (std.mem.startsWith(u8, argument, key)) argument[key.len..] else null;
}

fn elapsed(from: std.Io.Timestamp, to: std.Io.Timestamp) u64 {
    const nanoseconds = from.durationTo(to).nanoseconds;
    assert(nanoseconds >= 0);
    return @intCast(nanoseconds);
}

/// The session of one query of `analysis` on `circuit`, as the bench asks one:
/// row 0 of the `op` table is the circuit as built with its nodesets, the start of a transient
/// and the linearisation of an AC sweep, as ngspice's own `tran` and `ac` do.
fn sessionOf(arena: Allocator, circuit: *const Circuit, analysis: description.Analysis, nodesets: []const description.Nodeset) !run.Session {
    var parameters: run.Parameters = undefined;
    inline for (@typeInfo(run.Parameters).@"struct".field_names) |field| @field(parameters, field) = &.{};
    parameters.op = try arena.dupe(@typeInfo(@TypeOf(parameters.op)).pointer.child, &.{.{ .nodesets = nodesets }});
    const tag: u16 = switch (analysis) {
        .op => run.tagOf("op"),
        .tran => |row| tag: {
            parameters.tran = try arena.dupe(@typeInfo(@TypeOf(parameters.tran)).pointer.child, &.{.{ .end = row.end, .print_step = row.print_step, .step_max = row.step_max }});
            break :tag run.tagOf("tran");
        },
        .dc => |row| tag: {
            parameters.dc = try arena.dupe(@typeInfo(@TypeOf(parameters.dc)).pointer.child, &.{.{ .swept = .{ .source = .from(row.source) }, .start = row.start, .stop = row.stop, .step = row.step }});
            break :tag run.tagOf("dc");
        },
        .ac => |row| tag: {
            parameters.ac = try arena.dupe(@typeInfo(@TypeOf(parameters.ac)).pointer.child, &.{.{ .source = .from(row.source), .sweep = .{ .scale = .decade, .points = row.per_decade, .start = row.start, .stop = row.stop } }});
            break :tag run.tagOf("ac");
        },
    };
    const queries = try arena.dupe(core.Query, &.{.{ .analysis = tag, .params = 0 }});
    return .{ .circuit = circuit, .queries = queries, .parameters = parameters, .machine = &bottleneck.machine };
}

/// Every region's calls, items and nanoseconds over every row of the ledger,
/// and per row its nanoseconds and its evaluations (`per_row`).
fn sumRegions(ledger: *probe.Ledger, rows: u32, per_row: *[rows_max][2]u64) [probe.region_count]probe.Totals {
    assert(rows <= rows_max);
    var sums: [probe.region_count]probe.Totals = @splat(.{});
    for (0..rows) |row| for (std.enums.values(probe.Region), &sums) |region, *sum| {
        const totals = ledger.totals(.from(row), region);
        sum.calls += totals.calls;
        sum.items += totals.items;
        sum.nanoseconds += totals.nanoseconds;
        per_row[row][0] += totals.nanoseconds;
        if (region == .evaluate) per_row[row][1] += totals.items;
    };
    return sums;
}

fn writeAnswers(
    writer: *std.Io.Writer,
    circuit: *const Circuit,
    timed: Timed,
    report: run.Report,
    regions: *const [probe.region_count]probe.Totals,
    watched: []const []const u8,
    workers: u32,
) !void {
    try writer.print("workers {d}\nprobe {}\nunknowns {d}\nparse_ns {d}\nbuild_ns {d}\nrun_ns", .{ workers, probe.enabled, circuit.unknown_count, timed.parse_ns, timed.build_ns });
    for (timed.run_ns[0..timed.repeats]) |nanoseconds| try writer.print(" {d}", .{nanoseconds});
    try writer.print("\nstatus {t}\n", .{report.statuses[0]});
    try writer.print("iterations", .{});
    for (report.iterations) |iterations| try writer.print(" {d}", .{iterations});
    const steps = report.steps[0];
    try writer.print("\nsteps accepted {d} rejected {d} iterations {d} factors {d} rounds {d} moves {d}\n", .{ steps.accepted, steps.rejected, steps.iterations, steps.factors, steps.rounds, steps.moves });
    for (report.continuation) |record| {
        try writer.print("continuation {?t}", .{record.converged_on});
        for (std.enums.values(@TypeOf(record.iterations).Key)) |rung| try writer.print(" {t}={d}", .{ rung, record.iterations.get(rung) });
        try writer.print("\n", .{});
    }
    if (probe.enabled) for (std.enums.values(probe.Region), regions) |region, totals| {
        try writer.print("region {t} {d} {d} {d}\n", .{ region, totals.calls, totals.items, totals.nanoseconds });
    };
    try report.evaluations.print(writer, "");
    try writer.print("plan\n", .{});
    try report.plans[0].?.print(writer);
    const result = report.results[0];
    const parts: usize = if (result.is_complex) 2 else 1;
    const stride = result.varnames.len * parts;
    try writer.print("result points {d} complex {}\n", .{ result.npoints, result.is_complex });
    // An operating point writes every column; a sweep its scale and the watched nodes.
    var buffer: [description.watched_max + 1]usize = undefined;
    var columns: std.ArrayList(usize) = .initBuffer(&buffer);
    if (watched.len == 0 or result.varnames.len == circuit.unknown_count) {
        for (0..result.varnames.len) |index| if (index < buffer.len) columns.appendAssumeCapacity(index);
        if (result.varnames.len > buffer.len) {
            // Too many to list one by one: every column, in order.
            try writer.print("columns all", .{});
            for (result.varnames) |name| try writer.print(" {s}", .{name});
            try writer.print("\n", .{});
            for (0..result.npoints) |point| {
                try writer.print("row", .{});
                for (result.data[point * stride ..][0..stride]) |value| try writer.print(" {e}", .{value});
                try writer.print("\n", .{});
            }
            return;
        }
    } else {
        columns.appendAssumeCapacity(0);
        for (watched) |name| {
            var wanted: [80]u8 = undefined;
            const label = try std.fmt.bufPrint(&wanted, "v({s})", .{name});
            for (result.varnames, 0..) |varname, index| {
                if (std.mem.eql(u8, varname, label)) break columns.appendAssumeCapacity(index);
            } else return error.UnknownWatched;
        }
    }
    try writer.print("columns", .{});
    for (columns.items) |index| try writer.print(" {s}", .{result.varnames[index]});
    try writer.print("\n", .{});
    for (0..result.npoints) |point| {
        const row = result.data[point * stride ..][0..stride];
        try writer.print("row", .{});
        for (columns.items) |index| for (row[index * parts ..][0..parts]) |value| try writer.print(" {e}", .{value});
        try writer.print("\n", .{});
    }
    assert(columns.items.len >= 1);
}
