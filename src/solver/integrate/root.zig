//! The time-integration purpose. A step of a transient is: stage points,
//! each a Newton solve at a place `theta` in the step; then the time-grid
//! policy's verdict (`policy.zig`, ngspice's grid; the integrator gives it
//! only its order and error constant); then, on accept, the state commit
//! (`events.state.Planes.commit`) for the accepted lanes, the dense output
//! (`dense_output.zig`) and the defect audit (`defect.zig`); on reject, the
//! discard (`events.state.Planes.discard`), so the next attempt starts from
//! the committed state. A stage point gets a `Stage`, whose device state is
//! a read-only view: that a stage point never commits is a fact of the
//! types (`tests/compile_fail/stage_commits.zig`). The coefficient tables
//! of the incumbent (backward Euler, the trapezoid, Gear-2) are real; the
//! registered items here are contracts whose bodies are known gaps.
//! Re-exports, and the stage contract.
//! Cites: build brief 4.6, 4.7 and 2.5 items 2, 3 and 8.
//!
//! Contents:
//! - `pub const PublishedPoint = enum(u8)`: the point of a converged step a run publishes.
//! - `pub const Stage = struct`: what one stage point reads.
//! - `pub const coefficients`: `Method`, `Weights`, `weights`, `rate`.
//! - `pub const companion`: the per-lane companion system of a transient step.
//! - `pub const past`: `Past`, the history of charges or unknowns on a lane batch's grids.
//! - `pub const clock`: `Clock`, each lane's grid and the incumbent's step control.
//! - `pub const watch`: `Watch`, the crossings each lane watches and the check of one.
//! - `pub const dense_output`: `DenseOutput`, `hermite`.
//! - `pub const defect`: `samples`, `Ledger`, `worst`.
//! - `pub const elements`: a step's passes over every entry, in vectors at any lane count.
//! - `pub const policy`: ngspice's time-grid policy.
//! - `pub const trajectory`: the trajectory store (R8).
//! - `pub const step_machine`: B5 (a known gap).
//! - `pub const adjoint_noise`: A6 (a known gap).
//! - `pub const warped_envelope`: S4 (a known gap).
//! - `pub const PublishedPoint = enum(u8)`: the point of a converged step a run publishes.

const std = @import("std");
const assert = std.debug.assert;
const events = @import("events");

/// The coefficient tables of the incumbent's integrators.
pub const coefficients = @import("coefficients.zig");
/// The per-lane companion system of a transient step.
pub const companion = @import("companion.zig");
/// The history of a quantity on a lane batch's grids.
pub const past = @import("past.zig");
/// Each lane's grid, and the incumbent's step control over it.
pub const clock = @import("clock.zig");
/// The crossings each lane watches, and the check of a located one.
pub const watch = @import("watch.zig");
/// The interpolant every accepted step exposes.
pub const dense_output = @import("dense_output.zig");
/// The defect audit and its charge ledger.
pub const defect = @import("defect.zig");
/// A step's passes over every entry, in vectors at any lane count.
pub const elements = @import("elements.zig");
/// ngspice's time-grid policy.
pub const policy = @import("policy.zig");
/// The trajectory store.
pub const trajectory = @import("trajectory.zig");
/// B5, the step machine.
pub const step_machine = @import("step_machine.zig");
/// A6, adjoint sampled noise.
pub const adjoint_noise = @import("adjoint_noise.zig");
/// S4, the warped envelope.
pub const warped_envelope = @import("warped_envelope.zig");

/// Which point of a converged step is published: ngspice's, before Newton's
/// last update, or the one after it, with its charges and their rates
/// (`plan.PublishedPoint`, by the same tag names).
pub const PublishedPoint = enum(u8) { ngspice, updated };

/// What one stage point of a step reads: where it sits in the step, the
/// weights that turn its charge history into `dq/dt`, and the committed
/// device state, read-only. Nothing a stage point holds can commit state.
pub const Stage = struct {
    /// The stage's place in the step, in (0, 1].
    theta: f64,
    weights: coefficients.Weights,
    state: events.state.View,
};

comptime {
    // A stage holds no mutable pointer: its state is a view.
    for (@typeInfo(Stage).@"struct".field_types) |field| switch (@typeInfo(field)) {
        .pointer => |pointer| assert(pointer.attrs.@"const"),
        else => {},
    };
    assert(@FieldType(Stage, "state") == events.state.View);
}

// ---- tests ----

test {
    _ = coefficients;
    _ = companion;
    _ = past;
    _ = clock;
    _ = watch;
    _ = dense_output;
    _ = defect;
    _ = elements;
    _ = policy;
    _ = trajectory;
    _ = step_machine;
    _ = adjoint_noise;
    _ = warped_envelope;
}
