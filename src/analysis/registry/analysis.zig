//! The contract of an analysis file (`src/analysis/<name>.zig`): what it
//! must declare, and the row the registry keeps of it.
//! Cites: build brief 4.5 ("Analysis contract"); docs/ARCHITECTURE.md
//! section 6.2.
//!
//! Contents:
//! - `pub const required`: the declarations every analysis file has.
//! - `pub const Prerequisites = struct`: the queries one row needs run first, at most `max`.
//! - `pub const Lanes = struct`: the lanes of one batch, as session rows.
//!     - `pub fn count(lanes: Lanes) u32`, `pub fn parameterRow(lanes: Lanes, lane: usize) u32`
//!     - `pub fn prerequisite(lanes: Lanes, lane: usize, index: usize) core.QueryId`
//! - `pub const Waveform = struct`: the points a row publishes over time.
//!     - `pub fn append(waveform: *Waveform, gpa: std.mem.Allocator, time: f64, values: []const f64, lane: usize, lane_count: usize) std.mem.Allocator.Error!bool`
//!     - `pub fn clear(waveform: *Waveform) void`, `pub fn lend(waveform: *const Waveform, result: *core.Result) void`, `pub fn deinit(waveform: *Waveform, gpa: std.mem.Allocator) void`
//! - `pub const Lack = enum`: what had no room for a point more.
//! - `pub const Steps = struct`: what a row's time loop did.
//! - `pub const Push = struct`: what a small push of a period that was found does.
//! - `pub const Strayed = struct`: how far a period that was found is from its own transient.
//!     - `pub const told`: from how far on that is told.
//!     - `pub fn isTold(strayed: Strayed) bool`
//! - `pub const Excess = struct`: a number past what the core holds.
//! - `pub const Outcome = struct`: the session's tables a lane batch writes its results into.
//!     - `pub fn remember(outcome: Outcome, stage: *const assembly.Stage, lane: usize, row: core.QueryId) void`
//!     - `pub fn end(outcome: Outcome, row: core.QueryId) void`
//!     - `pub fn remind(outcome: Outcome, stage: *assembly.Stage, lane: usize, row: core.QueryId) void`
//!     - `pub fn tellSolves(outcome: Outcome, row: core.QueryId, iterations: u64, krylov: Krylov, small_pivot: ?u32) void`
//! - `pub const Krylov`: what N2's solves of a batch did (`torn_krylov.Totals`).
//! - `pub fn Entry(comptime Linked: type) type`: the registry's row of one analysis.
//! - `pub fn entry(comptime M: type, comptime path: []const u8, comptime Linked: type) Entry(Linked)`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const torn_krylov = @import("torn_krylov");
const integrate = @import("integrate");
const nonlinear = @import("nonlinear");
const assembly = @import("assembly");
const conform = @import("conform.zig");

/// The queries one row of an analysis needs run first, as its `depends`
/// returns them: each names an analysis as its file is named and a row of
/// that analysis's parameter table. An analysis file cannot name another
/// one's registry tag (the registry is generated from the files), so the
/// spine resolves the name and hands the scheduler the (tag, row) pairs.
pub const Prerequisites = struct {
    /// The most queries one row may need first.
    pub const max = 4;
    analyses: [max][]const u8 = @splat(""),
    params: [max]u32 = @splat(0),
    count: u8 = 0,
};

/// A number a caller names that is past what the core holds: the harmonics a period is solved with, the samples of a period
/// that a small signal is about, or the sidebands wanted of it. An analysis with such a one declares
/// `excess(context, lanes, table, outcome) ?Excess`, and the spine refuses the batch by it before it runs.
pub const Excess = struct { what: enum { harmonics, samples, sidebands }, asked: u32, most: u32 };

/// The lanes of one batch as the spine hands them to its analysis: lane `l`
/// is the session row `rows[l]`, whose query is `queries[rows[l].index()]`.
/// Views into the spine's tables, valid for the batch.
pub const Lanes = struct {
    rows: []const core.QueryId,
    /// The query of every row of the session.
    queries: []const core.Query,
    /// Row `r` needs rows `prerequisites[prerequisite_starts[r] ..
    /// prerequisite_starts[r + 1]]` first, in the order its `depends`
    /// named them: views of the schedule, empty where no row of the
    /// session needs another.
    prerequisite_starts: []const u32 = &.{},
    prerequisites: []const core.QueryId = &.{},

    /// Lanes in the batch.
    pub fn count(lanes: Lanes) u32 {
        assert(lanes.rows.len >= 1);
        return @intCast(lanes.rows.len);
    }

    /// The row of its analysis's parameter table that lane `lane` runs.
    /// Asserts that the lane exists.
    pub fn parameterRow(lanes: Lanes, lane: usize) u32 {
        assert(lane < lanes.rows.len);
        return lanes.queries[lanes.rows[lane].index()].params;
    }

    /// The session row of the `index`-th query lane `lane`'s `depends`
    /// named; its results are in the session's tables before the batch runs.
    /// Asserts that the lane exists and has that prerequisite.
    pub fn prerequisite(lanes: Lanes, lane: usize, index: usize) core.QueryId {
        const row = lanes.rows[lane].index();
        const first = lanes.prerequisite_starts[row];
        assert(first + index < lanes.prerequisite_starts[row + 1]);
        return lanes.prerequisites[first + index];
    }
};

/// The points a row publishes over time, a transient's waveform.
pub const Waveform = struct {
    /// Point-major: each point's time, then the row's values: those of
    /// `kept`, or the column count of the analysis's `schema` less the time.
    /// Grown with the allocator the analysis's `run` is given; the spine frees it.
    points: std.ArrayList(f64) = .empty,
    /// The entries `append` keeps, in this order; empty for every one. The caller's.
    kept: []const core.UnknownId = &.{},
    /// The time of every event located on the row's dense output and
    /// settled (a step cut there, or landed on), in order; grown and freed
    /// the same way.
    events: std.ArrayList(f64) = .empty,
    /// Why a card that a plan names stopped, and when; there is no point then.
    lacked: exec.Room = .{},
    /// What a long list asks the system through whether it may grow; null asks nothing.
    io: ?std.Io = null,
    /// What had no room for a point more.
    lacks: Lack = .nothing,
    /// The disk that takes the points once they are many, a block at a time, or, where they stay in memory, that will take the answers made of them. The caller's; null asks no disk.
    spool: ?*core.Spool = null,
    stays: bool = false,
    /// Those points on their way, and `points` the last block of them; and where they lie once the run has ended, the last block among them.
    stream: ?core.Stream = null,
    whole: []const f64 = &.{},
    /// The time from which on somebody reads the points: of a long run those before it are let go.
    from: f64 = 0,

    /// How often the points lie in memory on their way to the caller: as they grow, the run's copy and the reader's.
    const copies = 3;
    /// The bytes from which on each growth asks what is free in memory, and on the disk for the answers' file, for the system grants what it does not have and then ends whoever uses it;
    /// and those from which on a growth refused ends the run, where the points of a shorter one are not worth keeping.
    const asks_from = 256 << 20;
    const keeps_from = 1 << 20;

    /// Appends one point: `time`, then lane `lane`'s value of every entry
    /// `kept`, of all where it is empty,
    /// of `values` (entries of `lane_count` lanes, adjacent). False where there is no room for
    /// it: then none follows, and the run is to end as it stands. Errors: `OutOfMemory`, with nothing appended.
    pub fn append(waveform: *Waveform, gpa: std.mem.Allocator, time: f64, values: []const f64, lane: usize, lane_count: usize) std.mem.Allocator.Error!bool {
        assert(lane < lane_count);
        assert(values.len % lane_count == 0);
        const entries = if (waveform.kept.len > 0) waveform.kept.len else values.len / lane_count;
        if (waveform.points.capacity - waveform.points.items.len < entries + 1 and !try waveform.grow(gpa, entries + 1)) return false;
        waveform.points.appendAssumeCapacity(time);
        if (waveform.kept.len > 0) {
            for (waveform.kept) |unknown| waveform.points.appendAssumeCapacity(values[core.lanes.laneIndex(unknown.index(), lane, lane_count)]);
        } else if (lane_count == 1) waveform.points.appendSliceAssumeCapacity(values) else {
            for (0..entries) |index| waveform.points.appendAssumeCapacity(values[core.lanes.laneIndex(index, lane, lane_count)]);
        }
        return true;
    }

    /// Forgets every point.
    pub fn clear(waveform: *Waveform) void {
        waveform.points.clearRetainingCapacity();
        if (waveform.stream) |*stream| stream.clear();
    }

    /// Gives `result`, a table of none of these points where they lie on a disk, all of them as they lie there.
    pub fn lend(waveform: *const Waveform, result: *core.Result) void {
        if (waveform.whole.len == 0) return;
        result.npoints, result.data, result.spool = .{ waveform.whole.len / result.varnames.len, waveform.whole, waveform.spool };
    }

    /// Frees what is in memory. What lies on a disk is its owner's.
    pub fn deinit(waveform: *Waveform, gpa: std.mem.Allocator) void {
        if (waveform.stream) |*stream| stream.drop();
        waveform.points.deinit(gpa);
        waveform.events.deinit(gpa);
    }

    /// Puts the points on the disk once there are enough of them, and has room for `count` more numbers then; false where they stay in memory.
    fn spill(waveform: *Waveform, gpa: std.mem.Allocator, count: usize) std.mem.Allocator.Error!bool {
        const spool = waveform.spool orelse return false;
        const points = waveform.points.items;
        if (waveform.stays or waveform.stream == null and points.len * @sizeOf(f64) < spool.begins_at) return false;
        if (points[points.len - count] < waveform.from) {
            // Nobody reads these. The later half stays, for whoever asks how the last steps went.
            const gone = points.len / count / 2 * count;
            waveform.points.replaceRangeAssumeCapacity(0, gone, &.{});
            return gone > 0;
        }
        if (waveform.stream == null) waveform.stream = spool.begin();
        const stream = if (waveform.stream) |*made| made else return false;
        if (!stream.write(points)) {
            // What lies there comes back for good where memory has room for all of it, for the disk would take it once more and not a block behind it; else the run ends.
            if (stream.length > 0 and !waveform.recall(gpa)) waveform.lacks = .disk else {
                stream.drop();
                waveform.stream, waveform.stays = .{ null, true };
            }
            return false;
        }
        const block = @max(count, core.Spool.block_bytes / @sizeOf(f64));
        if (waveform.points.capacity > 2 * block) waveform.points.clearAndFree(gpa) else waveform.points.clearRetainingCapacity();
        try waveform.points.ensureTotalCapacityPrecise(gpa, block / count * count);
        return true;
    }

    /// Puts what lies on the disk before `points` again; false where memory has no room for that and what follows.
    fn recall(waveform: *Waveform, gpa: std.mem.Allocator) bool {
        const before = waveform.stream.?.length / @sizeOf(f64);
        const due = before + waveform.points.items.len;
        if (waveform.io) |io| if (core.freeMemory(io)) |free| if (free < copies * @sizeOf(f64) * (due + due / 2)) return false;
        var all = std.ArrayList(f64).initCapacity(gpa, due) catch return false;
        if (!waveform.stream.?.read(all.addManyAsSliceAssumeCapacity(before))) {
            all.deinit(gpa);
            return false;
        }
        all.appendSliceAssumeCapacity(waveform.points.items);
        waveform.points.deinit(gpa);
        waveform.points = all;
        return true;
    }

    /// Makes room for `count` more numbers, and says whether there is any.
    noinline fn grow(waveform: *Waveform, gpa: std.mem.Allocator, count: usize) std.mem.Allocator.Error!bool {
        if (waveform.lacks != .nothing) return false;
        if (try waveform.spill(gpa, count)) return true;
        if (waveform.lacks != .nothing) return false;
        const held = @sizeOf(f64) * (waveform.points.items.len + count);
        if (held >= asks_from) {
            if (waveform.spool) |spool| if (spool.free()) |free| if (free < spool.written * (held + held / 2)) {
                waveform.lacks = .disk;
            };
            if (waveform.io) |io| if (core.freeMemory(io)) |free| if (free < copies * (held + held / 2)) {
                waveform.lacks = .memory;
            };
        }
        if (waveform.lacks == .nothing) waveform.points.ensureUnusedCapacity(gpa, count) catch |err| {
            if (held < keeps_from) return err;
            waveform.lacks = .memory;
        };
        return waveform.lacks == .nothing;
    }
};

/// What had no room for a point more.
pub const Lack = enum { nothing, memory, disk };

/// What a row's time loop did: its steps, solves and events.
pub const Steps = struct {
    accepted: u32 = 0,
    rejected: u32 = 0,
    unresolved: integrate.clock.Unresolved = .{},
    /// Of a run that failed for want of room for its next point, what had none.
    lacks: Lack = .nothing,
    /// Of a run that failed, the row's crossing whose turns undid themselves then, by its place among them; null for none (DECISIONS SC22).
    restless: ?u32 = null,
    /// Of a run that failed, the node that moved most over its last two steps and that no source gives its volts; null where none moved, and of a window of steps.
    moved: ?core.UnknownId = null,
    /// Of a run that failed, the first device whose model stops at the last point tried, counted through the batches in their order; `maxInt` for none, and of a window of steps.
    stopped: u32 = std.math.maxInt(u32),
    /// The first device, counted so too, that stands so far forward at the start that its charge is of a current that no part has (`assembly.startCharges`); `maxInt` for none.
    forward: u32 = std.math.maxInt(u32),
    /// Newton iterations over every attempt; each factors once unless its factor stands.
    iterations: u32 = 0,
    /// Newton iterations that had to follow one another: every one, or the
    /// rounds of a window of steps, where the plan's `window` ran.
    rounds: u32 = 0,
    /// Steps of a window moved in time while under iteration.
    moves: u32 = 0,
    /// Factors the row needed: one per iteration, or, where the matrix
    /// depends on the step weight alone (no device), one per change of its
    /// own weight (the factor cache); a batch may factor its other lanes too.
    factors: u32 = 0,
    /// Attempts whose own step weight changed, so its companion was restamped.
    restamps: u32 = 0,
    /// Transistors and other device instances evaluated by those iterations: all
    /// of them at each, or those a replay woke (`plan.Bypass.budget`).
    evaluations: u64 = 0,
    /// Events located on the dense output and settled.
    events: u32 = 0,
};

/// What a small push of a period that was found does (`periodic.lasting`, docs/DECISIONS.md P25).
pub const Push = struct {
    /// What it grows by in a period, as a natural logarithm; zero where none is seen to grow.
    growth: f64 = 0,
    /// The unknown that it moves most of all volts, and the one that goes the other way by at least half of that, or `.none`.
    moved: [2]core.UnknownId = .{ .none, .none },
    /// Whether it comes back turned over: what repeats is then two periods long.
    doubles: bool = false,
    /// Whether it moves equal parts of a folded circuit against each other; and, where nothing grows, whether some way for them to part was not looked at.
    apart: bool = false,
    partly: bool = false,
};

/// The unknown whose mean or first harmonic over a period is furthest from the one found, and how far, over its swing.
pub const Strayed = struct {
    unknown: core.UnknownId = .from(0),
    share: f64 = 0,
    /// A step of its own transient did not converge: nothing was compared.
    unsolved: bool = false,
    push: Push = .{},
    /// Under several tones: the product that `share` of itself is still moved of, by its harmonic of each tone.
    product: ?[8]i16 = null,

    /// Whether `share` is between two periods by steps, of which the finer is given: nearer than that by itself.
    halved: bool = false,

    /// From here on the period does not stand: its samples are too few.
    pub const told = 3e-3;

    /// Whether the period is told to be off: one by steps from twice as far on, for what is given is the nearer of its two.
    pub fn isTold(strayed: Strayed) bool {
        const line: f64 = if (strayed.halved) 2 * told else told;
        return !(strayed.share < line);
    }
};

/// The session's tables a lane batch writes its results into, one entry
/// per session row: a batch writes only the rows of its own lanes, so
/// batches that run at once never write one entry. Owned by the spine.
pub const Outcome = struct {
    /// Row `r`'s published values at `values[r * width ..][0..width]`, where
    /// `width` is the column count of the analysis's `schema` on the circuit.
    values: []f64,
    /// Laid out as `values`: where the operating point of row `r` starts, not a number where nobody knows one. Empty for no row.
    starts: []const f64 = &.{},
    /// Whether row `r` is an operating point at which other runs of its circuit may start (`operating_point.near.isAlone`). Empty: nobody asks.
    alone: []bool = &.{},
    /// Whether row `r` met its analysis's acceptance test.
    converged: []bool,
    /// Iterations row `r` ran.
    iterations: []u16,
    /// How row `r`'s operating point was reached: the rung of the
    /// continuation ladder it converged on and the Newton iterations each
    /// rung took.
    continuation: []nonlinear.continuation.Record,
    /// Row `r`'s points over time, for an analysis that publishes a waveform.
    waveforms: []Waveform = &.{},
    /// What row `r`'s time loop did, for an analysis that steps in time.
    steps: []Steps = &.{},
    /// What N2's solves did for row `r`'s lane batch (the batch's totals on
    /// each of its rows), for an analysis that factors with the member the
    /// plan names; zero where N2 did not run.
    krylov: []Krylov = &.{},
    /// The last unknown whose pivot some factor of row `r` took under
    /// `pivtol`, or null (DECISIONS K26); an analysis that iterates writes it.
    small_pivots: []?core.UnknownId = &.{},
    /// How far a period that row `r` found is from its own transient (DECISIONS P15); null where none was run. Empty: nobody asks.
    strayed: []?Strayed = &.{},
    /// The positions that the devices of row `r`'s operating point hold, a stage's (`Layout.positions`) for each row: a switch inside its band
    /// stands as the point was found with, and its volts do not tell. Empty where no device holds one.
    remembered: []f64 = &.{},

    /// Keeps the positions of `stage`'s lane `lane` as row `row`'s.
    pub fn remember(outcome: Outcome, stage: *const assembly.Stage, lane: usize, row: core.QueryId) void {
        if (outcome.remembered.len == 0) return;
        var next = row.index() * (outcome.remembered.len / outcome.converged.len);
        for (stage.positions) |own| for (own[0]..own[0] + own[1]) |at| {
            outcome.remembered[next] = stage.state.committed[core.lanes.laneIndex(at, lane, stage.lane_count)];
            next += 1;
        };
    }

    /// Gives lane `lane` of `stage` the positions of row `row`, an operating point: its accepted point is to be that one's.
    pub fn remind(outcome: Outcome, stage: *assembly.Stage, lane: usize, row: core.QueryId) void {
        if (outcome.remembered.len == 0) return;
        var next = row.index() * (outcome.remembered.len / outcome.converged.len);
        for (stage.positions) |own| for (own[0]..own[0] + own[1]) |at| {
            stage.state.committed[core.lanes.laneIndex(at, lane, stage.lane_count)] = outcome.remembered[next];
            next += 1;
        };
    }

    /// The last point of row `row` is there. Those that went to a disk are `whole` from now on, and none is in `points`; a row that lacked room has not converged.
    pub fn end(outcome: Outcome, row: core.QueryId) void {
        const waveform = &outcome.waveforms[row.index()];
        if (waveform.stream) |*stream| if (waveform.points.items.len > 0) {
            const due = stream.length / @sizeOf(f64) + waveform.points.items.len;
            waveform.whole = stream.end(waveform.points.items) orelse &.{};
            if (waveform.whole.len < due) waveform.lacks = .disk;
            waveform.stream = null;
            waveform.points.clearRetainingCapacity();
        };
        if (waveform.lacks != .nothing) outcome.converged[row.index()], outcome.steps[row.index()].lacks = .{ false, waveform.lacks };
    }

    /// Writes what row `row`'s Newton iterations and their solver did: the
    /// iterations, saturated, N2's totals, and the number of the unknown
    /// whose pivot a factor took under `pivtol`; the last two where the
    /// session has a table for them.
    pub fn tellSolves(outcome: Outcome, row: core.QueryId, iterations: u64, krylov: Krylov, small_pivot: ?u32) void {
        outcome.iterations[row.index()] = @intCast(@min(iterations, std.math.maxInt(u16)));
        if (outcome.krylov.len != 0) outcome.krylov[row.index()] = krylov;
        if (outcome.small_pivots.len != 0) outcome.small_pivots[row.index()] = if (small_pivot) |unknown| .from(unknown) else null;
    }
};

/// What N2's solves of one lane batch did: Krylov steps, solves, direct fallbacks, multiply-adds.
pub const Krylov = torn_krylov.Totals;

/// The declarations every analysis file has. Every function's type is fixed
/// here, from the file's own `Params`; the type of `run`'s context alone is
/// the file's to choose.
pub const required = [_]conform.Required{
    .{ .name = "name", .signature = "pub const name: []const u8", .shape = .text },
    .{ .name = "Params", .signature = "pub const Params: type", .shape = .type_declaration },
    .{ .name = "requires", .signature = "pub const requires: core.requirements.Set", .shape = .{ .exactly = core.requirements.Set } },
    .{ .name = "family", .signature = "pub const family = .<tag of plan.Family>", .shape = .literal },
    .{ .name = "iterations_estimate", .signature = "pub const iterations_estimate: u32", .shape = .count },
    .{ .name = "depends", .signature = "pub fn depends(params: Params) registry.analysis.Prerequisites", .shape = .{ .signature = Depends } },
    .{ .name = "run", .signature = "pub fn run(gpa: Allocator, context: <its own>, lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void", .shape = .{ .partial = Run } },
};

/// The registry's row of one analysis: the plain data a scheduler and a
/// planner read without instantiating the analysis. `Linked` is unused: an
/// analysis names no file of another registry, and the parameter keeps the
/// two contracts one shape for the generator.
pub fn Entry(comptime Linked: type) type {
    comptime assert(Linked == void);
    return struct {
        name: []const u8,
        requires: core.requirements.Set,
    };
}

/// Checks the file at `path` against `required` and returns its row. A file
/// that does not conform fails the build with a message naming `path`.
pub fn entry(comptime M: type, comptime path: []const u8, comptime Linked: type) Entry(Linked) {
    comptime conform.conform(M, path, &required, Linked);
    return .{ .name = M.name, .requires = M.requires };
}

// ---- private ----

/// The type of `depends`: the queries one parameter row needs run first.
fn Depends(comptime M: type) type {
    return fn (params: M.Params) Prerequisites;
}

/// The types of `run`, as the spine calls it once per lane batch: the
/// allocator, the context (whose type is the file's own), the batch's
/// lanes, the analysis's parameter table and the session's result tables.
fn Run(comptime M: type) conform.Partial {
    return .{
        .params = &.{ std.mem.Allocator, null, Lanes, []const M.Params, Outcome },
        .result = std.mem.Allocator.Error!void,
    };
}
