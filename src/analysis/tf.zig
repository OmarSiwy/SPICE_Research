//! The DC transfer function (`.tf`): a circuit, one parameter row per lane
//! (an operating point, an output unknown and an input source) and the
//! accuracy options in; per lane the small-signal gain from the source to
//! the output, the output resistance and the input resistance out, as one
//! row of three. One factor of `G` at the operating point, then one
//! transposed solve `G^T y = e_out`, whose entry on the source's branch row
//! is the gain and whose entry on the output is the output resistance (the
//! adjoint shortcut), and one direct solve `G w = e_b` on the source's
//! branch, whose branch entry is the source current's derivative. The
//! batch's spine, each stage one region: its lanes gathered (`schedule`);
//! `G` at the operating points (`evaluate`, `stamp_linear`, `assemble`);
//! the factor (`factor`); the two solves (`solve`); the rows (`output`).
//! Cites: circuit-sim-by-hand `analyses/02-dc-sweep-and-transfer-function.md`
//! section 2 (gain, output and input resistance; the adjoint shortcut);
//! ngspice 44 manual 15.3.10 (`.tf outvar insrc`); build brief 4.5.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const family`
//! - `pub const sums_wires`: that its matrix may have the sums of wires.
//! - `pub const iterations_estimate`: no Newton iteration.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Drive = struct`: what makes a current source of one.
//! - `pub const Context`: what one lane batch runs on (`small_signal`).
//! - `pub const Params = struct`: one transfer function.
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const assembly = @import("assembly");
const technique = @import("technique");
const registry = @import("registry");
const small_signal = @import("small_signal");
const operating_point = @import("operating_point");
const laneIndex = core.lanes.laneIndex;
const sparse_lu = @import("sparse_lu");
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "tf";

/// R2 (`G` from the devices) and R5 (the transposed solve of the adjoint
/// shortcut), as A02's requirement box states them.
pub const requires: core.requirements.Set = .initMany(&.{ .analytic_jacobians, .adjoint_solves });

/// The lane family the planner prices a batch of transfer functions as.
pub const family = .operating_point;

/// Its rows may stand on a matrix with the sums of weakly held wires in some of its own (`technique.Wires`).
pub const sums_wires = true;

/// A transfer function iterates nothing: one factor of `G`.
pub const iterations_estimate = 0;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// The device that turns a source's volts into a current: the node it takes it
/// from, the node it brings it to, and its amperes a volt.
pub const Drive = struct { from: core.circuit.NodeId, into: core.circuit.NodeId, siemens: f64 };

/// What one lane batch runs on.
pub const Context = small_signal.Context;

/// One transfer function.
pub const Params = struct {
    /// The row of the session's `op` table it linearises at.
    operating_point: u32 = 0,
    /// The output: a node voltage or a branch current of the circuit.
    output: core.UnknownId,
    /// The node its volts are measured against; `.none` for ground.
    against: core.UnknownId = .none,
    /// The input source.
    source: SourceId,
    /// What a current source is: `source` is then the voltage that drives it. Null for a voltage source.
    drive: ?Drive = null,
};

/// A transfer function needs its operating point first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "op", "", "", "" }, .params = .{ params.operating_point, 0, 0, 0 }, .count = 1 };
}

/// Runs one lane batch of transfer functions on `technique`: lane `l` is
/// session row `lanes.rows[l]` at its row of `table`. Writes into that
/// row's waveform one point: the gain `d out / d source`, the output
/// resistance (the output's response to a unit current into it; for a
/// source's branch current, the resistance of the loop it flows in), and the input
/// resistance `-1 / (d i / d source)` with `i` the source's branch current,
/// infinite where the source delivers no current; for one that drives a current,
/// the volts between its nodes an ampere. Beside nodes that only capacitors hold a source moves them by those (DECISIONS C20). A lane whose
/// `G` has no factor does not converge and has no point. Allocates its planes
/// from `gpa` and frees them before it returns. Errors: `OutOfMemory`.
/// Asserts a sparse factor, outputs and sources of the circuit.
pub fn run(
    gpa: Allocator,
    context: Context(technique),
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) Allocator.Error!void {
    const T = technique;
    const site = context.site;
    const count = lanes.count();
    const system = context.system;
    const n: usize = system.unknown_count;
    assert(outcome.waveforms.len == outcome.converged.len);

    var linearized: small_signal.Linearized(T) = try .at(gpa, context, lanes, outcome, .stands);
    defer linearized.deinit(gpa);

    const gathered = probe.begin(site.io, site.ledger);
    var numeric: sparse_lu.Numeric = try .init(gpa, count);
    defer numeric.deinit(gpa);
    const adjoint = try gpa.alloc(f64, 2 * n * count);
    defer gpa.free(adjoint);
    const response = adjoint[n * count ..];
    @memset(adjoint, 0);
    for (0..count) |lane| {
        const row = table[lanes.parameterRow(lane)];
        assert(row.output.index() < n);
        assert(row.against != row.output);
        assert(row.source.index() < system.source_rows.len);
        adjoint[laneIndex(row.output.index(), lane, count)] = 1;
        if (row.against != .none) adjoint[laneIndex(row.against.index(), lane, count)] = -1;
        response[laneIndex(system.source_rows[row.source.index()], lane, count)] = 1;
    }
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, count);

    const factored = probe.begin(site.io, site.ledger);
    const pairs = try sparse_lu.factor(context.linear.member.sparse_lu.symbolic, &numeric, linearized.conductance(), .of(context.accuracy), gpa, context.pool, context.width);
    probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);

    const solved = probe.begin(site.io, site.ledger);
    sparse_lu.solveTransposed(&numeric, adjoint[0 .. n * count], context.pool, context.width);
    if (system.summed) |*rows| rows.wires.spread(adjoint[0 .. n * count], count);
    sparse_lu.solve(&numeric, response, context.pool, context.width);
    for (lanes.rows, 0..) |_, lane| {
        // Beside nodes that only capacitors hold, or a loop of coils, `G` has no factor, or one of its rounding.
        const record = outcome.continuation[lanes.prerequisite(lane, 0).index()];
        const has_loop = record.loop != std.math.maxInt(u32);
        if (!numeric.singular[lane] and !record.adrift and record.stray == null and !has_loop) continue;
        const row = table[lanes.parameterRow(lane)];
        var resting: operating_point.Resting = undefined;
        if (!try resting.init(gpa, context, linearized, lane, has_loop)) continue;
        defer resting.deinit(gpa);
        const own = try gpa.alloc(f64, 3 * n);
        defer gpa.free(own);
        @memset(own, 0);
        const back, const forth, const held = .{ own[0..n], own[n..][0..n], own[2 * n ..] };
        back[row.output.index()] = 1;
        if (row.against != .none) back[row.against.index()] = -1;
        forth[system.source_rows[row.source.index()]] = 1;
        resting.solveTransposed(context, back);
        resting.solve(context, forth);
        // A volt that lasts, across a coil, has no answer.
        numeric.singular[lane] = true;
        if (resting.isShort(context, forth)) continue;
        // By a current, not by the island's charge; and one that lasts goes nowhere from an island.
        _ = resting.charges(back, held);
        if (system.summed) |*rows| rows.wires.spread(back, 1);
        if (!resting.takesCurrent(row.output, row.against)) back[row.output.index()] = std.math.inf(f64);
        for (back, forth, 0..) |by, moved, unknown| {
            adjoint[laneIndex(unknown, lane, count)] = by;
            response[laneIndex(unknown, lane, count)] = moved;
        }
        numeric.singular[lane] = false;
    }
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, 2 * @as(u64, count));

    const published = probe.begin(site.io, site.ledger);
    for (lanes.rows, 0..) |session_row, lane| {
        outcome.converged[session_row.index()] = !numeric.singular[lane];
        outcome.iterations[session_row.index()] = 0;
        if (numeric.singular[lane]) continue;
        const row = table[lanes.parameterRow(lane)];
        const branch = system.source_rows[row.source.index()];
        const delivered = response[laneIndex(branch, lane, count)];
        const input_resistance = if (row.drive) |drive|
            (voltsAt(response, drive.into, lane, count) - voltsAt(response, drive.from, lane, count)) / drive.siemens
        else if (delivered == 0) std.math.inf(f64) else -1 / delivered;
        // At a node the adjoint's own entry is a resistance; at a source's branch, minus the conductance of its loop.
        const own = adjoint[laneIndex(row.output.index(), lane, count)] - if (row.against == .none) 0 else adjoint[laneIndex(row.against.index(), lane, count)];
        const is_current = std.mem.findScalar(u32, system.source_rows, @intCast(row.output.index())) != null;
        const output_resistance = if (!is_current) own else if (own == 0) std.math.inf(f64) else -1 / own;
        try outcome.waveforms[session_row.index()].points.appendSlice(gpa, &.{
            adjoint[laneIndex(branch, lane, count)],
            output_resistance,
            input_resistance,
        });
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, count) * 3 * @sizeOf(f64));
}

/// The result of one transfer function: one point of three columns, named
/// as ngspice names them; no point for a row that did not run. Copies
/// `points` into `arena`. Asserts one point or none.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    assert(points.len == 0 or points.len == 3);
    assert(params.output.index() < circuit.unknown_count);
    const one = names[1 + params.output.index()];
    // `v(a)` and `v(b)` are `v(a,b)`.
    const output = if (params.against == .none) one else try std.fmt.allocPrint(arena, "{s},{s}", .{ one[0 .. one.len - 1], names[1 + params.against.index()][2..] });
    const varnames = try arena.dupe([]const u8, &.{
        "transfer_function",
        try std.fmt.allocPrint(arena, "output_impedance_at_{s}", .{output}),
        try std.fmt.allocPrint(arena, "v{d}#input_impedance", .{params.source.index()}),
    });
    return .{ .plotname = "Transfer Function", .varnames = varnames, .is_complex = false, .npoints = points.len / 3, .data = try arena.dupe(f64, points) };
}

// ---- private ----

/// `node`'s entry of lane `lane` of `count`; zero for ground.
fn voltsAt(x: []const f64, node: core.circuit.NodeId, lane: usize, count: usize) f64 {
    return if (node == core.circuit.ground) 0 else x[laneIndex(node.index(), lane, count)];
}
