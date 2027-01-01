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
const laneIndex = core.lanes.laneIndex;
const linear = @import("linear");
const shooting = @import("steady").shooting;
const Circuit = core.circuit.Circuit;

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

/// One periodic steady state.
pub const Params = struct {
    /// The period in seconds: the drive's, or an oscillator's first guess.
    period: f64,
    /// Which solver finds it; null for the plan's.
    solver: ?Steady = null,
    /// Steps of the shooting flow's fixed grid per period.
    steps: u32 = 100,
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

/// The least steps of the period in time that decides whether a found one stands.
const steps_checked = 1024;

/// Where the first search for a period comes to no end it is begun again, with patience, each time behind so many periods that the circuit runs by itself;
/// at last from the cold start once more, for a converter that rings has less far to go from rest than from the middle of its rise.
const warmer = [_]u16{ 10, 30, 0 };

/// How long an oscillator is looked at for its next turn, in the turns it took last.
const turn_span = 1.25;

/// How often a move of the start is halved that led to a period with a step unsolved, where there is patience.
const halvings_max = 12;

/// How near a period's end comes to its start, in SPICE's tolerances, for the next move to be the last; and how near for none to be left to make: rounding.
const closing = 10;
const closed = 1e-10;

/// How far a coarse look may be off for the found one to stand: a third of what is told.
const looked_max = registry.analysis.Strayed.told / 3.0;

/// The mean of a wave over its period, twice its first harmonic, and between what it swings.
const Wave = struct {
    mean: f64 = 0,
    first: [2]f64 = @splat(0),
    low: f64 = std.math.inf(f64),
    high: f64 = -std.math.inf(f64),

    /// Point `at` of the period's `count`.
    fn add(wave: *Wave, at: usize, count: usize, value: f64) void {
        const share = value / @as(f64, @floatFromInt(count));
        const angle = 2 * std.math.pi * @as(f64, @floatFromInt(at)) / @as(f64, @floatFromInt(count));
        wave.mean += share;
        wave.first[0] += 2 * share * @cos(angle);
        wave.first[1] += 2 * share * @sin(angle);
        wave.low = @min(wave.low, value);
        wave.high = @max(wave.high, value);
    }

    /// How far `other`'s mean or first harmonic is from `wave`'s, over the larger swing; zero up to `floor`.
    fn apart(wave: Wave, other: Wave, floor: f64) f64 {
        const off = @max(@abs(wave.mean - other.mean), std.math.hypot(wave.first[0] - other.first[0], wave.first[1] - other.first[1]));
        return if (off > floor) off / (@max(wave.high, other.high) - @min(wave.low, other.low)) else 0;
    }
};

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
    }
    var first: usize = 0;
    while (first < lanes.count()) {
        const row = table[lanes.parameterRow(first)];
        var end = first + 1;
        switch (row.solver orelse context.steady) {
            // Lanes that go through a period together take the same steps: those that ask for others go by themselves,
            // and so does one that found no period, when it searches again.
            .shooting => {
                while (end < lanes.count()) : (end += 1) {
                    const other = table[lanes.parameterRow(end)];
                    if ((other.solver orelse context.steady) != .shooting or other.steps != row.steps) break;
                }
                var together = lanes;
                together.rows = lanes.rows[first..end];
                if (context.accuracy.itl2 >= 1000) {
                    for (first..end) |lane| try onSteps(T, gpa, context, aloneOf(lanes, lane), table, outcome);
                    first = end;
                    continue;
                }
                try shoot(T, gpa, context, together, table, outcome, 0, false);
                for (first..end) |lane| if (!outcome.converged[lanes.rows[lane].index()] and !context.circuit.isLinear()) try searchAgain(T, gpa, context, aloneOf(lanes, lane), table, outcome);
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

/// The unknown whose wave a period in time from `start` does not keep, and how far it is off by its mean or its first harmonic, over its
/// swing (DECISIONS P15), or that a step of it fails. `found[unknown * samples + sample]` is the period of `length` that was found, on the one lane of `lanes`.
/// A step takes `itl4` iterations at the most, or as many as an operating point with patience, which a period that was hard to find asks for.
/// A run of one step more than there are samples serves where it keeps them all and no source has more between the samples than in them; else a run of `steps_checked` or more decides.
fn strayedFrom(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, start: []const f64, length: f64, found: []const f64, samples: usize, patient: bool) Allocator.Error!registry.analysis.Strayed {
    assert(lanes.count() == 1 and found.len == start.len * samples);
    // Not on the samples' own grid: what folds onto the first harmonic there would fold alike.
    for ([_]usize{ samples + 1, @max(steps_checked, 2 * samples) }, [_]bool{ false, true }) |steps, decides| {
        var flow = try flowOf(T, gpa, context, lanes, table, @intCast(steps), false, .{});
        defer flow.deinit(gpa);
        // By its own points alone. Begun at `found`, a step with several solutions would take the one that is to be judged (DECISIONS P24).
        flow.foretells = true;
        if (patient) flow.limit = patience(context.accuracy);
        try flow.period(gpa, context, start, &.{length});
        if (flow.failed[0]) continue;
        var furthest: registry.analysis.Strayed = .{};
        for (0..start.len) |unknown| {
            var ran: Wave = .{};
            for (0..steps) |step| ran.add(step, steps, flow.point(step)[unknown]);
            var had: Wave = .{};
            for (found[unknown * samples ..][0..samples], 0..) |value, sample| had.add(sample, samples, value);
            // What Newton may leave of a level is no matter of the samples.
            const floor = context.accuracy.reltol * @max(@abs(ran.low), @abs(ran.high)) + if (context.system.voltage[unknown]) context.accuracy.vntol else context.accuracy.abstol;
            const share = ran.apart(had, floor);
            if (share > furthest.share) furthest = .{ .unknown = .from(@intCast(unknown)), .share = share };
        }
        if (decides or furthest.share < looked_max and !sourcesStray(context.circuit, samples, length, looked_max)) return furthest;
    }
    return .{ .unsolved = true };
}

/// Whether `samples` points of the period miss a source: a sine above the harmonics they hold, or corners whose mean or first harmonic
/// is another on a fine grid by more than `share` of the swing.
// ponytail: a pulse shorter than a thousandth of the period is missed; take the mean between its corners if one ever is that short.
fn sourcesStray(circuit: *const Circuit, samples: usize, length: f64, share: f64) bool {
    const waveform = core.circuit.waveform;
    const sources = circuit.voltage_sources;
    return for (sources.shapes, sources.parameter_starts) |shape, first| {
        const parameters = sources.parameters[first..];
        const strays = switch (shape) {
            .constant, .step, .exponential => false, // these repeat only where they stand still (`waveform.repeats`)
            .sine => 2 * parameters[2] * length > @as(f64, @floatFromInt(samples)),
            .pulse, .pwl => corners: {
                var waves: [2]Wave = @splat(.{});
                for (&waves, [_]usize{ steps_checked, samples }) |*wave, count| for (0..count) |at| {
                    wave.add(at, count, waveform.steadyValue(shape, parameters, length * @as(f64, @floatFromInt(at)) / @as(f64, @floatFromInt(count))));
                };
                break :corners waves[0].apart(waves[1], 0) > share;
            },
        };
        if (strays) break true;
    } else false;
}

/// Shooting on the one lane of `lanes`, whose first search found nothing: with patience, behind each of `warmer` until one finds its period.
/// Such a circuit has edges that its steps may fall beside, so what is found is held against a run of finer steps, as a balance's is (DECISIONS P33).
fn searchAgain(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void {
    const n: usize = context.system.unknown_count;
    const row_index = lanes.rows[0].index();
    const row = table[lanes.parameterRow(0)];
    const points = &outcome.waveforms[row_index].points;
    for (warmer) |settle| {
        points.clearRetainingCapacity();
        try shoot(T, gpa, context, lanes, table, outcome, settle, true);
        if (outcome.converged[row_index]) break;
    } else return;
    if (!row.checked or outcome.strayed.len == 0) return;
    const wave = try gpa.alloc(f64, n * row.steps);
    defer gpa.free(wave);
    for (0..row.steps) |step| for (points.items[step * (n + 1) ..][1..][0..n], 0..) |value, unknown| {
        wave[unknown * row.steps + step] = value;
    };
    var strayed = try strayedFrom(T, gpa, context, lanes, table, outcome.values[row_index * n ..][0..n], points.items[row.steps * (n + 1)], wave, row.steps, true);
    strayed.push = outcome.strayed[row_index].?.push;
    outcome.strayed[row_index] = strayed;
}

/// The iterations a step gets where there is patience.
fn patience(accuracy: core.Accuracy) u16 {
    return @max(accuracy.itl1, accuracy.itl4);
}

/// Lane `lane` of `lanes`, a batch of its own.
fn aloneOf(lanes: registry.analysis.Lanes, lane: usize) registry.analysis.Lanes {
    return .{ .rows = lanes.rows[lane..][0..1], .queries = lanes.queries, .prerequisite_starts = lanes.prerequisite_starts, .prerequisites = lanes.prerequisites };
}

/// Shooting on every lane at once, `settle` periods at the least behind its start: one period of the flow, then every
/// active lane's Newton update by products with the period's map, until every
/// lane is settled or failed or `itl1` periods have run (DECISIONS P2, P17). With patience a step takes up to `itl1` iterations for `itl4`,
/// and a move that led to a period with a step unsolved is taken back by halves (P33).
fn shoot(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome, settle: u16, patient: bool) Allocator.Error!void {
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
    if (patient) flow.limit = patience(context.accuracy);
    const first = table[lanes.parameterRow(0)];
    if (patient and first.oscillator != null) try runOn(T, gpa, context, lanes, table, starts, &periods[0], first.oscillator.?, settle) else try warmUp(T, gpa, context, lanes, table, starts, periods, steps, settle);
    for (0..count) |lane| {
        const row = table[lanes.parameterRow(lane)];
        if (row.oscillator) |phase| starts[laneIndex(phase.entry.index(), lane, count)] = phase.level;
    }
    try search(T, gpa, context, lanes, table, outcome, &flow, starts, periods, patient);
}

/// Newton on the start of every lane, `starts`, and the length of its period, `periods`, which become what was found, on the steps of `flow`.
fn search(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome, flow: *periodic.Flow(T), starts: []f64, periods: []f64, patient: bool) Allocator.Error!void {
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
    for (pinned, 0..) |*entry, lane| entry.* = if (table[lanes.parameterRow(lane)].oscillator) |phase| @intCast(phase.entry.index()) else shooting.driven;
    var update: shooting.Update = try .init(gpa, @intCast(n), pinned);
    defer update.deinit(gpa);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, count);

    var active = count;
    for (0..context.accuracy.itl1) |iteration| {
        if (active == 0) break;
        try flow.period(gpa, context, starts, periods);
        // A lane that is done, or whose period failed, has nothing to solve.
        for (mismatch, flow.point(steps), starts, 0..) |*miss, end, start, at| miss.* = if (settled[at % count] != 0 or flow.failed[at % count]) 0 else end - start;
        update.start(mismatch, context.pool, context.width);
        while (update.running()) update.take(flow.carry(context, periods, update.by, update.stretch, false), context.pool, context.width);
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
    _ = flow.carry(context, periods, last, last_stretch, true);
    // By the matrices of the last run, so with its periods, which the last step still moves.
    if (outcome.strayed.len != 0) for (lanes.rows, settled, 0..) |session_row, runs, lane| {
        const row = table[lanes.parameterRow(lane)];
        if (runs == 0 or runs == std.math.maxInt(u16) or !row.checked) continue;
        outcome.strayed[session_row.index()] = .{ .push = try flow.growing(gpa, context, lane, periods[lane], runs, row.oscillator != null) };
    };
    const moving = probe.begin(site.io, site.ledger);
    for (starts, last) |*value, change| value.* += change;
    for (periods, last_stretch) |*length, share| length.* += share * length.*;
    probe.end(moving, site.io, site.ledger, site.worker, site.query, .converge, count);
    const published = probe.begin(site.io, site.ledger);
    for (lanes.rows, 0..) |session_row, lane| {
        const row_index = session_row.index();
        const runs: u32 = if (settled[lane] == 0 or settled[lane] == std.math.maxInt(u16)) context.accuracy.itl1 else settled[lane];
        outcome.converged[row_index] = settled[lane] != 0 and settled[lane] != std.math.maxInt(u16);
        outcome.iterations[row_index] = @intCast(@min(runs, std.math.maxInt(u16)));
        outcome.steps[row_index] = .{ .accepted = runs * steps, .iterations = @intFromFloat(totals[lane]), .factors = @intFromFloat(totals[lane]), .restamps = runs };
        for (0..n) |unknown| outcome.values[row_index * n + unknown] = starts[laneIndex(unknown, lane, count)];
        const waveform = &outcome.waveforms[row_index];
        for (0..steps + 1) |step| {
            const time = periods[lane] * if (flow.grid.isEven()) @as(f64, @floatFromInt(step)) / @as(f64, @floatFromInt(steps)) else flow.grid.places[step];
            try waveform.append(gpa, time, flow.point(step), lane, count);
        }
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, count) * (steps + 1) * (n + 1) * @sizeOf(f64));
}

/// TRIAL: itl2 = 1000 a (settle 10 b) + 100 (grids) + 10 c: longest of the warm-up is a (1/64 for 1).
fn onSteps(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void {
    const n: usize = context.system.unknown_count;
    const row = table[lanes.parameterRow(0)];
    const code = context.accuracy.itl2;
    const settle = 10 * (code / 10 % 10);
    const grids = code / 100 % 10;
    const start = try gpa.alloc(f64, 2 * n);
    defer gpa.free(start);
    var periods = [1]f64{row.period};
    for (start[0..n], 0..) |*value, unknown| value.* = startValue(row, outcome, lanes, 0, unknown, n);
    var walker = try flowOf(T, gpa, context, lanes, table, 1, false, .{});
    defer walker.deinit(gpa);
    var steps: periodic.stepped.Steps = .{};
    defer steps.deinit(gpa);
    const corners = try periodic.stepped.cornersOf(gpa, context.circuit, if (row.source == .none) std.math.maxInt(u32) else @intCast(row.source.index()), periods[0]);
    defer gpa.free(corners);
    for (0..settle) |_| {
        const done = try periodic.stepped.walk(gpa, context, &walker, start[0..n], periods[0], periods[0] / 64, corners, &steps);
        if (!done) std.debug.print("warm-up failed\n", .{});
    }
    for (0..grids) |grid| {
        @memcpy(start[n..], start[0..n]);
        walker.iterations[0] = 0;
        const done = try periodic.stepped.walk(gpa, context, &walker, start[n..], periods[0], periods[0] / @as(f64, @floatFromInt(row.steps)), corners, &steps);
        if (context.accuracy.itl2 >= 2000) try steps.land(gpa, row.steps);
        const count = steps.places.items.len - 1;
        var opening: usize = 0;
        for (steps.opening.items) |opens| opening += @intFromBool(opens);
        std.debug.print("grid {d}: {} {d} steps, {d} of order one, {d} iterations\n", .{ grid, done, count, opening, walker.iterations[0] });
        var flow = try flowOf(T, gpa, context, lanes, table, @intCast(count), true, steps.grid());
        defer flow.deinit(gpa);
        flow.limit = patience(context.accuracy);
        const id = lanes.rows[0].index();
        outcome.waveforms[id].points.clearRetainingCapacity();
        try search(T, gpa, context, lanes, table, outcome, &flow, start[0..n], &periods, true);
        std.debug.print("  {} in {d} rounds, {d} iterations\n", .{ outcome.converged[id], outcome.iterations[id], outcome.steps[id].iterations });
        if (!outcome.converged[id]) continue;
        // The second look.
        var half = try steps.halved(gpa);
        defer half.deinit(gpa);
        var fine = try flowOf(T, gpa, context, lanes, table, 2 * @as(u32, @intCast(count)), false, half.grid());
        defer fine.deinit(gpa);
        fine.limit = patience(context.accuracy);
        try fine.period(gpa, context, start[0..n], &periods);
        if (fine.failed[0]) {
            std.debug.print("  look failed\n", .{});
            continue;
        }
        var pinned = [1]u32{if (row.oscillator) |phase| @intCast(phase.entry.index()) else shooting.driven};
        var update: shooting.Update = try .init(gpa, @intCast(n), &pinned);
        defer update.deinit(gpa);
        const mismatch = start[n..];
        for (mismatch, fine.point(2 * count), start[0..n]) |*miss, end, begun| miss.* = end - begun;
        update.start(mismatch, context.pool, context.width);
        while (update.running()) update.take(flow.carry(context, &periods, update.by, update.stretch, false), context.pool, context.width);
        _ = flow.carry(context, &periods, update.by, update.stretch, true);
        const points = outcome.waveforms[id].points.items;
        var worst: f64 = 0;
        var worst_at: usize = 0;
        var worst_raw: f64 = 0;
        for (0..n) |unknown| {
            var d: [2][3]f64 = @splat(@splat(0));
            var low: f64 = std.math.inf(f64);
            var high: f64 = -std.math.inf(f64);
            for (0..count + 1) |k| {
                const had = points[k * (n + 1) + 1 + unknown];
                const grd = steps.grid();
                const weight = ((if (k < count) grd.shareOf(k + 1) else 0) + (if (k > 0) grd.shareOf(k) else 0)) / 2;
                const raw = fine.point(2 * k)[unknown] - had;
                const all = raw + flow.point(k)[unknown] - had;
                const angle = 2 * std.math.pi * grd.places[k];
                for (&d, [_]f64{ raw, all }) |*sums, value| for (sums, [_]f64{ 1, 2 * @cos(angle), 2 * @sin(angle) }) |*sum, by| {
                    sum.* += weight * by * value;
                };
                low = @min(low, had);
                high = @max(high, had);
                points[k * (n + 1) + 1 + unknown] = if (context.accuracy.itl2 % 10 == 1) had + all else had;
            }
            if (high - low < @as(f64, if (context.system.voltage[unknown]) 1e-5 else 1e-9)) continue;
            const share = @max(@abs(d[1][0]), std.math.hypot(d[1][1], d[1][2])) / (high - low);
            worst_raw = @max(worst_raw, @max(@abs(d[0][0]), std.math.hypot(d[0][1], d[0][2])) / (high - low));
            if (share > worst) {
                worst = share;
                worst_at = unknown;
            }
        }
        std.debug.print("  look: {e:.1} (raw {e:.1}) at unknown {d}, {d} iterations, {d} products\n", .{ worst, worst_raw, worst_at, fine.iterations[0], update.taken });
    }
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
    const hold: periodic.Hold = if (row.source == .none) .{} else .{ .source = @intCast(row.source.index()), .volts = row.volts };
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
    const exact = context.circuit.isLinear() and !sourcesStray(context.circuit, samples, result.period, 0);
    if (result.converged and row.checked and outcome.strayed.len != 0) {
        var strayed: registry.analysis.Strayed = if (exact) .{} else try strayedFrom(T, gpa, context, one, table, outcome.values[row_index * n ..][0..n], result.period, values, samples, result.parted);
        // Of a period that is told already, or that nothing was compared with, the samples say no more.
        if (!strayed.unsolved and strayed.share < @TypeOf(strayed).told) strayed.push = try solve.growing(gpa, context, result);
        outcome.strayed[row_index] = strayed;
    }
    outcome.steps[row_index] = .{ .iterations = result.krylov, .factors = result.iterations };
    const waveform = &outcome.waveforms[row_index];
    for (0..samples + 1) |sample| {
        const time = result.period * @as(f64, @floatFromInt(sample)) / @as(f64, @floatFromInt(samples));
        try waveform.append(gpa, time, values, sample % samples, samples);
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, (samples + 1) * (n + 1) * @sizeOf(f64));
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
    if (least > 0) flow.limit = patience(context.accuracy);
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
    flow.limit = patience(context.accuracy);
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
