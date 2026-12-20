//! The steady-state purpose: what a periodic steady state is solved with,
//! apart from the circuit. The fast axis (sample times, the spectral
//! derivative, the transforms between samples and harmonics), the
//! shooting-Newton update on a monodromy matrix, and the restarted GMRES
//! the harmonic-balance and periodic small-signal systems are solved with,
//! the caller answering its requests. The analyses (`src/analysis/pss.zig`,
//! `pac.zig`, `pnoise.zig`) evaluate the devices and drive these. Re-exports only.
//! Cites: build brief 3 ("shooting or harmonic balance for periodic steady
//! state") and decision 6.4 (periodic steady state is the analysis,
//! shooting and harmonic balance its solvers); docs/DECISIONS.md P-series.
//!
//! Contents:
//! - `pub const spectral`: the fast axis.
//! - `pub const shooting`: the shooting-Newton update, driven and autonomous.
//! - `pub const gmres`: restarted, right-preconditioned GMRES by requests.

/// The fast axis: `D`, the transforms between samples and harmonics.
pub const spectral = @import("spectral.zig");
/// The shooting-Newton update on a monodromy matrix.
pub const shooting = @import("shooting.zig");
/// Restarted GMRES, the caller answering its requests.
pub const gmres = @import("gmres.zig");

// ---- tests ----

test {
    _ = spectral;
    _ = shooting;
    _ = gmres;
}
