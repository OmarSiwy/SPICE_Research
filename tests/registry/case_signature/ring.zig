//! Fixture: a bench case that does not conform. Its `build` takes a stage
//! count, not its own `Size`, so the build must fail naming this file and
//! that declaration.
//! Cites: docs/ARCHITECTURE.md section 6.4.
//!
//! Contents: `name`, `row`, `Size`, `size`, `build`, `analysis`, `Point`,
//! `points`, `expected_binding`, `evidence`.

const std = @import("std");
const core = @import("core");
const good = @import("chain.zig");

pub const name = "ring";
pub const row = good.row;
pub const Size = good.Size;
pub const size = good.size;
pub const analysis = good.analysis;
pub const Point = good.Point;
pub const points = good.points;
pub const expected_binding = good.expected_binding;
pub const evidence = good.evidence;

pub fn build(gpa: std.mem.Allocator, stages: u32) std.mem.Allocator.Error!core.circuit.Circuit {
    return good.build(gpa, .{ .stages = stages });
}
