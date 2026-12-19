//! Fixture: a bench case that conforms, beside one that does not, so the
//! registry fails on the file at fault and not on the directory.
//! Cites: docs/ARCHITECTURE.md section 6.4.
//!
//! Contents: `name`, `row`, `Size`, `size`, `build`, `analysis`, `Point`,
//! `points`, `expected_binding`, `evidence`, `status`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");

pub const name = "chain";
pub const row = "Cold operating point";
pub const Size = struct { stages: u32 };
pub const size: Size = .{ .stages = 3 };
pub const analysis = .op;
pub const expected_binding: probe.Region = .converge;
pub const evidence = "a fixture";
pub const status: registry.case.Status = .runnable;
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
