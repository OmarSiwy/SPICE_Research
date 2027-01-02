//! The `periodic` module: what the periodic analyses share, on the
//! circuit's own devices. A circuit, the technique's system and one
//! period's start or samples in; the shooting flow's period and products with
//! its map, harmonic balance's samples, and the conversion matrix of a
//! periodic small-signal analysis out. The analyses of `src/analysis/`
//! (`pss`, `pac`, `pnoise`) are its callers; each file is one transform,
//! generic over the technique as `small_signal` is. Re-exports only.
//! Cites: circuit-sim-by-hand `analyses/07` (harmonic balance), `08`
//! (shooting) and `09` (PAC, PNOISE); build brief 3 (decision 6.4: the
//! periodic steady state is the analysis, shooting and harmonic balance
//! its solvers); docs/DECISIONS.md P-series.
//!
//! Contents:
//! - `pub const Flow`: one period of the trapezoid and how its end moves with its start, a lane batch (`flow.zig`).
//! - `pub const Grid`: where the points of a period stand (`flow.zig`); `pub const stepped`: one on steps that the transient's clock chooses (`stepped.zig`).
//! - `pub const kept`: whether a found period is the circuit's (`kept.zig`).
//! - `pub const ahead`: the next point of a run by its last ones (`ahead.zig`).
//! - `pub const Balance`, `pub const BalanceResult`, `pub const Hold`: harmonic balance of one query (`balance.zig`).
//! - `pub const Eights`, `pub const Rows`: its harmonics' factors, eight in each, and a matrix by rows (`eights.zig`, `rows.zig`).
//! - `pub const tones`: the steady state of a box of several tones' phases (`tones.zig`).
//! - `pub const About`: small signals about that, forward and transposed (`beside.zig`).
//! - `pub const Conversion`, `pub const Direction`, `pub const samplesOf`: the conversion matrix of an orbit, for PAC and PNOISE (`conversion.zig`, `march.zig`).
//! - `pub const oneway`: whether a push of a circuit has a way back (`oneway.zig`).
//! - `pub const alone`: items that do not read each other, handed to the workers one by one (`alone.zig`).
//! - `pub const sweep`, `pub const eachLane`: a right-hand side's answers at all frequencies about an orbit, and a batch of such sweeps (`sweep.zig`).

/// One period of the shooting flow.
pub const Flow = @import("flow.zig").Flow;
/// Where the points of a period stand.
pub const Grid = @import("flow.zig").Grid;
/// One period on steps that the transient's own control chooses.
pub const stepped = @import("stepped.zig");
/// Whether a period that was found is the circuit's.
pub const kept = @import("kept.zig");
/// The next point of a run by its last ones.
pub const ahead = @import("ahead.zig");
/// Harmonic balance of one query.
pub const Balance = @import("balance.zig").Balance;
/// What one harmonic-balance solve reached.
pub const BalanceResult = @import("balance.zig").Result;
/// A source held through the period.
pub const Hold = @import("balance.zig").Hold;
/// The factors of a period's harmonics, eight in each.
pub const Eights = @import("eights.zig").Eights;
/// A matrix by rows, for its product with a period's samples.
pub const Rows = @import("rows.zig").Rows;
/// The steady state of one query under several tones.
pub const tones = @import("tones.zig");
/// Small signals about that.
pub const About = @import("beside.zig").About;
/// The conversion matrix of a periodic orbit.
pub const Conversion = @import("conversion.zig").Conversion;
/// How many samples a published orbit has.
pub const samplesOf = @import("conversion.zig").samplesOf;
/// A forward or a transposed solve of the conversion matrix.
pub const Direction = @import("march.zig").Direction;
/// The answers at all frequencies about an orbit.
pub const sweep = @import("sweep.zig").sweep;
/// A batch's sweeps, side by side or one after the other.
pub const eachLane = @import("sweep.zig").eachLane;
/// Whether a push of a circuit has a way back.
pub const oneway = @import("oneway.zig");
/// Items that do not read each other, each on a worker's own.
pub const alone = @import("alone.zig");
