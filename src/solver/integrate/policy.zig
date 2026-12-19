//! The time-grid policy, kept apart from the integrator: ngspice's grid,
//! the incumbent's. Per charge state and lane, the charges at the last four
//! points, the rates at the last two and the last three steps, with the
//! method's order and error constant (all it reads of an integrator) and
//! the accuracy options in; per lane whether the step stands and the next
//! step out. Breakpoints and a partition's step bound clip that step after
//! (`events.breakpoints.clip`). ngspice's grid is one policy: TR-BDF2 brings
//! its own error estimate (`step_machine.zig`), and a multirate partition
//! would bring another. The body is a known gap, `ngspice_grid_policy`
//! (docs/TESTING.md), until the transient analysis that calls it is built.
//! Cites: build brief 4.7 ("keep the integrator separate from the time-grid
//! policy"); ngspice `cktterr.c`, `ckttrunc.c` and `dctran.c` (accept when
//! the bound exceeds 0.9 h, next step min(2 h, bound)) through the
//! `spice-engine` skill's NUMERICS.md, "Local truncation error"; ESpice
//! `development` `src/analysis/tran/integrator.zig` (`stepBound`) at a5364cd.
//!
//! Contents:
//! - `pub const History = struct`: the charges, rates and steps the bound reads.
//! - `pub const Verdict = struct`: one lane's outcome.
//! - `pub const Error = error{NotBuilt}`
//! - `pub fn judge(method: coefficients.Method, history: History, accuracy: core.Accuracy, verdicts: []Verdict) Error!void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const coefficients = @import("coefficients.zig");

/// What ngspice's bound reads of one step, per charge state and lane.
pub const History = struct {
    /// `charges[k][state * lane_count + lane]`: the charge `k` points back,
    /// `k = 0` the step's new point.
    charges: [4][]const f64,
    /// `rates[k]`: `dq/dt` at the new point (`k = 0`) and the one before.
    rates: [2][]const f64,
    /// `steps[k][lane]`: the step `k` back, `k = 0` the step just taken.
    steps: [3][]const f64,
    lane_count: u32,
};

/// One lane's outcome of a step.
pub const Verdict = struct {
    /// Whether the step stands; a rejected one is taken again at `next`.
    accept: bool,
    /// The next step, in seconds, before breakpoints and bounds clip it.
    next: f64,
};

/// Why a policy cannot judge.
pub const Error = error{
    /// ngspice's bound and acceptance are not ported.
    NotBuilt,
};

/// Judges each lane's step: the bound of each charge state from its
/// divided difference and the error constant, the smallest over states,
/// accept when it exceeds 0.9 of the step, next step at most twice the
/// step. Not built: fails with `error.NotBuilt` (known gap
/// `ngspice_grid_policy`). Asserts one verdict per lane.
pub fn judge(method: coefficients.Method, history: History, accuracy: core.Accuracy, verdicts: []Verdict) Error!void {
    assert(verdicts.len == history.lane_count);
    assert(method.order() <= 2);
    _ = accuracy;
    return error.NotBuilt;
}
