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
//! - `pub const bypass`: P1 and P2, registered item 6, a known gap.
//! - `pub const wave_order`: P4, registered item 7, a known gap.

/// Newton's acceptance, update and per-lane verdicts.
pub const newton = @import("newton.zig");
/// P1 and P2, bypass at bit-equal keys: a known gap.
pub const bypass = @import("bypass.zig");
/// P4, the wave-order initialiser: a known gap.
pub const wave_order = @import("wave_order.zig");

// ---- tests ----

test {
    _ = newton;
    _ = bypass;
    _ = wave_order;
}
