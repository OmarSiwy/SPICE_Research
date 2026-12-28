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
//! Not for an autonomous orbit: its multiplier at 1 makes the conversion
//! matrix singular at the carrier (A09 section 4).
//! Cites: circuit-sim-by-hand `analyses/09-periodic-small-signal-pac-pnoise.md`
//! section 3 (PNOISE by one adjoint solve, folding over the sidebands) and
//! `scripts/s08_sup.py` (`pnoise`); round 3 `timescales/REPORT.md` 3.4
//! (20.9988 nV/rtHz by three routes); docs/DECISIONS.md P8.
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
const solver = @import("solver");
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

/// Where a sweep's answers go: the output's density and each source's share at its frequency's place among the points.
const Shares = struct {
    sources: *const noise_sources.Sources,
    site: assembly.Site,
    samples: u32,
    hertz: []const f64,
    points: []f64,

    fn put(shares: Shares, index: u32, y: []const f64, scratch: []f64) void {
        _ = scratch;
        const site = shares.site;
        const scope = probe.begin(site.io, site.ledger);
        const sources = shares.sources;
        const samples = shares.samples;
        const into = shares.points[index * (2 + sources.count) ..][0 .. 2 + sources.count];
        var total: f64 = 0;
        for (into[2..], 0..) |*share, source| {
            share.* = 0;
            if (sources.follows[source]) continue; // in its source's first row
            var sum: f64 = 0;
            for (0..samples) |sample| sum += sources.power(source, sample, Gains{ .y = .{ y[0 .. y.len / 2], y[y.len / 2 ..] }, .ground = sources.ground, .samples = samples, .sample = sample });
            share.* = @as(f64, @floatFromInt(samples)) * sum;
            total += share.*;
        }
        into[0..2].* = .{ shares.hertz[index], @sqrt(total) };
        probe.end(scope, site.io, site.ledger, site.worker, site.query, .output, into.len * @sizeOf(f64));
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
    const T = technique;
    const site = context.site;
    const n: usize = context.system.unknown_count;
    assert(outcome.waveforms.len == outcome.converged.len);
    for (lanes.rows, 0..) |session_row, lane| {
        const row = table[lanes.parameterRow(lane)];
        assert(row.output.index() < n);
        assert(row.against != row.output);
        const points = outcome.waveforms[lanes.prerequisite(lane, 0).index()].points.items;
        var conversion: periodic.Conversion(T) = try .init(gpa, context, points);
        defer conversion.deinit(gpa);
        const samples = conversion.sample_count;
        const plane = n * samples;

        const densities = probe.begin(site.io, site.ledger);
        var sources: noise_sources.Sources = try .init(gpa, context.circuit, context.layout, samples, carried_noise);
        defer sources.deinit(gpa);
        sources.evaluate(context.circuit, context.layout, conversion.linearized.x, conversion.linearized.stage.state.committed, context.pool);
        probe.end(densities, site.io, site.ledger, site.worker, site.query, .evaluate, @as(u64, sources.count) * samples);

        const count = row.sweep.count();
        const rhs = try gpa.alloc(f64, 2 * plane + 2 * @as(usize, count));
        defer gpa.free(rhs);
        const hertz, const omegas = .{ rhs[2 * plane ..][0..count], rhs[2 * plane + count ..] };
        for (hertz, omegas, 0..) |*f, *w, index| {
            f.* = row.sweep.frequency(@intCast(index));
            w.* = 2 * std.math.pi * f.*;
        }
        @memset(rhs[0 .. 2 * plane], 0);
        @memset(rhs[row.output.index() * samples ..][0..samples], 1 / @as(f64, @floatFromInt(samples)));
        if (row.against != .none) @memset(rhs[row.against.index() * samples ..][0..samples], -1 / @as(f64, @floatFromInt(samples)));
        // Every frequency's points at once: the answers come in the sweep's own order of solves.
        const points_of = 2 + sources.count;
        const published = &outcome.waveforms[session_row.index()].points;
        const before = published.items.len;
        try published.ensureUnusedCapacity(gpa, points_of * count);
        published.items.len += points_of * count;

        const shares: Shares = .{ .sources = &sources, .site = site, .samples = samples, .hertz = hertz, .points = published.items[before..] };
        const ended = try periodic.sweep(T, gpa, context, &conversion, omegas, .transposed, rhs[0 .. 2 * plane], shares, Shares.put);
        published.shrinkRetainingCapacity(before + points_of * ended);
        const converged = ended == count;
        outcome.converged[session_row.index()] = converged;
        outcome.iterations[session_row.index()] = 0;
    }
}

/// An orbit of more samples than a noise has room for.
pub fn excess(context: anytype, lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) ?registry.analysis.Excess {
    _ = table;
    for (0..lanes.count()) |lane| {
        const samples = periodic.samplesOf(outcome.waveforms[lanes.prerequisite(lane, 0).index()].points.items, context.system.unknown_count);
        if (samples > solver.steady.spectral.samples_max) return .{ .what = .samples, .asked = samples, .most = solver.steady.spectral.samples_max };
    }
    return null;
}

/// The result of one sweep: per frequency the output's density and each
/// source's share, named `onoise_spectrum` and by source. Copies `points`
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
