//! The DC operating point: a circuit, one parameter row per lane and the
//! accuracy options in; per lane the unknowns where `f(x) = 0`, a verdict
//! and an iteration count out. Newton from zero with each device's junction
//! limiting and ngspice's acceptance, at most `itl1` iterations, one lane
//! batch at a time: every lane of a batch is the same circuit at its own
//! parameter row (a sweep point: one source at its own value), each solved
//! on its own, so a lane's bytes equal its run alone. One iteration is the
//! spine's five stages, each one region: evaluate (the iteration batches
//! linearised at the iterate), assemble (`J` and `r`), factor, solve
//! (`J dx = -r`), converge. The step-size plane is stamped once, before
//! the first iteration.
//! Cites: circuit-sim-by-hand `analyses/01-dc-operating-point.md` (the
//! requirements R2 and R3, Newton from zero with junction limiting);
//! ngspice `niiter.c` through the `spice-engine` skill, step 3; build brief
//! 4.5 (the analysis contract) and build order step 5; docs/ARCHITECTURE.md
//! sections 3 and 6.2.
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
//! - `pub const Outcome = struct`: where a lane batch's results go.
//! - `pub fn Batch(comptime T: type) type`: the working planes of one lane batch.
//!     - `pub fn init(gpa: Allocator, context: Context(T), lane_count: u32) Allocator.Error!Self`
//!     - `pub fn deinit(batch: *Self, gpa: Allocator) void`
//!     - `pub fn start(batch: *Self, context: Context(T), params: []const Params) void`
//!     - `pub fn iterate(batch: *Self, gpa: Allocator, context: Context(T), iteration: u16, options: newton.Options) Allocator.Error!void`
//! - `pub fn run(comptime technique: techniques.Tag, gpa: Allocator, context: Context(...), params: []const Params, outcome: Outcome) Allocator.Error!void`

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

/// Where a lane batch's results go, one row per lane, owned by the caller.
pub const Outcome = struct {
    /// Lane `l`'s unknowns at `solutions[l * n ..][0..n]`.
    solutions: []f64,
    verdicts: []newton.Verdict,
    iterations: []u16,
};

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
        /// parameter row, the iterate at zero, the step-size plane stamped
        /// (its batches linearised at zero), and zero as every limiting
        /// device's previous point.
        /// Asserts one parameter row per lane, each naming a source of the circuit or none.
        pub fn start(batch: *Self, context: Context(T), params: []const Params) void {
            const lanes = batch.lane_count;
            assert(params.len == lanes);
            const sources = context.circuit.voltage_sources.volts;
            for (sources, 0..) |volts, source| for (params, 0..) |row, lane| {
                const set = row.source != .none and row.source.index() == source;
                batch.volts[source * lanes + lane] = if (set) row.volts else volts;
            };
            for (params) |row| if (row.source != .none) assert(row.source.index() < sources.len);
            @memset(batch.x, 0);
            const c = context;
            assembly.linearize(.step_size, c.circuit, c.layout, &batch.stage, batch.x, c.pool, c.width, c.site);
            T.stampLinear(c.system, c.circuit, batch.stage, &batch.planes, batch.volts, c.pool, c.width, c.site);
            assembly.seedLimits(c.circuit, c.layout, &batch.stage, batch.x, c.pool);
        }

        /// Newton iteration `iteration` of every active lane, in the
        /// spine's five stages. A singular factor fails its lane; a lane
        /// that converges keeps its iterate from then on. Allocates only
        /// where a lane's sparse factor chooses its pivots afresh. Errors:
        /// `OutOfMemory`, after which the batch is not to be iterated.
        pub fn iterate(batch: *Self, gpa: Allocator, context: Context(T), iteration: u16, options: newton.Options) Allocator.Error!void {
            const c = context;
            const lanes = batch.lane_count;
            const n = c.system.unknown_count;
            const unknowns = batch.x[0 .. @as(usize, n) * lanes];
            assembly.linearize(.iteration, c.circuit, c.layout, &batch.stage, batch.x, c.pool, c.width, c.site);
            assembly.limitedLanes(c.circuit, c.layout, batch.stage, batch.state.limited);
            T.assemble(c.system, batch.stage, &batch.planes, unknowns, c.pool, c.width, c.site);

            const factored = probe.begin(c.site.io);
            const pairs = try direct.factor(c.linear, &batch.numeric, batch.planes.jacobian, c.accuracy, gpa, c.pool, c.width);
            batch.state.fail(batch.numeric.singular());
            probe.end(factored, c.site.io, c.site.ledger, c.site.worker, c.site.query, .factor, pairs);

            const solved = probe.begin(c.site.io);
            for (batch.step, batch.planes.residual) |*entry, residual| entry.* = -residual;
            direct.solve(c.linear, &batch.numeric, batch.step, c.pool, c.width);
            probe.end(solved, c.site.io, c.site.ledger, c.site.worker, c.site.query, .solve, lanes);

            const converged = probe.begin(c.site.io);
            newton.accept(&batch.state, unknowns, batch.step, c.system.voltage, iteration, options, c.pool, c.width);
            probe.end(converged, c.site.io, c.site.ledger, c.site.worker, c.site.query, .converge, lanes);
        }
    };
}

/// Runs one lane batch of operating points on `technique`, one parameter
/// row per lane, and writes every lane's unknowns, verdict and iteration
/// count into `outcome`. A lane that did not converge within `itl1`
/// iterations, or whose factor was singular, is `failed` and its unknowns
/// are its last iterate. Allocates its working planes from `gpa` and frees
/// them before it returns. Errors: `OutOfMemory`, with `outcome` untouched.
/// Asserts that `outcome` holds one row per lane.
pub fn run(
    comptime technique: techniques.Tag,
    gpa: Allocator,
    context: Context(techniques.Module(technique)),
    params: []const Params,
    outcome: Outcome,
) Allocator.Error!void {
    const T = techniques.Module(technique);
    const lanes: u32 = @intCast(params.len);
    const n: usize = context.system.unknown_count;
    assert(outcome.solutions.len == n * lanes);
    assert(outcome.verdicts.len == lanes);
    assert(outcome.iterations.len == lanes);
    var batch: Batch(T) = try .init(gpa, context, lanes);
    defer batch.deinit(gpa);
    batch.start(context, params);
    const options: newton.Options = .of(context.accuracy, context.accuracy.itl1);
    var iteration: u16 = 0;
    while (iteration < options.iterations_max and batch.state.running()) : (iteration += 1) {
        try batch.iterate(gpa, context, iteration, options);
    }
    assert(!batch.state.running());
    for (0..lanes) |lane| for (0..n) |unknown| {
        outcome.solutions[lane * n + unknown] = batch.x[unknown * lanes + lane];
    };
    @memcpy(outcome.verdicts, batch.state.verdicts);
    @memcpy(outcome.iterations, batch.state.iterations);
}
