//! The DC operating point: a circuit, one parameter row per lane and the
//! accuracy options in; per lane the unknowns where `f(x) = 0`, whether it
//! converged, an iteration count and how the ladder reached it out, written
//! into the session's rows. Newton from zero with each device's limiting and
//! ngspice's acceptance, its nodesets held until it first passes and then
//! released; a lane plain Newton does not settle within `itl1` climbs the
//! continuation ladder (gmin stepping, then source stepping) on its own.
//! One lane batch at a time: every lane of a batch is the same circuit at
//! its own parameter row (a sweep point: one source or instance field at
//! its own value, and its own nodesets), each solved on its own by the
//! shared operating-point batch (`operating_point.zig`), so a lane's bytes
//! equal its run alone. The batch's spine, each stage one region: its lanes gathered,
//! its planes made and its nodesets found (`schedule`); the step-size
//! plane, once (`evaluate`, `stamp_linear`); then per iteration evaluate
//! (the iteration batches linearised at the iterate), assemble (`J` and
//! `r`, then the terms of the lanes on a rung or holding nodesets), factor,
//! solve (`J dx = -r`), converge (the lanes a limit hook moved, the
//! acceptance test, and each lane whose solve ended taking its next rung);
//! and last its results written into the session's rows and its planes
//! freed (`output`).
//! Cites: circuit-sim-by-hand `analyses/01-dc-operating-point.md` (the
//! requirements R2 and R3, Newton from zero with junction limiting);
//! ngspice `niiter.c` through the `spice-engine` skill, step 3, and
//! `cktop.c` (the ladder, `solver.nonlinear.continuation`); build brief
//! 4.5 (the analysis contract), 4.6 (nodeset handling costs O(nodesets)),
//! 4.11 (converge holds limiting and the acceptance test; schedule holds
//! lane gathering) and build order step 5; docs/ARCHITECTURE.md sections 3
//! and 6.2; docs/DECISIONS.md C1 to C8.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const family`, `pub const static`, `pub const reduces`
//! - `pub const SourceId`, `pub const Nodeset`, `pub const Params`: a source, a held node, one operating point (`operating_point.zig`).
//! - `pub const iterations_estimate`: the planner's guess of Newton iterations.
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub const Context`, `pub const Batch`, `pub const Census`, `pub const Estimator`: what one lane batch runs on, its working planes, what P4's pass did and how its lanes are factored (`operating_point/`).
//! - `pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const technique = @import("technique");
const registry = @import("registry");
const operating_point = @import("operating_point");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "op";

/// R2 (an analytic `G`) and R3 (continuous first derivatives), as A01's
/// requirement box states them.
pub const requires: core.requirements.Set = .initMany(&.{ .analytic_jacobians, .smoothness });

/// The lane family the planner prices a batch of operating points as.
pub const family = .operating_point;

/// It reads no charge: a session of such analyses alone is solved on the
/// pattern without the capacitors (`technique.staticUnknowns`).
pub const static = true;

/// Every matrix it factors goes through `linear.direct`, so a session of
/// such analyses is solved without the nodes that ideal sources fix.
pub const reduces = true;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = operating_point.SourceId;

/// A node the first solve of an operating point holds near a value.
pub const Nodeset = operating_point.Nodeset;

/// One operating point: the circuit, or one source or instance field at
/// another value, and its nodesets.
pub const Params = operating_point.Point;

/// What one lane batch runs on.
pub const Context = operating_point.Context;

/// The working planes of one lane batch.
pub const Batch = operating_point.Batch;

/// What P4's wave-order pass did on a batch.
pub const Census = operating_point.Census;

/// One factor per lane, or B4's shared nominal factor.
pub const Estimator = operating_point.Estimator;

/// Newton iterations the planner may expect of one cold operating point:
/// the collection's own count for the shared example from zero with
/// junction limiting (A01, "11 with junction limiting"). An estimate of
/// work, never a limit.
pub const iterations_estimate = 11;

/// An operating point needs nothing run before it.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    _ = params;
    return .{};
}

/// Runs one lane batch of operating points on `technique`: lane `l` is the
/// session row `lanes.rows[l]` at its row of `table`. Writes into that row
/// of `outcome` the lane's unknowns, whether it converged, its Newton
/// iterations over every rung (saturated at the table's width) and its
/// ladder record. A lane that did not converge on any rung of the ladder
/// did not converge, and its values are its last iterate. Allocates its
/// working planes from `gpa` and frees them before it returns. Errors:
/// `OutOfMemory`, with `outcome` untouched.
/// Asserts that `outcome` holds the circuit's unknowns for every row.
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
    const n: usize = context.system.unknown_count;
    assert(outcome.values.len == outcome.converged.len * n);
    assert(outcome.iterations.len == outcome.converged.len);
    assert(outcome.continuation.len == outcome.converged.len);

    const gathered = probe.begin(site.io, site.ledger);
    var batch: Batch(T) = try .init(gpa, context, count);
    errdefer batch.deinit(gpa);
    const points = try gpa.alloc(Params, count);
    defer gpa.free(points);
    for (points, 0..) |*point, lane| point.* = table[lanes.parameterRow(lane)];
    try batch.prepare(gpa, context, points);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, count);

    batch.stampStepSize(context);
    // A start is for one point that holds no node: what is held has its own way there.
    const start = if (outcome.starts.len > 0 and count == 1 and points[0].nodesets.len + points[0].held.len == 0) outcome.starts[lanes.rows[0].index() * n ..][0..n] else &.{};
    if (start.len > 0 and !std.math.isNan(start[0])) try solveFrom(gpa, context, &batch, points[0], start) else try batch.solve(gpa, context);

    const published = probe.begin(site.io, site.ledger);
    for (lanes.rows, 0..) |row, lane| {
        const values = outcome.values[row.index() * n ..][0..n];
        for (values, 0..) |*value, unknown| value.* = batch.x[laneIndex(unknown, lane, count)];
        outcome.remember(&batch.stage, lane, row);
        const record = batch.ladder.records[lane];
        outcome.converged[row.index()] = batch.state.verdicts[lane] == .converged;
        outcome.tellSolves(row, record.total(), batch.numeric.totals(), record.small_pivot);
        outcome.continuation[row.index()] = record;
        assert(outcome.converged[row.index()] == (record.converged_on != null));
    }
    batch.deinit(gpa);
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, count) * n * @sizeOf(f64));
}

// ---- private ----

/// Solves the one lane of `batch`, just made ready at `point`, as a sweep solves the point behind one whose unknowns were
/// `start` (`Batch.solveNext`): Newton from there, and the way of a point alone where that ends nowhere.
fn solveFrom(gpa: Allocator, context: Context(technique), batch: *Batch(technique), point: Params, start: []const f64) Allocator.Error!void {
    assert(start.len + 1 == batch.x.len);
    const last = try gpa.alloc(f64, batch.x.len);
    defer gpa.free(last);
    @memcpy(last[0..start.len], start);
    last[start.len] = 0; // ground
    batch.ladder.settle(0, 0);
    batch.state.verdicts[0] = .converged;
    try batch.solveNext(gpa, context, point, last);
    if (batch.state.verdicts[0] == .converged) try batch.judge(gpa, context, 0);
}
