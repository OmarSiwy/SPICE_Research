//! The contract of a technique file (`src/technique/<name>.zig`): what a
//! circuit formulation must declare, and the row the registry keeps of it.
//! Cites: build brief 4.5 ("Technique contract"); docs/ARCHITECTURE.md
//! section 6.3.
//!
//! Contents:
//! - `pub const required`: the declarations every technique file has.
//! - `pub fn Entry(comptime Linked: type) type`: the registry's row of one technique.
//! - `pub fn entry(comptime M: type, comptime path: []const u8, comptime Linked: type) Entry(Linked)`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const assembly = @import("assembly");
const conform = @import("conform.zig");

/// The declarations every technique file has: its system of one topology,
/// the values of one lane batch on it, and the three stages an analysis
/// calls, each of a type fixed here from the file's own `System` and
/// `Planes` and the device stage's types.
pub const required = [_]conform.Required{
    .{ .name = "name", .signature = "pub const name: []const u8", .shape = .text },
    .{ .name = "provides", .signature = "pub const provides: core.requirements.Set", .shape = .{ .exactly = core.requirements.Set } },
    .{ .name = "System", .signature = "pub const System: type", .shape = .type_declaration },
    .{ .name = "Planes", .signature = "pub const Planes: type", .shape = .type_declaration },
    .{
        .name = "unknowns",
        .signature = "pub fn unknowns(gpa: Allocator, circuit: *const core.circuit.Circuit, layout: assembly.Layout) Allocator.Error!System",
        .shape = .{ .signature = Unknowns },
    },
    .{
        .name = "stampLinear",
        .signature = "pub fn stampLinear(system: *const System, circuit: *const core.circuit.Circuit, stage: assembly.Stage, " ++
            "planes: *Planes, volts: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void",
        .shape = .{ .signature = StampLinear },
    },
    .{
        .name = "assemble",
        .signature = "pub fn assemble(system: *const System, stage: assembly.Stage, planes: *Planes, x: []const f64, " ++
            "pool: *exec.Pool, width: exec.Width, site: assembly.Site) void",
        .shape = .{ .signature = Assemble },
    },
};

/// The registry's row of one technique. `Linked` is unused: a technique
/// links to no other registry, and the parameter keeps the three contracts
/// one shape for the generator.
pub fn Entry(comptime Linked: type) type {
    comptime std.debug.assert(Linked == void);
    return struct {
        name: []const u8,
        provides: core.requirements.Set,
    };
}

/// Checks the file at `path` against `required` and returns its row. A file
/// that does not conform fails the build with a message naming `path`.
pub fn entry(comptime M: type, comptime path: []const u8, comptime Linked: type) Entry(Linked) {
    comptime conform.conform(M, path, &required, Linked);
    return .{ .name = M.name, .provides = M.provides };
}

// ---- private ----

/// The type of `unknowns`: the system of one topology, built from the circuit and its device layout.
fn Unknowns(comptime M: type) type {
    return fn (gpa: Allocator, circuit: *const core.circuit.Circuit, layout: assembly.Layout) Allocator.Error!M.System;
}

/// The type of `stampLinear`: the step-size planes of one lane batch.
fn StampLinear(comptime M: type) type {
    return fn (system: *const M.System, circuit: *const core.circuit.Circuit, stage: assembly.Stage, planes: *M.Planes, volts: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void;
}

/// The type of `assemble`: the Newton system at an iterate.
fn Assemble(comptime M: type) type {
    return fn (system: *const M.System, stage: assembly.Stage, planes: *M.Planes, x: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void;
}
