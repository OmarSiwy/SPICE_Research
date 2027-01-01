//! The periodic steady state: a circuit, one parameter row per lane (the
//! period or its guess, the start, the grid and the harmonics, and for an
//! autonomous circuit the phase condition) and the accuracy options in; per
//! lane one period of the steady state out: its points with their times
//! (the period is the last point's time), the state at t = 0 as the row's
//! values, whether it converged and its iterations. Two solvers, the row's
//! choice or the plan's (`plan.Steady`): shooting, Newton on `x(T) - x(0) = 0` with the
//! fixed-grid trapezoid as the flow and each update from a few products with
//! its map (`periodic.Flow`, `steady.shooting`), the lanes stepping
//! together; harmonic balance, Newton on the collocation residual of one
//! period's `2K + 1` samples, the samples the lanes of one device stage
//! and each lane solved on its own (`periodic.Balance`). An autonomous
//! circuit adds its period as an unknown, pinned by `x(0)[entry] = level`.
//! Shooting's start is the row's operating point or given unknowns;
//! harmonic balance starts a driven circuit at that point in every sample
//! and an oscillator at one period of the flow from it. Each lane is
//! decided on its own, so its bytes are its run alone. A period is told where
//! its run in time (P15) or a small push (P25) leaves it.
//! Cites: circuit-sim-by-hand `analyses/07-harmonic-balance.md` and
//! `08-shooting-pss-and-oscillators.md`; build brief 3 (the incumbent's
//! "shooting or harmonic balance for periodic steady state") and decision
//! 6.4; docs/DECISIONS.md P1 to P6.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const drops_positions`, `pub const family`
//! - `pub const iterations_estimate`: the planner's guess of a row's Newton iterations.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Steady = enum(u8)`: the two solvers.
//! - `pub const Start = union(enum)`: where a lane's first guess comes from.
//! - `pub const Oscillator = struct`: the phase condition of an autonomous circuit.
//! - `pub const Stepping = enum(u8)`: the steps that shooting takes.
//! - `pub const Params = struct`: one periodic steady state.
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn Context(comptime T: type) type`: what one lane batch runs on.
//! - `pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn excess(context: anytype, lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) ?registry.analysis.Excess`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const probe = @import("probe");
const exec = @import("exec");
const steady = @import("steady");
const rowWithin = @import("nonlinear").newton.rowWithin;
const device = @import("device");
const assembly = @import("assembly");
const technique = @import("technique");
const registry = @import("registry");
const periodic = @import("periodic");
const kept = periodic.kept;
const stepped = periodic.stepped;
const laneIndex = core.lanes.laneIndex;
const linear = @import("linear");
const shooting = @import("steady").shooting;
const Circuit = core.circuit.Circuit;
const waveform = core.circuit.waveform;

/// The name a user asks for.
pub const name = "pss";

/// R1, R2 and R4, as a transient needs them (A08: an accurate, repeatable
/// integrator), and R6: harmonic balance's preconditioner factors
/// `G + jkwC` (A07). R8 is met by recomputing `G` and `C` along the period
/// (shooting keeps them a step, harmonic balance holds its samples).
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .index_one, .complex_solves });

/// Device state is held at its committed value through the period: a
/// digital primitive or a switch, which moves along it, is refused, never run on
/// a stale position (known gap `periodic_digital_state`, DECISIONS P9).
pub const drops_positions = true;

/// The lane family the planner prices a batch of periodic steady states as.
pub const family = .periodic;

/// Newton iterations the planner may expect of one row: four shooting
/// iterations of 100 steps of three (round 3 `timescales` 3.2). An estimate, never a limit.
pub const iterations_estimate = 1200;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// The plan's periodic-steady-state solver, by its tag name in `plan.Steady`.
pub const Steady = enum(u8) { shooting, harmonic_balance };

/// Where a lane's first guess comes from.
pub const Start = union(enum) {
    /// The operating point of this row of the session's `op` table, solved first.
    operating_point: u32,
    /// These unknowns, one per unknown of the circuit; the caller owns them for the run.
    initial: []const f64,
};

/// An autonomous circuit's phase condition: unknown `entry` stands at
/// `level` at t = 0, which fixes the orbit's time origin.
pub const Oscillator = struct { entry: core.UnknownId, level: f64 };

/// The steps that shooting takes through the period.
pub const Stepping = enum(u8) {
    /// As many equal ones as the row says.
    equal,
    /// As many where they serve: where no source has a corner in the period and a transient's own test of its steps passes every one. Else those that a transient
    /// takes, its longest an equal one, with a point at the end of each equal one too; and a period that twice as many move is told (DECISIONS P36).
    chosen,
};

/// One periodic steady state.
pub const Params = struct {
    /// The period in seconds: the drive's, or an oscillator's first guess.
    period: f64,
    /// Which solver finds it; null for the plan's.
    solver: ?Steady = null,
    /// Steps of the shooting flow's fixed grid per period.
    steps: u32 = 100,
    stepping: Stepping = .equal,
    /// The equal parts of the period whose ends alone shooting publishes, a divisor of `steps`; 0 for every step's.
    samples: u32 = 0,
    /// Harmonics `K` of harmonic balance; its period has `2K + 1` samples.
    harmonics: u16 = 8,
    /// Whether a period found by harmonics is held against its own transient (DECISIONS P15): not where it is a trial.
    checked: bool = true,
    start: Start = .{ .operating_point = 0 },
    /// The phase condition of an autonomous circuit, or null for a driven one.
    oscillator: ?Oscillator = null,
    /// Periods of the plain flow from the start before the first Newton
    /// update (shooting) or the sampled guess (harmonic balance): a
    /// warm-up toward the orbit. An oscillator then starts where the last
    /// of them crosses its phase level rising.
    settle: u16 = 0,
    /// The source this lane holds constant at `volts`, or `none`.
    source: SourceId = .none,
    volts: f64 = 0,
};

/// Where the first search for a period comes to no end it is begun again, with patience, each time behind so many periods that the circuit runs by itself;
/// at last from the cold start once more, for a converter that rings has less far to go from rest than from the middle of its rise.
const warmer = [_]u16{ 10, 30, 0 };

/// How long an oscillator is looked at for its next turn, in the turns it took last.
const turn_span = 1.25;

/// How often a move of the start is halved that led to a period with a step unsolved, where there is patience.
const halvings_max = 12;

/// The equal parts that the steps of a period are no longer than while its start is looked for, and the `trtol` that those it is found on are tested with:
/// ngspice's 7 lets 4% of a charge pass a step, and behind an edge that stands in the ripple.
const steps_coarse = 64;
const trtol_chosen = 1;

/// The periods that a circuit runs by itself before its start is looked for, in all: first none; the rounds that are given to each but the last, for a search that
/// goes astray does so for as many as it gets; and how much longer than `trtol` lets them the steps are on the way.
const behind = [_]u16{ 0, 10, 30 };
const rounds_first = 12;
const trtol_way = 8;

/// How near a period's end comes to its start, in SPICE's tolerances, for the next move to be the last; and how near for none to be left to make: rounding.
const closing = 10;
const closed = 1e-10;

/// A start from an operating point needs that point first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return switch (params.start) {
        .operating_point => |row| .{ .analyses = .{ "op", "", "", "" }, .params = .{ row, 0, 0, 0 }, .count = 1 },
        .initial => .{},
    };
}

/// What one lane batch runs on, as a transient's, and the solver of the rows that name none.
pub fn Context(comptime T: type) type {
    return struct {
        circuit: *const Circuit,
        layout: assembly.Layout,
        system: *const T.System,
        linear: linear.Symbolic,
        accuracy: core.Accuracy,
        pool: *exec.Pool,
        width: exec.Width,
        site: assembly.Site,
        steady: Steady = .shooting,
    };
}

/// Runs one lane batch of periodic steady states on `technique`, each row with
/// its own solver or the plan's: lane `l` is session row `lanes.rows[l]` at its row of
/// `table`. Writes into that row of `outcome` one period's points (time,
/// then the unknowns; the last at the period, equal to the first), the
/// state at t = 0, whether it converged, its Newton iterations (shooting:
/// its shooting iterations) and its steps. Allocates its working planes
/// from `gpa` and frees them before it returns; the waveform is grown with
/// `gpa`, as the spine expects. Errors: `OutOfMemory`. Asserts
/// valid rows.
pub fn run(
    gpa: Allocator,
    context: Context(technique),
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) Allocator.Error!void {
    const T = technique;
    const n: usize = context.system.unknown_count;
    assert(outcome.waveforms.len == outcome.converged.len);
    for (0..lanes.count()) |lane| {
        const row = table[lanes.parameterRow(lane)];
        assert(row.period > 0);
        if (row.oscillator) |phase| assert(phase.entry.index() < n);
        if (row.start == .initial) assert(row.start.initial.len == n);
        assert(row.samples == 0 or row.steps % row.samples == 0);
    }
    const sources = context.circuit.voltage_sources;
    var first: usize = 0;
    while (first < lanes.count()) {
        const row = table[lanes.parameterRow(first)];
        var end = first + 1;
        switch (row.solver orelse context.steady) {
            // Lanes that go through a period together take the same steps: those that ask for others go by themselves,
            // and so does one that found no period, when it searches again.
            .shooting => {
                // A period with corners has steps of its own, and goes alone: a deck has one of them. Where they find none the equal ones may.
                const cornered = row.stepping == .chosen and waveform.haveCorners(sources.shapes, sources.parameter_starts, sources.parameters, holdOf(row).source);
                if (cornered) try onSteps(T, gpa, context, aloneOf(lanes, first), table, outcome, false);
                if (!cornered or !outcome.converged[lanes.rows[first].index()]) {
                    while (!cornered and end < lanes.count()) : (end += 1) {
                        const other = table[lanes.parameterRow(end)];
                        if ((other.solver orelse context.steady) != .shooting or other.steps != row.steps or other.stepping != row.stepping) break;
                    }
                    var together = lanes;
                    together.rows = lanes.rows[first..end];
                    const serves = try gpa.alloc(bool, if (row.stepping == .chosen) end - first else 0);
                    defer gpa.free(serves);
                    try shoot(T, gpa, context, together, table, outcome, 0, false, serves);
                    for (first..end) |lane| {
                        const one = aloneOf(lanes, lane);
                        const id = one.rows[0].index();
                        const lost = !outcome.converged[id];
                        if (lost and !context.circuit.isLinear()) try searchAgain(T, gpa, context, one, table, outcome);
                        if (outcome.converged[id] and serves.len > 0 and (lost or !serves[lane - first])) try onSteps(T, gpa, context, one, table, outcome, true);
                    }
                }
            },
            .harmonic_balance => try balance(T, gpa, context, lanes, first, table, outcome),
        }
        first = end;
    }
}

/// More harmonics than a period's samples have room for, where harmonic balance solves it.
pub fn excess(context: anytype, lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) ?registry.analysis.Excess {
    _ = outcome;
    const most = (steady.spectral.samples_max - 1) / 2;
    for (0..lanes.count()) |lane| {
        const row = table[lanes.parameterRow(lane)];
        const asked = row.harmonics;
        if ((row.solver orelse context.steady) == .harmonic_balance and asked > most) return .{ .what = .harmonics, .asked = asked, .most = most };
    }
    return null;
}

/// The result of one row: one period's points over time.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    const stride = @as(usize, circuit.unknown_count) + 1;
    assert(names.len == stride);
    assert(points.len % stride == 0);
    _ = params;
    return .{ .plotname = "Periodic Steady State", .varnames = try arena.dupe([]const u8, names), .is_complex = false, .npoints = points.len / stride, .data = try arena.dupe(f64, points) };
}

// ---- private ----

/// Shooting on the one lane of `lanes`, whose first search found nothing: with patience, behind each of `warmer` until one finds its period.
/// Such a circuit has edges that its steps may fall beside, so what is found is held against a run of finer steps, as a balance's is (DECISIONS P33).
fn searchAgain(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void {
    const n: usize = context.system.unknown_count;
    const row_index = lanes.rows[0].index();
    const row = table[lanes.parameterRow(0)];
    const points = &outcome.waveforms[row_index].points;
    for (warmer) |settle| {
        points.clearRetainingCapacity();
        try shoot(T, gpa, context, lanes, table, outcome, settle, true, &.{});
        if (outcome.converged[row_index]) break;
    } else return;
    if (!row.checked or outcome.strayed.len == 0 or row.stepping == .chosen) return;
    const wave = try gpa.alloc(f64, n * row.steps);
    defer gpa.free(wave);
    for (0..row.steps) |step| for (points.items[step * (n + 1) ..][1..][0..n], 0..) |value, unknown| {
        wave[unknown * row.steps + step] = value;
    };
    var strayed = try kept.strayedFrom(T, gpa, context, holdOf(row), outcome.values[row_index * n ..][0..n], points.items[row.steps * (n + 1)], wave, row.steps, true);
    strayed.push = outcome.strayed[row_index].?.push;
    outcome.strayed[row_index] = strayed;
}

/// Lane `lane` of `lanes`, a batch of its own.
fn aloneOf(lanes: registry.analysis.Lanes, lane: usize) registry.analysis.Lanes {
    return .{ .rows = lanes.rows[lane..][0..1], .queries = lanes.queries, .prerequisite_starts = lanes.prerequisite_starts, .prerequisites = lanes.prerequisites };
}

/// Shooting on every lane at once, `settle` periods at the least behind its start: one period of the flow, then every
/// active lane's Newton update by products with the period's map, until every
/// lane is settled or failed or `itl1` periods have run (DECISIONS P2, P17). With patience a step takes up to `itl1` iterations for `itl4`,
/// and a move that led to a period with a step unsolved is taken back by halves (P33).
fn shoot(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome, settle: u16, patient: bool, serves: []bool) Allocator.Error!void {
    const site = context.site;
    const count = lanes.count();
    const n: usize = context.system.unknown_count;
    const plane = n * count;
    const steps = table[lanes.parameterRow(0)].steps;

    const gathered = probe.begin(site.io, site.ledger);
    const memory = try gpa.alloc(f64, plane + count);
    defer gpa.free(memory);
    const starts, const periods = .{ memory[0..plane], memory[plane..] };
    for (0..count) |lane| {
        const row = table[lanes.parameterRow(lane)];
        assert(row.steps == steps);
        periods[lane] = row.period;
        for (0..n) |unknown| starts[laneIndex(unknown, lane, count)] = startValue(row, outcome, lanes, lane, unknown, n);
    }
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, count);
    // The flow's step-size planes open their own regions.
    var flow = try flowOf(T, gpa, context, lanes, table, steps, true, .{});
    defer flow.deinit(gpa);
    if (patient) flow.limit = kept.patience(context.accuracy);
    const first = table[lanes.parameterRow(0)];
    if (patient and first.oscillator != null) try runOn(T, gpa, context, lanes, table, starts, &periods[0], first.oscillator.?, settle) else try warmUp(T, gpa, context, lanes, table, starts, periods, steps, settle);
    for (0..count) |lane| {
        const row = table[lanes.parameterRow(lane)];
        if (row.oscillator) |phase| starts[laneIndex(phase.entry.index(), lane, count)] = phase.level;
    }
    try search(T, gpa, context, lanes, table, outcome, &flow, starts, periods, patient, context.accuracy.itl1);
    try give(T, gpa, context, lanes, table, outcome, &flow, periods);
    if (serves.len > 0) try stepped.serve(gpa, context, &flow, serves);
    if (outcome.strayed.len == 0) return;
    for (lanes.rows, 0..) |session_row, lane| {
        const row, const id = .{ table[lanes.parameterRow(lane)], session_row.index() };
        if (!outcome.converged[id] or !row.checked or (serves.len > 0 and !serves[lane])) continue;
        outcome.strayed[id] = .{ .push = try flow.growing(gpa, context, lane, outcome.iterations[id], row.oscillator != null) };
    }
}

/// Newton's rounds on the steps of `flow`: from `starts`, a plane of the batch's lanes, and `periods`, which become what was found, every active lane's
/// update by products with the last period's map, until every lane is settled or failed or `rounds_max` periods have run.
fn search(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome, flow: *periodic.Flow(T), starts: []f64, periods: []f64, patient: bool, rounds_max: u16) Allocator.Error!void {
    const site = context.site;
    const count = lanes.count();
    const n: usize = context.system.unknown_count;
    const plane = n * count;
    const steps = flow.steps;
    const gathered = probe.begin(site.io, site.ledger);
    const memory = try gpa.alloc(f64, 2 * plane + 2 * @as(usize, count));
    defer gpa.free(memory);
    @memset(memory, 0);
    var rest = memory;
    // Each lane's last move, of its start and of its period as a share, and how often it was halved.
    const last = take(&rest, plane);
    const last_stretch = take(&rest, count);
    const mismatch = take(&rest, plane);
    const totals = take(&rest, count);
    const counts = try gpa.alloc(u16, 2 * @as(usize, count));
    defer gpa.free(counts);
    @memset(counts, 0);
    const settled = counts[0..count];
    const halvings = counts[count..];
    const pinned = try gpa.alloc(u32, count);
    defer gpa.free(pinned);
    for (pinned, 0..) |*entry, lane| entry.* = pinOf(table[lanes.parameterRow(lane)]);
    var update: shooting.Update = try .init(gpa, @intCast(n), pinned);
    defer update.deinit(gpa);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, count);

    var active = count;
    for (0..rounds_max) |iteration| {
        if (active == 0) break;
        try flow.period(gpa, context, starts, periods);
        // A lane that is done, or whose period failed, has nothing to solve.
        for (mismatch, flow.point(steps), starts, 0..) |*miss, end, start, at| miss.* = if (settled[at % count] != 0 or flow.failed[at % count]) 0 else end - start;
        update.start(mismatch, context.pool, context.width);
        while (update.running()) update.take(flow.carry(context, update.by, update.stretch, false), context.pool, context.width);
        const converging = probe.begin(site.io, site.ledger);
        for (0..count) |lane| {
            if (settled[lane] != 0) continue;
            totals[lane] += @floatFromInt(flow.iterations[lane]);
            if (patient and flow.failed[lane] and iteration > 0 and halvings[lane] < halvings_max) {
                halvings[lane] += 1;
                for (0..n) |i| {
                    last[laneIndex(i, lane, count)] /= 2;
                    starts[laneIndex(i, lane, count)] -= last[laneIndex(i, lane, count)];
                }
                const before = periods[lane] / (1 + last_stretch[lane]);
                last_stretch[lane] /= 2;
                periods[lane] = before + last_stretch[lane] * before;
                continue;
            }
            if (flow.failed[lane] or !std.math.isFinite(update.krylov.estimate[lane])) {
                settled[lane] = std.math.maxInt(u16);
                active -= 1;
                continue;
            }
            halvings[lane] = 0;
            const settles = update.krylov.converged[lane] and within(context, starts, update.by, lane, count) and @abs(update.stretch[lane]) <= context.accuracy.reltol and closes(context, flow.*, starts, lane, closing);
            // One that closes to rounding stands, whatever move is asked for: along a charge that nothing leads away the map is 1, and says nothing.
            const stands = !settles and closes(context, flow.*, starts, lane, closed);
            // No period is shorter than nothing: a move that asks for that goes as far as half of it.
            const part = if (stands) 0 else if (update.stretch[lane] <= -1) -0.5 / update.stretch[lane] else 1;
            // Kept apart from the start, which the periods the other lanes still need run from.
            for (0..n) |i| last[laneIndex(i, lane, count)] = part * update.by[laneIndex(i, lane, count)];
            last_stretch[lane] = part * update.stretch[lane];
            if (settles or stands) {
                settled[lane] = @intCast(iteration + 1);
                active -= 1;
                continue;
            }
            for (0..n) |i| starts[laneIndex(i, lane, count)] += last[laneIndex(i, lane, count)];
            periods[lane] += last_stretch[lane] * periods[lane];
        }
        probe.end(converging, site.io, site.ledger, site.worker, site.query, .converge, count);
    }

    // A lane that found none stays where its last move put it.
    for (settled, last_stretch, 0..) |runs, *share, lane| if (runs == 0 or runs == std.math.maxInt(u16)) {
        share.* = 0;
        for (0..n) |i| last[laneIndex(i, lane, count)] = 0;
    };
    // The orbit after the last step of its start and period (DECISIONS SC10).
    _ = flow.carry(context, last, last_stretch, true);
    const moving = probe.begin(site.io, site.ledger);
    for (starts, last) |*value, change| value.* += change;
    for (periods, last_stretch) |*length, share| length.* += share * length.*;
    probe.end(moving, site.io, site.ledger, site.worker, site.query, .converge, count);
    const published = probe.begin(site.io, site.ledger);
    for (lanes.rows, 0..) |session_row, lane| {
        const row_index = session_row.index();
        const runs: u32 = if (settled[lane] == 0 or settled[lane] == std.math.maxInt(u16)) rounds_max else settled[lane];
        outcome.converged[row_index] = settled[lane] != 0 and settled[lane] != std.math.maxInt(u16);
        outcome.iterations[row_index] = @intCast(@min(runs, std.math.maxInt(u16)));
        outcome.steps[row_index] = .{ .accepted = runs * steps, .iterations = @intFromFloat(totals[lane]), .factors = @intFromFloat(totals[lane]), .restamps = runs };
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, count);
}

/// Publishes every lane's orbit on `flow`, `periods[lane]` seconds long: its start as the row's values, and its points, of a row that names samples those.
fn give(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome, flow: *const periodic.Flow(T), periods: []const f64) Allocator.Error!void {
    const site = context.site;
    const count = lanes.count();
    const n: usize = context.system.unknown_count;
    const steps = flow.steps;
    const published = probe.begin(site.io, site.ledger);
    for (lanes.rows, 0..) |session_row, lane| {
        const row_index = session_row.index();
        for (0..n) |unknown| outcome.values[row_index * n + unknown] = flow.point(0)[laneIndex(unknown, lane, count)];
        const samples = table[lanes.parameterRow(lane)].samples;
        var sample: usize = 0;
        for (0..steps + 1) |step| {
            if (samples != 0 and flow.grid.placeOf(step, steps) != @as(f64, @floatFromInt(sample)) / @as(f64, @floatFromInt(samples))) continue;
            sample += 1;
            const time = if (flow.grid.isEven()) periods[lane] * @as(f64, @floatFromInt(step)) / @as(f64, @floatFromInt(steps)) else periods[lane] * flow.grid.places[step];
            try outcome.waveforms[row_index].append(gpa, time, flow.point(step), lane, count);
        }
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, count) * (steps + 1) * (n + 1) * @sizeOf(f64));
}

/// Shooting on the one lane of `lanes` on the steps that a transient takes, frozen (DECISIONS P36): from its start, or, where its period `is_known` by equal
/// steps, from that. The start is first looked for on coarse steps, for most rounds do no more than come near, and, where that ends nowhere, behind more
/// periods (`behind`); then with the row's as the longest, chosen about the orbit that the coarse ones gave. A known period stays where these find none, and is told.
fn onSteps(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome, is_known: bool) Allocator.Error!void {
    const n: usize = context.system.unknown_count;
    const id = lanes.rows[0].index();
    const row = table[lanes.parameterRow(0)];
    const points = &outcome.waveforms[id].points;
    const values = outcome.values[id * n ..][0..n];
    const known = try gpa.dupe(f64, if (is_known) points.items else &.{});
    defer gpa.free(known);
    const memory = try gpa.alloc(f64, 2 * n);
    defer gpa.free(memory);
    const starts, const trial = .{ memory[0..n], memory[n..] };
    // Where the circuit has come by itself.
    const walked = try gpa.alloc(f64, n);
    defer gpa.free(walked);
    for (walked, 0..) |*value, unknown| value.* = if (is_known) known[1 + unknown] else startValue(row, outcome, lanes, 0, unknown, n);
    var walker = try flowOf(T, gpa, context, lanes, table, 1, false, .{});
    defer walker.deinit(gpa);
    var steps: stepped.Steps = .{};
    defer steps.deinit(gpa);
    const way: stepped.Care = .{ .longest = 1 / @as(f64, @floatFromInt(@min(row.steps, steps_coarse))), .trtol = trtol_way * context.accuracy.trtol };
    const care: [2]stepped.Care = .{
        .{ .longest = 1 / @as(f64, @floatFromInt(@min(row.steps, steps_coarse))), .trtol = context.accuracy.trtol },
        .{ .longest = 1 / @as(f64, @floatFromInt(row.steps)), .trtol = @min(context.accuracy.trtol, trtol_chosen) },
    };
    var totals = if (is_known) outcome.steps[id] else registry.analysis.Steps{};
    const tries: usize = if (is_known or context.circuit.isLinear()) 1 else behind.len;
    for (behind[0..tries], 0..) |settle, turn| {
        var length = if (is_known) known[known.len - n - 1] else row.period;
        outcome.converged[id] = for (if (turn == 0) 0 else behind[turn - 1]..settle) |_| {
            if (!try stepped.walk(gpa, context, &walker, walked, length, way, &steps)) break false;
        } else true;
        @memcpy(starts, walked);
        for (care[@intFromBool(is_known)..], @intFromBool(is_known)..) |own, stage| {
            @memcpy(trial, starts);
            outcome.converged[id] = outcome.converged[id] and try stepped.walk(gpa, context, &walker, trial, length, own, &steps);
            if (!outcome.converged[id]) break;
            if (stage == 1) try steps.land(gpa, row.steps);
            var flow = try flowOf(T, gpa, context, lanes, table, @intCast(steps.places.items.len - 1), true, steps.grid());
            defer flow.deinit(gpa);
            flow.limit = kept.patience(context.accuracy);
            try search(T, gpa, context, lanes, table, outcome, &flow, starts, (&length)[0..1], true, if (stage == 0 and turn + 1 < tries) rounds_first else context.accuracy.itl1);
            inline for (.{ "accepted", "iterations", "factors", "restamps" }) |field| @field(totals, field) += @field(outcome.steps[id], field);
            if (stage == 0 or !outcome.converged[id]) continue;
            outcome.steps[id] = totals;
            points.clearRetainingCapacity();
            if (row.checked and outcome.strayed.len != 0) {
                var strayed = try kept.finer(T, gpa, context, holdOf(row), &flow, &steps, starts, &length, pinOf(row));
                strayed.push = try flow.growing(gpa, context, 0, outcome.iterations[id], row.oscillator != null);
                outcome.strayed[id] = strayed;
            }
            return give(T, gpa, context, lanes, table, outcome, &flow, (&length)[0..1]);
        }
    }
    outcome.steps[id] = totals;
    if (!is_known) return;
    outcome.converged[id] = true;
    points.clearRetainingCapacity();
    try points.appendSlice(gpa, known);
    @memcpy(values, known[1..][0..n]);
    if (outcome.strayed.len != 0) outcome.strayed[id] = .{ .unsolved = true };
}

/// The flow of `lanes`, `steps` a period, each row's source held at its volts; `mapped` where its map is asked for. Caller owns it.
fn flowOf(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, steps: u32, mapped: bool, grid: periodic.Grid) Allocator.Error!periodic.Flow(T) {
    var flow: periodic.Flow(T) = try .init(gpa, context, lanes.count(), steps, mapped, grid);
    for (0..lanes.count()) |lane| {
        const row = table[lanes.parameterRow(lane)];
        if (row.source != .none) flow.hold(lane, @intCast(row.source.index()), row.volts);
    }
    return flow;
}

/// The source that `row` holds.
fn holdOf(row: Params) periodic.Hold {
    return if (row.source == .none) .{} else .{ .source = @intCast(row.source.index()), .volts = row.volts };
}

/// One period of the flow from `starts` over `periods`, without its map. Caller owns the flow.
fn rerun(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, starts: []const f64, periods: []const f64, steps: u32) Allocator.Error!periodic.Flow(T) {
    var flow = try flowOf(T, gpa, context, lanes, table, steps, false, .{});
    errdefer flow.deinit(gpa);
    try flow.period(gpa, context, starts, periods);
    return flow;
}

/// Harmonic balance on one lane: its guess (the start in every sample, or
/// for an oscillator one period of the flow from it), Newton, its samples
/// published with the first again at the period.
fn balance(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, lane: usize, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void {
    const site = context.site;
    const row = table[lanes.parameterRow(lane)];
    const n: usize = context.system.unknown_count;
    const one = aloneOf(lanes, lane);
    const samples: usize = 2 * @as(usize, row.harmonics) + 1;

    // The stage's step-size planes open their own regions.
    var solve: periodic.Balance(T) = try .init(gpa, context, row.harmonics, row.oscillator != null);
    defer solve.deinit(gpa);
    const gathered = probe.begin(site.io, site.ledger);
    const guess = try gpa.alloc(f64, n * samples + n);
    defer gpa.free(guess);
    const start = guess[n * samples ..];
    for (start, 0..) |*value, unknown| value.* = startValue(row, outcome, lanes, lane, unknown, n);
    if (row.oscillator) |phase| start[phase.entry.index()] = phase.level;
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, samples);
    const hold = holdOf(row);
    if (row.oscillator == null) {
        for (0..n) |unknown| @memset(guess[unknown * samples ..][0..samples], start[unknown]);
    } else {
        // The warm-up, then one period of the flow, four steps a sample, as the guess.
        const per_sample = 4;
        try warmUp(T, gpa, context, one, table, start, &.{row.period}, @intCast(per_sample * samples), 0);
        if (row.oscillator) |phase| start[phase.entry.index()] = phase.level;
        var flow = try rerun(T, gpa, context, one, table, start, &.{row.period}, @intCast(per_sample * samples));
        defer flow.deinit(gpa);
        for (0..samples) |sample| for (0..n) |unknown| {
            guess[unknown * samples + sample] = flow.point(per_sample * sample)[unknown];
        };
    }
    const pinned: ?shooting.Phase = if (row.oscillator) |phase| .{ .entry = @intCast(phase.entry.index()), .level = phase.level } else null;
    const result = try solve.solve(gpa, context, guess[0 .. n * samples], row.period, pinned, hold);

    const published = probe.begin(site.io, site.ledger);
    const row_index = lanes.rows[lane].index();
    const values = solve.solution();
    outcome.converged[row_index] = result.converged;
    outcome.iterations[row_index] = result.iterations;
    for (0..n) |unknown| outcome.values[row_index * n + unknown] = values[unknown * samples];
    // A linear circuit has no harmonic but its sources': where the samples hold those, the balance is the answer.
    const exact = context.circuit.isLinear() and !kept.sourcesStray(context.circuit, samples, result.period, 0);
    if (result.converged and row.checked and outcome.strayed.len != 0) {
        var strayed: registry.analysis.Strayed = if (exact) .{} else try kept.strayedFrom(T, gpa, context, hold, outcome.values[row_index * n ..][0..n], result.period, values, samples, result.parted);
        // Of a period that is told already, or that nothing was compared with, the samples say no more.
        if (!strayed.unsolved and strayed.share < @TypeOf(strayed).told) strayed.push = try solve.growing(gpa, context, result);
        outcome.strayed[row_index] = strayed;
    }
    outcome.steps[row_index] = .{ .iterations = result.krylov, .factors = result.iterations };
    for (0..samples + 1) |sample| {
        const time = result.period * @as(f64, @floatFromInt(sample)) / @as(f64, @floatFromInt(samples));
        try outcome.waveforms[row_index].append(gpa, time, values, sample % samples, samples);
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, (samples + 1) * (n + 1) * @sizeOf(f64));
}

/// The unknown that the phase condition of `row` pins.
fn pinOf(row: Params) u32 {
    return if (row.oscillator) |phase| @intCast(phase.entry.index()) else shooting.driven;
}

/// Each lane's `settle` periods of the plain flow, or `least`, from `starts` (one plane
/// of the batch's lanes), `steps` a period; the lanes that settle nothing
/// keep their start. An oscillator's start becomes the last period's point
/// nearest where its phase unknown crosses its level rising (the period's
/// end when it does not), so the phase condition moves it little.
fn warmUp(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, starts: []f64, periods: []const f64, steps: u32, least: u16) Allocator.Error!void {
    const count = lanes.count();
    const n: usize = context.system.unknown_count;
    var most = least;
    for (0..count) |lane| most = @max(most, table[lanes.parameterRow(lane)].settle);
    if (most == 0) return;
    var flow = try flowOf(T, gpa, context, lanes, table, steps, false, .{});
    defer flow.deinit(gpa);
    if (least > 0) flow.limit = kept.patience(context.accuracy);
    for (0..most) |period| {
        try flow.period(gpa, context, starts, periods);
        for (0..count) |lane| {
            const row = table[lanes.parameterRow(lane)];
            if (period >= @max(row.settle, least)) continue;
            var pick: usize = steps;
            if (row.oscillator) |phase| for (1..steps + 1) |step| {
                const before = flow.point(step - 1)[laneIndex(phase.entry.index(), lane, count)];
                const after = flow.point(step)[laneIndex(phase.entry.index(), lane, count)];
                if (before < phase.level and after >= phase.level) {
                    pick = if (phase.level - before < after - phase.level) step - 1 else step;
                    break;
                }
            };
            for (0..n) |unknown| starts[laneIndex(unknown, lane, count)] = flow.point(pick)[laneIndex(unknown, lane, count)];
        }
    }
}

/// The one oscillator of `lanes`, run on for `many` turns on its own steps from `start`: each ends where its phase unknown rises through the level again, which is
/// its period then. A period measured by a transient whose steps were long for the edges of a long ring is some per cent off, and Newton goes astray from there.
fn runOn(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, start: []f64, length: *f64, phase: Oscillator, many: u16) Allocator.Error!void {
    if (many == 0) return;
    const steps = table[lanes.parameterRow(0)].steps;
    const entry = phase.entry.index();
    var flow = try flowOf(T, gpa, context, lanes, table, steps, false, .{});
    defer flow.deinit(gpa);
    flow.limit = kept.patience(context.accuracy);
    for (0..many) |_| {
        const span = turn_span * length.*;
        try flow.period(gpa, context, start, &.{span});
        for (@max(1, steps / 2)..steps + 1) |step| {
            const before, const after = .{ flow.point(step - 1), flow.point(step) };
            if (!(before[entry] < phase.level and after[entry] >= phase.level)) continue;
            const share = (phase.level - before[entry]) / (after[entry] - before[entry]);
            length.* = span * (@as(f64, @floatFromInt(step - 1)) + share) / @as(f64, @floatFromInt(steps));
            for (start, before, after) |*value, one, two| value.* = one + share * (two - one);
            break;
        } else return;
    }
}

/// Lane `lane`'s first guess of `unknown`: its operating point's or its given value.
fn startValue(row: Params, outcome: registry.analysis.Outcome, lanes: registry.analysis.Lanes, lane: usize, unknown: usize, n: usize) f64 {
    return switch (row.start) {
        .operating_point => outcome.values[lanes.prerequisite(lane, 0).index() * n + unknown],
        .initial => |values| values[unknown],
    };
}

/// Whether lane `lane`'s last period ends where it started, to `share` of SPICE's tolerances at the largest value each unknown has in it.
fn closes(context: anytype, flow: anytype, starts: []const f64, lane: usize, share: f64) bool {
    return for (0..starts.len / flow.lane_count) |unknown| {
        const at = laneIndex(unknown, lane, flow.lane_count);
        const end = flow.point(flow.steps)[at];
        const floor = if (context.system.voltage[unknown]) context.accuracy.vntol else context.accuracy.abstol;
        // Nearly every one does so by its own two ends.
        const apart = @abs(end - starts[at]) / share - floor;
        if (apart <= context.accuracy.reltol * @abs(end)) continue;
        for (0..flow.steps) |step| {
            if (apart <= context.accuracy.reltol * @abs(flow.point(step)[at])) break;
        } else break false;
    } else true;
}

/// Whether lane `lane`'s update `by` passes SPICE's test against its start.
fn within(context: anytype, starts: []const f64, by: []const f64, lane: usize, count: u32) bool {
    const accuracy = context.accuracy;
    for (0..starts.len / count) |unknown| {
        const value = starts[laneIndex(unknown, lane, count)];
        const change = by[laneIndex(unknown, lane, count)];
        const floor = if (context.system.voltage[unknown]) accuracy.vntol else accuracy.abstol;
        if (!rowWithin(core.lanes.Lanes(f64, 1), value, value + change, floor, accuracy.reltol)) return false;
    }
    return true;
}
