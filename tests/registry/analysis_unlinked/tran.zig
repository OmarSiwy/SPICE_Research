//! Fixture: an analysis file that does not conform. Its default technique names
//! no file of the linked registry, so the build must fail naming this file.
//! Cites: docs/ARCHITECTURE.md section 6.2.
//!
//! Contents: `name`, `Params`, `schema`, `requires`, `default_technique`,
//! `forms_lane_batches`, `depends`, `evaluations`, `run`.

const core = @import("core");

pub const name = "fixture tran";
pub const Params = struct { points: u32 = 1 };
pub const schema = {};
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .complex_solves });
pub const default_technique = .tableau;
pub const forms_lane_batches = false;

pub fn depends() void {}

pub fn evaluations() void {}

pub fn run() void {}
