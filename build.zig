//! The build of the circuit core: `build/modules.zon` (the module graph, the
//! suites and the compile-fail cases, as data) in; the modules, the GPU
//! kernel images, the globbed registries and every check of `zig build test`
//! out. The graph is the dependency rule of docs/ARCHITECTURE.md section 2:
//! an entry that imports one below it panics the build. Adding a module, a
//! suite or a compile-fail case is an entry in the data file, never an edit
//! here.
//! Cites: build brief 3 (toolchain items 4 and 6), 4.5 and 4.11; the `zig`
//! skill's zero-cost.md (the probe wiring) and code-style zig.md (the DAG).
//!
//! Contents:
//! - `pub fn build(b: *std.Build) void`: steps `install`, `test`, `check`, `bench`;
//!   options `-Dprobe`, `-Dcase`, `-Dcuda-arch`, `-Dhip-arch`.

const std = @import("std");
const gompute_build = @import("gompute");
const registry = @import("build/registry.zig");
/// The module graph, the suites and the compile-fail cases, as data.
const graph: Graph = @import("build/modules.zon");

const Module = std.Build.Module;

/// One entry of the graph: a source module or suite (`path`), or a globbed
/// registry (`glob` and `contract`).
const Spec = struct {
    name: []const u8,
    /// Root file of a source module or suite.
    path: ?[]const u8 = null,
    /// Directory of a globbed registry.
    glob: ?[]const u8 = null,
    /// Namespace of `src/registry/` that checks the globbed files.
    contract: ?[]const u8 = null,
    /// The registry whose tags the contract resolves enum literals against.
    linked: ?[]const u8 = null,
    /// Module names, or `alias=module`.
    imports: []const []const u8 = &.{},
    link_libc: bool = false,
    /// Whether a source module is a test root of its own.
    tested: bool = true,
};

/// A file that must fail to compile with an error line ending in `message`.
const FailSpec = struct {
    name: []const u8,
    path: []const u8,
    imports: []const []const u8 = &.{},
    message: []const u8,
};

const Graph = struct {
    modules: []const Spec,
    bench: Spec,
    suites: []const Spec,
    compile_fail: []const FailSpec,
};

/// The cases of `tests/asserts.zig`: each must abort on an assertion.
const assert_cases = [_][]const u8{ "handle_none_index", "handle_from_sentinel", "table_over_capacity" };

/// One pair `tools/asm_probe.py` compares in `tests/codegen.zig`, and the
/// verdict it must print. The verdict is pinned because the script calls a
/// pair NEGATIVE when the abstraction's side has more instructions but some
/// packed ones, which a real residue can have.
const CodegenPair = struct { name: []const u8, verdict: []const u8 };

const codegen_pairs = [_]CodegenPair{
    .{ .name = "handle_index", .verdict = "IDENTICAL" },
    .{ .name = "lanes_select", .verdict = "FOLDED" },
    .{ .name = "lane_index", .verdict = "IDENTICAL" },
    .{ .name = "probe_off", .verdict = "FOLDED" },
};

const Steps = struct { check: *std.Build.Step, tests: *std.Build.Step };

const KernelImages = struct {
    dependency: *std.Build.Dependency,
    /// The `gompute` instance wired to this build's kernel images.
    gompute: *Module,
    /// The generated module that holds the images.
    artifacts: *Module,
    /// The PTX of `src/kernel/root.zig`.
    ptx: std.Build.LazyPath,
};

const Context = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    steps: Steps,
    /// Every module made so far, by name.
    modules: std.StringArrayHashMapUnmanaged(*Module) = .empty,

    fn put(context: *Context, name: []const u8, made: *Module) void {
        context.modules.putNoClobber(context.b.allocator, name, made) catch @panic("OOM");
    }

    /// The module an import names, and the name it is imported under.
    /// Panics when the module is not made yet: the importer is listed above it.
    fn resolve(context: *Context, import: []const u8, importer: []const u8) Module.Import {
        const split = std.mem.findScalar(u8, import, '=');
        const alias = if (split) |at| import[0..at] else import;
        const name = if (split) |at| import[at + 1 ..] else import;
        const made = context.modules.get(name) orelse std.debug.panic(
            "'{s}' imports '{s}', which is not above it in build/modules.zon",
            .{ importer, name },
        );
        return .{ .name = alias, .module = made };
    }

    fn resolveAll(context: *Context, imports: []const []const u8, importer: []const u8) []const Module.Import {
        const resolved = context.b.allocator.alloc(Module.Import, imports.len) catch @panic("OOM");
        for (resolved, imports) |*out, import| out.* = context.resolve(import, importer);
        return resolved;
    }

    /// Creates the module rooted at `path` with `imports` resolved against the modules made so far.
    fn create(context: *Context, name: []const u8, path: []const u8, imports: []const []const u8, link_libc: bool) *Module {
        return context.b.createModule(.{
            .root_source_file = context.b.path(path),
            .target = context.target,
            .optimize = context.optimize,
            .link_libc = if (link_libc) true else null,
            .imports = context.resolveAll(imports, name),
        });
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
    context.put("probe_options_on", probeOptions(b, true));
    context.put("probe_options_off", probeOptions(b, false));
    for (graph.modules) |spec| addGraphEntry(&context, spec);
    for (graph.suites) |spec| {
        context.addTestRoot(spec.name, context.create(spec.name, spec.path.?, spec.imports, spec.link_libc));
    }
    for (graph.compile_fail) |spec| addCompileFailCase(&context, spec);

    addAssertCases(&context);
    addCodegenProbe(&context, kernels);
    addRegistryPickup(&context);
    // Every entry the slice's operating point launches must be in the image,
    // so an entry that stops being exported fails the build (request 12).
    context.steps.tests.dependOn(&b.addCheckFile(kernels.ptx, .{ .expected_matches = &.{
        b.fmt(".target {s}", .{cuda_arch}),
        ".entry sample_exponential(",
        "div.rn.f64",
        ".entry gather(",
        ".entry reduce(",
        ".entry rt_linearize(",
        ".entry lrs_linearize(",
        ".entry sql_linearize(",
        ".entry cnl_linearize(",
        ".entry em1_linearize(",
        ".entry em1_limit(",
        ".entry em1_shift(",
        ".entry sum2(",
        ".entry sum3(",
        ".entry apply_matrix(",
        ".entry lu_factor(",
        ".entry lu_solve(",
        ".entry newton_update(",
    } }).step);

    const bench = addBench(&context, case);
    b.step("bench", "Run every known case and name its weakest region; -Dcase=<name> runs one").dependOn(&bench.step);
    b.getInstallStep().dependOn(context.steps.check);
}

// ---- private ----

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
    return .{ .dependency = dependency, .gompute = kernels.gompute, .artifacts = kernels.kernels, .ptx = ptx.root_source_file.? };
}

/// The imports of the kernel root in a GPU compilation: what the `kernel`
/// entry of the graph imports, and what those import in turn, each built for
/// that GPU target, with `gompute` resolved to Gompute's device module. A
/// module the kernel root reaches must therefore compile for a GPU.
fn deviceImports(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    dependency_pointer: ?*anyopaque,
) []const Module.Import {
    const dependency: *std.Build.Dependency = @ptrCast(@alignCast(dependency_pointer.?));
    var made: std.StringArrayHashMapUnmanaged(*Module) = .empty;
    made.put(b.allocator, "gompute", dependency.module("gompute_device")) catch @panic("OOM");
    return deviceClosure(b, target, optimize, &made, sourceSpec("kernel").imports);
}

/// Resolves `imports` for a GPU target, creating each source module once and
/// its own imports first. Recursion ends because the graph is acyclic.
fn deviceClosure(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    made: *std.StringArrayHashMapUnmanaged(*Module),
    imports: []const []const u8,
) []const Module.Import {
    const resolved = b.allocator.alloc(Module.Import, imports.len) catch @panic("OOM");
    for (resolved, imports) |*out, import| {
        const split = std.mem.findScalar(u8, import, '=');
        const name = if (split) |at| import[at + 1 ..] else import;
        const module = made.get(name) orelse create: {
            const spec = sourceSpec(name);
            const module = b.createModule(.{
                .root_source_file = b.path(spec.path.?),
                .target = target,
                .optimize = optimize,
                .imports = deviceClosure(b, target, optimize, made, spec.imports),
            });
            made.put(b.allocator, name, module) catch @panic("OOM");
            break :create module;
        };
        out.* = .{ .name = if (split) |at| import[0..at] else import, .module = module };
    }
    return resolved;
}

/// The source module named `name` in the graph.
/// Panics when there is none: a GPU compilation cannot import a registry or a build option.
fn sourceSpec(name: []const u8) Spec {
    for (graph.modules) |spec| {
        if (spec.path != null and std.mem.eql(u8, spec.name, name)) return spec;
    }
    std.debug.panic("the kernel root reaches '{s}', which is no source module of build/modules.zon", .{name});
}

fn probeOptions(b: *std.Build, enabled: bool) *Module {
    const options = b.addOptions();
    options.addOption(bool, "enabled", enabled);
    return options.createModule();
}

/// Makes one entry of `graph.modules`: a source module, which is also a test
/// root unless it says otherwise, or the generated registry of a directory.
fn addGraphEntry(context: *Context, spec: Spec) void {
    if (spec.path) |path| {
        if (spec.glob != null) std.debug.panic("'{s}' sets both path and glob", .{spec.name});
        const made = context.create(spec.name, path, spec.imports, spec.link_libc);
        context.put(spec.name, made);
        if (spec.tested) context.addTestRoot(spec.name, made);
        return;
    }
    const directory = spec.glob orelse std.debug.panic("'{s}' sets neither path nor glob", .{spec.name});
    context.put(spec.name, registry.add(context.b, .{
        .name = spec.name,
        .directory = directory,
        .registry = context.resolve("registry", spec.name).module,
        .contract = spec.contract orelse std.debug.panic("'{s}' globs a directory but names no contract", .{spec.name}),
        .linked = if (spec.linked) |linked| .{ .name = linked, .module = context.resolve(linked, spec.name).module } else null,
        .imports = context.resolveAll(spec.imports, spec.name),
        .target = context.target,
        .optimize = context.optimize,
    }));
}

/// Compiles `spec.path` and passes only when it fails with `spec.message`.
fn addCompileFailCase(context: *Context, spec: FailSpec) void {
    const object = context.b.addObject(.{
        .name = spec.name,
        .root_module = context.create(spec.name, spec.path, spec.imports, false),
    });
    object.expect_errors = .{ .contains = spec.message };
    context.steps.tests.dependOn(&object.step);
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
/// test step when any pair leaves residue or moves off its pinned verdict.
fn addCodegenProbe(context: *Context, kernels: KernelImages) void {
    const b = context.b;
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .x86_64,
        .os_tag = .linux,
        .cpu_model = .{ .explicit = &std.Target.x86.cpu.x86_64_v3 },
    });
    const sources = [_]struct { name: []const u8, path: std.Build.LazyPath, imports: []const []const u8 }{
        .{ .name = "core", .path = b.path("src/core/root.zig"), .imports = &.{} },
        .{ .name = "probe", .path = b.path("src/probe/root.zig"), .imports = &.{ "core", "probe_options" } },
        .{ .name = "gompute", .path = kernels.dependency.path("src/root.zig"), .imports = &.{"gompute_kernels"} },
        .{ .name = "exec", .path = b.path("src/exec/root.zig"), .imports = &.{ "core", "gompute" } },
        .{ .name = "kernel", .path = b.path("src/kernel/root.zig"), .imports = &.{ "core", "exec" } },
        .{ .name = "root", .path = b.path("tests/codegen.zig"), .imports = &.{ "core", "probe", "exec", "kernel" } },
    };
    var made: std.StringArrayHashMapUnmanaged(*Module) = .empty;
    made.put(b.allocator, "probe_options", probeOptions(b, false)) catch @panic("OOM");
    made.put(b.allocator, "gompute_kernels", kernels.artifacts) catch @panic("OOM");
    for (sources) |source| {
        const module = b.createModule(.{ .root_source_file = source.path, .target = target, .optimize = .fast });
        for (source.imports) |import| module.addImport(import, made.get(import).?);
        made.put(b.allocator, source.name, module) catch @panic("OOM");
    }
    const object = b.addObject(.{ .name = "codegen-probe", .root_module = made.get("root").? });
    // The width-4 instantiation of the sample body must divide with a packed
    // 256-bit instruction: the lane family is what vectorizes on Zig 0.17.1.
    context.steps.tests.dependOn(&b.addCheckFile(object.getEmittedAsm(), .{ .expected_matches = &.{"vdivpd\tymm"} }).step);

    const residue = b.addSystemCommand(&.{"python3"});
    residue.addFileArg(b.path("tools/asm_probe.py"));
    residue.addFileArg(object.getEmittedAsm());
    for (codegen_pairs) |pair| {
        residue.addArg(b.fmt("gen_{s}=hand_{s}", .{ pair.name, pair.name }));
        residue.addCheck(.{ .expect_stdout_match = b.fmt("{s: <12}gen_{s} vs hand_{s}", .{ pair.verdict, pair.name, pair.name }) });
    }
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

/// The bench runner: the `bench` entry of the graph, with `-Dcase` as `bench_options`.
fn addBench(context: *Context, case: ?[]const u8) *std.Build.Step.Run {
    const b = context.b;
    const options = b.addOptions();
    options.addOption(?[]const u8, "case", case);
    context.put("bench_options", options.createModule());
    const spec = graph.bench;
    const exe = b.addExecutable(.{
        .name = "circuit-core-bench",
        .root_module = context.create(spec.name, spec.path.?, spec.imports, spec.link_libc),
    });
    b.installArtifact(exe);
    return b.addRunArtifact(exe);
}
