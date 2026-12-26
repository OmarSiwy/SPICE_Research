//! The periodic steady state: a circuit, one parameter row per lane (the
//! period or its guess, the start, the grid and the harmonics, and for an
//! autonomous circuit the phase condition) and the accuracy options in; per
//! lane one period of the steady state out: its points with their times
//! (the period is the last point's time), the state at t = 0 as the row's
//! values, whether it converged and its iterations. Two solvers, the plan's
//! choice (`plan.Steady`): shooting, Newton on `x(T) - x(0) = 0` with the
//! fixed-grid trapezoid as the flow and the monodromy from its step
//! sensitivities (`periodic.Flow`, `steady.shooting`), the lanes stepping
//! together; harmonic balance, Newton on the collocation residual of one
//! period's `2K + 1` samples, the samples the lanes of one device stage
//! and each lane solved on its own (`periodic.Balance`). An autonomous
//! circuit adds its period as an unknown, pinned by `x(0)[entry] = level`.
//! Shooting's start is the row's operating point or given unknowns;
//! harmonic balance starts a driven circuit at that point in every sample
//! and an oscillator at one period of the flow from it. Each lane is
//! decided on its own, so its bytes are its run alone.
//! Cites: circuit-sim-by-hand `analyses/07-harmonic-balance.md` and
//! `08-shooting-pss-and-oscillators.md`; build brief 3 (the incumbent's
//! "shooting or harmonic balance for periodic steady state") and decision
//! 6.4; docs/DECISIONS.md P1 to P6.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const default_technique`, `pub const forms_lane_batches`, `pub const drops_positions`, `pub const family`
//! - `pub const iterations_estimate`: the planner's guess of a row's Newton iterations.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Steady = enum(u8)`: the plan's solver.
//! - `pub const Start = union(enum)`: where a lane's first guess comes from.
//! - `pub const Oscillator = struct`: the phase condition of an autonomous circuit.
//! - `pub const Params = struct`: one periodic steady state.
//! - `pub fn schema(circuit: *const Circuit) core.QuerySchema`
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn evaluations(params: Params, circuit: *const Circuit) u64`
//! - `pub fn Context(comptime T: type) type`: what one lane batch runs on.
//! - `pub fn run(comptime technique: techniques.Tag, gpa: Allocator, context: Context(...), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn excess(context: anytype, lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) ?registry.analysis.Excess`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const probe = @import("probe");
const exec = @import("exec");
const solver = @import("solver");
const rowWithin = solver.nonlinear.newton.rowWithin;
const device = @import("device");
const assembly = @import("assembly");
const techniques = @import("techniques");
const registry = @import("registry");
const periodic = @import("periodic");
const laneIndex = core.lanes.laneIndex;
const direct = solver.linear.direct;
const shooting = solver.steady.shooting;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "pss";

/// R1, R2 and R4, as a transient needs them (A08: an accurate, repeatable
/// integrator), and R6: harmonic balance's preconditioner factors
/// `G + jkwC` (A07). R8 is met by recomputing `G` and `C` along the period
/// (shooting carries the sensitivities, harmonic balance holds its samples).
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .index_one, .complex_solves });

/// The formulation a periodic steady state is written in unless the plan says otherwise.
pub const default_technique = .charge_flux_mna;

/// Periodic steady states of one circuit are independent: a sweep's points are lanes.
pub const forms_lane_batches = true;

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
    /// Steps of the shooting flow's fixed grid per period.
    steps: u32 = 100,
    /// Harmonics `K` of harmonic balance; its period has `2K + 1` samples.
    harmonics: u16 = 8,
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
    /// How shooting's orbit follows the last step of its start; null leaves
    /// it to the memory it takes (`shooting.movedBy`), and `Steps.moved`
    /// says which it was.
    moved: ?shooting.Moved = null,
};

/// The least steps of the period in time that decides whether a found one stands.
const steps_checked = 1024;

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

/// What a periodic steady state publishes on `circuit`: the time, then one column per unknown.
pub fn schema(circuit: *const Circuit) core.QuerySchema {
    assert(circuit.unknown_count >= 1);
    return .{ .kind = .pss, .columns = circuit.unknown_count + 1, .portless = false, .plotname = "Periodic Steady State", .scale = "time" };
}

/// A start from an operating point needs that point first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return switch (params.start) {
        .operating_point => |row| .{ .analyses = .{ "op", "", "", "" }, .params = .{ row, 0, 0, 0 }, .count = 1 },
        .initial => .{},
    };
}

/// The device evaluations one row is expected to cost.
pub fn evaluations(params: Params, circuit: *const Circuit) u64 {
    _ = params;
    var instances: u64 = 0;
    for (circuit.batches) |batch| instances += batch.instance_count;
    return instances * iterations_estimate;
}

/// What one lane batch runs on, as a transient's, and the plan's solver.
pub fn Context(comptime T: type) type {
    return struct {
        circuit: *const Circuit,
        layout: assembly.Layout,
        system: *const T.System,
        linear: direct.Symbolic,
        accuracy: core.Accuracy,
        pool: *exec.Pool,
        width: exec.Width,
        site: assembly.Site,
        steady: Steady = .shooting,
    };
}

/// Runs one lane batch of periodic steady states on `technique` with the
/// plan's solver: lane `l` is session row `lanes.rows[l]` at its row of
/// `table`. Writes into that row of `outcome` one period's points (time,
/// then the unknowns; the last at the period, equal to the first), the
/// state at t = 0, whether it converged, its Newton iterations (shooting:
/// its shooting iterations) and its steps. Allocates its working planes
/// from `gpa` and frees them before it returns; the waveform is grown with
/// `gpa`, as the spine expects. Errors: `OutOfMemory`. Asserts
/// valid rows.
pub fn run(
    comptime technique: techniques.Tag,
    gpa: Allocator,
    context: Context(techniques.Module(technique)),
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) Allocator.Error!void {
    const T = techniques.Module(technique);
    const n: usize = context.system.unknown_count;
    assert(outcome.waveforms.len == outcome.converged.len);
    for (0..lanes.count()) |lane| {
        const row = table[lanes.parameterRow(lane)];
        assert(row.period > 0);
        if (row.oscillator) |phase| assert(phase.entry.index() < n);
        if (row.start == .initial) assert(row.start.initial.len == n);
    }
    switch (context.steady) {
        // Lanes that go through a period together take the same steps: those that ask for others go by themselves.
        .shooting => {
            var first: usize = 0;
            while (first < lanes.count()) {
                const row = table[lanes.parameterRow(first)];
                var end = first + 1;
                while (end < lanes.count()) : (end += 1) {
                    const other = table[lanes.parameterRow(end)];
                    if (other.steps != row.steps or other.moved != row.moved) break;
                }
                var together = lanes;
                together.rows = lanes.rows[first..end];
                try shoot(T, gpa, context, together, table, outcome);
                first = end;
            }
        },
        .harmonic_balance => for (0..lanes.count()) |lane| try balance(T, gpa, context, lanes, lane, table, outcome),
    }
}

/// More harmonics than a period's samples have room for, where harmonic balance solves it.
pub fn excess(context: anytype, lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) ?registry.analysis.Excess {
    _ = outcome;
    if (context.steady != .harmonic_balance) return null;
    const most = (solver.steady.spectral.samples_max - 1) / 2;
    for (0..lanes.count()) |lane| {
        const asked = table[lanes.parameterRow(lane)].harmonics;
        if (asked > most) return .{ .what = .harmonics, .asked = asked, .most = most };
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

/// Writes for each lane that converged the unknown whose wave a period in time from its start does not keep, and how far it is off by its mean or its
/// first harmonic, over its swing (DECISIONS P15); null where a step of it fails. `had[unknown, lane]` is the wave found at `samples` points. A run of `look`
/// steps serves a lane where it keeps them all and no source has more between the samples than in them; else one of `steps_checked` or more decides.
fn strayedFrom(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, starts: []const f64, periods: []const f64, had: []const Wave, samples: usize, look: usize, outcome: registry.analysis.Outcome) Allocator.Error!void {
    const count = lanes.count();
    assert(had.len == starts.len and periods.len == count);
    const stands = try gpa.alloc(bool, count);
    defer gpa.free(stands);
    for (stands, lanes.rows) |*stood, row| stood.* = !outcome.converged[row.index()];
    for ([_]usize{ look, @max(steps_checked, 2 * samples) }) |steps| {
        if (std.mem.findScalar(bool, stands, false) == null) return;
        var flow = try rerun(T, gpa, context, lanes, table, starts, periods, @intCast(steps));
        defer flow.deinit(gpa);
        for (lanes.rows, stands, periods, flow.failed, 0..) |row, *stood, length, failed, lane| if (!stood.*) {
            var furthest: registry.analysis.Strayed = .{ .unknown = .from(0), .share = 0 };
            for (0..context.system.unknown_count) |unknown| {
                var ran: Wave = .{};
                for (0..steps) |step| ran.add(step, steps, flow.point(step)[laneIndex(unknown, lane, count)]);
                // What Newton may leave of a level is no matter of the samples.
                const floor = context.accuracy.reltol * @max(@abs(ran.low), @abs(ran.high)) + if (context.system.voltage[unknown]) context.accuracy.vntol else context.accuracy.abstol;
                const share = ran.apart(had[laneIndex(unknown, lane, count)], floor);
                if (share > furthest.share) furthest = .{ .unknown = .from(@intCast(unknown)), .share = share };
            }
            outcome.strayed[row.index()] = if (failed) null else furthest;
            stood.* = !failed and furthest.share < looked_max and !sourcesStray(context.circuit, samples, length, looked_max);
        };
    }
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

/// Shooting on every lane at once: one period of the flow, then each
/// active lane's Newton update, until every lane is settled or failed or
/// `itl1` periods have run (DECISIONS P2).
fn shoot(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void {
    const site = context.site;
    const count = lanes.count();
    const n: usize = context.system.unknown_count;
    const steps = table[lanes.parameterRow(0)].steps;
    var autonomous = false;
    for (0..count) |lane| {
        const row = table[lanes.parameterRow(lane)];
        assert(row.steps == steps);
        assert(row.moved == table[lanes.parameterRow(0)].moved);
        autonomous = autonomous or row.oscillator != null;
    }

    const moved = shooting.movedBy(table[lanes.parameterRow(0)].moved, n, steps);
    const gathered = probe.begin(site.io);
    const starts = try gpa.alloc(f64, n * count + (n + 1) * count + 2 * @as(usize, count) + n * n + 3 * (n + 1) + (n + 1) * (n + 1));
    defer gpa.free(starts);
    var rest = starts[n * count ..];
    // Each lane's last step, of its start and then of its period: zero until it settles.
    const last = take(&rest, (n + 1) * count);
    const periods = take(&rest, count);
    const totals = take(&rest, count);
    const monodromy = take(&rest, n * n);
    const mismatch = take(&rest, n + 1);
    const column = take(&rest, n + 1);
    const delta = take(&rest, n + 1);
    const matrix = take(&rest, (n + 1) * (n + 1));
    const settled = try gpa.alloc(u16, count);
    defer gpa.free(settled);
    for (0..count) |lane| {
        const row = table[lanes.parameterRow(lane)];
        periods[lane] = row.period;
        for (0..n) |unknown| starts[laneIndex(unknown, lane, count)] = startValue(row, outcome, lanes, lane, unknown, n);
    }
    @memset(settled, 0);
    @memset(totals, 0);
    @memset(last, 0);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, count);
    // The flow's step-size planes open their own regions.
    var flow: periodic.Flow(T) = try .init(gpa, context, count, steps, @intCast(n + @intFromBool(autonomous)), moved == .by_sensitivities);
    defer flow.deinit(gpa);
    for (0..count) |lane| {
        const row = table[lanes.parameterRow(lane)];
        if (row.source != .none) flow.hold(lane, @intCast(row.source.index()), row.volts);
    }
    try warmUp(T, gpa, context, lanes, table, starts[0 .. n * count], periods, steps);
    for (0..count) |lane| {
        const row = table[lanes.parameterRow(lane)];
        if (row.oscillator) |phase| starts[laneIndex(phase.entry.index(), lane, count)] = phase.level;
    }

    var active = count;
    for (0..context.accuracy.itl1) |iteration| {
        if (active == 0) break;
        try flow.period(gpa, context, starts[0 .. n * count], periods);
        const converging = probe.begin(site.io);
        for (0..count) |lane| {
            if (settled[lane] != 0) continue;
            totals[lane] += @floatFromInt(flow.iterations[lane]);
            const row = table[lanes.parameterRow(lane)];
            const end = flow.point(steps);
            for (0..n) |i| {
                mismatch[i] = end[laneIndex(i, lane, count)] - starts[laneIndex(i, lane, count)];
                for (0..n) |j| monodromy[i * n + j] = flow.sensitivity(j)[laneIndex(i, lane, count)];
                if (row.oscillator != null) column[i] = flow.sensitivity(n)[laneIndex(i, lane, count)];
            }
            var period_step: f64 = 0;
            const solved = if (row.oscillator) |phase| autonomous_step: {
                const pinned: shooting.Phase = .{ .entry = @intCast(phase.entry.index()), .level = phase.level };
                period_step = shooting.autonomousStep(n, monodromy, column[0..n], mismatch[0..n], pinned, matrix, delta) catch break :autonomous_step false;
                break :autonomous_step true;
            } else driven_step: {
                shooting.drivenStep(n, monodromy, mismatch[0..n], matrix[0 .. n * n], delta[0..n]) catch break :driven_step false;
                break :driven_step true;
            };
            if (flow.failed[lane] or !solved) {
                settled[lane] = std.math.maxInt(u16);
                active -= 1;
                continue;
            }
            if (within(context, starts, delta[0..n], lane, count) and @abs(period_step) <= context.accuracy.reltol * periods[lane]) {
                settled[lane] = @intCast(iteration + 1);
                active -= 1;
                // Kept apart from the start, which the periods the other lanes still need run from.
                for (0..n) |i| last[laneIndex(i, lane, count)] = delta[i];
                last[laneIndex(n, lane, count)] = period_step;
                continue;
            }
            for (0..n) |i| starts[laneIndex(i, lane, count)] += delta[i];
            periods[lane] += period_step;
        }
        probe.end(converging, site.io, site.ledger, site.worker, site.query, .converge, count);
    }

    // The orbit after the last step of its start and period (DECISIONS SC10).
    const moving = probe.begin(site.io);
    for (starts[0 .. n * count], last[0 .. n * count]) |*value, change| value.* += change;
    for (periods, last[n * count ..]) |*length, change| length.* += change;
    if (moved == .by_sensitivities) flow.moveBy(last[0 .. @as(usize, flow.columns) * count]);
    probe.end(moving, site.io, site.ledger, site.worker, site.query, .converge, count);
    var again: ?periodic.Flow(T) = if (moved == .by_period) try rerun(T, gpa, context, lanes, table, starts[0 .. n * count], periods, steps) else null;
    defer if (again) |*period| period.deinit(gpa);
    if (again) |*period| for (settled, totals, period.failed, period.iterations) |*mark, *total, failed, iterations| {
        if (failed) mark.* = std.math.maxInt(u16);
        total.* += @floatFromInt(iterations);
    };
    const orbit = if (again) |*period| period else &flow;
    const published = probe.begin(site.io);
    for (lanes.rows, 0..) |session_row, lane| {
        const row_index = session_row.index();
        const runs: u32 = if (settled[lane] == 0 or settled[lane] == std.math.maxInt(u16)) context.accuracy.itl1 else settled[lane];
        outcome.converged[row_index] = settled[lane] != 0 and settled[lane] != std.math.maxInt(u16);
        outcome.iterations[row_index] = @intCast(@min(runs, std.math.maxInt(u16)));
        outcome.steps[row_index] = .{ .moved = moved, .accepted = (runs + @intFromBool(moved == .by_period)) * steps, .iterations = @intFromFloat(totals[lane]), .factors = @intFromFloat(totals[lane]), .restamps = runs };
        for (0..n) |unknown| outcome.values[row_index * n + unknown] = starts[laneIndex(unknown, lane, count)];
        const waveform = &outcome.waveforms[row_index];
        for (0..steps + 1) |step| {
            const time = periods[lane] * @as(f64, @floatFromInt(step)) / @as(f64, @floatFromInt(steps));
            try waveform.append(gpa, time, orbit.point(step), lane, count);
        }
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, count) * (steps + 1) * (n + 1) * @sizeOf(f64));

    if (outcome.strayed.len == 0) return;
    const had = try gpa.alloc(Wave, n * count);
    defer gpa.free(had);
    @memset(had, .{});
    for (0..steps) |step| for (had, orbit.point(step)[0..had.len]) |*wave, value| wave.add(step, steps, value);
    // On its own grid the period is what it was; with half the steps it is off by three times what it is itself, the rule being of second order.
    try strayedFrom(T, gpa, context, lanes, table, starts[0 .. n * count], periods, had, steps, @max(1, steps / 2), outcome);
}

/// One period of the flow from `starts` over `periods`, without
/// sensitivities: the orbit of a start that has moved. Caller owns the flow.
fn rerun(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, starts: []const f64, periods: []const f64, steps: u32) Allocator.Error!periodic.Flow(T) {
    var flow: periodic.Flow(T) = try .init(gpa, context, lanes.count(), steps, 0, false);
    errdefer flow.deinit(gpa);
    for (0..lanes.count()) |lane| {
        const row = table[lanes.parameterRow(lane)];
        if (row.source != .none) flow.hold(lane, @intCast(row.source.index()), row.volts);
    }
    try flow.period(gpa, context, starts, periods);
    return flow;
}

/// Harmonic balance on one lane: its guess (the start in every sample, or
/// for an oscillator one period of the flow from it), Newton, its samples
/// published with the first again at the period.
fn balance(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, lane: usize, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void {
    const site = context.site;
    const n: usize = context.system.unknown_count;
    const row = table[lanes.parameterRow(lane)];
    const one: registry.analysis.Lanes = .{ .rows = lanes.rows[lane..][0..1], .queries = lanes.queries, .prerequisite_starts = lanes.prerequisite_starts, .prerequisites = lanes.prerequisites };
    const samples: usize = 2 * @as(usize, row.harmonics) + 1;

    // The stage's step-size planes open their own regions.
    var solve: periodic.Balance(T) = try .init(gpa, context, row.harmonics, row.oscillator != null);
    defer solve.deinit(gpa);
    const gathered = probe.begin(site.io);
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
        try warmUp(T, gpa, context, one, table, start, &.{row.period}, @intCast(per_sample * samples));
        if (row.oscillator) |phase| start[phase.entry.index()] = phase.level;
        var flow = try rerun(T, gpa, context, one, table, start, &.{row.period}, @intCast(per_sample * samples));
        defer flow.deinit(gpa);
        for (0..samples) |sample| for (0..n) |unknown| {
            guess[unknown * samples + sample] = flow.point(per_sample * sample)[unknown];
        };
    }
    const pinned: ?shooting.Phase = if (row.oscillator) |phase| .{ .entry = @intCast(phase.entry.index()), .level = phase.level } else null;
    const result = try solve.solve(gpa, context, guess[0 .. n * samples], row.period, pinned, hold);

    const published = probe.begin(site.io);
    const row_index = lanes.rows[lane].index();
    const values = solve.solution();
    outcome.converged[row_index] = result.converged;
    outcome.iterations[row_index] = result.iterations;
    for (0..n) |unknown| outcome.values[row_index * n + unknown] = values[unknown * samples];
    // A linear circuit has no harmonic but its sources': where the samples hold those, the balance is the answer.
    const exact = context.circuit.isLinear() and !sourcesStray(context.circuit, samples, result.period, 0);
    if (result.converged and outcome.strayed.len != 0 and !exact) {
        const had = try gpa.alloc(Wave, n);
        defer gpa.free(had);
        @memset(had, .{});
        for (had, 0..) |*wave, unknown| for (values[unknown * samples ..][0..samples], 0..) |value, sample| wave.add(sample, samples, value);
        try strayedFrom(T, gpa, context, one, table, outcome.values[row_index * n ..][0..n], &.{result.period}, had, samples, samples, outcome);
    }
    outcome.steps[row_index] = .{ .iterations = result.krylov, .factors = result.iterations };
    const waveform = &outcome.waveforms[row_index];
    for (0..samples + 1) |sample| {
        const time = result.period * @as(f64, @floatFromInt(sample)) / @as(f64, @floatFromInt(samples));
        try waveform.append(gpa, time, values, sample % samples, samples);
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, (samples + 1) * (n + 1) * @sizeOf(f64));
}

/// Each lane's `settle` periods of the plain flow from `starts` (one plane
/// of the batch's lanes), `steps` a period; the lanes that settle nothing
/// keep their start. An oscillator's start becomes the last period's point
/// nearest where its phase unknown crosses its level rising (the period's
/// end when it does not), so the phase condition moves it little.
fn warmUp(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, starts: []f64, periods: []const f64, steps: u32) Allocator.Error!void {
    const count = lanes.count();
    const n: usize = context.system.unknown_count;
    var most: u16 = 0;
    for (0..count) |lane| most = @max(most, table[lanes.parameterRow(lane)].settle);
    if (most == 0) return;
    var flow: periodic.Flow(T) = try .init(gpa, context, count, steps, 0, false);
    defer flow.deinit(gpa);
    for (0..count) |lane| {
        const row = table[lanes.parameterRow(lane)];
        if (row.source != .none) flow.hold(lane, @intCast(row.source.index()), row.volts);
    }
    for (0..most) |period| {
        try flow.period(gpa, context, starts, periods);
        for (0..count) |lane| {
            const row = table[lanes.parameterRow(lane)];
            if (period >= row.settle) continue;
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

/// Lane `lane`'s first guess of `unknown`: its operating point's or its given value.
fn startValue(row: Params, outcome: registry.analysis.Outcome, lanes: registry.analysis.Lanes, lane: usize, unknown: usize, n: usize) f64 {
    return switch (row.start) {
        .operating_point => outcome.values[lanes.prerequisite(lane, 0).index() * n + unknown],
        .initial => |values| values[unknown],
    };
}

/// Whether lane `lane`'s update `delta` passes SPICE's test against its start.
fn within(context: anytype, starts: []const f64, delta: []const f64, lane: usize, count: u32) bool {
    const accuracy = context.accuracy;
    for (delta, 0..) |change, unknown| {
        const value = starts[laneIndex(unknown, lane, count)];
        const floor = if (context.system.voltage[unknown]) accuracy.vntol else accuracy.abstol;
        if (!rowWithin(core.lanes.Lanes(f64, 1), value, value + change, floor, accuracy.reltol)) return false;
    }
    return true;
}
