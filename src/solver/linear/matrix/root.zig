//! What is done with a matrix without a sparse factor of it. A matrix is a
//! sparsity pattern and its values for N lanes; it is applied, reduced by the
//! unknowns that ideal sources fix, solved dense, or iterated on by GMRES.
//! And what every member that factors one shares: what it reads and counts,
//! the verdict on a small pivot, the key a factor stands under, and how
//! whole lanes run on the pool.
//! Cites: build brief 4.6; docs/ARCHITECTURE.md section 6.6.
//!
//! Contents:
//! - `pub const apply`: `y = A x` per lane; `pub const multiply`: its lane-group body.
//! - `pub const reduction`: the unknowns ideal sources fix, taken out of the matrix.
//! - `pub const dense_lu`: dense LU with partial pivoting, the pinned stand-in for tiny systems.
//! - `pub const gmres`: flexible GMRES on a lane batch, one Arnoldi step at a time.
//! - `pub const system`: what a member reads of a system, and what its solves count.
//! - `pub const digits`: whether a matrix with a pivot under `pivtol` still has digits.
//! - `pub const cache`: the factor cache of a block whose values depend on its key alone.
//! - `pub const groups`: how a kernel whose element is a whole lane runs on the pool.

/// `y = A x` per lane, the same for every member because it reads the assembled values.
pub const apply = @import("apply.zig").apply;
/// The lane-group body of `apply`, which the codegen probe pins.
pub const multiply = @import("apply.zig").multiply;
/// The Newton matrix without the unknowns ideal sources fix.
pub const reduction = @import("reduction.zig");
/// Dense LU with partial pivoting, lane-batched.
pub const dense_lu = @import("dense_lu.zig");
/// Flexible GMRES on a lane batch: N2's Krylov space and shooting's.
pub const gmres = @import("gmres.zig");
/// What a member reads and counts.
pub const system = @import("system.zig");
/// Whether a matrix with a pivot under `pivtol` still has digits.
pub const digits = @import("digits.zig");
/// The factor cache: a factor stands while its key is unchanged.
pub const cache = @import("cache.zig");
/// Lane groups on the pool.
pub const groups = @import("groups.zig");

// ---- tests ----

test {
    _ = @import("apply.zig");
    _ = reduction;
    _ = dense_lu;
    _ = gmres;
    _ = digits;
    _ = cache;
    _ = groups;
}
