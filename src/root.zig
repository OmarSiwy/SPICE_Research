//! The `circuit_core` module: the public surface of the core, as one import.
//! In: the modules of docs/ARCHITECTURE.md section 2. Out: their names.
//! Re-exports only; nothing here has a body.
//! Cites: docs/ARCHITECTURE.md section 2.
//!
//! Contents:
//! - `pub const core`: handles, tables, pattern, lanes, options, the result boundary.
//! - `pub const probe`: regions, the ledger, the scope.
//! - `pub const exec`: backends, the pool, the kernel run and launch.
//! - `pub const kernel`: element functions.
//! - `pub const analyses`: the generated registry of `src/analysis/`.
//! - `pub const technique`: the formulation, `src/device/technique/charge_flux_mna.zig`.

pub const core = @import("core");
pub const probe = @import("probe");
pub const exec = @import("exec");
pub const kernel = @import("kernel");
pub const analyses = @import("analyses");
pub const technique = @import("technique");

// ---- tests ----

test {
    _ = analyses.entries;
    _ = technique;
}
