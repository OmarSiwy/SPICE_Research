//! The `periodic` module: what the periodic analyses share, on the
//! circuit's own devices. A circuit, the technique's system and one
//! period's start or samples in; the shooting flow's period with its
//! monodromy, harmonic balance's samples, and the conversion matrix of a
//! periodic small-signal analysis out. The analyses of `src/analysis/`
//! (`pss`, `pac`, `pnoise`) are its callers; each file is one transform,
//! generic over the technique as `small_signal` is. Re-exports only.
//! Cites: circuit-sim-by-hand `analyses/07` (harmonic balance), `08`
//! (shooting) and `09` (PAC, PNOISE); build brief 3 (decision 6.4: the
//! periodic steady state is the analysis, shooting and harmonic balance
//! its solvers); docs/DECISIONS.md P-series.
//!
//! Contents:
//! - `pub const Flow`: one period of the trapezoid with its sensitivities, a lane batch (`flow.zig`).
//! - `pub const Balance`, `pub const BalanceResult`, `pub const Hold`: harmonic balance of one query (`balance.zig`).
//! - `pub const Conversion`, `pub const Direction`, `pub const samplesOf`: the conversion matrix of an orbit, for PAC and PNOISE (`conversion.zig`).

/// One period of the shooting flow.
pub const Flow = @import("flow.zig").Flow;
/// Harmonic balance of one query.
pub const Balance = @import("balance.zig").Balance;
/// What one harmonic-balance solve reached.
pub const BalanceResult = @import("balance.zig").Result;
/// A source held through the period.
pub const Hold = @import("balance.zig").Hold;
/// The conversion matrix of a periodic orbit.
pub const Conversion = @import("conversion.zig").Conversion;
/// How many samples a published orbit has.
pub const samplesOf = @import("conversion.zig").samplesOf;
/// A forward or a transposed solve of the conversion matrix.
pub const Direction = @import("conversion.zig").Direction;

// ---- tests ----

test {
    _ = @import("samples.zig");
}
