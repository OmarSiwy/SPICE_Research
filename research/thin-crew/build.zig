//! `crew.zig` against the core of this worktree, as `../vs-ngspice/build.zig`
//! builds its driver: the core as a release by its own `build.zig`, the
//! program on the modules that build made for its `run` test root.
//!
//! Contents:
//! - `pub fn build(b: *std.Build) void`: step `install` (zig-out/bin/thin-crew).

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const dependency = b.dependency("core", .{ .target = target, .release = true });
    const run_module = testRoot(dependency, "run");
    const program = b.createModule(.{ .root_source_file = b.path("crew.zig"), .target = target, .optimize = .fast });
    program.addImport("description", testRoot(dependency, "description"));
    for ([_][]const u8{ "core", "exec", "solver", "assembly", "techniques" }) |name| program.addImport(name, run_module.import_table.get(name).?);
    b.installArtifact(b.addExecutable(.{ .name = "thin-crew", .root_module = program }));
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
