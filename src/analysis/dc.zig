//! The DC sweep: a circuit, one parameter row per lane (what it sweeps, a
//! voltage source's value or an instance field of a device, from where to
//! where in which step) and the accuracy options in; per lane the
//! operating point at every value of its sweep out, written as rows (the
//! value, then every unknown) into the session's waveforms. Every point of
//! every sweep of the batch is one lane of one operating-point batch
//! (`operating_point.zig`) on the topology's one pattern: each starts from
//! zero and climbs the continuation ladder on its own, so a point's bytes
//! equal its run as an operating point alone, and the sweep's points are
//! solved at once rather than one after another from the point before
//! (DECISIONS SS5). The batch's spine, each stage one region: its points
//! gathered and its planes made (`schedule`); the operating point's stages
//! (`evaluate`, `stamp_linear`, `assemble`, `factor`, `solve`, `converge`);
//! the rows written (`output`).
//! Cites: circuit-sim-by-hand `analyses/02-dc-sweep-and-transfer-function.md`
//! sections 1 and 5 (a sweep repeats the operating point; solving all points
//! simultaneously as a batch); ngspice 44 manual 11.3.2 (`.dc srcnam
//! vstart vstop vincr`); build brief 4.5.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const default_technique`, `pub const forms_lane_batches`, `pub const family`
//! - `pub const iterations_estimate`: the planner's guess of Newton iterations per point.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Field = struct`: an instance field of the circuit.
//! - `pub const Swept = union(enum)`: what a sweep moves.
//! - `pub const Params = struct`: one sweep.
//!     - `pub fn count(params: Params) u32`, `pub fn value(params: Params, index: u32) f64`
//! - `pub fn schema(circuit: *const Circuit) core.QuerySchema`
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn evaluations(params: Params, circuit: *const Circuit) u64`
//! - `pub const Context`: what one lane batch runs on (`operating_point.zig`).
//! - `pub fn run(comptime technique: techniques.Tag, gpa: Allocator, context: Context(...), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const techniques = @import("techniques");
const registry = @import("registry");
const operating_point = @import("operating_point");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "dc";

/// What an operating point needs, R2 and R3: A02's box for a sweep.
pub const requires: core.requirements.Set = .initMany(&.{ .analytic_jacobians, .smoothness });

/// The formulation a sweep is written in unless the plan says otherwise.
pub const default_technique = .charge_flux_mna;

/// Sweeps of one circuit are independent, and so are their points.
pub const forms_lane_batches = true;

/// The lane family the planner prices a batch of sweeps as.
pub const family = .operating_point;

/// Newton iterations the planner may expect of one point: an operating
/// point's (A01's eleven from zero with junction limiting). An estimate
/// of work, never a limit.
pub const iterations_estimate = 11;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = operating_point.SourceId;

/// Instance field `field` of instance `instance` of batch `batch`.
pub const Field = struct { batch: core.circuit.BatchId, field: u8, instance: u32 };

/// What a sweep moves.
pub const Swept = union(enum) {
    /// A voltage source's value, in volts.
    source: SourceId,
    /// An instance field of a device, in the units its model declares.
    field: Field,
};

/// One sweep: `swept` at `start`, `start + step`, ... up to `stop`, which
/// is a point when the steps land on it within a millionth of a step.
pub const Params = struct {
    swept: Swept,
    start: f64,
    stop: f64,
    step: f64,

    /// The points of the sweep.
    /// Asserts a step that moves from `start` towards `stop`.
    pub fn count(params: Params) u32 {
        assert(params.step != 0);
        const steps = (params.stop - params.start) / params.step;
        assert(steps >= 0);
        assert(steps < std.math.maxInt(u32));
        return @as(u32, @intFromFloat(@floor(steps + 1e-6))) + 1;
    }

    /// The swept value at point `index`, computed from the index alone.
    /// Asserts a point of the sweep.
    pub fn value(params: Params, index: u32) f64 {
        assert(index < params.count());
        return params.start + @as(f64, @floatFromInt(index)) * params.step;
    }
};

/// What one lane batch runs on, as an operating point's.
pub const Context = operating_point.Context;

/// What a sweep publishes on `circuit`: the swept value, then every unknown.
pub fn schema(circuit: *const Circuit) core.QuerySchema {
    assert(circuit.unknown_count >= 1);
    return .{ .kind = .dc, .columns = circuit.unknown_count + 1, .portless = false, .plotname = "DC transfer characteristic", .scale = "sweep" };
}

/// A sweep needs nothing run before it.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    _ = params;
    return .{};
}

/// The device evaluations one sweep is expected to cost: every instance,
/// every expected iteration, every point.
pub fn evaluations(params: Params, circuit: *const Circuit) u64 {
    var instances: u64 = 0;
    for (circuit.batches) |batch| instances += batch.instance_count;
    return instances * iterations_estimate * params.count();
}

/// Runs one lane batch of sweeps on `technique`: lane `l` is session row
/// `lanes.rows[l]` at its row of `table`. Writes into that row of
/// `outcome` its waveform (per point: the swept value, then every
/// unknown), whether every point converged, and the Newton iterations of
/// all its points (saturated). A point that converges on no rung keeps
/// its last iterate. Allocates its working planes from `gpa` and frees
/// them before it returns; the waveform is grown with `gpa`. Errors:
/// `OutOfMemory`. Asserts that `outcome` holds waveforms.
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
    var total: u32 = 0;
    for (0..count) |lane| total += table[lanes.parameterRow(lane)].count();
    const points = try gpa.alloc(operating_point.Point, total);
    defer gpa.free(points);
    var next: usize = 0;
    for (0..count) |lane| {
        const sweep = table[lanes.parameterRow(lane)];
        for (0..sweep.count()) |index| {
            const at = sweep.value(@intCast(index));
            points[next] = switch (sweep.swept) {
                .source => |source| .{ .source = source, .volts = at },
                .field => |field| .{ .field = .{ .batch = field.batch, .field = field.field, .instance = field.instance, .value = at } },
            };
            next += 1;
        }
    }
    assert(next == total);
    var batch: operating_point.Batch(T) = try .init(gpa, context, total);
    defer batch.deinit(gpa);
    try batch.prepare(gpa, context, points);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, total);

    batch.stampStepSize(context);
    try batch.solve(gpa, context);

    const published = probe.begin(site.io);
    var first: u32 = 0;
    for (lanes.rows, 0..) |row, lane| {
        const sweep = table[lanes.parameterRow(lane)];
        const waveform = &outcome.waveforms[row.index()];
        try waveform.points.ensureUnusedCapacity(gpa, (n + 1) * sweep.count());
        var converged = true;
        var iterations: u64 = 0;
        for (0..sweep.count()) |index| {
            const point = first + index;
            waveform.points.appendAssumeCapacity(sweep.value(@intCast(index)));
            for (0..n) |unknown| waveform.points.appendAssumeCapacity(batch.x[laneIndex(unknown, point, total)]);
            converged = converged and batch.state.verdicts[point] == .converged;
            iterations += batch.ladder.records[point].total();
        }
        outcome.converged[row.index()] = converged;
        outcome.iterations[row.index()] = @intCast(@min(iterations, std.math.maxInt(u16)));
        first += sweep.count();
    }
    assert(first == total);
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, total) * (n + 1) * @sizeOf(f64));
}

/// The result of one sweep: the swept value as its scale, then every
/// unknown as `names` names them after its scale, one point per value.
/// Copies `points` into `arena`. Asserts whole points.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    const stride = @as(usize, circuit.unknown_count) + 1;
    assert(names.len == stride);
    assert(points.len == stride * params.count());
    const varnames = try arena.dupe([]const u8, names);
    varnames[0] = "sweep";
    return .{ .plotname = "DC transfer characteristic", .varnames = varnames, .is_complex = false, .npoints = params.count(), .data = try arena.dupe(f64, points) };
}
