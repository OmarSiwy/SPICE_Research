//! The `solver` module: the solvers, grouped by purpose. No universal
//! contract: a purpose has one only where its members are interchangeable
//! (the linear operator), and a solver that fits none is called directly.
//! Imports `core` and `exec`; its kernels compile for a GPU, and the kernel
//! root exports their entries. Re-exports only.
//! Cites: build brief 4.6; docs/ARCHITECTURE.md sections 2 and 6.6.
//!
//! Contents:
//! - `pub const linear`: the operator contract, sparse LU with replay, dense LU.
//! - `pub const nonlinear`: Newton's acceptance and per-lane verdicts.
//! - `pub const integrate`: the time loop's integrators, dense output, defect audit and trajectory store.
//! - `pub const steady`: the periodic steady state's fast axis, shooting update and GMRES.
//! - `pub const groups`: how a kernel whose element is a whole lane runs on the pool.

/// The linear purpose.
pub const linear = @import("linear/root.zig");
/// The nonlinear purpose.
pub const nonlinear = @import("nonlinear/root.zig");
/// The time-integration purpose.
pub const integrate = @import("integrate/root.zig");
/// The steady-state purpose.
pub const steady = @import("steady/root.zig");
/// Lane groups on the pool, and the plane accessors of lane kernels.
pub const groups = @import("groups.zig");

// ---- tests ----

test {
    _ = linear;
    _ = nonlinear;
    _ = integrate;
    _ = steady;
    _ = groups;
}
