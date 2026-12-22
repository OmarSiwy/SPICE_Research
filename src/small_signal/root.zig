//! The `small_signal` module: what every small-signal analysis shares, on
//! the circuit linearised at an operating point. A circuit, the technique's
//! system and operating points in; `G` and `C` there, the admittance
//! `G + jwC` of frequency lanes, frequency sweeps, the circuit's noise
//! sources and the parameter derivatives of its elements out. The analyses
//! of `src/analysis/` (`ac`, `noise`, `sp`, `pz`, `tf`, `sens`) are its
//! callers; each file is one transform. Re-exports only.
//! Cites: circuit-sim-by-hand `analyses/02` (the transfer function), `04`
//! (AC, pole-zero, two-ports) and `05` (noise and sensitivity, the adjoint);
//! build brief 4.5 and 4.6.
//!
//! Contents:
//! - `pub const Linearized`: `G` and `C` at a lane batch of operating points (`linearized.zig`).
//! - `pub const admittance`: `G + jwC` of frequency lanes (`admittance.zig`).
//! - `pub const Order`: the pivot order of one operating point, for its frequencies' factors (`order.zig`).
//! - `pub const segments`: the one driver of a frequency sweep: factor and solve in segments across the workers (`segments.zig`).
//! - `pub const Sweep`, `pub const Scale`: frequency sweeps (`sweep.zig`).
//! - `pub const noise_sources`: the circuit's noise sources and their densities (`noise_sources.zig`).
//! - `pub const parameters`: the circuit's parameters and the derivatives the core has of them (`parameters.zig`).

/// `G` and `C` at a lane batch of operating points.
pub const Linearized = @import("linearized.zig").Linearized;
/// `G + jwC` of frequency lanes.
pub const admittance = @import("admittance.zig");
/// The pivot order of one operating point.
pub const Order = @import("order.zig").Order;
/// The driver of a sweep's factors and solves.
pub const segments = @import("segments.zig");
/// A frequency sweep.
pub const Sweep = @import("sweep.zig").Sweep;
/// How a sweep spreads its points.
pub const Scale = @import("sweep.zig").Scale;
/// The circuit's noise sources.
pub const noise_sources = @import("noise_sources.zig");
/// The circuit's parameters and their derivatives.
pub const parameters = @import("parameters.zig");

// ---- tests ----

test {
    _ = @import("linearized.zig");
    _ = admittance;
    _ = @import("order.zig");
    _ = segments;
    _ = @import("sweep.zig");
    _ = noise_sources;
    _ = parameters;
}
