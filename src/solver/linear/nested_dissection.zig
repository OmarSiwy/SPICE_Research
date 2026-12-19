//! Nested-dissection ordering for thick blocks: registered item 1 of build
//! brief 2.5, exact class. The sparsity pattern of one block in; its
//! elimination order out: recursive bisection by vertex separators, each
//! part ordered before its separator, parts below a leaf size by minimum
//! degree. Symbolic work: it runs once per topology and every lane shares
//! it. The ordering moves the factor's fill, depth and front widths, never
//! the solution beyond the factor's own rounding.
//!
//! Admitted (`plan.Item.nested_dissection`): a thick block, refactor pairs
//! per unknown at least `plan.thick_pairs_per_unknown` (500). Fallback:
//! minimum degree (`plan.Ordering.minimum_degree`), which comes with the
//! sparse LU's port. Oracle: fill and multiply-add pairs against a simpler
//! ordering on a grid, and the factor's scaled residual on the ordered
//! system. The body is a known gap, `nested_dissection` (docs/TESTING.md);
//! the source to port is ESpice `development` `src/solver/nd.zig` at
//! a5364cd (986 lines with its AMD leaves and its fill tests N1 to N6).
//!
//! Evidence: 0.38 to 0.55 of AMD's flops on six sky130 designs of 73k to
//! 795k unknowns, and 0.47, 0.38, 0.38 on the three largest (round 4
//! `bigdesigns`, counts on real extracted structure with synthetic device
//! values, reproduced by its audit); 0.49 to 0.68 on three real matrices in
//! round 3; it loses on two of four designs under 6k unknowns, which is why
//! it is admitted on thick blocks only.
//! Kill experiment: the orderings of `run_design.py <name> struct` (round 4
//! `bigdesigns`); dead if its flops are not below minimum degree's on a
//! thick block. Run in rounds 3 and 4 on nine real designs: not met on any
//! thick one.
//! Cites: build brief 2.5 item 1 and 4.6 ("Use nested dissection on thick
//! blocks"); round 3 `audit/AUDIT.md` 5.2 item 1; round 4 `audit/AUDIT.md`,
//! changes 15 and 21.
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const Error`: why it cannot order.
//! - `pub fn order(gpa: Allocator, pattern: Pattern, elimination: []core.UnknownId) Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Pattern = core.pattern.Pattern;

/// The planner's tag for this item (`plan.Item`).
pub const item = .nested_dissection;
/// Its class (`plan.Class`): the same solution, another order of elimination.
pub const class = .exact;
/// An ordering reads the pattern alone.
pub const requires: core.requirements.Set = .empty;

/// Why the ordering did not run.
pub const Error = Allocator.Error || error{
    /// Nested dissection is not ported.
    NotBuilt,
};

/// Writes into `elimination` the order in which the unknowns of `pattern`'s
/// symmetrised graph are eliminated: `elimination[k]` is eliminated at
/// step `k`. Scratch comes from `gpa` and is freed before it returns. Not
/// built: fails with `error.NotBuilt` (known gap `nested_dissection`).
/// Asserts one entry per unknown.
pub fn order(gpa: Allocator, pattern: Pattern, elimination: []core.UnknownId) Error!void {
    assert(elimination.len == pattern.unknownCount());
    assert(pattern.slotCount() >= pattern.unknownCount());
    _ = gpa;
    return error.NotBuilt;
}
