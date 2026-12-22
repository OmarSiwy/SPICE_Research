//! What a run took, in the forecast's terms: its report and its ledger in;
//! the rounds of each query out. With the probe compiled out the ledger is
//! empty, and an operating point's rounds are its Newton iterations alone,
//! without the evaluations its start took.
//! Cites: docs/DECISIONS.md FC3 (what a round is).
//!
//! Contents:
//! - `pub const Taken = struct`: the rounds of one query.
//! - `pub fn roundsOf(extent: forecast.Extent, circuit: *const Circuit, ledger: *const probe.Ledger, row: core.QueryId, steps: registry.analysis.Steps, iterations: u64) Taken`
//! - `pub fn setUp(ledger: *const probe.Ledger, rows: u32) ?f64`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const forecast = @import("forecast");
const probe = @import("probe");
const registry = @import("registry");
const Circuit = core.circuit.Circuit;

/// The rounds of one query, as `forecast.Rounds` counts them.
pub const Taken = struct { steps: u64, iterations: u64 };

/// The rounds query `row` of a run took: `steps` and `iterations` are its
/// report's. An iteration of an operating point or a sweep is one
/// evaluation of every device, wherever the ledger counted them.
pub fn roundsOf(extent: forecast.Extent, circuit: *const Circuit, ledger: *const probe.Ledger, row: core.QueryId, steps: registry.analysis.Steps, iterations: u64) Taken {
    if (extent == .tran) return .{ .steps = @max(1, @as(u64, steps.accepted) + steps.rejected), .iterations = steps.iterations };
    const least = forecast.least(extent);
    if (extent == .ac) return .{ .steps = least, .iterations = 0 };
    var devices: u64 = 0;
    for (circuit.batches) |batch| devices += batch.instance_count;
    const evaluated = ledger.totals(row, .evaluate).items;
    const passes = if (devices > 0 and evaluated > 0) @divCeil(evaluated, devices) else iterations;
    return .{ .steps = least, .iterations = @max(1, passes) };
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
