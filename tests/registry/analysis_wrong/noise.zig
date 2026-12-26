//! Fixture: an analysis file that does not conform. `requires` is a string, so the
//! build must fail naming this file and that declaration.
//! Cites: docs/ARCHITECTURE.md section 6.2.
//!
//! Contents: `name`, `Params`, `requires`, `default_technique`, `forms_lane_batches`, `family`,
//! `iterations_estimate`, `depends`, `run`.

const good = @import("fixture_analyses").Module(.op);

pub const name = "fixture noise";
pub const Params = good.Params;
pub const requires: []const u8 = "R1, R7";
pub const default_technique = good.default_technique;
pub const forms_lane_batches = good.forms_lane_batches;
pub const family = good.family;
pub const iterations_estimate = good.iterations_estimate;
pub const depends = good.depends;
pub const run = good.run;
