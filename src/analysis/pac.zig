//! Periodic AC: a circuit, one parameter row per lane (a periodic steady
//! state, the source that carries a small signal, its magnitude, a
//! frequency sweep and how many sidebands to publish) and the accuracy
//! options in; per lane, frequency and sideband `k` the complex response of
//! every unknown at `f + k f0` out. The circuit is linearised along the
//! orbit the `pss` row published (its samples, `G(t)` and `C(t)` rebuilt
//! there: R8 by recomputation), and each frequency is one forward solve of
//! the conversion matrix, all of a sweep together (`periodic.sweep`): the response's periodic
//! envelope on the samples, whose harmonics are the sidebands. The batch's
//! spine, each stage one region: the orbit linearised (`evaluate`,
//! `stamp_linear`, `assemble`), then per frequency the preconditioner's
//! factor and the GMRES solve (`factor`, `solve`), the sidebands published
//! (`output`). Each lane runs on its own, so its bytes are its run alone.
//! Cites: circuit-sim-by-hand `analyses/09-periodic-small-signal-pac-pnoise.md`
//! sections 1 and 2 (PAC; the gains to `f + k f0`) and `scripts/s05b.py`
//! (`pac`); build brief 4.5; docs/DECISIONS.md P7.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const family`
//! - `pub const iterations_estimate`: no Newton iteration.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Context`: what one lane batch runs on (`small_signal`).
//! - `pub const Params = struct`: one PAC sweep.
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn excess(context: anytype, lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) ?registry.analysis.Excess`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const solver = @import("solver");
const assembly = @import("assembly");
const technique = @import("technique");
const registry = @import("registry");
const small_signal = @import("small_signal");
const periodic = @import("periodic");
const spectral = solver.steady.spectral;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "pac";

/// A09's box for PAC: R1, R2 and R6 (complex solves); R8 is met by
/// rebuilding `G` and `C` at the orbit's samples.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .complex_solves });

/// The lane family the planner prices a batch of PAC sweeps as.
pub const family = .frequency;

/// PAC iterates no Newton: one linear solve per frequency.
pub const iterations_estimate = 0;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// What one lane batch runs on.
pub const Context = small_signal.Context;

/// One PAC sweep.
pub const Params = struct {
    /// The row of the session's `pss` table this sweep linearises along.
    periodic: u32 = 0,
    /// The source that carries the small signal.
    source: SourceId,
    /// Its phasor's magnitude, in volts, at phase zero.
    magnitude: f64 = 1,
    sweep: small_signal.Sweep,
    /// Sidebands published on each side of the input: `k = -sidebands .. sidebands`.
    sidebands: u16 = 2,
};

/// Where a sweep's answers go: every sideband of every unknown at its frequency's place among the points.
const Sidebands = struct {
    roots: spectral.Roots,
    site: assembly.Site,
    n: usize,
    most: u16,
    pump: f64,
    hertz: []const f64,
    points: []f64,
    points_of: usize,

    fn put(sidebands: Sidebands, index: u32, answer: []const f64, scratch: []f64) void {
        const site = sidebands.site;
        const scope = probe.begin(site.io, site.ledger);
        const samples = sidebands.roots.samples;
        const plane = answer.len / 2;
        spectral.forward(sidebands.roots, .{ .re = answer[0..plane], .im = answer[plane..] }, .{ .re = scratch[0..plane], .im = scratch[plane..] });
        var into = sidebands.points[index * sidebands.points_of ..][0..sidebands.points_of];
        const most: i32 = sidebands.most;
        var k = -most;
        while (k <= most) : (k += 1) {
            const at: usize = @intCast(@mod(k, @as(i32, @intCast(samples))));
            into[0..2].* = .{ sidebands.hertz[index] + @as(f64, @floatFromInt(k)) * sidebands.pump, 0 };
            for (0..sidebands.n) |unknown| into[2 + 2 * unknown ..][0..2].* = .{ scratch[unknown * samples + at], scratch[plane + unknown * samples + at] };
            into = into[2 * (sidebands.n + 1) ..];
        }
        probe.end(scope, site.io, site.ledger, site.worker, site.query, .output, sidebands.points_of * @sizeOf(f64));
    }
};

/// A sweep needs its periodic steady state first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "pss", "", "", "" }, .params = .{ params.periodic, 0, 0, 0 }, .count = 1 };
}

/// Runs one lane batch of PAC sweeps on `technique`: lane `l` is session
/// row `lanes.rows[l]` at its row of `table`. Writes into that row of
/// `outcome` its waveform (per frequency and sideband `k = -K .. K`: the
/// frequency `f + k f0`, zero, then each unknown's real and imaginary
/// parts), up to the first frequency whose solve did not end, and whether
/// there was none. Allocates its planes
/// from `gpa` and frees them before it returns; the waveform is grown with
/// `gpa`. Errors: `OutOfMemory`. Asserts valid sources and sidebands the
/// orbit's samples resolve.
pub fn run(
    gpa: Allocator,
    context: Context(technique),
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) Allocator.Error!void {
    const T = technique;
    const site = context.site;
    const system = context.system;
    const n: usize = system.unknown_count;
    assert(outcome.waveforms.len == outcome.converged.len);
    for (lanes.rows, 0..) |session_row, lane| {
        const row = table[lanes.parameterRow(lane)];
        assert(row.source.index() < system.source_rows.len);
        const points = outcome.waveforms[lanes.prerequisite(lane, 0).index()].points.items;
        var conversion: periodic.Conversion(T) = try .init(gpa, context, points);
        defer conversion.deinit(gpa);
        const samples = conversion.sample_count;
        assert(2 * @as(u32, row.sidebands) + 1 <= samples);
        const plane = n * samples;

        const gathered = probe.begin(site.io, site.ledger);
        const count = row.sweep.count();
        const rhs = try gpa.alloc(f64, 2 * plane + 2 * @as(usize, count));
        defer gpa.free(rhs);
        const hertz, const omegas = .{ rhs[2 * plane ..][0..count], rhs[2 * plane + count ..] };
        for (hertz, omegas, 0..) |*f, *w, index| {
            f.* = row.sweep.frequency(@intCast(index));
            w.* = 2 * std.math.pi * f.*;
        }
        @memset(rhs[0 .. 2 * plane], 0);
        @memset(rhs[system.source_rows[row.source.index()] * samples ..][0..samples], row.magnitude);
        // Every frequency's points at once: the answers come in the sweep's own order of solves.
        const points_of = 2 * (n + 1) * (2 * @as(usize, row.sidebands) + 1);
        const published = &outcome.waveforms[session_row.index()].points;
        const before = published.items.len;
        try published.ensureUnusedCapacity(gpa, points_of * count);
        published.items.len += points_of * count;
        probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, samples);

        const sidebands: Sidebands = .{ .roots = conversion.roots, .site = site, .n = n, .most = row.sidebands, .pump = conversion.omega_pump / (2 * std.math.pi), .hertz = hertz, .points = published.items[before..], .points_of = points_of };
        const ended = try periodic.sweep(T, gpa, context, &conversion, omegas, .forward, rhs[0 .. 2 * plane], sidebands, Sidebands.put);
        published.shrinkRetainingCapacity(before + points_of * ended);
        const converged = ended == count;
        outcome.converged[session_row.index()] = converged;
        outcome.iterations[session_row.index()] = 0;
    }
}

/// An orbit of more samples than a small signal has room for, or more sidebands than its samples resolve.
pub fn excess(context: anytype, lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) ?registry.analysis.Excess {
    for (0..lanes.count()) |lane| {
        const samples = periodic.samplesOf(outcome.waveforms[lanes.prerequisite(lane, 0).index()].points.items, context.system.unknown_count);
        if (samples > spectral.samples_max) return .{ .what = .samples, .asked = samples, .most = spectral.samples_max };
        const sidebands = table[lanes.parameterRow(lane)].sidebands;
        const most = (samples - 1) / 2;
        if (sidebands > most) return .{ .what = .sidebands, .asked = sidebands, .most = most };
    }
    return null;
}

/// The result of one sweep: per frequency and sideband, the sideband's
/// frequency and every unknown, complex. Copies `points` into `arena`.
/// Asserts whole points.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    const stride = 2 * (@as(usize, circuit.unknown_count) + 1);
    assert(names.len == circuit.unknown_count + 1);
    assert(points.len % stride == 0);
    _ = params;
    const varnames = try arena.dupe([]const u8, names);
    varnames[0] = "frequency";
    return .{ .plotname = "PAC Analysis", .varnames = varnames, .is_complex = true, .npoints = points.len / stride, .data = try arena.dupe(f64, points) };
}
