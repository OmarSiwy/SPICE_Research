//! The time of a plan before it runs: a placement, the machine file and the
//! problem's features in; the nanoseconds of every region the prices of
//! `cost.zig` cover, out. It decides nothing: `place.zig` has chosen.
//! Cites: build brief 4.9 ("Price from measured rows") and 4.11 (the
//! estimate beside the ledger's actual time).
//!
//! Contents:
//! - `pub fn nanoseconds(linear: planning.Linear, where: planning.Placement, machine: *const Machine, features: *const Features) [probe.region_count]?f64`

const std = @import("std");
const assert = std.debug.assert;
const probe = @import("probe");
const planning = @import("plan.zig");
const cost = @import("cost.zig");
const holding = @import("holding.zig");
const Machine = @import("machine.zig").Machine;
const Features = @import("features.zig").Features;

/// The nanoseconds of every region a row of the machine file prices, for
/// the solver `linear` and the placement `where`; null for every other region. A lane batch priced
/// by measured lane rows gets none: those rows time the batch whole.
pub fn nanoseconds(linear: planning.Linear, where: planning.Placement, machine: *const Machine, features: *const Features) [probe.region_count]?f64 {
    const host = &machine.host;
    const lanes: f64 = @floatFromInt(features.lanes);
    const passes: f64 = @floatFromInt(features.passes());
    const refactors: f64 = @floatFromInt(features.refactors());
    const host_evaluate = cost.hostEvaluate(host, features, where.threads);
    const host_factor = cost.hostFactor(host, features, where.threads);
    const host_solve = cost.hostSolve(host, features);
    var microseconds: [probe.region_count]?f64 = @splat(null);

    if (where.evaluate == .cpu) {
        if (features.models.len > 0) microseconds[@backingInt(probe.Region.evaluate)] = passes * lanes * host_evaluate;
    }

    if (linear == .held_factor) {
        // Whatever the machine file says of factors: its prices are its own (`holding.zig`).
        const solve = 1e-3 * holding.directionsNanoseconds(features, features.held_entries.?);
        microseconds[@backingInt(probe.Region.solve)] = refactors * lanes * solve;
        microseconds[@backingInt(probe.Region.factor)] = lanes * holding.factors_a_run * holding.directions_a_factor * solve / holding.directions_a_solve;
    } else if (where.factor == .cpu) {
        if (host_factor) |one| microseconds[@backingInt(probe.Region.factor)] = refactors * lanes * one;
        if (host_solve) |one| microseconds[@backingInt(probe.Region.solve)] = refactors * lanes * one;
    }

    var priced: [probe.region_count]?f64 = undefined;
    for (&priced, microseconds) |*slot, time| slot.* = if (time) |value| value * 1e3 else null;
    if (std.debug.runtime_safety) for (priced) |slot| if (slot) |value| {
        assert(std.math.isFinite(value));
        assert(value >= 0);
    };
    return priced;
}
