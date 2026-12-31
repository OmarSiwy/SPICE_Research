//! The build of the circuit core: the graph, the suites and the checks of
//! `build/modules.zon` in, steps out. AGENTS.md says which to use when.
//! Every step links one model library, which only a change of a model, of
//! VerA or of the target makes again (`build/models.zig`), and nothing but
//! `programs` and the steps that run one optimizes the core.
//!
//! Contents:
//! - `pub fn build(b: *std.Build) void`: `check`, `test`, `test-<root>`, `programs`, `bench`, `calibrate`, `hotpath`, and a step for each program of research/.

const std = @import("std");
const gompute_build = @import("gompute");
const registry = @import("build/registry.zig");
const production_models = @import("build/models.zig");
const graph: Graph = @import("build/modules.zon");

const Module = std.Build.Module;
const Target = std.Build.ResolvedTarget;
const Modules = std.StringArrayHashMapUnmanaged(*Module);

/// A module rooted at `path`, or the generated registry of the files in
/// `glob`, which the namespace `contract` of `src/analysis/registry/` checks and
/// whose enum literals name files of the registry `linked`.
const Spec = struct {
    name: []const u8,
    path: ?[]const u8 = null,
    glob: ?[]const u8 = null,
    contract: []const u8 = "",
    linked: ?[]const u8 = null,
    imports: []const []const u8 = &.{},
    link_libc: bool = false,
    tested: bool = true,
};
const Driver = struct { name: []const u8, path: []const u8 };
const Suite = struct { path: []const u8, probe: enum { own, in, out, both } = .own };
/// A file that must fail to compile with an error line ending in `message`.
const Failure = struct { name: []const u8, path: []const u8, under_test: ?[]const u8 = null, message: []const u8 };
const Graph = struct {
    modules: []const Spec,
    programs: []const []const u8,
    drivers: []const Driver,
    bare: Driver,
    suites: []const Suite,
    assert_cases: []const []const u8,
    codegen_pairs: []const []const u8,
    ptx: []const []const u8,
    compile_fail: []const Failure,
};

/// What every instance of the graph has in common.
const Shared = struct {
    b: *std.Build,
    gompute: *std.Build.Dependency,
    /// The modules that hold the GPU images of `src/device/kernel/root.zig`.
    kernels: *Module,
    models: production_models.Production,

    /// Every module of the graph for one target, mode and probe setting.
    fn instance(shared: Shared, target: Target, optimize: std.lang.Optimize, probe: bool) Modules {
        const b = shared.b;
        var made = shared.outside(target, optimize, probe, shared.models.names);
        for (graph.modules) |spec| {
            const imports = resolve(b, &made, spec.imports, null, target, optimize);
            const module = if (spec.path) |path|
                b.createModule(.{ .root_source_file = b.path(path), .target = target, .optimize = optimize, .imports = imports, .link_libc = if (spec.link_libc) true else null })
            else
                registry.add(b, .{
                    .name = spec.name,
                    .directory = spec.glob.?,
                    .registry = made.get("registry").?,
                    .contract = spec.contract,
                    .linked = if (spec.linked) |linked| .{ .name = linked, .module = made.get(linked).? } else null,
                    .imports = imports,
                    .target = target,
                    .optimize = optimize,
                });
            made.putNoClobber(b.graph.arena, spec.name, module) catch @panic("OOM");
        }
        made.get("device").?.linkLibrary(shared.models.library);
        return made;
    }

    /// The modules the graph imports and does not list.
    fn outside(shared: Shared, target: Target, optimize: std.lang.Optimize, probe: bool, names: std.Build.LazyPath) Modules {
        const b = shared.b;
        const options = b.addOptions();
        options.addOption(bool, "enabled", probe);
        const host = b.createModule(.{ .root_source_file = shared.gompute.path("src/root.zig"), .target = target, .optimize = optimize });
        host.addImport("gompute_kernels", shared.kernels);
        var made: Modules = .empty;
        made.put(b.graph.arena, "gompute", host) catch @panic("OOM");
        made.put(b.graph.arena, "probe_options", options.createModule()) catch @panic("OOM");
        made.put(b.graph.arena, "vera_abi", b.createModule(.{ .root_source_file = b.path("src/device/vera/abi.zig"), .target = target, .optimize = optimize })) catch @panic("OOM");
        made.put(b.graph.arena, "production", b.createModule(.{ .root_source_file = names })) catch @panic("OOM");
        return made;
    }
};

/// What a transistor's image is made of.
const ImageContext = struct { gompute: *std.Build.Dependency, image: *const @FieldType(@FieldType(production_models.Image, "made"), "vera") };

/// Declares every step from `build/modules.zon`.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const probe = b.option(bool, "probe", "Record calls, items and nanoseconds per region") orelse false;
    const chosen = b.option([]const u8, "models", "Production models: default, all, or a comma list") orelse "default";
    const place = b.option([]const u8, "core-models", "A folder of models as LLVM IR text (docs/MODEL_COMPILER.md) in place of the one build.zig.zon names; `vera` for VerA's models") orelse b.dependency("core_models", .{}).builder.root.toString(b.allocator) catch @panic("OOM");
    const core_models: ?[]const u8 = if (std.mem.eql(u8, place, "vera")) null else place;
    // Then a test that skips fails.
    const every_model = std.mem.eql(u8, chosen, "all");
    const filters = b.option([]const []const u8, "test-filter", "Run only the tests whose names contain this text (repeatable); compiles nothing again") orelse &.{};
    const cuda_arch = b.option([]const u8, "cuda-arch", "NVPTX processor of the kernels (default: sm_75)") orelse "sm_75";
    const hip_arch = b.option([]const u8, "hip-arch", "AMDGCN processor of the kernels (default: gfx1100)") orelse "gfx1100";
    const check = b.step("check", "Type-check everything, optimizing and running nothing (the default)");
    const tests = b.step("test", "Run every test and check; -Dtest-filter=<text> runs the matching tests alone");
    b.default_step = check;

    const gompute = b.dependency("gompute", .{ .target = target, .optimize = optimize });
    const models = production_models.add(b, target, chosen, core_models);
    // An image a root: an edit of the core compiles no transistor again.
    const roots = b.graph.arena.alloc(gompute_build.KernelRoot, models.images.len) catch @panic("OOM");
    // Gompute has a card's images all or none: with one missing among the texts for AMD's no such card is taken.
    var amd = true;
    for (roots, models.images) |*root, *image| switch (image.made) {
        .vera => |*made| {
            const context = b.graph.arena.create(ImageContext) catch @panic("OOM");
            context.* = .{ .gompute = gompute, .image = made };
            root.* = .{ .name = image.name, .root = made.root, .imports = &imageImports, .imports_ctx = context };
        },
        // Its place in the list alone: what stands there is put in below.
        .text => |made| {
            amd = amd and made.amdgcn != null;
            root.* = .{ .name = image.name, .root = made.names };
        },
    };
    if (!amd) std.log.info("the folder of -Dcore-models has not every image for an AMD card, so this build takes none", .{});
    const kernels = gompute_build.addKernels(b, gompute, .{
        .kernel_roots = roots,
        .root_source_file = b.path("src/analysis/window/card/kernels.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &deviceImports,
        .imports_ctx = gompute,
        .cuda = .{ .gpu = .{ .name = cuda_arch }, .sass = false },
        .hip = .{ .enabled = amd, .gpu = .{ .name = hip_arch } },
    }).kernels;
    for (models.images, 1..) |image, blob| switch (image.made) {
        .vera => {},
        .text => |made| {
            const names_of = b.createModule(.{ .root_source_file = made.names });
            kernels.addAnonymousImport(b.fmt("cuda_blob_{d}", .{blob}), .{ .root_source_file = production_models.ptxOf(b, made.nvptx, cuda_arch) });
            kernels.addImport(b.fmt("cuda_names_{d}", .{blob}), names_of);
            if (!amd) continue;
            kernels.addAnonymousImport(b.fmt("hip_blob_{d}", .{blob}), .{ .root_source_file = production_models.hsacoOf(b, made.amdgcn.?, hip_arch) });
            kernels.addImport(b.fmt("hip_names_{d}", .{blob}), names_of);
        },
    };
    const shared: Shared = .{ .b = b, .gompute = gompute, .kernels = kernels, .models = models };

    const own = shared.instance(target, optimize, probe);
    const flipped = shared.instance(target, optimize, !probe);
    for (graph.modules) |spec| {
        if (spec.path != null and spec.tested) addTests(b, check, tests, filters, every_model, spec.name, own.get(spec.name).?, 1);
    }
    for ([_]bool{ false, true }) |in| {
        const name = if (in) "suites_probed" else "suites";
        addTests(b, check, tests, filters, every_model, name, suites(b, if (in == probe) &own else &flipped, in, probe), 16);
    }

    for (graph.drivers) |driver| {
        const root = consumer(b, &own, b.path(driver.path), target, optimize);
        check.dependOn(&b.addExecutable(.{ .name = driver.name, .root_module = root }).step);
        const program = b.addInstallArtifact(b.addExecutable(.{ .name = driver.name, .root_module = root }), .{});
        b.step(driver.name, b.fmt("Install {s}", .{driver.path})).dependOn(&program.step);
    }

    // The command line of a build whose models have no kernel: only there is the table of kernels empty. Its one model stops a run, which none of the others does.
    var bare = shared;
    bare.models = production_models.add(b, target, "stops", null);
    const plain = bare.instance(target, optimize, probe);
    addTests(b, check, tests, filters, false, graph.bare.name, consumer(b, &plain, b.path(graph.bare.path), target, optimize), 1);
    for ([_][]const u8{ "circuit_core", "spice" }) |name| {
        check.dependOn(&b.addExecutable(.{ .name = b.fmt("{s}-no-kernels", .{name}), .root_module = consumer(b, &plain, b.path(b.fmt("tools/{s}.zig", .{name})), target, optimize) }).step);
    }

    const fast = shared.instance(target, .fast, true);
    const compiled = b.addExecutable(.{ .name = "circuit-core", .root_module = consumer(b, &fast, b.path("tools/programs.zig"), target, .fast) });
    // A release has no assertions: what a user types is held against them by this one (`research/frontend/senseless.py`).
    const safe = shared.instance(target, .safe, probe);
    b.step("safe", "Install circuit-spice with its safety on into bin").dependOn(&b.addInstallArtifact(b.addExecutable(.{ .name = "circuit-spice", .root_module = consumer(b, &safe, b.path("tools/spice.zig"), target, .safe) }), .{}).step);
    const names = b.addWriteFiles();
    const programs = b.step("programs", "Install the command line, the bench, the calibration and the hot-path program, ReleaseFast, into zig-out/bin");
    var program: std.StringHashMapUnmanaged(std.Build.LazyPath) = .empty;
    for (graph.programs) |name| {
        program.put(b.graph.arena, name, names.addCopyFile(compiled.getEmittedBin(), name)) catch @panic("OOM");
        programs.dependOn(&b.addInstallBinFile(program.get(name).?, name).step);
    }
    for ([_][3][]const u8{
        .{ "bench", "circuit-core-bench", "Run every case and name its weakest region (-- <case>... runs those)" },
        .{ "calibrate", "circuit-core-calibrate", "Measure this host and its first CUDA card and write the machine file (-- out=<path>)" },
    }) |step| {
        const run = std.Build.Step.Run.create(b, step[0]);
        run.addFileArg(program.get(step[1]).?);
        run.addPassthruArgs();
        b.step(step[0], step[2]).dependOn(&run.step);
    }
    const gate = b.addSystemCommand(&.{ "python3", "-B", "tools/hotpath/gate.py" });
    gate.addFileArg(program.get("circuit-core-hotpath").?);
    gate.addArg("tools/hotpath/known.txt");
    gate.addPassthruArgs();
    b.step("hotpath", "Judge each analysis's allocations, faults, bytes and loop widths (-- report prints every check)").dependOn(&gate.step);

    if (filters.len == 0) addChecks(shared, tests, &own, target, optimize, b.fmt(".target {s}", .{cuda_arch}));
}

// ---- private ----

/// `imports` against `made`. A module not there yet is made first, with
/// its own imports, when `missing` is given; else it is listed too low.
fn resolve(b: *std.Build, made: *Modules, imports: []const []const u8, missing: ?enum { make }, target: Target, optimize: std.lang.Optimize) []const Module.Import {
    const resolved = b.graph.arena.alloc(Module.Import, imports.len) catch @panic("OOM");
    for (resolved, imports) |*out, import| {
        const alias, const name = std.mem.cutScalar(u8, import, '=') orelse .{ import, import };
        if (missing != null and !made.contains(name)) {
            const spec = for (graph.modules) |spec| {
                if (std.mem.eql(u8, spec.name, name)) break spec;
            } else std.debug.panic("no module '{s}'", .{name});
            const module = b.createModule(.{ .root_source_file = b.path(spec.path.?), .target = target, .optimize = optimize, .imports = resolve(b, made, spec.imports, missing, target, optimize) });
            made.put(b.graph.arena, name, module) catch @panic("OOM");
        }
        out.* = .{ .name = alias, .module = made.get(name) orelse std.debug.panic("'{s}' is imported above its line in build/modules.zon", .{name}) };
    }
    return resolved;
}

/// What the kernel root reaches, for a GPU, without a production model.
fn deviceImports(b: *std.Build, target: Target, optimize: std.lang.Optimize, context: ?*anyopaque) []const Module.Import {
    const gompute: *std.Build.Dependency = @ptrCast(@alignCast(context.?));
    var made: Modules = .empty;
    made.put(b.graph.arena, "gompute", gompute.module("gompute_device")) catch @panic("OOM");
    made.put(b.graph.arena, "vera_abi", b.createModule(.{ .root_source_file = b.path("src/device/vera/abi.zig"), .target = target, .optimize = optimize })) catch @panic("OOM");
    made.put(b.graph.arena, "production", b.createModule(.{ .root_source_file = production_models.noKernels(b, "") })) catch @panic("OOM");
    return resolve(b, &made, &.{ "core", "exec", "device" }, .make, target, optimize);
}

/// The imports of a transistor's image: the vocabulary of `exec`, the kernel and its body, and nothing of the core that changes.
fn imageImports(b: *std.Build, target: Target, optimize: std.lang.Optimize, context: ?*anyopaque) []const Module.Import {
    const of: *const ImageContext = @ptrCast(@alignCast(context.?));
    const imports = deviceImports(b, target, optimize, of.gompute);
    const contract = b.createModule(.{ .root_source_file = of.image.contract, .target = target, .optimize = optimize });
    const abi = b.createModule(.{ .root_source_file = b.path("src/device/vera/abi.zig"), .target = target, .optimize = optimize });
    const window = b.createModule(.{ .root_source_file = b.path("src/device/vera/window.zig"), .target = target, .optimize = optimize });
    window.addImport("vera_abi", abi);
    const kernel = b.createModule(.{ .root_source_file = of.image.kernel, .target = target, .optimize = optimize });
    kernel.addImport("contract", contract);
    for (imports) |import| if (std.mem.eql(u8, import.name, "exec")) {
        return b.graph.arena.dupe(Module.Import, &.{ import, .{ .name = "vera_abi", .module = abi }, .{ .name = "window", .module = window }, .{ .name = "kernel", .module = kernel } }) catch @panic("OOM");
    };
    unreachable;
}

/// A root outside the graph that may import every module of `instance`.
fn consumer(b: *std.Build, instance: *const Modules, root: std.Build.LazyPath, target: Target, optimize: std.lang.Optimize) *Module {
    const module = b.createModule(.{ .root_source_file = root, .target = target, .optimize = optimize });
    for (instance.keys(), instance.values()) |name, import| module.addImport(name, import);
    return module;
}

/// One root over the suites that run with the probe `in` or out of
/// `instance`: Zig collects tests from a compilation's root module alone,
/// so the root is made beside a copy of `tests/`.
fn suites(b: *std.Build, instance: *const Modules, in: bool, own: bool) *Module {
    const files = b.addWriteFiles();
    _ = files.addCopyDirectory(b.path("tests"), "", .{});
    var source: std.ArrayList(u8) = .empty;
    for (graph.suites) |suite| {
        const runs = switch (suite.probe) {
            .own => in == own,
            .in => in,
            .out => !in,
            .both => true,
        };
        if (runs) source.print(b.graph.arena, "comptime {{\n    _ = @import(\"{s}\");\n}}\n", .{suite.path}) catch @panic("OOM");
    }
    const core = instance.get("core").?;
    return consumer(b, instance, files.add("suites.zig", source.items), core.resolved_target.?, core.optimize.?);
}

/// `root`'s tests: type-checked by `check`, run by `test` and by
/// `test-<name>`, `shards` processes of one binary at a time. The runner
/// chooses the tests, so a filter compiles nothing.
fn addTests(b: *std.Build, check: *std.Build.Step, tests: *std.Build.Step, filters: []const []const u8, every_model: bool, name: []const u8, root: *Module, shards: usize) void {
    const options: std.Build.TestOptions = .{ .name = name, .root_module = root, .test_runner = .{ .path = b.path("tests/runner.zig"), .mode = .simple } };
    check.dependOn(&b.addTest(options).step);
    const binary = b.addTest(options);
    const alone = b.step(b.fmt("test-{s}", .{name}), b.fmt("Run the tests of {s}", .{name}));
    for (0..shards) |shard| {
        const run = b.addRunArtifact(binary);
        run.addArg(b.fmt("shard={d}/{d}", .{ shard, shards }));
        for (filters) |filter| run.addArg(b.fmt("filter={s}", .{filter}));
        if (every_model) run.addArg("every-model");
        // A filtered run names what it ran; a whole one is silent, and kept while nothing changes.
        if (filters.len > 0) {
            run.addArg("verbose");
            run.stdio = .inherit;
        } else run.expectExitCode(0);
        alone.dependOn(&run.step);
    }
    tests.dependOn(alone);
}

/// What `test` holds beside tests: files that must not compile,
/// assertions that must abort, abstractions that must leave no
/// instruction behind, and the entries the GPU image must hold.
fn addChecks(shared: Shared, tests: *std.Build.Step, own: *const Modules, target: Target, optimize: std.lang.Optimize, ptx_target: []const u8) void {
    const b = shared.b;
    for (graph.compile_fail) |spec| {
        const root = consumer(b, own, b.path(spec.path), target, optimize);
        if (spec.under_test) |name| root.addImport("registry_under_test", own.get(name).?);
        const object = b.addObject(.{ .name = spec.name, .root_module = root });
        object.expect_errors = .{ .contains = spec.message };
        tests.dependOn(&object.step);
    }

    const debug = shared.instance(target, .debug, false);
    const asserts = b.addExecutable(.{ .name = "asserts", .root_module = consumer(b, &debug, b.path("tests/asserts.zig"), target, .debug) });
    for (graph.assert_cases) |case| {
        const run = b.addRunArtifact(asserts);
        run.addArg(case);
        run.addCheck(.{ .expect_stderr_match = "reached unreachable code" });
        run.addCheck(.{ .expect_term = .{ .signal = .ABRT } });
        tests.dependOn(&run.step);
    }

    // One processor and mode whatever the build's, so that a verdict is the source's.
    const fixed = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .linux, .cpu_model = .{ .explicit = &std.Target.x86.cpu.x86_64_v3 } });
    var made = shared.outside(fixed, .fast, false, production_models.noKernels(b, ""));
    const probed = b.createModule(.{ .root_source_file = b.path("tests/codegen.zig"), .target = fixed, .optimize = .fast, .imports = resolve(b, &made, &.{ "core", "probe", "exec", "device", "kernel", "matrix", "sparse_lu" }, .make, fixed, .fast) });
    const residue = b.addSystemCommand(&.{ "python3", "tools/asm_probe.py" });
    residue.addFileArg(b.addObject(.{ .name = "codegen-probe", .root_module = probed }).getEmittedAsm());
    residue.addArgs(graph.codegen_pairs);
    residue.expectExitCode(0);
    tests.dependOn(&residue.step);

    const ptx = shared.kernels.import_table.get("cuda_blob_0").?.root_source_file.?;
    tests.dependOn(&b.addCheckFile(ptx, .{ .expected_matches = std.mem.concat(b.graph.arena, []const u8, &.{ &.{ptx_target}, graph.ptx }) catch @panic("OOM") }).step);
}
