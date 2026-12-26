//! How many harmonics the period under a small signal or a noise is solved
//! with, where the deck does not say: a job about to run in; the same with
//! as many as its answers need out, and a word where that is not 32 or where
//! an answer still moves. The answers themselves are asked: the first, the
//! middle and the last frequency of each sweep are solved with half of the
//! harmonics and with all of them, and they are doubled from there until
//! nothing moves by a thousandth. What a period's own spectrum foretells was tried and is not
//! good enough (`research/periodic/rough.py`). Who types a number gets it,
//! and a warning by the same comparison.
//! Cites: docs/DECISIONS.md NL33.
//!
//! Contents:
//! - `pub fn atPeaks(gpa: Allocator, io: std.Io, pool: *exec.Pool, deck: *const Deck, notes: *Notes, job: *const Job, results: []const core.Result) (Allocator.Error || run.Error)!void`
//! - `pub fn settle(gpa: Allocator, io: std.Io, pool: *exec.Pool, deck: *const Deck, notes: *Notes, job: *Job) (Allocator.Error || run.Error)!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const run = @import("run");
const periodic = @import("periodic.zig");
const root = @import("root.zig");
const Notes = @import("notes.zig").Notes;
const Row = @import("session.zig").Row;
const Deck = root.Deck;
const Job = root.Job;

/// A move by less than this share is none: of a noise, or of the largest sideband.
const settled = 1e-3;

/// What may stay open of a noise without a word; of the sidebands it is `settled`, for a small one is wanted beside a large one.
const open_noise = 1e-2;

/// The sidebands on each side that are compared: those further out are less settled at any number.
const sidebands_compared = 3;

/// The most harmonics there are, and the number under them that the doubling from 32 comes by; as an orbit has them, twice.
const harmonics_most: u16 = 2 * periodic.harmonics_max;
const harmonics_under = 2 * std.math.floorPowerOfTwo(u16, periodic.harmonics_max - 1);

/// A node whose sidebands are all under this share of the largest of any node carries rounding, and is not asked.
const quiet = 1e-9;

/// How far an answer moved: of a noise, or of one node's largest sideband.
const Move = struct { by: f64, node: u32 = 0 };

/// What is asked about one period, at three frequencies of each sweep; once it has run, at the peak of each noise between them.
// ponytail: a notch between them stays unseen, where the noise that is off is what fills it; the whole sweep in their place costs what the answer does.
const Trial = struct {
    gpa: Allocator,
    /// Where its answers live.
    arena: Allocator,
    io: std.Io,
    pool: *exec.Pool,
    /// The job's query, by row, that each query of `session` asks for.
    asks: []const u32,
    /// The period, and those queries alone.
    session: run.Session,

    fn about(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, job: *const Job, orbit: u32, results: ?[]const core.Result) Allocator.Error!Trial {
        const asked = job.session;
        var asks: std.ArrayList(u32) = .empty;
        var queries: std.ArrayList(core.Query) = .empty;
        var signals: std.ArrayList(Row("pac")) = .empty;
        var noises: std.ArrayList(Row("pnoise")) = .empty;
        for (asked.queries, 0..) |query, at| {
            const tag = query.analysis;
            inline for (.{ "pac", "pnoise" }, .{ &signals, &noises }) |name, table| if (tag == comptime run.tagOf(name)) {
                const row = @field(asked.parameters, name)[query.params];
                const sweep = row.sweep;
                const last = sweep.count() - 1;
                const three = [_]u32{ 0, (last + 1) / 2, last };
                const peak = [_]u32{if (results) |found| peakOf(found[at]) else 0};
                const is_hidden = (comptime std.mem.eql(u8, name, "pnoise")) and std.mem.findScalar(u32, &three, peak[0]) == null;
                const points: []const u32 = if (results == null) &three else if (is_hidden) &peak else &.{};
                for (points, 0..) |point, number| if (row.periodic == orbit and std.mem.findScalar(u32, points[0..number], point) == null) {
                    const hertz = sweep.frequency(point);
                    var one = row;
                    one.periodic = 0;
                    one.sweep = .{ .scale = .linear, .points = 1, .start = hertz, .stop = hertz };
                    try queries.append(arena, .{ .analysis = tag, .params = @intCast(table.items.len) });
                    try table.append(arena, one);
                    try asks.append(arena, @intCast(at));
                };
            };
        }
        var alone = asked;
        alone.overrides = .{ .steady = asked.overrides.steady };
        alone.queries = queries.items;
        alone.parameters.pss = asked.parameters.pss[orbit..][0..1];
        alone.parameters.pac = signals.items;
        alone.parameters.pnoise = noises.items;
        return .{ .gpa = gpa, .arena = arena, .io = io, .pool = pool, .asks = asks.items, .session = alone };
    }

    /// The answers with the period solved with `harmonics`; null where one did not come to its end.
    fn with(trial: Trial, harmonics: u16) (Allocator.Error || run.Error)!?[]const core.Result {
        var session = trial.session;
        var orbit = session.parameters.pss[0];
        orbit.harmonics = harmonics;
        session.parameters.pss = &.{orbit};
        var ledger: probe.Ledger = try .init(trial.gpa, trial.pool.workerCount(), @intCast(session.queries.len * run.rows_per_query));
        defer ledger.deinit(trial.gpa);
        const report = try run.run(trial.gpa, trial.arena, trial.io, trial.pool, &ledger, session);
        for (report.statuses) |status| if (status != .complete) return null;
        return report.results;
    }

    /// How far each answer moves from `less` to `more` harmonics, times `share`: a noise, or a share of it, over the whole;
    /// a node's low sidebands over their largest, for the node where that is most. Infinite where one of the two is not there.
    fn moves(trial: Trial, less: ?[]const core.Result, more: ?[]const core.Result, share: f64) Allocator.Error![]Move {
        const made = try trial.arena.alloc(Move, trial.asks.len);
        @memset(made, .{ .by = std.math.inf(f64) });
        const one, const two = .{ less orelse return made, more orelse return made };
        const nodes = trial.session.circuit.nodeCount();
        for (made, trial.session.queries, one, two) |*move, query, before, after| {
            move.* = if (query.analysis == comptime run.tagOf("pnoise")) .{ .by = noiseMove(before.data, after.data) } else signalMove(before, after, nodes);
            move.by *= share;
        }
        return made;
    }
};

/// Gives each period that a `.pac` or a `.pnoise` of `job` has for itself the harmonics its answers need, and says of a
/// typed number whether it is enough. A period that no number finds, or an analysis that is refused, is left to the run,
/// which says why. The rows live in the job's arena.
pub fn settle(gpa: Allocator, io: std.Io, pool: *exec.Pool, deck: *const Deck, notes: *Notes, job: *Job) (Allocator.Error || run.Error)!void {
    const rows = try job.arena.allocator().dupe(Row("pss"), job.session.parameters.pss);
    job.session.parameters.pss = rows;
    for (rows, 0..) |*orbit, index| {
        var passing: std.heap.ArenaAllocator = .init(gpa);
        defer passing.deinit();
        const trial: Trial = try .about(gpa, passing.allocator(), io, pool, job, @intCast(index), null);
        if (trial.asks.len == 0 or orbit.oscillator != null) continue;
        const kind = deck.outline.controls.items[job.asks[trial.asks[0]].control].kind;
        const is_free = kind == .pac or kind == .pnoise;
        const first = orbit.harmonics;
        var here = try trial.with(first);
        if (here == null and !is_free) continue;
        // Per answer about how far it is off: how far it moved from the last number to this one.
        const less = under(first);
        var open = try trial.moves(try trial.with(less), here, shareLeft(less, first));
        // More harmonics than were taken, with which no period was found: then nothing says how far the answer is off.
        var without: u16 = 0;
        while (largestOf(open) >= settled) {
            const now = orbit.harmonics;
            const next = @min(2 * now, harmonics_most);
            if (next == now) break;
            const there = try trial.with(next);
            if (there == null and here != null) {
                without = next / 2;
                break;
            }
            // Whoever types a number is told how far more of them move the answer.
            open = try trial.moves(here, there, if (is_free) shareLeft(now, next) else 1);
            if (largestOf(open) < settled or !is_free) break;
            orbit.harmonics = next;
            here = there;
        }
        if (here == null) orbit.harmonics = first else try say(deck, notes, job, trial, open, orbit.harmonics, first, without, is_free);
    }
}

/// Asks once more where a sweep that has run has the peak of its noise, unless it was asked there: with fewer harmonics,
/// against the answer itself. A sweep's three frequencies may all lie beside what is off.
pub fn atPeaks(gpa: Allocator, io: std.Io, pool: *exec.Pool, deck: *const Deck, notes: *Notes, job: *const Job, results: []const core.Result) (Allocator.Error || run.Error)!void {
    for (job.session.parameters.pss, 0..) |orbit, index| {
        var passing: std.heap.ArenaAllocator = .init(gpa);
        defer passing.deinit();
        const trial: Trial = try .about(gpa, passing.allocator(), io, pool, job, @intCast(index), results);
        if (trial.asks.len == 0 or orbit.oscillator != null) continue;
        const fewer = try trial.with(under(orbit.harmonics)) orelse continue;
        for (trial.asks, fewer) |query, one| {
            const row = results[query].data[peakOf(results[query]) * results[query].varnames.len ..][0..one.data.len];
            const by = noiseMove(one.data, row) * shareLeft(under(orbit.harmonics), orbit.harmonics);
            if (by <= open_noise) continue;
            const card = deck.outline.controls.items[job.asks[query].control].card;
            try notes.warn(&deck.outline.files, .unsettled, card, "at {e:.3} Hz, where it is largest, the noise may still be off by about {e:.1} of itself with {d} harmonics", .{ row[0], by, orbit.harmonics / 2 });
        }
    }
}

// ---- private ----

/// The number of harmonics `more` is held against: half as many, and for the most there are the one under them of those that are tried.
fn under(more: u16) u16 {
    return if (more == harmonics_most) harmonics_under else more / 2;
}

/// The point of a noise's sweep where it is largest.
fn peakOf(noise: core.Result) u32 {
    const columns = noise.varnames.len;
    var peak: u32 = 0;
    for (0..noise.npoints) |point| if (noise.data[point * columns + 1] > noise.data[peak * columns + 1]) {
        peak = @intCast(point);
    };
    return peak;
}

/// What falls as one over the harmonics is still off by its last move where they were doubled, and by more where they were not.
fn shareLeft(less: u16, more: u16) f64 {
    assert(less < more);
    return @as(f64, @floatFromInt(less)) / @as(f64, @floatFromInt(more - less));
}

fn largestOf(moves: []const Move) f64 {
    var largest: f64 = 0;
    for (moves) |move| largest = @max(largest, move.by);
    return largest;
}

/// Of one point: the frequency, the density per root hertz, then each source's share of its square.
fn noiseMove(before: []const f64, after: []const f64) f64 {
    assert(before.len == after.len);
    if (after[1] == 0) return 0;
    var largest = @abs(before[1] / after[1] - 1);
    // Two wrong noises may be alike; all their sources' shares are not.
    for (before[2..], after[2..]) |one, two| largest = @max(largest, @abs(one - two) / (2 * after[1] * after[1]));
    return largest;
}

/// Of one frequency: a row a sideband, the frequency and every unknown, complex, the nodes first. Each node by its own largest, for
/// it may be the one that is wanted, and what a large one beside it hides is no smaller for that.
fn signalMove(before: core.Result, after: core.Result, nodes: usize) Move {
    assert(before.npoints == after.npoints and before.varnames.len == after.varnames.len);
    const middle = after.npoints / 2;
    const reach = @min(middle, sidebands_compared);
    var largest: f64 = 0;
    for (middle - reach..middle + reach + 1) |band| for (0..nodes) |node| {
        const at = 2 * (band * after.varnames.len + 1 + node);
        largest = @max(largest, std.math.hypot(after.data[at], after.data[at + 1]));
    };
    var most: Move = .{ .by = 0 };
    for (0..nodes) |node| {
        var own: f64 = 0;
        var apart: f64 = 0;
        for (middle - reach..middle + reach + 1) |band| {
            const at = 2 * (band * after.varnames.len + 1 + node);
            own = @max(own, std.math.hypot(after.data[at], after.data[at + 1]));
            apart = @max(apart, std.math.hypot(after.data[at] - before.data[at], after.data[at + 1] - before.data[at + 1]));
        }
        if (own > quiet * largest and apart / own > most.by) most = .{ .by = apart / own, .node = @intCast(node) };
    }
    return most;
}

/// Says per card with how many harmonics it is solved where that is not what it starts from, and how far its answer may be off.
fn say(deck: *const Deck, notes: *Notes, job: *const Job, trial: Trial, open: []const Move, harmonics: u16, first: u16, without: u16, is_free: bool) Allocator.Error!void {
    const files = &deck.outline.files;
    const given = harmonics / 2;
    var before: ?u32 = null;
    for (trial.asks) |query| {
        const row = job.asks[query].control;
        // A card is asked at three frequencies, and a `.pac` once a source: it is off by the most of them.
        if (before == row) continue;
        before = row;
        var most: Move = .{ .by = 0 };
        for (trial.asks, open) |other, move| if (job.asks[other].control == row and move.by > most.by) {
            most = move;
        };
        const by = most.by;
        const control = deck.outline.controls.items[row];
        const is_noise = control.kind == .pnoise or control.kind == .hbnoise;
        const what, const of = if (is_noise) .{ "the noise", "itself" } else .{ try notes.arena.allocator().print("a sideband of v({s})", .{job.built.circuit.nodeName(.from(most.node))}), "the largest" };
        const is_open = by > @as(f64, if (is_noise) open_noise else settled);
        if (without > 0 and by >= settled)
            try notes.warn(files, .unsettled, control.card, "solved with {d} harmonics, and with {d} no period is found: nothing says how far {s} is off", .{ given, without, what })
        else if (is_free and is_open)
            try notes.warn(files, .unsettled, control.card, "solved with {d} harmonics, and {s} may still be off by about {e:.1} of {s}", .{ given, what, by, of })
        else if (is_free and harmonics != first)
            try notes.warn(files, .unsettled, control.card, "solved with {d} harmonics: with fewer the answer still moved", .{given})
        else if (is_open and given < periodic.harmonics_max)
            try notes.warn(files, .unsettled, control.card, "with {d} harmonics in place of {d} {s} moves by about {e:.1} of {s}: ask for as many", .{ @min(2 * given, periodic.harmonics_max), given, what, by, of })
        else if (is_open)
            try notes.warn(files, .unsettled, control.card, "with {d} harmonics, the most there are, {s} may be off by about {e:.1} of {s}", .{ given, what, by, of });
    }
}
