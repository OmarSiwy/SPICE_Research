//! One circuit's transient run several times in a process, on kept memory or
//! on the system's: a circuit description in; a line a run out, its time
//! from the first request to the last free, its page faults, a hash of
//! its answer and its counts. `memory.py` judges the lines.
//!
//! Usage: `window-memory <description> [memory=kept|fresh] [repeats=<n>]
//! [workers=<n>] [<plan field>=<value>...]`, a field pinned as `description.pin` reads it.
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

/// What a run is judged by.
const Answer = struct { hash: u64, steps: std.meta.Child(@FieldType(run.Report, "steps")) };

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
    var overrides: @FieldType(run.Session, "overrides") = .{ .window = 1 };
    for (arguments[2..]) |argument| {
        const split = std.mem.indexOfScalar(u8, argument, '=') orelse return error.Usage;
        const value = argument[split + 1 ..];
        if (std.mem.eql(u8, argument[0..split], "memory")) {
            kept = std.mem.eql(u8, value, "kept");
            if (!kept and !std.mem.eql(u8, value, "fresh")) return error.Usage;
        } else {
            const knob = std.meta.stringToEnum(enum { repeats, workers }, argument[0..split]) orelse {
                if (!description.pin(&overrides, argument)) return error.Usage;
                continue;
            };
            const into = switch (knob) {
                .repeats => &repeats,
                .workers => &workers,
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
        .overrides = overrides,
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
        const answer = try solve(if (kept) memory.allocator() else gpa, io, &pool, &ledger, session);
        memory.settle();
        const taken = started.durationTo(.now(io, .awake)).nanoseconds;
        try out.interface.print("run={d} ns={d} faults={d} hash={x} accepted={d} rejected={d} iterations={d} evaluations={d}\n", .{ repeat, taken, std.posix.getrusage(0).minflt - faults, answer.hash, answer.steps.accepted, answer.steps.rejected, answer.steps.iterations, answer.steps.evaluations });
        try out.interface.flush();
    }
}

// ---- private ----

/// Runs `session` with everything it needs from `gpa`, and returns what it is judged by.
fn solve(gpa: Allocator, io: std.Io, pool: *exec.Pool, ledger: *probe.Ledger, session: run.Session) !Answer {
    var results: std.heap.ArenaAllocator = .init(gpa);
    defer results.deinit();
    const report = try run.run(gpa, results.allocator(), io, pool, ledger, session);
    if (report.statuses[0] != .complete) return error.RunFailed;
    return .{ .hash = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(report.results[0].data)), .steps = report.steps[0] };
}
