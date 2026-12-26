//! Two-port parameters: a circuit, one parameter row per lane (an operating
//! point, two ports, a reference impedance and a frequency sweep) and the
//! accuracy options in; per lane and frequency the admittance, impedance
//! and scattering parameters of the two-port out, as complex rows. A port
//! is a voltage source of the circuit (the technique's R11: a source branch
//! with a reference impedance); its small signal is a phasor on its branch
//! row, every other source a short. Per frequency one complex factor of
//! `G + jwC` (a lane's frequencies are the lanes of one factor, on `G`'s
//! own pivot order, `small_signal.Order`) and two
//! solves, port 1 driven and port 2 driven: `y_ij` is the current into the
//! circuit at port `i` per volt at port `j` (minus port `i`'s branch
//! current). Then `Z = Y^-1` and, with one reference impedance `Z0` at both
//! ports, `S = (I + Z0 Y)^-1 (I - Z0 Y)`. A two-port whose `Y` is singular
//! (a FET's open gate) has no `Z`: its entries come out infinite or NaN, as
//! the physics says. The batch's spine: its lanes gathered (`schedule`);
//! `G` and `C` at the operating points (`evaluate`, `stamp_linear`,
//! `assemble`); then per lane its planes (`schedule`), `G`'s order
//! (`factor`), `G + jwC` and the port phasors (`assemble`), the complex
//! factor (`factor`), two solves (`solve`), the parameters (`output`).
//! Cites: circuit-sim-by-hand `analyses/04-ac-polezero-sparameters.md`
//! section 3 (Y from two AC solves, S with Z0 = 50, H undefined for a FET
//! input); `00-shared-example.md` section 6 (R11); build brief 4.5.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const default_technique`, `pub const forms_lane_batches`, `pub const family`
//! - `pub const iterations_estimate`: no Newton iteration.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Params = struct`: one two-port sweep.
//! - `pub const column_names`: the twelve parameters a row holds, in order.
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
pub const name = "sp";

/// R1, R2 and R6 as AC, and R11 (ports with a reference impedance), as
/// A04's box states them for S-parameters.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .complex_solves, .ports });

/// The formulation a two-port sweep is written in unless the plan says otherwise.
pub const default_technique = .charge_flux_mna;

/// Two-port sweeps of one circuit are independent; their frequencies are lanes.
pub const forms_lane_batches = true;

/// The lane family the planner prices a batch of two-port sweeps as.
pub const family = .frequency;

/// No Newton iteration: one complex factor and two solves per frequency.
pub const iterations_estimate = 0;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// One two-port sweep.
pub const Params = struct {
    /// The row of the session's `op` table it linearises at.
    operating_point: u32 = 0,
    /// Port 1 and port 2, each a voltage source of the circuit.
    ports: [2]SourceId,
    /// The reference impedance of both ports, in ohms.
    impedance: f64 = 50,
    sweep: small_signal.Sweep,
};

/// The parameters a row holds after its frequency, each complex.
pub const column_names = [_][]const u8{
    "Y(1,1)", "Y(1,2)", "Y(2,1)", "Y(2,2)",
    "Z(1,1)", "Z(1,2)", "Z(2,1)", "Z(2,2)",
    "S(1,1)", "S(1,2)", "S(2,1)", "S(2,2)",
};

/// A complex number.
const Complex = std.math.Complex(f64);

/// What a two-port sweep publishes: the frequency and twelve parameters, complex.
pub fn schema(circuit: *const Circuit) core.QuerySchema {
    _ = circuit;
    return .{ .kind = .sp, .columns = 1 + column_names.len, .portless = false, .plotname = "SP Analysis", .scale = "frequency" };
}

/// A two-port sweep needs its operating point first.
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

/// Runs one lane batch of two-port sweeps on `technique`: lane `l` is
/// session row `lanes.rows[l]` at its row of `table`. Writes into that
/// row's waveform, per frequency, the frequency (imaginary part zero) and
/// the twelve parameters of `column_names` as real and imaginary parts;
/// whether every frequency had a factor. Allocates its planes from `gpa`
/// and frees them before it returns. Errors: `OutOfMemory`. Asserts a
/// sparse factor, two distinct ports of the circuit and a positive impedance.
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
        const row = table[lanes.parameterRow(lane)];
        assert(row.ports[0] != row.ports[1]);
        assert(row.impedance > 0);
        if (std.debug.runtime_safety) for (row.ports) |port| assert(port.index() < system.source_rows.len);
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

/// The result of one two-port sweep: the frequency and `column_names`,
/// complex, one point per frequency. Copies `points` into `arena`.
/// Asserts
/// every point, or none for a row that did not run.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    _ = circuit;
    _ = names;
    const stride = 2 * (1 + column_names.len);
    assert(points.len == 0 or points.len == stride * params.sweep.count());
    const varnames = try arena.alloc([]const u8, 1 + column_names.len);
    varnames[0] = "frequency";
    @memcpy(varnames[1..], &column_names);
    return .{ .plotname = "SP Analysis", .varnames = varnames, .is_complex = true, .npoints = points.len / stride, .data = try arena.dupe(f64, points) };
}

// ---- private ----

/// One lane's two-port sweep at its operating point, lane `lane` of
/// `linearized`: `G`'s own pivot order (`factor`), `G + jwC` and both
/// ports' phasors per frequency (`schedule` for the planes, `assemble`),
/// one complex factor of every frequency as lanes (`factor`), two solves
/// (`solve`), the parameters appended to `waveform` (`output`). Returns
/// whether every frequency had a factor.
fn sweep(comptime T: type, gpa: Allocator, context: Context(T), linearized: small_signal.Linearized(T), lane: usize, row: Params, waveform: *registry.analysis.Waveform) Allocator.Error!bool {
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
    var drives: [2]sparse_lu.Split([]f64) = undefined;
    drives[0] = try sparse_lu.allocatePlane(gpa, .complex, n * frequencies);
    defer sparse_lu.freePlane(gpa, drives[0]);
    drives[1] = try sparse_lu.allocatePlane(gpa, .complex, n * frequencies);
    defer sparse_lu.freePlane(gpa, drives[1]);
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
        .delays = system.delays,
    }, point_of_lane, omega[0..frequencies], values);
    for (&drives, row.ports) |drive, port| {
        @memset(drive.re, 0);
        @memset(drive.im, 0);
        for (0..frequencies) |frequency| drive.re[laneIndex(system.source_rows[port.index()], frequency, frequencies)] = 1;
    }
    probe.end(assembled, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, slots + 2 * n) * frequencies);

    const factored = probe.begin(site.io);
    const pairs = try sparse_lu.factor(order.symbolic(), &numeric, .{ .re = values.re, .im = values.im }, .of(context.accuracy), gpa, context.pool, context.width);
    probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);

    const solved = probe.begin(site.io);
    for (drives) |drive| sparse_lu.solve(&numeric, drive, context.pool, context.width);
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, 2 * @as(u64, frequencies));

    const published = probe.begin(site.io);
    try waveform.points.ensureUnusedCapacity(gpa, 2 * (1 + column_names.len) * frequencies);
    var factored_all = true;
    for (0..frequencies) |frequency| {
        // y_ij: the current into port i, minus its branch current, per volt at port j.
        var y: [2][2]Complex = undefined;
        for (0..2) |i| for (drives, 0..) |drive, j| {
            const at = laneIndex(system.source_rows[row.ports[i].index()], frequency, frequencies);
            y[i][j] = .init(-drive.re[at], -drive.im[at]);
        };
        const z = inverse(y);
        const scaled = scale(y, row.impedance);
        const s = product(inverse(plusIdentity(scaled, 1)), plusIdentity(scaled, -1));
        waveform.points.appendSliceAssumeCapacity(&.{ hertz[frequency], 0 });
        for ([_][2][2]Complex{ y, z, s }) |matrix| for (matrix) |matrix_row| for (matrix_row) |entry| {
            waveform.points.appendSliceAssumeCapacity(&.{ entry.re, entry.im });
        };
        factored_all = factored_all and !numeric.singular[frequency];
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, frequencies) * 2 * (1 + column_names.len) * @sizeOf(f64));
    return factored_all;
}

/// The inverse of a 2 by 2 complex matrix; infinite or NaN entries when it is singular.
fn inverse(m: [2][2]Complex) [2][2]Complex {
    const determinant = m[0][0].mul(m[1][1]).sub(m[0][1].mul(m[1][0]));
    const one = Complex.init(1, 0);
    const reciprocal = one.div(determinant);
    return .{
        .{ m[1][1].mul(reciprocal), m[0][1].neg().mul(reciprocal) },
        .{ m[1][0].neg().mul(reciprocal), m[0][0].mul(reciprocal) },
    };
}

/// `m` times the real `factor`.
fn scale(m: [2][2]Complex, factor: f64) [2][2]Complex {
    var result = m;
    for (&result) |*row| for (row) |*entry| {
        entry.* = entry.mul(.init(factor, 0));
    };
    return result;
}

/// `I + sign m`, with `sign` plus or minus one.
fn plusIdentity(m: [2][2]Complex, sign: f64) [2][2]Complex {
    var result: [2][2]Complex = undefined;
    for (0..2) |i| for (0..2) |j| {
        const identity: f64 = if (i == j) 1 else 0;
        result[i][j] = Complex.init(identity + sign * m[i][j].re, sign * m[i][j].im);
    };
    return result;
}

/// The product `a b` of two 2 by 2 complex matrices.
fn product(a: [2][2]Complex, b: [2][2]Complex) [2][2]Complex {
    var result: [2][2]Complex = undefined;
    for (0..2) |i| for (0..2) |j| {
        result[i][j] = a[i][0].mul(b[0][j]).add(a[i][1].mul(b[1][j]));
    };
    return result;
}
