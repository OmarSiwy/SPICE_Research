//! Circuits whose operating point is not found, because they never rest or because a latch hides it: a transient that waited for one, and its circuit, in;
//! the same transient with a beginning of its own, out. A capacitor that a switch empties has no point at which its currents balance: open it charges to where the
//! switch closes, closed it empties to where that opens. No search tells this from a fault, or from a point that is there and hard to find; time does.
//! Let go from the volts a `uic` would give it, with every source held where it stands at first, a circuit that rests somewhere comes to rest, a node
//! that nothing holds runs away, and what no matrix decides is not solved. What comes back, every node of it, turn after turn, does so for ever. And what came to rest there has the point
//! that was looked for.
//! Cites: docs/DECISIONS.md T25, T28; ngspice 47 `optran.c`, which starts such a run where its own search broke off.
//!
//! Contents:
//! - `pub const Found = struct`: a job whose transients have a beginning.
//! - `pub fn startOf(deck: *Deck, setting: Setting, job: *const Job, report: *const run.Report) (Notes.Error || run.Error)!?Found`
//! - `pub fn say(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report, rests: []const bool) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const run = @import("run");
const periodic = @import("periodic.zig");
const refused = @import("refused.zig");
const starts = @import("netlist").starts;
const Deck = @import("root.zig").Deck;
const Job = @import("root.zig").Job;
const Notes = @import("reader").notes.Notes;
const Row = @import("session.zig").Row;
const Setting = @import("runs.zig").Setting;

/// A job whose transients have a beginning of their own, and per query whether that is where its circuit came to rest. The caller must `deinit` the job, in whose arena the rest lies.
pub const Found = struct { job: Job, rests: []const bool };

/// The most numbers a look may keep, every unknown at every point at the longest steps: a gigabyte. One that would keep more is not made.
/// ponytail: the ends of each part, gathered as the run goes, if a large circuit ever asks.
const kept_max = 1 << 27;
/// How many times as long as the card says a run may have to be before it shows enough turns.
const longer = 8;
/// The parts of a run whose last three are compared. Each has a whole turn in it where the run has as many; else it is run `longer`.
const parts = 8;
/// What a node's ends may move by from part to part, as a share of how far it goes in one: a step does not end where the one a turn before did. One that
/// only rises moves by all of it.
const share = 0.25;
/// And as a share of what they moved by before: what settles slowly comes nearer, and what runs away does not.
const nearer = 0.9;
/// Under so many volts nothing moves: `vntol`, as most decks have it.
const still = 1e-6;

/// How one node goes in a part of a run: its ends, and all the volts it passes.
const Part = struct {
    least: f64,
    greatest: f64,
    path: f64,

    /// `column` of `wave` from point `first` to before `end`.
    fn in(wave: core.Result, column: usize, first: usize, end: usize) Part {
        assert(first < end);
        var last = wave.data[first * wave.varnames.len + column];
        var part: Part = .{ .least = last, .greatest = last, .path = 0 };
        for (first..end) |point| {
            const value = wave.data[point * wave.varnames.len + column];
            part = .{ .least = @min(part.least, value), .greatest = @max(part.greatest, value), .path = part.path + @abs(value - last) };
            last = value;
        }
        return part;
    }

    fn far(part: Part) f64 {
        return part.greatest - part.least;
    }

    /// How far the ends of `part` are from those of `other`.
    fn from(part: Part, other: Part) f64 {
        return @max(@abs(part.least - other.least), @abs(part.greatest - other.greatest));
    }
};

/// `job` as it is where its transients start as with `uic`, for a `report` in which some waited for an operating point that was not found, and the circuit of
/// each goes round; or where it comes to rest, if it does and no `.ic` holds a node until the run begins. Null for any other report and circuit: one that was refused, one without a switch or a formula, and one with a loop of coils, which says why there is no point.
pub fn startOf(deck: *Deck, setting: Setting, job: *const Job, report: *const run.Report) (Notes.Error || run.Error)!?Found {
    const gpa = setting.memory.allocator();
    const op, const tran = comptime .{ run.tagOf("op"), run.tagOf("tran") };
    for (report.waited, report.refusals, job.session.queries) |waited, refusal, query| {
        if (refusal == null and waited != null and waited.?.query.analysis == op and query.analysis == tran) break;
    } else return null;
    // Currents that follow the volts without a jump meet somewhere, and not to have found where is the search's own fault.
    for (job.built.circuit.batches) |batch| {
        const record = device.layoutOf(device.kindOf(batch));
        if (batch.plane == .iteration and batch.instance_count > 0 and !record.limits and record.site_count == 0) break; // a switch or a formula
    } else return null;
    var passing: std.heap.ArenaAllocator = .init(gpa);
    defer passing.deinit();
    if (job.pass.starts_given or try starts.loopOf(passing.allocator(), job.built) != null) return null;
    // What the cards have to say they have said.
    var unheard: Notes = .init(gpa);
    defer unheard.deinit();
    var pass = job.pass;
    pass.starts_given = true;
    var again = deck.build(gpa, setting.pool, &unheard, setting.machine, pass) catch |err| return if (err == error.Refused) null else err;
    errdefer again.deinit();
    const rests = try again.arena.allocator().alloc(bool, report.waited.len);
    @memset(rests, false);
    const rows = try again.arena.allocator().dupe(Row("tran"), again.session.parameters.tran);
    for (report.waited, again.session.queries, rests) |waited, query, *stands| if (waited != null and query.analysis == tran) {
        switch (try letGo(gpa, again.arena.allocator(), setting.io, setting.pool, again.session, query.params)) {
            .returns => continue,
            .rests => |point| if (job.initial.len == 0) {
                const row = &rows[query.params];
                row.start, row.charged, stands.* = .{ .{ .initial = point }, false, true };
                continue;
            },
            .unsaid => {},
        }
        again.deinit();
        return null;
    };
    again.session.parameters.tran = rows;
    return .{ .job = again, .rests = rests };
}

/// Says of the transients that waited for an operating point where they begin instead, for their circuit never rests, or `rests`: what `startOf` found.
pub fn say(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report, rests: []const bool) Allocator.Error!void {
    for (report.waited, job.asks, rests) |waited, asked, stands| {
        const control = deck.outline.controls.items[asked.control];
        if (control.kind != .tran) continue;
        const missed = try refused.missedAt(notes.arena.allocator(), job, waited orelse continue);
        if (stands) {
            try notes.warn(&deck.outline.files, .unsettled, control.card, "no operating point was found{s}, but let go from 0 V, its sources held as they stand at first, this circuit comes to rest: it begins there. If it can rest in several states a .nodeset or an .ic chooses", .{missed});
        } else try notes.warn(&deck.outline.files, .unsettled, control.card, "no operating point was found{s}, and with its sources held as they stand at first this circuit never rests: it goes round and round. So it begins as with 'uic' on this card, from the .ic cards and the 'ic' of capacitors and coils and 0 V elsewhere, and its first turn is the way from there", .{missed});
    }
}

// ---- private ----

/// What becomes of the circuit of `asked`, as transient `row` of it starts it, which has given volts, with every source at its value at time zero: it
/// goes between the same volts again and again, every node of it, or comes to rest, at the unknowns returned in `kept`. Unsaid where that run does not get to its end.
fn letGo(gpa: Allocator, kept: Allocator, io: std.Io, pool: *exec.Pool, asked: run.Session, row: u32) run.Error!union(enum) { returns, rests: []const f64, unsaid } {
    var passing: std.heap.ArenaAllocator = .init(gpa);
    defer passing.deinit();
    const arena = passing.allocator();
    var circuit = asked.circuit.*;
    const shapes = try arena.alloc(core.circuit.waveform.Kind, circuit.voltage_sources.shapes.len);
    const places = try arena.alloc(u32, shapes.len);
    @memset(shapes, .constant);
    for (places, 0..) |*place, source| place.* = @intCast(source);
    circuit.voltage_sources.shapes, circuit.voltage_sources.parameter_starts, circuit.voltage_sources.parameters = .{ shapes, places, circuit.voltage_sources.volts };
    var alone = asked;
    alone.circuit = &circuit;
    alone.keep, alone.beside, alone.otherwise, alone.worth = .{ null, null, null, null };
    alone.overrides.evaluate = null;
    var transient: Row("tran") = asked.parameters.tran[row];
    assert(transient.start == .initial);
    transient.kept = &.{};
    if (transient.step_max == 0) transient.step_max = @min(transient.print_step, transient.end / 50);
    for (0..2) |_| {
        if (!(transient.end / transient.step_max * @as(f64, @floatFromInt(circuit.unknown_count)) <= kept_max)) return .unsaid;
        alone.parameters.tran = &.{transient};
        var folded: ?run.Sizes = null;
        const wave = try periodic.runAlone(gpa, arena, io, pool, &alone, "tran", &folded) orelse return .unsaid;
        switch (judge(wave, circuit.nodeCount())) {
            .returns => return .returns,
            .rests => return .{ .rests = try kept.dupe(f64, wave.data[wave.data.len - circuit.unknown_count ..]) },
            .unsaid => transient.end *= longer,
        }
    }
    return .unsaid;
}

/// What the `nodes` columns behind the time do in the last three of `parts` of `wave`: go between the same volts again and again, rest, or neither yet.
fn judge(wave: core.Result, nodes: usize) enum { returns, rests, unsaid } {
    const stride = wave.varnames.len;
    const end = wave.data[(wave.npoints - 1) * stride];
    var begins: [4]usize = undefined;
    for (&begins, parts - 3..) |*begin, part| begin.* = for (0..wave.npoints) |point| {
        if (wave.data[point * stride] >= end * @as(f64, @floatFromInt(part)) / parts) break point;
    } else wave.npoints - 1;
    var returns = true;
    var turns = false;
    var most: [3]f64 = @splat(0);
    for (1..nodes + 1) |column| {
        var of: [3]Part = undefined;
        for (&of, begins[0..3], begins[1..]) |*part, first, last| part.* = .in(wave, column, first, last + 1);
        // The node that goes furthest comes back within the part, or the part has no whole turn.
        if (of[2].far() > most[2]) turns = of[2].path >= (2 - share) * of[2].far();
        for (&most, of) |*far, part| far.* = @max(far.*, part.far());
        const before, const moved = .{ of[1].from(of[0]), of[2].from(of[1]) };
        returns = returns and (moved <= share * of[2].far() + still or moved <= nearer * before);
    }
    if (std.mem.max(f64, &most) <= still) return .rests;
    // A ringing that dies away comes to rest.
    return if (returns and turns and most[2] >= (1 - share) * most[1]) .returns else .unsaid;
}

// ---- tests ----

test judge {
    // Oracle: by hand, waves of two nodes at a thousand points: twenty turns beside a node that stands, beside one that rises by a millivolt a part for
    // ever, and beside one that settles; twenty that die away, by a half from part to part; none; and two, of which no part has a whole one.
    const Wave = struct {
        fn of(data: *[3000]f64, turns: f64, dying: f64, rising: f64, settling: f64) core.Result {
            for (0..1000) |point| {
                const time = @as(f64, @floatFromInt(point)) / 999;
                data[3 * point ..][0..3].* = .{ time, @exp(-dying * time) * @sin(2 * std.math.pi * turns * time), 1 + rising * parts * time - settling * @exp(-3 * time) };
            }
            return .{ .plotname = "", .varnames = &.{ "time", "v(a)", "v(b)" }, .is_complex = false, .npoints = 1000, .data = data };
        }
    };
    var data: [3000]f64 = undefined;
    try std.testing.expectEqual(.returns, judge(Wave.of(&data, 20, 0, 0, 0), 2));
    try std.testing.expectEqual(.unsaid, judge(Wave.of(&data, 20, 0, 1e-3, 0), 2));
    try std.testing.expectEqual(.returns, judge(Wave.of(&data, 20, 0, 0, 1), 2));
    try std.testing.expectEqual(.unsaid, judge(Wave.of(&data, 20, parts * @log(2.0), 0, 0), 2));
    try std.testing.expectEqual(.rests, judge(Wave.of(&data, 0, 0, 0, 0), 2));
    try std.testing.expectEqual(.unsaid, judge(Wave.of(&data, 2, 0, 0, 0), 2));
}
