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
//! - `pub const name`, `pub const requires`, `pub const default_technique`, `pub const forms_lane_batches`, `pub const family`
//! - `pub const iterations_estimate`: no Newton iteration.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Alternating = struct`: the AC response a sensitivity is of.
//! - `pub const Params = struct`: one sensitivity analysis.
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
const parameters = small_signal.parameters;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "sens";

/// R2 and R5 (the adjoint), and R6 for the AC response: A05's box for
/// sensitivities, which also needs `df/dp` from each device (checked per
/// parameter, not as a code).
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .adjoint_solves, .complex_solves });

/// The formulation a sensitivity is written in unless the plan says otherwise.
pub const default_technique = .charge_flux_mna;

/// Sensitivities of one circuit are independent.
pub const forms_lane_batches = true;

/// The lane family the planner prices a batch as.
pub const family = .operating_point;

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

/// One sensitivity analysis.
pub const Params = struct {
    /// The row of the session's `op` table it linearises at.
    operating_point: u32 = 0,
    /// The output: a node voltage or a branch current.
    output: core.UnknownId,
    /// The AC response's sensitivities instead of the DC output's; null for DC.
    alternating: ?Alternating = null,
    /// The production models' parameters asked for, by name, after the linear
    /// elements' and the hand-written models' fields, which are all given. One
    /// that has no derivative refuses the row before it runs (`small_signal.changed.faultOf`).
    devices: []const parameters.Named = &.{},
};

/// The response and the adjoint per frequency, `omega` in radians a second,
/// `[laneIndex(unknown, frequency, omega.len)]`.
const Phasors = struct { omega: []const f64, response: sparse_lu.Split([]f64), adjoint: sparse_lu.Split([]f64) };

/// The relative step of the central difference that moves the devices'
/// Jacobians along `dx/dp`: a millionth of the parameter, where the
/// difference's truncation and rounding errors are both near 1e-10 of it.
const relative_step = 1e-6;

/// The farthest one step of a device's parameter carries an unknown: 0.1 mV,
/// 1/250 of `kT/q`, whose fourth power is under 1e-9.
const reach_max = 1e-4;

/// What a sensitivity publishes: one derivative per parameter of the circuit (and the frequency for AC).
pub fn schema(circuit: *const Circuit) core.QuerySchema {
    return .{ .kind = .sens, .columns = 1 + parameters.count(circuit, &.{}), .portless = false, .plotname = "Sensitivity Analysis" };
}

/// A sensitivity needs its operating point first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "op", "", "", "" }, .params = .{ params.operating_point, 0, 0, 0 }, .count = 1 };
}

/// One evaluation of every instance, and four per device parameter of its own
/// devices, here counted as one; for AC one more, two per exact parameter and
/// four per device parameter, of every instance.
pub fn evaluations(params: Params, circuit: *const Circuit) u64 {
    var instances: u64 = 0;
    for (circuit.batches) |batch| instances += batch.instance_count;
    const exact: u64 = parameters.exactCount(circuit);
    const devices = parameters.count(circuit, params.devices) - exact;
    const direct_part = instances + small_signal.changed.offsets.len * devices;
    if (params.alternating == null) return direct_part;
    return direct_part + instances * (1 + 2 * exact + small_signal.changed.offsets.len * devices);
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

/// Runs one lane batch of sensitivities on `technique`, one lane at a time
/// (each lane's factors are its own): lane `l` is session row
/// `lanes.rows[l]` at its row of `table`. Writes into that row's waveform,
/// for DC, one point: the derivative of the output by every parameter in
/// `parameters.at` order; for AC, per frequency, the frequency and the
/// complex derivative by every parameter. Allocates its planes from `gpa` and frees them
/// before it returns. Errors: `OutOfMemory`. Asserts a sparse factor and
/// outputs and sources of the circuit.
pub fn run(
    comptime technique: techniques.Tag,
    gpa: Allocator,
    context: Context(techniques.Module(technique)),
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) Allocator.Error!void {
    const T = techniques.Module(technique);
    assert(outcome.waveforms.len == outcome.converged.len);
    for (lanes.rows, 0..) |session_row, lane| {
        const row = table[lanes.parameterRow(lane)];
        const point = outcome.values[lanes.prerequisite(lane, 0).index() * context.system.unknown_count ..][0..context.system.unknown_count];
        const waveform = &outcome.waveforms[session_row.index()];
        outcome.converged[session_row.index()] = try one(T, gpa, context, row, point, &waveform.points);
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
    const stride = if (params.alternating == null) varnames.len else 2 * varnames.len;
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
fn one(comptime T: type, gpa: Allocator, context: Context(T), row: Params, point: []const f64, out: *std.ArrayList(f64)) Allocator.Error!bool {
    const site = context.site;
    const circuit = context.circuit;
    const system = context.system;
    const n: usize = system.unknown_count;
    // The exact parameters are the first of the list (`parameters.at`).
    const exact = parameters.exactCount(circuit);
    const total = parameters.count(circuit, row.devices);
    assert(row.output.index() < n);

    // DC: G at the point, the adjoint, df/dp and dx/dp of each exact parameter.
    const gathered = probe.begin(site.io);
    var linearized: small_signal.Linearized(T) = try .init(gpa, circuit, context.layout, system, 1);
    defer linearized.deinit(gpa);
    linearized.set(0, point);
    var numeric: sparse_lu.Numeric = try .init(gpa, 1);
    defer numeric.deinit(gpa);
    // Per exact parameter: df/dp, then dx/dp; and the adjoint.
    const planes = try gpa.alloc(f64, (2 * @as(usize, exact) + 1) * n);
    defer gpa.free(planes);
    const adjoint = planes[2 * @as(usize, exact) * n ..];
    var changed: small_signal.changed.Changed = try .init(gpa, circuit, context.layout, row.devices);
    defer changed.deinit(gpa);
    const at: small_signal.changed.At = .{ .stage = &linearized.stage, .x = linearized.x, .pool = context.pool, .width = context.width, .site = site };
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, 1);

    linearized.evaluate(circuit, context.layout, system, context.pool, context.width, site);
    const factored = probe.begin(site.io);
    const pairs = try sparse_lu.factor(context.linear.member.sparse_lu.symbolic, &numeric, linearized.conductance(), .of(context.accuracy), gpa, context.pool, context.width);
    probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
    if (numeric.singular[0]) return false;

    const solved = probe.begin(site.io);
    @memset(adjoint, 0);
    adjoint[row.output.index()] = 1;
    sparse_lu.solveTransposed(&numeric, adjoint, context.pool, context.width);
    var solves: u64 = 1;
    for (0..exact) |index| {
        const slope = planes[2 * index * n ..][0..n];
        const move = planes[(2 * index + 1) * n ..][0..n];
        parameters.residualSlope(circuit, parameters.at(circuit, row.devices, @intCast(index)), point, slope);
        if (row.alternating == null) continue;
        for (move, slope) |*value, s| value.* = -s;
        sparse_lu.solve(&numeric, move, context.pool, context.width);
        solves += 1;
    }
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, solves);

    if (row.alternating) |alternating| return try respond(T, gpa, context, row, alternating, point, planes[0 .. 2 * @as(usize, exact) * n], &changed, at, &numeric, out);
    const published = probe.begin(site.io);
    try out.ensureUnusedCapacity(gpa, total);
    for (0..exact) |index| {
        var sum: f64 = 0;
        for (adjoint, planes[2 * index * n ..][0..n]) |l, s| sum += l * s;
        out.appendAssumeCapacity(-sum);
    }
    for (exact..total) |index| out.appendAssumeCapacity(-changed.slopeAlong(at, parameters.at(circuit, row.devices, @intCast(index)), adjoint));
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, total) * @sizeOf(f64));
    return true;
}

/// The AC part of `one`: the moved points' `G` and `C`, then per frequency
/// the response, the adjoint and each parameter's derivative, appended to
/// `out` as rows. `slopes` holds `df/dp` and `dx/dp` of each exact
/// parameter, whose `G` and `C` its point alone moves, a lane a side.
fn respond(comptime T: type, gpa: Allocator, context: Context(T), row: Params, alternating: Alternating, point: []const f64, slopes: []const f64, changed: *small_signal.changed.Changed, at: small_signal.changed.At, static: *sparse_lu.Numeric, out: *std.ArrayList(f64)) Allocator.Error!bool {
    const site = context.site;
    const circuit = context.circuit;
    const system = context.system;
    const n: usize = system.unknown_count;
    const exact = parameters.exactCount(circuit);
    const total = parameters.count(circuit, row.devices);
    const frequencies = alternating.sweep.count();
    const slots: usize = system.conductance.pattern.slotCount();
    assert(alternating.source.index() < system.source_rows.len);

    // The operating point, then each exact parameter's point moved by +h dx/dp and -h dx/dp.
    const gathered = probe.begin(site.io);
    const moved_count: u32 = 1 + 2 * exact;
    var moved: small_signal.Linearized(T) = try .init(gpa, circuit, context.layout, system, moved_count);
    defer moved.deinit(gpa);
    const steps = try gpa.alloc(f64, exact);
    defer gpa.free(steps);
    const shifted = try gpa.alloc(f64, n);
    defer gpa.free(shifted);
    moved.set(0, point);
    for (0..exact) |index| {
        const size = @abs(valueOf(circuit, parameters.at(circuit, row.devices, @intCast(index))));
        steps[index] = relative_step * (if (size > 0) size else 1);
        const direction = slopes[(2 * index + 1) * n ..][0..n];
        for ([_]f64{ 1, -1 }, 0..) |sign, side| {
            for (shifted, point, direction) |*value, x, d| value.* = x + sign * steps[index] * d;
            moved.set(1 + 2 * index + side, shifted);
        }
    }
    const omega = try gpa.alloc(f64, 2 * @as(usize, frequencies));
    defer gpa.free(omega);
    const point_of_lane = try gpa.alloc(u32, frequencies);
    defer gpa.free(point_of_lane);
    @memset(point_of_lane, 0);
    for (0..frequencies) |index| omega[index] = 2 * std.math.pi * alternating.sweep.frequency(@intCast(index));
    const values = try sparse_lu.allocatePlane(gpa, .complex, slots * frequencies);
    defer sparse_lu.freePlane(gpa, values);
    const response = try sparse_lu.allocatePlane(gpa, .complex, 2 * n * frequencies);
    defer sparse_lu.freePlane(gpa, response);
    var numeric: sparse_lu.ComplexNumeric = try .init(gpa, frequencies);
    defer numeric.deinit(gpa);
    const scratch = try gpa.alloc(f64, 6 * n);
    defer gpa.free(scratch);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, moved_count);

    moved.evaluate(circuit, context.layout, system, context.pool, context.width, site);

    const assembled = probe.begin(site.io);
    small_signal.admittance.fill(.{
        .point_count = moved_count,
        .conductance_slots = @intCast(slots),
        .conductance = moved.conductance(),
        .capacitance = moved.capacitance(),
        .capacitance_slots = system.capacitance_slots,
    }, point_of_lane, omega[0..frequencies], values);
    @memset(response.re, 0);
    @memset(response.im, 0);
    const forward: sparse_lu.Split([]f64) = .{ .re = response.re[0 .. n * frequencies], .im = response.im[0 .. n * frequencies] };
    const adjoint: sparse_lu.Split([]f64) = .{ .re = response.re[n * frequencies ..], .im = response.im[n * frequencies ..] };
    for (0..frequencies) |lane| {
        forward.re[laneIndex(system.source_rows[alternating.source.index()], lane, frequencies)] = 1;
        adjoint.re[laneIndex(row.output.index(), lane, frequencies)] = 1;
    }
    probe.end(assembled, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, slots + n) * frequencies);

    const factored = probe.begin(site.io);
    var order: small_signal.Order = try .init(gpa, context.linear.member.sparse_lu.symbolic, moved.conductance(), 0, moved_count, context.accuracy, context.pool);
    defer order.deinit(gpa);
    const pairs = try sparse_lu.factor(order.symbolic(), &numeric, .{ .re = values.re, .im = values.im }, .of(context.accuracy), gpa, context.pool, context.width);
    probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);

    const solved = probe.begin(site.io);
    sparse_lu.solve(&numeric, forward, context.pool, context.width);
    sparse_lu.solveTransposed(&numeric, adjoint, context.pool, context.width);
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, 2 * @as(u64, frequencies));

    // Per frequency and parameter: -y . (dY/dp X), dY/dp the parameter's own
    // stamp plus the difference of the moved points' G + jwC.
    const published = probe.begin(site.io);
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
        out.appendSliceAssumeCapacity(&.{ alternating.sweep.frequency(@intCast(lane)), 0 });
        for (0..n) |unknown| {
            phasor[0][unknown] = forward.re[laneIndex(unknown, lane, frequencies)];
            phasor[1][unknown] = forward.im[laneIndex(unknown, lane, frequencies)];
        }
        for (0..exact) |index| {
            parameters.admittanceSlope(circuit, parameters.at(circuit, row.devices, @intCast(index)), omega[lane], .{ phasor[0], phasor[1] }, own);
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
                const c = (capacitance[laneIndex(slot, plus, moved_count)] - capacitance[laneIndex(slot, minus, moved_count)]) * scale * omega[lane];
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
        factored_all = factored_all and !numeric.singular[lane];
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, frequencies) * exact * 2 * @sizeOf(f64));
    if (total > exact) try respondDevices(T, gpa, context, changed, at, static, .{ .omega = omega[0..frequencies], .response = forward, .adjoint = adjoint }, out.items[before..], stride, 2 * (1 + @as(usize, exact)));
    return factored_all;
}

/// The device parameters' complex derivatives per frequency, into their
/// columns of `rows`, `stride` reals a frequency, the first at `first`. One
/// parameter at a time, so that what is held is of one: its operating point's
/// move through `static`, the factor of `G`; then `dG/dp` and `dC/dp` along
/// it, at the four points of `changed.offsets` through one lane; then `-y .
/// (dG/dp + j w dC/dp) X`, slot by slot.
fn respondDevices(comptime T: type, gpa: Allocator, context: Context(T), changed: *small_signal.changed.Changed, at: small_signal.changed.At, static: *sparse_lu.Numeric, planes: Phasors, rows: []f64, stride: usize, first: usize) Allocator.Error!void {
    const circuit = context.circuit;
    const system = context.system;
    const site = context.site;
    const n: usize = system.unknown_count;
    const patterns = .{ system.conductance.pattern, system.capacitance.pattern };
    const slots: usize = patterns[0].slotCount();
    var moved: small_signal.Linearized(T) = try .init(gpa, circuit, context.layout, system, 1);
    defer moved.deinit(gpa);
    const scratch = try gpa.alloc(f64, 2 * n + slots + patterns[1].slotCount());
    defer gpa.free(scratch);
    const direction = scratch[0..n];
    const point = scratch[n .. 2 * n];
    const turns = .{ scratch[2 * n ..][0..slots], scratch[2 * n + slots ..] };
    const exact = parameters.exactCount(circuit);
    for (exact..parameters.count(circuit, changed.named)) |index| {
        const parameter = parameters.at(circuit, changed.named, @intCast(index));
        @memset(scratch, 0);
        changed.slope(at, parameter, direction);
        for (direction) |*value| value.* = -value.*;
        const solved = probe.begin(site.io);
        sparse_lu.solve(static, direction, context.pool, context.width);
        probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, 1);
        // A step that carries the point no farther than `reach_max`: a field at zero names no size of its own.
        var reach: f64 = 0;
        for (direction) |value| reach = @max(reach, @abs(value));
        const own_step = small_signal.changed.stepOf(circuit, changed.named, parameter) catch unreachable;
        const step = if (reach * own_step > reach_max) reach_max / reach else own_step;

        const from, const end = changed.instances(parameter);
        const alone = parameter.kind == .named and changed.named[parameter.row].instance != null;
        for (small_signal.changed.offsets, small_signal.changed.weights) |offset, weight| {
            for (point, at.x[0..n], direction) |*value, x, d| value.* = x + offset * step * d;
            moved.set(0, point);
            if (alone) moved.evaluate(circuit, context.layout, system, context.pool, context.width, site);
            changed.move(&moved.stage, parameter, offset * step);
            if (alone) moved.reevaluate(&changed.circuit, context.layout, system, parameter.batch, from, end, context.pool, context.width, site) else moved.evaluate(&changed.circuit, context.layout, system, context.pool, context.width, site);
            changed.restore(&moved.stage, parameter);
            for (turns[0], moved.conductance()) |*sum, value| sum.* += weight / step * value;
            for (turns[1], moved.capacitance()) |*sum, value| sum.* += weight / step * value;
        }

        const published = probe.begin(site.io);
        const frequencies = planes.omega.len;
        for (planes.omega, 0..) |omega, lane| {
            var sums: [2][2]f64 = .{ .{ 0, 0 }, .{ 0, 0 } };
            inline for (patterns, turns, &sums) |pattern, turn, *sum| {
                for (0..n) |column| {
                    const x_re = planes.response.re[laneIndex(column, lane, frequencies)];
                    const x_im = planes.response.im[laneIndex(column, lane, frequencies)];
                    for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                        const r = laneIndex(pattern.row_of[slot].index(), lane, frequencies);
                        sum[0] += turn[slot] * (planes.adjoint.re[r] * x_re - planes.adjoint.im[r] * x_im);
                        sum[1] += turn[slot] * (planes.adjoint.re[r] * x_im + planes.adjoint.im[r] * x_re);
                    }
                }
            }
            rows[lane * stride + first + 2 * (index - exact) ..][0..2].* = .{ -(sums[0][0] - omega * sums[1][1]), -(sums[0][1] + omega * sums[1][0]) };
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
