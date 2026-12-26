//! Fixture: a technique file that does not conform. It declares no
//! `provides`, so the build must fail naming this file and that declaration.
//! Cites: docs/ARCHITECTURE.md section 6.3.
//!
//! Contents: `name`, `System`, `Planes`, `unknowns`, `stampLinear`, `assemble`.

const good = @import("fixture_techniques").Module(.mna);

pub const name = "fixture loop";
pub const System = good.System;
pub const Planes = good.Planes;
pub const unknowns = good.unknowns;
pub const stampLinear = good.stampLinear;
pub const assemble = good.assemble;
