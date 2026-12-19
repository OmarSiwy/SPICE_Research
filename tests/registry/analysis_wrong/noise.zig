//! Fixture: an analysis file that does not conform. `requires` is a string, so the
//! build must fail naming this file and that declaration.
//! Cites: docs/ARCHITECTURE.md section 6.2.
//!
//! Contents: `name`, `Params`, `schema`, `requires`, `default_technique`,
//! `forms_lane_batches`, `depends`, `evaluations`, `run`.

const core = @import("core");

pub const name = "fixture noise";
pub const Params = struct { points: u32 = 1 };
pub const schema = {};
pub const requires: []const u8 = "R1, R7";
pub const default_technique = .mna;
pub const forms_lane_batches = true;

pub fn depends() void {}

pub fn evaluations() void {}

pub fn run() void {}
