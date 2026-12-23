//! What it costs an assembly that another core wrote its cells: a circuit
//! description in; the assembly's time out, on one worker and on a team,
//! with the cells rewritten before every one by the core that reads them,
//! by another, or by nobody. `reads.py` runs it and judges.
//!
//! Every worker has its own copy of the cells and of the planes it writes:
//! no line has two readers, so "the same core" is what a perfect partition
//! would have. The shares, the tables and the loops are the core's
//! (`kernel.pull.system`, each share as a run of one worker). A thread is
//! pinned to a processor for good, and a round in which another thread
//! took a worker's share is not counted.
//!
//! Usage: `partition-reads <description> cpus=<a,b,...> [away=<n>] [turns=15] [rounds=101]`
//! a worker a processor; *other* is the worker `away` places on (default: half the team). A line a turn and mode:
//!   mode <name> workers=<n> turn=<t> ns=<median> longest=<median of the longest share> mean=<of the shares' mean> lost=<rounds>
//! and, from one worker, `chunk <index> rows=<0|1> work=<units> ns=<median>`.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const kernel = @import("kernel");
const probe = @import("probe");
const run = @import("run");
const assembly = @import("assembly");
const techniques = @import("techniques");
const bottleneck = @import("bottleneck");
const description = @import("description");
const Technique = techniques.Module(.charge_flux_mna);
const linux = std.os.linux;

/// Who touches a worker's cells, or its outputs, between two assemblies.
const Who = enum { nobody, same, other };

/// One way to prepare an assembly. `whole`: every worker does all of it for itself.
const Mode = struct { name: []const u8, cells: Who, outputs: Who, whole: bool = false };

const modes = [_]Mode{
    .{ .name = "still", .cells = .nobody, .outputs = .nobody },
    .{ .name = "same", .cells = .same, .outputs = .nobody },
    .{ .name = "other", .cells = .other, .outputs = .nobody },
    .{ .name = "all_same", .cells = .same, .outputs = .same },
    .{ .name = "all_other", .cells = .other, .outputs = .other },
    .{ .name = "copies", .cells = .same, .outputs = .nobody, .whole = true },
};

const width = exec.width_suggested;

const workers_max = 64;

/// A step's weight: a picosecond, trapezoidal.
const weight = 2e12;

/// What one worker alone reads its cells from and writes its results to.
const Own = struct {
    cells: []f64,
    jacobian: []f64,
    residual: []f64,
    charge: []f64,
    /// Of the last round: its share's time, who did it, and what it read, so that no read is dropped.
    taken: u64 align(128) = 0,
    thread: std.Thread.Id = 0,
    seen: f64 = 0,
};

/// The assembly under test, as `charge_flux_mna.pull` hands it to the kernel.
const Assembly = struct {
    io: std.Io,
    system: *const Technique.System,
    planes: *const Technique.Planes,
    jacobian_step: []const f64,
    history: []const f64,
    x: []const f64,
    /// The cells every copy is written from.
    master: []const f64,
    order: kernel.grouping.Order,
    owns: []Own,
    cpus: []const u32,
    away: u32,
    mode: Mode,
    active: u32,

    /// Chunks `first .. end` of the order, on this thread, on `own`'s planes.
    fn pull(all: *const Assembly, own: *Own, first: usize, end: usize) void {
        // A pool of one worker holds nothing: its run is a call.
        var alone: exec.Pool = .{ .io = all.io, .threads = &.{}, .shared = undefined };
        const table = if (all.system.reduced) |*reduced| &reduced.table else &all.system.whole;
        kernel.pull.system(&alone, width, .step, all.order.stretch(first, end), own.cells, &.{weight}, .{ .table = table, .base = all.jacobian_step, .out = own.jacobian }, .{
            .table = &all.system.rows,
            .values = all.jacobian_step,
            .x = all.x,
            .offset = all.planes.offset,
            .charges = .{ .offset = all.planes.charge_offset, .history = all.history, .out = own.charge },
            .out = own.residual,
        }, 1);
    }

    fn target(all: *const Assembly, worker: u32, who: Who) *Own {
        return &all.owns[if (who == .same) worker else (worker + all.away) % all.active];
    }

    /// Worker `index` between two assemblies: writes the cells and reads the results of the worker the mode says.
    fn prepare(all: *const Assembly, index: u32, _: u32) void {
        if (all.mode.cells != .nobody) {
            const V = @Vector(4, f64);
            const cells = all.target(index, all.mode.cells).cells;
            var at: usize = 0;
            while (at + 4 <= cells.len) : (at += 4) cells[at..][0..4].* = @as(V, all.master[at..][0..4].*);
            for (cells[at..], all.master[at..]) |*cell, value| cell.* = value;
        }
        if (all.mode.outputs != .nobody) {
            const read = all.target(index, all.mode.outputs);
            var sum: f64 = 0;
            for ([_][]const f64{ read.jacobian, read.residual, read.charge }) |plane| {
                // One number of every line.
                var at: usize = 0;
                while (at < plane.len) : (at += 8) sum += plane[at];
            }
            all.owns[index].seen = sum;
        }
        std.mem.doNotOptimizeAway(all.owns[index].seen);
    }

    /// Share `index`, or all of it, timed.
    fn share(all: *const Assembly, index: u32, _: u32) void {
        const own = &all.owns[index];
        const started: std.Io.Timestamp = .now(all.io, .awake);
        const work = all.order.work;
        if (all.mode.whole) all.pull(own, 0, all.order.refs.len) else all.pull(own, cutAt(work, index, all.active), cutAt(work, index + 1, all.active));
        own.taken = @intCast(started.durationTo(.now(all.io, .awake)).nanoseconds);
        own.thread = std.Thread.getCurrentId();
    }

    /// Pins the thread of worker `index` to its processor.
    fn pin(all: *const Assembly, index: u32, _: u32) void {
        var set: linux.cpu_set_t = @splat(0);
        const cpu = all.cpus[index];
        set[cpu / @bitSizeOf(usize)] |= @as(usize, 1) << @intCast(cpu % @bitSizeOf(usize));
        linux.sched_setaffinity(0, &set) catch @panic("sched_setaffinity");
        all.owns[index].thread = std.Thread.getCurrentId();
        // Long enough that every worker runs its own.
        const started: std.Io.Timestamp = .now(all.io, .awake);
        while (started.durationTo(.now(all.io, .awake)).nanoseconds < 20_000_000) std.atomic.spinLoopHint();
    }
};

/// What a run is asked.
const Asked = struct { cpus: []const u32, away: u32, turns: u32 = 15, rounds: u32 = 101 };

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len < 3) return error.Usage;
    const asked = try askedOf(arena, arguments[2..]);
    const workers: u32 = @intCast(asked.cpus.len);
    const parsed = try description.parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], arena, .limited(1 << 30)));
    var circuit = try description.build(gpa, parsed);
    defer circuit.deinit();
    const session = try description.sessionOf(arena, &circuit, parsed, &bottleneck.machine);
    var ledger: probe.Ledger = try .init(gpa, 1, bottleneck.ledgerRows(session));
    defer ledger.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, io, workers);
    defer pool.deinit(gpa);

    // The devices linearised where the transient starts, as a step's first assembly finds them.
    var layout: assembly.Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var system = try Technique.systemOf(gpa, &circuit, layout, .{ .charges = true, .reduced = true, .laying = .grouped });
    defer system.deinit();
    var stage: assembly.Stage = try .init(gpa, &circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    var planes: Technique.Planes = try .init(gpa, &system, 1);
    defer planes.deinit(gpa);
    const n: usize = system.unknown_count;
    const x = try arena.alloc(f64, n + 1);
    @memset(x, 0);
    for (parsed.starts) |start| x[start.node.index()] = start.volts;
    var one = pool.first(1);
    const site: assembly.Site = .{ .io = io, .ledger = &ledger, .worker = 0, .query = .from(0) };
    assembly.seedLimits(&circuit, layout, &stage, x, &one);
    assembly.linearize(.step_size, &circuit, layout, &stage, x, &one, width, site);
    Technique.stampLinear(&system, &circuit, stage, &planes, circuit.voltage_sources.volts, &one, width, site);
    assembly.linearize(.iteration, &circuit, layout, &stage, x, &one, width, site);
    const jacobian_step = try arena.alloc(f64, planes.jacobian.len);
    Technique.stampCompanion(&system, &planes, &.{weight}, jacobian_step, &one, width);
    const history = try arena.alloc(f64, n);
    @memset(history, 0);

    const owns = try arena.alignedAlloc(Own, .of(Own), workers);
    var all: Assembly = .{
        .io = io,
        .system = &system,
        .planes = &planes,
        .jacobian_step = jacobian_step,
        .history = history,
        .x = x[0..n],
        .master = stage.padded(),
        .order = if (system.reduced) |*reduced| reduced.main() else system.order,
        .owns = owns,
        .cpus = asked.cpus,
        .away = asked.away,
        .mode = modes[0],
        .active = workers,
    };
    for (owns) |*own| own.* = .{
        .cells = try arena.alignedAlloc(f64, .@"64", all.master.len),
        .jacobian = try arena.alignedAlloc(f64, .@"64", planes.jacobian.len),
        .residual = try arena.alignedAlloc(f64, .@"64", n),
        .charge = try arena.alignedAlloc(f64, .@"64", n),
    };
    for (owns) |own| {
        @memcpy(own.cells, all.master);
        inline for (.{ "jacobian", "residual", "charge" }) |field| @memset(@field(own, field), 0);
    }
    pool.run(workers, &all, Assembly.pin);
    const threads = try arena.alloc(std.Thread.Id, workers);
    for (threads, owns) |*thread, own| thread.* = own.thread;

    var buffer: [1 << 12]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(io, &buffer);
    const order = all.order;
    try out.interface.print("sizes cells={d} matrix={d} rows={d} chunks={d} work={d} width={d}\n", .{ all.master.len, planes.jacobian.len, n, order.refs.len, order.work[order.refs.len] - order.work[0], width.lanes() });
    const times = try arena.alloc([3]u64, asked.rounds);
    for (0..asked.turns) |turn| for (0..modes.len) |place| {
        // Every mode at another place in every turn; one worker beside the team.
        all.mode = modes[(place + turn) % modes.len];
        for ([_]u32{ 1, workers }) |active| {
            if (active == 1 and (all.mode.cells == .other or all.mode.whole or workers == 1)) continue;
            all.active = active;
            var team = pool.first(active);
            var kept: usize = 0;
            for (0..asked.rounds) |_| {
                team.run(active, &all, Assembly.prepare);
                const started: std.Io.Timestamp = .now(io, .awake);
                team.run(active, &all, Assembly.share);
                const taken: u64 = @intCast(started.durationTo(.now(io, .awake)).nanoseconds);
                var longest: u64 = 0;
                var sum: u64 = 0;
                const own = for (owns[0..active], threads[0..active]) |own, thread| {
                    if (own.thread != thread) break false;
                    longest = @max(longest, own.taken);
                    sum += own.taken;
                } else true;
                if (!own) continue;
                times[kept] = .{ taken, longest, sum / active };
                kept += 1;
            }
            if (kept < asked.rounds / 2) return error.SharesTaken;
            const middle = medians(times[0..kept]);
            try out.interface.print("mode {s} workers={d} turn={d} ns={d} longest={d} mean={d} lost={d}\n", .{ all.mode.name, active, turn, middle[0], middle[1], middle[2], asked.rounds - kept });
        }
        try out.interface.flush();
    };
    all.active = 1;
    all.mode = modes[1];
    for (order.refs, 0..) |ref, index| {
        for (times) |*time| {
            // All of the order goes by, so that a chunk finds its data where an assembly finds it.
            all.prepare(0, 0);
            all.pull(&owns[0], 0, index);
            const started: std.Io.Timestamp = .now(io, .awake);
            all.pull(&owns[0], index, index + 1);
            time.* = @splat(@intCast(started.durationTo(.now(io, .awake)).nanoseconds));
        }
        try out.interface.print("chunk {d} rows={d} work={d} ns={d}\n", .{ index, @intFromBool(ref.rows), order.work[index + 1] - order.work[index], medians(times)[0] });
    }
    try out.interface.flush();
}

// ---- private ----

fn askedOf(arena: Allocator, arguments: []const []const u8) !Asked {
    var asked: Asked = .{ .cpus = &.{}, .away = 0 };
    for (arguments) |argument| {
        const split = std.mem.findScalar(u8, argument, '=') orelse return error.Usage;
        const value = argument[split + 1 ..];
        if (std.mem.eql(u8, argument[0..split], "cpus")) {
            var cpus: std.ArrayList(u32) = .empty;
            var words = std.mem.tokenizeScalar(u8, value, ',');
            while (words.next()) |word| try cpus.append(arena, try std.fmt.parseInt(u32, word, 10));
            asked.cpus = cpus.items;
        } else {
            const number = try std.fmt.parseInt(u32, value, 10);
            switch (std.meta.stringToEnum(enum { away, turns, rounds }, argument[0..split]) orelse return error.Usage) {
                .away => asked.away = number,
                .turns => asked.turns = number,
                .rounds => asked.rounds = number,
            }
        }
    }
    if (asked.cpus.len < 1 or asked.cpus.len > workers_max or asked.rounds == 0) return error.Usage;
    if (asked.away == 0) asked.away = @intCast(asked.cpus.len / 2);
    return asked;
}

/// The first chunk of share `index` of `active`, as `kernel/pull.zig` cuts.
fn cutAt(work: []const u64, index: u32, active: u32) usize {
    assert(index <= active);
    if (index == active) return work.len - 1;
    var low: usize = 0;
    var high = work.len - 1;
    while (low < high) {
        const middle = (low + high) / 2;
        const passed = work[middle] + work[middle + 1] - 2 * work[0];
        if (passed * active < 2 * index * (work[work.len - 1] - work[0])) low = middle + 1 else high = middle;
    }
    return low;
}

/// The median of every column of `times`.
fn medians(times: []const [3]u64) [3]u64 {
    var middle: [3]u64 = undefined;
    var column: [4096]u64 = undefined;
    const count = @min(times.len, column.len);
    for (&middle, 0..) |*value, at| {
        for (column[0..count], times[0..count]) |*to, from| to.* = from[at];
        std.sort.pdq(u64, column[0..count], {}, std.sort.asc(u64));
        value.* = column[count / 2];
    }
    return middle;
}
