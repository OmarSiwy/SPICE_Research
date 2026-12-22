//! One circuit's transient run several times in a process, on kept memory or
//! on the system's: a circuit description in; a line a run out, its time
//! from the first request to the last free, its page faults and a hash of
//! its answer. `memory.py` judges the lines.
//!
//! Usage: `window-memory <description> [memory=kept|fresh] [repeats=<n>]
//! [workers=<n>] [window=<n>]`.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const probe = @import("probe");
const run = @import("run");
const bottleneck = @import("bottleneck");
const description = @import("description");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len < 2) return error.Usage;
    const parsed = try description.parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], arena, .limited(1 << 30)));
    if (parsed.analysis != .tran) return error.NotATransient;
    var kept = true;
    var repeats: u32 = 3;
    var workers: u32 = 1;
    var window: u32 = 1;
    for (arguments[2..]) |argument| {
        const split = std.mem.indexOfScalar(u8, argument, '=') orelse return error.Usage;
        const value = argument[split + 1 ..];
        if (std.mem.eql(u8, argument[0..split], "memory")) {
            kept = std.mem.eql(u8, value, "kept");
            if (!kept and !std.mem.eql(u8, value, "fresh")) return error.Usage;
        } else {
            const knob = std.meta.stringToEnum(enum { repeats, workers, window }, argument[0..split]) orelse return error.Usage;
            const into = switch (knob) {
                .repeats => &repeats,
                .workers => &workers,
                .window => &window,
            };
            into.* = try std.fmt.parseInt(u32, value, 10);
        }
    }

    var circuit = try description.build(gpa, parsed);
    defer circuit.deinit();
    const asked = parsed.analysis.tran;
    const session: run.Session = .{
        .circuit = &circuit,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .op = &.{.{ .nodesets = parsed.nodesets }}, .tran = &.{.{ .end = asked.end, .print_step = asked.print_step, .step_max = asked.step_max }} },
        .machine = &bottleneck.machine,
        .overrides = .{ .window = window },
    };
    var pool: exec.Pool = try .init(gpa, io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, bottleneck.ledgerRows(session));
    defer ledger.deinit(gpa);
    var memory: run.Memory = .init(gpa, io);
    defer memory.deinit();
    var buffer: [1 << 12]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(io, &buffer);
    for (0..repeats) |repeat| {
        const faults = std.posix.getrusage(0).minflt;
        const started: std.Io.Timestamp = .now(io, .awake);
        const hash = try solve(if (kept) memory.allocator() else gpa, io, &pool, &ledger, session);
        memory.settle();
        const taken = started.durationTo(.now(io, .awake)).nanoseconds;
        try out.interface.print("run={d} ns={d} faults={d} hash={x}\n", .{ repeat, taken, std.posix.getrusage(0).minflt - faults, hash });
        try out.interface.flush();
    }
}

// ---- private ----

/// Runs `session` with everything it needs from `gpa`, and returns a hash of its answer.
fn solve(gpa: Allocator, io: std.Io, pool: *exec.Pool, ledger: *probe.Ledger, session: run.Session) !u64 {
    var results: std.heap.ArenaAllocator = .init(gpa);
    defer results.deinit();
    const report = try run.run(gpa, results.allocator(), io, pool, ledger, session);
    if (report.statuses[0] != .complete) return error.RunFailed;
    return std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(report.results[0].data));
}
