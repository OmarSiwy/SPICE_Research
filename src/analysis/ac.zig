//! AC small-signal analysis: a circuit, one parameter row per lane (an
//! operating point, the sources that drive it and a frequency sweep) and the
//! accuracy options in; per lane the phasor of every unknown at every
//! frequency of its sweep out, written as complex rows into the session's
//! waveforms. The circuit is linearised once at each lane's operating
//! point (`G` and `C`, which the technique already provides); every
//! frequency of every lane of the batch is then one lane of a complex
//! factor of `G + jwC` on the pattern and order the operating point's
//! symbolic step built, the lanes of one entry adjacent, and one solve with
//! every source's phasor on its branch row. No Newton iteration: the system
//! is linear. A frequency's bytes depend on its own operating point and
//! frequency alone, so they equal its run as a one-point sweep. The
//! batch's spine, each stage one region: its lanes gathered (`schedule`);
//! `G` and `C` at the operating points (`evaluate`, `stamp_linear`,
//! `assemble`); then per lane its rows (`schedule`), `G`'s own pivot order
//! (`factor`), and stretch by stretch of its frequencies, a worker each
//! (`small_signal.stretches`), `G + jwC` (`assemble`), its complex factor
//! on that order (`factor`), the solve (`solve`) and the rows (`output`).
//! Cites: circuit-sim-by-hand `analyses/04-ac-polezero-sparameters.md`
//! section 1 (R1, R2, R6; `(G + jwC) X = B`, `B` the sources' phasors);
//! ngspice 44 manual 11.3.1 (`.ac`, its three scales); build brief 4.2,
//! 4.5 and 4.6; docs/DECISIONS.md SS1 to SS4, SS14, SS16.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const family`
//! - `pub const sums_wires`: that its matrix may have the sums of wires.
//! - `pub const iterations_estimate`: no Newton iteration.
//! - `pub const Context`: what one lane batch runs on (`small_signal`).
//! - `pub const Params = struct`: one AC sweep.
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const assembly = @import("assembly");
const technique = @import("technique");
const registry = @import("registry");
const small_signal = @import("small_signal");
const laneIndex = core.lanes.laneIndex;
const sparse_lu = @import("sparse_lu");
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "ac";

/// R1 and R2 (`G` and `C` as the devices' own Jacobians) and R6 (complex
/// solves), as A04's requirement box states them.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .complex_solves });

/// The lane family the planner prices a batch of AC sweeps as.
pub const family = .frequency;

/// Its rows may stand on a matrix with the sums of weakly held wires in some of its own (`technique.Wires`).
pub const sums_wires = true;

/// An AC solve iterates nothing: one complex factor per frequency.
pub const iterations_estimate = 0;

/// What one lane batch runs on.
pub const Context = small_signal.Context;

/// One AC sweep.
pub const Params = struct {
    /// The row of the session's `op` table this sweep linearises at.
    operating_point: u32 = 0,
    /// What carries the small signal, all at once; of one without any every answer is zero. The caller owns them for the run.
    drives: []const small_signal.Drive,
    sweep: small_signal.Sweep,
};

/// A sweep's rows and what drives it; a stretch writes the rows of its own frequencies.
const Driven = struct {
    hertz: []const f64,
    /// Per frequency itself, zero, and each unknown's real and imaginary parts.
    rows: []f64,
    stride: usize,
    source_rows: []const u32,
    drives: []const small_signal.Drive,

    fn solve(driven: *const Driven, stretch: small_signal.stretches.Stretch) Allocator.Error!void {
        const site = stretch.site;
        const lanes = stretch.count;
        const n = driven.stride / 2 - 1;
        const solved = probe.begin(site.io, site.ledger);
        const phasors = try sparse_lu.allocatePlane(stretch.gpa, .complex, n * lanes);
        defer sparse_lu.freePlane(stretch.gpa, phasors);
        @memset(phasors.re, 0);
        @memset(phasors.im, 0);
        for (driven.drives) |drive| {
            const row = @as(usize, driven.source_rows[drive.source.index()]) * lanes;
            for (phasors.re[row..][0..lanes], phasors.im[row..][0..lanes]) |*re, *im| re.*, im.* = .{ re.* + drive.re, im.* + drive.im };
        }
        sparse_lu.solve(stretch.numeric, phasors, stretch.pool, stretch.width);
        probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, lanes);

        const published = probe.begin(site.io, site.ledger);
        for (0..lanes) |lane| {
            const out = driven.rows[(stretch.first + lane) * driven.stride ..][0..driven.stride];
            out[0..2].* = .{ driven.hertz[stretch.first + lane], 0 };
            for (0..n) |unknown| {
                out[2 * unknown + 2] = phasors.re[laneIndex(unknown, lane, lanes)];
                out[2 * unknown + 3] = phasors.im[laneIndex(unknown, lane, lanes)];
            }
        }
        probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, lanes) * driven.stride * @sizeOf(f64));
    }
};

/// A sweep needs its operating point first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "op", "", "", "" }, .params = .{ params.operating_point, 0, 0, 0 }, .count = 1 };
}

/// Runs one lane batch of AC sweeps on `technique`: lane `l` is session row
/// `lanes.rows[l]` at its row of `table`, its frequencies the lanes of one
/// complex factor. Writes into that row of `outcome` its waveform (per
/// frequency: the frequency, zero, then each unknown's real and imaginary
/// parts) and whether every frequency had a factor.
/// Allocates its working planes from `gpa` and frees them before it
/// returns; the waveform is grown with `gpa`, as the spine expects.
/// Errors: `OutOfMemory`. Asserts a sparse factor (the spine refuses
/// another), valid sweeps and sources of the circuit.
pub fn run(
    gpa: Allocator,
    context: Context(technique),
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) Allocator.Error!void {
    const T = technique;
    assert(outcome.waveforms.len == outcome.converged.len);

    var linearized: small_signal.Linearized(T) = try .at(gpa, context, lanes, outcome, .moves);
    defer linearized.deinit(gpa);
    for (lanes.rows, 0..) |session_row, lane| {
        const row = table[lanes.parameterRow(lane)];
        if (std.debug.runtime_safety) for (row.drives) |drive| assert(drive.source.index() < context.system.source_rows.len);
        outcome.converged[session_row.index()] = try sweep(T, gpa, context, linearized, lane, row, &outcome.waveforms[session_row.index()]);
        outcome.iterations[session_row.index()] = 0;
    }
}

/// The result of one sweep: the frequency and every unknown, complex, one
/// point per frequency; the scale named `frequency`, the unknowns as
/// `names` names them after its scale. Copies `points` into `arena`.
/// Asserts whole points.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    const stride = 2 * (@as(usize, circuit.unknown_count) + 1);
    assert(names.len == circuit.unknown_count + 1);
    assert(points.len % stride == 0);
    _ = params;
    const varnames = try arena.dupe([]const u8, names);
    varnames[0] = "frequency";
    return .{ .plotname = "AC Analysis", .varnames = varnames, .is_complex = true, .npoints = points.len / stride, .data = try arena.dupe(f64, points) };
}

// ---- private ----

/// One lane's sweep at its operating point, lane `lane` of `linearized`:
/// its frequencies stretch by stretch (`small_signal.stretches`), each
/// solved and written into its own rows of `waveform` by the worker that has
/// its factors (`solve`). Returns whether every frequency had a factor.
fn sweep(comptime T: type, gpa: Allocator, context: Context(T), linearized: small_signal.Linearized(T), lane: usize, row: Params, waveform: *registry.analysis.Waveform) Allocator.Error!bool {
    const site = context.site;
    const stride = 2 * (@as(usize, context.system.unknown_count) + 1);

    const gathered = probe.begin(site.io, site.ledger);
    const hertz = try gpa.alloc(f64, row.sweep.count());
    defer gpa.free(hertz);
    for (hertz, 0..) |*f, index| f.* = row.sweep.frequency(@intCast(index));
    const rows = try waveform.points.addManyAsSlice(gpa, stride * hertz.len);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, hertz.len);

    return small_signal.stretches.run(gpa, context, linearized, lane, hertz, &Driven{
        .hertz = hertz,
        .rows = rows,
        .stride = stride,
        .source_rows = context.system.source_rows,
        .drives = row.drives,
    }, Driven.solve);
}
