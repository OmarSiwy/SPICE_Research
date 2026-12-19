//! Frozen-pattern replay: the numeric refactor that reuses a sparse
//! factor's pattern and pivot sequence with new values, with no search and
//! no allocation, falling back to a full factor when a replayed pivot
//! collapses. A registered name and a known gap: nothing is ported yet.
//! The source to port is ESpice `main` `src/solver/lu_replay.zig` at
//! 9578555, after `sparse_lu.zig`, whose symbolic result it replays.
//! Cites: build brief 3 and 4.6; the `spice-engine` skill, step 2.
//!
//! Contents:
//! - `pub const Error`: why it cannot run.
//! - `pub fn refactor() Error!void`: the stub the known-gap test holds to its error.

const std = @import("std");

/// Why the replay cannot run.
pub const Error = error{
    /// The replay has not been ported from ESpice.
    NotPorted,
};

/// Fails: the replay is not ported.
pub fn refactor() Error!void {
    return error.NotPorted;
}

// ---- tests ----

test "known gap: frozen-pattern replay is not ported (ESpice main src/solver/lu_replay.zig)" {
    // Oracle: the stub's own refusal. When the port lands, `refactor` succeeds and this
    // test fails until its marker is removed and the replay gets its own oracles.
    try std.testing.expectError(error.NotPorted, refactor());
}
