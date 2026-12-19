//! The nonlinear purpose: Newton with junction limiting and ngspice's
//! acceptance. The loop itself is the analysis's spine (evaluate, assemble,
//! factor, solve, converge), so this purpose holds the converge stage and
//! its per-lane bookkeeping; limiting is the device's `limit` hook, run by
//! the device stage (`assembly.linearize`), which reports the lanes it
//! limited. Re-exports only.
//! Cites: build brief 4.6 and build order step 5; docs/ARCHITECTURE.md section 3.
//!
//! Contents:
//! - `pub const newton`: `Options`, `Verdict`, `State`, `accept`.

/// Newton's acceptance, update and per-lane verdicts.
pub const newton = @import("newton.zig");

// ---- tests ----

test {
    _ = newton;
}
