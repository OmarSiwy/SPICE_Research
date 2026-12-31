//! The float types a plan may pick for a kernel whose error is corrected: a
//! preconditioner's factor. An answer, and anything a published value is
//! computed from without a correction, is always `f64`.
//! Cites: build brief 4.2 ("Precision is a type parameter") and 2.5
//! ("Narrow-precision representations", items 4 and 5).
//!
//! Contents:
//! - `pub const Precision = enum(u8)`: the float type a plan picks for a kernel.

/// The float type a plan picks for one kernel.
pub const Precision = enum(u8) { single, double };
