//! The `bottleneck` module: the bench beside the spine. A case of `bench/`
//! in; its measurement (calls, items and nanoseconds per region, repeated)
//! and its report (a TSV and a table that names the weakest region) out.
//! The regions are the spine's own (`probe.Region`), so the bench adds no
//! stage of its own. Imports `core`, `probe`, `exec`, `device`,
//! `registry`, `plan`, `run` and `analyses`. Re-exports only.
//! Cites: build brief 4.11; docs/BENCH.md; docs/ARCHITECTURE.md section 16.
//!
//! Contents:
//! - `pub const measure`, `pub const session`, `pub const Measurement`, `pub const Counts`,
//!   `pub const Outcome`, `pub const Pools`, `pub const Error`, `pub const pins`,
//!   `pub const repeats`, `pub const warm_ups`, `pub const Refusal`, `pub const refusal`: the runner.
//! - `pub const report`: the summary, the TSV and the table.
//! - `pub const machine: plan.machine.Machine`: the machine file the bench prices against.

const plan = @import("plan");
const measuring = @import("measure.zig");

/// The summary of a measurement, its TSV and its table.
pub const report = @import("report.zig");

/// The machine file the bench prices against (`machine.zon`).
pub const machine: plan.machine.Machine = @import("machine.zon");

pub const measure = measuring.measure;
pub const session = measuring.session;
pub const Measurement = measuring.Measurement;
pub const Counts = measuring.Counts;
pub const Outcome = measuring.Outcome;
pub const Pools = measuring.Pools;
pub const Error = measuring.Error;
pub const pins = measuring.pins;
pub const repeats = measuring.repeats;
pub const warm_ups = measuring.warm_ups;
pub const Refusal = measuring.Refusal;
pub const refusal = measuring.refusal;

// ---- tests ----

test {
    _ = measuring;
    _ = report;
}
