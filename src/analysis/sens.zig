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
//! declares no second derivative. Only the linear elements' values have a
//! derivative (`small_signal.parameters`); every device field is listed
//! with none, its value NaN. The batch's spine: its lanes gathered
//! (`schedule`); `G` and `C` at the operating points and at the moved
//! points (`evaluate`, `stamp_linear`, `assemble`); the factors (`factor`);
//! the solves (`solve`); the parameters' slopes and the dot products, and
//! the rows (`output`).
//! Cites: circuit-sim-by-hand `analyses/05-noise-and-sensitivity-adjoint.md`
//! sections 1 and 3 (the adjoint, one solve per output; DC and AC
//! sensitivities; `df/dp` from each device); Director and Rohrer 1969
//! through that file; build brief 4.5.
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
const Segment = small_signal.segments.Segment;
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
};

/// What a segment's response and adjoint become in the sweep's rows: per
/// frequency the frequency, zero, then each parameter's derivative
/// `-y . (dY/dp X)`, `dY/dp` its own stamp plus the difference of the moved
/// points' `G + jwC`; NaN for an undeclared one.
const Derivatives = struct {
    circuit: *const Circuit,
    sweep: small_signal.Sweep,
    omega: []const f64,
    /// Per declared parameter, its step.
    steps: []const f64,
    /// `G` and `C` at the operating point, then at each parameter's two moved points.
    conductance: Moved,
    capacitance: Moved,
    points: []f64,
    stride: usize,

    const Moved = struct {
        pattern: core.pattern.Pattern,
        values: []const f64,

        /// Adds `scale (M+ - M-) x` of parameter `index` to `out`, turned by
        /// `j` when `turned` (a capacitance), where M+ and M- are the matrix
        /// at the parameter's two moved points.
        fn addDifference(moved: Moved, comptime turned: bool, index: usize, declared: usize, scale: [2]f64, x: [2][]const f64, out: [2][]f64) void {
            const plus = 1 + 2 * index;
            const count = 1 + 2 * declared;
            for (0..x[0].len) |column| for (moved.pattern.column_starts[column]..moved.pattern.column_starts[column + 1]) |slot| {
                const difference = (moved.values[laneIndex(slot, plus, count)] - moved.values[laneIndex(slot, plus + 1, count)]) * scale[0];
                const row = moved.pattern.row_of[slot].index();
                if (turned) {
                    const c = difference * scale[1];
                    out[0][row] -= c * x[1][column];
                    out[1][row] += c * x[0][column];
                } else {
                    out[0][row] += difference * x[0][column];
                    out[1][row] += difference * x[1][column];
                }
            };
        }
    };

    fn publish(derivatives: Derivatives, segment: Segment) void {
        const n = segment.unknowns;
        const scratch = segment.scratch;
        const phasor = [2][]f64{ scratch[0..n], scratch[n .. 2 * n] };
        const adjoint = [2][]f64{ scratch[2 * n .. 3 * n], scratch[3 * n .. 4 * n] };
        const own = [2][]f64{ scratch[4 * n .. 5 * n], scratch[5 * n .. 6 * n] };
        const shift = [2][]f64{ scratch[6 * n .. 7 * n], scratch[7 * n .. 8 * n] };
        for (0..segment.count) |lane| {
            const frequency = segment.first + lane;
            const w = derivatives.omega[frequency];
            const out = derivatives.points[frequency * derivatives.stride ..][0..derivatives.stride];
            @memset(out, std.math.nan(f64));
            out[0..2].* = .{ derivatives.sweep.frequency(@intCast(frequency)), 0 };
            for (0..n) |unknown| {
                const at = laneIndex(unknown, lane, segment.lanes);
                phasor[0][unknown] = segment.solution(0).re[at];
                phasor[1][unknown] = segment.solution(0).im[at];
                adjoint[0][unknown] = segment.solution(1).re[at];
                adjoint[1][unknown] = segment.solution(1).im[at];
            }
            for (derivatives.steps, 0..) |step, index| {
                parameters.admittanceSlope(derivatives.circuit, parameters.at(derivatives.circuit, @intCast(index)), w, .{ phasor[0], phasor[1] }, own);
                // (G+ - G-) / 2h X and w (C+ - C-) / 2h X, slot by slot.
                for (shift) |part| @memset(part, 0);
                const scale = [2]f64{ 1 / (2 * step), w };
                derivatives.conductance.addDifference(false, index, derivatives.steps.len, scale, .{ phasor[0], phasor[1] }, shift);
                derivatives.capacitance.addDifference(true, index, derivatives.steps.len, scale, .{ phasor[0], phasor[1] }, shift);
                var re: f64 = 0;
                var im: f64 = 0;
                for (adjoint[0], adjoint[1], own[0], own[1], shift[0], shift[1]) |y_re, y_im, own_re, own_im, shift_re, shift_im| {
                    const v_re = own_re + shift_re;
                    const v_im = own_im + shift_im;
                    re += y_re * v_re - y_im * v_im;
                    im += y_re * v_im + y_im * v_re;
                }
                out[2 + 2 * index ..][0..2].* = .{ -re, -im };
            }
        }
    }
};

/// The relative step of the central difference that moves the devices'
/// Jacobians along `dx/dp`: a millionth of the parameter, where the
/// difference's truncation and rounding errors are both near 1e-10 of it.
const relative_step = 1e-6;

/// What a sensitivity publishes: one derivative per parameter of the circuit (and the frequency for AC).
pub fn schema(circuit: *const Circuit) core.QuerySchema {
    return .{ .kind = .sens, .columns = 1 + parameters.count(circuit), .portless = false, .plotname = "Sensitivity Analysis" };
}

/// A sensitivity needs its operating point first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "op", "", "", "" }, .params = .{ params.operating_point, 0, 0, 0 }, .count = 1 };
}

/// One evaluation of every instance, and two per declared parameter for AC.
pub fn evaluations(params: Params, circuit: *const Circuit) u64 {
    var instances: u64 = 0;
    for (circuit.batches) |batch| instances += batch.instance_count;
    return if (params.alternating == null) instances else instances * (1 + 2 * @as(u64, parameters.declaredCount(circuit)));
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
/// complex derivative by every parameter. A parameter without a
/// derivative is NaN. Allocates its planes from `gpa` and frees them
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
    const total = parameters.count(circuit);
    const scale: usize = if (params.alternating == null) 0 else 1;
    const varnames = try arena.alloc([]const u8, scale + total);
    if (scale == 1) varnames[0] = "frequency";
    for (varnames[scale..], 0..) |*varname, index| varname.* = try parameters.name(arena, circuit, parameters.at(circuit, @intCast(index)));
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
    // The declared parameters are the first of the list (`parameters.at`).
    const declared = parameters.declaredCount(circuit);
    const undeclared = parameters.count(circuit) - declared;
    assert(row.output.index() < n);

    // DC: G at the point, the adjoint, df/dp and dx/dp of each declared parameter.
    const gathered = probe.begin(site.io);
    var linearized: small_signal.Linearized(T) = try .init(gpa, circuit, context.layout, system, 1);
    defer linearized.deinit(gpa);
    linearized.set(0, point);
    var numeric: sparse_lu.Numeric = try .init(gpa, 1);
    defer numeric.deinit(gpa);
    // Per declared parameter: df/dp, then dx/dp; and the adjoint.
    const planes = try gpa.alloc(f64, (2 * @as(usize, declared) + 1) * n);
    defer gpa.free(planes);
    const adjoint = planes[2 * @as(usize, declared) * n ..];
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, 1);

    linearized.evaluate(circuit, context.layout, system, context.pool, context.width, site);
    const factored = probe.begin(site.io);
    const pairs = try sparse_lu.factor(context.linear.sparse_lu.symbolic, &numeric, linearized.conductance(), .of(context.accuracy), gpa, context.pool, context.width);
    probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
    if (numeric.singular[0]) return false;

    const solved = probe.begin(site.io);
    @memset(adjoint, 0);
    adjoint[row.output.index()] = 1;
    sparse_lu.solveTransposed(&numeric, adjoint, context.pool, context.width);
    for (0..declared) |index| {
        parameters.residualSlope(circuit, parameters.at(circuit, @intCast(index)), point, planes[2 * index * n ..][0..n]);
    }
    const moved = row.alternating != null and declared > 0;
    if (moved) try moves(gpa, &numeric, planes, n, declared, context.pool, context.width);
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, if (moved) 1 + @as(u64, declared) else 1);

    if (row.alternating) |alternating| return try respond(T, gpa, context, row.output, alternating, point, planes[0 .. 2 * @as(usize, declared) * n], out);
    const published = probe.begin(site.io);
    try out.ensureUnusedCapacity(gpa, declared + undeclared);
    for (0..declared) |index| {
        var sum: f64 = 0;
        for (adjoint, planes[2 * index * n ..][0..n]) |l, s| sum += l * s;
        out.appendAssumeCapacity(-sum);
    }
    out.appendNTimesAssumeCapacity(std.math.nan(f64), undeclared);
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, declared + undeclared) * @sizeOf(f64));
    return true;
}

/// `dx/dp = -G^-1 df/dp` of every declared parameter: `planes` holds each
/// one's `df/dp`, and beside it room for the result. The parameters are
/// lanes of one solve on the one factor of `numeric` (`solveShared`), or,
/// where that lane holds a factor of its own, solved in turn; the bits are the same.
fn moves(gpa: Allocator, numeric: *sparse_lu.Numeric, planes: []f64, n: usize, declared: u32, pool: *exec.Pool, width: exec.Width) Allocator.Error!void {
    const together = try gpa.alloc(f64, 2 * n * declared);
    defer gpa.free(together);
    const rhs = together[0 .. n * declared];
    for (0..n) |unknown| for (0..declared) |index| {
        rhs[laneIndex(unknown, index, declared)] = -planes[2 * index * n + unknown];
    };
    const shared = sparse_lu.solveShared(numeric, rhs, together[n * declared ..], declared, pool, width);
    for (0..declared) |index| {
        const move = planes[(2 * index + 1) * n ..][0..n];
        for (move, 0..) |*value, unknown| value.* = rhs[laneIndex(unknown, index, declared)];
        if (!shared) sparse_lu.solve(numeric, move, pool, width);
    }
}

/// The AC part of `one`: the moved points' `G` and `C`, then every
/// frequency through the segment driver (`small_signal.segments`): the
/// response and the adjoint, and each parameter's derivative written into
/// `out`'s rows by the worker that solved them. `slopes` holds `df/dp` and
/// `dx/dp` of each declared parameter; only those have moved points.
fn respond(comptime T: type, gpa: Allocator, context: Context(T), output: core.UnknownId, alternating: Alternating, point: []const f64, slopes: []const f64, out: *std.ArrayList(f64)) Allocator.Error!bool {
    const site = context.site;
    const circuit = context.circuit;
    const system = context.system;
    const n: usize = system.unknown_count;
    const declared = parameters.declaredCount(circuit);
    const frequencies = alternating.sweep.count();
    assert(alternating.source.index() < system.source_rows.len);

    // The operating point, then each declared parameter's point moved by +h dx/dp and -h dx/dp.
    const gathered = probe.begin(site.io);
    const moved_count: u32 = 1 + 2 * declared;
    var moved: small_signal.Linearized(T) = try .init(gpa, circuit, context.layout, system, moved_count);
    defer moved.deinit(gpa);
    const steps = try gpa.alloc(f64, declared);
    defer gpa.free(steps);
    const shifted = try gpa.alloc(f64, n);
    defer gpa.free(shifted);
    moved.set(0, point);
    for (0..declared) |index| {
        const size = @abs(valueOf(circuit, parameters.at(circuit, @intCast(index))));
        steps[index] = relative_step * (if (size > 0) size else 1);
        const direction = slopes[(2 * index + 1) * n ..][0..n];
        for ([_]f64{ 1, -1 }, 0..) |sign, side| {
            for (shifted, point, direction) |*value, x, d| value.* = x + sign * steps[index] * d;
            moved.set(1 + 2 * index + side, shifted);
        }
    }
    const omega = try gpa.alloc(f64, frequencies);
    defer gpa.free(omega);
    for (omega, 0..) |*w, index| w.* = 2 * std.math.pi * alternating.sweep.frequency(@intCast(index));
    const stride = 2 * (1 + @as(usize, parameters.count(circuit)));
    const points = try out.addManyAsSlice(gpa, stride * frequencies);
    errdefer out.shrinkRetainingCapacity(out.items.len - points.len);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, moved_count);

    moved.evaluate(circuit, context.layout, system, context.pool, context.width, site);

    const ordered = probe.begin(site.io);
    var order: small_signal.Order = try .init(gpa, context.linear.sparse_lu.symbolic, moved.conductance(), 0, moved_count, context.accuracy, context.pool);
    defer order.deinit(gpa);
    probe.end(ordered, site.io, site.ledger, site.worker, site.query, .factor, system.conductance.pattern.slotCount());

    const derivatives: Derivatives = .{
        .circuit = circuit,
        .sweep = alternating.sweep,
        .omega = omega,
        .steps = steps,
        .conductance = .{ .pattern = system.conductance.pattern, .values = moved.conductance() },
        .capacitance = .{ .pattern = system.capacitance.pattern, .values = moved.capacitance() },
        .points = points,
        .stride = stride,
    };
    return small_signal.segments.run(gpa, context.pool, context.width, site, .{
        .points = moved.jacobians(system),
        .point = 0,
        .order = order.symbolic(),
        .pivoting = .of(context.accuracy),
        .omega = omega,
        .drives = &.{ .{ .row = system.source_rows[alternating.source.index()] }, .{ .side = .transposed, .row = output.index() } },
        .scratch = 8 * n,
    }, derivatives, Derivatives.publish);
}

/// The value of a declared parameter in the circuit, in its units. A step
/// is a millionth of it, or a millionth of one unit for a parameter at zero.
fn valueOf(circuit: *const Circuit, parameter: parameters.Parameter) f64 {
    return switch (parameter.kind) {
        .source => circuit.voltage_sources.volts[parameter.row],
        .resistor => 1 / circuit.resistors.siemens[parameter.row],
        .grounded_capacitor => circuit.grounded_capacitors.farads[parameter.row],
        .coupling_capacitor => circuit.coupling_capacitors.farads[parameter.row],
        .instance_field, .card_field => unreachable, // not declared
    };
}
