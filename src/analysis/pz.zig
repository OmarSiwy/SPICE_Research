//! Pole-zero analysis: a circuit, one parameter row per lane (an operating
//! point, an input source and an output unknown) and the accuracy options
//! in; per lane the poles of the linearised circuit and the zeros of the
//! transfer function from the source to the output out. Poles are the
//! finite `s` with `det(G + sC) = 0`; zeros those of the pencil bordered
//! by the source's branch and the output, `[G + sC, -e_b; e_out^T, 0]`,
//! where the input is free and the output held at zero. Both pencils are
//! solved dense (`solver.linear.dense_eigen`, shift and invert, then QR),
//! which takes systems of up to `dense_eigen.unknowns_max` unknowns: a
//! larger circuit's lane fails, never falls back (DECISIONS SS8). The
//! infinite eigenvalues a singular `C` leaves (the algebraic rows) are
//! dropped. The batch's spine: its lanes gathered (`schedule`); `G` and `C`
//! at the operating points (`evaluate`, `stamp_linear`, `assemble`); both
//! pencils solved (`factor`); the rows (`output`).
//! Cites: circuit-sim-by-hand `analyses/04-ac-polezero-sparameters.md`
//! section 2 (poles of `(G, C)`, the infinite ones discarded, QZ rather
//! than SPICE3's Muller search) and section 6 (dense: small circuits only);
//! ngspice 44 manual 15.3.6 (`.pz`); build brief 4.5.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const default_technique`, `pub const forms_lane_batches`, `pub const family`
//! - `pub const iterations_estimate`: no Newton iteration.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Params = struct`: one pole-zero analysis.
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
const dense_eigen = solver.linear.dense_eigen;
const direct = solver.linear.direct;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "pz";

/// R1 and R2 (`G` and `C` as the devices' Jacobians), as A04's box states
/// them for poles; the dense eigensolver needs no factor of the solver's.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians });

/// The formulation a pole-zero analysis is written in unless the plan says otherwise.
pub const default_technique = .charge_flux_mna;

/// Pole-zero analyses of one circuit are independent.
pub const forms_lane_batches = true;

/// The lane family the planner prices a batch as: small-signal.
pub const family = .frequency;

/// No Newton iteration: two dense eigenproblems.
pub const iterations_estimate = 0;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// One pole-zero analysis.
pub const Params = struct {
    /// The row of the session's `op` table it linearises at.
    operating_point: u32 = 0,
    /// The input source of the transfer function whose zeros are asked for.
    source: SourceId,
    /// Its output: a node voltage or a branch current.
    output: core.UnknownId,
};

/// A complex number.
const Complex = std.math.Complex(f64);

/// What a pole-zero analysis publishes: its poles and zeros, as many as it finds.
pub fn schema(circuit: *const Circuit) core.QuerySchema {
    return .{ .kind = .pz, .columns = 2 * @as(usize, circuit.unknown_count) + 1, .portless = false, .plotname = "Pole-Zero Analysis" };
}

/// A pole-zero analysis needs its operating point first.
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

/// Runs one lane batch of pole-zero analyses on `technique`: lane `l` is
/// session row `lanes.rows[l]` at its row of `table`. Writes into that
/// row's waveform the count of poles, the count of zeros, then each pole
/// and each zero as a real and an imaginary part. The poles stand whatever
/// the zeros do: a zeros' pencil that is singular is a transfer function
/// that vanishes for every `s`, which has no zeros, and one whose iteration
/// does not converge fails the lane with its poles written. A lane whose system is
/// past `dense_eigen.unknowns_max`, or whose poles' pencil is singular or does
/// not converge, writes nothing and does not converge. Allocates its
/// planes from `gpa` and frees them before it returns. Errors:
/// `OutOfMemory`. Asserts sources and outputs of the circuit.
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
    const bordered = n + 1;
    assert(outcome.waveforms.len == outcome.converged.len);

    const gathered = probe.begin(site.io);
    var linearized: small_signal.Linearized(T) = try .init(gpa, context.circuit, context.layout, system, count);
    defer linearized.deinit(gpa);
    for (0..count) |lane| linearized.set(lane, outcome.values[lanes.prerequisite(lane, 0).index() * n ..][0..n]);
    // Two dense pencils of the bordered size, and room for every root.
    const dense = try gpa.alloc(f64, 2 * bordered * bordered);
    defer gpa.free(dense);
    const roots = try gpa.alloc(Complex, 2 * bordered);
    defer gpa.free(roots);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, count);

    linearized.evaluate(context.circuit, context.layout, system, context.pool, context.width, site);

    const solved = probe.begin(site.io);
    for (lanes.rows, 0..) |session_row, lane| {
        const row = table[lanes.parameterRow(lane)];
        assert(row.output.index() < n);
        assert(row.source.index() < system.source_rows.len);
        outcome.converged[session_row.index()] = false;
        outcome.iterations[session_row.index()] = 0;
        if (bordered > dense_eigen.unknowns_max) continue;
        const a = dense[0 .. bordered * bordered];
        const b = dense[bordered * bordered ..];
        // Poles: the n by n pencil (G, C).
        densify(system.conductance.pattern, linearized.conductance(), lane, count, a[0 .. n * n], n);
        densify(system.capacitance.pattern, linearized.capacitance(), lane, count, b[0 .. n * n], n);
        const poles = dense_eigen.finite(gpa, a[0 .. n * n], b[0 .. n * n], n, roots[0..n]) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.TooLarge, error.SingularPencil, error.NoConvergence => continue,
        };
        // Zeros: the pencil bordered by the source's branch and the output.
        densify(system.conductance.pattern, linearized.conductance(), lane, count, a, bordered);
        densify(system.capacitance.pattern, linearized.capacitance(), lane, count, b, bordered);
        a[system.source_rows[row.source.index()] * bordered + n] = -1;
        a[n * bordered + row.output.index()] = 1;
        var found = true;
        const zeros = dense_eigen.finite(gpa, a, b, bordered, roots[n..][0..bordered]) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.TooLarge => unreachable, // `bordered` was checked above
            error.SingularPencil => 0,
            error.NoConvergence => none: {
                found = false;
                break :none 0;
            },
        };
        const points = &outcome.waveforms[session_row.index()].points;
        try points.ensureUnusedCapacity(gpa, 2 + 2 * (poles + zeros));
        points.appendSliceAssumeCapacity(&.{ @floatFromInt(poles), @floatFromInt(zeros) });
        for (roots[0..poles]) |root| points.appendSliceAssumeCapacity(&.{ root.re, root.im });
        for (roots[n..][0..zeros]) |root| points.appendSliceAssumeCapacity(&.{ root.re, root.im });
        outcome.converged[session_row.index()] = found;
    }
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .factor, @as(u64, count) * 2 * bordered * bordered * bordered);
}

/// The result of one pole-zero analysis: one complex point holding
/// `pole(1)`, `pole(2)`, ... then `zero(1)`, ..., as ngspice names them;
/// no point when it found neither, under one column named `pole(1)`, since
/// a table without a column is none. Copies the roots into `arena`.
/// Asserts the counts `run` wrote.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    _ = params;
    _ = names;
    const poles: usize = if (points.len == 0) 0 else @intFromFloat(points[0]);
    const zeros: usize = if (points.len == 0) 0 else @intFromFloat(points[1]);
    if (poles + zeros == 0) return .{ .plotname = "Pole-Zero Analysis", .varnames = &.{"pole(1)"}, .is_complex = true, .npoints = 0, .data = &.{} };
    assert(poles <= circuit.unknown_count);
    assert(points.len == 2 + 2 * (poles + zeros));
    const varnames = try arena.alloc([]const u8, poles + zeros);
    for (varnames[0..poles], 1..) |*varname, k| varname.* = try std.fmt.allocPrint(arena, "pole({d})", .{k});
    for (varnames[poles..], 1..) |*varname, k| varname.* = try std.fmt.allocPrint(arena, "zero({d})", .{k});
    return .{ .plotname = "Pole-Zero Analysis", .varnames = varnames, .is_complex = true, .npoints = 1, .data = try arena.dupe(f64, points[2..]) };
}

// ---- private ----

/// Writes lane `lane` of the slot values `values` on `pattern` into the
/// row-major `stride` by `stride` matrix `out`, zero elsewhere.
fn densify(pattern: core.pattern.Pattern, values: []const f64, lane: usize, lane_count: usize, out: []f64, stride: usize) void {
    assert(out.len == stride * stride);
    assert(pattern.unknownCount() < stride + 1);
    @memset(out, 0);
    for (0..pattern.unknownCount()) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        out[pattern.row_of[slot].index() * stride + column] = values[laneIndex(slot, lane, lane_count)];
    };
}
