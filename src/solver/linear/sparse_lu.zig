//! Sparse LU, Gilbert-Peierls left-looking with threshold partial
//! pivoting: the reference direct solver of the incumbent combination
//! (build brief 3). A registered name and a known gap: nothing is ported
//! yet. The source to port is ESpice `main` `src/solver/sparse_lu.zig` at
//! 9578555, with its ordering (`amd.zig`) and its symbolic pass, keeping
//! the symbolic work (ordering, pattern, pivot sequence) apart from the
//! numeric work so it runs once per topology and is shared by every lane.
//! Cites: build brief 4.6 ("Sources to port"); docs/ARCHITECTURE.md section 6.6.
//!
//! Contents:
//! - `pub const provides`, `pub const lever`: the operator's declarations.
//! - `pub const Error`: why it cannot run.
//! - `pub fn factor() Error!void`: the stub the known-gap test holds to its error.

const std = @import("std");
const core = @import("core");

/// What it will provide once ported: nothing is claimed before it exists.
pub const provides: core.requirements.Set = .initEmpty();

/// The reference path of the linear purpose: every other direct solver is
/// classed against it.
pub const lever: core.LeverClass = .exact;

/// Why the sparse factor cannot run.
pub const Error = error{
    /// The Gilbert-Peierls factor has not been ported from ESpice.
    NotPorted,
};

/// Fails: the factor is not ported.
pub fn factor() Error!void {
    return error.NotPorted;
}

// ---- tests ----

test "known gap: the sparse factor is not ported (ESpice main src/solver/sparse_lu.zig)" {
    // Oracle: the stub's own refusal. When the port lands, `factor` succeeds and this
    // test fails until its marker is removed and the factor gets its own oracles.
    try std.testing.expectError(error.NotPorted, factor());
}
