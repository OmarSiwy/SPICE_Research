//! The `sched` module: the scheduler. Requests (queries and dependency
//! edges) in; a schedule of waves and lane batches out, printable without
//! running, and a runner that executes it across the thread pool with one
//! outcome per lane. Imports `core` and `exec`. Re-exports only.
//! Cites: build brief 4.8; docs/ARCHITECTURE.md section 13.
//!
//! Contents:
//! - requests (`requests.zig`): `PatternId`, `EdgeId`, `Capacity`, `Row`, `Requests`
//! - the schedule (`schedule.zig`): `BatchId`, `Limits`, `Batch`, `Error`, `Schedule`
//! - the run (`run.zig`): `Status`, `run`

const requests = @import("requests.zig");
const schedule = @import("schedule.zig");
const running = @import("run.zig");

pub const PatternId = requests.PatternId;
pub const EdgeId = requests.EdgeId;
pub const Capacity = requests.Capacity;
pub const Row = requests.Row;
pub const Requests = requests.Requests;

pub const BatchId = schedule.BatchId;
pub const Limits = schedule.Limits;
pub const Batch = schedule.Batch;
pub const Error = schedule.Error;
pub const Schedule = schedule.Schedule;

pub const Status = running.Status;
pub const run = running.run;

// ---- tests ----

test {
    _ = requests;
    _ = schedule;
    _ = running;
}
