//! N2, the torn-Krylov solver: registered item 5 of build brief 2.5,
//! tolerance class, never a default. The Newton matrix of one lane batch on
//! its pattern, the tearing (which unknowns are the linear mesh, which
//! entries of `C` are coupling capacitors), the weight `alpha` of `C` in the
//! matrix and right-hand sides in; solutions to the stop test, the Krylov
//! iterations g and per lane whether it fell back to the direct solve out.
//! The method: tear the linear mesh into its own block and factor it in
//! `f32` as a preconditioner (role `preconditioner`; only while the scaled
//! condition number times `f32` epsilon is below 1, decision 6.12 and plan
//! P8); lump each coupling capacitor to ground at both ends in the cell
//! block's factor (`A_LL - alpha (C_cc - diag C_cc)`, in the preconditioner
//! only); refactor the rest; run flexible GMRES in `f64` on the exact
//! Jacobian; fall back to the direct solve on stagnation, growth or a bad
//! estimate. Its stop test is derived from the user's `reltol` and
//! `abstol`, logged in the plan, with this oracle (decision 6.1's default).
//!
//! Admitted (`plan.Item.torn_krylov`): linear parasitics, a known g, and
//! refactor pairs over nnz(L+U) above 2g + 4 (ESpice's rule, `TODO.md`
//! Part B). Fallback: the direct solve (`plan.Linear.sparse_lu`, itself a
//! known gap; dense LU in the slice). Oracle (brief 4.10): the direct solve
//! of the same system; the all-cells-switching case of round 1's
//! `e4_rails.py` must trigger the fallback. The body is a known gap,
//! `torn_krylov` (docs/TESTING.md); the sources to adapt are ESpice `main`
//! `src/solver/gmres.zig` and `bbd.zig` at 9578555, and round 3's
//! `netlists` and round 4's `bigdesigns` scripts (`run_design.py <name> kry`).
//!
//! Kill experiment: round 3 (`netlists/REPORT.md`, N2): Jacobians dumped
//! from ESpice on a flattened housekeeping deck at 20 points across a clock
//! edge; dead if median g exceeds 30 or the gain over nested-dissection
//! direct is under 2 times in time. Decision 6.12 restates it as a gain in
//! time against the direct solve, not 30 iterations. Counts only so far:
//! N2 passes its fill and gain tests on 58 of 59 design-draws above 1k
//! unknowns and fails the 30-iteration line on the two largest designs and
//! under stress (49 and 81 iterations); 6.8 to 17.5 times on three logic
//! designs, 2.9 to 12.8 on two memory arrays, multiply-add counts with
//! synthetic device values (round 4 `bigdesigns`, reproduced by its audit).
//! The time test on a flattened real deck with production models: not run.
//! Cites: build brief 2.5 item 5, 4.6 and decisions 6.1, 6.6 and 6.12.
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const provides`, `pub const lever`: the operator's declarations.
//! - `pub const Tearing = struct`: where the mesh ends and which entries are coupling capacitors.
//! - `pub const Outcome = enum(u8)`: how one lane's solve ended.
//! - `pub const Error`: why it cannot solve.
//! - `pub fn solve(gpa: Allocator, pattern: Pattern, matrix: []const f64, charge: []const f64, tearing: Tearing, rhs: []const f64, x: []f64, accuracy: core.Accuracy, outcomes: []Outcome, iterations: []u16) Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Pattern = core.pattern.Pattern;

/// The planner's tag for this item (`plan.Item`).
pub const item = .torn_krylov;
/// Its class (`plan.Class`): the solution moves within the stop test.
pub const class = .tolerance;
/// R10: the circuit split into blocks (the mesh, the cells).
pub const requires: core.requirements.Set = .initOne(.partitioning);
/// What it will provide once built: nothing is claimed before it exists.
pub const provides: core.requirements.Set = .empty;
/// Against frozen-pattern replay.
pub const lever: core.LeverClass = .tolerance;

/// How the system is torn.
pub const Tearing = struct {
    /// Per unknown, whether it belongs to the linear mesh block
    /// (`Circuit.linear_only` of the mesh's nodes).
    mesh: []const bool,
    /// Per slot of the pattern, whether its `C` entry is a coupling
    /// capacitor's, lumped in the preconditioner.
    coupling: []const bool,
    /// The weight of `C` in the Newton matrix: `G + alpha C`.
    alpha: f64,
};

/// How one lane's solve ended.
pub const Outcome = enum(u8) {
    /// The stop test held within the iteration limit.
    converged,
    /// The residual stopped falling: solved directly instead.
    stagnated,
    /// The preconditioner's growth estimate was too large: solved directly instead.
    grew,
    /// The scaled condition estimate ruled out the `f32` factor: solved directly instead.
    ill_conditioned,
};

/// Why the solver did not run.
pub const Error = Allocator.Error || error{
    /// The torn-Krylov solver is not built.
    NotBuilt,
};

/// Solves `matrix x = rhs` on every lane (planes laid out by slot or
/// unknown, lanes adjacent), `charge` being the `C` plane the coupling
/// entries are read from. Not built: fails with `error.NotBuilt` (known
/// gap `torn_krylov`). Asserts planes and outputs that match the pattern
/// and one another.
pub fn solve(
    gpa: Allocator,
    pattern: Pattern,
    matrix: []const f64,
    charge: []const f64,
    tearing: Tearing,
    rhs: []const f64,
    x: []f64,
    accuracy: core.Accuracy,
    outcomes: []Outcome,
    iterations: []u16,
) Error!void {
    const lanes = outcomes.len;
    assert(lanes >= 1);
    assert(matrix.len == @as(usize, pattern.slotCount()) * lanes);
    assert(charge.len == matrix.len);
    assert(tearing.mesh.len == pattern.unknownCount());
    assert(tearing.coupling.len == pattern.slotCount());
    assert(rhs.len == x.len);
    assert(iterations.len == lanes);
    _ = gpa;
    _ = accuracy;
    return error.NotBuilt;
}
