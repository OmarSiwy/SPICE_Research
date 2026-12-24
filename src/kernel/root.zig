//! The `kernel` module: element functions generic over the lane family, each
//! with its width-1 GPU entry. This root is compiled once for the host and
//! once per GPU target; on a GPU target the block below exports every entry,
//! the solvers' lane kernels (`solver`) included. Imports `core`, `exec`,
//! `device` and `solver`. Re-exports only.
//! Cites: build brief 4.1 and 4.3; docs/ARCHITECTURE.md section 6.1.
//!
//! Contents:
//! - `pub const exponential`: the sample kernel the execution layer is tested on.
//! - `pub const evaluate`: the batched evaluation kernel of a device, `Evaluate(D, mode)`.
//! - `pub const gather`: an unknown plane to one column per device unknown.
//! - `pub const reduce`: the pull-style, fixed-order slot reduce.
//! - `pub const grouping`: pull maps as tables of equal shapes, eight side by side: what `pull` walks.
//! - `pub const pull`: the Newton matrix and residual, pulled in one run.
//! - `pub const limit`: junction limiting, `Limit(D)` and `Shift(D)`.
//! - `pub const accept`: a stateful device's state update at an accepted point, `Accept(D)`.
//! - `pub const library`: a production model's batch through its library, chunk by chunk.
//! - `pub const moved`: which lanes a limiter moved.
//! - `pub const sum`: element sums of two or three planes.
//! - the solvers' entries, each a `pub const name` and `pub const entry` for `exportKernel`:
//!   `lu_factor`, `lu_solve`, `lu_replay`, `lu_replay_solve`, `apply_matrix`, `newton_update`.
//! - `pub const exported`: every kernel a GPU compilation exports, each with its `name` and `entry`.

const device = @import("exec").device;
const solver = @import("solver");

/// The sample kernel: a junction-shaped exponential, two columns in, one out.
pub const exponential = @import("exponential.zig");
/// The evaluation kernel of a device: unknown and instance columns in, staged outputs out.
pub const evaluate = @import("evaluate/root.zig");
/// The gather: an unknown plane and an entry tape in, one value column out.
pub const gather = @import("gather.zig");
/// The slot reduce: staged cells and a pull map in, one summed plane out.
pub const reduce = @import("reduce.zig");
/// The Newton system's pulls: step-size planes and staged cells in, the matrix and the residual out.
pub const pull = @import("pull.zig");
/// What `pull` walks: pull maps in, eight destinations of one shape side by side out.
pub const grouping = @import("grouping.zig");
/// Junction limiting: the point a device is evaluated at, and its currents carried back to the iterate.
pub const limit = @import("limit.zig");
/// Element sums: what joins a system's value planes.
pub const sum = @import("sum.zig");
/// The state update of a stateful device: a point and its committed state in, the state after it out.
pub const accept = @import("accept.zig");
/// A production model's batch: its library's entries over the batch's columns, chunk by chunk.
pub const library = @import("library.zig");
/// Which lanes a limiter moved, over the columns of a batch.
pub const moved = @import("moved.zig");

/// Every kernel a GPU compilation of this root exports, each a type with
/// its `name` and `entry`: the list the bitwise oracle of the cards covers
/// (`tests/gpu_oracle.zig`).
pub const exported: []const type = &[_]type{exponential} ++ evaluate.kernels ++ &[_]type{ gather, reduce } ++
    limit.kernels ++ sum.kernels ++ &solver_entries;

/// The solvers' GPU entries, each as the name and entry `exportKernel` reads.
const solver_entries = [_]type{
    struct {
        pub const name = "lu_factor";
        pub const entry = solver.linear.dense_lu.lu_factor;
    },
    struct {
        pub const name = "lu_solve";
        pub const entry = solver.linear.dense_lu.lu_solve;
    },
    struct {
        pub const name = "lu_replay";
        pub const entry = solver.linear.sparse_lu.lu_replay;
    },
    struct {
        pub const name = "lu_replay_solve";
        pub const entry = solver.linear.sparse_lu.lu_replay_solve;
    },
    struct {
        pub const name = "apply_matrix";
        pub const entry = solver.linear.apply_matrix;
    },
    struct {
        pub const name = "newton_update";
        pub const entry = solver.nonlinear.newton.newton_update;
    },
};

comptime {
    // A host compilation exports nothing and instantiates no entry.
    if (device.is_device) for (exported) |K| device.exportKernel(K);
}

// ---- tests ----

test {
    _ = evaluate;
    _ = gather;
    _ = reduce;
    _ = pull;
    _ = grouping;
    _ = limit;
    _ = sum;
    _ = accept;
    _ = library;
}
