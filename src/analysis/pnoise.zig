//! Periodic noise: a circuit, one parameter row per lane (a periodic
//! steady state, an output unknown and a frequency sweep) and the accuracy
//! options in; per lane and frequency the output's noise density and each
//! source's share of it out, cyclostationary sources and folding included.
//! The circuit is linearised along the orbit the `pss` row published, and
//! each frequency is one transposed solve of the conversion matrix, all of a
//! sweep together (`periodic.sweep`): `J^T y = c` with `c` the output's mean over the
//! samples, so `y` holds the transfer from every row at every sample (A05's
//! adjoint, here periodic). A source between rows `a` and `b` whose
//! density follows the orbit, `S(t_n)`, modulated into sideband `k` by
//! `exp(jk w0 t)`, reaches the output with `sum_n (y_a - y_b)_n
//! sqrt(S(t_n)) exp(jk w0 t_n)`; its share is the sum over all `S`
//! sidebands of that transfer's squared magnitude, which is `S sum_n
//! |(y_a - y_b)_n|^2 S(t_n)` (Parseval). The densities are the devices'
//! own at each sample (`small_signal.noise_sources`, white). The batch's
//! spine, each stage one region: the orbit linearised and its densities
//! (`evaluate`, `stamp_linear`, `assemble`), per frequency the
//! preconditioner and the transposed solve (`factor`, `solve`), the shares
//! (`output`). Each lane runs on its own, so its bytes are its run alone.
//! Where a row names an instant of the period, `c` is the output there, by the
//! weights its trigonometric interpolant gives the samples, in place of its
//! mean. Then what enters at the sweep's frequency is heard at all sidebands of
//! the output at once, and a source's share is `|sum_n (y_a - y_b)_n
//! sqrt(S(t_n))|^2`: the density whose integral is the variance at that instant.
//! Not for an autonomous orbit: its multiplier at 1 makes the conversion
//! matrix singular at the carrier (A09 section 4).
//! Cites: circuit-sim-by-hand `analyses/09-periodic-small-signal-pac-pnoise.md`
//! section 3 (PNOISE by one adjoint solve, folding over the sidebands) and
//! `scripts/s08_sup.py` (`pnoise`); round 3 `timescales/REPORT.md` 3.4
//! (20.9988 nV/rtHz by three routes); docs/DECISIONS.md P8, P27.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const family`
//! - `pub const iterations_estimate`: no Newton iteration.
//! - `pub const carried_noise: device.Carried`: the kinds of source it folds.
//! - `pub const Context`: what one lane batch runs on (`small_signal`).
//! - `pub const Params = struct`: one PNOISE sweep.
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn excess(context: anytype, lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) ?registry.analysis.Excess`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const probe = @import("probe");
const exec = @import("exec");
const steady = @import("steady");
const assembly = @import("assembly");
const technique = @import("technique");
const registry = @import("registry");
const small_signal = @import("small_signal");
const periodic = @import("periodic");
const noise_sources = small_signal.noise_sources;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "pnoise";

/// A09's box for PNOISE: R1, R2, R5 (the transposed solve), R6 and R7
/// (bias-dependent noise along the period, the devices'); R8 by
/// rebuilding `G` and `C` at the orbit's samples.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .adjoint_solves, .complex_solves, .noise_definitions });

/// White sources alone: a sideband folds a flicker source by its own
/// frequency, which this sum does not. A run names those it leaves out (NO1).
pub const carried_noise: device.Carried = .white;

/// The lane family the planner prices a batch of PNOISE sweeps as.
pub const family = .frequency;

/// PNOISE iterates no Newton: one transposed solve per frequency.
pub const iterations_estimate = 0;

/// What one lane batch runs on.
pub const Context = small_signal.Context;

/// One PNOISE sweep.
pub const Params = struct {
    /// The row of the session's `pss` table this sweep linearises along.
    periodic: u32 = 0,
    /// The unknown whose noise is measured.
    output: core.UnknownId,
    /// The node its volts are measured against; `.none` for ground.
    against: core.UnknownId = .none,
    sweep: small_signal.Sweep,
    /// The time of the period at which the noise is asked for, in seconds from zero on; null for its mean over the period.
    instant: ?f64 = null,
};

/// The output's response at one sample of the orbit to a unit that enters one unknown and leaves another, ground reading zero.
const Gains = struct {
    y: [2][]const f64,
    ground: u32,
    samples: u32,
    sample: usize,

    pub fn of(gains: Gains, into: u32, from: u32) [2]f64 {
        var parts: [2]f64 = undefined;
        for (&parts, gains.y) |*part, y| {
            const a = if (into == gains.ground) 0 else y[into * gains.samples + gains.sample];
            const b = if (from == gains.ground) 0 else y[from * gains.samples + gains.sample];
            part.* = a - b;
        }
        return parts;
    }
};

/// What the lanes of a batch read, and the table each writes its own row of.
const Job = struct { gpa: Allocator, lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome };

/// How an answer is published: the output's density and each source's share.
const Shares = struct {
    sources: *const noise_sources.Sources,
    samples: u32,
    /// Whether the answer is to the output at one instant, not to its mean.
    is_strobed: bool,

    fn put(shares: Shares, _: *exec.Pool, hertz: f64, y: []const f64, _: []f64, into: []f64) void {
        const sources = shares.sources;
        const samples = shares.samples;
        var total: f64 = 0;
        for (into[2..], 0..) |*share, source| {
            share.* = 0;
            if (sources.follows[source]) continue; // in its source's first row
            if (shares.is_strobed) share.* = shares.strobed(source, y) else {
                var sum: f64 = 0;
                for (0..samples) |sample| sum += sources.power(source, sample, shares.gains(y, sample));
                share.* = @as(f64, @floatFromInt(samples)) * sum;
            }
            total += share.*;
        }
        into[0..2].* = .{ hertz, @sqrt(total) };
    }

    /// What `source` adds at the instant: its parts from all samples are one noise, so they add before they are squared.
    /// A sample at a time, as `response` has a source's rows: of 10,000 sources some 10 M instructions, where the solve takes 7 G.
    fn strobed(shares: Shares, source: usize, y: []const f64) f64 {
        var sum = [2]f64{ 0, 0 };
        for (0..shares.samples) |sample| {
            const answer = shares.sources.response(source, sample, shares.gains(y, sample));
            const factor = std.math.copysign(@sqrt(@abs(answer.density)), answer.density);
            for (&sum, answer.gain) |*into, gain| into.* += factor * gain;
        }
        return sum[0] * sum[0] + sum[1] * sum[1];
    }

    fn gains(shares: Shares, y: []const f64, sample: usize) Gains {
        return .{ .y = .{ y[0 .. y.len / 2], y[y.len / 2 ..] }, .ground = shares.sources.ground, .samples = shares.samples, .sample = sample };
    }
};

/// A sweep needs its periodic steady state first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "pss", "", "", "" }, .params = .{ params.periodic, 0, 0, 0 }, .count = 1 };
}

/// Runs one lane batch of PNOISE sweeps on `technique`: lane `l` is
/// session row `lanes.rows[l]` at its row of `table`. Writes into that row
/// of `outcome` its waveform (per frequency: the frequency, the output's
/// density per root hertz as `noise` publishes it, each source's share in
/// the output's unit squared per hertz), up to the first frequency whose
/// solve did not end, and whether there was none. Allocates its planes from `gpa` and frees
/// them before it returns; the waveform is grown with `gpa`. Errors:
/// `OutOfMemory`. Asserts an output unknown of the circuit.
pub fn run(
    gpa: Allocator,
    context: Context(technique),
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) Allocator.Error!void {
    assert(outcome.waveforms.len == outcome.converged.len);
    var points: u32 = 0;
    for (0..lanes.count()) |lane| points = @max(points, table[lanes.parameterRow(lane)].sweep.count());
    const job: Job = .{ .gpa = gpa, .lanes = lanes, .table = table, .outcome = outcome };
    try periodic.eachLane(gpa, context, lanes.count(), points, &job, sharesOf);
}

/// An orbit of more samples than a noise has room for.
pub fn excess(context: anytype, lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) ?registry.analysis.Excess {
    _ = table;
    for (0..lanes.count()) |lane| {
        const samples = periodic.samplesOf(outcome.waveforms[lanes.prerequisite(lane, 0).index()].points.items, context.system.unknown_count);
        if (samples > steady.spectral.samples_max) return .{ .what = .samples, .asked = samples, .most = steady.spectral.samples_max };
    }
    return null;
}

/// The result of one sweep: per frequency the output's density and each
/// source's share, named `onoise_spectrum` and by source, at an instant as over the period. Copies `points`
/// into `arena`. Asserts whole points.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    _ = params;
    _ = names;
    const columns = 2 + noise_sources.count(circuit, carried_noise);
    assert(points.len % columns == 0);
    const varnames = try arena.alloc([]const u8, columns);
    varnames[0] = "frequency";
    varnames[1] = "onoise_spectrum";
    try noise_sources.names(arena, circuit, carried_noise, "", varnames[2..]);
    return .{ .plotname = "PNOISE Analysis", .varnames = varnames, .is_complex = false, .npoints = points.len / columns, .data = try arena.dupe(f64, points) };
}

// ---- private ----

/// One lane's sweep about its orbit.
fn sharesOf(job: *const Job, context: Context(technique), lane: usize) Allocator.Error!void {
    const gpa = job.gpa;
    const site = context.site;
    const n: usize = context.system.unknown_count;
    const row = job.table[job.lanes.parameterRow(lane)];
    const session_row = job.lanes.rows[lane].index();
    assert(row.output.index() < n);
    assert(row.against != row.output);
    var conversion: periodic.Conversion(technique) = try .init(gpa, context, job.outcome.waveforms[job.lanes.prerequisite(lane, 0).index()].points.items);
    defer conversion.deinit(gpa);
    const samples = conversion.sample_count;

    const densities = probe.begin(site.io, site.ledger);
    var sources: noise_sources.Sources = try .init(gpa, context.circuit, context.layout, samples, carried_noise);
    defer sources.deinit(gpa);
    sources.evaluate(context.circuit, context.layout, conversion.linearized.x, conversion.linearized.stage.state.committed, context.pool);
    probe.end(densities, site.io, site.ledger, site.worker, site.query, .evaluate, @as(u64, sources.count) * samples);

    const rhs = try gpa.alloc(f64, 2 * n * samples);
    defer gpa.free(rhs);
    @memset(rhs, 0);
    const heard = rhs[row.output.index() * samples ..][0..samples];
    if (row.instant) |instant| steady.spectral.interpolation(instant * conversion.omega_pump / (2 * std.math.pi), heard) else @memset(heard, 1 / @as(f64, @floatFromInt(samples)));
    if (row.against != .none) for (rhs[row.against.index() * samples ..][0..samples], heard) |*other, weight| {
        other.* = -weight;
    };

    const shares: Shares = .{ .sources = &sources, .samples = samples, .is_strobed = row.instant != null };
    job.outcome.converged[session_row] = try periodic.sweep(technique, gpa, context, &conversion, row.sweep, .transposed, rhs, &job.outcome.waveforms[session_row].points, 2 + sources.count, shares, Shares.put);
    job.outcome.iterations[session_row] = 0;
}
