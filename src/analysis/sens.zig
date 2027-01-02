//! Sensitivity analysis by the adjoint method: a circuit, one parameter
//! row per lane (an operating point, an output unknown and, for AC, a
//! driving source and a sweep) and the accuracy options in; the derivative
//! of the output by every parameter of the circuit out, at DC or per
//! frequency of the AC response. DC: one factor of `G` at the operating
//! point and one transposed solve `G^T l = e_out`, then `d out / dp = -l .
//! df/dp` for every parameter. AC: per frequency one complex factor of `Y =
//! G + jwC`, the response `X = Y^-1 b` and the adjoint `Y^T y = e_out`,
//! then `d X_out / dp = -y . (dY/dp) X`, where `dY/dp` holds the
//! parameter's own stamp and the move of the operating point:
//! `dx/dp = -G^-1 df/dp` (one solve per parameter) and the devices'
//! Jacobians at `x +- h dx/dp`, a central difference, as the contract
//! declares no second derivative. A linear element's `df/dp` is written from
//! its stamp; a device's is the difference of its own evaluation with the
//! parameter moved (`small_signal.changed`, DECISIONS SN1): every field of
//! the hand-written models, and of the production ones the parameters a row
//! names. The batch's spine: its lanes gathered
//! (`schedule`); `G` and `C` at the operating points and at the moved
//! points (`evaluate`, `stamp_linear`, `assemble`); the factors (`factor`);
//! the solves (`solve`); the parameters' slopes and the dot products, and
//! the rows (`output`).
//! Cites: circuit-sim-by-hand `analyses/05-noise-and-sensitivity-adjoint.md`
//! sections 1 and 3 (the adjoint, one solve per output; DC and AC
//! sensitivities; `df/dp` from each device); Director and Rohrer 1969
//! through that file; build brief 4.5; docs/DECISIONS.md SN1.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const family`
//! - `pub const sums_wires`: that its matrix may have the sums of wires.
//! - `pub const iterations_estimate`: no Newton iteration.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Alternating = struct`: the AC response a sensitivity is of.
//! - `pub const Context`: what one lane batch runs on (`small_signal`).
//! - `pub const Params = struct`: one sensitivity analysis.
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const device = @import("device");
const assembly = @import("assembly");
const technique = @import("technique");
const registry = @import("registry");
const small_signal = @import("small_signal");
const operating_point = @import("operating_point");
const laneIndex = core.lanes.laneIndex;
const sparse_lu = @import("sparse_lu");
const parameters = small_signal.parameters;
const bilinear = small_signal.bilinear;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "sens";

/// R2 and R5 (the adjoint), and R6 for the AC response: A05's box for
/// sensitivities, which also needs `df/dp` from each device (checked per
/// parameter, not as a code).
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .adjoint_solves, .complex_solves });

/// The lane family the planner prices a batch as.
pub const family = .operating_point;

/// Its rows may stand on a matrix with the sums of weakly held wires in some of its own (`technique.Wires`).
pub const sums_wires = true;

/// No Newton iteration: factors and solves at the operating point.
pub const iterations_estimate = 0;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// The AC response whose sensitivities are asked for.
pub const Alternating = struct {
    /// The source carrying a unit phasor.
    source: SourceId,
    sweep: small_signal.Sweep,
};

/// What one lane batch runs on.
pub const Context = small_signal.Context;

/// One sensitivity analysis.
pub const Params = struct {
    /// The row of the session's `op` table it linearises at.
    operating_point: u32 = 0,
    /// The output: a node voltage or a branch current.
    output: core.UnknownId,
    /// The node its volts are measured against; `.none` for ground.
    against: core.UnknownId = .none,
    /// The AC response's sensitivities instead of the DC output's; null for DC.
    alternating: ?Alternating = null,
    /// The production models' parameters asked for, by name, after the linear
    /// elements' and the hand-written models' fields, which are all given. One
    /// that has no derivative refuses the row before it runs (`small_signal.changed.faultOf`).
    devices: []const parameters.Named = &.{},
};

/// The relative step of the central difference that moves the devices'
/// Jacobians along `dx/dp`: a millionth of the parameter, where the
/// difference's truncation and rounding errors are both near 1e-10 of it.
const relative_step = 1e-6;

/// A sensitivity needs its operating point first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "op", "", "", "" }, .params = .{ params.operating_point, 0, 0, 0 }, .count = 1 };
}

/// Runs one lane batch of sensitivities on `technique`, one lane at a time
/// (each lane's factors are its own): lane `l` is session row
/// `lanes.rows[l]` at its row of `table`. Writes into that row's waveform,
/// for DC, one point: the derivative of the output by every parameter in
/// `parameters.at` order; for AC, per frequency, the frequency and the
/// complex derivative by every parameter. Allocates its planes from `gpa` and frees them
/// before it returns. Errors: `OutOfMemory`. Asserts a sparse factor and
/// outputs and sources of the circuit.
pub fn run(
    gpa: Allocator,
    context: Context(technique),
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) Allocator.Error!void {
    const T = technique;
    assert(outcome.waveforms.len == outcome.converged.len);
    for (lanes.rows, 0..) |session_row, lane| {
        const row = table[lanes.parameterRow(lane)];
        const point = outcome.values[lanes.prerequisite(lane, 0).index() * context.system.unknown_count ..][0..context.system.unknown_count];
        const waveform = &outcome.waveforms[session_row.index()];
        // A model that asks is told of the small signal that an alternating row is.
        const own: assembly.Own = .{ .widths = context.layout.own.widths, .within = if (row.alternating == null) .dc else .ac };
        var told = context;
        told.layout = context.layout.with(&own);
        outcome.converged[session_row.index()] = try one(T, gpa, told, row, point, outcome, lanes.prerequisite(lane, 0), &waveform.points);
        outcome.iterations[session_row.index()] = 0;
    }
}

/// The result of one sensitivity: for DC one point, real, a column per
/// parameter named as `parameters.name` names it; for AC the frequency and
/// the parameters, complex. Copies `points` into `arena`. Asserts whole points.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    _ = names;
    const total = parameters.count(circuit, params.devices);
    const scale: usize = if (params.alternating == null) 0 else 1;
    const varnames = try arena.alloc([]const u8, scale + total);
    if (scale == 1) varnames[0] = "frequency";
    for (varnames[scale..], 0..) |*varname, index| varname.* = try parameters.name(arena, circuit, params.devices, parameters.at(circuit, params.devices, @intCast(index)));
    // Nothing to vary is no column, and then no point.
    const stride = @max(1, if (params.alternating == null) varnames.len else 2 * varnames.len);
    assert(points.len % stride == 0);
    return .{
        .plotname = "Sensitivity Analysis",
        .varnames = varnames,
        .is_complex = params.alternating != null,
        .npoints = points.len / stride,
        .data = try arena.dupe(f64, points),
    };
}

// ---- private ----

/// The sensitivities of one lane at the operating point `point`, appended
/// to `out`; whether every factor existed.
fn one(comptime T: type, gpa: Allocator, context: Context(T), row: Params, point: []const f64, outcome: registry.analysis.Outcome, rested: core.QueryId, out: *std.ArrayList(f64)) Allocator.Error!bool {
    const site = context.site;
    const circuit = context.circuit;
    const system = context.system;
    const n: usize = system.unknown_count;
    // The exact parameters are the first of the list (`parameters.at`).
    const exact = parameters.exactCount(circuit);
    const total = parameters.count(circuit, row.devices);
    assert(row.output.index() < n);
    assert(row.against != row.output);

    // DC: G at the point and the adjoint.
    const gathered = probe.begin(site.io, site.ledger);
    var linearized: small_signal.Linearized(T) = try .init(gpa, circuit, context.layout, system, 1);
    defer linearized.deinit(gpa);
    linearized.set(0, point);
    outcome.remind(&linearized.stage, 0, rested);
    var numeric: sparse_lu.Numeric = try .init(gpa, 1);
    defer numeric.deinit(gpa);
    // The adjoint; behind it, where an alternating response asks how the point moves, df/dp and dx/dp of each exact parameter.
    const moves: usize = if (row.alternating == null) 0 else exact;
    const planes = try gpa.alloc(f64, (1 + 2 * moves) * n);
    defer gpa.free(planes);
    const adjoint = planes[0..n];
    var changed: small_signal.changed.Changed = try .init(gpa, circuit, context.layout, row.devices);
    defer changed.deinit(gpa);
    const at: small_signal.changed.At = .{ .stage = &linearized.stage, .x = linearized.x, .pool = context.pool, .width = context.width, .site = site };
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, 1);

    linearized.evaluate(circuit, context.layout, system, context.pool, context.width, site);
    const factored = probe.begin(site.io, site.ledger);
    const pairs = try sparse_lu.factor(context.linear.member.sparse_lu.symbolic, &numeric, linearized.conductance(), .of(context.accuracy), gpa, context.pool, context.width);
    probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
    // Beside nodes that only capacitors hold, or a loop of coils, `G` has no factor, or one of its rounding.
    const record = outcome.continuation[rested.index()];
    var resting: operating_point.Resting = undefined;
    const has_loop = record.loop != std.math.maxInt(u32);
    const afloat = (numeric.singular[0] or record.adrift or record.stray != null or has_loop) and try resting.init(gpa, context, linearized, 0, has_loop);
    defer if (afloat) resting.deinit(gpa);
    if (numeric.singular[0] and !afloat) return false;
    // ponytail: the alternating response beside an island ends without an answer; it wants dx/dp by the island's charge as well.
    if (afloat and row.alternating != null) return false;

    const solved = probe.begin(site.io, site.ledger);
    @memset(adjoint, 0);
    adjoint[row.output.index()] = 1;
    if (row.against != .none) adjoint[row.against.index()] = -1;
    const held = try gpa.alloc(f64, if (afloat) n else 0);
    defer gpa.free(held);
    var by_charge = false;
    if (afloat) {
        resting.solveTransposed(context, adjoint);
        by_charge = resting.charges(adjoint, held);
        if (system.summed) |*rows| for ([_][]f64{ adjoint, held }) |by| rows.wires.spread(by, 1);
    } else {
        sparse_lu.solveTransposed(&numeric, adjoint, context.pool, context.width);
        if (system.summed) |*rows| rows.wires.spread(adjoint, 1);
    }
    var solves: u64 = 1;
    for (0..moves) |index| {
        const slope = planes[(1 + 2 * index) * n ..][0..n];
        const move = planes[(2 + 2 * index) * n ..][0..n];
        parameters.residualSlope(circuit, parameters.at(circuit, row.devices, @intCast(index)), point, slope);
        for (move, slope) |*value, s| value.* = -s;
        sparse_lu.solve(&numeric, move, context.pool, context.width);
        solves += 1;
    }
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, solves);

    if (row.alternating) |alternating| return try respond(T, gpa, context, row, alternating, point, outcome, rested, planes[n..], &changed, at, &numeric, out);
    const published = probe.begin(site.io, site.ledger);
    try out.ensureUnusedCapacity(gpa, total);
    // One after the other on purpose: 10 ns an element, 0.7 ms of the 55 that a ladder of 100,000 takes, and to wake others costs as much.
    for (0..exact) |index| {
        // A linear capacitor's charge at the point, which began without any, counts where an island's level hangs on it.
        out.appendAssumeCapacity(-parameters.slopeAlong(circuit, parameters.at(circuit, row.devices, @intCast(index)), point, adjoint, if (by_charge) held else null));
    }
    for (exact..total) |index| {
        const parameter = parameters.at(circuit, row.devices, @intCast(index));
        // ponytail: what a device's parameter does to its charge is not differenced, so a level that hangs on it has no answer.
        if (by_charge and device.layoutOf(device.kindOf(circuit.batches[parameter.batch])).site_count > 0) {
            out.clearRetainingCapacity();
            return false;
        }
        out.appendAssumeCapacity(-changed.slopeAlong(changed.difference(at, parameter), parameter, adjoint, 0, 1));
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, total) * @sizeOf(f64));
    return true;
}

/// The AC part of `one`: the moved points' `G` and `C`, then per frequency
/// the response, the adjoint and each parameter's derivative, appended to
/// `out` as rows. `slopes` holds `df/dp` and `dx/dp` of each exact
/// parameter, whose `G` and `C` its point alone moves, a lane a side.
fn respond(comptime T: type, gpa: Allocator, context: Context(T), row: Params, alternating: Alternating, point: []const f64, outcome: registry.analysis.Outcome, rested: core.QueryId, slopes: []const f64, changed: *small_signal.changed.Changed, at: small_signal.changed.At, static: *sparse_lu.Numeric, out: *std.ArrayList(f64)) Allocator.Error!bool {
    const site = context.site;
    const circuit = context.circuit;
    const system = context.system;
    const n: usize = system.unknown_count;
    const exact = parameters.exactCount(circuit);
    const total = parameters.count(circuit, row.devices);
    const frequencies = alternating.sweep.count();
    assert(alternating.source.index() < system.source_rows.len);

    // The operating point, then each exact parameter's point moved by +h dx/dp and -h dx/dp.
    const gathered = probe.begin(site.io, site.ledger);
    const moved_count: u32 = 1 + 2 * exact;
    var moved: small_signal.Linearized(T) = try .init(gpa, circuit, context.layout, system, moved_count);
    defer moved.deinit(gpa);
    moved.stage.leaveRest(circuit, context.layout);
    const steps = try gpa.alloc(f64, exact);
    defer gpa.free(steps);
    const shifted = try gpa.alloc(f64, n);
    defer gpa.free(shifted);
    moved.set(0, point);
    for (0..moved_count) |lane| outcome.remind(&moved.stage, lane, rested);
    for (0..exact) |index| {
        const size = @abs(valueOf(circuit, parameters.at(circuit, row.devices, @intCast(index))));
        steps[index] = relative_step * (if (size > 0) size else 1);
        const direction = slopes[(2 * index + 1) * n ..][0..n];
        for ([_]f64{ 1, -1 }, 0..) |sign, side| {
            for (shifted, point, direction) |*value, x, d| value.* = x + sign * steps[index] * d;
            moved.set(1 + 2 * index + side, shifted);
        }
    }
    const response = try sparse_lu.allocatePlane(gpa, .complex, 2 * n * frequencies);
    defer sparse_lu.freePlane(gpa, response);
    const scratch = try gpa.alloc(f64, 6 * n);
    defer gpa.free(scratch);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, moved_count);

    moved.evaluate(circuit, context.layout, system, context.pool, context.width, site);

    var factors: small_signal.Factors = undefined;
    try factors.init(gpa, context, moved, 0, alternating.sweep);
    defer factors.deinit(gpa);

    const assembled = probe.begin(site.io, site.ledger);
    @memset(response.re, 0);
    @memset(response.im, 0);
    const forward: sparse_lu.Split([]f64) = .{ .re = response.re[0 .. n * frequencies], .im = response.im[0 .. n * frequencies] };
    const adjoint: sparse_lu.Split([]f64) = .{ .re = response.re[n * frequencies ..], .im = response.im[n * frequencies ..] };
    for (0..frequencies) |lane| {
        forward.re[laneIndex(system.source_rows[alternating.source.index()], lane, frequencies)] = 1;
        adjoint.re[laneIndex(row.output.index(), lane, frequencies)] = 1;
        if (row.against != .none) adjoint.re[laneIndex(row.against.index(), lane, frequencies)] = -1;
    }
    probe.end(assembled, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, n) * frequencies);

    const solved = probe.begin(site.io, site.ledger);
    sparse_lu.solve(&factors.numeric, forward, context.pool, context.width);
    sparse_lu.solveTransposed(&factors.numeric, adjoint, context.pool, context.width);
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, 2 * @as(u64, frequencies));

    // Per frequency and parameter: -y . (dY/dp X), dY/dp the parameter's own
    // stamp plus the difference of the moved points' G + jwC.
    const published = probe.begin(site.io, site.ledger);
    const phasor = [2][]f64{ scratch[0..n], scratch[n .. 2 * n] };
    const own = [2][]f64{ scratch[2 * n .. 3 * n], scratch[3 * n .. 4 * n] };
    const shift = [2][]f64{ scratch[4 * n .. 5 * n], scratch[5 * n .. 6 * n] };
    const conductance = moved.conductance();
    const capacitance = moved.capacitance();
    const pattern = system.conductance.pattern;
    const stride = 2 * (1 + @as(usize, total));
    const before = out.items.len;
    try out.ensureUnusedCapacity(gpa, stride * frequencies);
    var factored_all = true;
    for (0..frequencies) |lane| {
        out.appendSliceAssumeCapacity(&.{ factors.hertz[lane], 0 });
        for (0..n) |unknown| {
            phasor[0][unknown] = forward.re[laneIndex(unknown, lane, frequencies)];
            phasor[1][unknown] = forward.im[laneIndex(unknown, lane, frequencies)];
        }
        for (0..exact) |index| {
            parameters.admittanceSlope(circuit, parameters.at(circuit, row.devices, @intCast(index)), factors.omega[lane], .{ phasor[0], phasor[1] }, own);
            // (G+ - G-) / 2h X and w (C+ - C-) / 2h X, slot by slot.
            for (shift) |part| @memset(part, 0);
            const plus = 1 + 2 * index;
            const minus = plus + 1;
            const scale = 1 / (2 * steps[index]);
            for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                const g = (conductance[laneIndex(slot, plus, moved_count)] - conductance[laneIndex(slot, minus, moved_count)]) * scale;
                const r = pattern.row_of[slot].index();
                shift[0][r] += g * phasor[0][column];
                shift[1][r] += g * phasor[1][column];
            };
            const reactive_pattern = system.capacitance.pattern;
            for (0..n) |column| for (reactive_pattern.column_starts[column]..reactive_pattern.column_starts[column + 1]) |slot| {
                const c = (capacitance[laneIndex(slot, plus, moved_count)] - capacitance[laneIndex(slot, minus, moved_count)]) * scale * factors.omega[lane];
                const r = reactive_pattern.row_of[slot].index();
                shift[0][r] -= c * phasor[1][column];
                shift[1][r] += c * phasor[0][column];
            };
            var re: f64 = 0;
            var im: f64 = 0;
            for (0..n) |unknown| {
                const y_re = adjoint.re[laneIndex(unknown, lane, frequencies)];
                const y_im = adjoint.im[laneIndex(unknown, lane, frequencies)];
                const v_re = own[0][unknown] + shift[0][unknown];
                const v_im = own[1][unknown] + shift[1][unknown];
                re += y_re * v_re - y_im * v_im;
                im += y_re * v_im + y_im * v_re;
            }
            out.appendSliceAssumeCapacity(&.{ -re, -im });
        }
        out.appendNTimesAssumeCapacity(0, 2 * @as(usize, total - exact));
        factored_all = factored_all and !factors.numeric.singular[lane];
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, frequencies) * exact * 2 * @sizeOf(f64));
    if (total > exact) try respondDevices(T, gpa, context, changed, at, static, .{ .omega = factors.omega, .response = .{ .re = forward.re, .im = forward.im }, .adjoint = .{ .re = adjoint.re, .im = adjoint.im } }, out.items[before..], stride, 2 * (1 + @as(usize, exact)));
    return factored_all;
}

/// The device parameters' complex derivatives per frequency, into their
/// columns of `rows`, `stride` reals a frequency, the first at `first`. With
/// `m = Y . (G + j w C) X` at the response `X` and the adjoint `Y`, `d X_out /
/// dp = -dm/dp - dm/dx . dx/dp`, and `dx/dp = -G^-1 df/dp`: so per frequency
/// one gradient `dm/dx` and one transposed solve of it on `static`, the
/// factor of `G`, and then every parameter needs its own devices alone.
fn respondDevices(comptime T: type, gpa: Allocator, context: Context(T), changed: *small_signal.changed.Changed, at: small_signal.changed.At, static: *sparse_lu.Numeric, phasors: bilinear.Phasors, rows: []f64, stride: usize, first: usize) Allocator.Error!void {
    const circuit = context.circuit;
    const site = context.site;
    const n: usize = context.system.unknown_count;
    const frequencies = phasors.omega.len;
    const planes = try gpa.alloc(f64, (2 * frequencies + 1) * n);
    defer gpa.free(planes);
    const turned = [2][]f64{ planes[0 .. n * frequencies], planes[n * frequencies ..][0 .. n * frequencies] };
    const column = planes[2 * n * frequencies ..];
    try bilinear.gradient(gpa, circuit, context.layout, at, phasors, turned);
    const solved = probe.begin(site.io, site.ledger);
    for (turned) |part| for (0..frequencies) |lane| {
        for (column, 0..) |*value, unknown| value.* = part[laneIndex(unknown, lane, frequencies)];
        sparse_lu.solveTransposed(static, column, context.pool, context.width);
        for (column, 0..) |value, unknown| part[laneIndex(unknown, lane, frequencies)] = value;
    };
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, 2 * frequencies);

    var devices: usize = 0;
    for (circuit.batches) |batch| devices = @max(devices, batch.instance_count);
    const products = try gpa.alloc([2]f64, devices * frequencies);
    defer gpa.free(products);
    const exact = parameters.exactCount(circuit);
    for (exact..parameters.count(circuit, changed.named)) |index| {
        const parameter = parameters.at(circuit, changed.named, @intCast(index));
        const differences = changed.difference(at, parameter);
        const published = probe.begin(site.io, site.ledger);
        const from, const end = changed.instances(parameter);
        const own = products[0 .. (end - from) * frequencies];
        bilinear.admittance(circuit, context.layout, parameter.batch, from, end, differences, phasors, own);
        for (0..frequencies) |lane| {
            const out = rows[lane * stride + first + 2 * (index - exact) ..][0..2];
            for (out, turned) |*value, part| value.* = changed.slopeAlong(differences, parameter, part, lane, frequencies);
            for (0..end - from) |instance| for (out, own[instance * frequencies + lane]) |*value, part| {
                value.* -= part;
            };
        }
        probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, frequencies) * 2 * @sizeOf(f64));
    }
}

/// The value of an exact parameter in the circuit, in its units. A step
/// is a millionth of it, or a millionth of one unit for a parameter at zero.
fn valueOf(circuit: *const Circuit, parameter: parameters.Parameter) f64 {
    return switch (parameter.kind) {
        .source => circuit.voltage_sources.volts[parameter.row],
        .resistor => 1 / circuit.resistors.siemens[parameter.row],
        .grounded_capacitor => circuit.grounded_capacitors.farads[parameter.row],
        .coupling_capacitor => circuit.coupling_capacitors.farads[parameter.row],
        .instance_field, .card_field, .named => unreachable, // a device's, which steps by `changed.stepOf`
    };
}
