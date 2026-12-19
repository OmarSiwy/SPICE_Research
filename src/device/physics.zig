//! Physical constants of the device models: nothing in, SI values out.
//! Cites: the 2019 SI definitions (both values are exact); the same digits
//! as circuit-sim-by-hand `scripts/models.py`, so fixtures generated from
//! that script and these models share their constants.
//!
//! Contents:
//! - `pub const boltzmann: f64`: in joules per kelvin.
//! - `pub const elementary_charge: f64`: in coulombs.
//! - `pub inline fn thermalVoltage(temperature: f64) f64`: `kT/q`, in volts.

const std = @import("std");

/// The Boltzmann constant, in joules per kelvin.
pub const boltzmann: f64 = 1.380649e-23;

/// The elementary charge, in coulombs.
pub const elementary_charge: f64 = 1.602176634e-19;

/// The thermal voltage `kT/q` at `temperature` kelvin, in volts. Kernel
/// bodies call it, so it holds no assertion: a GPU image has no panic path.
pub inline fn thermalVoltage(temperature: f64) f64 {
    return boltzmann * temperature / elementary_charge;
}

// ---- tests ----

test thermalVoltage {
    // Oracle: 00-shared-example.md section 1, "V_T = kT/q = 25.852 mV" at 300 K.
    try std.testing.expectApproxEqAbs(@as(f64, 25.852e-3), thermalVoltage(300), 0.5e-6);
}
