//! Noise analysis: a circuit, one parameter row per lane (an operating
//! point, an output unknown, an input source and a frequency sweep) and the
//! accuracy options in; per lane and frequency the output noise density,
//! the input-referred density, their integrals over the sweep so far and
//! each source's contribution out, written as rows into the session's
//! waveforms. Per frequency one complex factor of `Y = G + jwC` (a lane's
//! frequencies are the lanes of one factor, as AC's) and one
//! transposed solve `Y^T y = e_out`: a source between rows `a` and `b` then
//! reaches the output through `y_a - y_b`, sources are uncorrelated, and
//! `S_out = sum |y_a - y_b|^2 S_k` (the adjoint method: one solve, not one
//! per source). The same `y` gives the gain from the input source, `y` on
//! its branch row, so the input-referred density costs no solve. Densities
//! are the devices' at the operating point (`small_signal.noise_sources`:
//! thermal and shot, no flicker). The batch's spine, each stage one region:
//! its lanes gathered (`schedule`); `G` and `C` at the operating points
//! (`evaluate`, `stamp_linear`, `assemble`); the source densities
//! (`evaluate`); then per lane its planes (`schedule`), `G`'s own pivot
//! order (`factor`, `small_signal.Order`), `G + jwC` (`assemble`), the
//! complex factor of its frequencies (`factor`), the transposed solve
//! (`solve`), the contributions and its rows (`output`).
//! Cites: circuit-sim-by-hand `analyses/05-noise-and-sensitivity-adjoint.md`
//! sections 1 and 2 (R1, R2, R5, R6, R7; the adjoint per frequency; sources
//! uncorrelated; input-referred `sqrt(S_out) / |H|`); ngspice 44 manual
//! 15.3.4 (`.noise v(out) src`, `onoise_spectrum`, `inoise_spectrum`);
//! build brief 4.5.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const default_technique`, `pub const forms_lane_batches`, `pub const family`
//! - `pub const iterations_estimate`: no Newton iteration.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const carried_noise: device.Carried`: the kinds of source it reads.
//! - `pub const Params = struct`: one noise sweep.
//! - `pub const leading_columns`: the columns before the contributions.
//! - `pub fn schema(circuit: *const Circuit) core.QuerySchema`
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn evaluations(params: Params, circuit: *const Circuit) u64`
//! - `pub fn Context(comptime T: type) type`: what one lane batch runs on.
//! - `pub fn run(comptime technique: techniques.Tag, gpa: Allocator, context: Context(...), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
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
const techniques = @import("techniques");
const registry = @import("registry");
const small_signal = @import("small_signal");
const laneIndex = core.lanes.laneIndex;
const sparse_lu = solver.linear.sparse_lu;
const direct = solver.linear.direct;
const noise_sources = small_signal.noise_sources;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "noise";

/// A05's box for noise: R1, R2, R5 (the transposed solve), R6 (complex
/// solves) and R7 (the devices' noise declarations, checked per device).
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .adjoint_solves, .complex_solves, .noise_definitions });

/// White and flicker sources (NO2).
pub const carried_noise: device.Carried = .white_and_flicker;

/// The formulation a noise sweep is written in unless the plan says otherwise.
pub const default_technique = .charge_flux_mna;

/// Noise sweeps of one circuit are independent; their frequencies are lanes.
pub const forms_lane_batches = true;

/// The lane family the planner prices a batch of noise sweeps as.
pub const family = .frequency;

/// No Newton iteration: one complex factor and one transposed solve per frequency.
pub const iterations_estimate = 0;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// One noise sweep.
pub const Params = struct {
    /// The row of the session's `op` table it linearises at.
    operating_point: u32 = 0,
    /// The output whose noise is asked for: a node voltage or a branch current.
    output: core.UnknownId,
    /// The source the noise is referred to; `none` publishes no input-referred noise (NaN).
    source: SourceId = .none,
    sweep: small_signal.Sweep,
};

/// The columns of a row before the contributions: the frequency, the
/// output and input densities (per root hertz) and their integrals (squared).
pub const leading_columns = 5;

/// What a noise sweep publishes: the leading columns, then one contribution per source.
pub fn schema(circuit: *const Circuit) core.QuerySchema {
    return .{ .kind = .noise, .columns = leading_columns + noise_sources.count(circuit, carried_noise), .portless = false, .plotname = "Noise Spectral Density Curves", .scale = "frequency" };
}

/// A noise sweep needs its operating point first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "op", "", "", "" }, .params = .{ params.operating_point, 0, 0, 0 }, .count = 1 };
}

/// Two evaluations of every instance: the linearisation and the densities.
pub fn evaluations(params: Params, circuit: *const Circuit) u64 {
    _ = params;
    var instances: u64 = 0;
    for (circuit.batches) |batch| instances += batch.instance_count;
    return 2 * instances;
}

/// What one lane batch runs on, as an operating point's.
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
    };
}

/// Runs one lane batch of noise sweeps on `technique`: lane `l` is session
/// row `lanes.rows[l]` at its row of `table`. Writes into that row's
/// waveform, per frequency: the frequency; the output noise in units per
/// root hertz; the input-referred noise, the output's over the gain from
/// the source (NaN without one); the integrals of both squared from the
/// sweep's first frequency (trapezoids, a flicker source's own law between
/// two points: `small_signal.flicker`); then each source's contribution
/// to the output, in the output's unit squared per hertz, in
/// `noise_sources` order. Whether every frequency had a factor. Allocates
/// its planes from `gpa` and frees them before it returns. Errors:
/// `OutOfMemory`. Asserts a sparse factor, outputs and sources of the circuit.
pub fn run(
    comptime technique: techniques.Tag,
    gpa: Allocator,
    context: Context(techniques.Module(technique)),
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) Allocator.Error!void {
    const T = techniques.Module(technique);
    const site = context.site;
    const count = lanes.count();
    const system = context.system;
    const n: usize = system.unknown_count;
    assert(outcome.waveforms.len == outcome.converged.len);

    const gathered = probe.begin(site.io);
    var linearized: small_signal.Linearized(T) = try .init(gpa, context.circuit, context.layout, system, count);
    defer linearized.deinit(gpa);
    var sources: noise_sources.Sources = try .init(gpa, context.circuit, context.layout, count, carried_noise);
    defer sources.deinit(gpa);
    for (0..count) |lane| {
        const row = table[lanes.parameterRow(lane)];
        assert(row.output.index() < n);
        if (row.source != .none) assert(row.source.index() < system.source_rows.len);
        linearized.set(lane, outcome.values[lanes.prerequisite(lane, 0).index() * n ..][0..n]);
    }
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, count);

    linearized.evaluate(context.circuit, context.layout, system, context.pool, context.width, site);
    const densities = probe.begin(site.io);
    sources.evaluate(context.circuit, context.layout, linearized.x, context.pool);
    probe.end(densities, site.io, site.ledger, site.worker, site.query, .evaluate, @as(u64, sources.count) * count);

    for (lanes.rows, 0..) |session_row, lane| {
        const waveform = &outcome.waveforms[session_row.index()];
        outcome.converged[session_row.index()] = try sweep(T, gpa, context, linearized, sources, lane, table[lanes.parameterRow(lane)], waveform);
        outcome.iterations[session_row.index()] = 0;
    }
}

/// The result of one noise sweep: the frequency as its scale, the output
/// and input densities (`onoise_spectrum`, `inoise_spectrum`, per root
/// hertz), their running integrals (`onoise_integral`, `inoise_integral`,
/// squared units) and one contribution per source (`onoise.<source>`).
/// Copies `points` into `arena`. Asserts
/// every point, or none for a row that did not run.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    _ = names;
    const total = noise_sources.count(circuit, carried_noise);
    const stride = leading_columns + @as(usize, total);
    assert(points.len == 0 or points.len == stride * params.sweep.count());
    const varnames = try arena.alloc([]const u8, stride);
    varnames[0..leading_columns].* = .{ "frequency", "onoise_spectrum", "inoise_spectrum", "onoise_integral", "inoise_integral" };
    for (varnames[leading_columns..], 0..) |*varname, source| {
        varname.* = try std.fmt.allocPrint(arena, "onoise.{s}", .{try noise_sources.name(arena, circuit, @intCast(source), carried_noise)});
    }
    return .{ .plotname = "Noise Spectral Density Curves", .varnames = varnames, .is_complex = false, .npoints = points.len / stride, .data = try arena.dupe(f64, points) };
}

// ---- private ----

/// One lane's noise sweep at its operating point, lane `lane` of
/// `linearized` and of `sources`: `G`'s own pivot order (`factor`), `G +
/// jwC` and `e_out` per frequency (`schedule` for the planes, `assemble`),
/// one complex factor of every frequency as lanes (`factor`), one
/// transposed solve (`solve`), the contributions and the rows appended to
/// `waveform` (`output`). Returns whether every frequency had a factor.
fn sweep(comptime T: type, gpa: Allocator, context: Context(T), linearized: small_signal.Linearized(T), sources: noise_sources.Sources, lane: usize, row: Params, waveform: *registry.analysis.Waveform) Allocator.Error!bool {
    const site = context.site;
    const system = context.system;
    const n: usize = system.unknown_count;
    const count = linearized.lane_count;
    const frequencies = row.sweep.count();
    const slots: usize = system.conductance.pattern.slotCount();

    const gathered = probe.begin(site.io);
    const point_of_lane = try gpa.alloc(u32, frequencies);
    defer gpa.free(point_of_lane);
    const omega = try gpa.alloc(f64, 2 * @as(usize, frequencies));
    defer gpa.free(omega);
    const hertz = omega[frequencies..];
    const values = try sparse_lu.allocatePlane(gpa, .complex, slots * frequencies);
    defer sparse_lu.freePlane(gpa, values);
    // The adjoint, with a zero row past the last unknown for ground.
    const adjoint = try sparse_lu.allocatePlane(gpa, .complex, (n + 1) * frequencies);
    defer sparse_lu.freePlane(gpa, adjoint);
    var numeric: sparse_lu.ComplexNumeric = try .init(gpa, frequencies);
    defer numeric.deinit(gpa);
    @memset(point_of_lane, @intCast(lane));
    for (hertz, 0..) |*f, index| f.* = row.sweep.frequency(@intCast(index));
    for (omega[0..frequencies], hertz) |*w, f| w.* = 2 * std.math.pi * f;
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, frequencies);

    const ordered = probe.begin(site.io);
    var order: small_signal.Order = try .init(gpa, context.linear.member.sparse_lu.symbolic, linearized.conductance(), lane, count, context.accuracy, context.pool);
    defer order.deinit(gpa);
    probe.end(ordered, site.io, site.ledger, site.worker, site.query, .factor, slots);

    const assembled = probe.begin(site.io);
    small_signal.admittance.fill(.{
        .point_count = count,
        .conductance_slots = @intCast(slots),
        .conductance = linearized.conductance(),
        .capacitance = linearized.capacitance(),
        .capacitance_slots = system.capacitance_slots,
    }, point_of_lane, omega[0..frequencies], values);
    @memset(adjoint.re, 0);
    @memset(adjoint.im, 0);
    for (0..frequencies) |frequency| adjoint.re[laneIndex(row.output.index(), frequency, frequencies)] = 1;
    probe.end(assembled, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, slots + n) * frequencies);

    const factored = probe.begin(site.io);
    const pairs = try sparse_lu.factor(order.symbolic(), &numeric, .{ .re = values.re, .im = values.im }, .of(context.accuracy), gpa, context.pool, context.width);
    probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);

    const solved = probe.begin(site.io);
    const unknowns = n * frequencies;
    sparse_lu.solveTransposed(&numeric, .{ .re = adjoint.re[0..unknowns], .im = adjoint.im[0..unknowns] }, context.pool, context.width);
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, frequencies);

    const published = probe.begin(site.io);
    try waveform.points.ensureUnusedCapacity(gpa, (leading_columns + sources.count) * frequencies);
    // Per flicker source: its share of the output at the frequency before, had it the density of 1 Hz there.
    const shares = try gpa.alloc(f64, sources.count);
    defer gpa.free(shares);
    var factored_all = true;
    var output_integral: f64 = 0;
    var input_integral: f64 = 0;
    // The white part's density at the frequency before, as published, and the gain there.
    var white_before: [2]f64 = undefined;
    var gain_before: f64 = undefined;
    for (0..frequencies) |frequency| {
        const header = waveform.points.items.len;
        waveform.points.appendNTimesAssumeCapacity(0, leading_columns);
        const gain_squared = if (row.source == .none) std.math.nan(f64) else gain: {
            const branch = system.source_rows[row.source.index()];
            const re = adjoint.re[laneIndex(branch, frequency, frequencies)];
            const im = adjoint.im[laneIndex(branch, frequency, frequencies)];
            break :gain re * re + im * im;
        };
        var white: f64 = 0;
        var flicker: f64 = 0;
        for (sources.row, sources.return_row, 0..) |into, from, source| {
            const re = adjoint.re[laneIndex(into, frequency, frequencies)] - adjoint.re[laneIndex(from, frequency, frequencies)];
            const im = adjoint.im[laneIndex(into, frequency, frequencies)] - adjoint.im[laneIndex(from, frequency, frequencies)];
            const contribution = (re * re + im * im) * sources.density[laneIndex(source, lane, count)];
            if (!sources.flickers[source]) {
                waveform.points.appendAssumeCapacity(contribution);
                white += contribution;
                continue;
            }
            const exponent = sources.exponent[laneIndex(source, lane, count)];
            const here = contribution * small_signal.flicker.at(hertz[frequency], exponent);
            waveform.points.appendAssumeCapacity(here);
            flicker += here;
            if (frequency > 0) {
                output_integral += small_signal.flicker.integral(hertz[frequency - 1], hertz[frequency], shares[source], contribution, exponent);
                input_integral += small_signal.flicker.integral(hertz[frequency - 1], hertz[frequency], shares[source] / gain_before, contribution / gain_squared, exponent);
            }
            shares[source] = contribution;
        }
        const total = white + flicker;
        const white_now = [2]f64{ @sqrt(white), @sqrt(white / gain_squared) };
        if (frequency > 0) {
            const width = hertz[frequency] - hertz[frequency - 1];
            output_integral += width * (white + white_before[0] * white_before[0]) / 2;
            input_integral += width * (white / gain_squared + white_before[1] * white_before[1]) / 2;
        }
        white_before = white_now;
        gain_before = gain_squared;
        waveform.points.items[header..][0..leading_columns].* = .{ hertz[frequency], @sqrt(total), @sqrt(total / gain_squared), output_integral, input_integral };
        factored_all = factored_all and !numeric.singular[frequency];
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, frequencies) * (leading_columns + sources.count) * @sizeOf(f64));
    return factored_all;
}
