//! Whether what a deck asks for has room, before it runs: its first job and its passes in; a refusal where the fewest points it can come to are more than there
//! is, a warning where they may be, or nothing. The points of a transient go to a disk and then into the answers' file (KM12); all others lie in memory until they
//! are written. ngspice says beforehand what a run needs, and so says what to do about it while nothing is lost yet.
//! Cites: docs/DECISIONS.md KM11, KM12; ngspice 47 `frontend/outitf.c` ("memory required").
//!
//! Contents:
//! - `pub const needs_less`: what a user can do about a transient without room.
//! - `pub fn check(deck: *Deck, gpa: Allocator, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, passes: []const Pass, spool: *core.Spool, writes: bool) Error!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const plan = @import("plan");
const run = @import("run");
const hidden = @import("netlist").place.hidden;
const expression = @import("reader").expression;
const outlines = @import("reader").outline;
const sweepOf = @import("reader").passes.sweepOf;
const Deck = @import("root.zig").Deck;
const Job = @import("root.zig").Job;
const Notes = @import("reader").notes.Notes;
const Pass = @import("reader").passes.Pass;
const Error = Notes.Error;

/// What a user can do about a transient without room.
pub const needs_less = "A longer step (the first number of the .tran), a shorter run, a later start of what is printed (its third) or a .save of fewer nodes needs less";

/// Under so many bytes nobody asks what is free.
const small = 64 << 20;
/// How many times the points of its longest steps a transient often takes: edges, ringing and switches make more.
const often = 4;
/// How often the points of a run lie in memory, as they come, as they are told and as they are given out: at the least, and some take twice that.
const in_memory = 3;

/// The bytes of the points that the runs of a deck come to: those of transients, each counted once, and all others with the copies that lie in memory; and the
/// largest answer among them, with its card's row of `Outline.controls`.
const Need = struct {
    waves: u64 = 0,
    held: u64 = 0,
    largest: run.sizes.Rows = .{},
    control: u32 = 0,

    /// Of `runs` runs of `job`, in which `told` unknowns are given out.
    fn of(job: *const Job, runs: u64, told: u64) Need {
        var need: Need = .{};
        for (job.session.queries, job.asks) |query, asked| need.add(run.sizes.rowsOf(job.session, query, told), runs, query.analysis == run.tagOf("tran"), asked.control);
        return need;
    }

    fn add(need: *Need, rows: run.sizes.Rows, runs: u64, is_wave: bool, control: u32) void {
        if (is_wave) need.waves +|= rows.bytes() *| runs else need.held +|= rows.bytes() *| (in_memory - 1 +| runs);
        if (rows.bytes() >= need.largest.bytes()) need.largest, need.control = .{ rows, control };
    }

    /// The part of `room` that it takes at the least, one for all.
    fn share(need: Need, room: Room) f64 {
        return @max(partOf(need.waves, room.waves), partOf(need.held, room.memory));
    }
};

/// The bytes there are for the points of transients, each counted once, and in memory and on the disk altogether.
const Room = struct { waves: u64, memory: u64, disk: u64 };

/// Says of the `passes` of `deck`, whose first job is `deck.ahead`, whether they have room in memory and with `spool`, beside which a file is written if it `writes` one. `Refused` where they surely have none: with the numbers, and what needs less.
pub fn check(deck: *Deck, gpa: Allocator, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, passes: []const Pass, spool: *core.Spool, writes: bool) Error!void {
    const job, const arena = .{ &deck.ahead.?, notes.arena.allocator() };
    const controls = deck.outline.controls.items;
    // A Monte Carlo lets go of the waves that a card has measured.
    const gathers = passes[0].draw != null and for (controls) |control| {
        if (control.kind == .measure) break true;
    } else false;
    const runs = if (gathers) 1 else runsOf(passes, outlines.none);
    // No deck's unknowns are told but those of its own nodes and sources, and they are counted where it matters.
    const every = job.built.circuit.unknown_count;
    const most: Need = .of(job, runs, every);
    if (most.waves *| often +| most.held +| (try sweptOf(deck, notes, passes, every)).held < small) return;
    var told: u64 = 0;
    for (0..job.built.circuit.nodeCount()) |node| told += @intFromBool(job.built.circuit.nodeName(.from(node))[0] != hidden);
    for (job.built.names.sources) |source| told += @intFromBool(!source.drives);
    var need: Need = .of(job, runs, told);
    const swept = try sweptOf(deck, notes, passes, told);
    need.add(swept.largest, 1, false, swept.control);
    const memory, const disk = .{ core.freeMemory(deck.io) orelse return, spool.free() orelse 0 };
    const room: Room = .{ .waves = @max(disk / if (writes) @as(u64, 2) else 1, memory / in_memory), .memory = memory, .disk = disk };
    var surely = need.share(room);
    if (partOf(need.waves *| often, room.waves) <= 1 and partOf(need.held *| 2, room.memory) <= 1) return;
    // What a `.step` moves may be the length of the run: so the first is held against one in the middle and the last, and the shortest counts.
    // ponytail: three of them, not all; a list whose long runs are these very three is refused though it may fit.
    var alone = Need.of(job, 1, told).share(room);
    if (surely > 1 and runs > 1 and passes[0].draw == null) for ([_]usize{ passes.len / 2, passes.len - 1 }) |at| {
        var unheard: Notes = .init(gpa);
        defer unheard.deinit();
        var pass = passes[at];
        pass.control, pass.point = .{ outlines.none, false };
        var other = deck.build(gpa, pool, &unheard, machine, pass) catch |err| if (err == error.Refused) continue else return error.OutOfMemory;
        defer other.deinit();
        surely = @min(surely, Need.of(&other, runs, told).share(room));
        alone = @max(alone, Need.of(&other, 1, told).share(room));
    };
    const if_alike = if (surely <= 1 and need.share(room) > 1) ", if all are as the first is" else "";
    surely = @max(surely, alone);
    const rows = need.largest;
    const of, const files = .{ controls[need.control], &deck.outline.files };
    const is_wave = of.kind == .tran;
    const what = try arena.print("at least {s} points of {d} columns{s}: {d:.1} GB", .{ try counted(arena, rows.points), rows.columns, if (runs > 1) try arena.print(" in each of {d} runs{s}", .{ runs, if_alike }) else "", gigabytes(rows.bytes() *| runs) });
    const free = if (is_wave) try arena.print("{d:.1} GB are free on the disk{s}, and {d:.1} GB in memory", .{ gigabytes(room.disk), if (writes) ", which has them twice while they are written" else "", gigabytes(room.memory) }) else try arena.print("{d:.1} GB of memory are free, which has them {s}", .{ gigabytes(room.memory), if (runs > 1) "and two copies of one run" else "three times on their way" });
    const help = if (is_wave) needs_less else "Fewer points need less";
    if (surely > 1) return notes.refuse(files, .value, of.card, "no room: {s}, and {s}. {s}", .{ what, free, help });
    if (is_wave) try notes.warn(files, .unsettled, of.card, "this may run out of room: {s}, often {d} times as many, and {s}. Then it ends where it stands and keeps its points. {s}", .{ what, often, free, help });
    if (!is_wave) try notes.warn(files, .unsettled, of.card, "this may run out of memory: {s}, and {s} at the least. {s}", .{ what, free, help });
}

// ---- private ----

/// `count` as one reads it: from a million on by the million.
fn counted(arena: Allocator, count: u64) Allocator.Error![]const u8 {
    return if (count < 1_000_000) arena.print("{d}", .{count}) else arena.print("{d} million", .{count / 1_000_000});
}

/// How many of `passes` are of the sweep card `control`, or of all others for `none`.
fn runsOf(passes: []const Pass, control: u32) u64 {
    var count: u64 = 0;
    for (passes) |pass| count += @intFromBool(pass.control == control);
    return count;
}

/// The points of the sweeps of a source inside another, whose stretches are passes of their own and lie together when all have run.
fn sweptOf(deck: *const Deck, notes: *Notes, passes: []const Pass, told: u64) Error!Need {
    var need: Need = .{};
    if (passes[passes.len - 1].control == outlines.none) return need;
    const arena = notes.arena.allocator();
    var frame: expression.Frame = try .init(arena, deck.outline, 0, null, .unread);
    var evaluator: expression.Evaluator = .{ .outline = deck.outline, .notes = notes, .arena = arena, .frame = &frame };
    for (deck.outline.controls.items, 0..) |control, row| if (control.kind == .dc) {
        const runs, const inner = .{ runsOf(passes, @intCast(row)), (try sweepOf(&evaluator, control)).inner };
        need.add(.{ .points = runs *| if (inner.is_source) @as(u64, @intFromFloat((inner.stop - inner.start) / inner.step)) else 1, .columns = 1 + told }, 1, false, @intCast(row));
    };
    return need;
}

/// `bytes` as a part of `room`.
fn partOf(bytes: u64, room: u64) f64 {
    return @as(f64, @floatFromInt(bytes)) / @as(f64, @floatFromInt(@max(1, room)));
}

fn gigabytes(bytes: u64) f64 {
    return @as(f64, @floatFromInt(bytes)) * 1e-9;
}
