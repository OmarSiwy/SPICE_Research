//! Fixture: a conforming technique file for the registry tests. No body does anything.
//! Cites: docs/ARCHITECTURE.md section 6.3.
//!
//! Contents: `name`, `provides`, `System`, `Planes`, `unknowns`, `stampLinear`, `assemble`.

const std = @import("std");
const core = @import("core");
const exec = @import("exec");
const assembly = @import("assembly");

pub const name = "fixture nodal";
pub const provides: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians });

pub const System = struct {};
pub const Planes = struct {};

pub fn unknowns(gpa: std.mem.Allocator, circuit: *const core.circuit.Circuit, layout: assembly.Layout) std.mem.Allocator.Error!System {
    _ = .{ gpa, circuit, layout };
    return .{};
}

pub fn stampLinear(system: *const System, circuit: *const core.circuit.Circuit, stage: assembly.Stage, planes: *Planes, volts: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void {
    _ = .{ system, circuit, stage, planes, volts, pool, width, site };
}

pub fn assemble(system: *const System, stage: assembly.Stage, planes: *Planes, x: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void {
    _ = .{ system, stage, planes, x, pool, width, site };
}
