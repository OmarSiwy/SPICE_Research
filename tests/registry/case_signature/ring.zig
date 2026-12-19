//! Fixture: a bench case that does not conform. Its `build` takes a stage
//! count, not its own `Size`, so the build must fail naming this file and
//! that declaration.
//! Cites: docs/ARCHITECTURE.md section 6.4.
//!
//! Contents: `name`, `row`, `Size`, `size`, `build`, `analysis`, `Point`,
//! `points`, `expected_binding`, `evidence`, `status`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");

pub const name = "ring";
pub const row = "Pre-layout, single circuit";
pub const Size = struct { stages: u32 };
pub const size: Size = .{ .stages = 3 };
pub const analysis = .op;
pub const expected_binding: probe.Region = .evaluate;
pub const evidence = "a fixture";
pub const status: registry.case.Status = .runnable;
pub const Point = struct { volts: f64 };

pub fn build(gpa: Allocator, stages: u32) Allocator.Error!core.circuit.Circuit {
    _ = stages;
    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 1 });
    errdefer builder.deinit();
    return builder.finish();
}

pub fn points(arena: Allocator, at: Size) Allocator.Error![]const Point {
    _ = at;
    return arena.dupe(Point, &.{.{ .volts = 0 }});
}
