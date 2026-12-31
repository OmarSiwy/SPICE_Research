//! The `linear` hot-path audit's driver, built from the core's own module
//! graph without an edit to it, as research/vs-ngspice does.
//!
//! Contents:
//! - `pub fn build(b: *std.Build) void`: step `install`: hotpath-linear, or hotpath-variants with `-Dvariants`.

const std = @import("std");

pub fn build(b: *std.Build) void {
    const probe = b.option(bool, "probe", "Build the core with its probe in") orelse true;
    const target = b.standardTargetOptions(.{});
    const dependency = b.dependency("core", .{ .target = target, .release = true, .probe = probe });
    const run_module = testRoot(dependency, "run");
    const table = run_module.import_table;
    const root = b.createModule(.{
        .root_source_file = b.path("driver.zig"),
        .target = target,
        .optimize = .fast,
        .imports = &.{
            .{ .name = "run", .module = run_module },
            .{ .name = "bottleneck", .module = testRoot(dependency, "bottleneck") },
            .{ .name = "core", .module = table.get("core").? },
            .{ .name = "device", .module = table.get("device").? },
            .{ .name = "exec", .module = table.get("exec").? },
            .{ .name = "probe", .module = table.get("probe").? },
            .{ .name = "matrix", .module = table.get("matrix").? },
            .{ .name = "sparse_lu", .module = table.get("sparse_lu").? },
            .{ .name = "eigen", .module = testRoot(dependency, "eigen") },
            .{ .name = "steady", .module = testRoot(dependency, "steady") },
            .{ .name = "assembly", .module = table.get("assembly").? },
            .{ .name = "technique", .module = table.get("technique").? },
            .{ .name = "small_signal", .module = testRoot(dependency, "small_signal") },
        },
    });
    if (!(b.option(bool, "variants", "Build only the variants' driver, on the patched copy of src/solver (variants.py)") orelse false)) {
        b.installArtifact(b.addExecutable(.{ .name = "hotpath-linear", .root_module = root }));
        return;
    }
    const sparse_lu = b.createModule(.{
        .root_source_file = b.path("copies/solver/linear/sparse_lu/root.zig"),
        .target = target,
        .optimize = .fast,
        .imports = &.{
            .{ .name = "core", .module = table.get("core").? },
            .{ .name = "exec", .module = table.get("exec").? },
            .{ .name = "matrix", .module = table.get("matrix").? },
        },
    });
    const variants = b.createModule(.{
        .root_source_file = b.path("variants_main.zig"),
        .target = target,
        .optimize = .fast,
        .imports = &.{
            .{ .name = "core", .module = table.get("core").? },
            .{ .name = "exec", .module = table.get("exec").? },
            .{ .name = "matrix", .module = table.get("matrix").? },
            .{ .name = "sparse_lu", .module = sparse_lu },
        },
    });
    b.installArtifact(b.addExecutable(.{ .name = "hotpath-variants", .root_module = variants }));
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
