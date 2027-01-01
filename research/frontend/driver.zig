//! Times and checks the netlist reader on real decks: a netlist in; the
//! milliseconds of each stage, what the circuit holds, and on request
//! whether it is the circuit of a dump, and the time of its run, out.
//!
//! Usage: `frontend-driver <deck> [workers=<n>] [repeats=<n>] [same=<dump>] [run] [window=<n>] [out=<file.csv>]`
//! `same` builds the dump's circuit (`src/description.zig`) and names the
//! first table in which the two differ; `run` runs the deck and prints how
//! each analysis ended, and into `out` the points of the first, as `circuit-spice`
//! writes them; with `window` so many steps are iterated together, which no deck can ask for.
//!
//! Contents:
//! - `Pinned.prepare(pinned: Pinned, session: *run.Session) void`: how many steps a transient iterates together, where that is said.
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const core = @import("core");
const description = @import("description");
const exec = @import("exec");
const frontend = @import("frontend");
const advise = @import("advise");
const run = @import("run");
const Circuit = core.circuit.Circuit;

/// A window of steps; without one the planner chooses, as for every other way.
const Pinned = struct {
    window: ?u32 = null,

    pub fn prepare(pinned: Pinned, session: *run.Session) void {
        if (pinned.window) |steps| session.overrides = .{ .window = steps, .bypass = .none };
    }
};

pub fn main(init: std.process.Init) !void {
    // The allocator every worker may ask, as a front end would take it.
    const gpa = std.heap.smp_allocator;
    const io = init.io;
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    if (arguments.len < 2) return error.Usage;
    var workers: u32 = 1;
    var repeats: u32 = 1;
    var dump: ?[]const u8 = null;
    var runs = false;
    var pinned: Pinned = .{};
    var into: ?[]const u8 = null;
    for (arguments[2..]) |argument| {
        if (std.mem.cutPrefix(u8, argument, "workers=")) |value| {
            workers = try std.fmt.parseInt(u32, value, 10);
        } else if (std.mem.cutPrefix(u8, argument, "repeats=")) |value| {
            repeats = try std.fmt.parseInt(u32, value, 10);
        } else if (std.mem.cutPrefix(u8, argument, "same=")) |value| {
            dump = value;
        } else if (std.mem.cutPrefix(u8, argument, "window=")) |value| {
            pinned.window = try std.fmt.parseInt(u32, value, 10);
        } else if (std.mem.cutPrefix(u8, argument, "out=")) |value| {
            into = value;
        } else if (std.mem.eql(u8, argument, "run")) {
            runs = true;
        } else return error.Usage;
    }
    var pool: exec.Pool = try .init(gpa, io, workers);
    defer pool.deinit(gpa);
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    const out = &stdout.interface;
    defer out.flush() catch {};

    var best = [2]f64{ std.math.inf(f64), std.math.inf(f64) };
    for (0..repeats) |repeat| {
        var notes: frontend.Notes = .init(gpa);
        defer notes.deinit();
        const start: std.Io.Timestamp = .now(io, .awake);
        var deck = frontend.read(gpa, io, &pool, &notes, arguments[1]) catch |err| return refused(out, &notes, err);
        const walked: std.Io.Timestamp = .now(io, .awake);
        defer deck.deinit();
        var job = deck.build(gpa, &pool, &notes, &advise.borrowed.machine, .{}) catch |err| return refused(out, &notes, err);
        defer job.deinit();
        const built: std.Io.Timestamp = .now(io, .awake);
        for (&best, [2]std.Io.Timestamp{ start, walked }, [2]std.Io.Timestamp{ walked, built }) |*least, from, to| {
            least.* = @min(least.*, @as(f64, @floatFromInt(from.durationTo(to).nanoseconds)) * 1e-6);
        }
        if (repeat + 1 < repeats) continue;
        const circuit = &job.built.circuit;
        var devices: usize = 0;
        for (circuit.batches) |batch| devices += batch.instance_count;
        try out.print("read {d:.3} ms, build {d:.3} ms, best of {d} on {d} workers: {d} nodes, {d} sources, {d} resistors, {d} capacitors, {d} devices of {d} cards\n", .{ best[0], best[1], repeats, workers, circuit.nodeCount(), circuit.voltage_sources.volts.len, circuit.resistors.siemens.len, circuit.grounded_capacitors.farads.len + circuit.coupling_capacitors.farads.len, devices, circuit.parts.len });
        if (dump) |path| try compare(init, out, circuit, path);
        if (runs) simulate(init, gpa, out, &pool, &deck, &notes, pinned, into) catch |err| return refused(out, &notes, err);
        try notes.write(out);
    }
}

// ---- private ----

/// Prints why a deck was refused and ends the process with 2.
fn refused(out: *std.Io.Writer, notes: *const frontend.Notes, err: anyerror) !void {
    if (err != error.Refused) return err;
    try notes.write(out);
    try out.flush();
    std.process.exit(2);
}

/// Says whether `circuit` is the one the dump at `path` describes.
fn compare(init: std.process.Init, out: *std.Io.Writer, circuit: *const Circuit, path: []const u8) !void {
    const arena = init.arena.allocator();
    const parsed = try description.parse(arena, try std.Io.Dir.cwd().readFileAlloc(init.io, path, arena, .limited(1 << 30)));
    const other = try description.build(arena, parsed);
    try same(out, "names", circuit.name_bytes, other.name_bytes);
    try same(out, "name starts", circuit.name_starts, other.name_starts);
    inline for (.{ "voltage_sources", "resistors", "grounded_capacitors", "coupling_capacitors" }) |table| {
        const Table = @FieldType(Circuit, table);
        inline for (@typeInfo(Table).@"struct".field_names) |column| {
            if (@typeInfo(@FieldType(Table, column)) == .pointer) try same(out, table ++ " " ++ column, @field(@field(circuit, table), column), @field(@field(other, table), column));
        }
    }
    if (circuit.batches.len != other.batches.len) {
        try out.print("DIFFER: {d} cards and {d}\n", .{ circuit.batches.len, other.batches.len });
        return error.Differ;
    }
    for (circuit.batches, other.batches) |one, two| {
        if (one.kind != two.kind) return error.Differ;
        inline for (.{ "card", "terminals", "values", "class_of" }) |column| try same(out, "batch " ++ column, @field(one, column), @field(two, column));
    }
    try out.print("SAME circuit as {s}\n", .{std.fs.path.basename(path)});
}

fn same(out: *std.Io.Writer, table: []const u8, one: anytype, two: @TypeOf(one)) !void {
    if (std.mem.eql(u8, std.mem.sliceAsBytes(one), std.mem.sliceAsBytes(two))) return;
    if (one.len == two.len) for (one, two, 0..) |a, b, row| if (!std.mem.eql(u8, std.mem.asBytes(&a), std.mem.asBytes(&b))) {
        try out.print("DIFFER: {s}, row {d}: {any} and {any}\n", .{ table, row, a, b });
        return error.Differ;
    };
    try out.print("DIFFER: {s}: {d} rows and {d}\n", .{ table, one.len, two.len });
    return error.Differ;
}

fn simulate(init: std.process.Init, gpa: std.mem.Allocator, out: *std.Io.Writer, pool: *exec.Pool, deck: *frontend.Deck, notes: *frontend.Notes, pinned: Pinned, into: ?[]const u8) !void {
    var memory: run.Memory = .init(gpa, init.io);
    defer memory.deinit();
    const start: std.Io.Timestamp = .now(init.io, .awake);
    const answers = try deck.simulate(&memory, init.arena.allocator(), init.io, pool, notes, &advise.borrowed.machine, pinned);
    const took = start.durationTo(.now(init.io, .awake));
    for (answers.statuses, answers.results) |status, result| try out.print("{t}: {s}, {d} points, {d} columns\n", .{ status, result.plotname, result.npoints, result.varnames.len });
    if (into) |path| try answers.write(gpa, init.io, .{ .format = .csv, .path = path });
    try out.print("run {d:.3} ms\n", .{@as(f64, @floatFromInt(took.nanoseconds)) * 1e-6});
}
