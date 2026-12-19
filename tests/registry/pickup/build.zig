//! Fixture build script of the registry pickup test: the directory `found/`
//! in, an executable that prints the registered names out. It calls the
//! repository's own `build/registry.zig`, which `pickup.py` copies beside
//! this file, and is never edited between the two builds of the test.
//! Cites: build brief 4.10 ("a new file must be picked up without touching
//! `build.zig`").
//!
//! Contents:
//! - `pub fn build(b: *std.Build) void`: the step `names`.

const std = @import("std");
const registry = @import("registry.zig");

pub fn build(b: *std.Build) void {
    const target = b.graph.host;
    const contract = b.createModule(.{ .root_source_file = b.path("contract.zig"), .target = target, .optimize = .debug });
    const found = registry.add(b, .{
        .name = "found",
        .directory = "found",
        .registry = contract,
        .contract = "file",
        .imports = &.{},
        .target = target,
        .optimize = .debug,
    });
    const root = b.createModule(.{ .root_source_file = b.path("main.zig"), .target = target, .optimize = .debug });
    root.addImport("found", found);
    const run = b.addRunArtifact(b.addExecutable(.{ .name = "names", .root_module = root }));
    b.step("names", "Print the name of every registered file").dependOn(&run.step);
}
