//! The production models of the build: `models/*.va` and the `-Dmodels`
//! choice in; per chosen model the Zig device VerA generates from its
//! source, per card shape of one (`build/shapes.zig`) its straight-line
//! kernel, and one object of each, always ReleaseFast for the build's
//! target, archived into the one library every program and test links; and per
//! model an object of the values it names of itself (`abi.Inside`), apart, for
//! compiled with a model's entries it cost them a fifth of their time.
//! An object is made again when its `.va` file, an include of it, VerA's
//! commit, the library's sources (`src/vera/`) or the target changes. No
//! source of the core, no optimize mode and no worktree is an input, so
//! builds that share a cache share the models.
//! VerA itself is a Debug build for the baseline processor: 6 s to compile
//! where ReleaseFast takes 4 minutes, 1.7 s to generate BSIM4 where that
//! takes 0.2, and one binary, so one set of models, on every machine.
//! Cites: ESpice main 9578555 `build.zig` (`discoverModels`, the VerA run
//! per model with its `--allow` flags, `model_variants`, `upstream_models`,
//! `escape_models`), through docs/PROVENANCE.md; docs/DECISIONS.md M1 to M4,
//! ML1 to ML5 and ML11.
//!
//! Contents:
//! - `pub const Production = struct`: the library and the names in it.
//! - `pub const Image = struct`: a kernel a card gets an image of.
//! - `pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, choice: []const u8) Production`
//! - `pub fn noKernels(b: *std.Build, comptime list: []const u8) std.Build.LazyPath`: the names of a build whose models have no kernel.

const std = @import("std");
const shapes = @import("shapes.zig");
const Build = std.Build;

/// What an instance of the graph is given: `names`, the root of its
/// `production` module, and the archive that exports their entries.
pub const Production = struct { names: Build.LazyPath, library: *Build.Step.Compile, images: []const Image };

/// A kernel for a card: the root of its image and VerA's file, its bodies inlined, a source of its own.
pub const Image = struct { name: []const u8, root: Build.LazyPath, kernel: Build.LazyPath, contract: Build.LazyPath };

/// The models `-Dmodels=default` builds (docs/DECISIONS.md M2), and the four
/// linear controlled sources, which a netlist's E, F, G, H and I are, and formulas (`bsource`, NL19).
const default_choice = [_][]const u8{ "bsim4va", "bsource", "bsource_i", "bsource_q", "cccs", "ccvs", "diode", "ideal_switch", "mos1", "psp103", "resistor", "vccs", "vcvs" };

/// One straight-line kernel: its name, its model's position, its shape's cards, and the Zig file VerA wrote.
const Kernel = struct { name: []const u8, model: usize, shape: *Build.Module, generated: Build.LazyPath };

/// One Verilog-A model ESpice main builds: its name (a Zig identifier), its
/// source, its module name and, for a release written for an older keyword
/// set, that set.
const Model = struct {
    name: []const u8,
    source: Build.LazyPath,
    module: []const u8,
    keywords: ?[]const u8 = null,
    /// A file of `models/` the source includes, which its run reads.
    include: ?[]const u8 = null,
};

/// Variants of one source, compiled as `defines` then `include "base"`
/// (ESpice `model_variants`).
const variants = [_]struct { name: []const u8, base: []const u8, defines: []const u8 }{
    .{ .name = "bsource_i", .base = "bsource.va", .defines = "`define BSRC_CURRENT\n" },
    .{ .name = "bsource_q", .base = "bsource.va", .defines = "`define BSRC_CHARGE\n" },
    .{ .name = "vccs_laplace", .base = "vcvs_laplace.va", .defines = "`define LAPLACE_CURRENT\n" },
    .{ .name = "vcvs_pole", .base = "vcvs_laplace.va", .defines = "`define LAPLACE_ZP\n" },
    .{ .name = "vccs_pole", .base = "vcvs_laplace.va", .defines = "`define LAPLACE_ZP\n`define LAPLACE_CURRENT\n" },
    .{ .name = "sparam_2", .base = "sparam_1.va", .defines = "`define SP_N 2\n`define SP_2\n" },
    .{ .name = "sparam_3", .base = "sparam_1.va", .defines = "`define SP_N 3\n`define SP_3\n" },
    .{ .name = "sparam_4", .base = "sparam_1.va", .defines = "`define SP_N 4\n`define SP_4\n" },
    .{ .name = "wline_2", .base = "wline_1.va", .defines = "`define W_N 2\n`define W_2\n" },
    .{ .name = "wline_3", .base = "wline_1.va", .defines = "`define W_N 3\n`define W_3\n" },
    .{ .name = "wline_4", .base = "wline_1.va", .defines = "`define W_N 4\n`define W_4\n" },
    .{ .name = "coupled_ltra3", .base = "coupled_ltra.va", .defines = "`define CPL_N 3\n`define CPL_MODULE coupled_ltra3\n" },
    .{ .name = "coupled_ltra4", .base = "coupled_ltra.va", .defines = "`define CPL_N 4\n`define CPL_MODULE coupled_ltra4\n" },
};

/// Third-party releases, whose module names and keyword sets differ from
/// their file stems (ESpice `upstream_models`).
const upstream = [_]struct { name: []const u8, file: []const u8, module: []const u8, keywords: ?[]const u8 = null }{
    .{ .name = "psp103", .file = "psp103.va", .module = "PSP103VA" },
    .{ .name = "psp103_nqs", .file = "psp103_nqs.va", .module = "PSPNQS103VA" },
    .{ .name = "psp103t", .file = "psp103t.va", .module = "PSP103TVA" },
    .{ .name = "juncap200", .file = "juncap200.va", .module = "JUNCAP200" },
    .{ .name = "psp104", .file = "psp104.va", .module = "PSP104VA" },
    .{ .name = "psp104_nqs", .file = "psp104_nqs.va", .module = "PSPNQS104VA" },
    .{ .name = "psp104t", .file = "psp104t.va", .module = "PSP104TVA" },
    .{ .name = "bsimimg", .file = "bsimimg.va", .module = "bsimimg" },
    .{ .name = "bsimcmg", .file = "bsimcmg.va", .module = "bsimcmg_va", .keywords = "VAMS-2.3" },
    .{ .name = "bsimbulk", .file = "bsimbulk.va", .module = "bsimbulk" },
    .{ .name = "bsimsoi_va", .file = "bsimsoi.va", .module = "bsimsoi" },
    .{ .name = "l_utsoi", .file = "L_UTSOI_102.va", .module = "l_utsoi" },
    .{ .name = "hisimhv_va", .file = "hisimhv.va", .module = "hisimhv_va" },
    .{ .name = "hisimsoi", .file = "hisimsoi.va", .module = "hisimsoi_va", .keywords = "VAMS-2.3" },
    .{ .name = "hisimsotb", .file = "hisimsotb.va", .module = "hisimsotb_va", .keywords = "VAMS-2.3" },
    .{ .name = "mosvar", .file = "mosvar.va", .module = "mosvar" },
    .{ .name = "hicumL2_va", .file = "hicumL2_v320.va", .module = "hicumL2va" },
    .{ .name = "hicumL0", .file = "hicumL0_v2p1p0.va", .module = "hicumL0va" },
    .{ .name = "mextram", .file = "bjt505.va", .module = "bjt505_va" },
    .{ .name = "mextram_t", .file = "bjt505t.va", .module = "bjt505t_va" },
    .{ .name = "diode_cmc", .file = "diode_cmc.va", .module = "DIODE_CMC" },
    .{ .name = "r2_cmc", .file = "r2_cmc.va", .module = "r2_cmc" },
    .{ .name = "r3_cmc", .file = "r3_cmc.va", .module = "r3_cmc" },
    .{ .name = "asmhemt", .file = "asmhemt.va", .module = "asmhemt" },
    .{ .name = "mvsg", .file = "mvsg_cmc_5.0.0.va", .module = "mvsg_cmc" },
    .{ .name = "asmesd", .file = "asmesd.va", .module = "asmesd" },
    .{ .name = "asmesd_dio", .file = "asmesd_dio.va", .module = "asmesd_dio" },
};

/// Sources with a string escape outside the LRM (W0149) that cannot be edited.
const escape_models = [_][]const u8{ "hisim2_va", "hisimsotb" };

/// Sources with a part only `INSIDE` reads: the slopes of a value they name of themselves.
const inside_models = [_][]const u8{"bsim4va"};

/// The models `all` leaves out (docs/BENCH.md section 11); naming one stops
/// the build at its compile error. The mapping file refuses 36: they declare
/// `setupInstance`, remember an array or an integer wider than 53 bits, or
/// have more than 64 charge sites (`asmhemt`). The NQS PSPs (55 unknowns,
/// 346 outputs) map, but the core's comptime walks over a device's outputs
/// exceed their branch quotas (docs/REQUESTS.md).
const unmapped = [_][]const u8{
    "asmhemt",       "psp103_nqs",     "psp104_nqs",
    "bsimbulk",      "bsimimg",
    "bsimsoi_va",    "coupled_ltra",   "coupled_ltra3",
    "coupled_ltra4", "coupled_tlines", "cswitch",
    "hisim2_va",     "hisimhv_va",     "hisimsoi",
    "hisimsotb",     "lossy_tline",    "ltra",
    "mosvar",        "mvsg",           "r3_cmc",
    "sparam_1",      "sparam_2",       "sparam_3",
    "sparam_4",      "tline",          "txl",
    "vccs_delay",    "vccs_laplace",   "vccs_pole",
    "vcvs_delay",    "vcvs_laplace",   "vcvs_pole",
    "vswitch",       "wline_1",        "wline_2",
    "wline_3",       "wline_4",
};

/// What VerA makes of a model: its device, the device with the slopes only
/// `abi.Inside` asks for, or the straight-line kernel of a card shape.
const Product = union(enum) { device, inside, kernel: Build.LazyPath };

/// Between the models' names and the kernels' in the root of `production`.
const kernel_names = " };\npub const Kernel = struct { name: [:0]const u8, model: [:0]const u8 };\npub const kernels = [_]Kernel{";

/// Between the kernels' names and those with an image for a card.
const on_card_names = " };\npub const on_card = [_][:0]const u8{";

/// The library in the making, an object a model and a kernel.
const Objects = struct {
    b: *Build,
    target: Build.ResolvedTarget,
    library: *Build.Step.Compile,

    fn module(objects: Objects, file: Build.LazyPath, imports: []const Build.Module.Import) *Build.Module {
        return objects.b.createModule(.{ .root_source_file = file, .target = objects.target, .optimize = .fast, .imports = imports });
    }

    /// Archives the object whose one line, `exports`, exports the entries of `name`.
    fn add(objects: Objects, name: []const u8, exports: []const u8, imports: []const Build.Module.Import) void {
        const b = objects.b;
        const file = b.fmt("vera_{s}", .{name});
        const root = b.addWriteFiles().add(b.fmt("{s}.zig", .{file}), b.fmt("comptime {{\n    {s}\n}}\n", .{exports}));
        objects.library.root_module.addObject(b.addObject(.{ .name = file, .root_module = objects.module(root, imports) }));
    }
};

/// Generates the models `choice` names, `default`, `all` (every model the
/// mapping accepts) or a comma list of names, and declares the library.
/// Panics, naming it, on a name that is no model.
pub fn add(b: *Build, target: Build.ResolvedTarget, choice: []const u8) Production {
    const vera = b.dependency("vera", .{ .target = b.resolveTargetQuery(.{ .cpu_model = .baseline }), .optimize = .debug });
    const models = choose(b, discover(b), choice);
    const contract_files = contractFiles(b, vera);
    const generated = b.allocator.alloc(Build.LazyPath, models.len) catch @panic("OOM");
    for (models, generated) |model, *source| source.* = generate(b, vera, contract_files, model, .device);
    var kernels: std.ArrayList(Kernel) = .empty;
    var images: std.ArrayList(Image) = .empty;
    for (shapes.all) |shape| for (models, generated, 0..) |model, device, index| {
        if (!std.mem.eql(u8, shape.model, model.name)) continue;
        const cards = shapes.cardsModule(b, shape);
        kernels.append(b.allocator, .{
            .name = shape.name,
            .model = index,
            .shape = cards,
            .generated = generate(b, vera, contract_files, model, .{ .kernel = shapes.file(b, vera, shape, cards, device) }),
        }) catch @panic("OOM");
        if (shape.on_card) images.append(b.allocator, imageOf(b, vera, shape.name, kernels.items[kernels.items.len - 1].generated)) catch @panic("OOM");
    };

    const contract = b.createModule(.{ .root_source_file = vera.path("lib/contract.zig"), .target = target, .optimize = .fast });
    const abi = b.createModule(.{ .root_source_file = b.path("src/vera/abi.zig"), .target = target, .optimize = .fast });
    const entries = b.createModule(.{
        .root_source_file = b.path("src/vera/root.zig"),
        .target = target,
        .optimize = .fast,
        .imports = &.{ .{ .name = "contract", .module = contract }, .{ .name = "vera_abi", .module = abi } },
    });
    const objects: Objects = .{ .b = b, .target = target, .library = b.addLibrary(.{
        .name = "vera_models",
        .linkage = .static,
        .root_module = b.createModule(.{ .root_source_file = b.addWriteFiles().add("vera_models.zig", ""), .target = target, .optimize = .fast }),
    }) };
    // A model's device is one module, which its kernels import beside it: a file belongs to one module.
    const devices = b.allocator.alloc(*Build.Module, models.len) catch @panic("OOM");
    var names: std.ArrayList(u8) = .empty;
    names.appendSlice(b.allocator, "pub const names = [_][:0]const u8{") catch @panic("OOM");
    for (models, generated, devices) |model, file, *device| {
        device.* = objects.module(file, &.{.{ .name = "contract", .module = contract }});
        objects.add(model.name, b.fmt("@import(\"vera\").exportModel(@import(\"generated\"), \"{s}\", \"\");", .{model.name}), &.{
            .{ .name = "vera", .module = entries },
            .{ .name = "generated", .module = device.* },
        });
        // What a model names of itself: its source with INSIDE defined, where it asks for that name.
        const own = for (inside_models) |name| {
            if (std.mem.eql(u8, name, model.name)) break objects.module(generate(b, vera, contract_files, model, .inside), &.{.{ .name = "contract", .module = contract }});
        } else device.*;
        objects.add(b.fmt("{s}_inside", .{model.name}), b.fmt("@import(\"vera\").exportInside(@import(\"generated\"), @import(\"own\"), \"{s}\", \"\");", .{model.name}), &.{
            .{ .name = "vera", .module = entries },
            .{ .name = "generated", .module = device.* },
            .{ .name = "own", .module = own },
        });
        names.print(b.allocator, " \"{s}\",", .{model.name}) catch @panic("OOM");
    }
    names.appendSlice(b.allocator, kernel_names) catch @panic("OOM");
    for (kernels.items) |kernel| {
        objects.add(kernel.name, b.fmt("@import(\"vera\").exportKernel(@import(\"generated\"), @import(\"kernel\"), @import(\"shape\"), \"{s}\", \"\");", .{kernel.name}), &.{
            .{ .name = "vera", .module = entries },
            .{ .name = "generated", .module = devices[kernel.model] },
            .{ .name = "shape", .module = kernel.shape },
            .{ .name = "kernel", .module = objects.module(kernel.generated, &.{.{ .name = "contract", .module = contract }}) },
        });
        names.print(b.allocator, " .{{ .name = \"{s}\", .model = \"{s}\" }},", .{ kernel.name, models[kernel.model].name }) catch @panic("OOM");
    }
    names.appendSlice(b.allocator, on_card_names) catch @panic("OOM");
    for (images.items) |image| names.print(b.allocator, " \"{s}\",", .{image.name}) catch @panic("OOM");
    names.appendSlice(b.allocator, " };\n") catch @panic("OOM");
    return .{ .names = b.addWriteFiles().add("production.zig", names.items), .library = objects.library, .images = images.items };
}

/// The names of a build whose models, `list`, have no kernel. None for a GPU image and the codegen probe, whose devices are the hand-written ones.
pub fn noKernels(b: *Build, comptime list: []const u8) Build.LazyPath {
    return b.addWriteFiles().add("production.zig", "pub const names = [_][:0]const u8{" ++ list ++ kernel_names ++ on_card_names ++ " };\n");
}

// ---- private ----

/// The image of kernel `name`, `generated` with its bodies free to be
/// inlined: on a card a call would hand its pointers over through memory.
fn imageOf(b: *Build, vera: *Build.Dependency, name: []const u8, generated: Build.LazyPath) Image {
    const inlined = b.addSystemCommand(&.{ "sed", "s/pub noinline fn/pub fn/" });
    inlined.addFileArg(generated);
    const root = b.fmt("comptime {{\n    const exec = @import(\"exec\");\n    exec.device.exportKernel(exec.group.Elements(\"{s}_window\", @import(\"vera_abi\").Window, @import(\"vera_abi\").window_group, @import(\"window\").Element(@import(\"kernel\")).run));\n}}\n", .{name});
    return .{ .name = name, .root = b.addWriteFiles().add(b.fmt("{s}_window.zig", .{name}), root), .kernel = inlined.captureStdOut(.{ .basename = "kernel.zig" }), .contract = vera.path("lib/contract.zig") };
}

/// Every model ESpice main builds from `models/`, sorted by name: each
/// `.va` file that is not a release, each variant and each release whose
/// file is present. Declares the directory as a configure input.
fn discover(b: *Build) []const Model {
    const io = b.graph.io;
    b.dependOnDirectoryContents(b.path("models"));
    var directory = b.root.openDir(io, "models", .{ .iterate = true }) catch @panic("models/ missing");
    defer directory.close(io);
    var found: std.ArrayList(Model) = .empty;
    var iterator = directory.iterate();
    while (iterator.next(io) catch @panic("models/ iterate failed")) |entry| {
        if (entry.kind != .file or !std.mem.eql(u8, std.fs.path.extension(entry.name), ".va")) continue;
        if (isRelease(entry.name)) continue;
        const stem = b.dupe(std.fs.path.stem(entry.name));
        found.append(b.allocator, .{ .name = stem, .source = b.path(b.fmt("models/{s}", .{entry.name})), .module = stem }) catch @panic("OOM");
    }
    for (variants) |variant| {
        directory.access(io, variant.base, .{}) catch continue;
        const wrapper = b.addWriteFiles().add(b.fmt("{s}.va", .{variant.name}), b.fmt("{s}`include \"{s}\"\n", .{ variant.defines, variant.base }));
        found.append(b.allocator, .{ .name = variant.name, .source = wrapper, .module = variant.name, .include = variant.base }) catch @panic("OOM");
    }
    for (upstream) |release| {
        directory.access(io, release.file, .{}) catch continue;
        found.append(b.allocator, .{
            .name = release.name,
            .source = b.path(b.fmt("models/{s}", .{release.file})),
            .module = release.module,
            .keywords = release.keywords,
            .include = release.file,
        }) catch @panic("OOM");
    }
    std.mem.sort(Model, found.items, {}, struct {
        fn lessThan(_: void, a: Model, c: Model) bool {
            return std.mem.lessThan(u8, a.name, c.name);
        }
    }.lessThan);
    return found.items;
}

fn isRelease(file: []const u8) bool {
    for (upstream) |release| if (std.mem.eql(u8, release.file, file)) return true;
    return false;
}

/// The models of `catalog` that `choice` names, sorted by name.
fn choose(b: *Build, catalog: []const Model, choice: []const u8) []const Model {
    var names: std.ArrayList([]const u8) = .empty;
    if (std.mem.eql(u8, choice, "all")) {
        for (catalog) |model| {
            for (unmapped) |name| {
                if (std.mem.eql(u8, model.name, name)) break;
            } else names.append(b.allocator, model.name) catch @panic("OOM");
        }
    } else if (std.mem.eql(u8, choice, "default")) {
        names.appendSlice(b.allocator, &default_choice) catch @panic("OOM");
    } else {
        var split = std.mem.splitScalar(u8, choice, ',');
        while (split.next()) |name| if (name.len > 0) names.append(b.allocator, name) catch @panic("OOM");
    }
    var chosen: std.ArrayList(Model) = .empty;
    for (catalog) |model| {
        for (names.items) |name| if (std.mem.eql(u8, model.name, name)) chosen.append(b.allocator, model) catch @panic("OOM");
    }
    for (names.items) |name| {
        for (catalog) |model| {
            if (std.mem.eql(u8, model.name, name)) break;
        } else std.debug.panic("-Dmodels names '{s}', which is no model of models/", .{name});
    }
    return chosen.items;
}

/// Every file under VerA's `lib/contract/`, which `lib/contract.zig`
/// imports: a generation reads them all, so each is an input of its run.
fn contractFiles(b: *Build, vera: *Build.Dependency) []const Build.LazyPath {
    const io = b.graph.io;
    var directory = vera.builder.root.openDir(io, "lib/contract", .{ .iterate = true }) catch @panic("VerA lib/contract/ missing");
    defer directory.close(io);
    var walker = directory.walk(b.allocator) catch @panic("OOM");
    defer walker.deinit();
    var files: std.ArrayList(Build.LazyPath) = .empty;
    while (walker.next(io) catch @panic("VerA lib/contract/ walk failed")) |entry| {
        if (entry.kind != .file) continue;
        files.append(b.allocator, vera.path(b.fmt("lib/contract/{s}", .{entry.path}))) catch @panic("OOM");
    }
    return files.items;
}

/// The Zig file VerA generates from `model`: one run of `vera`, keyed on its
/// arguments, its source, the include it reads, the shape and VerA's contract.
fn generate(b: *Build, vera: *Build.Dependency, contract_files: []const Build.LazyPath, model: Model, product: Product) Build.LazyPath {
    const run = b.addRunArtifact(vera.artifact("vera"));
    run.addArg(b.fmt("--expect-module={s}", .{model.module}));
    run.addArgs(&.{ "--emit-zig", "--allow=W0650", "--allow=W0651", "--allow=W0850", "--color=never", "--display=drop" });
    switch (product) {
        .kernel => |shape| {
            run.addArg("--kernel");
            run.addFileArg(shape);
        },
        .device => run.addArg("--check"),
        // No check of its own: VerA names the file it checks by the model alone, so this one would write over the device's.
        .inside => run.addArg("-DINSIDE"),
    }
    for (escape_models) |name| if (std.mem.eql(u8, name, model.name)) run.addArg("--allow=W0149");
    run.addArgs(&.{ "--zig", b.graph.zig_exe, "--contract" });
    run.addFileArg(vera.path("lib/contract.zig"));
    for (contract_files) |file| run.addFileInput(file);
    run.addArg("-I");
    run.addDirectoryArg(b.path("models"));
    if (model.include) |file| run.addFileInput(b.path(b.fmt("models/{s}", .{file})));
    run.addArg("-o");
    const generated = run.addOutputFileArg(b.fmt("{s}.zig", .{model.name}));
    // VerA compiles VAMS-2023 only; an older keyword set wraps the unedited
    // source in `begin_keywords (LRM 10.6), found through `-I models`.
    run.addFileArg(if (model.keywords) |keywords| b.addWriteFiles().add(b.fmt("{s}_keywords.va", .{model.name}), b.fmt(
        "`begin_keywords \"{s}\"\n`include \"{s}\"\n`end_keywords\n",
        .{ keywords, model.include.? },
    )) else model.source);
    return generated;
}
