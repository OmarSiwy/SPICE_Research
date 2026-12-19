//! Fixture: a technique file that does not conform. It declares no
//! `provides`, so the build must fail naming this file and that declaration.
//! Cites: docs/ARCHITECTURE.md section 6.3.
//!
//! Contents: `name`, `unknowns`, `assemble`.

pub const name = "fixture loop";

pub fn unknowns() void {}

pub fn assemble() void {}
