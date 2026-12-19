//! Fixture: an analysis file for the registry tests. No body does anything.
//! Cites: docs/ARCHITECTURE.md section 6.2.
//!
//! Contents: `name`, `Params`, `schema`, `requires`, `default_technique`,
//! `forms_lane_batches`, `depends`, `evaluations`, `run`.

const core = @import("core");

pub const name = "fixture ac";
pub const Params = struct { points: u32 = 1 };
pub const schema = {};
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .complex_solves });
pub const default_technique = .nodal;
pub const forms_lane_batches = true;

pub fn depends() void {}

pub fn evaluations() void {}

pub fn run() void {}
