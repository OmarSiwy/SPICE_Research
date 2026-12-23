//! The `plan` module: the planner. A machine file, problem features, the
//! accuracy contract and the caller's pins in; one plan per query out, as
//! plain data and as text. Imports `core`, `probe` and `exec`. Re-exports only.
//! Cites: build brief 4.9; docs/ARCHITECTURE.md section 14.
//!
//! Contents:
//! - `pub const machine`: the machine file, its reader and its writer.
//! - `pub const cost`: the prices a plan is decided on.
//! - `pub const holding`: what a held factor costs against an exact one.
//! - `pub const ordering`: the admission of nested dissection by counts, at the symbolic step.
//! - `pub const sharingPays`: whether workers who share a thin factor make it sooner.
//! - `pub const FactorPrice`: the form of an exact factor's price (`factor_price.zig`).
//! - features (`features.zig`): `Family`, `Hints`, `ModelCount`, `Factor`, `FixedNodes`, `ReplayBar`, `Features`, `thick_pairs_per_unknown`, `mesh_block_unknowns_min`
//! - the registered items (`registered.zig`): `Class`, `Item`, `ItemSet`, `Contract`
//! - the plan (`plan.zig`): `Technique`, `Nonlinear`, `Linear`, `Integrator`, `Steady`,
//!   `Initialiser`, `Bypass`, `Estimator`, `Sweep`, `Unknowns`, `Ordering`, `SolveForm`, `ThinFactor`, `Combination`,
//!   `Placement`, `Field`, `Reason`, `Basis`, `Overrides`, `Plan`
//! - placement (`place.zig`): `Error`, `Refusal`, `place`, `refusal`, `modelWidths`,
//!   `windowWidth`

const features = @import("features.zig");
const registered = @import("registered.zig");
const planning = @import("plan.zig");
const placing = @import("place.zig");

/// The machine file: its schema, `parse`, `write` and `flaw`.
pub const machine = @import("machine.zig");
/// The cost model: `margin` and the prices of each part on each side.
pub const cost = @import("cost.zig");
/// What a held factor costs against an exact one: `price`, `pays`, `mayPay`.
pub const holding = @import("holding.zig");
/// The form of an exact factor's price.
pub const FactorPrice = @import("factor_price.zig").FactorPrice;
/// Whether workers who share a thin factor make it sooner, by its counts.
pub const sharingPays = @import("factoring.zig").sharingPays;
/// Whether nested dissection's factor structure is worth building: `worthOrdering`, `pays`.
pub const ordering = @import("ordering.zig");

pub const Family = features.Family;
pub const Hints = features.Hints;
pub const ModelCount = features.ModelCount;
pub const Factor = features.Factor;
pub const FixedNodes = features.FixedNodes;
pub const ReplayBar = features.ReplayBar;
pub const Features = features.Features;
pub const thick_pairs_per_unknown = features.thick_pairs_per_unknown;
pub const mesh_block_unknowns_min = features.mesh_block_unknowns_min;

pub const Class = registered.Class;
pub const Item = registered.Item;
pub const ItemSet = registered.Set;
pub const Contract = registered.Contract;

pub const Technique = planning.Technique;
pub const Nonlinear = planning.Nonlinear;
pub const Linear = planning.Linear;
pub const Integrator = planning.Integrator;
pub const Steady = planning.Steady;
pub const Initialiser = planning.Initialiser;
pub const Bypass = planning.Bypass;
pub const Estimator = planning.Estimator;
/// How a sweep's points start: cold, or from the point before.
pub const Sweep = planning.Sweep;
pub const Unknowns = planning.Unknowns;
pub const Ordering = planning.Ordering;
pub const SolveForm = planning.SolveForm;
pub const ThinFactor = planning.ThinFactor;
pub const Combination = planning.Combination;
pub const Placement = planning.Placement;
pub const Field = planning.Field;
pub const Reason = planning.Reason;
pub const Basis = planning.Basis;
pub const Overrides = planning.Overrides;
pub const Plan = planning.Plan;

pub const Error = placing.Error;
pub const Refusal = placing.Refusal;
pub const place = placing.place;
pub const refusal = placing.refusal;
pub const modelWidths = placing.modelWidths;
pub const windowWidth = placing.windowWidth;

// ---- tests ----

test {
    _ = features;
    _ = machine;
    _ = cost;
    _ = holding;
    _ = @import("factor_price.zig");
    _ = ordering;
    _ = registered;
    _ = planning;
    _ = placing;
    _ = @import("factoring.zig");
}
