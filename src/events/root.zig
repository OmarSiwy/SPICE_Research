//! The `events` module: what a transient does at and between its steps,
//! apart from solving them. Committed device state with its read-only view,
//! commit, discard, snapshot and restore; events known in advance, landed
//! by clipping the step; events not known in advance, located as roots of a
//! step's dense output and settled by decision 6.12; and the scope of both,
//! partitions with their step bounds and the event records a backward sweep
//! reads. Imports `core` only. Re-exports only.
//! Cites: build brief 4.1 (`src/events/`), 4.4 (the state protocol) and 4.7.
//!
//! Contents:
//! - `pub const state`: `View`, `Planes` (commit, discard, snapshot, restore).
//! - `pub const breakpoints`: `Clip`, `clip`.
//! - `pub const locate`: `Cubic`, `earliest`, `Decision`, `decide`.
//! - `pub const scope`: `Partition`, `whole`, `Bound`, `Partitions`, `StepId`, `EventId`, `Event`, `Events`.

/// Committed device state and the copies that make a step undoable.
pub const state = @import("state.zig");
/// Events known in advance.
pub const breakpoints = @import("breakpoints.zig");
/// Events located on a step's dense output.
pub const locate = @import("locate.zig");
/// Partitions, their step bounds, and event records.
pub const scope = @import("scope.zig");

// ---- tests ----

test {
    _ = state;
    _ = breakpoints;
    _ = locate;
    _ = scope;
}
