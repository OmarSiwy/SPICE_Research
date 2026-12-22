//! The factor's microbenchmark, built from the core's own module graph
//! without an edit to it (as research/vs-ngspice does): the core is a path
//! dependency, and the driver imports the modules its build made for the
//! suites' test root (probe out).
//!
//! Contents:
//! - `pub fn build(b: *std.Build) void`: step `install` (zig-out/bin/factor-driver, lanes-driver), and `solver-tests` and `suite-tests` for the edit loop.

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dependency = b.dependency("core", .{ .target = target, .optimize = optimize });
    const suites = testRoot(dependency, "suites_probe_off");
    const solver = suites.import_table.get("solver").?;
    const root = b.createModule(.{
        .root_source_file = b.path("driver.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "core", .module = suites.import_table.get("core").? },
            .{ .name = "solver", .module = solver },
            .{ .name = "exec", .module = solver.import_table.get("exec").? },
            .{ .name = "techniques", .module = suites.import_table.get("techniques").? },
            .{ .name = "assembly", .module = suites.import_table.get("assembly").? },
            .{ .name = "circuits", .module = suites.import_table.get("circuits").? },
            .{ .name = "bench_cards", .module = suites.import_table.get("bench_cards").? },
        },
    });
    b.installArtifact(b.addExecutable(.{ .name = "factor-driver", .root_module = root }));
    const lanes = b.createModule(.{
        .root_source_file = b.path("lanes.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "core", .module = suites.import_table.get("core").? },
            .{ .name = "solver", .module = solver },
            .{ .name = "exec", .module = solver.import_table.get("exec").? },
        },
    });
    b.installArtifact(b.addExecutable(.{ .name = "lanes-driver", .root_module = lanes }));

    // The solver module's own tests alone, for the edit loop (the core's
    // `zig build test` is the gate).
    const filters = b.option([]const []const u8, "test-filter", "Run only the tests whose names contain this text") orelse &.{};
    const solver_tests = b.addTest(.{ .name = "solver-tests", .root_module = testRoot(dependency, "solver"), .filters = filters });
    b.step("solver-tests", "Run the solver module's tests").dependOn(&b.addRunArtifact(solver_tests).step);
    const suite_tests = b.addTest(.{ .name = "suite-tests", .root_module = suites, .filters = filters });
    b.step("suite-tests", "Run the merge tier's suites that take the probe out").dependOn(&b.addRunArtifact(suite_tests).step);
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
