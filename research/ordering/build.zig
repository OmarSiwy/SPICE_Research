//! The ordering comparison's driver, built from the core's own module graph
//! without an edit to it, as `research/vs-ngspice` is: the core is a path
//! dependency, and the driver imports the `solver` and `core` modules its
//! build makes for the `solver` test root.
//!
//! Contents:
//! - `pub fn build(b: *std.Build) void`: step `install` (zig-out/bin/ordering-driver), and
//!   step `test`, the core's `solver` root tests alone (`-Dtest-filter`), for the edit loop.

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dependency = b.dependency("core", .{ .target = target, .optimize = optimize });
    const solver = testRoot(dependency, "solver");
    const root = b.createModule(.{
        .root_source_file = b.path("driver.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "solver", .module = solver },
            .{ .name = "core", .module = solver.import_table.get("core").? },
        },
    });
    b.installArtifact(b.addExecutable(.{ .name = "ordering-driver", .root_module = root }));
    const filters = b.option([]const []const u8, "test-filter", "Run only the solver tests whose names contain this text") orelse &.{};
    const tests = b.addTest(.{ .name = "solver", .root_module = solver, .filters = filters });
    b.step("test", "Run the core's solver tests").dependOn(&b.addRunArtifact(tests).step);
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
