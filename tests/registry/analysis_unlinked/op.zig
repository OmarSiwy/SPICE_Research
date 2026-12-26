//! Fixture: an analysis file that conforms, beside one that does not, so the
//! registry fails on the file at fault and not on the directory.
//! Cites: docs/ARCHITECTURE.md section 6.2.
//!
//! Contents: `name`, `Params`, `requires`, `default_technique`, `forms_lane_batches`, `family`,
//! `iterations_estimate`, `depends`, `run`.

const good = @import("fixture_analyses").Module(.op);

pub const name = good.name;
pub const Params = good.Params;
pub const requires = good.requires;
pub const default_technique = good.default_technique;
pub const forms_lane_batches = good.forms_lane_batches;
pub const family = good.family;
pub const iterations_estimate = good.iterations_estimate;
pub const depends = good.depends;
pub const run = good.run;
