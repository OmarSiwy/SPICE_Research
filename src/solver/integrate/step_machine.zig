//! B5, the step machine: registered item 2 of build brief 2.5, mode class.
//! A circuit, a stimulus and the accuracy options in; the accepted points,
//! the events, the rejections and the defect audit out. Three parts, each
//! on a contract that exists:
//! - The integrator is chosen by cost: TR-BDF2 when a step's overhead
//!   `sigma` and a Newton iteration's cost `c` satisfy
//!   `sigma (N_trap - N_tb) > c (I_tb - I_trap)`, which the digital share
//!   predicts; the trapezoid otherwise (`coefficients.zig`).
//! - Breakpoints are landed by clipping (`events.breakpoints`); a state
//!   event is located as a root of the step's dense output
//!   (`dense_output.zig`, `events.locate`) and checked by one device
//!   evaluation there; a failed check rejects the step and clips it to the
//!   event (decision 6.12). There is no joint solve for the crossing time.
//! - Each accepted step's defect is sampled at its Gauss points and carried
//!   in the per-row ledger across slabs (`defect.zig`); the worst defect is
//!   published with the result as an audit, never used as the step control.
//! Stage points read device state through `events.state.View` only; the
//! state update commits at an accepted point, and a rejected step discards.
//!
//! Admitted (`plan.Item.step_machine`): a transient with a digital share
//! and no oscillator hint. Fallback: the trapezoid and Gear-2 on ngspice's
//! grid (`plan.Integrator.trapezoid_gear2`). Oracle (brief 4.10): B5
//! against the trapezoid at matched accuracy; for events, located against
//! landed. The body is a known gap, `step_machine` (docs/TESTING.md); the
//! TR-BDF2 to adapt is ESpice `development` `src/analysis/tran/trbdf2.zig`.
//!
//! Kill experiment (round 2 `RESEARCH-challengers-v2.md`, B5): ESpice's
//! `d2_plain` and `d2_twin` twins and the RC ladder; dead if the audit
//! misses the ladder failure, or if located events differ from landed ones
//! by more than the deck's tolerance. Run in part: round 3
//! (`timescales/REPORT.md`, reproduced by `audit/AUDIT.md`) finds the audit
//! catches the ladder failure, so that condition is not met; matched
//! accuracy against the trapezoid is open (round 4 `oracle`: ngspice's
//! trapezoid 584 points at 1.94 mV against TR-BDF2's 165 steps at 3.8 mV).
//! Cites: build brief 2.5 item 2, 4.7, 4.10 and decision 6.12.
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const Integrator = enum(u8)`: what the cost rule chooses between.
//! - `pub const Params = struct`: one transient: a source steps at t = 0.
//! - `pub const Trace = struct`: what a run writes, into the caller's buffers.
//! - `pub const Error = error{NotBuilt}`
//! - `pub fn run(gpa: Allocator, circuit: *const Circuit, params: Params, accuracy: core.Accuracy, trace: *Trace) Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Circuit = core.circuit.Circuit;

/// The planner's tag for this item (`plan.Item`).
pub const item = .step_machine;
/// Its class (`plan.Class`): it changes the published time grid.
pub const class = .mode;
/// A transient's codes (A03's box): R1 and R2 for the charge-form residual
/// and both Jacobians, R4 for a consistent start.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .index_one });

/// The integrators the cost rule chooses between.
pub const Integrator = enum(u8) { trapezoid, tr_bdf2 };

/// One transient: the circuit starts at its operating point and one
/// voltage source steps to a new value at t = 0.
pub const Params = struct {
    /// The source that steps, as its row of `circuit.voltage_sources`.
    source: u32,
    /// The value it steps to, in volts.
    volts: f64,
    /// The end of the run, in seconds.
    end: f64,
};

/// What a run writes. The caller owns the buffers; their lengths are the capacity.
pub const Trace = struct {
    /// Each accepted point's time, in seconds.
    times: []f64,
    /// `values[point * unknown_count + unknown]`.
    values: []f64,
    point_count: u32 = 0,
    rejections: u32 = 0,
    /// The largest defect over the run (`defect.worst`), published as the audit.
    audit: f64 = 0,
};

/// Why a run did not happen.
pub const Error = error{
    /// The step machine is not built.
    NotBuilt,
};

/// Runs the transient of `params` on `circuit`. Not built: fails with
/// `error.NotBuilt` (known gap `step_machine`). Asserts a positive end and
/// buffers that hold at least two points.
pub fn run(gpa: Allocator, circuit: *const Circuit, params: Params, accuracy: core.Accuracy, trace: *Trace) Error!void {
    assert(params.end > 0);
    assert(trace.values.len >= 2 * circuit.unknown_count);
    _ = gpa;
    _ = accuracy;
    return error.NotBuilt;
}
