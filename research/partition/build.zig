//! `count.zig` (with `-Dcount`, on a core with `woken.patch` on top) or
//! `reads.zig` against the core of this worktree, as `../window/build.zig`
//! builds its programs: the core by its own `build.zig`, the program on the
//! modules that build made for its `run` test root.
//!
//! Contents:
//! - `pub fn build(b: *std.Build) void`: step `install` (zig-out/bin/partition-count or partition-reads).

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dependency = b.dependency("core", .{ .target = target, .optimize = optimize });
    const run_module = testRoot(dependency, "run");
    const name_of = if (b.option(bool, "count", "count.zig in place of reads.zig") orelse false) "count" else "reads";
    const program = b.createModule(.{ .root_source_file = b.path(b.fmt("{s}.zig", .{name_of})), .target = target, .optimize = optimize });
    program.addImport("run", run_module);
    for ([_][]const u8{ "bottleneck", "description" }) |name| program.addImport(name, testRoot(dependency, name));
    const imports = run_module.import_table;
    for ([_][]const u8{ "core", "exec", "probe", "solver", "assembly", "techniques", "kernel" }) |name| {
        program.addImport(name, imports.get(name) orelse imports.get("assembly").?.import_table.get(name) orelse std.debug.panic("the core's run module reaches no '{s}'", .{name}));
    }
    b.installArtifact(b.addExecutable(.{ .name = b.fmt("partition-{s}", .{name_of}), .root_module = program }));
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
