//! The `registry` module: the contracts of the three globbed directories.
//! `build.zig` generates one module per directory whose every line calls
//! `<contract>.entry(file, path, Linked)` here. Imports `core`, `probe`,
//! `exec` and `assembly` (the types a technique stage takes).
//! Re-exports only.
//! Cites: build brief 4.5 and 4.11; docs/ARCHITECTURE.md sections 6 and 8.
//!
//! Contents:
//! - `pub const analysis`: the contract of `src/analysis/*.zig`.
//! - `pub const technique`: the contract of `src/technique/*.zig`.
//! - `pub const case`: the contract of `bench/*.zig`.
//! - `pub const Shape`, `pub const Required`, `pub const conform`: the check they share.

const conforming = @import("conform.zig");

/// The contract of an analysis file.
pub const analysis = @import("analysis.zig");
/// The contract of a technique file.
pub const technique = @import("technique.zig");
/// The contract of a bench case file.
pub const case = @import("case.zig");

pub const Shape = conforming.Shape;
pub const Required = conforming.Required;
pub const conform = conforming.conform;

// ---- tests ----

test {
    _ = conforming;
    _ = analysis;
    _ = technique;
    _ = case;
}
