//! Pole-zero analysis: a circuit, one parameter row per lane (an operating
//! point, an input source and an output unknown) and the accuracy options
//! in; per lane the poles of the linearised circuit and the zeros of the
//! transfer function from the source to the output out. Poles are the
//! finite `s` with `det(G + sC) = 0`; zeros those of the pencil bordered
//! by the source's branch and the output, `[G + sC, -e_b; e_out^T, 0]`,
//! where the input is free and the output held at zero. Both are solved
//! block by block of the pencil, a small block dense and a large one by a
//! sparse factor (`solver.linear.pencil`). A circuit of up to
//! `dense_eigen.unknowns_max` unknowns is given every root. A larger one's
//! are too many to want: it, and a row that asks, is given the
//! `Params.nearest` poles and zeros nearest `Params.around`, and its result's
//! name says so. The infinite eigenvalues a singular `C` leaves (the algebraic
//! rows) are eliminated, and a root that may be rounding's is named (docs/DECISIONS.md SS15). The batch's spine: its lanes gathered (`schedule`); `G` and `C`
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
//! - `pub const nearest_default`: the roots a large circuit is given.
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
const pencil = solver.linear.pencil;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "pz";

/// R1 and R2 (`G` and `C` as the devices' Jacobians), as A04's box states
/// them for poles; the eigensolvers make their own factors.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians });

/// The formulation a pole-zero analysis is written in unless the plan says otherwise.
pub const default_technique = .charge_flux_mna;

/// Pole-zero analyses of one circuit are independent.
pub const forms_lane_batches = true;

/// The lane family the planner prices a batch as: small-signal.
pub const family = .frequency;

/// No Newton iteration: two eigenproblems.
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
    /// The node its volts are measured against; `.none` for ground.
    against: core.UnknownId = .none,
    /// How many poles and how many zeros are given, a conjugate pair never
    /// cut; null for all of them or, past `dense_eigen.unknowns_max`
    /// unknowns, `nearest_default`. Fewer are given where there are no more.
    nearest: ?u16 = null,
    /// The real point they are the nearest to, in radians a second.
    around: f64 = 0,
};

/// The poles, and the zeros, a circuit too large for all of them is given.
pub const nearest_default = 40;

/// In the place of a count of poles or zeros whose search does not converge.
const unsettled = -1;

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
/// does not converge fails the lane with its poles written. A lane whose poles'
/// search does not converge does not converge either. Where one of the two is not found, `unsettled` stands in the place of its count. Allocates its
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
    assert(outcome.waveforms.len == outcome.converged.len);

    const gathered = probe.begin(site.io);
    var linearized: small_signal.Linearized(T) = try .init(gpa, context.circuit, context.layout, system, count);
    defer linearized.deinit(gpa);
    for (0..count) |lane| {
        linearized.set(lane, outcome.values[lanes.prerequisite(lane, 0).index() * n ..][0..n]);
        outcome.remind(&linearized.stage, lane, lanes.prerequisite(lane, 0));
    }
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, count);

    linearized.evaluate(context.circuit, context.layout, system, context.pool, context.width, site);

    const solved = probe.begin(site.io);
    for (lanes.rows, 0..) |session_row, lane| {
        const row = table[lanes.parameterRow(lane)];
        assert(row.output.index() < n);
        assert(row.source.index() < system.source_rows.len);
        outcome.iterations[session_row.index()] = 0;
        outcome.converged[session_row.index()] = try rootsOf(T, gpa, context, &linearized, lane, count, row, &outcome.waveforms[session_row.index()].points);
    }
    const dense = @min(n + 1, dense_eigen.unknowns_max);
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .factor, @as(u64, count) * 2 * (n + 1) * dense * dense);
}

/// The result of one pole-zero analysis: one complex point holding
/// `pole(1)`, `pole(2)`, ... then `zero(1)`, ..., as ngspice names them;
/// no point when it found neither, under one column named `pole(1)`, since
/// a table without a column is none. The plot's name tells the ones that rounding may have made, and why poles or zeros were not found. Copies the roots into `arena`.
/// Asserts the counts `run` wrote.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    _ = names;
    const counts: [2]f64 = if (points.len == 0) .{ 0, 0 } else points[0..2].*;
    const poles: usize = @intFromFloat(@max(0, counts[0]));
    const zeros: usize = @intFromFloat(@max(0, counts[1]));
    const missed = for (counts, [_][]const u8{ "poles", "zeros" }) |count, what| {
        if (count < 0) break try std.fmt.allocPrint(arena, " (the {s} are not found: their search does not converge)", .{what});
    } else "";
    if (poles + zeros == 0) return .{ .plotname = try std.mem.concat(arena, u8, &.{ "Pole-Zero Analysis", missed }), .varnames = &.{"pole(1)"}, .is_complex = true, .npoints = 0, .data = &.{} };
    assert(poles <= circuit.unknown_count);
    assert(points.len == 2 + 3 * (poles + zeros));
    const varnames = try arena.alloc([]const u8, poles + zeros);
    for (varnames[0..poles], 1..) |*varname, k| varname.* = try std.fmt.allocPrint(arena, "pole({d})", .{k});
    for (varnames[poles..], 1..) |*varname, k| varname.* = try std.fmt.allocPrint(arena, "zero({d})", .{k});
    const data = try arena.alloc(f64, 2 * (poles + zeros));
    var doubts: std.ArrayList(u8) = .empty;
    for (varnames, 0..) |varname, k| {
        const root = points[2 + 3 * k ..][0..3];
        data[2 * k ..][0..2].* = root[0..2].*;
        if (root[2] != 0) try doubts.print(arena, "{s}{s}", .{ if (doubts.items.len == 0) " (in doubt, for rounding may have made them: " else ", ", varname });
    }
    if (doubts.items.len > 0) try doubts.append(arena, ')');
    try doubts.appendSlice(arena, missed);
    const whole = params.nearest == null and wantsAll(circuit.unknown_count);
    const plotname = if (whole) try std.fmt.allocPrint(arena, "Pole-Zero Analysis{s}", .{doubts.items}) else try std.fmt.allocPrint(arena, "Pole-Zero Analysis (the {d} poles and {d} zeros nearest {d} rad/s){s}", .{ poles, zeros, params.around, doubts.items });
    return .{ .plotname = plotname, .varnames = varnames, .is_complex = true, .npoints = 1, .data = data };
}

// ---- private ----

/// Whether a circuit of `unknowns` is given every root unless it asks for fewer.
fn wantsAll(unknowns: usize) bool {
    return unknowns + 1 <= dense_eigen.unknowns_max;
}

/// The poles and the zeros of lane `lane`, all or those nearest
/// `row.around`, appended to `points` as `run` writes them; whether both were found.
fn rootsOf(comptime T: type, gpa: Allocator, context: Context(T), linearized: *const small_signal.Linearized(T), lane: usize, count: usize, row: Params, points: *std.ArrayList(f64)) Allocator.Error!bool {
    const system = context.system;
    const conductance = system.conductance.pattern;
    const n = conductance.unknownCount();
    const slots = conductance.slotCount();
    // The pencil bordered by the free input and the output held at zero; the poles' is what stands before the border.
    const starts = try gpa.alloc(u32, n + 2);
    defer gpa.free(starts);
    const rows = try gpa.alloc(u32, slots + 3);
    defer gpa.free(rows);
    const values = try gpa.alloc(f64, 2 * (@as(usize, slots) + 3));
    defer gpa.free(values);
    const all: u16 = if (wantsAll(n)) std.math.maxInt(u16) else nearest_default;
    assert(row.against != row.output);
    const wanted = @max(row.nearest orelse all, 1);
    const first = points.items.len;
    try points.appendSlice(gpa, &.{ 0, 0 });
    for ([_]bool{ false, true }) |bordered| {
        const a = values[0 .. slots + 3];
        const b = values[slots + 3 ..];
        @memset(b, 0);
        var entry: u32 = 0;
        for (0..n) |column| {
            starts[column] = entry;
            for (conductance.column_starts[column]..conductance.column_starts[column + 1]) |slot| {
                rows[entry] = @intCast(conductance.row_of[slot].index());
                a[entry] = linearized.conductance()[laneIndex(slot, lane, count)];
                entry += 1;
            }
            if (bordered) for ([_]core.UnknownId{ row.output, row.against }, [_]f64{ 1, -1 }) |end, sign| {
                if (end == .none or end.index() != column) continue;
                rows[entry] = n;
                a[entry] = sign;
                entry += 1;
            };
        }
        starts[n] = entry;
        for (system.capacitance_slots, 0..) |slot, own| {
            // The border's entries stand at the ends of the output's columns.
            var shift: u32 = 0;
            if (bordered) for ([_]core.UnknownId{ row.output, row.against }) |end| {
                if (end != .none) shift += @intFromBool(slot >= conductance.column_starts[end.index() + 1]);
            };
            b[slot + shift] = linearized.capacitance()[laneIndex(own, lane, count)];
        }
        if (bordered) {
            rows[entry] = @intCast(system.source_rows[row.source.index()]);
            a[entry] = -1;
            entry += 1;
            starts[n + 1] = entry;
        }
        const size: usize = @as(usize, n) + @intFromBool(bordered);
        const roots = pencil.nearest(gpa, .{ .column_starts = starts[0 .. size + 1], .rows = rows[0..entry], .a = a[0..entry], .b = b[0..entry] }, .{ .wanted = wanted, .around = row.around, .pivoting = .of(context.accuracy) }, context.pool, context.width) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.SingularPencil, error.NoConvergence => {
                // A transfer function that vanishes for every `s` has no zeros.
                if (bordered and err == error.SingularPencil) return true;
                // The poles' is regular where a point was found: its conductances were solved, or with an island's charges in
                // the place of what they lack (DECISIONS C18).
                points.items[first + @intFromBool(bordered)] = unsettled;
                return false;
            },
        };
        defer gpa.free(roots);
        points.items[first + @intFromBool(bordered)] = @floatFromInt(roots.len);
        std.mem.sort(dense_eigen.Root, roots, {}, dense_eigen.ascending);
        for (roots) |root| try points.appendSlice(gpa, &.{ root.s.re, root.s.im, @floatFromInt(@intFromBool(root.doubtful)) });
    }
    return true;
}
