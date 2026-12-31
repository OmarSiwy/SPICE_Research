//! The `events` module: what a transient does at and between its steps,
//! apart from solving them. Committed device state; events known in advance,
//! landed by clipping the step; and events not known in advance, located as
//! roots of a step's dense output and settled by decision 6.12. Imports `core` only. Re-exports only.
//! Cites: build brief 4.1 (`src/base/events/`), 4.4 (the state protocol) and 4.7.
//!
//! Contents:
//! - `pub const state`: `Planes`.
//! - `pub const breakpoints`: `Clip`, `clip`.
//! - `pub const locate`: `Cubic`, `earliest`, `Decision`, `decide`.

/// Committed device state, and the copy that ends a step.
pub const state = @import("state.zig");
/// Events known in advance.
pub const breakpoints = @import("breakpoints.zig");
/// Events located on a step's dense output.
pub const locate = @import("locate.zig");

// ---- tests ----

test {
    _ = state;
    _ = breakpoints;
    _ = locate;
}
