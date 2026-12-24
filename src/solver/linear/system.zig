//! What a member of the linear purpose reads of a lane batch's Newton
//! system beside its right-hand side, and what it counts. The assembled
//! planes in for every member; for those that solve by iteration also where
//! the unknowns stand, since they stop in units of Newton's test, and a way
//! to ask for a matrix that no device's state enters.
//! Cites: docs/DECISIONS.md TK4 and HF1.
//!
//! Contents:
//! - `pub const Values = struct`: what `factor` reads.
//! - `pub const Passive = struct`: the matrix without the devices' state, on demand.
//! - `pub const Totals = struct`: what a batch's iterative solves did.

const std = @import("std");
const Allocator = std.mem.Allocator;
const exec = @import("exec");

/// What `factor` reads, each plane on the pattern of the system
/// (`[laneIndex(slot, lane, lane_count)]`), borrowed until the next `factor`.
pub const Values = struct {
    /// The Newton matrix.
    jacobian: []const f64,
    /// Its step-size plane: the linear elements and the constant devices at
    /// the lane's step weight, the part N2's mesh factor is built from.
    jacobian_step: []const f64,
    /// Each lane's weight of `C` in the matrix; null at an operating point (zero).
    weights: ?[]const f64 = null,
    /// The whole system's unknowns at the iterate, and which of them the
    /// matrix's own are; null where the matrix is the whole system's.
    iterate: []const f64 = &.{},
    unknowns: ?[]const u32 = null,
    passive: ?Passive = null,
    /// The plane that devices closed over their inner nodes gave their entries from (`reduction.Own`): the way back reads it.
    devices: []const f64 = &.{},
    /// The lanes whose solve goes on; null for all. A member that learns
    /// from its solves must not see a lane's after its end: how many there
    /// are depends on the lanes beside it.
    running: ?[]const bool = null,
};

/// The Newton matrix with the devices' conductances replaced by their means,
/// as a sum of branches: what a factor is made of that outlives the
/// iterates. Asked for a few times a run, at an iterate the devices are
/// linearised at. It is only ever factored to steer an iteration on the
/// Newton matrix itself, so no device's part of the system comes from it.
pub const Passive = struct {
    context: *const anyopaque,
    /// Lane `lane`'s, for the weight `weight` of `C`, one value a slot of the
    /// matrix's pattern into `out`: between nodes symmetric, nothing above zero
    /// off the diagonal, no row's sum below zero; a current's row and column as they are. Runs on `pool`, whose size moves no bit.
    fill: *const fn (context: *const anyopaque, gpa: Allocator, pool: *exec.Pool, lane: usize, weight: f64, out: []f64) Allocator.Error!void,
};

/// What every solve of a batch did since it began, summed over lanes.
pub const Totals = struct {
    /// Lane solves.
    solves: u64 = 0,
    /// Krylov steps, or directions.
    iterations: u64 = 0,
    /// Lane solves done directly instead (every outcome but `converged`).
    fallbacks: u64 = 0,
    /// Of those, the ones whose preconditioner was refused.
    refused: u64 = 0,
    /// Multiply-adds of the Krylov solves: operator, preconditioner,
    /// orthogonalisation and the recomputed residual; the direct
    /// fallbacks' factors and solves too.
    pairs: u64 = 0,
    /// The held member's factors: of the matrix without the devices' state,
    /// and of a solve's own matrix.
    held_factors: u64 = 0,
    own_factors: u64 = 0,
    /// Its solves done directly by choice, where that was priced the cheaper.
    chosen_exact: u64 = 0,
};
