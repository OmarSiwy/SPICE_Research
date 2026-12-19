//! Precision roles: the role a quantity plays in, the float types it may be
//! carried in out. Precision is a parameter per kernel and per role, never
//! one global float type: an answer is always `f64`; a preconditioner and an
//! estimator level may be narrower because their error is corrected or
//! measured by an `f64` residual.
//! Cites: build brief 4.2 ("Precision is a type parameter") and 2.5
//! ("Narrow-precision representations", items 4 and 5).
//!
//! Contents:
//! - `pub const Role = enum(u8)`: what a quantity is used for.
//! - `pub const Precision = enum(u8)`: the float type a plan picks for a kernel.
//! - `pub fn Float(comptime precision: Precision) type`: that type.
//! - `pub fn allowed(role: Role, precision: Precision) bool`: whether the role may be carried that way.

const std = @import("std");

/// What a floating-point quantity is used for.
pub const Role = enum(u8) {
    /// A published value, or anything a published value is computed from without a correction step.
    answer,
    /// An approximate inverse applied inside an iteration whose residual is taken in `f64`.
    preconditioner,
    /// One level of a multilevel estimator, whose bias the telescoping sum removes.
    estimator_level,
};

/// The float type a plan picks for one kernel.
pub const Precision = enum(u8) { single, double };

/// The Zig float type of `precision`.
pub fn Float(comptime precision: Precision) type {
    return switch (precision) {
        .single => f32,
        .double => f64,
    };
}

/// Whether a quantity in `role` may be carried at `precision`. Use it in a
/// `comptime assert` where a kernel fixes its `Scalar`, and at plan time
/// where the planner picks one.
pub fn allowed(role: Role, precision: Precision) bool {
    return switch (role) {
        .answer => precision == .double,
        .preconditioner, .estimator_level => true,
    };
}

// ---- tests ----

test allowed {
    // Oracle: the rule as the brief states it, enumerated by hand for all six pairs.
    try std.testing.expect(allowed(.answer, .double));
    try std.testing.expect(!allowed(.answer, .single));
    try std.testing.expect(allowed(.preconditioner, .single));
    try std.testing.expect(allowed(.preconditioner, .double));
    try std.testing.expect(allowed(.estimator_level, .single));
    try std.testing.expect(allowed(.estimator_level, .double));
    try std.testing.expect(Float(.single) == f32);
    try std.testing.expect(Float(.double) == f64);
}
