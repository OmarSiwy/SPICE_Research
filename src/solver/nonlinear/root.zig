//! The nonlinear purpose: Newton with device limiting and ngspice's
//! acceptance, and the operating point's continuation ladder. The loop
//! itself is the analysis's spine (evaluate, assemble, factor, solve,
//! converge), so this purpose holds the converge stage and its per-lane
//! bookkeeping, the ladder's per-lane rules, and the terms a rung loads
//! into the system; limiting is the device's `limit` hook, run by the
//! device stage (`assembly.linearize`), which reports the lanes it limited.
//! Re-exports only.
//! Cites: build brief 4.6 and build order step 5; docs/ARCHITECTURE.md section 3.
//!
//! Contents:
//! - `pub const newton`: `Options`, `Verdict`, `State`, `accept`.
//! - `pub const continuation`: `Rung`, `Record`, `Options`, `Ladder`: the ladder, per lane.
//! - `pub const balance`: `Missing`, `missing`: whether an accepted point's currents balance.
//! - `pub const undecided`: `find`: the cells of a point that stand between two states.
//! - `pub const homotopy`: `Targets`, `Holds`, `load`: a rung's terms and the nodeset holds.
//! - `pub const bypass`: P1 and P2, registered item 6: the selection of bit-equal bypass.
//! - `pub const budget`: `ce-budget`, registered: when a transistor may keep its linear model.
//! - `pub const wave_order`: P4, registered item 7: the waves of a DC graph.

/// Newton's acceptance, update and per-lane verdicts.
pub const newton = @import("newton.zig");
/// The continuation ladder: plain Newton, gmin stepping, source stepping, per lane.
pub const continuation = @import("continuation.zig");
/// Whether the currents of an accepted point balance (DECISIONS C12).
pub const balance = @import("balance.zig");
/// The cells of an operating point that stand between two states (DECISIONS C15).
pub const undecided = @import("undecided.zig");
/// The terms a rung and the nodesets load into one iteration's system.
pub const homotopy = @import("homotopy.zig");
/// P1 and P2, bypass at bit-equal keys: which elements to evaluate.
pub const bypass = @import("bypass.zig");
/// `ce-budget`: when a transistor may keep its last linear model.
pub const budget = @import("budget.zig");
/// P4, the wave-order initialiser: the components and waves of a DC graph.
pub const wave_order = @import("wave_order.zig");

// ---- tests ----

test {
    _ = newton;
    _ = continuation;
    _ = balance;
    _ = undecided;
    _ = homotopy;
    _ = bypass;
    _ = budget;
    _ = wave_order;
}
