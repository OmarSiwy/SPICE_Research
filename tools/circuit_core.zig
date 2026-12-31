//! `circuit-core`: an example of a front end, small on purpose. It reads a
//! plain dump of one circuit, asks the library how long it will take here
//! and how to run it, runs it, and keeps this machine's calibration and the
//! log of runs in a folder of the user's. Everything it knows it learns
//! from `advise` and `run`, which any front end calls on its own circuit.
//! Built ReleaseFast with the probe in: the calibration reads the ledger.
//! Cites: docs/EXTENDING.md ("A front end"); docs/DECISIONS.md FC8, FC9.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`
//! - `pub fn calibrationIn(init: std.process.Init, store: ?[]const u8) !?advise.calibration.Calibration`: this machine's, as `calibrate` saved it.

const std = @import("std");
const Allocator = std.mem.Allocator;
const advise = @import("advise");
const description = @import("description");
const exec = @import("exec");
const forecast = @import("forecast");
const probe = @import("probe");
const run = @import("run");

const help =
    \\circuit-core estimate <dump> [--json] [pins]
    \\  how long it would take here, and how it would
    \\  run; nothing is simulated
    \\circuit-core run <dump> [out=<file.csv>] [pins]
    \\  runs it that way, and logs the time it took
    \\circuit-core calibrate
    \\  measures this machine and its graphics card, once;
    \\  estimates rest on it, and without it no card is
    \\  ever chosen
    \\
    \\Pins choose for the planner: threads=1,
    \\  evaluate=cpu, linear=dense_lu, lane_width=w4,
    \\  options as accuracy.reltol=1e-4, and
    \\  published=updated|linearised, which point of
    \\  each time step the result holds.
    \\For less error, halve the longest step, the third
    \\  number of a dump's tran line and the fourth of
    \\  SPICE's: 0.4 of the error for 1.6 times the
    \\  work, on every kind of circuit. On memories and
    \\  power circuits accuracy.trtol=1 is cheaper; on
    \\  most others it does nothing.
    \\store=<folder> keeps the calibration and the log
    \\  elsewhere than ~/.local/share/circuit-core.
    \\
    \\A SPICE netlist goes to circuit-spice
    \\(docs/frontend/README.md). A front end of your own
    \\builds circuits through the library
    \\(docs/EXTENDING.md). <dump> is a plain list of a
    \\circuit's elements, for tests and tools
    \\(src/description.zig).
    \\
;

/// The most bytes read of a dump, a calibration or a log.
const file_max = 1 << 30;

/// The two files of the store.
const calibration_name = "calibration.zon";
const log_name = "runs.log";

/// The arguments after the command, sorted by what they are for.
const Arguments = struct {
    dump: ?[]const u8 = null,
    json: bool = false,
    out: ?[]const u8 = null,
    store: ?[]const u8 = null,
    commit: []const u8 = "unknown",
    /// What the session is asked beyond the dump: its pins and options.
    rest: []const []const u8 = &.{},
};

/// Runs the command its first argument names. Errors: `InvalidArgument`,
/// said on standard error first; the files' and the library's.
pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const words = try init.minimal.args.toSlice(arena);
    var buffer: [4096]u8 = undefined;
    var output = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const writer = &output.interface;
    const command = if (words.len > 1) words[1] else "help";
    if (std.mem.eql(u8, command, "help") or std.mem.eql(u8, command, "--help")) {
        try writer.writeAll(help);
        return writer.flush();
    }
    const arguments = try sort(arena, words[2..]);
    const store = arguments.store orelse try storeOf(init) orelse {
        std.debug.print("no home folder to keep the calibration in; name one with store=<folder>\n", .{});
        return error.InvalidArgument;
    };
    if (std.mem.eql(u8, command, "calibrate")) {
        try calibrate(init, arguments, store, writer);
    } else if (std.mem.eql(u8, command, "estimate")) {
        try simulate(init, arguments, store, writer, .estimate);
    } else if (std.mem.eql(u8, command, "run")) {
        try simulate(init, arguments, store, writer, .run);
    } else {
        std.debug.print("circuit-core has no command '{s}'; see circuit-core help\n", .{command});
        return error.InvalidArgument;
    }
    try writer.flush();
}

/// The calibration that `calibrate` saved in the folder `store`, or in the
/// user's own for null; null where there is none, or none that this version
/// reads, which it says on standard error. It lives as long as the process.
pub fn calibrationIn(init: std.process.Init, store: ?[]const u8) !?advise.calibration.Calibration {
    const text = try readStored(init, store orelse try storeOf(init) orelse return null, calibration_name) orelse return null;
    return advise.calibration.parse(init.gpa, init.arena.allocator(), text) catch |err| switch (err) {
        error.OutOfMemory => return err,
        error.ParseZon, error.InvalidMachine => {
            std.debug.print("the saved calibration is of another version and is left aside; circuit-core calibrate measures this machine again\n", .{});
            return null;
        },
    };
}

// ---- private ----

/// Sorts the words after the command by what they set.
fn sort(arena: Allocator, words: []const [:0]const u8) !Arguments {
    var arguments: Arguments = .{};
    var rest: std.ArrayList([]const u8) = .empty;
    for (words) |word| {
        if (std.mem.eql(u8, word, "--json")) {
            arguments.json = true;
        } else if (valueOf(word, "out=")) |path| {
            arguments.out = path;
        } else if (valueOf(word, "store=")) |path| {
            arguments.store = path;
        } else if (valueOf(word, "commit=")) |commit| {
            arguments.commit = commit;
        } else if (arguments.dump == null and std.mem.findScalar(u8, word, '=') == null) {
            arguments.dump = word;
        } else try rest.append(arena, word);
    }
    arguments.rest = rest.items;
    return arguments;
}

/// The folder of this user's calibration and log.
fn storeOf(init: std.process.Init) !?[]const u8 {
    const arena = init.arena.allocator();
    if (init.environ_map.get("XDG_DATA_HOME")) |base| if (base.len > 0) return try std.fs.path.join(arena, &.{ base, "circuit-core" });
    const home = init.environ_map.get("HOME") orelse init.environ_map.get("USERPROFILE") orelse return null;
    return try std.fs.path.join(arena, &.{ home, ".local", "share", "circuit-core" });
}

/// Says what is wrong with the dump at `path`, and ends with 2: the text is at fault, and not this program.
fn refuse(path: []const u8, fault: description.Fault) noreturn {
    if (fault.line == 0) std.debug.print("{s}: {s}\n", .{ path, fault.why }) else std.debug.print("{s}:{d}: {s}\n", .{ path, fault.line, fault.why });
    std.process.exit(2);
}

/// Measures this machine and saves what it measured.
fn calibrate(init: std.process.Init, arguments: Arguments, store: []const u8, writer: *std.Io.Writer) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    var sizes = advise.calibration.everyday;
    sizes.machine.tool = try arena.print("circuit-core calibrate, commit {s}", .{arguments.commit});
    try writer.writeAll("Measuring this machine. Leave it idle.\n");
    try writer.flush();
    const started: std.Io.Timestamp = .now(io, .awake);
    const measured = try advise.calibration.measure(init.gpa, arena, io, sizes);

    var text: std.Io.Writer.Allocating = .init(arena);
    try advise.calibration.write(measured, &text.writer);
    var folder = try std.Io.Dir.cwd().createDirPathOpen(io, store, .{});
    defer folder.close(io);
    try folder.writeFile(io, .{ .sub_path = calibration_name, .data = text.written() });
    try writer.print("Done in {f}.\n{s}, {d} cores", .{ advise.Duration{ .seconds = since(io, started) }, measured.hardware.cpu, measured.hardware.cores });
    if (measured.card) |card| try writer.print("\n{s}: {f} to start, {d:.2} ms a round. {s}", .{ card.name, advise.Duration{ .seconds = 1e-9 * (card.start + card.run) }, 1e-6 * card.round_least, if (card.backend == advise.untried) "No run is placed on it by itself, for nobody has checked one on an AMD card yet: evaluate=hip asks for it" else "A long transient now runs on it where it is told to end first" }) else try writer.writeAll("\nNo graphics card that runs a transient: none is ever chosen");
    try writer.print("\nSaved in {s}\n", .{store});
}

/// Asks how long the dump's session will take and, for `run`, runs it the
/// way the answer picks and logs the time.
fn simulate(init: std.process.Init, arguments: Arguments, store: []const u8, writer: *std.Io.Writer, what: enum { estimate, run }) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const path = arguments.dump orelse {
        std.debug.print("name a circuit's dump; see circuit-core help\n", .{});
        return error.InvalidArgument;
    };
    var fault: description.Fault = .{};
    const parsed = description.read(arena, try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(file_max)), &fault) catch |failure| {
        if (failure == error.OutOfMemory) return failure;
        refuse(path, fault);
    };
    var circuit = try description.build(gpa, parsed);
    defer circuit.deinit();

    const calibration = try calibrationIn(init, store) orelse advise.borrowed;
    const log = try forecast.history.parse(gpa, arena, try readStored(init, store, log_name) orelse "");
    const known: advise.Known = .{ .calibration = &calibration, .hardware = try advise.hardwareNow(gpa, arena, io), .log = log.records };

    var session = description.sessionOf(arena, &circuit, parsed, &calibration.machine) catch |failure| switch (failure) {
        error.OutOfMemory => return failure,
        error.NoSource => refuse(path, .{ .line = parsed.analysis_line, .why = try arena.print("it sweeps a source that is not there: this dump has {d}, and the first is 0", .{circuit.voltage_sources.volts.len}) }),
    };
    for (arguments.rest) |argument| if (!description.pin(&session.overrides, argument) and !try description.option(&session.accuracy, argument) and !try description.setting(arena, &session, argument)) {
        std.debug.print("'{s}' names no pin, option or setting\n", .{argument});
        return error.InvalidArgument;
    };
    const answer = try advise.ask(gpa, arena, io, session, known);
    if (what == .estimate or !arguments.json) try (if (arguments.json) advise.printJson(&answer, known, writer) else advise.print(&answer, known, writer));
    if (what == .estimate) return;
    const pick = answer.pick() orelse return error.Refused;
    if (!arguments.json) try writer.writeAll("\nRunning.\n");
    try writer.flush();

    // A card that the answer picked, and no pin: the processor stands behind it.
    if (pick.onCard() and session.overrides.evaluate == null) session.otherwise, session.worth = .{ session.overrides, pick.worth };
    session.overrides = pick.pins;
    if (arguments.out) |out| session.destination = .{ .format = .csv, .path = out };
    var pool: exec.Pool = try .init(gpa, io, pick.threads);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, pick.threads, @intCast(pick.queries.len));
    defer ledger.deinit(gpa);
    var memory: run.Memory = .init(gpa, io);
    defer memory.deinit();
    const started: std.Io.Timestamp = .now(io, .awake);
    const report = try run.run(memory.allocator(), arena, io, &pool, &ledger, session);
    const seconds = since(io, started);
    if (report.refusals[0] != null) {
        try writer.writeAll(if (arguments.json) "{\"refused\": \"" else "Refused: ");
        try advise.printRefusal(report.refusals[0], writer);
        try writer.writeAll(if (arguments.json) "\"}\n" else "\n");
        try writer.flush();
        return error.Refused;
    }
    if (report.gave_way) |why| if (!arguments.json) {
        try writer.writeAll("The processor ran it: ");
        try advise.printRefusal(why, writer);
        try writer.writeByte('\n');
    };
    if (advise.record(&answer, pick, session, known, &report, &ledger, seconds)) |record| {
        var line: std.Io.Writer.Allocating = .init(arena);
        try forecast.history.write(record, &line.writer);
        try append(io, store, log_name, line.written());
    }
    if (arguments.json) return runJson(pick, session, &report, &ledger, seconds, writer);
    const inside = pick.seconds.holds(seconds);
    try writer.print("Took {f}: {s} the range,\n  {d:.2} of the middle. Status: {t}\n", .{ advise.Duration{ .seconds = seconds }, if (inside) "inside" else "OUTSIDE", seconds / pick.seconds.middle, report.statuses[0] });
}

/// What a run took beside what it was told, stage by stage, as JSON.
fn runJson(pick: *const advise.Option, session: run.Session, report: *const run.Report, ledger: *const probe.Ledger, seconds: f64, writer: *std.Io.Writer) !void {
    const told = &pick.queries[0];
    const one = &(told.forecast orelse return error.Refused);
    const took = advise.roundsOf(told.extent.?, session.circuit, if (told.plan.what.bypass == .budget) &told.planned.features else null, ledger, .from(0), report.steps[0], report.iterations[0]);
    try std.json.Stringify.value(.{
        .status = report.statuses[0],
        .told_seconds = pick.seconds,
        .taken_seconds = seconds,
        .threads = pick.threads,
        .rounds = took,
        .devices = forecast.sizeOf(.evaluate, &pick.queries[0].planned.features),
        .unknowns = pick.queries[0].planned.features.unknowns,
        .plan = pick.queries[0].plan.what,
        .stages = advise.stagesOf(one, took, ledger, .from(0)),
    }, .{ .whitespace = .indent_2 }, writer);
    try writer.writeByte('\n');
}

/// The stored file `name`, or null when there is none yet.
fn readStored(init: std.process.Init, store: []const u8, name: []const u8) !?[:0]const u8 {
    const arena = init.arena.allocator();
    const path = try std.fs.path.join(arena, &.{ store, name });
    const text = std.Io.Dir.cwd().readFileAlloc(init.io, path, arena, .limited(file_max)) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    return try arena.dupeSentinel(u8, text, 0);
}

/// Adds `line` to the end of the stored file `name`, alone while it does.
fn append(io: std.Io, store: []const u8, name: []const u8, line: []const u8) !void {
    var folder = try std.Io.Dir.cwd().createDirPathOpen(io, store, .{});
    defer folder.close(io);
    var file = try folder.createFile(io, name, .{ .truncate = false, .lock = .exclusive });
    defer file.close(io);
    try file.writePositionalAll(io, line, try file.length(io));
}

fn since(io: std.Io, started: std.Io.Timestamp) f64 {
    return @as(f64, @floatFromInt(started.durationTo(.now(io, .awake)).nanoseconds)) * 1e-9;
}

/// The text after `key` when `word` starts with it.
fn valueOf(word: []const u8, key: []const u8) ?[]const u8 {
    return if (std.mem.startsWith(u8, word, key)) word[key.len..] else null;
}
