//! One transient at many values of a source, as our core runs a batch: every value a lane, each from its own operating point.
//! In: a circuit description with a transient (`src/description.zig`). Out: the seconds of every run, and each point's watched
//! voltages at the end, which `sweep.py` holds against ESpice's.
//! Usage: `espice-sweep <description> workers=<n> repeats=<n> source=<n> low=<volts> high=<volts> points=<n>`
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const core = @import("core");
const description = @import("description");
const exec = @import("exec");
const probe = @import("probe");
const run = @import("run");
const bottleneck = @import("bottleneck");

const Words = struct { workers: u32, repeats: u32, source: u32, low: f64, high: f64, points: u32 };

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len != 2 + @typeInfo(Words).@"struct".field_names.len) return error.Usage;
    var words: Words = undefined;
    inline for (@typeInfo(Words).@"struct".field_names, arguments[2..]) |field, argument| {
        if (!std.mem.startsWith(u8, argument, field ++ "=")) return error.Usage;
        const value = argument[field.len + 1 ..];
        @field(words, field) = if (@FieldType(Words, field) == f64) try std.fmt.parseFloat(f64, value) else try std.fmt.parseInt(u32, value, 10);
    }
    const parsed = try description.parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], arena, .limited(1 << 30)));
    var circuit = try description.build(gpa, parsed);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, io, words.workers);
    defer pool.deinit(gpa);
    var session = try description.sessionOf(arena, &circuit, parsed, &bottleneck.machine);
    const ops = try arena.alloc(@typeInfo(@TypeOf(session.parameters.op)).pointer.child, words.points);
    const trans = try arena.alloc(@typeInfo(@TypeOf(session.parameters.tran)).pointer.child, words.points);
    const queries = try arena.alloc(core.Query, words.points);
    for (ops, trans, queries, 0..) |*op, *tran, *query, k| {
        const volts = words.low + (words.high - words.low) * @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(words.points - 1));
        op.* = session.parameters.op[0];
        op.source = .from(words.source);
        op.volts = volts;
        tran.* = session.parameters.tran[0];
        tran.start = .{ .operating_point = @intCast(k) };
        tran.source = .from(words.source);
        tran.volts = volts;
        query.* = .{ .analysis = run.tagOf("tran"), .params = @intCast(k) };
    }
    session.parameters.op = ops;
    session.parameters.tran = trans;
    session.queries = queries;

    var runs: std.heap.ArenaAllocator = .init(gpa);
    defer runs.deinit();
    var memory: run.Memory = .init(gpa, io);
    defer memory.deinit();
    var buffer: [1 << 16]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &buffer);
    for (0..words.repeats) |repeat| {
        _ = runs.reset(.retain_capacity);
        var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), bottleneck.ledgerRows(session));
        defer ledger.deinit(gpa);
        const started: std.Io.Timestamp = .now(io, .awake);
        const report = try run.run(memory.allocator(), runs.allocator(), io, &pool, &ledger, session);
        const seconds = @as(f64, @floatFromInt(started.durationTo(.now(io, .awake)).nanoseconds)) * 1e-9;
        memory.settle();
        try out.interface.print("seconds {d:.6}\n", .{seconds});
        if (repeat + 1 < words.repeats) continue;
        for (report.statuses, report.results, 0..) |status, result, k| {
            try out.interface.print("point {d} {t} {d}", .{ k, status, result.npoints });
            if (status == .complete) for (parsed.watched) |name| for (result.varnames, 0..) |label, column| {
                if (label.len == name.len + 3 and std.mem.eql(u8, label[2 .. label.len - 1], name)) try out.interface.print(" {e}", .{result.data[(result.npoints - 1) * result.varnames.len + column]});
            };
            try out.interface.print("\n", .{});
        }
    }
    try out.interface.flush();
}
