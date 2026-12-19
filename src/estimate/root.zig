//! The `estimate` module: the estimator layer above the analysis DAG, as
//! plain data. Point sets with replicates; levels as first-class rows
//! (iteration budget, precision, fidelity) and the allocation a pilot sizes
//! them by; the telescoping combiner, importance weights for tails and the
//! linear surrogate; and B4, the multilevel driver that asks its caller for
//! lanes at a level and combines what comes back. Imports `core` only: an
//! estimator never runs an analysis itself.
//! Cites: build brief 4.1 (`src/estimate/`), 4.5 and 2.5 item 4.
//!
//! Contents:
//! - `pub const points`: `PointSet`.
//! - `pub const levels`: `Level`, `LevelId`, `Levels`, `Moments`, `allocate`.
//! - `pub const combine`: `Estimate`, `telescope`, `importanceWeight`, `Surrogate`.
//! - `pub const multilevel`: B4: `Options`, `Request`, `Estimator`.

/// Where an ensemble's lanes sit in parameter space.
pub const points = @import("points.zig");
/// Levels and their allocation.
pub const levels = @import("levels.zig");
/// The combiner, importance weights and the surrogate.
pub const combine = @import("combine.zig");
/// B4, multilevel Monte Carlo.
pub const multilevel = @import("multilevel.zig");

// ---- tests ----

test {
    _ = points;
    _ = levels;
    _ = combine;
    _ = multilevel;
}
