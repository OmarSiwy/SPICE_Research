//! Fixture: a bench case that does not conform. It declares no `evidence`, so
//! the build must fail naming this file and that declaration.
//! Cites: docs/ARCHITECTURE.md section 6.4.
//!
//! Contents: `name`, `row`, `Size`, `size`, `build`, `analysis`, `Point`,
//! `points`, `expected_binding`.

const good = @import("chain.zig");

pub const name = "ring";
pub const row = good.row;
pub const Size = good.Size;
pub const size = good.size;
pub const build = good.build;
pub const analysis = good.analysis;
pub const Point = good.Point;
pub const points = good.points;
pub const expected_binding = good.expected_binding;
