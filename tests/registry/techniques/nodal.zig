//! Fixture: a conforming technique file for the registry tests. No body does anything.
//! Cites: docs/ARCHITECTURE.md section 6.3.
//!
//! Contents: `name`, `provides`, `unknowns`, `assemble`.

const core = @import("core");

pub const name = "fixture nodal";
pub const provides: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians });

pub fn unknowns() void {}

pub fn assemble() void {}
