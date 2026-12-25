//! The noise a circuit gives its ports: a circuit, one parameter row per
//! lane (an operating point, the ports and a frequency sweep) and the
//! accuracy options in; per lane and frequency the correlation of the
//! voltages at every two ports out, `sum_k H_ik conj(H_jk) S_k` over the
//! circuit's uncorrelated sources, in volts squared per hertz: the matrix a
//! two-port's noise figure and an S-parameter file's noise are made of. As
//! `noise`, by the adjoint: one complex factor of `Y = G + jwC` a frequency
//! and one transposed solve a port, `Y^T y_i = e_i`, whatever the number of
//! sources; source `k` between rows `a` and `b` then stands at port `i` as
//! `H_ik = y_i,a - y_i,b`. A port is two nodes, with whatever closes it in
//! the circuit; the resistor that is its own impedance is named with it and
//! makes no noise, since that belongs to what will be connected there. The
//! batch's spine: its lanes gathered (`schedule`); `G` and `C` at the
//! operating points (`evaluate`, `stamp_linear`, `assemble`); the source
//! densities (`evaluate`); then per lane its factors
//! (`small_signal.Factors`), the solves (`solve`) and its rows (`output`).
//! Cites: P. Russer and S. Mueller, "Noise analysis of linear microwave
//! circuits", Int. J. Numer. Model. 3 (1990), 287-316 (the correlation
//! matrix); circuit-sim-by-hand `analyses/05-noise-and-sensitivity-adjoint.md`
//! sections 1 and 2; ngspice 47 `span.c`, `nevalsrc.c` (`.sp` with noise,
//! which turns these voltages into the currents of shorted ports).
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const default_technique`, `pub const forms_lane_batches`, `pub const family`
//! - `pub const iterations_estimate`: no Newton iteration.
//! - `pub const carried_noise: device.Carried`: the kinds of source it reads.
//! - `pub const Port = struct`: two nodes and the resistor that closes them.
//! - `pub const Params = struct`: one sweep.
//! - `pub const column_names`: a row's five values.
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
const NodeId = core.circuit.NodeId;

/// The name a user asks for.
pub const name = "port_noise";

/// As `noise`'s: R1, R2, R5 (the transposed solve), R6 (complex solves), R7 (the devices' noise declarations).
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .adjoint_solves, .complex_solves, .noise_definitions });

/// White and flicker sources, as `noise`: ngspice's own matrix leaves the flicker ones out.
pub const carried_noise: device.Carried = .white_and_flicker;

/// The formulation a sweep is written in unless the plan says otherwise.
pub const default_technique = .charge_flux_mna;

/// Sweeps of one circuit are independent; their frequencies are lanes.
pub const forms_lane_batches = true;

/// The lane family the planner prices a batch of sweeps as.
pub const family = .frequency;

/// No Newton iteration: one complex factor and one transposed solve a port per frequency.
pub const iterations_estimate = 0;

/// A port: its nodes, and the row of the circuit's resistor that is its own impedance, whose noise is left out.
pub const Port = struct { plus: NodeId, minus: NodeId = core.circuit.ground, resistor: ?u32 = null };

/// One sweep.
pub const Params = struct {
    /// The row of the session's `op` table it linearises at.
    operating_point: u32 = 0,
    ports: []const Port,
    sweep: small_signal.Sweep,
};

/// A row: the frequency, two ports counted from zero in the order asked, and the correlation of the first
/// one's voltage with the conjugate of the second's. Every pair has one, `(j, i)` the conjugate of `(i, j)`.
pub const column_names = [_][]const u8{ "frequency", "port", "with", "re", "im" };

/// What a sweep publishes.
pub fn schema(circuit: *const Circuit) core.QuerySchema {
    _ = circuit;
    return .{ .kind = .noise, .columns = column_names.len, .portless = false, .plotname = "Port Noise Correlation", .scale = "frequency" };
}

/// A sweep needs its operating point first.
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

/// What one lane batch runs on, as `noise`'s.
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

/// Runs one lane batch of sweeps on `technique`: lane `l` is session row
/// `lanes.rows[l]` at its row of `table`. Writes into that row's waveform,
/// per frequency and pair of ports, a row of `column_names`. Whether every
/// frequency had a factor. Allocates its planes from `gpa` and frees them
/// before it returns. Errors: `OutOfMemory`. Asserts a sparse factor, a
/// port or more, and nodes and resistors of the circuit.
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
    const n: usize = context.system.unknown_count;
    assert(outcome.waveforms.len == outcome.converged.len);

    const gathered = probe.begin(site.io);
    var linearized: small_signal.Linearized(T) = try .init(gpa, context.circuit, context.layout, context.system, count);
    defer linearized.deinit(gpa);
    var sources: noise_sources.Sources = try .init(gpa, context.circuit, context.layout, count, carried_noise);
    defer sources.deinit(gpa);
    for (0..count) |lane| linearized.set(lane, outcome.values[lanes.prerequisite(lane, 0).index() * n ..][0..n]);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, count);

    linearized.evaluate(context.circuit, context.layout, context.system, context.pool, context.width, site);
    const densities = probe.begin(site.io);
    sources.evaluate(context.circuit, context.layout, linearized.x, context.pool);
    probe.end(densities, site.io, site.ledger, site.worker, site.query, .evaluate, @as(u64, sources.count) * count);

    for (lanes.rows, 0..) |session_row, lane| {
        const row = session_row.index();
        outcome.converged[row] = try sweep(T, gpa, context, linearized, sources, lane, table[lanes.parameterRow(lane)], &outcome.waveforms[row]);
        outcome.iterations[row] = 0;
    }
}

/// The result of one sweep, its rows as `run` wrote them. Copies `points` into `arena`. Asserts every
/// row, or none for a row that did not run.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    _ = circuit;
    _ = names;
    assert(points.len == 0 or points.len == column_names.len * params.ports.len * params.ports.len * params.sweep.count());
    return .{ .plotname = "Port Noise Correlation", .varnames = &column_names, .is_complex = false, .npoints = points.len / column_names.len, .data = try arena.dupe(f64, points) };
}

// ---- private ----

/// One lane's sweep at its operating point, lane `lane` of `linearized` and
/// of `sources`: its factors, a transposed solve a port, the sums over the
/// sources and the rows appended to `waveform`. Returns whether every
/// frequency had a factor.
fn sweep(comptime T: type, gpa: Allocator, context: Context(T), linearized: small_signal.Linearized(T), sources: noise_sources.Sources, lane: usize, row: Params, waveform: *registry.analysis.Waveform) Allocator.Error!bool {
    const site = context.site;
    const n: usize = context.system.unknown_count;
    const frequencies = row.sweep.count();
    const ports = row.ports.len;
    assert(ports > 0);
    var factors: small_signal.Factors = undefined;
    try factors.init(gpa, context, linearized, lane, row.sweep);
    defer factors.deinit(gpa);

    // A port's adjoint, with a zero row past the last unknown for ground, then the next port's.
    const gathered = probe.begin(site.io);
    const stride = (n + 1) * frequencies;
    const adjoint = try sparse_lu.allocatePlane(gpa, .complex, stride * ports);
    defer sparse_lu.freePlane(gpa, adjoint);
    const sums = try gpa.alloc([2]f64, ports * ports * frequencies);
    defer gpa.free(sums);
    @memset(adjoint.re, 0);
    @memset(adjoint.im, 0);
    @memset(sums, .{ 0, 0 });
    for (row.ports, 0..) |port, index| for ([_]NodeId{ port.plus, port.minus }, [_]f64{ 1, -1 }) |node, sign| {
        if (node == core.circuit.ground) continue;
        assert(node.index() < n);
        for (0..frequencies) |frequency| adjoint.re[index * stride + laneIndex(node.index(), frequency, frequencies)] += sign;
    };
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, frequencies);

    const solved = probe.begin(site.io);
    for (0..ports) |index| {
        const from = index * stride;
        sparse_lu.solveTransposed(&factors.numeric, .{ .re = @alignCast(adjoint.re[from..][0 .. n * frequencies]), .im = @alignCast(adjoint.im[from..][0 .. n * frequencies]) }, context.pool, context.width);
    }
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, @as(u64, frequencies) * ports);

    // Scalar: a few products a source, frequency and pair of ports, beside the factor of that frequency.
    const published = probe.begin(site.io);
    const reached = try gpa.alloc([2]f64, ports);
    defer gpa.free(reached);
    const first_resistor = sources.count - context.circuit.resistors.a.len;
    for (sources.row, sources.return_row, 0..) |into, from, source| {
        const own = for (row.ports) |port| {
            if (port.resistor) |resistor| {
                assert(resistor < context.circuit.resistors.a.len);
                if (first_resistor + resistor == source) break true;
            }
        } else false;
        if (own) continue;
        const at_one = sources.density[laneIndex(source, lane, linearized.lane_count)];
        for (factors.hertz, 0..) |hertz, frequency| {
            const density = if (sources.flickers[source]) at_one * small_signal.flicker.at(hertz, sources.exponent[laneIndex(source, lane, linearized.lane_count)]) else at_one;
            for (reached, 0..) |*volts, index| {
                const enters = index * stride + laneIndex(into, frequency, frequencies);
                const leaves = index * stride + laneIndex(from, frequency, frequencies);
                volts.* = .{ adjoint.re[enters] - adjoint.re[leaves], adjoint.im[enters] - adjoint.im[leaves] };
            }
            for (reached, 0..) |a, i| for (reached[0 .. i + 1], sums[(frequency * ports + i) * ports ..][0 .. i + 1]) |b, *sum| {
                sum[0] += density * (a[0] * b[0] + a[1] * b[1]);
                sum[1] += density * (a[1] * b[0] - a[0] * b[1]);
            };
        }
    }
    try waveform.points.ensureUnusedCapacity(gpa, column_names.len * sums.len);
    var factored_all = true;
    for (factors.hertz, 0..) |hertz, frequency| {
        const matrix = sums[frequency * ports * ports ..][0 .. ports * ports];
        for (0..ports) |i| for (0..ports) |j| {
            const value = if (j <= i) matrix[i * ports + j] else .{ matrix[j * ports + i][0], -matrix[j * ports + i][1] };
            waveform.points.appendSliceAssumeCapacity(&.{ hertz, @floatFromInt(i), @floatFromInt(j), value[0], value[1] });
        };
        factored_all = factored_all and !factors.numeric.singular[frequency];
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, column_names.len) * sums.len * @sizeOf(f64));
    return factored_all;
}
