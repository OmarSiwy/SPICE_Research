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
//! - `pub const reduction`: the unknowns ideal sources fix, taken out of the matrix.
//! - `pub const apply`: `y = A x` per lane; `pub const apply_matrix`: its GPU entry; `pub const multiply`: its lane-group body.
//! - `pub const sparse_lu`: Gilbert-Peierls sparse LU with frozen-pattern replay, the reference.
//! - `pub const dense_lu`: dense LU with partial pivoting, the pinned stand-in for tiny systems.
//! - `pub const direct`: the two behind one closed enum, as a lane batch calls them.
//! - `pub const cache`: the factor cache of a block whose values depend on its key alone.
//! - `pub const digits`: whether a matrix with a pivot under `pivtol` still has digits.
//! - `pub const dense_eigen`: the finite eigenvalues of a small dense pencil, for pole-zero.
//! - `pub const pencil`: those of a sparse one nearest a point, block by block.
//! - `pub const sparse_eigen`: those of one large block.
//! - `pub const nested_dissection`: registered item 1, the symbolic step's ordering for thick blocks.
//! - `pub const torn_krylov`: registered item 5, the torn-Krylov solver.
//! - `pub const exact`: the sparse factor of the matrix itself, in the way the plan has it.
//! - `pub const held`: one factor for many matrices, and GCR on the exact one.
//! - `pub const system`: what a member reads of a system, and what its solves count.
//! - `pub const gmres`: flexible GMRES on a lane batch, one Arnoldi step at a time.

/// `y = A x` per lane.
pub const apply = @import("apply.zig").apply;
/// The Newton matrix without the unknowns ideal sources fix.
pub const reduction = @import("reduction.zig");
/// The GPU entry of `apply`.
pub const apply_matrix = @import("apply.zig").apply_matrix;
/// The lane-group body `apply` and its GPU entry share, which the codegen probe pins.
pub const multiply = @import("apply.zig").multiply;
/// Sparse LU with frozen-pattern replay, lane-batched.
pub const sparse_lu = @import("sparse_lu/root.zig");
/// Dense LU with partial pivoting, lane-batched.
pub const dense_lu = @import("dense_lu.zig");
/// The direct members behind one closed enum.
pub const direct = @import("direct.zig");
/// The factor cache: a factor stands while its key is unchanged.
pub const cache = @import("cache.zig");
/// Whether a matrix with a pivot under `pivtol` still has digits.
pub const digits = @import("digits.zig");
/// The finite eigenvalues of a small dense pencil.
pub const dense_eigen = @import("dense_eigen.zig");
/// The eigenvalues of a sparse pencil nearest a point, block by block.
pub const pencil = @import("pencil.zig");
/// The eigenvalues of a large sparse block nearest a point.
pub const sparse_eigen = @import("sparse_eigen.zig");
/// N2, the torn-Krylov solver: registered item 5.
pub const torn_krylov = @import("torn_krylov/root.zig");
/// The sparse factor of the matrix itself, as the plan has it factored and solved.
pub const exact = @import("exact.zig");
/// The held factor.
pub const held = @import("held/root.zig");
/// What a member reads and counts.
pub const system = @import("system.zig");
/// Flexible GMRES on a lane batch: N2's Krylov space.
pub const gmres = @import("gmres.zig");
/// Nested-dissection ordering, registered item 1: one of the symbolic step's orderings.
pub const nested_dissection = @import("sparse_lu/nested_dissection/root.zig");

// ---- tests ----

test {
    _ = @import("apply.zig");
    _ = reduction;
    _ = sparse_lu;
    _ = dense_lu;
    _ = direct;
    _ = @import("thin.zig");
    _ = cache;
    _ = digits;
    _ = dense_eigen;
    _ = torn_krylov;
    _ = held;
    _ = exact;
    _ = gmres;
}
