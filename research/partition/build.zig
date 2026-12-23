//! `count.zig` against the core of this worktree with `woken.patch` on top,
//! as `../window/build.zig` builds its programs: the core by its own
//! `build.zig`, the program on the modules that build made for its `run` test root.
//!
//! Contents:
//! - `pub fn build(b: *std.Build) void`: step `install` (zig-out/bin/partition-count).

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dependency = b.dependency("core", .{ .target = target, .optimize = optimize });
    const run_module = testRoot(dependency, "run");
    const count = b.createModule(.{ .root_source_file = b.path("count.zig"), .target = target, .optimize = optimize });
    count.addImport("run", run_module);
    for ([_][]const u8{ "bottleneck", "description" }) |name| count.addImport(name, testRoot(dependency, name));
    const imports = run_module.import_table;
    for ([_][]const u8{ "core", "exec", "probe", "solver", "assembly", "techniques" }) |name| {
        count.addImport(name, imports.get(name) orelse std.debug.panic("the core's run module reaches no '{s}'", .{name}));
    }
    b.installArtifact(b.addExecutable(.{ .name = "partition-count", .root_module = count }));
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
