//! What an analysis publishes. Plain data; an analysis writes it, the output
//! layer and the embedders read it.
//! Cites: none (ESPice's own analysis/output contract).
//!
//! Contents:
//! - `pub const Result = struct`

/// A completed analysis payload. Every slice borrows from the owning
/// Problem and is valid until it is destroyed.
pub const Result = struct {
    plotname: []const u8,
    varnames: []const []const u8,
    is_complex: bool,
    npoints: usize,
    /// Point-major samples, `npoints * varnames.len` of them; a complex
    /// variable takes two adjacent f64s (real, imaginary).
    data: []const f64,
};
