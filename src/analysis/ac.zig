//! AC small-signal analysis: a circuit, one parameter row per lane (an
//! operating point, a driving source and a frequency sweep) and the
//! accuracy options in; per lane the phasor of every unknown at every
//! frequency of its sweep out, written as complex rows into the session's
//! waveforms. The circuit is linearised once at each lane's operating
//! point (`G` and `C`, which the technique already provides); every
//! frequency of every lane of the batch is then one lane of a complex
//! factor of `G + jwC` on the pattern and order the operating point's
//! symbolic step built, the lanes of one entry adjacent, and one solve with
//! the source's phasor on its branch row. No Newton iteration: the system
//! is linear. A frequency's bytes depend on its own operating point and
//! frequency alone, so they equal its run as a one-point sweep. The
//! batch's spine, each stage one region: its lanes gathered (`schedule`);
//! `G` and `C` at the operating points (`evaluate`, `stamp_linear`,
//! `assemble`); then per lane its planes (`schedule`), `G`'s own pivot
//! order (`factor`, `small_signal.Order`), `G + jwC` and the source's
//! phasor per frequency (`assemble`), the complex factor of its
//! frequencies on that order (`factor`), the solve (`solve`) and its rows
//! (`output`).
//! Cites: circuit-sim-by-hand `analyses/04-ac-polezero-sparameters.md`
//! section 1 (R1, R2, R6; `(G + jwC) X = B`, `B` the source's phasor);
//! ngspice 44 manual 11.3.1 (`.ac`, its three scales); build brief 4.2,
//! 4.5 and 4.6; docs/DECISIONS.md SS1 to SS4.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const default_technique`, `pub const forms_lane_batches`, `pub const family`
//! - `pub const iterations_estimate`: no Newton iteration.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Params = struct`: one AC sweep.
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
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "ac";

/// R1 and R2 (`G` and `C` as the devices' own Jacobians) and R6 (complex
/// solves), as A04's requirement box states them.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .complex_solves });

/// The formulation an AC sweep is written in unless the plan says otherwise.
pub const default_technique = .charge_flux_mna;

/// Sweeps of one circuit are independent; their frequencies are lanes.
pub const forms_lane_batches = true;

/// The lane family the planner prices a batch of AC sweeps as.
pub const family = .frequency;

/// An AC solve iterates nothing: one complex factor per frequency.
pub const iterations_estimate = 0;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// One AC sweep.
pub const Params = struct {
    /// The row of the session's `op` table this sweep linearises at.
    operating_point: u32 = 0,
    /// The source that carries the small signal.
    source: SourceId,
    /// Its phasor's magnitude, in volts, at phase zero.
    magnitude: f64 = 1,
    sweep: small_signal.Sweep,
};

/// The most frequencies one segment of a sweep holds, one host chunk of lanes (`groups.lanes_per_chunk`), and the bytes
/// its factors stay under, a quarter of a core's second cache; constants, so the cut depends on neither the machine nor the workers.
const segment_lanes = 64;
const segment_bytes = 128 << 10;

/// What a sweep publishes on `circuit`: the frequency, then every unknown, complex.
pub fn schema(circuit: *const Circuit) core.QuerySchema {
    assert(circuit.unknown_count >= 1);
    return .{ .kind = .ac, .columns = circuit.unknown_count + 1, .portless = false, .plotname = "AC Analysis", .scale = "frequency" };
}

/// A sweep needs its operating point first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "op", "", "", "" }, .params = .{ params.operating_point, 0, 0, 0 }, .count = 1 };
}

/// One evaluation of every instance: the linearisation.
pub fn evaluations(params: Params, circuit: *const Circuit) u64 {
    _ = params;
    var instances: u64 = 0;
    for (circuit.batches) |batch| instances += batch.instance_count;
    return instances;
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
    for (0..count) |lane| {
        assert(table[lanes.parameterRow(lane)].source.index() < system.source_rows.len);
        linearized.set(lane, outcome.values[lanes.prerequisite(lane, 0).index() * n ..][0..n]);
        outcome.remind(&linearized.stage, lane, lanes.prerequisite(lane, 0));
    }
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, count);

    linearized.evaluate(context.circuit, context.layout, system, context.pool, context.width, site);
    for (lanes.rows, 0..) |session_row, lane| {
        const waveform = &outcome.waveforms[session_row.index()];
        outcome.converged[session_row.index()] = try sweep(T, gpa, context, linearized, lane, table[lanes.parameterRow(lane)], waveform);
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
/// `G`'s own pivot order (`factor`), then the frequencies cut into
/// segments of one length, which go to the workers in contiguous
/// blocks, each segment's `G + jwC` and phasors (`assemble`), complex
/// factor (`factor`) and solve (`solve`) on a pool of one worker while its
/// planes are in that worker's cache; the rows appended to `waveform` in
/// frequency order (`output`). A frequency's bytes depend on its own
/// values alone, so they do not depend on the cut or the workers. Returns
/// whether every frequency had a factor.
fn sweep(comptime T: type, gpa: Allocator, context: Context(T), linearized: small_signal.Linearized(T), lane: usize, row: Params, waveform: *registry.analysis.Waveform) Allocator.Error!bool {
    const site = context.site;
    const n: usize = context.system.unknown_count;
    const frequencies = row.sweep.count();

    const gathered = probe.begin(site.io);
    const omega = try gpa.alloc(f64, 2 * @as(usize, frequencies));
    defer gpa.free(omega);
    const hertz = omega[frequencies..];
    for (hertz, 0..) |*f, index| f.* = row.sweep.frequency(@intCast(index));
    for (omega[0..frequencies], hertz) |*w, f| w.* = 2 * std.math.pi * f;
    // Per frequency, each unknown's real and imaginary parts.
    const phasors = try gpa.alloc(f64, 2 * n * frequencies);
    defer gpa.free(phasors);
    // The count holds a diagonal for every unknown, and the swept source alone brings two, its node and its branch.
    assert(context.linear.member.sparse_lu.symbolic.counts.nonzeros >= 2);
    const length: u32 = @intCast(std.math.clamp(segment_bytes / (8 * 16 * context.linear.member.sparse_lu.symbolic.counts.nonzeros) * 8, 8, segment_lanes));
    const segment_count = @divCeil(frequencies, length);
    const flags = try gpa.alloc(bool, 2 * @as(usize, segment_count));
    defer gpa.free(flags);
    @memset(flags, false);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, frequencies);

    const ordered = probe.begin(site.io);
    var order: small_signal.Order = try .init(gpa, context.linear.member.sparse_lu.symbolic, linearized.conductance(), lane, linearized.lane_count, context.accuracy, context.pool);
    defer order.deinit(gpa);
    probe.end(ordered, site.io, site.ledger, site.worker, site.query, .factor, context.system.conductance.pattern.slotCount());

    const job: Segments(T) = .{
        .gpa = gpa,
        .context = context,
        .linearized = linearized,
        .point = @intCast(lane),
        .order = &order,
        .source_row = context.system.source_rows[row.source.index()],
        .magnitude = row.magnitude,
        .omega = omega[0..frequencies],
        .phasors = phasors,
        .segment_length = length,
        .singular = flags[0..segment_count],
        .failed = flags[segment_count..],
    };
    context.pool.run(segment_count, &job, struct {
        fn segment(shared: *const Segments(T), index: u32, worker: u32) void {
            solveSegment(T, shared, index, worker) catch {
                shared.failed[index] = true;
            };
        }
    }.segment);
    if (std.mem.findScalar(bool, job.failed, true) != null) return error.OutOfMemory;

    const published = probe.begin(site.io);
    try waveform.points.ensureUnusedCapacity(gpa, 2 * (n + 1) * frequencies);
    for (0..frequencies) |frequency| {
        waveform.points.appendSliceAssumeCapacity(&.{ hertz[frequency], 0 });
        waveform.points.appendSliceAssumeCapacity(phasors[2 * n * frequency ..][0 .. 2 * n]);
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, frequencies) * (n + 1) * 2 * @sizeOf(f64));
    return std.mem.findScalar(bool, job.singular, true) == null;
}

/// What every segment of one sweep reads and writes; each segment writes
/// only its own frequencies' phasors and its own flags.
fn Segments(comptime T: type) type {
    return struct {
        gpa: Allocator,
        context: Context(T),
        linearized: small_signal.Linearized(T),
        point: u32,
        order: *const small_signal.Order,
        source_row: u32,
        magnitude: f64,
        omega: []const f64,
        /// Per frequency, each unknown's real and imaginary parts.
        phasors: []f64,
        segment_length: u32,
        /// Per segment: some frequency had no factor; memory ran out.
        singular: []bool,
        failed: []bool,
    };
}

/// Segment `index` of `shared` on a pool of one worker whose regions are
/// charged to `worker`: `G + jwC` and the phasors of its frequencies, their
/// complex factor on the point's order, the solve, and the phasors copied
/// out. Errors: `OutOfMemory`, `SystemResources` from a pool that cannot start.
fn solveSegment(comptime T: type, shared: *const Segments(T), index: u32, worker: u32) !void {
    const gpa = shared.gpa;
    const system = shared.context.system;
    const n: usize = system.unknown_count;
    const slots: usize = system.conductance.pattern.slotCount();
    const first = @as(usize, index) * shared.segment_length;
    const lanes: u32 = @intCast(@min(shared.segment_length, shared.omega.len - first));
    assert(lanes >= 1);
    var solo: exec.Pool = try .init(gpa, shared.context.site.io, 1);
    defer solo.deinit(gpa);
    var site = shared.context.site;
    site.worker = worker;

    const assembled = probe.begin(site.io);
    const values = try sparse_lu.allocatePlane(gpa, .complex, slots * lanes);
    defer sparse_lu.freePlane(gpa, values);
    const phasors = try sparse_lu.allocatePlane(gpa, .complex, n * lanes);
    defer sparse_lu.freePlane(gpa, phasors);
    var numeric: sparse_lu.ComplexNumeric = try .init(gpa, lanes);
    defer numeric.deinit(gpa);
    var point_of_lane: [segment_lanes]u32 = @splat(shared.point);
    small_signal.admittance.fill(.{
        .point_count = shared.linearized.lane_count,
        .conductance_slots = @intCast(slots),
        .conductance = shared.linearized.conductance(),
        .capacitance = shared.linearized.capacitance(),
        .capacitance_slots = system.capacitance_slots,
        .delays = system.delays,
    }, point_of_lane[0..lanes], shared.omega[first..][0..lanes], values);
    @memset(phasors.re, 0);
    @memset(phasors.im, 0);
    @memset(phasors.re[@as(usize, shared.source_row) * lanes ..][0..lanes], shared.magnitude);
    probe.end(assembled, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, slots + n) * lanes);

    const factored = probe.begin(site.io);
    const pairs = try sparse_lu.factor(shared.order.symbolic(), &numeric, .{ .re = values.re, .im = values.im }, .of(shared.context.accuracy), gpa, &solo, shared.context.width);
    probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);

    const solved = probe.begin(site.io);
    sparse_lu.solve(&numeric, phasors, &solo, shared.context.width);
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, lanes);

    for (0..lanes) |lane| {
        const out = shared.phasors[2 * n * (first + lane) ..][0 .. 2 * n];
        for (0..n) |unknown| {
            out[2 * unknown] = phasors.re[laneIndex(unknown, lane, lanes)];
            out[2 * unknown + 1] = phasors.im[laneIndex(unknown, lane, lanes)];
        }
    }
    shared.singular[index] = std.mem.findScalar(bool, numeric.singular, true) != null;
}
