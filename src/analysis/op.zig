//! The DC operating point: a circuit, one parameter row per lane and the
//! accuracy options in; per lane the unknowns where `f(x) = 0`, whether it
//! converged and an iteration count out, written into the session's rows.
//! Newton from zero with each device's junction limiting and ngspice's
//! acceptance, at most `itl1` iterations, one lane batch at a time: every
//! lane of a batch is the same circuit at its own parameter row (a sweep
//! point: one source at its own value), each solved on its own, so a lane's
//! bytes equal its run alone. The batch's spine, each stage one region: its
//! lanes gathered and its planes made (`schedule`); the step-size plane,
//! once (`evaluate`, `stamp_linear`); then per iteration evaluate (the
//! iteration batches linearised at the iterate), assemble (`J` and `r`),
//! factor, solve (`J dx = -r`), converge (the lanes a limit hook moved, and
//! the acceptance test); and last its results written into the session's
//! rows and its planes freed (`output`).
//! Cites: circuit-sim-by-hand `analyses/01-dc-operating-point.md` (the
//! requirements R2 and R3, Newton from zero with junction limiting);
//! ngspice `niiter.c` through the `spice-engine` skill, step 3; build brief
//! 4.5 (the analysis contract), 4.11 (converge holds limiting and the
//! acceptance test; schedule holds lane gathering) and build order step 5;
//! docs/ARCHITECTURE.md sections 3 and 6.2.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const default_technique`, `pub const forms_lane_batches`, `pub const family`
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Params = struct`: one operating point: the circuit, or one source at another value.
//! - `pub const iterations_estimate`: the planner's guess of Newton iterations.
//! - `pub fn schema(circuit: *const Circuit) core.QuerySchema`
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn evaluations(params: Params, circuit: *const Circuit) u64`
//! - `pub fn Context(comptime T: type) type`: what one lane batch runs on.
//! - `pub fn Batch(comptime T: type) type`: the working planes of one lane batch.
//!     - `pub fn init(gpa: Allocator, context: Context(T), lane_count: u32) Allocator.Error!Self`
//!     - `pub fn deinit(batch: *Self, gpa: Allocator) void`
//!     - `pub fn prepare(batch: *Self, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params) void`
//!     - `pub fn stampStepSize(batch: *Self, context: Context(T)) void`
//!     - `pub fn iterate(batch: *Self, gpa: Allocator, context: Context(T), iteration: u16, options: newton.Options) Allocator.Error!void`
//! - `pub fn run(comptime technique: techniques.Tag, gpa: Allocator, context: Context(...), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`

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
const direct = solver.linear.direct;
const newton = solver.nonlinear.newton;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "op";

/// R2 (an analytic `G`) and R3 (continuous first derivatives), as A01's
/// requirement box states them.
pub const requires: core.requirements.Set = .initMany(&.{ .analytic_jacobians, .smoothness });

/// The formulation an operating point is written in unless the plan says otherwise.
pub const default_technique = .charge_flux_mna;

/// Operating points of one circuit are independent: a sweep's points are
/// the lanes of one batch.
pub const forms_lane_batches = true;

/// The lane family the planner prices a batch of operating points as.
pub const family = .operating_point;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// One operating point.
pub const Params = struct {
    /// The source whose value this point sets, or `none` for the circuit as built.
    source: SourceId = .none,
    /// That source's value at this point, in volts.
    volts: f64 = 0,
};

/// Newton iterations the planner may expect of one cold operating point:
/// the collection's own count for the shared example from zero with
/// junction limiting (A01, "11 with junction limiting"). An estimate of
/// work, never a limit.
pub const iterations_estimate = 11;

/// What an operating point publishes on `circuit`: one column per unknown.
pub fn schema(circuit: *const Circuit) core.QuerySchema {
    assert(circuit.unknown_count >= 1);
    return .{ .kind = .op, .columns = circuit.unknown_count, .portless = false };
}

/// An operating point needs nothing run before it.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    _ = params;
    return .{};
}

/// The device evaluations one point is expected to cost: every instance,
/// every expected iteration.
pub fn evaluations(params: Params, circuit: *const Circuit) u64 {
    _ = params;
    var instances: u64 = 0;
    for (circuit.batches) |batch| instances += batch.instance_count;
    return instances * iterations_estimate;
}

/// What one lane batch runs on: the topology's circuit, device layout,
/// technique system, the direct solver the plan named with its symbolic
/// part, the accuracy options, and where its kernels and regions go.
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

/// The working planes of one lane batch on technique `T`.
pub fn Batch(comptime T: type) type {
    return struct {
        lane_count: u32,
        /// The iterate: one entry per unknown, then ground, kept at zero.
        x: []f64,
        /// `-r`, then the Newton step once solved.
        step: []f64,
        /// Every source's value per lane.
        volts: []f64,
        stage: assembly.Stage,
        planes: T.Planes,
        numeric: direct.Numeric,
        state: newton.State,

        const Self = @This();

        /// Allocates the planes of `lane_count` lanes. Caller owns the
        /// result and must `deinit` it with `gpa`.
        /// Asserts that `lane_count >= 1`.
        pub fn init(gpa: Allocator, context: Context(T), lane_count: u32) Allocator.Error!Self {
            assert(lane_count >= 1);
            const n: usize = context.system.unknown_count;
            const x = try gpa.alloc(f64, (n + 1) * lane_count);
            errdefer gpa.free(x);
            const step = try gpa.alloc(f64, n * lane_count);
            errdefer gpa.free(step);
            const volts = try gpa.alloc(f64, context.circuit.voltage_sources.volts.len * lane_count);
            errdefer gpa.free(volts);
            var stage: assembly.Stage = try .init(gpa, context.circuit, context.layout, lane_count);
            errdefer stage.deinit(gpa);
            var planes: T.Planes = try .init(gpa, context.system, lane_count);
            errdefer planes.deinit(gpa);
            var numeric: direct.Numeric = try .init(gpa, context.linear, lane_count);
            errdefer numeric.deinit(gpa);
            const state: newton.State = try .init(gpa, lane_count);
            assert(context.layout.entry_count == n + 1);
            return .{ .lane_count = lane_count, .x = x, .step = step, .volts = volts, .stage = stage, .planes = planes, .numeric = numeric, .state = state };
        }

        /// Frees every plane with the `gpa` they were allocated from.
        pub fn deinit(batch: *Self, gpa: Allocator) void {
            batch.state.deinit(gpa);
            batch.numeric.deinit(gpa);
            batch.planes.deinit(gpa);
            batch.stage.deinit(gpa);
            gpa.free(batch.volts);
            gpa.free(batch.x);
            gpa.free(batch.step);
            batch.* = undefined;
        }

        /// Before the first iteration: every lane's source values from its
        /// parameter row (lane `l` runs `table[lanes.parameterRow(l)]`), the
        /// iterate at zero, and zero as every limiting device's previous
        /// point. Allocates nothing.
        /// Asserts one lane per lane of the batch, each row naming a source of the circuit or none.
        pub fn prepare(batch: *Self, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params) void {
            const count = batch.lane_count;
            assert(lanes.count() == count);
            const sources = context.circuit.voltage_sources.volts;
            for (0..count) |lane| {
                const row = table[lanes.parameterRow(lane)];
                if (row.source != .none) assert(row.source.index() < sources.len);
                for (sources, 0..) |volts, source| {
                    const set = row.source != .none and row.source.index() == source;
                    batch.volts[core.lanes.laneIndex(source, lane, count)] = if (set) row.volts else volts;
                }
            }
            @memset(batch.x, 0);
            assembly.seedLimits(context.circuit, context.layout, &batch.stage, batch.x, context.pool);
        }

        /// The step-size plane, once per batch: its batches linearised at
        /// zero (`evaluate`), then the linear elements and the lanes' source
        /// values stamped (`stamp_linear`). Allocates nothing.
        pub fn stampStepSize(batch: *Self, context: Context(T)) void {
            assembly.linearize(.step_size, context.circuit, context.layout, &batch.stage, batch.x, context.pool, context.width, context.site);
            T.stampLinear(context.system, context.circuit, batch.stage, &batch.planes, batch.volts, context.pool, context.width, context.site);
        }

        /// Newton iteration `iteration` of every active lane, in the
        /// spine's five stages. A singular factor fails its lane; a lane
        /// that converges keeps its iterate from then on; a lane some limit
        /// hook moved is not accepted this iteration. Allocates only where a
        /// lane's sparse factor chooses its pivots afresh. Errors:
        /// `OutOfMemory`, after which the batch is not to be iterated.
        pub fn iterate(batch: *Self, gpa: Allocator, context: Context(T), iteration: u16, options: newton.Options) Allocator.Error!void {
            const lanes = batch.lane_count;
            const n = context.system.unknown_count;
            const unknowns = batch.x[0 .. @as(usize, n) * lanes];
            assembly.linearize(.iteration, context.circuit, context.layout, &batch.stage, batch.x, context.pool, context.width, context.site);
            T.assemble(context.system, batch.stage, &batch.planes, unknowns, context.pool, context.width, context.site);

            const factored = probe.begin(context.site.io);
            const pairs = try direct.factor(context.linear, &batch.numeric, batch.planes.jacobian, context.accuracy, gpa, context.pool, context.width);
            batch.state.fail(batch.numeric.singular());
            probe.end(factored, context.site.io, context.site.ledger, context.site.worker, context.site.query, .factor, pairs);

            const solved = probe.begin(context.site.io);
            for (batch.step, batch.planes.residual) |*entry, residual| entry.* = -residual;
            direct.solve(context.linear, &batch.numeric, batch.step, context.pool, context.width);
            probe.end(solved, context.site.io, context.site.ledger, context.site.worker, context.site.query, .solve, lanes);

            const converged = probe.begin(context.site.io);
            assembly.limitedLanes(context.circuit, context.layout, batch.stage, batch.state.limited);
            newton.accept(&batch.state, unknowns, batch.step, context.system.voltage, iteration, options, context.pool, context.width);
            probe.end(converged, context.site.io, context.site.ledger, context.site.worker, context.site.query, .converge, lanes);
        }
    };
}

/// Runs one lane batch of operating points on `technique`: lane `l` is the
/// session row `lanes.rows[l]` at its row of `table`. Writes into that row
/// of `outcome` the lane's unknowns, whether it converged, and its
/// iteration count. A lane that did not converge within `itl1` iterations,
/// or whose factor was singular, did not converge, and its values are its
/// last iterate. Allocates its working planes from `gpa` and frees them
/// before it returns. Errors: `OutOfMemory`, with `outcome` untouched.
/// Asserts that `outcome` holds the circuit's unknowns for every row.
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
    assert(outcome.values.len == outcome.converged.len * n);
    assert(outcome.iterations.len == outcome.converged.len);

    const gathered = probe.begin(site.io);
    var batch: Batch(T) = try .init(gpa, context, count);
    errdefer batch.deinit(gpa);
    batch.prepare(context, lanes, table);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, count);

    batch.stampStepSize(context);
    const options: newton.Options = .of(context.accuracy, context.accuracy.itl1);
    var iteration: u16 = 0;
    while (iteration < options.iterations_max and batch.state.running()) : (iteration += 1) {
        try batch.iterate(gpa, context, iteration, options);
    }
    assert(!batch.state.running());

    const published = probe.begin(site.io);
    for (lanes.rows, 0..) |row, lane| {
        const values = outcome.values[row.index() * n ..][0..n];
        for (values, 0..) |*value, unknown| value.* = batch.x[core.lanes.laneIndex(unknown, lane, count)];
        outcome.converged[row.index()] = batch.state.verdicts[lane] == .converged;
        outcome.iterations[row.index()] = batch.state.iterations[lane];
    }
    batch.deinit(gpa);
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, count) * n * @sizeOf(f64));
}
