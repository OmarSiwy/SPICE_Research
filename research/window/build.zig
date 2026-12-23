//! `added.zig` and `memory.zig` against the core of this worktree, as `../vs-ngspice/build.zig`
//! builds its driver: the core by its own `build.zig`, the programs on
//! the modules that build made for its `run` test root.
//!
//! Contents:
//! - `pub fn build(b: *std.Build) void`: step `install` (zig-out/bin/window-added, window-memory).

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dependency = b.dependency("core", .{ .target = target, .optimize = optimize });
    const run_module = testRoot(dependency, "run");
    const imports = run_module.import_table;
    const description = b.createModule(.{ .root_source_file = b.path("../vs-ngspice/description.zig"), .target = target, .optimize = optimize });
    const fixture = b.createModule(.{ .root_source_file = b.path("../../tests/fixtures/time_window.zig"), .target = target, .optimize = optimize });
    const added = b.createModule(.{ .root_source_file = b.path("added.zig"), .target = target, .optimize = optimize });
    const memory = b.createModule(.{ .root_source_file = b.path("memory.zig"), .target = target, .optimize = optimize });
    for ([_]*std.Build.Module{ description, added, memory }) |module| module.addImport("run", run_module);
    for ([_]*std.Build.Module{ added, memory }) |module| {
        module.addImport("bottleneck", testRoot(dependency, "bottleneck"));
        module.addImport("description", description);
    }
    added.addImport("fixture", fixture);
    for ([_][]const u8{ "core", "device", "exec", "probe", "solver", "assembly", "events", "techniques", "analyses" }) |name| {
        const module = imports.get(name) orelse imports.get("solver").?.import_table.get(name) orelse std.debug.panic("the core's run module reaches no '{s}'", .{name});
        for ([_]*std.Build.Module{ description, fixture, added, memory }) |into| into.addImport(name, module);
    }
    b.installArtifact(b.addExecutable(.{ .name = "window-added", .root_module = added }));
    b.installArtifact(b.addExecutable(.{ .name = "window-memory", .root_module = memory }));
}

// ---- private ----

/// The module the core's build made for its test root `name`.
fn testRoot(dependency: *std.Build.Dependency, name: []const u8) *std.Build.Module {
    const check = dependency.builder.top_level_steps.get("check") orelse @panic("the core has no check step");
    for (check.step.dependencies.items) |step| {
        const compile = step.cast(std.Build.Step.Compile) orelse continue;
        if (std.mem.eql(u8, compile.name, name)) return compile.root_module;
    }
    std.debug.panic("the core's check step has no test root named '{s}'", .{name});
}
