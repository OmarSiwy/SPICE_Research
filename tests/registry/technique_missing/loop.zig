//! Fixture: a technique file that does not conform. It declares no
//! `provides`, so the build must fail naming this file and that declaration.
//! Cites: docs/ARCHITECTURE.md section 6.3.
//!
//! Contents: `name`, `System`, `Planes`, `unknowns`, `stampLinear`, `assemble`.

const std = @import("std");
const core = @import("core");
const exec = @import("exec");
const assembly = @import("assembly");

pub const name = "fixture loop";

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
