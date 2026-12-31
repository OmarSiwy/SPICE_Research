//! The `advise` module: what a front end calls to know how long its circuit
//! will take, on the machine it runs on, before it runs, and the way to run
//! it. A `run.Session` on any circuit the public builder made in; the
//! options, their times and what those rest on out; after the run, a record
//! for the log. Calibrations and logs are values with a text form: where
//! they are kept is the caller's. Re-exports only.
//! Cites: docs/EXTENDING.md ("A front end"); docs/ARCHITECTURE.md section 20.
//!
//! Contents:
//! - `pub const calibration`: `Calibration`, `measure`, `write`, `parse` and the size sets.
//! - `pub const Hardware`, `pub const hardwareNow`: what this machine says it is.
//! - `pub const borrowed: Calibration`: another machine's, for one never calibrated.
//! - the question (`ask.zig`): `Known`, `Standing`, `Told`, `Option`, `Answer`, `ask`, `untried`, `card_under`, `record`
//! - `pub const leastRounds`: how many steps, points and frequencies a session takes at the least, before any set-up (`extent.zig`)
//! - a run beside its forecast (`taken.zig`): `Taken`, `StageTaken`, `roundsOf`, `stagesOf`
//! - the answer in words (`print.zig`): `Duration`, `print`, `printJson`, `printRefusal`

const calibrate = @import("calibrate");
const asking = @import("ask.zig");
const extent = @import("extent.zig");
const printing = @import("print.zig");
const taken = @import("taken.zig");

/// A machine measured for forecasts: measured, written, read.
pub const calibration = @import("calibration.zig");
/// The development host's calibration: what a machine without its own
/// borrows, every price then marked so (`forecast.Basis.borrowed`). Its
/// hardware names no real processor, so it passes for no machine's own.
pub const borrowed: calibration.Calibration = @import("borrowed.zon");

pub const Hardware = calibrate.hardware.Hardware;
pub const hardwareNow = calibrate.hardware.now;

pub const Known = asking.Known;
pub const Standing = asking.Standing;
pub const Told = asking.Told;
pub const Option = asking.Option;
pub const Answer = asking.Answer;
pub const ask = asking.ask;
pub const untried = asking.untried;
pub const card_under = asking.card_under;
pub const record = asking.record;
pub const leastRounds = extent.leastRounds;

pub const Taken = taken.Taken;
pub const StageTaken = taken.StageTaken;
pub const roundsOf = taken.roundsOf;
pub const stagesOf = taken.stagesOf;

pub const Duration = printing.Duration;
pub const print = printing.print;
pub const printJson = printing.printJson;
pub const printRefusal = printing.printRefusal;

// ---- tests ----

test {
    _ = calibration;
    _ = @import("card.zig");
    _ = asking;
    _ = printing;
    _ = taken;
}
