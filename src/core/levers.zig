//! Lever classes: how far an alternative path may move a result from the
//! reference path, and so which oracle it owes. Every alternative path
//! declares one class; a plan admits a path by comparing its class with a
//! ceiling.
//! Cites: build brief 2.2 ("Lever classes") and 4.9; ESpice
//! `docs/perf_research/11-lever-gate.md` through the brief.
//!
//! Contents:
//! - `pub const LeverClass = enum(u8)`: the four classes, nearest the reference first.
//!     - `pub fn within(class: LeverClass, ceiling: LeverClass) bool`

const std = @import("std");

/// The class of an alternative path against the reference path, ordered by
/// distance from it.
pub const LeverClass = enum(u8) {
    /// Same operations in the same order. Oracle: the reference path, bitwise.
    exact,
    /// One summation order changes. Oracle: the reference path within rounding.
    rounding,
    /// The result moves within the Newton or truncation-error tolerance. Oracle: the reference path within that tolerance.
    tolerance,
    /// The published iterate, the acceptance test or the time grid changes. Needs an oracle of its own.
    mode,

    /// Whether a path of this class is admitted under `ceiling`: a
    /// `reference` run passes `.exact`, an ordinary run the widest class its
    /// accuracy contract allows.
    pub fn within(class: LeverClass, ceiling: LeverClass) bool {
        return @backingInt(class) <= @backingInt(ceiling);
    }
};

// ---- tests ----

test "LeverClass.within orders the classes by distance from the reference" {
    // Oracle: the order the brief lists them in, checked pair by pair.
    const order = [_]LeverClass{ .exact, .rounding, .tolerance, .mode };
    for (order, 0..) |class, i| for (order, 0..) |ceiling, j| {
        try std.testing.expectEqual(i <= j, class.within(ceiling));
    };
}
