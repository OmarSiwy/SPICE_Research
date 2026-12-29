//! The steady-state purpose: what a periodic steady state is solved with,
//! apart from the circuit. The fast axis (sample times, the spectral
//! derivative, the transforms between samples and harmonics), the
//! shooting-Newton update by products with a period's map; the harmonic-balance and
//! periodic small-signal systems are solved by the linear purpose's flexible
//! GMRES (`solver.linear.gmres`). The analyses (`src/analysis/pss.zig`,
//! `pac.zig`, `pnoise.zig`) evaluate the devices and drive these. Re-exports only.
//! Cites: build brief 3 ("shooting or harmonic balance for periodic steady
//! state") and decision 6.4 (periodic steady state is the analysis,
//! shooting and harmonic balance its solvers); docs/DECISIONS.md P-series.
//!
//! Contents:
//! - `pub const spectral`: the fast axis.
//! - `pub const shooting`: the shooting-Newton update, driven and autonomous.

/// The fast axis: `D`, the transforms between samples and harmonics.
pub const spectral = @import("spectral.zig");
/// The shooting-Newton update by products with a period's map.
pub const shooting = @import("shooting.zig");

// ---- tests ----

test {
    _ = spectral;
    _ = shooting;
}
