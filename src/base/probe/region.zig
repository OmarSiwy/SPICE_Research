//! The regions of the spine: one tag per stage and nothing finer. The bench
//! reports these and only these, so a stage that cannot be named by one
//! region is a fault in the architecture, and a new region is a compile
//! error at every exhaustive switch that must handle it.
//! Cites: build brief 4.11; docs/ARCHITECTURE.md section 3.
//!
//! Contents:
//! - `pub const Region = enum(u8)`: the closed set of stages.
//! - `pub const region_count`: how many there are.

const std = @import("std");

/// One stage of the spine. The doc of each tag names the unit of its
/// `items` count.
pub const Region = enum(u8) {
    /// Placement of a query. Items: queries.
    plan,
    /// The dependency DAG and lane gathering. Items: rows gathered.
    schedule,
    /// Ordering, pattern, slot map and pivot sequence. Items: slots.
    symbolic,
    /// Linear elements written once per step size. Items: slots written.
    stamp_linear,
    /// Host to device and back. Items: bytes.
    transfer,
    /// Kernel launches and their syncs. Items: launches.
    launch_sync,
    /// Device kernels. Items: instances evaluated.
    evaluate,
    /// Staging and the slot reduce. Items: slots reduced.
    assemble,
    /// Numeric factor or refactor. Items: multiply-add pairs.
    factor,
    /// Triangular solves and Krylov iterations. Items: right-hand sides.
    solve,
    /// Limiting and the acceptance tests. Items: iterations.
    converge,
    /// Truncation error and step selection. Items: steps.
    step_control,
    /// Event location, restarts and digital engines. Items: events.
    events,
    /// Commit, snapshot and restore of device state. Items: bytes.
    commit_snapshot,
    /// Results written through `src/text/output/`. Items: bytes.
    output,
};

/// The number of regions; the length of every per-region array.
pub const region_count = @typeInfo(Region).@"enum".field_names.len;

comptime {
    std.debug.assert(region_count == 15);
    std.debug.assert(@sizeOf(Region) == 1);
}
