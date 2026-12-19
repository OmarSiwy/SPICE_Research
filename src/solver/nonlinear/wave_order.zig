//! P4, the wave-order operating-point initialiser: registered item 7 of
//! build brief 2.5, mode class in its path. A circuit in; the point
//! ordinary Newton starts from out. The circuit's DC signal-flow graph
//! (gate to drain and source, drain and source both ways, resistors both
//! ways) is cut into strongly connected components, levelled into waves,
//! and solved wave by wave: every component of a wave is one batch, Newton
//! on its own unknowns with everything upstream final. Ordinary Newton then
//! runs from that point and accepts by the unchanged test, so the published
//! point is the incumbent's; only the path to it differs.
//!
//! Admitted (`plan.Item.wave_order_start`): an operating point. Fallback:
//! Newton from zero and the continuation ladder
//! (`plan.Initialiser.continuation`). Oracle (brief 4.10): P4's point
//! against the unchanged acceptance test. Needs from the device contract:
//! the structural DC Jacobian pattern per device (which ports carry no DC
//! current) and a sub-batch evaluation entry (brief 4.4). The body is a
//! known gap, `wave_order_start` (docs/TESTING.md); the script to adapt is
//! round 3's `prelayout/p3_op.py`. Evidence: 4 to 9 evaluations per
//! instance on feed-forward logic and chains where the ladder took 92 to
//! 1,531 or failed; no gain on five of nine circuits (toy model, the
//! incumbent's limiting a simplified port; round 3 `audit/AUDIT.md`).
//! Kill experiment (round 3 `prelayout/REPORT.md`, P4): ESpice's
//! operating-point decks (`chain_bsim4_10k`, `logic_bsim4_10k`,
//! `chain_psp103_10k`, `logic_psp103_1k`); dead if evaluations fall less
//! than 3 times or the largest component holds over half the unknowns
//! after tearing the rails. Not run.
//! Cites: build brief 2.5 item 7 and 4.6 ("Operating-point initialiser (P4)
//! as a step before Newton"); Wei, "Large-Scale Circuit Simulation", 1982
//! (DC in analysis order, SCC contraction), opened by round 3.
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const Error`: why it cannot run.
//! - `pub fn start(gpa: Allocator, circuit: *const Circuit, x: []f64) Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Circuit = core.circuit.Circuit;

/// The planner's tag for this item (`plan.Item`).
pub const item = .wave_order_start;
/// Its class (`plan.Class`): it changes Newton's path, not its acceptance.
pub const class = .mode;
/// A01's box: R2 for the Jacobians of each wave's Newton, R3 for its convergence.
pub const requires: core.requirements.Set = .initMany(&.{ .analytic_jacobians, .smoothness });

/// Why the initialiser did not run.
pub const Error = Allocator.Error || error{
    /// The wave-order pass is not built.
    NotBuilt,
};

/// Writes into `x` (one value per unknown of `circuit`) the point ordinary
/// Newton starts from. Not built: fails with `error.NotBuilt` (known gap
/// `wave_order_start`). Asserts one value per unknown.
pub fn start(gpa: Allocator, circuit: *const Circuit, x: []f64) Error!void {
    assert(x.len == circuit.unknown_count);
    assert(circuit.unknown_count >= 1);
    _ = gpa;
    return error.NotBuilt;
}
