//! The `forecast` module: how long a simulation will take, before it runs.
//! A plan, a problem's features, a machine's rows and the log of earlier
//! runs in; a range of seconds with its terms and their evidence out. Pure
//! functions over plain data; `advise` runs them on a circuit. Imports
//! `probe`, `plan`, `events` and `solver` (the step rule). Re-exports only.
//! Cites: docs/ARCHITECTURE.md section 20; docs/DECISIONS.md FC1 to FC6, FC14.
//!
//! Contents:
//! - `pub const history`: the log of runs, and the habits and pace read from it.
//! - rounds (`rounds.zig`): `Range`, `Kind`, `Span`, `Extent`, `Habits`, `Rounds`, `leastSteps`, `least`, `inWindow`
//! - the machine's stage rows (`stages.zig`): `Stages`, `Row`, `Awake`, `Wire`, `RatioRow`, `Evaluation`, `Count`,
//!   `Basis`, `Price`, `run_regions`, `countOf`, `sizeOf`, `wiresOf`
//! - the forecast (`forecast.zig`): `Asked`, `Term`, `Forecast`, `RegionSet`, `of`, `cardMeasured`

const rounds = @import("rounds.zig");
const stages = @import("stages.zig");
const forecast = @import("forecast.zig");

/// The log of runs: `Record`, `write`, `parse`, and the habits and pace read from it.
pub const history = @import("history.zig");

pub const Range = rounds.Range;
pub const Kind = rounds.Kind;
pub const Span = rounds.Span;
pub const Extent = rounds.Extent;
pub const Habits = rounds.Habits;
pub const Rounds = rounds.Rounds;
pub const leastSteps = rounds.leastSteps;
pub const least = rounds.least;
pub const inWindow = rounds.inWindow;

pub const Stages = stages.Stages;
pub const Row = stages.Row;
pub const Awake = stages.Awake;
pub const Wire = stages.Wire;
pub const RatioRow = stages.RatioRow;
pub const Evaluation = stages.Evaluation;
pub const Count = stages.Count;
pub const Basis = stages.Basis;
pub const Price = stages.Price;
pub const run_regions = stages.run_regions;
pub const countOf = stages.countOf;
pub const sizeOf = stages.sizeOf;
pub const wiresOf = stages.wiresOf;

pub const Asked = forecast.Asked;
pub const Term = forecast.Term;
pub const Forecast = forecast.Forecast;
pub const RegionSet = forecast.RegionSet;
pub const of = forecast.of;
pub const cardMeasured = forecast.cardMeasured;

// ---- tests ----

test {
    _ = rounds;
    _ = stages;
    _ = history;
    _ = forecast;
}
