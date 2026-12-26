//! Fixture: a second analysis file for the registry tests, `op.zig`'s but for its name, its technique and its batches.
//! Cites: docs/ARCHITECTURE.md section 6.2.
//!
//! Contents: `name`, `Params`, `requires`, `default_technique`, `forms_lane_batches`, `family`,
//! `iterations_estimate`, `depends`, `run`.

const good = @import("op.zig");

pub const name = "fixture ac";
pub const Params = good.Params;
pub const requires = good.requires;
pub const default_technique = .nodal;
pub const forms_lane_batches = true;
pub const family = good.family;
pub const iterations_estimate = good.iterations_estimate;
pub const depends = good.depends;
pub const run = good.run;
