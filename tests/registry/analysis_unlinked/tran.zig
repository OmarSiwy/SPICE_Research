//! Fixture: an analysis file that does not conform. Its default technique names
//! no file of the linked registry, so the build must fail naming this file.
//! Cites: docs/ARCHITECTURE.md section 6.2.
//!
//! Contents: `name`, `Params`, `requires`, `default_technique`, `forms_lane_batches`, `family`,
//! `iterations_estimate`, `depends`, `run`.

const good = @import("fixture_analyses").Module(.op);

pub const name = "fixture tran";
pub const Params = good.Params;
pub const requires = good.requires;
pub const default_technique = .tableau;
pub const forms_lane_batches = good.forms_lane_batches;
pub const family = good.family;
pub const iterations_estimate = good.iterations_estimate;
pub const depends = good.depends;
pub const run = good.run;
