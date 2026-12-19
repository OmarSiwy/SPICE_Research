//! The linear purpose: the operator contract and the solvers behind it.
//! A matrix (a sparsity pattern and its values for N lanes) and right-hand
//! sides in; solutions, per-lane failures and estimates out. The contract
//! is small because only its members are interchangeable: apply `A`
//! (`apply`, the same for every member because it reads the assembled
//! values), apply `M^-1` (a member's `factor` then `solve`), and a condition
//! and a growth estimate per lane (`Numeric.condition`, `Numeric.growth`).
//! Symbolic work (`Symbolic.init`) is a value of its own, built once per
//! pattern and shared by every lane; numeric work runs per lane batch. Each
//! member declares `provides` (R5, R6, R9 as it has them) and `lever`.
//! Re-exports only.
//! Cites: build brief 4.6; docs/ARCHITECTURE.md section 6.6.
//!
//! Contents:
//! - `pub const apply`: `y = A x` per lane; `pub const apply_matrix`: its GPU entry.
//! - `pub const dense_lu`: dense LU with partial pivoting, the member the slice runs.
//! - `pub const sparse_lu`, `pub const lu_replay`: registered names, known gaps.
//! - `pub const nested_dissection`, `pub const torn_krylov`: registered items 1 and 5, known gaps.

/// `y = A x` per lane.
pub const apply = @import("apply.zig").apply;
/// The GPU entry of `apply`.
pub const apply_matrix = @import("apply.zig").apply_matrix;
/// Dense LU with partial pivoting, lane-batched.
pub const dense_lu = @import("dense_lu.zig");
/// Gilbert-Peierls sparse LU: a known gap.
pub const sparse_lu = @import("sparse_lu.zig");
/// Frozen-pattern replay: a known gap.
pub const lu_replay = @import("lu_replay.zig");
/// Nested-dissection ordering: a known gap.
pub const nested_dissection = @import("nested_dissection.zig");
/// N2, the torn-Krylov solver: a known gap.
pub const torn_krylov = @import("torn_krylov.zig");

// ---- tests ----

test {
    _ = @import("apply.zig");
    _ = dense_lu;
    _ = sparse_lu;
    _ = lu_replay;
    _ = nested_dissection;
    _ = torn_krylov;
}
