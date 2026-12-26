//! Fixture: a second technique file for the registry tests, `mna.zig`'s under another name.
//! Cites: docs/ARCHITECTURE.md section 6.3.
//!
//! Contents: `name`, `provides`, `System`, `Planes`, `unknowns`, `stampLinear`, `assemble`.

const good = @import("mna.zig");

pub const name = "fixture nodal";
pub const provides = good.provides;
pub const System = good.System;
pub const Planes = good.Planes;
pub const unknowns = good.unknowns;
pub const stampLinear = good.stampLinear;
pub const assemble = good.assemble;
