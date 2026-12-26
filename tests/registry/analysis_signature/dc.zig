//! Fixture: an analysis file that does not conform. Its `depends` takes no
//! parameter row, so the build must fail naming this file, the declaration
//! and the signature the contract fixes.
//! Cites: docs/ARCHITECTURE.md section 6.2.
//!
//! Contents: `name`, `Params`, `requires`, `default_technique`, `forms_lane_batches`, `family`,
//! `iterations_estimate`, `depends`, `run`.

const registry = @import("registry");
const good = @import("fixture_analyses").Module(.op);

pub const name = "fixture dc";
pub const Params = good.Params;
pub const requires = good.requires;
pub const default_technique = good.default_technique;
pub const forms_lane_batches = good.forms_lane_batches;
pub const family = good.family;
pub const iterations_estimate = good.iterations_estimate;

pub const run = good.run;

pub fn depends() registry.analysis.Prerequisites {
    return .{};
}
