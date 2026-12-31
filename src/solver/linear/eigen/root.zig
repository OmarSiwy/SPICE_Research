//! The finite eigenvalues of a pencil, for poles and zeros: the `s` with
//! `det(A + s B) = 0`. A caller hands sparse pencils to `pencil`, which cuts
//! each into blocks and takes the dense way or the windows of a sparse factor
//! by a block's size.
//! Cites: docs/DECISIONS.md SS13, SS15, PZ1; docs/ARCHITECTURE.md section 6.6.
//!
//! Contents:
//! - `pub const pencil`: those of sparse pencils, all or the nearest a point, block by block.
//! - `pub const dense_eigen`: those of a small dense one, whose roots and errors `pencil` speaks in.
//! - `pub const sparse_eigen`: those of one large block.

/// The eigenvalues of a sparse pencil nearest a point, block by block.
pub const pencil = @import("pencil.zig");
/// The finite eigenvalues of a small dense pencil.
pub const dense_eigen = @import("dense_eigen.zig");
/// The eigenvalues of a large sparse block nearest a point.
pub const sparse_eigen = @import("sparse_eigen.zig");

// ---- tests ----

test {
    _ = pencil;
    _ = dense_eigen;
    _ = sparse_eigen;
}
