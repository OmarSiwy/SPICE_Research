//! The time-integration purpose. An attempt at a step is a Newton solve at
//! its end; then the time-grid policy's verdict (`policy.zig`, ngspice's
//! grid; the integrator gives it only its order and error constant); then,
//! on accept, the device state's end of the step (`events.state.Planes.settle`)
//! and the dense output (`dense_output.zig`). The coefficient tables are
//! backward Euler's, the trapezoid's and Gear-2's. Re-exports only.
//! Cites: build brief 4.6 and 4.7.
//!
//! Contents:
//! - `pub const coefficients`: `Method`, `Weights`, `weights`.
//! - `pub const companion`: the per-lane companion system of a transient step.
//! - `pub const past`: `Past`, the history of charges or unknowns on a lane batch's grids.
//! - `pub const clock`: `Clock`, each lane's grid and the incumbent's step control.
//! - `pub const watch`: `Watch`, the crossings each lane watches and the check of one.
//! - `pub const dense_output`: `Ends`, `interpolate`, `cubicOf`.
//! - `pub const elements`: a step's passes over every entry, in vectors at any lane count.
//! - `pub const policy`: ngspice's time-grid policy.
//! - `pub const published`: which point of a converged step a run publishes.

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
/// A step's passes over every entry, in vectors at any lane count.
pub const elements = @import("elements.zig");
/// ngspice's time-grid policy.
pub const policy = @import("policy.zig");
/// Which point of a converged step a run publishes.
pub const published = @import("published.zig");

// ---- tests ----

test {
    _ = coefficients;
    _ = companion;
    _ = past;
    _ = clock;
    _ = watch;
    _ = dense_output;
    _ = elements;
    _ = policy;
    _ = published;
}
