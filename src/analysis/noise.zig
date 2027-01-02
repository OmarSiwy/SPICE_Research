//! Noise analysis: a circuit, one parameter row per lane (an operating
//! point, an output unknown, an input source and a frequency sweep) and the
//! accuracy options in; per lane and frequency the output noise density,
//! the input-referred density, their integrals over the sweep so far and,
//! where the row asks, each source's contribution out, written as rows into
//! the session's waveforms. Per frequency one complex factor of `Y = G + jwC` (a lane's
//! frequencies are the lanes of one factor, as AC's) and one
//! transposed solve `Y^T y = e_out`: a source between rows `a` and `b` then
//! reaches the output through `y_a - y_b`, sources are uncorrelated, and
//! `S_out = sum |y_a - y_b|^2 S_k` (the adjoint method: one solve, not one
//! per source). The same `y` gives the gain from the input source, `y` on
//! its branch row, so the input-referred density costs no solve. Densities
//! are the devices' at the operating point (`small_signal.noise_sources`:
//! white and flicker). The batch's spine, each stage one region:
//! its lanes gathered (`schedule`); `G` and `C` at the operating points
//! (`evaluate`, `stamp_linear`, `assemble`); the source densities
//! (`evaluate`); then per lane, stretch by stretch of its frequencies, a
//! worker each (`small_signal.stretches`), their factors, the transposed
//! solve (`solve`) and the sum over the sources (`output`), and at the end
//! the integrals over the sweep (`output`).
//! Cites: circuit-sim-by-hand `analyses/05-noise-and-sensitivity-adjoint.md`
//! sections 1 and 2 (R1, R2, R5, R6, R7; the adjoint per frequency; sources
//! uncorrelated; input-referred `sqrt(S_out) / |H|`); ngspice 44 manual
//! 15.3.4 (`.noise v(out) src`, `onoise_spectrum`, `inoise_spectrum`);
//! build brief 4.5; docs/DECISIONS.md NO2, NO6, SS16.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const family`
//! - `pub const sums_wires`: that its matrix may have the sums of wires.
//! - `pub const iterations_estimate`: no Newton iteration.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const carried_noise: device.Carried`: the kinds of source it reads.
//! - `pub const Context`: what one lane batch runs on (`small_signal`).
//! - `pub const Params = struct`: one noise sweep.
//! - `pub const leading_columns`: the columns before the contributions.
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const probe = @import("probe");
const exec = @import("exec");
const matrix = @import("matrix");
const assembly = @import("assembly");
const technique = @import("technique");
const registry = @import("registry");
const small_signal = @import("small_signal");
const laneIndex = core.lanes.laneIndex;
const sparse_lu = @import("sparse_lu");
const noise_sources = small_signal.noise_sources;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "noise";

/// A05's box for noise: R1, R2, R5 (the transposed solve), R6 (complex
/// solves) and R7 (the devices' noise declarations, checked per device).
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .adjoint_solves, .complex_solves, .noise_definitions });

/// White and flicker sources (NO2).
pub const carried_noise: device.Carried = .white_and_flicker;

/// The lane family the planner prices a batch of noise sweeps as.
pub const family = .frequency;

/// Its rows may stand on a matrix with the sums of weakly held wires in some of its own (`technique.Wires`).
pub const sums_wires = true;

/// No Newton iteration: one complex factor and one transposed solve per frequency.
pub const iterations_estimate = 0;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// What one lane batch runs on.
pub const Context = small_signal.Context;

/// One noise sweep.
pub const Params = struct {
    /// The row of the session's `op` table it linearises at.
    operating_point: u32 = 0,
    /// The output whose noise is asked for: a node voltage or a branch current.
    output: core.UnknownId,
    /// The node its volts are measured against; `.none` for ground.
    against: core.UnknownId = .none,
    /// The source the noise is referred to; `none` publishes no input-referred noise (NaN).
    source: SourceId = .none,
    sweep: small_signal.Sweep,
    /// Rows of the circuit's resistors that make no noise: a port's own, or a user's `noisy=0`.
    silent: []const u32 = &.{},
    /// Whether each source's own contribution is given as well: a column a source, most of a large circuit's work.
    contributions: bool = false,
};

/// The columns of a row before the contributions: the frequency, the
/// output and input densities (per root hertz) and their integrals (squared).
pub const leading_columns = 5;

/// What the frequencies of a noise sweep read; a stretch writes the rows of its own.
const Heard = struct {
    sources: *const noise_sources.Sources,
    /// The operating point.
    lane: usize,
    unknowns: usize,
    /// Whose sums stand in some rows of the matrix, or null.
    wires: ?*const technique.Wires,
    /// The output, and what it is measured against.
    ends: [2]core.UnknownId,
    /// The input source's branch.
    branch: ?u32,
    hertz: []const f64,
    /// Per frequency what the sources come to, all squared, in the place of the leading columns: the white and the flicker ones' densities;
    /// what the flicker ones add to the integral from the frequency before to here, and from here to the next; and the gain from
    /// the input. Then each source's contribution, where asked for.
    rows: []f64,
    stride: usize,

    /// The adjoint of a stretch and where it begins, for the sum over the sources.
    const Part = struct { heard: *const Heard, adjoint: [2][]const f64, first: usize, count: u32 };

    fn solve(heard: *const Heard, stretch: small_signal.stretches.Stretch) Allocator.Error!void {
        const site = stretch.site;
        const lanes = stretch.count;
        const solved = probe.begin(site.io, site.ledger);
        // The adjoint, with a zero row past the last unknown for ground.
        const adjoint = try sparse_lu.allocatePlane(stretch.gpa, .complex, (heard.unknowns + 1) * lanes);
        defer sparse_lu.freePlane(stretch.gpa, adjoint);
        @memset(adjoint.re, 0);
        @memset(adjoint.im, 0);
        for (heard.ends, [_]f64{ 1, -1 }) |end, sign| if (end != .none) @memset(adjoint.re[end.index() * lanes ..][0..lanes], sign);
        const unknowns = heard.unknowns * lanes;
        sparse_lu.solveTransposed(stretch.numeric, .{ .re = adjoint.re[0..unknowns], .im = adjoint.im[0..unknowns] }, stretch.pool, stretch.width);
        if (heard.wires) |wires| for ([_][]f64{ adjoint.re, adjoint.im }) |plane| wires.spread(plane, lanes);
        probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, lanes);

        const summed = probe.begin(site.io, site.ledger);
        matrix.groups.run(stretch.pool, stretch.width, lanes, &Part{ .heard = heard, .adjoint = .{ adjoint.re, adjoint.im }, .first = stretch.first, .count = lanes }, sum);
        probe.end(summed, site.io, site.ledger, site.worker, site.query, .output, 0);
    }

    /// The sum over the sources at the frequencies of one group of lanes, `first` in the stretch.
    fn sum(comptime F: type, part: *const Part, first: usize) void {
        const heard = part.heard;
        const sources = heard.sources;
        const gains: noise_sources.Gains = .{ .adjoint = part.adjoint, .frequency = first, .frequencies = part.count };
        var white = F.splat(0);
        var flicker: [3]F.V = @splat(F.splat(0));
        // What a flicker source's contribution at 1 Hz is worth here (`law`), known for the exponent at hand: the devices of a batch have one.
        var exponent = std.math.nan(f64);
        var worth: [3]F.V = undefined;
        // The branches are on what a source is, the same for all devices of a batch.
        for (sources.follows, sources.flickers, 0..) |follows, flickers, source| {
            if (follows) continue;
            var here = sources.powers(F, source, heard.lane, gains);
            if (flickers) {
                const own = sources.exponent[laneIndex(source, heard.lane, sources.point_count)];
                if (own != exponent) worth = heard.law(F, own, part.first + first);
                exponent = own;
                const at_one = here;
                here = at_one * worth[0];
                for (&flicker, worth) |*total, share| total.* += at_one * share;
            } else white += here;
            if (heard.stride > leading_columns) for (0..F.width) |l| {
                heard.rows[(part.first + first + l) * heard.stride + leading_columns + source] = F.lane(here, l);
            };
        }
        for (0..F.width) |l| {
            const gain = if (heard.branch) |branch| gain: {
                const re, const im = .{ part.adjoint[0][laneIndex(branch, first + l, part.count)], part.adjoint[1][laneIndex(branch, first + l, part.count)] };
                break :gain re * re + im * im;
            } else std.math.nan(f64);
            heard.rows[(part.first + first + l) * heard.stride ..][0..leading_columns].* = .{ F.lane(white, l), F.lane(flicker[0], l), F.lane(flicker[1], l), F.lane(flicker[2], l), gain };
        }
    }

    /// Per frequency from `first` on: the share of its density at 1 Hz that a source of `exponent` has there, and what it
    /// weighs in the integral from the frequency before and to the next.
    fn law(heard: *const Heard, comptime F: type, exponent: f64, first: usize) [3]F.V {
        const flicker = small_signal.flicker;
        const hertz = heard.hertz;
        var worth: [3][F.width]f64 = undefined;
        for (0..F.width, first..) |l, frequency| {
            worth[0][l] = flicker.at(hertz[frequency], exponent);
            worth[1][l] = if (frequency > 0) flicker.weights(hertz[frequency - 1], hertz[frequency], exponent)[1] else 0;
            worth[2][l] = if (frequency + 1 < hertz.len) flicker.weights(hertz[frequency], hertz[frequency + 1], exponent)[0] else 0;
        }
        return .{ F.load(&worth[0], 0), F.load(&worth[1], 0), F.load(&worth[2], 0) };
    }
};

/// A noise sweep needs its operating point first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "op", "", "", "" }, .params = .{ params.operating_point, 0, 0, 0 }, .count = 1 };
}

/// Runs one lane batch of noise sweeps on `technique`: lane `l` is session
/// row `lanes.rows[l]` at its row of `table`. Writes into that row's
/// waveform, per frequency: the frequency; the output noise in units per
/// root hertz; the input-referred noise, the output's over the gain from
/// the source (NaN without one); the integrals of both squared from the
/// sweep's first frequency (trapezoids, a flicker source's own law between
/// two points: `small_signal.flicker`); then, where the row asks for them, each
/// source's contribution to the output, in the output's unit squared per hertz, in
/// `noise_sources` order. Whether every frequency had a factor. Allocates
/// its planes from `gpa` and frees them before it returns. Errors:
/// `OutOfMemory`. Asserts a sparse factor, outputs and sources of the circuit.
pub fn run(
    gpa: Allocator,
    context: Context(technique),
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) Allocator.Error!void {
    const T = technique;
    const site = context.site;
    const count = lanes.count();
    assert(outcome.waveforms.len == outcome.converged.len);

    var linearized: small_signal.Linearized(T) = try .at(gpa, context, lanes, outcome, .moves);
    defer linearized.deinit(gpa);
    const densities = probe.begin(site.io, site.ledger);
    var sources: noise_sources.Sources = try .init(gpa, context.circuit, context.layout, count, carried_noise);
    defer sources.deinit(gpa);
    sources.evaluate(context.circuit, context.layout, linearized.x, linearized.stage.state.committed, context.pool);
    for (0..count) |lane| sources.silence(context.circuit, lane, table[lanes.parameterRow(lane)].silent);
    probe.end(densities, site.io, site.ledger, site.worker, site.query, .evaluate, @as(u64, sources.count) * count);

    for (lanes.rows, 0..) |session_row, lane| {
        const row = table[lanes.parameterRow(lane)];
        assert(row.output.index() < context.system.unknown_count);
        assert(row.against != row.output);
        if (row.source != .none) assert(row.source.index() < context.system.source_rows.len);
        outcome.converged[session_row.index()] = try sweep(T, gpa, context, linearized, sources, lane, row, &outcome.waveforms[session_row.index()]);
        outcome.iterations[session_row.index()] = 0;
    }
}

/// The result of one noise sweep: the frequency as its scale, the output
/// and input densities (`onoise_spectrum`, `inoise_spectrum`, per root
/// hertz), their running integrals (`onoise_integral`, `inoise_integral`,
/// squared units) and, asked for, one contribution per source (`onoise.<source>`).
/// Copies `points` into `arena`. Asserts
/// every point, or none for a row that did not run.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    _ = names;
    const total = if (params.contributions) noise_sources.count(circuit, carried_noise) else 0;
    const stride = leading_columns + @as(usize, total);
    assert(points.len == 0 or points.len == stride * params.sweep.count());
    const varnames = try arena.alloc([]const u8, stride);
    varnames[0..leading_columns].* = .{ "frequency", "onoise_spectrum", "inoise_spectrum", "onoise_integral", "inoise_integral" };
    if (params.contributions) try noise_sources.names(arena, circuit, carried_noise, "onoise.", varnames[leading_columns..]);
    return .{ .plotname = "Noise Spectral Density Curves", .varnames = varnames, .is_complex = false, .npoints = points.len / stride, .data = try arena.dupe(f64, points) };
}

// ---- private ----

/// One lane's noise sweep at its operating point, lane `lane` of
/// `linearized` and of `sources`: its frequencies stretch by stretch
/// (`small_signal.stretches`), each with one transposed solve (`solve`) and
/// the sum over the sources (`output`) on the worker that has its factors;
/// then the integrals, which run from frequency to frequency (`output`). The
/// rows go to `waveform`. Returns whether every frequency had a factor.
fn sweep(comptime T: type, gpa: Allocator, context: Context(T), linearized: small_signal.Linearized(T), sources: noise_sources.Sources, lane: usize, row: Params, waveform: *registry.analysis.Waveform) Allocator.Error!bool {
    const site = context.site;
    const gathered = probe.begin(site.io, site.ledger);
    const hertz = try gpa.alloc(f64, row.sweep.count());
    defer gpa.free(hertz);
    for (hertz, 0..) |*f, index| f.* = row.sweep.frequency(@intCast(index));
    const stride = leading_columns + @as(usize, if (row.contributions) sources.count else 0);
    const rows = try waveform.points.addManyAsSlice(gpa, stride * hertz.len);
    if (row.contributions) @memset(rows, 0); // of a source in several rows the first has all
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, hertz.len);

    const factored_all = try small_signal.stretches.run(gpa, context, linearized, lane, hertz, &Heard{
        .sources = &sources,
        .lane = lane,
        .unknowns = context.system.unknown_count,
        .wires = if (context.system.summed) |*summed| summed.wires else null,
        .ends = .{ row.output, row.against },
        .branch = if (row.source == .none) null else context.system.source_rows[row.source.index()],
        .hertz = hertz,
        .rows = rows,
        .stride = stride,
    }, Heard.solve);

    const published = probe.begin(site.io, site.ledger);
    var output_integral: f64 = 0;
    var input_integral: f64 = 0;
    // At the frequency before: what its flicker adds to here, the gain, and the white part's densities as published.
    var behind_before: f64 = undefined;
    var gain_before: f64 = undefined;
    var white_before: [2]f64 = undefined;
    for (hertz, 0..) |f, frequency| {
        const header = rows[frequency * stride ..][0..leading_columns];
        const white, const flicker, const ahead, const behind, const gain = header.*;
        if (frequency > 0) {
            // Without a flicker source nothing is added, and nothing over no gain either.
            if (behind_before + ahead > 0) {
                output_integral += behind_before + ahead;
                input_integral += behind_before / gain_before + ahead / gain;
            }
            const width = f - hertz[frequency - 1];
            output_integral += width * (white + white_before[0] * white_before[0]) / 2;
            input_integral += width * (white / gain + white_before[1] * white_before[1]) / 2;
        }
        behind_before, gain_before, white_before = .{ behind, gain, .{ @sqrt(white), @sqrt(white / gain) } };
        header.* = .{ f, @sqrt(white + flicker), @sqrt((white + flicker) / gain), output_integral, input_integral };
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, rows.len) * @sizeOf(f64));
    return factored_all;
}
