//! What a run took, in the forecast's terms: its report and its ledger in;
//! the rounds of each query out. With the probe compiled out the ledger is
//! empty, and an operating point's rounds are its Newton iterations alone,
//! without the evaluations its start took.
//! Cites: docs/DECISIONS.md FC3 (what a round is), FC14 (the share awake).
//!
//! Contents:
//! - `pub const Taken = struct`: the rounds of one query.
//! - `pub fn roundsOf(extent: forecast.Extent, circuit: *const Circuit, replaying: ?*const plan.Features, ledger: *const probe.Ledger, row: core.QueryId, steps: registry.analysis.Steps, iterations: u64) Taken`
//! - `pub const StageTaken = struct`: one stage of a run beside its forecast.
//! - `pub fn stagesOf(told: *const forecast.Forecast, took: Taken, ledger: *const probe.Ledger, row: core.QueryId) [forecast.run_regions.len]StageTaken`
//! - `pub fn setUp(ledger: *const probe.Ledger, rows: u32) ?f64`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const forecast = @import("forecast");
const plan = @import("plan");
const probe = @import("probe");
const registry = @import("registry");
const Circuit = core.circuit.Circuit;

/// The rounds of one query, as `forecast.Rounds` counts them, and the share
/// of the transistors that replay takes which each iteration evaluated; null
/// without replay, or without a probe to count them.
pub const Taken = struct { steps: u64, iterations: u64, awake: ?f64 = null };

/// One stage of a run beside its forecast: the seconds its price gives the
/// rounds the run took, and the seconds the ledger holds, over every worker.
pub const StageTaken = struct { stage: probe.Region, priced_seconds: f64, taken_seconds: f64 };

/// The rounds query `row` of a run took: `steps` and `iterations` are its
/// report's, `replaying` the features of a run whose plan replays. An iteration of an operating point or a sweep is one
/// evaluation of every device, wherever the ledger counted them.
pub fn roundsOf(extent: forecast.Extent, circuit: *const Circuit, replaying: ?*const plan.Features, ledger: *const probe.Ledger, row: core.QueryId, steps: registry.analysis.Steps, iterations: u64) Taken {
    if (extent == .tran) return .{
        .steps = @max(1, @as(u64, steps.accepted) + steps.rejected),
        .iterations = steps.iterations,
        .awake = if (replaying) |features| awakeOf(features, ledger, row, steps.iterations) else null,
    };
    const least = forecast.least(extent);
    if (extent == .ac) return .{ .steps = least, .iterations = 0 };
    var devices: u64 = 0;
    for (circuit.batches) |batch| devices += batch.instance_count;
    const evaluated = ledger.totals(row, .evaluate).items;
    const passes = if (devices > 0 and evaluated > 0) @divCeil(evaluated, devices) else iterations;
    return .{ .steps = least, .iterations = @max(1, passes) };
}

/// Every stage of query `row` that `told` prices, beside what it took: where
/// a price is wrong shows here, whatever the rounds were. Zeros taken without a probe.
pub fn stagesOf(told: *const forecast.Forecast, took: Taken, ledger: *const probe.Ledger, row: core.QueryId) [forecast.run_regions.len]StageTaken {
    var stages: [forecast.run_regions.len]StageTaken = undefined;
    for (&stages, told.pricedStages(took.steps, took.iterations, took.awake), told.terms) |*stage, priced, term| stage.* = .{
        .stage = term.region,
        .priced_seconds = priced,
        .taken_seconds = @as(f64, @floatFromInt(ledger.totals(row, term.region).nanoseconds)) * 1e-9,
    };
    return stages;
}

/// The seconds a run of `rows` rows spent planning and on its symbolic step; null without a probe.
pub fn setUp(ledger: *const probe.Ledger, rows: u32) ?f64 {
    if (!probe.enabled) return null;
    assert(rows >= 1);
    var nanoseconds: u64 = 0;
    for (0..rows) |row| for ([_]probe.Region{ .plan, .symbolic }) |region| {
        nanoseconds += ledger.totals(.from(row), region).nanoseconds;
    };
    return @as(f64, @floatFromInt(nanoseconds)) * 1e-9;
}

// ---- private ----

/// The share of the transistors replay takes that each of `iterations`
/// evaluated, by the ledger's count; batches it does not take are evaluated
/// whole beside them. Null without a probe, and where nothing can sleep.
fn awakeOf(features: *const plan.Features, ledger: *const probe.Ledger, row: core.QueryId, iterations: u64) ?f64 {
    var sleepers: u64 = 0;
    var whole: u64 = 0;
    for (features.models) |model| (if (model.replays) &sleepers else &whole).* += model.instances;
    if (!probe.enabled or sleepers == 0 or iterations == 0) return null;
    const evaluated: f64 = @floatFromInt(ledger.totals(row, .evaluate).items -| whole * iterations);
    return @min(1, evaluated / @as(f64, @floatFromInt(sleepers * iterations)));
}
