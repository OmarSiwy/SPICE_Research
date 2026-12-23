//! The assembly's microbenchmark, built from the core's own module graph
//! without an edit to it (as research/vs-ngspice does): the driver imports
//! the modules the core's build made for its `run` test root, probe out,
//! its reader of circuit descriptions among them.
//!
//! Contents:
//! - `pub fn build(b: *std.Build) void`: step `install` (zig-out/bin/assembly-driver).

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dependency = b.dependency("core", .{ .target = target, .optimize = optimize });
    const run = testRoot(dependency, "run");
    var imports: std.ArrayList(std.Build.Module.Import) = .empty;
    for ([_][]const u8{ "core", "device", "exec", "probe", "assembly", "techniques", "solver" }) |name| {
        imports.append(b.allocator, .{ .name = name, .module = run.import_table.get(name).? }) catch @panic("OOM");
    }
    const kernel = run.import_table.get("assembly").?.import_table.get("kernel").?;
    imports.append(b.allocator, .{ .name = "kernel", .module = kernel }) catch @panic("OOM");
    imports.append(b.allocator, .{ .name = "description", .module = testRoot(dependency, "description") }) catch @panic("OOM");
    const root = b.createModule(.{ .root_source_file = b.path("driver.zig"), .target = target, .optimize = optimize, .imports = imports.items });
    b.installArtifact(b.addExecutable(.{ .name = "assembly-driver", .root_module = root }));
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
