//! Fixture: a technique file that conforms, beside one that does not, so the
//! registry fails on the file at fault and not on the directory.
//! Cites: docs/ARCHITECTURE.md section 6.3.
//!
//! Contents: `name`, `provides`, `System`, `Planes`, `unknowns`, `stampLinear`, `assemble`.

const good = @import("fixture_techniques").Module(.mna);

pub const name = good.name;
pub const provides = good.provides;
pub const System = good.System;
pub const Planes = good.Planes;
pub const unknowns = good.unknowns;
pub const stampLinear = good.stampLinear;
pub const assemble = good.assemble;
