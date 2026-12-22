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
//! The graph is instantiated more than once, each instance every module of
//! the data file built for one optimize mode with the probe in or out: the
//! build's own (`-Doptimize`, `-Dprobe`); the same with the probe set the
//! other way, for the suites marked `probed`, so `zig build test` checks
//! both settings; and the bench's, always `ReleaseFast` with the probe in,
//! so `zig build bench` and `zig build calibrate` measure whatever the
//! other options say. The
//! codegen probe and the assertion cases take their imports from the graph
//! too, each built for its own fixed target or mode.
//!
//! The production models (`build/models.zig`) are generated once per
//! build. A development build compiles them once, ReleaseFast, into the
//! model library that every instance's `device` links; a release build
//! (`-Drelease`: ReleaseFast, models inline) compiles them inside each
//! artifact (`-Dmodel-link` forces either). Either way `device` imports
//! their names as `production` and the ABI as `vera_abi`, and the core
//! compiles nothing per model (docs/DECISIONS.md ML1).
//!
//! Contents:
//! - `pub fn build(b: *std.Build) void`: steps `install`, `test`, `test-slow`,
//!   `check`, `test-release`, `bench`, `calibrate`, `command`, `oracle`;
//!   options `-Dprobe`, `-Dcase`, `-Dmodels`, `-Drelease`, `-Dmodel-link`,
//!   `-Dcuda-arch`, `-Dhip-arch`, `-Dtest-filter`.

const std = @import("std");
const gompute_build = @import("gompute");
const registry = @import("build/registry.zig");
const production_models = @import("build/models.zig");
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
    /// Whether a suite also runs against the instance of the graph with
    /// the probe set the other way.
    probed: bool = false,
    /// Whether a suite runs under `test-slow` instead of `test`.
    slow: bool = false,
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
    calibrate: Spec,
    command: Spec,
    hotpath: Spec,
    codegen: Spec,
    asserts: Spec,
    model_link: Spec,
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
    .{ .name = "rt_residual", .verdict = "EQUIVALENT" },
    .{ .name = "rt_residual_w4", .verdict = "IDENTICAL" },
    .{ .name = "exponential_w4", .verdict = "IDENTICAL" },
    .{ .name = "sum3_w4", .verdict = "IDENTICAL" },
    .{ .name = "multiply_w4", .verdict = "IDENTICAL" },
    .{ .name = "dense_solve_w4", .verdict = "NEGATIVE" },
    .{ .name = "replay_solve_w4", .verdict = "NEGATIVE" },
};

const Steps = struct {
    check: *std.Build.Step,
    tests: *std.Build.Step,
    /// `-Dtest-filter`: a test runs only when its name contains one of these; none runs every test.
    filters: []const []const u8,

    /// Adds `root` as a test root: run by `test`, type-checked by `check`.
    fn addTestRoot(steps: Steps, b: *std.Build, name: []const u8, root: *Module) void {
        steps.tests.dependOn(&b.addRunArtifact(b.addTest(.{ .name = name, .root_module = root, .filters = steps.filters })).step);
        steps.check.dependOn(&b.addTest(.{ .name = name, .root_module = root }).step);
    }
};

const KernelImages = struct {
    dependency: *std.Build.Dependency,
    /// The generated module that holds the images, which every instance's `gompute` imports.
    artifacts: *Module,
    /// The PTX of `src/kernel/root.zig`.
    ptx: std.Build.LazyPath,
};

/// One instance of the graph: every module of `build/modules.zon`, built
/// for one target and optimize mode with one probe setting.
const Instance = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    /// Every module made so far, by name.
    modules: std.StringArrayHashMapUnmanaged(*Module) = .empty,

    fn put(instance: *Instance, name: []const u8, made: *Module) void {
        instance.modules.putNoClobber(instance.b.allocator, name, made) catch @panic("OOM");
    }

    /// The module an import names, and the name it is imported under.
    /// Panics when the module is not made yet: the importer is listed above it.
    fn resolve(instance: *Instance, import: []const u8, importer: []const u8) Module.Import {
        const split = std.mem.findScalar(u8, import, '=');
        const alias = if (split) |at| import[0..at] else import;
        const name = if (split) |at| import[at + 1 ..] else import;
        const made = instance.modules.get(name) orelse std.debug.panic(
            "'{s}' imports '{s}', which is not above it in build/modules.zon",
            .{ importer, name },
        );
        return .{ .name = alias, .module = made };
    }

    fn resolveAll(instance: *Instance, imports: []const []const u8, importer: []const u8) []const Module.Import {
        const resolved = instance.b.allocator.alloc(Module.Import, imports.len) catch @panic("OOM");
        for (resolved, imports) |*out, import| out.* = instance.resolve(import, importer);
        return resolved;
    }

    /// Creates the module rooted at `path` with `imports` resolved against the modules made so far.
    fn create(instance: *Instance, name: []const u8, path: []const u8, imports: []const []const u8, link_libc: bool) *Module {
        return instance.b.createModule(.{
            .root_source_file = instance.b.path(path),
            .target = instance.target,
            .optimize = instance.optimize,
            .link_libc = if (link_libc) true else null,
            .imports = instance.resolveAll(imports, name),
        });
    }
};

/// Declares every step and option of the build from `build/modules.zon`.
pub fn build(b: *std.Build) void {
    const probe_enabled = b.option(bool, "probe", "Record calls, items and nanoseconds per region (default: off)") orelse false;
    const case = b.option([]const u8, "case", "The one bench case `zig build bench` runs (default: all)");
    const cuda_arch = b.option([]const u8, "cuda-arch", "NVPTX CPU the kernel PTX targets (default: sm_75)") orelse "sm_75";
    const hip_arch = b.option([]const u8, "hip-arch", "AMDGCN CPU the kernel HSACO targets (default: gfx1100)") orelse "gfx1100";
    const models = b.option([]const u8, "models", "Production models: default, all, or a comma list (default: default)") orelse "default";
    // A release build is defined here and nowhere else: ReleaseFast, the
    // models compiled inline with the core (docs/DECISIONS.md ML1).
    const release = b.option(bool, "release", "A release build: ReleaseFast, production models inline (default: off)") orelse false;
    // Machines that share a cache but not a CPU need one VerA binary, or each recompiles every model.
    const shared_cache = b.option(bool, "shared-cache", "Build VerA for the baseline CPU, so machines of different CPUs share the models' cache (default: off)") orelse false;
    const compiler = if (shared_cache) b.resolveTargetQuery(.{ .cpu_model = .baseline }) else b.graph.host;
    const link = b.option(production_models.Link, "model-link", "Production models from the model library or inline (default: inline for -Drelease, library otherwise)") orelse
        if (release) production_models.Link.@"inline" else .library;
    const target = b.standardTargetOptions(.{});
    // With `-Drelease` the mode is not asked, so `-Doptimize` beside it is
    // refused as an unused option.
    const optimize: std.lang.Optimize = if (release) .fast else b.standardOptimizeOption(.{});
    const steps: Steps = .{
        .check = b.step("check", "Type-check every test root without emitting or running it"),
        .tests = b.step("test", "Run every unit test, suite, compile-fail case and codegen check"),
        .filters = b.option([]const []const u8, "test-filter", "Run only the tests whose names contain this text (repeatable; default: every test)") orelse &.{},
    };
    // The release tier's bitwise check compiles every production model a
    // second time, so it is a step of its own, never part of `test`.
    const test_release = b.step("test-release", "Compare each production model's library with a copy compiled at this mode (run with -Drelease)");

    const kernels = addKernelImages(b, target, optimize, cuda_arch, hip_arch);
    const production = production_models.add(b, target, compiler, models, link);
    var own = addInstance(b, kernels, production, target, optimize, probe_enabled);
    for (graph.modules) |spec| {
        if (spec.path != null and spec.tested) steps.addTestRoot(b, spec.name, own.modules.get(spec.name).?);
    }
    // The suites marked `probed` run with the probe set both ways in one
    // `zig build test` (request 17): the counts of real cases need it in,
    // the zero-cost check of the whole spine needs it out.
    var flipped = addInstance(b, kernels, production, target, optimize, !probe_enabled);
    const slow: Steps = .{
        .check = steps.check,
        .tests = b.step("test-slow", "Run the slow tier's suites: checks a Debug build takes seconds to run"),
        .filters = steps.filters,
    };
    for ([_]bool{ false, true }) |tier| for ([_]bool{ probe_enabled, !probe_enabled }) |probe_on| {
        const instance = if (probe_on == probe_enabled) &own else &flipped;
        const root = suiteRoot(b, instance, tier, probe_on, probe_enabled) orelse continue;
        (if (tier) slow else steps).addTestRoot(b, b.fmt("{s}_probe_{s}", .{ if (tier) "slow" else "suites", if (probe_on) "on" else "off" }), root);
    };
    for (graph.compile_fail) |spec| addCompileFailCase(&own, steps, spec);
    addModelLink(b, test_release, production, target, optimize);

    addAssertCases(b, steps, target);
    addCodegenProbe(b, steps, kernels);
    addRegistryPickup(b, steps);
    // Every entry the kernel root exports must be in the image, so an entry
    // that stops being exported fails the build (requests 12, 24 and 25;
    // the bitwise oracle of a card covers the same list, tests/gpu_oracle.zig).
    steps.tests.dependOn(&b.addCheckFile(kernels.ptx, .{ .expected_matches = &.{
        b.fmt(".target {s}", .{cuda_arch}),
        ".entry sample_exponential(",
        "div.rn.f64",
        ".entry gather(",
        ".entry reduce(",
        ".entry rt_linearize(",
        ".entry rt_residual(",
        ".entry lrs_linearize(",
        ".entry lrs_residual(",
        ".entry sql_linearize(",
        ".entry sql_residual(",
        ".entry cnl_linearize(",
        ".entry cnl_residual(",
        ".entry em1_linearize(",
        ".entry em1_residual(",
        ".entry cubic_linearize(",
        ".entry cubic_residual(",
        ".entry toggle_linearize(",
        ".entry toggle_residual(",
        ".entry nand_linearize(",
        ".entry nand_residual(",
        ".entry em1_limit(",
        ".entry em1_shift(",
        ".entry sql_limit(",
        ".entry sql_shift(",
        ".entry sum2(",
        ".entry sum3(",
        ".entry apply_matrix(",
        ".entry lu_factor(",
        ".entry lu_solve(",
        ".entry lu_replay(",
        ".entry lu_replay_solve(",
        ".entry newton_update(",
    } }).step);

    // The bench measures an instance of its own: `ReleaseFast` with the
    // probe in, whatever `-Doptimize` and `-Dprobe` say.
    var fast = addInstance(b, kernels, production, target, .fast, true);
    const options = b.addOptions();
    options.addOption(?[]const u8, "case", case);
    fast.put("bench_options", options.createModule());
    const bench = b.addExecutable(.{
        .name = "circuit-core-bench",
        .root_module = fast.create(graph.bench.name, graph.bench.path.?, graph.bench.imports, graph.bench.link_libc),
    });
    b.installArtifact(bench);
    const bench_run = b.addRunArtifact(bench);
    bench_run.addPassthruArgs();
    b.step("bench", "Run every known case and name its weakest region; -Dcase=<name> builds one, -- <case>... runs those").dependOn(&bench_run.step);

    // The bitwise oracle of a card as a program of its own, for a host with
    // a card and no compiler (docs/REQUESTS.md request 11).
    const oracle_spec = for (graph.suites) |spec| {
        if (std.mem.eql(u8, spec.name, "gpu_oracle")) break spec;
    } else @panic("build/modules.zon lists no gpu_oracle suite");
    const oracle = b.addTest(.{ .name = "gpu-oracle", .root_module = own.create(oracle_spec.name, oracle_spec.path.?, oracle_spec.imports, oracle_spec.link_libc) });
    b.step("oracle", "Build the bitwise oracle of a card (tests/gpu_oracle.zig) into zig-out/bin, to run where the card is").dependOn(&b.addInstallArtifact(oracle, .{}).step);

    // The calibration is built from the same instance: ReleaseFast, or it
    // would time its safety checks.
    const calibrate = b.addExecutable(.{
        .name = "circuit-core-calibrate",
        .root_module = fast.create(graph.calibrate.name, graph.calibrate.path.?, graph.calibrate.imports, graph.calibrate.link_libc),
    });
    b.installArtifact(calibrate);
    const calibrate_run = b.addRunArtifact(calibrate);
    calibrate_run.addPassthruArgs();
    const calibrate_step = b.step("calibrate", "Install the calibration, measure this host and its first CUDA card, write the machine file (-- out=<path> driver=<text> commit=<sha> oracle=passed size=quick)");
    calibrate_step.dependOn(&b.addInstallArtifact(calibrate, .{}).step);
    calibrate_step.dependOn(&calibrate_run.step);
    // The example front end, from the same instance: its calibration reads the ledger.
    const command = b.addExecutable(.{
        .name = "circuit-core",
        .root_module = fast.create(graph.command.name, graph.command.path.?, graph.command.imports, graph.command.link_libc),
    });
    b.installArtifact(command);
    b.step("command", "Build circuit-core into zig-out/bin: how long a circuit takes here, the calibration, a run").dependOn(&b.addInstallArtifact(command, .{}).step);
    addHotPathGate(b, &fast);
    b.getInstallStep().dependOn(steps.check);
}

// ---- private ----

/// The hot-path gate: the program of `tools/hotpath/`, built from the
/// bench's instance, judged by `gate.py` against the known fails. It counts
/// allocations, faults and bytes and reads the disassembly, never a clock,
/// so a loaded machine gives the same verdict.
fn addHotPathGate(b: *std.Build, fast: *Instance) void {
    const program = b.addExecutable(.{
        .name = "circuit-core-hotpath",
        .root_module = fast.create(graph.hotpath.name, graph.hotpath.path.?, graph.hotpath.imports, graph.hotpath.link_libc),
    });
    const gate = b.addSystemCommand(&.{ "python3", "-B" });
    gate.addFileArg(b.path("tools/hotpath/gate.py"));
    gate.addFileInput(b.path("tools/hotpath/loops.py"));
    gate.addArtifactArg(program);
    gate.addFileArg(b.path("tools/hotpath/known.txt"));
    gate.addPassthruArgs();
    // The verdict also rests on the host's vector width and on the list of branch `main`.
    gate.has_side_effects = true;
    b.step("hotpath", "Count each analysis's allocations, faults and bytes and its loops' width against tools/hotpath/known.txt (-- report prints every check)").dependOn(&gate.step);
}

/// Compiles `src/kernel/root.zig` for both GPU targets, without a card: PTX
/// for `cuda_arch` and an HSACO for `hip_arch`. SASS is never built, so the
/// result does not depend on whether `ptxas` is on PATH.
fn addKernelImages(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize, cuda_arch: []const u8, hip_arch: []const u8) KernelImages {
    const dependency = b.dependency("gompute", .{ .target = target, .optimize = optimize });
    const kernels = gompute_build.addKernels(b, dependency, .{
        .root_source_file = b.path("src/kernel/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &deviceImports,
        .imports_ctx = dependency,
        .cuda = .{ .gpu = .{ .name = cuda_arch }, .sass = false },
        .hip = .{ .gpu = .{ .name = hip_arch } },
    });
    const ptx = kernels.kernels.import_table.get("cuda_blob_0") orelse @panic("gompute emitted no CUDA image");
    return .{ .dependency = dependency, .artifacts = kernels.kernels, .ptx = ptx.root_source_file.? };
}

/// Makes every entry of `graph.modules` for `target` and `optimize`, with
/// `probe_options` set to `probe`, and returns them by name. Besides the
/// graph's entries it makes `gompute` (Gompute's host module over the
/// kernel images), `vera_abi` (the model library's ABI), `production` (the
/// chosen models' names, and inline the models; otherwise `device` links
/// the model library), `probe_options`, `probe_options_on` and
/// `probe_options_off`.
fn addInstance(
    b: *std.Build,
    kernels: KernelImages,
    production: production_models.Production,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    probe: bool,
) Instance {
    var instance: Instance = .{ .b = b, .target = target, .optimize = optimize };
    instance.put("gompute", hostGompute(b, kernels, target, optimize));
    const abi = abiModule(b, target, optimize);
    instance.put("vera_abi", abi);
    instance.put("production", production.module(target, optimize, abi));
    instance.put("probe_options", probeOptions(b, probe));
    instance.put("probe_options_on", probeOptions(b, true));
    instance.put("probe_options_off", probeOptions(b, false));
    for (graph.modules) |spec| addGraphEntry(&instance, spec);
    production.linkInto(instance.modules.get("device").?);
    return instance;
}

/// Gompute's host module for `target` and `optimize`, importing the kernel
/// images as Gompute's own `addKernels` wires it.
fn hostGompute(b: *std.Build, kernels: KernelImages, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize) *Module {
    const module = b.createModule(.{ .root_source_file = kernels.dependency.path("src/root.zig"), .target = target, .optimize = optimize });
    module.addImport("gompute_kernels", kernels.artifacts);
    return module;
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
    made.put(b.allocator, "vera_abi", abiModule(b, target, optimize)) catch @panic("OOM");
    made.put(b.allocator, "production", noProduction(b)) catch @panic("OOM");
    return closure(b, target, optimize, &made, sourceSpec("kernel").imports);
}

/// Resolves `imports` against the source modules of the graph for `target`
/// and `optimize`, creating each once (in `made`) with its own imports
/// first. Recursion ends because the graph is acyclic. What `made` already
/// holds (Gompute, the probe options) is taken as it is.
fn closure(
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
                .imports = closure(b, target, optimize, made, spec.imports),
            });
            made.put(b.allocator, name, module) catch @panic("OOM");
            break :create module;
        };
        out.* = .{ .name = if (split) |at| import[0..at] else import, .module = module };
    }
    return resolved;
}

/// The source module named `name` in the graph.
/// Panics when there is none: a closure cannot make a registry or a build option.
fn sourceSpec(name: []const u8) Spec {
    for (graph.modules) |spec| {
        if (spec.path != null and std.mem.eql(u8, spec.name, name)) return spec;
    }
    std.debug.panic("the kernel root reaches '{s}', which is no source module of build/modules.zon", .{name});
}

/// The `production` module of a compilation that runs no production model:
/// a GPU image and the codegen probe, whose devices are the hand-written ones.
fn noProduction(b: *std.Build) *Module {
    return b.createModule(.{ .root_source_file = b.addWriteFiles().add("production.zig", "//! No production models in this compilation.\n\npub const names = [_][:0]const u8{};\n\npub const Kernel = struct { name: [:0]const u8, model: [:0]const u8 };\npub const kernels = [_]Kernel{};\n") });
}

/// The ABI of the model library, `src/vera/abi.zig`, for one compilation.
fn abiModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize) *Module {
    return b.createModule(.{ .root_source_file = b.path("src/vera/abi.zig"), .target = target, .optimize = optimize });
}

/// One root of `tests/model_link.zig` per model of the default set the
/// build chose: the model's entries from the model library beside a second
/// copy of the same sources compiled at `optimize` in the test's own
/// compilation (prefix `inline_`), compared bit for bit
/// (docs/DECISIONS.md ML3).
fn addModelLink(b: *std.Build, step: *std.Build.Step, production: production_models.Production, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize) void {
    for (production.models, 0..) |model, index| {
        for (production_models.default_choice) |name| {
            if (std.mem.eql(u8, name, model.name)) break;
        } else continue;
        const abi = abiModule(b, target, optimize);
        const options = b.addOptions();
        options.addOption([]const u8, "model", model.name);
        const root = b.createModule(.{
            .root_source_file = b.path(graph.model_link.path.?),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "vera_abi", .module = abi },
                .{ .name = "model_link_options", .module = options.createModule() },
                .{ .name = "inline_copy", .module = production.copy(target, optimize, abi, index, "inline_") },
            },
        });
        root.linkLibrary(production.library);
        step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = b.fmt("{s}_{s}", .{ graph.model_link.name, model.name }), .root_module = root })).step);
    }
}

fn probeOptions(b: *std.Build, enabled: bool) *Module {
    const options = b.addOptions();
    options.addOption(bool, "enabled", enabled);
    return options.createModule();
}

/// Makes one entry of `graph.modules` in `instance`: a source module, or
/// the generated registry of a directory.
fn addGraphEntry(instance: *Instance, spec: Spec) void {
    if (spec.path) |path| {
        if (spec.glob != null) std.debug.panic("'{s}' sets both path and glob", .{spec.name});
        instance.put(spec.name, instance.create(spec.name, path, spec.imports, spec.link_libc));
        return;
    }
    const directory = spec.glob orelse std.debug.panic("'{s}' sets neither path nor glob", .{spec.name});
    instance.put(spec.name, registry.add(instance.b, .{
        .name = spec.name,
        .directory = directory,
        .registry = instance.resolve("registry", spec.name).module,
        .contract = spec.contract orelse std.debug.panic("'{s}' globs a directory but names no contract", .{spec.name}),
        .linked = if (spec.linked) |linked| .{ .name = linked, .module = instance.resolve(linked, spec.name).module } else null,
        .imports = instance.resolveAll(spec.imports, spec.name),
        .target = instance.target,
        .optimize = instance.optimize,
    }));
}

/// The root of the test binary that runs every suite of `graph.suites` of
/// one tier (`slow` or not) with the probe `probe_on`, against `instance`
/// (the graph built with that probe setting), or null when the tier has no
/// such suite: a suite that names its probe (`probe=probe_on`,
/// `probe=probe_off`) runs with that setting, any other with the build's own
/// (`own_probe`), and a `probed` suite with both. Zig collects tests from a
/// compilation's root module only, so the root is a generated file that
/// imports its suites by path beside a copy of `tests/`, and the suites
/// share one compilation of the core instead of one each. The probe-named
/// aliases (`probe_on`, `probe_off`, `assembly_on`) resolve to the
/// instance's own `probe` and `assembly`, which carry the same setting.
fn suiteRoot(b: *std.Build, instance: *Instance, slow: bool, probe_on: bool, own_probe: bool) ?*Module {
    const files = b.addWriteFiles();
    _ = files.addCopyDirectory(b.path("tests"), "", .{});
    var source: std.ArrayList(u8) = .empty;
    source.appendSlice(b.allocator, "//! Generated by build.zig: the suites that run with the probe ") catch @panic("OOM");
    source.appendSlice(b.allocator, if (probe_on) "in.\n\ncomptime {\n" else "out.\n\ncomptime {\n") catch @panic("OOM");
    var imports: std.StringArrayHashMapUnmanaged(*Module) = .empty;
    var link_libc = false;
    var count: u32 = 0;
    for (graph.suites) |spec| {
        if (spec.slow != slow) continue;
        const named = for (spec.imports) |import| {
            if (std.mem.eql(u8, import, "probe=probe_on")) break true;
            if (std.mem.eql(u8, import, "probe=probe_off")) break false;
        } else null;
        const runs = if (named) |setting| setting == probe_on else spec.probed or probe_on == own_probe;
        if (!runs) continue;
        count += 1;
        const path = spec.path.?;
        if (!std.mem.startsWith(u8, path, "tests/")) std.debug.panic("suite '{s}' is not under tests/", .{spec.name});
        source.print(b.allocator, "    _ = @import(\"{s}\");\n", .{path["tests/".len..]}) catch @panic("OOM");
        for (spec.imports) |import| {
            const split = std.mem.findScalar(u8, import, '=');
            const alias = if (split) |at| import[0..at] else import;
            const target_name = if (split) |at| import[at + 1 ..] else import;
            const name = if (std.mem.eql(u8, target_name, "probe_on") or std.mem.eql(u8, target_name, "probe_off"))
                "probe"
            else if (std.mem.eql(u8, target_name, "assembly_on")) "assembly" else target_name;
            const module = instance.resolve(name, spec.name).module;
            const entry = imports.getOrPut(b.allocator, alias) catch @panic("OOM");
            if (entry.found_existing and entry.value_ptr.* != module) std.debug.panic("suite '{s}' imports '{s}' as another module than an earlier suite does", .{ spec.name, alias });
            entry.value_ptr.* = module;
        }
        link_libc = link_libc or spec.link_libc;
    }
    if (count == 0) return null;
    source.appendSlice(b.allocator, "}\n") catch @panic("OOM");
    const root = b.createModule(.{
        .root_source_file = files.add(b.fmt("{s}_probe_{s}.zig", .{ if (slow) "slow" else "suites", if (probe_on) "on" else "off" }), source.items),
        .target = instance.target,
        .optimize = instance.optimize,
        .link_libc = if (link_libc) true else null,
    });
    for (imports.keys(), imports.values()) |alias, module| root.addImport(alias, module);
    return root;
}

/// Compiles `spec.path` and passes only when it fails with `spec.message`.
fn addCompileFailCase(instance: *Instance, steps: Steps, spec: FailSpec) void {
    const object = instance.b.addObject(.{
        .name = spec.name,
        .root_module = instance.create(spec.name, spec.path, spec.imports, false),
    });
    object.expect_errors = .{ .contains = spec.message };
    steps.tests.dependOn(&object.step);
}

/// Runs `tests/asserts.zig` once per case and passes only when each run
/// aborts on an assertion, and the control run exits cleanly. Built in Debug
/// whatever `-Doptimize` says, because the assertions are the subject; its
/// imports are the `asserts` entry of the graph.
fn addAssertCases(b: *std.Build, steps: Steps, target: std.Build.ResolvedTarget) void {
    var made: std.StringArrayHashMapUnmanaged(*Module) = .empty;
    const root = b.createModule(.{
        .root_source_file = b.path(graph.asserts.path.?),
        .target = target,
        .optimize = .debug,
        .imports = closure(b, target, .debug, &made, graph.asserts.imports),
    });
    const exe = b.addExecutable(.{ .name = "asserts", .root_module = root });
    for (assert_cases) |case| {
        const run = b.addRunArtifact(exe);
        run.addArg(case);
        run.addCheck(.{ .expect_stderr_match = "reached unreachable code" });
        run.addCheck(.{ .expect_term = .{ .signal = .ABRT } });
        steps.tests.dependOn(&run.step);
    }
    const control = b.addRunArtifact(exe);
    control.addArg("none");
    control.expectExitCode(0);
    steps.tests.dependOn(&control.step);
}

/// Emits the assembly of `tests/codegen.zig` for a fixed target and mode, so
/// the verdict does not depend on `-Doptimize` or the host, and fails the
/// test step when any pair leaves residue or moves off its pinned verdict.
/// Its imports are the `codegen` entry of the graph, each module built for
/// that target with the probe out, as the build builds it.
fn addCodegenProbe(b: *std.Build, steps: Steps, kernels: KernelImages) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .x86_64,
        .os_tag = .linux,
        .cpu_model = .{ .explicit = &std.Target.x86.cpu.x86_64_v3 },
    });
    var made: std.StringArrayHashMapUnmanaged(*Module) = .empty;
    made.put(b.allocator, "gompute", hostGompute(b, kernels, target, .fast)) catch @panic("OOM");
    made.put(b.allocator, "probe_options", probeOptions(b, false)) catch @panic("OOM");
    made.put(b.allocator, "vera_abi", abiModule(b, target, .fast)) catch @panic("OOM");
    made.put(b.allocator, "production", noProduction(b)) catch @panic("OOM");
    const root = b.createModule(.{
        .root_source_file = b.path(graph.codegen.path.?),
        .target = target,
        .optimize = .fast,
        .imports = closure(b, target, .fast, &made, graph.codegen.imports),
    });
    const object = b.addObject(.{ .name = "codegen-probe", .root_module = root });
    // Every wide body must hold packed 256-bit instructions: the lane family
    // is what vectorizes on Zig 0.17.1. The sample body's divide is the one
    // instruction only its wide instantiation can emit.
    steps.tests.dependOn(&b.addCheckFile(object.getEmittedAsm(), .{ .expected_matches = &.{"vdivpd\tymm"} }).step);

    const residue = b.addSystemCommand(&.{"python3"});
    residue.addFileArg(b.path("tools/asm_probe.py"));
    residue.addFileArg(object.getEmittedAsm());
    for (codegen_pairs) |pair| {
        residue.addArg(b.fmt("gen_{s}=hand_{s}", .{ pair.name, pair.name }));
        residue.addCheck(.{ .expect_stdout_match = b.fmt("{s: <12}gen_{s} vs hand_{s}", .{ pair.verdict, pair.name, pair.name }) });
    }
    steps.tests.dependOn(&residue.step);
}

/// Proves that a new conforming file is picked up without touching the
/// build script: a nested build of a copy of `tests/registry/pickup/`, run
/// before and after a file is added, with the two name lists compared.
fn addRegistryPickup(b: *std.Build, steps: Steps) void {
    const pickup = b.addSystemCommand(&.{"python3"});
    pickup.addFileArg(b.path("tests/registry/pickup.py"));
    pickup.addArg(b.graph.zig_exe);
    pickup.addFileArg(b.path("build/registry.zig"));
    pickup.addDirectoryArg(b.path("tests/registry/pickup"));
    _ = pickup.addOutputDirectoryArg("pickup-work");
    for ([_][]const u8{ "build.zig", "build.zig.zon", "main.zig", "contract.zig", "found/ac.zig", "found/dc.zig" }) |file| {
        pickup.addFileInput(b.path(b.fmt("tests/registry/pickup/{s}", .{file})));
    }
    steps.tests.dependOn(&pickup.step);
}
