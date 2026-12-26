//! The noise of a transient at chosen instants: a circuit, one parameter row
//! per lane (a transient of the session, an output unknown, its instants) and
//! the accuracy options in; at each instant the output's standard deviation
//! and each source's share of its variance out, as a run of many samples
//! would scatter, with no sample drawn. The transient's published points are
//! what it is linear about; its noise starts at the first of them, before
//! which the circuit is taken for quiet, so an instant soon after the start
//! has less than the circuit at rest would. White sources alone: a flicker
//! source remembers for ever, which one sweep of the present does not, and
//! is named with those left out (NO1). A jump that the state itself sets off
//! moves with the noise, which a sweep about one run does not see: a circuit
//! with digital primitives is refused (DECISIONS TN1). One backward sweep an instant
//! (`small_signal.sampled_noise`). An output without charge has no variance
//! at an instant, and its row fails rather than answer by the step.
//! Cites: circuit-sim-by-hand `analyses/05-noise-and-sensitivity-adjoint.md`;
//! round 1 `RESEARCH-challengers.md`, A6; docs/DECISIONS.md SS11, TN1.
//!
//! Contents:
//! - `pub const item`, `pub const class`: registered item 3 (A6).
//! - `pub const name`, `pub const requires`, `pub const carried_noise`, `pub const default_technique`, `pub const forms_lane_batches`, `pub const drops_positions`, `pub const family`
//! - `pub const iterations_estimate`: no Newton iteration.
//! - `pub const Params = struct`: the noise of one transient.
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
const noise_sources = small_signal.noise_sources;
const direct = solver.linear.direct;
const Circuit = core.circuit.Circuit;

/// The planner's tag for this item (`plan.Item`), A6: it needs no choice, a user asks for it by name.
pub const item = .adjoint_sampled_noise;
/// Its class (`plan.Class`).
pub const class = .analysis;

/// The name a user asks for.
pub const name = "tnoise";

/// A05's box for noise (R1, R2, R5, R7). `G` and `C` along the run (R8) it evaluates itself.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .adjoint_solves, .noise_definitions });

/// White sources alone. A run names those it leaves out (NO1).
pub const carried_noise: device.Carried = .white;

/// The formulation it is written in unless the plan says otherwise.
pub const default_technique = .charge_flux_mna;

/// Rows of one circuit are independent.
pub const forms_lane_batches = true;

/// It linearises again between published points, where nothing says how a switch stood: a circuit with one is refused.
pub const drops_positions = true;

/// The lane family the planner prices a batch as.
pub const family = .frequency;

/// No Newton iteration: factors and transposed solves.
pub const iterations_estimate = 0;

/// The noise of one transient.
pub const Params = struct {
    /// The row of the session's `tran` table.
    transient: u32 = 0,
    /// The unknown whose noise is asked for.
    output: core.UnknownId,
    /// The node its volts are measured against; `.none` for ground.
    against: core.UnknownId = .none,
    /// When, in seconds, each after the transient's first point and not after
    /// its last; the caller owns them for the run.
    instants: []const f64,
    /// The variance's error, over itself.
    tolerance: f64 = 1e-4,
};

/// What it publishes: the instant, the output's standard deviation, one share per source.
pub fn schema(circuit: *const Circuit) core.QuerySchema {
    return .{ .kind = .tran_noise, .columns = 2 + noise_sources.count(circuit, carried_noise), .portless = false, .plotname = "Transient Noise Analysis", .scale = "time" };
}

/// It needs its transient first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "tran", "", "", "" }, .params = .{ params.transient, 0, 0, 0 }, .count = 1 };
}

/// Six evaluations of every instance an interval, a hundred intervals an instant (an estimate).
pub fn evaluations(params: Params, circuit: *const Circuit) u64 {
    var instances: u64 = 0;
    for (circuit.batches) |batch| instances += batch.instance_count;
    return 600 * instances * params.instants.len;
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

/// Runs one lane batch on `technique`: lane `l` is session row
/// `lanes.rows[l]` at its row of `table`. Writes into that row's waveform, an
/// instant after the other: the instant, the output's standard deviation and
/// each source's share of its variance; and whether every instant had one.
/// An instant outside the run, or an output without a variance, stops the row
/// there. Allocates from `gpa` and frees. Errors: `OutOfMemory`. Asserts a
/// sparse factor and an output of the circuit.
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
    const n: usize = context.system.unknown_count;
    assert(outcome.waveforms.len == outcome.converged.len);
    const shares = try gpa.alloc(f64, noise_sources.count(context.circuit, carried_noise));
    defer gpa.free(shares);
    for (lanes.rows, 0..) |session_row, lane| {
        const row = table[lanes.parameterRow(lane)];
        assert(row.output.index() < n);
        assert(row.against != row.output);
        const recorded = outcome.waveforms[lanes.prerequisite(lane, 0).index()].points.items;
        // It is linearised about every unknown.
        assert(outcome.waveforms[lanes.prerequisite(lane, 0).index()].kept.len == 0);
        const points = &outcome.waveforms[session_row.index()].points;
        outcome.iterations[session_row.index()] = 0;
        outcome.converged[session_row.index()] = for (row.instants) |instant| {
            if (recorded.len < 2 * (n + 1) or !(instant > recorded[0] and instant <= recorded[recorded.len - n - 1])) break false;
            const total = try small_signal.sampled_noise.variance(T, gpa, context, .{ .rows = recorded, .unknowns = n }, .{ .output = row.output, .against = row.against, .instant = instant, .tolerance = row.tolerance }, shares) orelse break false;
            const published = probe.begin(site.io);
            try points.ensureUnusedCapacity(gpa, 2 + shares.len);
            points.appendSliceAssumeCapacity(&.{ instant, @sqrt(total) });
            points.appendSliceAssumeCapacity(shares);
            probe.end(published, site.io, site.ledger, site.worker, site.query, .output, (2 + shares.len) * @sizeOf(f64));
        } else true;
    }
}

/// The result: per instant the output's standard deviation, `onoise_sigma`,
/// and each source's share of its square, by source. Copies `points` into
/// `arena`. Asserts whole points.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    _ = params;
    _ = names;
    const columns = 2 + @as(usize, noise_sources.count(circuit, carried_noise));
    assert(points.len % columns == 0);
    const varnames = try arena.alloc([]const u8, columns);
    varnames[0] = "time";
    varnames[1] = "onoise_sigma";
    for (varnames[2..], 0..) |*column, source| column.* = try noise_sources.name(arena, circuit, @intCast(source), carried_noise);
    return .{ .plotname = "Transient Noise Analysis", .varnames = varnames, .is_complex = false, .npoints = points.len / columns, .data = try arena.dupe(f64, points) };
}
