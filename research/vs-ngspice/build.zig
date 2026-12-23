//! The driver of the comparison with ngspice, built from the core's own
//! module graph without an edit to it: the core is a path dependency built
//! by its own `build.zig` with the options given here (`-Drelease`, or
//! `-Doptimize` for the development path, and `-Dprobe`), and the driver
//! imports the very modules that build makes for its `run` and `bottleneck`
//! test roots (the instance the options choose). So the driver links what a
//! caller of the core would link: in a release build the production models
//! inline, otherwise the model library.
//!
//! Contents:
//! - `pub fn build(b: *std.Build) void`: step `install` (zig-out/bin/vs-driver and vs-planes).

const std = @import("std");

pub fn build(b: *std.Build) void {
    const release = b.option(bool, "release", "Build the core as a release: ReleaseFast, models inline") orelse false;
    const probe = b.option(bool, "probe", "Build the core with its probe in") orelse false;
    const target = b.standardTargetOptions(.{});
    const optimize: std.lang.Optimize = if (release) .fast else b.standardOptimizeOption(.{});
    const dependency = if (release)
        b.dependency("core", .{ .target = target, .release = true, .probe = probe, .models = @as([]const u8, "bsim4va,bsimcmg,bsimimg,diode,mos1,psp103") })
    else
        b.dependency("core", .{ .target = target, .optimize = optimize, .probe = probe });
    const run_module = testRoot(dependency, "run");
    const bottleneck = testRoot(dependency, "bottleneck");
    for ([_][2][]const u8{ .{ "vs-driver", "driver.zig" }, .{ "vs-planes", "planes.zig" }, .{ "finfet", "finfet.zig" } }) |program| {
        const root = b.createModule(.{ .root_source_file = b.path(program[1]), .target = target, .optimize = optimize });
        root.addImport("run", run_module);
        root.addImport("bottleneck", bottleneck);
        root.addImport("description", testRoot(dependency, "description"));
        for ([_][]const u8{ "core", "exec", "probe", "assembly", "techniques", "device" }) |name| root.addImport(name, run_module.import_table.get(name).?);
        b.installArtifact(b.addExecutable(.{ .name = program[0], .root_module = root }));
    }
}

// ---- private ----

/// The module the core's build made for its test root `name`: the instance
/// of its graph that `-Doptimize`, `-Drelease` and `-Dprobe` chose.
fn testRoot(dependency: *std.Build.Dependency, name: []const u8) *std.Build.Module {
    const check = dependency.builder.top_level_steps.get("check") orelse @panic("the core has no check step");
    for (check.step.dependencies.items) |step| {
        const compile = step.cast(std.Build.Step.Compile) orelse continue;
        if (std.mem.eql(u8, compile.name, name)) return compile.root_module;
    }
    std.debug.panic("the core's check step has no test root named '{s}'", .{name});
}
