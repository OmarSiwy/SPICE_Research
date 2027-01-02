//! Whether what a deck asks for has room, before it runs: its first job and its passes in; a refusal where the fewest points it can come to are more than there
//! is, a warning where they may be, or nothing. The points of a transient go to a disk and then into the answers' file (KM12); all others lie in memory until they
//! are written. ngspice says beforehand what a run needs, and so says what to do about it while nothing is lost yet.
//! Cites: docs/DECISIONS.md KM11, KM12; ngspice 47 `frontend/outitf.c` ("memory required").
//!
//! Contents:
//! - `pub const needs_less`: what a user can do about a transient without room.
//! - `pub fn check(deck: *Deck, gpa: Allocator, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, passes: []const Pass, spool: *core.Spool) Error!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const plan = @import("plan");
const run = @import("run");
const hidden = @import("netlist").place.hidden;
const expression = @import("reader").expression;
const outlines = @import("reader").outline;
const savings = @import("saved.zig");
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

/// The bytes of a run's points from which on the disk is asked before they are kept in memory (`Waveform.grow`): fewer are written whatever it has left.
const unasked = 256 << 20;

/// The bytes of the points that the runs of a deck come to, each counted once: those of transients, and all others; the same of these with the copies that lie
/// in memory; and the largest answer among them, with its card's row of `Outline.controls`.
const Need = struct {
    waves: u64 = 0,
    others: u64 = 0,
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
        if (is_wave) need.waves +|= rows.bytes() *| runs else {
            need.others +|= rows.bytes() *| runs;
            need.held +|= rows.bytes() *| (in_memory - 1 +| runs);
        }
        if (rows.bytes() >= need.largest.bytes()) need.largest, need.control = .{ rows, control };
    }

    /// The bytes the disk takes of it, where the answers' file has `written` for each of theirs and the points of transients lie there `times` over on their way.
    fn onDisk(need: Need, times: u64, written: u64) u64 {
        return need.waves *| times +| (need.waves +| need.others) *| written;
    }

    /// The part of `room` that it takes, one for all: with the points of transients on the disk or in memory, whichever takes less.
    fn share(need: Need, room: Room, times: u64, written: u64) f64 {
        const spooled = @max(partOf(need.onDisk(times, written), room.disk orelse 0), partOf(need.held, room.memory));
        const kept = @max(partOf(need.onDisk(0, written), @max(room.disk orelse std.math.maxInt(u64), unasked)), partOf(need.waves *| in_memory +| need.held, room.memory));
        return @min(spooled, kept);
    }

    /// What it takes at the least: eight bytes a number in a file.
    fn least(need: Need, room: Room, spool: *const core.Spool) f64 {
        return need.share(room, 1, @min(spool.written, 1));
    }
};

/// The bytes there are in memory and on the disk, where that is known, beside what is left to others.
const Room = struct { memory: u64, disk: ?u64 };

/// Says of the `passes` of `deck`, whose first job is `deck.ahead`, whether they have room in memory and with `spool`, which is told how often points lie there. `Refused` where they surely have none: with the numbers, and what needs less.
pub fn check(deck: *Deck, gpa: Allocator, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, passes: []const Pass, spool: *core.Spool) Error!void {
    const job, const arena = .{ &deck.ahead.?, notes.arena.allocator() };
    const controls = deck.outline.controls.items;
    if (job.session.parameters.qpss.len > 0) if (core.freeMemory(deck.io)) |free| try @import("tones.zig").checkRoom(deck, notes, job, free);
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
    // What a .save names is picked out of all once more; what nobody is told goes before the file is written, and costs a copy where there is none.
    const picks = try savesSome(deck, notes) or spool.written == 0 and told < every;
    spool.picked = for (job.session.parameters.tran) |row| {
        if (picks and row.kept.len == 0) break 1;
    } else 0;
    var need: Need = .of(job, runs, told);
    const swept = try sweptOf(deck, notes, passes, told);
    need.add(swept.largest, 1, false, swept.control);
    const room: Room = .{ .memory = core.freeMemory(deck.io) orelse return, .disk = spool.free() };
    var often_so = need;
    often_so.waves *|= often;
    often_so.held *|= 2;
    if (often_so.share(room, 1 + spool.picked, spool.written) <= 1) return;
    // What a `.step` moves may be the length of the run: so the first is held against one in the middle and the last, and the shortest counts.
    // ponytail: three of them, not all; a list whose long runs are these very three is refused though it may fit.
    var surely, var alone = .{ need.least(room, spool), Need.of(job, 1, told).least(room, spool) };
    if (surely > 1 and runs > 1 and passes[0].draw == null) for ([_]usize{ passes.len / 2, passes.len - 1 }) |at| {
        var unheard: Notes = .init(gpa);
        defer unheard.deinit();
        var pass = passes[at];
        pass.control, pass.point = .{ outlines.none, false };
        var other = deck.build(gpa, pool, &unheard, machine, pass) catch |err| if (err == error.Refused) continue else return error.OutOfMemory;
        defer other.deinit();
        surely = @min(surely, Need.of(&other, runs, told).least(room, spool));
        alone = @max(alone, Need.of(&other, 1, told).least(room, spool));
    };
    const if_alike = if (surely <= 1 and need.least(room, spool) > 1) ", if all are as the first is" else "";
    surely = @max(surely, alone);
    const rows = need.largest;
    const of, const files = .{ controls[need.control], &deck.outline.files };
    const is_wave = of.kind == .tran;
    const what = try arena.print("at least {s} points of {d} columns{s}, {d:.1} GB", .{ try counted(arena, rows.points), rows.columns, if (runs > 1) try arena.print(" in each of {d} runs{s}", .{ runs, if_alike }) else "", gigabytes(rows.bytes() *| runs) });
    const disk = if (room.disk) |free| try arena.print("{d:.1} GB are free on the disk beside a twentieth of it or 20 GB for others", .{gigabytes(free)}) else "no disk takes them";
    const help = if (is_wave) needs_less else "Fewer points need less";
    if (surely > 1) return notes.refuse(files, .value, of.card, "no room: {s}, and {s}{s}, and {d:.1} GB in memory, which would have them {s}. {s}", .{ what, disk, if (is_wave and spool.written > 0) ", which would have them twice while they are written" else "", gigabytes(room.memory), if (runs > 1 and !is_wave) "and two copies of one run" else "three times", help });
    const file = gigabytes(need.onDisk(0, spool.written));
    const taken = if (is_wave and room.disk != null) gigabytes(need.onDisk(1 + spool.picked, spool.written)) else file;
    const takes = if (taken == 0) "this may run out of memory" else try arena.print("this takes some {d:.1} GB of the disk, {d:.1} of them for the file{s}", .{ taken, file, if (is_wave) try arena.print(", and often {d} times as much", .{often}) else ", and may run out of memory" });
    try notes.warn(files, .unsettled, of.card, "{s}: {s}, and {s}, and {d:.1} GB in memory. {s}{s}", .{ takes, what, disk, gigabytes(room.memory), if (is_wave) "Where the room ends the run ends, and keeps its points. " else "", help });
}

// ---- private ----

/// `count` as one reads it: from a million on by the million.
fn counted(arena: Allocator, count: u64) Allocator.Error![]const u8 {
    return if (count < 1_000_000) arena.print("{d}", .{count}) else arena.print("{d} million", .{count / 1_000_000});
}

/// Whether the deck's cards save some columns alone.
fn savesSome(deck: *const Deck, notes: *Notes) Error!bool {
    const arena = notes.arena.allocator();
    var frame: expression.Frame = try .init(arena, deck.outline, 0, null, .unread);
    var evaluator: expression.Evaluator = .{ .outline = deck.outline, .notes = notes, .arena = arena, .frame = &frame };
    _, const all = try savings.read(&evaluator, arena);
    return !all;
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
