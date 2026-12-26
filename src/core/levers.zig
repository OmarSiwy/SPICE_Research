//! Lever classes: how far an alternative path may move a result from the
//! reference path, and so which oracle it owes. Every alternative path
//! declares one class, and a plan says the class of each of its choices.
//! Cites: build brief 2.2 ("Lever classes") and 4.9; ESpice
//! `docs/perf_research/11-lever-gate.md` through the brief.
//!
//! Contents:
//! - `pub const LeverClass = enum(u8)`: the four classes, nearest the reference first.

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
};
