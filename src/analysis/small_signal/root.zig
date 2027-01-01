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
//! - `pub const Context`: what a lane batch of small-signal rows runs on (`linearized.zig`).
//! - `pub const Linearized`: `G` and `C` at a lane batch of operating points (`linearized.zig`).
//! - `pub const admittance`: `G + jwC` of frequency lanes (`admittance.zig`).
//! - `pub const Order`: the pivot order of one operating point, for its frequencies' factors (`order.zig`).
//! - `pub const Factors`: those factors of a whole sweep (`factors.zig`).
//! - `pub const stretches`: a sweep cut into pieces that fit a cache, a worker each (`stretches.zig`).
//! - `pub const Sweep`, `pub const Scale`, `pub const Drive`: frequency sweeps, and the sources that carry the signal (`sweep.zig`).
//! - `pub const noise_sources`: the circuit's noise sources and their densities (`noise_sources.zig`).
//! - `pub const flicker`: the 1/f part of a density, at a frequency and between two (`flicker.zig`).
//! - `pub const changed`: a circuit with one device parameter moved, and its differences (`changed.zig`).
//! - `pub const sampled_noise`: the variance noise gives an unknown at an instant of a transient (`sampled_noise.zig`).
//! - `pub const bilinear`: what devices' admittances do between two phasors, and its gradient by the operating point (`bilinear.zig`).
//! - `pub const parameters`: the circuit's parameters and the derivatives the core has of them (`parameters.zig`).

/// What a lane batch of small-signal rows runs on.
pub const Context = @import("linearized.zig").Context;
/// `G` and `C` at a lane batch of operating points.
pub const Linearized = @import("linearized.zig").Linearized;
/// `G + jwC` of frequency lanes.
pub const admittance = @import("admittance.zig");
/// The pivot order of one operating point.
pub const Order = @import("order.zig").Order;
/// The complex factors of a sweep at one operating point.
pub const Factors = @import("factors.zig").Factors;
/// A sweep cut into pieces that fit a cache, a worker each.
pub const stretches = @import("stretches.zig");
/// A frequency sweep.
pub const Sweep = @import("sweep.zig").Sweep;
/// How a sweep spreads its points.
pub const Scale = @import("sweep.zig").Scale;
/// See `sweep.zig`.
pub const Drive = @import("sweep.zig").Drive;
/// The circuit's noise sources.
pub const noise_sources = @import("noise_sources.zig");
/// The 1/f part of a noise density.
pub const flicker = @import("flicker.zig");
/// A circuit with one device parameter moved.
pub const changed = @import("changed.zig");
/// What devices' admittances do between two phasors, and its gradient.
pub const bilinear = @import("bilinear.zig");
/// The variance noise gives an unknown at an instant of a transient.
pub const sampled_noise = @import("sampled_noise.zig");
/// The circuit's parameters and their derivatives.
pub const parameters = @import("parameters.zig");

// ---- tests ----

test {
    _ = @import("linearized.zig");
    _ = admittance;
    _ = @import("order.zig");
    _ = @import("factors.zig");
    _ = stretches;
    _ = @import("sweep.zig");
    _ = noise_sources;
    _ = flicker;
    _ = sampled_noise;
    _ = parameters;
    _ = changed;
    _ = bilinear;
}
