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
//! A row that names an output in place of a source asks the other way round:
//! what reaches that output at `f` from a unit in every equation at `f + k f0`,
//! an ampere into a node or a volt in a branch. That is one transposed solve a
//! frequency, `J^T y = c` with `c` the output's mean over the samples as in
//! `pnoise`, and the transfers are `sum_n y_n exp(jk w0 t_n)`.
//! Cites: circuit-sim-by-hand `analyses/09-periodic-small-signal-pac-pnoise.md`
//! sections 1 and 2 (PAC; the gains to `f + k f0`; PXF by one adjoint solve) and `scripts/s05b.py`
//! (`pac`); build brief 4.5; docs/DECISIONS.md P7, P28.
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
const assembly = @import("assembly");
const technique = @import("technique");
const registry = @import("registry");
const small_signal = @import("small_signal");
const periodic = @import("periodic");
const spectral = @import("steady").spectral;
const Split = @import("sparse_lu").Split;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "pac";

/// A09's box for PAC and PXF: R1, R2, R5 (the transposed solve) and R6 (complex solves); R8 is met by
/// rebuilding `G` and `C` at the orbit's samples.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .adjoint_solves, .complex_solves });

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
    /// The source that carries the small signal; `.none` where an output is named.
    source: SourceId = .none,
    /// Its phasor's magnitude, in volts, at phase zero.
    magnitude: f64 = 1,
    sweep: small_signal.Sweep,
    /// Sidebands published on each side of the input: `k = -sidebands .. sidebands`.
    sidebands: u16 = 2,
    /// The unknown that the transfers from every equation are to; `.none` for the response of all to `source`.
    output: core.UnknownId = .none,
    /// The node its volts are measured against; `.none` for ground.
    against: core.UnknownId = .none,
};

/// What the lanes of a batch read, and the table each writes its own row of.
const Job = struct { gpa: Allocator, lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome };

/// How an answer is published: every sideband of every unknown, or from every equation.
const Sidebands = struct {
    roots: spectral.Roots,
    most: u16,
    pump: f64,
    is_transfer: bool,

    fn put(sidebands: Sidebands, pool: *exec.Pool, hertz: f64, answer: []const f64, scratch: []f64, into: []f64) void {
        const samples = sidebands.roots.samples;
        const plane = answer.len / 2;
        const from, const bins = .{ @as(Split([]const f64), .{ .re = answer[0..plane], .im = answer[plane..] }), @as(Split([]f64), .{ .re = scratch[0..plane], .im = scratch[plane..] }) };
        if (sidebands.is_transfer) spectral.inverse(pool, sidebands.roots, from, bins) else spectral.forward(pool, sidebands.roots, from, bins);
        const n = plane / samples;
        const most: i32 = sidebands.most;
        var k = -most;
        while (k <= most) : (k += 1) {
            const at: usize = @intCast(@mod(k, @as(i32, @intCast(samples))));
            const row = into[@as(usize, @intCast(k + most)) * 2 * (n + 1) ..][0 .. 2 * (n + 1)];
            row[0..2].* = .{ hertz + @as(f64, @floatFromInt(k)) * sidebands.pump, 0 };
            for (0..n) |unknown| row[2 + 2 * unknown ..][0..2].* = .{ scratch[unknown * samples + at], scratch[plane + unknown * samples + at] };
        }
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
/// parts, or those of the transfer from its equation), up to the first frequency whose solve did not end, and whether
/// there was none. Allocates its planes
/// from `gpa` and frees them before it returns; the waveform is grown with
/// `gpa`. Errors: `OutOfMemory`. Asserts a valid source or output and sidebands the
/// orbit's samples resolve.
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
    try periodic.eachLane(gpa, context, lanes.count(), points, &job, sidebandsOf);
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

// ---- private ----

/// One lane's sweep about its orbit.
fn sidebandsOf(job: *const Job, context: Context(technique), lane: usize) Allocator.Error!void {
    const gpa = job.gpa;
    const site = context.site;
    const system = context.system;
    const n: usize = system.unknown_count;
    const row = job.table[job.lanes.parameterRow(lane)];
    const session_row = job.lanes.rows[lane].index();
    assert((row.source == .none) != (row.output == .none));
    assert(row.output == .none or row.against != row.output);
    var conversion: periodic.Conversion(technique) = try .init(gpa, context, job.outcome.waveforms[job.lanes.prerequisite(lane, 0).index()].points.items);
    defer conversion.deinit(gpa);
    const samples = conversion.sample_count;
    assert(2 * @as(u32, row.sidebands) + 1 <= samples);

    const gathered = probe.begin(site.io, site.ledger);
    const rhs = try gpa.alloc(f64, 2 * n * samples);
    defer gpa.free(rhs);
    @memset(rhs, 0);
    // The output's mean over the samples, as a noise hears it.
    const share = 1 / @as(f64, @floatFromInt(samples));
    if (row.output == .none) @memset(rhs[system.source_rows[row.source.index()] * samples ..][0..samples], row.magnitude) else @memset(rhs[row.output.index() * samples ..][0..samples], share);
    if (row.against != .none) @memset(rhs[row.against.index() * samples ..][0..samples], -share);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, samples);

    const sidebands: Sidebands = .{ .roots = conversion.roots, .most = row.sidebands, .pump = conversion.omega_pump / (2 * std.math.pi), .is_transfer = row.output != .none };
    job.outcome.converged[session_row] = try periodic.sweep(technique, gpa, context, &conversion, row.sweep, if (row.output == .none) .forward else .transposed, rhs, &job.outcome.waveforms[session_row].points, 2 * (n + 1) * (2 * @as(usize, row.sidebands) + 1), sidebands, Sidebands.put);
    job.outcome.iterations[session_row] = 0;
}
