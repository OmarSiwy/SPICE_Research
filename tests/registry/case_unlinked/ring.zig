//! Fixture: a bench case that does not conform. Its analysis names no file of
//! the linked registry, so the build must fail naming this file.
//! Cites: docs/ARCHITECTURE.md section 6.4.
//!
//! Contents: `name`, `row`, `Size`, `size`, `build`, `analysis`, `Point`,
//! `points`, `expected_binding`, `evidence`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");

pub const name = "ring";
pub const row = "Cold operating point";
pub const Size = struct { stages: u32 };
pub const size: Size = .{ .stages = 3 };
pub const analysis = .tableau;
pub const expected_binding: probe.Region = .converge;
pub const evidence = "a fixture";
pub const Point = struct { volts: f64 };

pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    _ = at;
    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 1 });
    errdefer builder.deinit();
    return builder.finish();
}

pub fn points(arena: Allocator, at: Size) Allocator.Error![]const Point {
    _ = at;
    return arena.dupe(Point, &.{.{ .volts = 0 }});
}
