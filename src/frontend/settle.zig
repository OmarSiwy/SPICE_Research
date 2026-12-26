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

/// What is asked about one period, at three frequencies of each sweep.
// ponytail: a tank narrower than a sweep's half can hide between them; the whole sweep in their place costs what the answer does.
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

    fn about(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, job: *const Job, orbit: u32) Allocator.Error!Trial {
        const asked = job.session;
        var asks: std.ArrayList(u32) = .empty;
        var queries: std.ArrayList(core.Query) = .empty;
        var signals: std.ArrayList(Row("pac")) = .empty;
        var noises: std.ArrayList(Row("pnoise")) = .empty;
        for (asked.queries, 0..) |query, at| {
            const tag = query.analysis;
            inline for (.{ "pac", "pnoise" }, .{ &signals, &noises }) |name, table| if (tag == comptime run.tagOf(name)) {
                var row = @field(asked.parameters, name)[query.params];
                if (row.periodic != orbit) continue;
                row.periodic = 0;
                const sweep = row.sweep;
                const last = sweep.count() - 1;
                for ([_]u32{ 0, (last + 1) / 2, last }, 0..) |point, number| {
                    if (number > 0 and point == 0 or number == 2 and point == (last + 1) / 2) continue;
                    const hertz = sweep.frequency(point);
                    row.sweep = .{ .scale = .linear, .points = 1, .start = hertz, .stop = hertz };
                    try queries.append(arena, .{ .analysis = tag, .params = @intCast(table.items.len) });
                    try table.append(arena, row);
                    try asks.append(arena, @intCast(at));
                }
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

    /// How far each answer moves from `less` to `more` harmonics: a noise, or a share of it, over the whole; the low
    /// sidebands' volts over the largest of them. Infinite where one of the two is not there.
    fn moves(trial: Trial, less: ?[]const core.Result, more: ?[]const core.Result) Allocator.Error![]f64 {
        const made = try trial.arena.alloc(f64, trial.asks.len);
        @memset(made, std.math.inf(f64));
        const one, const two = .{ less orelse return made, more orelse return made };
        const nodes = trial.session.circuit.nodeCount();
        for (made, trial.session.queries, one, two) |*by, query, before, after|
            by.* = if (query.analysis == comptime run.tagOf("pnoise")) noiseMove(before.data, after.data) else signalMove(before, after, nodes);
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
        const trial: Trial = try .about(gpa, passing.allocator(), io, pool, job, @intCast(index));
        if (trial.asks.len == 0 or orbit.oscillator != null) continue;
        const kind = deck.outline.controls.items[job.asks[trial.asks[0]].control].kind;
        const is_free = kind == .pac or kind == .pnoise;
        const first = orbit.harmonics;
        var here = try trial.with(first);
        if (here == null and !is_free) continue;
        // Per answer about how far it is off: how far it moved from the last number to this one.
        var open = try trial.moves(try trial.with(first / 2), here);
        // More harmonics than were taken, with which no period was found: then nothing says how far the answer is off.
        var without: u16 = 0;
        while (std.mem.max(f64, open) >= settled) {
            const now = orbit.harmonics;
            const next = @min(2 * now, 2 * periodic.harmonics_max);
            if (next == now) break;
            const there = try trial.with(next);
            if (there == null and here != null) {
                without = next / 2;
                break;
            }
            const moved = try trial.moves(here, there);
            if (std.mem.max(f64, moved) < settled or !is_free) {
                open = moved;
                break;
            }
            // What falls as one over the harmonics is still off by its last move where they were doubled, and by more where they were not.
            for (moved) |*one| one.* *= @as(f64, @floatFromInt(now)) / @as(f64, @floatFromInt(next - now));
            open = moved;
            orbit.harmonics = next;
            here = there;
        }
        if (here == null) orbit.harmonics = first else try say(deck, notes, job, trial, open, orbit.harmonics, first, without, is_free);
    }
}

// ---- private ----

/// Of one point: the frequency, the density per root hertz, then each source's share of its square.
fn noiseMove(before: []const f64, after: []const f64) f64 {
    assert(before.len == after.len);
    if (after[1] == 0) return 0;
    var largest = @abs(before[1] / after[1] - 1);
    // Two wrong noises may be alike; all their sources' shares are not.
    for (before[2..], after[2..]) |one, two| largest = @max(largest, @abs(one - two) / (2 * after[1] * after[1]));
    return largest;
}

/// Of one frequency: a row a sideband, the frequency and every unknown, complex, the nodes first.
fn signalMove(before: core.Result, after: core.Result, nodes: usize) f64 {
    assert(before.npoints == after.npoints and before.varnames.len == after.varnames.len);
    const middle = after.npoints / 2;
    const reach = @min(middle, sidebands_compared);
    var largest: f64 = 0;
    var apart: f64 = 0;
    for (middle - reach..middle + reach + 1) |band| {
        const start = 2 * band * after.varnames.len;
        for (0..nodes) |node| {
            const at = start + 2 * (1 + node);
            largest = @max(largest, std.math.hypot(after.data[at], after.data[at + 1]));
            apart = @max(apart, std.math.hypot(after.data[at] - before.data[at], after.data[at + 1] - before.data[at + 1]));
        }
    }
    return if (largest == 0) 0 else apart / largest;
}

/// Says per card with how many harmonics it is solved where that is not what it starts from, and how far its answer may be off.
fn say(deck: *const Deck, notes: *Notes, job: *const Job, trial: Trial, open: []const f64, harmonics: u16, first: u16, without: u16, is_free: bool) Allocator.Error!void {
    const files = &deck.outline.files;
    const given = harmonics / 2;
    var before: ?u32 = null;
    for (trial.asks) |query| {
        const row = job.asks[query].control;
        // A card is asked at three frequencies, and a `.pac` once a source: it is off by the most of them.
        if (before == row) continue;
        before = row;
        var by: f64 = 0;
        for (trial.asks, open) |other, one| if (job.asks[other].control == row) {
            by = @max(by, one);
        };
        const control = deck.outline.controls.items[row];
        const is_noise = control.kind == .pnoise or control.kind == .hbnoise;
        const what, const of = if (is_noise) .{ "the noise", "itself" } else .{ "a sideband", "the largest" };
        const is_open = by > @as(f64, if (is_noise) open_noise else settled);
        if (without > 0 and by >= settled)
            try notes.warn(files, .unsettled, control.card, "solved with {d} harmonics, and with {d} no period is found: {s} moved by {e:.1} of {s} from half as many, and nothing says how far it is off", .{ given, without, what, by, of })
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
