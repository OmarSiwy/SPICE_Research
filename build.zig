//! The build of the circuit core: source files in, the module graph, the GPU
//! kernel images, the three globbed registries and every check of
//! `zig build test` out. The module graph here is the dependency rule of
//! docs/ARCHITECTURE.md section 2: a module that imports one below it in
//! `module_specs` panics the build.
//! Cites: build brief 3 (toolchain items 4 and 6), 4.5 and 4.11; the `zig`
//! skill's zero-cost.md (the probe wiring) and code-style zig.md (the DAG).
//!
//! Contents:
//! - `pub fn build(b: *std.Build) void`: steps `install`, `test`, `check`, `bench`;
//!   options `-Dprobe`, `-Dcase`, `-Dcuda-arch`, `-Dhip-arch`.

const std = @import("std");
const gompute_build = @import("gompute");
const registry = @import("build/registry.zig");

const Module = std.Build.Module;

/// One module or test root: its name, its root file, the modules it imports
/// by name, and whether it calls into libc.
const Spec = struct { name: []const u8, path: []const u8, imports: []const []const u8, link_libc: bool = false };

/// The module DAG, leaves first. A module may import only modules listed
/// above it, plus the generated ones made before the list: `gompute`,
/// `probe_options`, `probe_on`, `probe_off`.
const module_specs = [_]Spec{
    .{ .name = "core", .path = "src/core/root.zig", .imports = &.{} },
    .{ .name = "probe", .path = "src/probe/root.zig", .imports = &.{ "core", "probe_options" } },
    // Gompute loads the GPU drivers with dlopen, so `exec` links libc.
    .{ .name = "exec", .path = "src/exec/root.zig", .imports = &.{ "core", "gompute" }, .link_libc = true },
    .{ .name = "kernel", .path = "src/kernel/root.zig", .imports = &.{ "core", "exec" } },
    .{ .name = "registry", .path = "src/registry/root.zig", .imports = &.{ "core", "probe" } },
};

/// Modules a globbed analysis, technique or bench file may import by name.
const globbed_imports = [_][]const u8{ "core", "probe", "exec", "kernel" };

/// The suites under `tests/`: each is a test root of its own.
const suite_specs = [_]Spec{
    .{ .name = "kernels", .path = "tests/kernels.zig", .imports = &.{ "core", "exec", "kernel" } },
    .{ .name = "probe_counts", .path = "tests/probe_counts.zig", .imports = &.{ "core", "exec", "probe_on" } },
    .{ .name = "probe_off", .path = "tests/probe_off.zig", .imports = &.{ "core", "probe_off" } },
    .{ .name = "registry_lists", .path = "tests/registry/lists.zig", .imports = &.{ "core", "fixture_techniques", "fixture_analyses" } },
};

/// A file that must fail to compile, and the message its error must end with.
const FailSpec = struct { name: []const u8, path: []const u8, imports: []const []const u8, message: []const u8 };

const compile_fail_specs = [_]FailSpec{
    .{
        .name = "launch_wrong_column",
        .path = "tests/compile_fail/launch_wrong_column.zig",
        .imports = &.{ "core", "exec", "kernel" },
        .message = "expected type '*launch.DeviceColumn(.cuda,f64)', found '*launch.DeviceColumn(.cuda,f32)'",
    },
    .{
        .name = "kernel_entry_mismatch",
        .path = "tests/compile_fail/kernel_entry_mismatch.zig",
        .imports = &.{ "core", "exec" },
        .message = "kernel 'mismatched': entry parameter 1 is [*]f32, its declaration needs [*]f64",
    },
    .{
        .name = "requirement_unmet",
        .path = "tests/compile_fail/requirement_unmet.zig",
        .imports = &.{"core"},
        .message = "pss on tableau: requires R5 (adjoint_solves) R9 (matrix_free), which the combination does not provide",
    },
    .{
        .name = "technique_missing",
        .path = "tests/compile_fail/registry_entries.zig",
        .imports = &.{"fixture_technique_missing"},
        .message = "tests/registry/technique_missing/loop.zig: missing declaration `pub const provides: core.requirements.Set`",
    },
    .{
        .name = "analysis_wrong",
        .path = "tests/compile_fail/registry_entries.zig",
        .imports = &.{"fixture_analysis_wrong"},
        .message = "tests/registry/analysis_wrong/noise.zig: declaration `requires` has type `[]const u8`, expected `pub const requires: core.requirements.Set`",
    },
    .{
        .name = "analysis_unlinked",
        .path = "tests/compile_fail/registry_entries.zig",
        .imports = &.{"fixture_analysis_unlinked"},
        .message = "tests/registry/analysis_unlinked/tran.zig: declaration `default_technique` names `tableau`, which is no file of the linked registry",
    },
};

/// The cases of `tests/asserts.zig`: each must abort on an assertion.
const assert_cases = [_][]const u8{ "handle_none_index", "handle_from_sentinel", "table_over_capacity" };

/// The pairs `tools/asm_probe.py` compares in `tests/codegen.zig`.
const codegen_pairs = [_][]const u8{
    "gen_handle_index=hand_handle_index",
    "gen_lanes_select=hand_lanes_select",
    "gen_lane_index=hand_lane_index",
    "gen_probe_off=hand_probe_off",
};

const Steps = struct { check: *std.Build.Step, tests: *std.Build.Step };

const KernelImages = struct {
    /// The `gompute` instance wired to this build's kernel images.
    gompute: *Module,
    /// The PTX of `src/kernel/root.zig`.
    ptx: std.Build.LazyPath,
};

const Context = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    steps: Steps,
    /// Every module made so far, by the name others import it under.
    modules: std.StringArrayHashMapUnmanaged(*Module) = .empty,

    fn module(context: *Context, name: []const u8, importer: []const u8) *Module {
        return context.modules.get(name) orelse std.debug.panic(
            "'{s}' imports '{s}', which is not above it in build.zig",
            .{ importer, name },
        );
    }

    fn put(context: *Context, name: []const u8, made: *Module) void {
        context.modules.putNoClobber(context.b.allocator, name, made) catch @panic("OOM");
    }

    /// Creates the module of `spec`, resolving its imports against the modules made so far.
    fn create(context: *Context, spec: Spec) *Module {
        const made = context.b.createModule(.{
            .root_source_file = context.b.path(spec.path),
            .target = context.target,
            .optimize = context.optimize,
            .link_libc = if (spec.link_libc) true else null,
        });
        for (spec.imports) |name| made.addImport(importName(name), context.module(name, spec.name));
        return made;
    }

    /// Adds `root` as a test root: run by `test`, type-checked by `check`.
    fn addTestRoot(context: *Context, name: []const u8, root: *Module) void {
        const b = context.b;
        context.steps.tests.dependOn(&b.addRunArtifact(b.addTest(.{ .name = name, .root_module = root })).step);
        context.steps.check.dependOn(&b.addTest(.{ .name = name, .root_module = root }).step);
    }
};

pub fn build(b: *std.Build) void {
    const probe_enabled = b.option(bool, "probe", "Record calls, items and nanoseconds per region (default: off)") orelse false;
    const case = b.option([]const u8, "case", "The one bench case `zig build bench` runs (default: all)");
    const cuda_arch = b.option([]const u8, "cuda-arch", "NVPTX CPU the kernel PTX targets (default: sm_75)") orelse "sm_75";
    const hip_arch = b.option([]const u8, "hip-arch", "AMDGCN CPU the kernel HSACO targets (default: gfx1100)") orelse "gfx1100";

    var context: Context = .{
        .b = b,
        .target = b.standardTargetOptions(.{}),
        .optimize = b.standardOptimizeOption(.{}),
        .steps = .{
            .check = b.step("check", "Type-check every test root without emitting or running it"),
            .tests = b.step("test", "Run every unit test, suite, compile-fail case and codegen check"),
        },
    };

    const kernels = addKernelImages(&context, cuda_arch, hip_arch);
    context.put("gompute", kernels.gompute);
    context.put("probe_options", probeOptions(b, probe_enabled));
    for (module_specs) |spec| {
        context.put(spec.name, context.create(spec));
        context.addTestRoot(spec.name, context.module(spec.name, spec.name));
    }
    addProbeVariants(&context);

    _ = addRegistry(&context, "techniques", "src/technique", "technique", null, &globbed_imports);
    _ = addRegistry(&context, "analyses", "src/analysis", "analysis", "techniques", &globbed_imports);
    context.put("circuit_core", context.create(.{
        .name = "circuit_core",
        .path = "src/root.zig",
        .imports = &.{ "core", "probe", "exec", "kernel", "analyses", "techniques" },
    }));
    context.addTestRoot("circuit_core", context.module("circuit_core", "circuit_core"));
    const cases = addRegistry(&context, "cases", "bench", "case", "analyses", &(globbed_imports ++ .{"circuit_core"}));

    addRegistryFixtures(&context);
    for (suite_specs) |spec| context.addTestRoot(spec.name, context.create(spec));
    for (compile_fail_specs) |spec| addCompileFailCase(&context, spec);
    addAssertCases(&context);
    addCodegenProbe(&context);
    addRegistryPickup(&context);
    context.steps.tests.dependOn(&b.addCheckFile(kernels.ptx, .{ .expected_matches = &.{
        b.fmt(".target {s}", .{cuda_arch}),
        ".entry sample_exponential(",
        "div.rn.f64",
    } }).step);

    const bench = addBench(&context, cases, case);
    b.step("bench", "Run every known case and name its weakest region; -Dcase=<name> runs one").dependOn(&bench.step);
    b.getInstallStep().dependOn(context.steps.check);
}

// ---- private ----

/// The name a module is imported under: `probe_on` and `probe_off` are both
/// `probe` to their importer.
fn importName(name: []const u8) []const u8 {
    if (std.mem.eql(u8, name, "probe_on")) return "probe";
    if (std.mem.eql(u8, name, "probe_off")) return "probe";
    return name;
}

/// Compiles `src/kernel/root.zig` for both GPU targets, without a card: PTX
/// for `cuda_arch` and an HSACO for `hip_arch`. SASS is never built, so the
/// result does not depend on whether `ptxas` is on PATH.
fn addKernelImages(context: *Context, cuda_arch: []const u8, hip_arch: []const u8) KernelImages {
    const b = context.b;
    const dependency = b.dependency("gompute", .{ .target = context.target, .optimize = context.optimize });
    const kernels = gompute_build.addKernels(b, dependency, .{
        .root_source_file = b.path("src/kernel/root.zig"),
        .target = context.target,
        .optimize = context.optimize,
        .imports = &deviceImports,
        .imports_ctx = dependency,
        .cuda = .{ .gpu = .{ .name = cuda_arch }, .sass = false },
        .hip = .{ .gpu = .{ .name = hip_arch } },
    });
    const ptx = kernels.kernels.import_table.get("cuda_blob_0") orelse @panic("gompute emitted no CUDA image");
    return .{ .gompute = kernels.gompute, .ptx = ptx.root_source_file.? };
}

/// The imports of the kernel root in a GPU compilation: `core` and `exec`
/// built for that target, with `exec` wired to Gompute's device module.
fn deviceImports(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    dependency_pointer: ?*anyopaque,
) []const Module.Import {
    const dependency: *std.Build.Dependency = @ptrCast(@alignCast(dependency_pointer.?));
    const core = b.createModule(.{ .root_source_file = b.path("src/core/root.zig"), .target = target, .optimize = optimize });
    const exec = b.createModule(.{ .root_source_file = b.path("src/exec/root.zig"), .target = target, .optimize = optimize });
    exec.addImport("core", core);
    exec.addImport("gompute", dependency.module("gompute_device"));
    return b.allocator.dupe(Module.Import, &.{
        .{ .name = "core", .module = core },
        .{ .name = "exec", .module = exec },
    }) catch @panic("OOM");
}

fn probeOptions(b: *std.Build, enabled: bool) *Module {
    const options = b.addOptions();
    options.addOption(bool, "enabled", enabled);
    return options.createModule();
}

/// The probe module with the ledger compiled in (`probe_on`) and compiled
/// out (`probe_off`), whatever `-Dprobe` says, so both are tested on every run.
fn addProbeVariants(context: *Context) void {
    for ([_]bool{ true, false }) |enabled| {
        const variant = context.b.createModule(.{
            .root_source_file = context.b.path("src/probe/root.zig"),
            .target = context.target,
            .optimize = context.optimize,
        });
        variant.addImport("core", context.module("core", "probe"));
        variant.addImport("probe_options", probeOptions(context.b, enabled));
        context.put(if (enabled) "probe_on" else "probe_off", variant);
    }
}

/// Generates the registry of `directory` and registers it under `name`.
/// Every file in the directory may import the modules named in `file_imports`.
fn addRegistry(
    context: *Context,
    name: []const u8,
    directory: []const u8,
    contract: []const u8,
    linked: ?[]const u8,
    file_imports: []const []const u8,
) *Module {
    var imports: std.ArrayList(Module.Import) = .empty;
    for (file_imports) |import| imports.append(context.b.allocator, .{
        .name = import,
        .module = context.module(import, name),
    }) catch @panic("OOM");
    const made = registry.add(context.b, .{
        .name = name,
        .directory = directory,
        .registry = context.module("registry", name),
        .contract = contract,
        .linked = if (linked) |l| .{ .name = l, .module = context.module(l, name) } else null,
        .imports = imports.items,
        .target = context.target,
        .optimize = context.optimize,
    });
    context.put(name, made);
    return made;
}

/// The registries over `tests/registry/`: one that conforms, and three that
/// must each fail with a message naming the file at fault.
fn addRegistryFixtures(context: *Context) void {
    const imports = &globbed_imports;
    _ = addRegistry(context, "fixture_techniques", "tests/registry/techniques", "technique", null, imports);
    _ = addRegistry(context, "fixture_analyses", "tests/registry/analyses", "analysis", "fixture_techniques", imports);
    _ = addRegistry(context, "fixture_technique_missing", "tests/registry/technique_missing", "technique", null, imports);
    _ = addRegistry(context, "fixture_analysis_wrong", "tests/registry/analysis_wrong", "analysis", "fixture_techniques", imports);
    _ = addRegistry(context, "fixture_analysis_unlinked", "tests/registry/analysis_unlinked", "analysis", "fixture_techniques", imports);
}

/// Compiles `spec.path` and passes only when it fails with `spec.message`.
fn addCompileFailCase(context: *Context, spec: FailSpec) void {
    const b = context.b;
    const root = b.createModule(.{ .root_source_file = b.path(spec.path), .target = context.target, .optimize = context.optimize });
    for (spec.imports) |name| root.addImport(failImportName(name), context.module(name, spec.name));
    const object = b.addObject(.{ .name = spec.name, .root_module = root });
    object.expect_errors = .{ .contains = spec.message };
    context.steps.tests.dependOn(&object.step);
}

/// A failing registry fixture is imported as `registry_under_test`.
fn failImportName(name: []const u8) []const u8 {
    if (std.mem.startsWith(u8, name, "fixture_")) return "registry_under_test";
    return importName(name);
}

/// Runs `tests/asserts.zig` once per case and passes only when each run
/// aborts on an assertion, and the control run exits cleanly. Built in Debug
/// whatever `-Doptimize` says, because the assertions are the subject.
fn addAssertCases(context: *Context) void {
    const b = context.b;
    const core = b.createModule(.{ .root_source_file = b.path("src/core/root.zig"), .target = context.target, .optimize = .debug });
    const root = b.createModule(.{ .root_source_file = b.path("tests/asserts.zig"), .target = context.target, .optimize = .debug });
    root.addImport("core", core);
    const exe = b.addExecutable(.{ .name = "asserts", .root_module = root });
    for (assert_cases) |case| {
        const run = b.addRunArtifact(exe);
        run.addArg(case);
        run.addCheck(.{ .expect_stderr_match = "reached unreachable code" });
        run.addCheck(.{ .expect_term = .{ .signal = .ABRT } });
        context.steps.tests.dependOn(&run.step);
    }
    const control = b.addRunArtifact(exe);
    control.addArg("none");
    control.expectExitCode(0);
    context.steps.tests.dependOn(&control.step);
}

/// Emits the assembly of `tests/codegen.zig` for a fixed target and mode, so
/// the verdict does not depend on `-Doptimize` or the host, and fails the
/// test step when any pair leaves residue.
fn addCodegenProbe(context: *Context) void {
    const b = context.b;
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .x86_64,
        .os_tag = .linux,
        .cpu_model = .{ .explicit = &std.Target.x86.cpu.x86_64_v3 },
    });
    const core = b.createModule(.{ .root_source_file = b.path("src/core/root.zig"), .target = target, .optimize = .fast });
    const probe = b.createModule(.{ .root_source_file = b.path("src/probe/root.zig"), .target = target, .optimize = .fast });
    probe.addImport("core", core);
    probe.addImport("probe_options", probeOptions(b, false));
    const root = b.createModule(.{ .root_source_file = b.path("tests/codegen.zig"), .target = target, .optimize = .fast });
    root.addImport("core", core);
    root.addImport("probe", probe);
    const object = b.addObject(.{ .name = "codegen-probe", .root_module = root });

    const residue = b.addSystemCommand(&.{"python3"});
    residue.addFileArg(b.path("tools/asm_probe.py"));
    residue.addFileArg(object.getEmittedAsm());
    residue.addArgs(&codegen_pairs);
    context.steps.tests.dependOn(&residue.step);
}

/// Proves that a new conforming file is picked up without touching the
/// build script: a nested build of a copy of `tests/registry/pickup/`, run
/// before and after a file is added, with the two name lists compared.
fn addRegistryPickup(context: *Context) void {
    const b = context.b;
    const pickup = b.addSystemCommand(&.{"python3"});
    pickup.addFileArg(b.path("tests/registry/pickup.py"));
    pickup.addArg(b.graph.zig_exe);
    pickup.addFileArg(b.path("build/registry.zig"));
    pickup.addDirectoryArg(b.path("tests/registry/pickup"));
    _ = pickup.addOutputDirectoryArg("pickup-work");
    for ([_][]const u8{ "build.zig", "build.zig.zon", "main.zig", "contract.zig", "found/ac.zig", "found/dc.zig" }) |file| {
        pickup.addFileInput(b.path(b.fmt("tests/registry/pickup/{s}", .{file})));
    }
    context.steps.tests.dependOn(&pickup.step);
}

/// The bench runner: `tools/bench.zig` over the generated `cases` registry.
fn addBench(context: *Context, cases: *Module, case: ?[]const u8) *std.Build.Step.Run {
    const b = context.b;
    const options = b.addOptions();
    options.addOption(?[]const u8, "case", case);
    const root = b.createModule(.{ .root_source_file = b.path("tools/bench.zig"), .target = context.target, .optimize = context.optimize });
    root.addImport("cases", cases);
    root.addImport("probe", context.module("probe", "bench"));
    root.addImport("bench_options", options.createModule());
    const exe = b.addExecutable(.{ .name = "circuit-core-bench", .root_module = root });
    b.installArtifact(exe);
    return b.addRunArtifact(exe);
}
