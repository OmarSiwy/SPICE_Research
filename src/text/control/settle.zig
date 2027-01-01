//! How many harmonics the period under a small signal or a noise is solved
//! with, where the deck does not say: a job about to run in; the same with
//! as many as its answers need out, and a word where that is not 32 or where
//! an answer still moves. The answers themselves are asked: the first, the
//! middle and the last frequency of each sweep are solved with half of the
//! harmonics and with all of them, and they are doubled from there until
//! nothing moves by a thousandth. Between the three a noise is held to its
//! own sources, once it has run: how far each moves of itself, by its share
//! at every frequency. What a period's own spectrum foretells was tried and
//! is not good enough (`research/periodic/rough.py`). Who types a number
//! gets it, and a warning by the same comparison.
//! Cites: docs/DECISIONS.md NL35.
//!
//! Contents:
//! - `pub const Asked = struct`: what is known of an answer before its sweep.
//! - `pub fn settle(gpa: Allocator, io: std.Io, pool: *exec.Pool, deck: *const Deck, job: *Job) (Allocator.Error || run.Error)![]const Asked`
//! - `pub fn tell(deck: *const Deck, notes: *Notes, job: *const Job, known: []const Asked, report: *const run.Report) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const run = @import("run");
const periodic = @import("periodic.zig");
const root = @import("root.zig");
const Notes = @import("reader").notes.Notes;
const Row = @import("session.zig").Row;
const Deck = root.Deck;
const Job = root.Job;

/// What the three frequencies told of query `query`, to be said once the sweep has run: a word, or nothing; of a noise also `points`, theirs in
/// its sweep, ascending and without a double, `sources`, how far each source's share moved there, of itself, point by point, and `told`, how far
/// off the whole was found to be.
pub const Asked = struct { query: u32, word: []const u8 = "", points: []const u32 = &.{}, sources: []const f64 = &.{}, told: f64 = 0 };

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

/// A source of a noise under this share of the whole is known by its rounding alone.
const rounding = 1e-12;

/// How far an answer moved: of a noise, or of one node's largest sideband.
const Move = struct { by: f64, node: u32 = 0 };

/// What is asked about one period, at three frequencies of each sweep.
const Trial = struct {
    gpa: Allocator,
    /// Where its answers live.
    arena: Allocator,
    io: std.Io,
    pool: *exec.Pool,
    /// The job's query, by row, that each query of `session` asks for, and how many points its sweep has.
    asks: []const u32,
    counts: []const u32,
    /// The period, and those queries alone.
    session: run.Session,
    /// What became of the circuit's elements, where a trial ran equal ones once.
    folded: *?run.Sizes,

    fn about(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, job: *const Job, folded: *?run.Sizes, orbit: u32) Allocator.Error!Trial {
        const asked = job.session;
        var asks: std.ArrayList(u32) = .empty;
        var counts: std.ArrayList(u32) = .empty;
        var queries: std.ArrayList(core.Query) = .empty;
        var signals: std.ArrayList(Row("pac")) = .empty;
        var noises: std.ArrayList(Row("pnoise")) = .empty;
        for (asked.queries, 0..) |query, at| {
            const tag = query.analysis;
            inline for (.{ "pac", "pnoise" }, .{ &signals, &noises }) |name, table| if (tag == comptime run.tagOf(name)) {
                const row = @field(asked.parameters, name)[query.params];
                const sweep = row.sweep;
                const count = sweep.count();
                for (triedOf(count), 0..) |point, number| if (row.periodic == orbit and std.mem.findScalar(u32, triedOf(count)[0..number], point) == null) {
                    const hertz = sweep.frequency(point);
                    var one = row;
                    one.periodic = 0;
                    one.sweep = .{ .scale = .linear, .points = 1, .start = hertz, .stop = hertz };
                    try queries.append(arena, .{ .analysis = tag, .params = @intCast(table.items.len) });
                    try table.append(arena, one);
                    try asks.append(arena, @intCast(at));
                    try counts.append(arena, count);
                };
            };
        }
        var alone = asked;
        alone.overrides = .{};
        alone.queries = queries.items;
        alone.parameters.pss = asked.parameters.pss[orbit..][0..1];
        alone.parameters.pac = signals.items;
        alone.parameters.pnoise = noises.items;
        return .{ .gpa = gpa, .arena = arena, .io = io, .pool = pool, .asks = asks.items, .counts = counts.items, .session = alone, .folded = folded };
    }

    /// The answers with the period solved with `harmonics`; null where one did not come to its end, and with `kept` where its own
    /// transient does not keep that period (DECISIONS P15).
    fn with(trial: Trial, harmonics: u16, kept: bool) (Allocator.Error || run.Error)!?[]const core.Result {
        var session = trial.session;
        var orbit = session.parameters.pss[0];
        periodic.solveWith(&orbit, harmonics);
        orbit.checked = kept;
        session.parameters.pss = &.{orbit};
        const report = try run.run(trial.gpa, trial.arena, trial.io, trial.pool, null, session);
        trial.folded.* = trial.folded.* orelse report.folded;
        for (report.statuses, report.strayed) |status, found| {
            if (status != .complete) return null;
            if (found) |strayed| if (strayed.share >= @TypeOf(strayed).told) return null;
        }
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

    /// Adds to `known`, in `arena`, what the two answers of `pair` say of each noise's sources, times `share`. A source that is under the
    /// rounding of the whole at a frequency is taken for what it was at the others.
    fn sourcesOf(trial: Trial, arena: Allocator, known: *std.ArrayList(Asked), pair: [2]?[]const core.Result, share: f64, open: []const Move) Allocator.Error!void {
        const one, const two = .{ pair[0] orelse return, pair[1] orelse return };
        var first: usize = 0;
        while (first < trial.asks.len) {
            const query = trial.asks[first];
            const tried = std.mem.findNonePos(u32, trial.asks, first, &.{query}) orelse trial.asks.len;
            defer first = tried;
            if (trial.session.queries[first].analysis != comptime run.tagOf("pnoise")) continue;
            const count = two[first].data.len - 2;
            const sources = try arena.alloc(f64, count * (tried - first));
            var told: f64 = 0;
            for (0..count) |source| {
                var largest: f64 = 0;
                for (one[first..tried], two[first..tried], open[first..tried], 0..) |before, after, move, at| {
                    told = @max(told, move.by);
                    const was, const is = .{ before.data[2 + source], after.data[2 + source] };
                    const by = &sources[at * count + source];
                    by.* = if (is > rounding * after.data[1] * after.data[1]) share * @abs(was - is) / (2 * is) else std.math.nan(f64);
                    largest = @max(largest, by.*); // of a number and a NaN it is the number
                }
                for (0..tried - first) |at| if (std.math.isNan(sources[at * count + source])) {
                    sources[at * count + source] = largest;
                };
            }
            const points = try arena.alloc(u32, tried - first);
            var kept: usize = 0;
            for (triedOf(trial.counts[first])) |point| if (std.mem.findScalar(u32, points[0..kept], point) == null) {
                points[kept] = point;
                kept += 1;
            };
            assert(kept == points.len);
            try known.append(arena, .{ .query = query, .points = points, .sources = sources, .told = told });
        }
    }
};

/// Gives each period that a `.pac`, a `.pxf`, a `.pnoise` or a `.ptdnoise` of `job` has for itself the harmonics its answers need, and says of a
/// typed number whether it is enough. A period that no number finds, or an analysis that is refused, is left to the run,
/// which says why. The rows live in the job's arena, and what it returns, for `tell` once the sweeps have run.
pub fn settle(gpa: Allocator, io: std.Io, pool: *exec.Pool, deck: *const Deck, job: *Job, folded: *?run.Sizes) (Allocator.Error || run.Error)![]const Asked {
    var known: std.ArrayList(Asked) = .empty;
    const rows = try job.arena.allocator().dupe(Row("pss"), job.session.parameters.pss);
    job.session.parameters.pss = rows;
    for (rows, 0..) |*orbit, index| {
        var passing: std.heap.ArenaAllocator = .init(gpa);
        defer passing.deinit();
        const trial: Trial = try .about(gpa, passing.allocator(), io, pool, job, folded, @intCast(index));
        if (trial.asks.len == 0 or orbit.oscillator != null) continue;
        const kind = deck.outline.controls.items[job.asks[trial.asks[0]].control].kind;
        const is_free = kind == .pac or kind == .pnoise or kind == .ptdnoise or kind == .pxf;
        const first = orbit.harmonics;
        // Of a typed number whose period is not kept the run says so, and how much more of them would move it is no question.
        var here = try trial.with(first, !is_free);
        if (here == null and !is_free) continue;
        // Per answer about how far it is off: how far it moved from the last number to this one.
        const less = if (first == harmonics_most) harmonics_under else first / 2;
        // The last two answers that were held against each other, and what the later one is still off by, over their move.
        var pair = [2]?[]const core.Result{ try trial.with(less, false), here };
        var share = shareLeft(less, first);
        var open = try trial.moves(pair[0], here, share);
        // More harmonics than were taken, with which no period was found: then nothing says how far the answer is off.
        var without: u16 = 0;
        while (largestOf(open) >= settled) {
            const now = orbit.harmonics;
            const next = @min(2 * now, harmonics_most);
            if (next == now) break;
            const there = try trial.with(next, false);
            if (there == null and here != null) {
                without = next / 2;
                break;
            }
            // Whoever types a number is told how far more of them move the answer.
            share = if (is_free) shareLeft(now, next) else 1;
            pair = .{ here, there };
            open = try trial.moves(here, there, share);
            if (largestOf(open) < settled or !is_free) break;
            periodic.solveWith(orbit, next);
            here = there;
        }
        if (here == null) {
            periodic.solveWith(orbit, first);
            continue;
        }
        try addWords(deck, job, &known, trial, open, orbit.harmonics, first, without, is_free);
        try trial.sourcesOf(job.arena.allocator(), &known, pair, share, open);
    }
    return known.items;
}

/// Says what was found before the sweeps ran, and where a noise may be off between the frequencies that were tried: there a source may be most
/// of it that was little of it at all three. How far that source moves, of itself, is known on either side, and its share at every frequency.
/// Nothing about a period that its own transient does not keep: that has been said, and a number for what stands on it is worth nothing.
pub fn tell(deck: *const Deck, notes: *Notes, job: *const Job, known: []const Asked, report: *const run.Report) Allocator.Error!void {
    for (known) |asked| {
        if (report.strayed[asked.query]) |strayed| if (strayed.share >= @TypeOf(strayed).told) continue;
        const control = deck.outline.controls.items[job.asks[asked.query].control];
        if (asked.word.len > 0) try notes.warn(&deck.outline.files, .unsettled, control.card, "{s}", .{asked.word});
        if (asked.points.len == 0) continue;
        const swept = report.results[asked.query];
        const columns = swept.varnames.len;
        var most: f64 = @max(open_noise, asked.told);
        var where: ?f64 = null;
        for (0..swept.npoints) |point| {
            const row = swept.data[point * columns ..][0..columns];
            var side: usize = 0;
            while (side + 2 < asked.points.len and point > asked.points[side + 1]) side += 1;
            const other = @min(side + 1, asked.points.len - 1);
            const span = @max(1, asked.points[other] - asked.points[side]);
            const way = @as(f64, @floatFromInt(point - asked.points[side])) / @as(f64, @floatFromInt(span));
            var off: f64 = 0;
            for (asked.sources[side * (columns - 2) ..][0 .. columns - 2], asked.sources[other * (columns - 2) ..][0 .. columns - 2], row[2..]) |near, far, share|
                off += (near + way * (far - near)) * share / (row[1] * row[1]);
            if (off > most) most, where = .{ off, row[0] };
        }
        if (where) |hertz| try notes.warn(&deck.outline.files, .unsettled, control.card, "at {e:.3} Hz the noise may be off by about {e:.1} of itself, more than where its sweep was tried", .{ hertz, most });
    }
}

// ---- private ----

/// The points of a sweep of `count` that are tried.
fn triedOf(count: u32) [3]u32 {
    return .{ 0, count / 2, count - 1 };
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

/// Adds to `known` a word per card: with how many harmonics it is solved where that is not what it starts from, and how far its answer may be off.
fn addWords(deck: *const Deck, job: *Job, known: *std.ArrayList(Asked), trial: Trial, open: []const Move, harmonics: u16, first: u16, without: u16, is_free: bool) Allocator.Error!void {
    const arena = job.arena.allocator();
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
        const is_noise = control.kind == .pnoise or control.kind == .hbnoise or control.kind == .ptdnoise;
        const is_transfer = control.kind == .pxf or control.kind == .hbxf;
        const what, const of = if (is_noise) .{ "the noise", "itself" } else .{ try arena.print("{s}({s})", .{ if (is_transfer) "a transfer from v" else "a sideband of v", job.built.circuit.nodeName(.from(most.node)) }), "the largest" };
        const is_open = by > @as(f64, if (is_noise) open_noise else settled);
        const word = if (without > 0 and by >= settled)
            try arena.print("solved with {d} harmonics, and with {d} no period is found: nothing says how far {s} is off", .{ given, without, what })
        else if (is_free and is_open)
            try arena.print("solved with {d} harmonics, and {s} may still be off by about {e:.1} of {s}", .{ given, what, by, of })
        else if (is_free and harmonics != first)
            try arena.print("solved with {d} harmonics: with fewer the answer still moved", .{given})
        else if (is_open and given < periodic.harmonics_max)
            try arena.print("with {d} harmonics in place of {d} {s} moves by about {e:.1} of {s}: ask for as many", .{ @min(2 * given, periodic.harmonics_max), given, what, by, of })
        else if (is_open)
            try arena.print("with {d} harmonics, the most there are, {s} may be off by about {e:.1} of {s}", .{ given, what, by, of })
        else
            "";
        if (word.len > 0) try known.append(arena, .{ .query = query, .word = word });
    }
}
