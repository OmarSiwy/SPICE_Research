//! The core's exact factor as a library for a-timed: zig build -Doptimize=ReleaseFast, then zig-out/lib/libexact.so.

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dependency = b.dependency("core", .{ .target = target, .optimize = optimize });
    const sparse_lu = testRoot(dependency, "sparse_lu");
    const root = b.createModule(.{
        .root_source_file = b.path("exact.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "sparse_lu", .module = sparse_lu },
            .{ .name = "core", .module = sparse_lu.import_table.get("core").? },
        },
    });
    b.installArtifact(b.addLibrary(.{ .name = "exact", .linkage = .dynamic, .root_module = root }));
}

/// The module the core's build made for its test root `name`.
fn testRoot(dependency: *std.Build.Dependency, name: []const u8) *std.Build.Module {
    const check = dependency.builder.top_level_steps.get("check") orelse @panic("the core has no check step");
    for (check.step.dependencies.items) |step| {
        const compile = step.cast(std.Build.Step.Compile) orelse continue;
        if (std.mem.eql(u8, compile.name, name)) return compile.root_module;
    }
    std.debug.panic("the core's check step has no test root named '{s}'", .{name});
}
