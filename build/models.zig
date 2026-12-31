//! The production models of the build: `models/*.va` and the `-Dmodels`
//! choice in; per chosen model the Zig device VerA generates from its
//! source, per card shape of one (`build/shapes.zig`) its straight-line
//! kernel, and one object of each, always ReleaseFast for the build's
//! target, archived into the one library every program and test links; and per
//! model an object of the values it names of itself (`abi.Inside`), apart, for
//! compiled with a model's entries it cost them a fifth of their time.
//! An object is made again when its `.va` file, an include of it, VerA's
//! commit, the library's sources (`src/device/vera/`) or the target changes. No
//! source of the core, no optimize mode and no worktree is an input, so
//! builds that share a cache share the models.
//! VerA itself is a Debug build for the baseline processor: 6 s to compile
//! where ReleaseFast takes 4 minutes, 1.7 s to generate BSIM4 where that
//! takes 0.2, and one binary, so one set of models, on every machine.
//! With another compiler, a program that writes a model as LLVM IR text
//! (`docs/MODEL_COMPILER.md`), the build runs it here on the same sources and
//! shapes, a run a model, a kernel, a model's own values and a kernel's image
//! for a card, and Zig's own LLVM compiles what it wrote; VerA makes nothing.
//! `core-models` beside `build.zig`, which git does not know, is that program
//! or a link to it (docs/DECISIONS.md ML18), `-Dcore-models` names another. It
//! may also name a folder of such texts made elsewhere: `<name of its .va
//! file>.ll` a model, the rest VerA's, `kernels/<shape>.ll`, `values/<name of
//! its .va file>.ll`, `card/<shape>_window.ll` for NVIDIA's cards and
//! `card-amdgcn/<shape>_window.ll` for AMD's. An image is taken once it had
//! the bits of its kernel on this machine (`build/image_check.zig`): one that
//! is of another making ends the build.
//! Cites: ESpice main 9578555 `build.zig` (`discoverModels`, the VerA run
//! per model with its `--allow` flags, `model_variants`, `upstream_models`,
//! `escape_models`), through docs/PROVENANCE.md; docs/DECISIONS.md M1 to M4,
//! ML1 to ML5, ML11, ML14, ML17 and ML18.
//!
//! Contents:
//! - `pub const Production = struct`: the library and the names in it.
//! - `pub const Image = struct`: a kernel a card gets an image of.
//! - `pub const Origin = union(enum)`: who makes the models.
//! - `pub fn originOf(b: *std.Build, asked: ?[]const u8, choice: []const u8) Origin`
//! - `pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, choice: []const u8, origin: Origin) Production`
//! - `pub fn ptxOf(b: *std.Build, text: std.Build.LazyPath, processor: []const u8) std.Build.LazyPath`: an image's text as NVIDIA's driver reads it.
//! - `pub fn hsacoOf(b: *std.Build, text: std.Build.LazyPath, processor: []const u8) std.Build.LazyPath`: and as AMD's does.
//! - `pub fn noKernels(b: *std.Build, comptime list: []const u8) std.Build.LazyPath`: the names of a build whose models have no kernel.

const std = @import("std");
const shapes = @import("shapes.zig");
const properties = @import("properties.zig");
const Build = std.Build;

/// What an instance of the graph is given: `names`, the root of its
/// `production` module, and the archive that exports their entries.
pub const Production = struct { names: Build.LazyPath, library: *Build.Step.Compile, images: []const Image };

/// A kernel for a card and what its image is made of.
pub const Image = struct {
    name: []const u8,
    made: union(enum) {
        /// NVIDIA's LLVM IR, AMD's where it came, and the table of their one entry, which is written where the check of both passes.
        text: struct { nvptx: Build.LazyPath, amdgcn: ?Build.LazyPath, names: Build.LazyPath },
        /// The root of the image and VerA's file, its bodies inlined, a source of its own.
        vera: struct { root: Build.LazyPath, kernel: Build.LazyPath, contract: Build.LazyPath },
    },
};

/// Who makes the models of a build.
pub const Origin = union(enum) {
    /// VerA, from the sources.
    vera,
    /// Another compiler, from the same sources: the place of its program.
    compiler: []const u8,
    /// Another compiler elsewhere: the folder of its texts. A model that has none there is VerA's.
    folder: []const u8,
};

/// The models `-Dmodels=default` builds (docs/DECISIONS.md M2), and the four
/// linear controlled sources, which a netlist's E, F, G, H and I are, and formulas (`bsource`, NL19).
const default_choice = [_][]const u8{ "bsim4va", "bsource", "bsource_i", "bsource_q", "cccs", "ccvs", "diode", "ideal_switch", "mos1", "psp103", "resistor", "vccs", "vcvs" };

/// One straight-line kernel: its name, its model's position, and what it is made of.
const Kernel = struct {
    name: []const u8,
    model: usize,
    made: union(enum) {
        /// Its LLVM IR.
        text: Build.LazyPath,
        /// The Zig file VerA wrote and its shape's cards.
        vera: struct { shape: *Build.Module, generated: Build.LazyPath },
    },
};

/// An image that came as text, for NVIDIA's cards and maybe for AMD's: its kernel, whose model has the name `model`.
const ImageText = struct { kernel: []const u8, model: []const u8, nvptx: Build.LazyPath, amdgcn: ?Build.LazyPath };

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
    /// The macro that makes a variant of `include`.
    define: ?[]const u8 = null,

    /// The name another compiler's text of it has: that of its file, a variant's own where it is none.
    fn stem(model: Model) []const u8 {
        for (upstream) |release| if (std.mem.eql(u8, release.name, model.name)) return std.fs.path.stem(release.file);
        return model.name;
    }
};

/// Variants of one source, compiled as `define` then `include "base"`
/// (ESpice `model_variants`).
const variants = [_]struct { name: []const u8, base: []const u8, define: []const u8 }{
    .{ .name = "bsource_i", .base = "bsource.va", .define = "BSRC_CURRENT" },
    .{ .name = "bsource_q", .base = "bsource.va", .define = "BSRC_CHARGE" },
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
    .{ .name = "asmesd", .file = "asmesd.va", .module = "asmesd" },
    .{ .name = "asmesd_dio", .file = "asmesd_dio.va", .module = "asmesd_dio" },
};

/// Sources with a string escape outside the LRM (W0149) that cannot be edited.
const escape_models = [_][]const u8{ "hisim2_va", "hisimsotb" };

/// Sources with a part only `INSIDE` reads: the slopes of a value they name of themselves.
const inside_models = [_][]const u8{"bsim4va"};

/// Sources that say a fatal card by `$fatal`, and by a variable that `src/device/vera/card.zig` asks where FATAL_BY_VARIABLE is
/// defined: VerA takes three of BSIM4's 57 tests for hanging on a voltage, and would refuse it a kernel.
const fatal_models = [_][]const u8{"bsim4va"};

/// The models `all` leaves out: they compile, and naming one builds it, but
/// nobody has judged what they answer (docs/DECISIONS.md M2). No deck
/// reaches `bsimbulk`, `bsimimg`, `bsimsoi_va` and `hisimhv_va`, whose five or
/// six terminals are more than an `M` line gives. `stops` is for one test. The two PSP models whose channel follows with a delay do so as
/// another compiler's texts alone, which ask whether time moves (docs/DECISIONS.md ML16): VerA's have none in time, in silence.
const unjudged = [_][]const u8{
    "bsimbulk",
    "bsimimg",
    "bsimsoi_va",
    "hisimhv_va",
    "hisimsoi",
    "hisimsotb",
    "psp103_nqs",
    "psp104_nqs",
    "stops",
};

/// What VerA makes of a model: its device, the device with the slopes only
/// `abi.Inside` asks for, or the straight-line kernel of a card shape.
const Product = union(enum) { device, inside, kernel: Build.LazyPath };

/// What another compiler is asked for: a model, the values it names of itself, a shape's kernel, or that one's image for a card.
const Text = union(enum) { device, values, kernel: shapes.Shape, nvptx: shapes.Shape, amdgcn: shapes.Shape };

/// Where the program stands when nobody names one: beside `build.zig`, in no commit.
const beside = "core-models";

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

    /// Archives the object of `model` from its LLVM IR, `text`, whose symbols and record have its file's name where it came in a folder.
    fn addText(objects: Objects, model: Model, text: Build.LazyPath, origin: Origin) void {
        const b = objects.b;
        const stem = model.stem();
        const named = if (origin == .compiler or std.mem.eql(u8, stem, model.name)) text else renamed: {
            const run = b.addSystemCommand(&.{ "sed", "-e", b.fmt("s/@vera_v\\([0-9]*\\)_{s}__/@vera_v\\1_{s}__/g", .{ stem, model.name }), "-e" });
            run.addArg(b.fmt("s/\\[{d} x i8\\] c\"{s}\\\\00\"/[{d} x i8] c\"{s}\\\\00\"/", .{ stem.len + 1, escaped(b, stem), model.name.len + 1, escaped(b, model.name) }));
            run.addFileArg(text);
            break :renamed run.captureStdOut(.{ .basename = b.fmt("{s}.ll", .{model.name}) });
        };
        objects.compile(named);
    }

    /// Archives the object of the LLVM IR in `text`.
    fn compile(objects: Objects, text: Build.LazyPath) void {
        objects.library.root_module.addCSourceFile(.{ .file = text, .flags = &.{ "-O3", "-Wno-override-module" } });
    }

    /// `text` as the IR writes a constant's bytes, `\62\6A`, for sed.
    fn escaped(b: *Build, text: []const u8) []const u8 {
        var list: std.ArrayList(u8) = .empty;
        for (text) |byte| list.print(b.allocator, "\\\\{X:0>2}", .{byte}) catch @panic("OOM");
        return list.items;
    }
};

/// Who makes the models `choice` names: `asked` is `vera`, a program or a folder of texts; null is `core-models` beside `build.zig`, and VerA, which is said,
/// where nothing stands there. Ends the build where `asked` names nothing, for it would be VerA's in silence, and warns of each model a folder lacks.
pub fn originOf(b: *Build, asked: ?[]const u8, choice: []const u8) Origin {
    const io = b.graph.io;
    // Whether it stands there; a file that does not cannot be waited for by its name.
    if (asked == null) b.dependOnDirectoryContents(b.path("."));
    const place = asked orelse b.root.joinString(b.allocator, beside) catch @panic("OOM");
    if (std.mem.eql(u8, place, "vera")) return .vera;
    const found = std.Io.Dir.cwd().statFile(io, place, .{}) catch {
        // A link that leads nowhere was meant for something.
        const meant = if (std.Io.Dir.cwd().statFile(io, place, .{ .follow_symlinks = false })) |_| true else |_| false;
        if (asked != null or meant) std.process.fatal("nothing stands at '{s}', from where the models are to come: a program that writes them as LLVM IR text, a folder of such texts, or -Dcore-models=vera (docs/MODEL_COMPILER.md)", .{place});
        std.log.info("VerA makes the models: no '{s}' beside build.zig names another compiler (docs/MODEL_COMPILER.md)", .{beside});
        return .vera;
    };
    if (found.kind != .directory) return .{ .compiler = place };
    // One that every set has, for an empty folder is as wrong as none.
    if (textOf(b, place, "resistor") == null) std.process.fatal("no models at '{s}': a set of texts has resistor.ll (docs/MODEL_COMPILER.md, section 1)", .{place});
    var missing: std.ArrayList(u8) = .empty;
    for (choose(b, discover(b), choice, .{ .folder = place })) |model| {
        if (textOf(b, place, model.stem()) == null) missing.print(b.allocator, " {s}", .{model.name}) catch @panic("OOM");
    }
    if (missing.items.len > 0) std.log.warn("no text of{s} in '{s}': VerA makes these from their sources", .{ missing.items, place });
    return .{ .folder = place };
}

/// Generates the models `choice` names, `default`, `all` (every model but
/// the `unjudged`) or a comma list of names, and declares the library.
/// `origin` makes them. Panics, naming it, on a name that is no model.
pub fn add(b: *Build, target: Build.ResolvedTarget, choice: []const u8, origin: Origin) Production {
    const vera = b.dependency("vera", .{ .target = b.resolveTargetQuery(.{ .cpu_model = .baseline }), .optimize = .debug });
    const catalog = discover(b);
    for (properties.rows) |row| {
        for (catalog) |model| {
            if (std.mem.eql(u8, model.name, row.name)) break;
        } else std.debug.panic("build/properties.zig names '{s}', which is no model of models/", .{row.name});
    }
    const models = choose(b, catalog, choice, origin);
    const contract_files = contractFiles(b, vera);
    const generated = b.allocator.alloc(Build.LazyPath, models.len) catch @panic("OOM");
    const texts = b.allocator.alloc(?Build.LazyPath, models.len) catch @panic("OOM");
    for (models, texts) |model, *text| text.* = writtenBy(b, origin, model, .device);
    for (models, generated, texts) |model, *source, text| source.* = if (text != null) undefined else generate(b, vera, contract_files, model, .device);
    var kernels: std.ArrayList(Kernel) = .empty;
    var images: std.ArrayList(Image) = .empty;
    var image_texts: std.ArrayList(ImageText) = .empty;
    for (shapes.all) |shape| for (models, generated, 0..) |model, device, index| {
        if (!std.mem.eql(u8, shape.model, model.name)) continue;
        if (texts[index] != null) {
            const text = writtenBy(b, origin, model, .{ .kernel = shape }) orelse continue;
            kernels.append(b.allocator, .{ .name = shape.name, .model = index, .made = .{ .text = text } }) catch @panic("OOM");
            const nvptx = writtenBy(b, origin, model, .{ .nvptx = shape }) orelse continue;
            image_texts.append(b.allocator, .{ .kernel = shape.name, .model = model.name, .nvptx = nvptx, .amdgcn = writtenBy(b, origin, model, .{ .amdgcn = shape }) }) catch @panic("OOM");
            continue;
        }
        const cards = shapes.cardsModule(b, shape);
        const file = generate(b, vera, contract_files, model, .{ .kernel = shapes.file(b, vera, shape, cards, device) });
        kernels.append(b.allocator, .{ .name = shape.name, .model = index, .made = .{ .vera = .{ .shape = cards, .generated = file } } }) catch @panic("OOM");
        if (shape.on_card == .every) images.append(b.allocator, imageOf(b, vera, shape.name, file)) catch @panic("OOM");
    };

    const contract = b.createModule(.{ .root_source_file = vera.path("lib/contract.zig"), .target = target, .optimize = .fast });
    const abi = b.createModule(.{ .root_source_file = b.path("src/device/vera/abi.zig"), .target = target, .optimize = .fast });
    const entries = b.createModule(.{
        .root_source_file = b.path("src/device/vera/root.zig"),
        .target = target,
        .optimize = .fast,
        .imports = &.{ .{ .name = "contract", .module = contract }, .{ .name = "vera_abi", .module = abi } },
    });
    // The values a text names of itself are a text of their own; of one without, the library's own object says there are none.
    const values = b.allocator.alloc(?Build.LazyPath, models.len) catch @panic("OOM");
    for (models, texts, values) |model, text, *own| own.* = if (text != null) writtenBy(b, origin, model, .values) else null;
    var absent: std.ArrayList(u8) = .empty;
    for (models, texts, values) |model, text, own| if (text != null and own == null) absent.print(b.allocator, "comptime {{\n    @import(\"absent\").exportNames(\"{s}\");\n}}\n", .{model.name}) catch @panic("OOM");
    const objects: Objects = .{ .b = b, .target = target, .library = b.addLibrary(.{
        .name = "vera_models",
        .linkage = .static,
        .root_module = b.createModule(.{ .root_source_file = b.addWriteFiles().add("vera_models.zig", absent.items), .target = target, .optimize = .fast }),
    }) };
    if (absent.items.len > 0) objects.library.root_module.addImport("absent", objects.module(b.path("src/device/vera/absent.zig"), &.{.{ .name = "vera_abi", .module = abi }}));
    // A model's device is one module, which its kernels import beside it: a file belongs to one module.
    const devices = b.allocator.alloc(*Build.Module, models.len) catch @panic("OOM");
    var names: std.ArrayList(u8) = .empty;
    names.appendSlice(b.allocator, "pub const names = [_][:0]const u8{") catch @panic("OOM");
    for (models, generated, devices, texts, values) |model, file, *device, text, named| {
        names.print(b.allocator, " \"{s}\",", .{model.name}) catch @panic("OOM");
        if (text) |own| {
            objects.addText(model, own, origin);
            if (named) |list| objects.addText(model, list, origin);
            continue;
        }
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
    }
    names.appendSlice(b.allocator, kernel_names) catch @panic("OOM");
    for (kernels.items) |kernel| {
        switch (kernel.made) {
            .text => |text| objects.compile(text),
            .vera => |made| objects.add(kernel.name, b.fmt("@import(\"vera\").exportKernel(@import(\"generated\"), @import(\"kernel\"), @import(\"shape\"), \"{s}\", \"\");", .{kernel.name}), &.{
                .{ .name = "vera", .module = entries },
                .{ .name = "generated", .module = devices[kernel.model] },
                .{ .name = "shape", .module = made.shape },
                .{ .name = "kernel", .module = objects.module(made.generated, &.{.{ .name = "contract", .module = contract }}) },
            }),
        }
        names.print(b.allocator, " .{{ .name = \"{s}\", .model = \"{s}\" }},", .{ kernel.name, models[kernel.model].name }) catch @panic("OOM");
    }
    if (image_texts.items.len > 0) {
        const check = imageCheck(b, target, objects.library, abi, image_texts.items);
        for (image_texts.items) |image| {
            const run = b.addRunArtifact(check);
            run.addArg(image.kernel);
            images.append(b.allocator, .{ .name = image.kernel, .made = .{ .text = .{ .nvptx = image.nvptx, .amdgcn = image.amdgcn, .names = run.captureStdOut(.{ .basename = "names.zig" }) } } }) catch @panic("OOM");
        }
    }
    names.appendSlice(b.allocator, on_card_names) catch @panic("OOM");
    for (images.items) |image| names.print(b.allocator, " \"{s}\",", .{image.name}) catch @panic("OOM");
    names.appendSlice(b.allocator, " };\n/// The models that are another compiler's text.\npub const texts = [_][:0]const u8{") catch @panic("OOM");
    for (models, texts) |model, text| if (text != null) names.print(b.allocator, " \"{s}\",", .{model.name}) catch @panic("OOM");
    names.appendSlice(b.allocator, " };\n") catch @panic("OOM");
    return .{ .names = b.addWriteFiles().add("production.zig", names.items), .library = objects.library, .images = images.items };
}

/// The image's `text` as PTX for `processor`, by Zig's own LLVM.
pub fn ptxOf(b: *Build, text: Build.LazyPath, processor: []const u8) Build.LazyPath {
    const compile = b.addSystemCommand(&.{ b.graph.zig_exe, "cc", "-target", "nvptx64-cuda-none", b.fmt("-mcpu={s}", .{processor}), "-O3", "-S", "-w", "-o" });
    const ptx = compile.addOutputFileArg("window.ptx");
    compile.addFileArg(text);
    return ptx;
}

/// The image's `text` as a code object for `processor`, by Zig's own Clang and linker: `zig cc` names two sizes of a wave at once for AMD's.
pub fn hsacoOf(b: *Build, text: Build.LazyPath, processor: []const u8) Build.LazyPath {
    const compile = b.addSystemCommand(&.{ b.graph.zig_exe, "clang", "--target=amdgcn-amd-amdhsa", b.fmt("-mcpu={s}", .{processor}), "-nogpulib", "-O3", "-w", "-c", "-o" });
    const object = compile.addOutputFileArg("window.o");
    compile.addFileArg(text);
    const link = b.addSystemCommand(&.{ b.graph.zig_exe, "ld.lld", "-shared", "-o" });
    const image = link.addOutputFileArg("window.hsaco");
    link.addFileArg(object);
    return image;
}

/// The names of a build whose models, `list`, have no kernel. None for a GPU image and the codegen probe, whose devices are the hand-written ones.
pub fn noKernels(b: *Build, comptime list: []const u8) Build.LazyPath {
    return b.addWriteFiles().add("production.zig", "pub const names = [_][:0]const u8{" ++ list ++ kernel_names ++ on_card_names ++ " };\n");
}

// ---- private ----

/// The program that holds each of `images` against its kernel in `library`. It has the texts as this machine's functions, a thread's
/// place asked of the program and AMD's under a name of its own, and runs where the build does.
// ponytail: a build for another machine that has such a folder fails at this run; judge there with the models of this one if anybody needs it.
fn imageCheck(b: *Build, target: Build.ResolvedTarget, library: *Build.Step.Compile, abi: *Build.Module, images: []const ImageText) *Build.Step.Compile {
    const module = b.createModule(.{ .root_source_file = b.path("build/image_check.zig"), .target = target, .optimize = .debug, .link_libc = true, .imports = &.{.{ .name = "vera_abi", .module = abi }} });
    var list: std.ArrayList(u8) = .empty;
    list.appendSlice(b.allocator, "pub const images = [_]struct { kernel: []const u8, model: []const u8, amdgcn: bool }{") catch @panic("OOM");
    for (images) |image| {
        for ([_]?Build.LazyPath{ image.nvptx, image.amdgcn }, [_][]const u8{ "", "_amdgcn" }) |given, end| if (given) |text| {
            list.print(b.allocator, " .{{ .kernel = \"{s}\", .model = \"{s}\", .amdgcn = {} }},", .{ image.kernel, image.model, end.len > 0 }) catch @panic("OOM");
            const here = b.addSystemCommand(&.{ "sed", "-e", "/^target /d", "-e", "s/ addrspace(1)//g", "-e", "s/ byval([^)]*)//", "-e", "s/@llvm\\.\\(nvvm\\.read\\.ptx\\.sreg\\.tid\\|amdgcn\\.workitem\\.id\\)\\.x/@card_thread/", "-e", "s/@llvm\\.\\(nvvm\\.read\\.ptx\\.sreg\\.ctaid\\|amdgcn\\.workgroup\\.id\\)\\.x/@card_group/", "-e" });
            here.addArg(b.fmt("s/ \\(ptx\\|amdgpu\\)_kernel void @\\([a-z0-9_]*\\)(/ void @\\2{s}(/", .{end}));
            here.addFileArg(text);
            module.addCSourceFile(.{ .file = here.captureStdOut(.{ .basename = b.fmt("{s}_window{s}.ll", .{ image.kernel, end }) }), .flags = &.{ "-O0", "-Wno-override-module" } });
        };
    }
    list.appendSlice(b.allocator, " };\n") catch @panic("OOM");
    module.addAnonymousImport("images", .{ .root_source_file = b.addWriteFiles().add("images.zig", list.items) });
    module.linkLibrary(library);
    return b.addExecutable(.{ .name = "image-check", .root_module = module });
}

/// The image of kernel `name`, `generated` with its bodies free to be
/// inlined: on a card a call would hand its pointers over through memory.
fn imageOf(b: *Build, vera: *Build.Dependency, name: []const u8, generated: Build.LazyPath) Image {
    const inlined = b.addSystemCommand(&.{ "sed", "s/pub noinline fn/pub fn/" });
    inlined.addFileArg(generated);
    const root = b.fmt("comptime {{\n    const exec = @import(\"exec\");\n    exec.device.exportKernel(exec.group.Elements(\"{s}_window\", @import(\"vera_abi\").Window, @import(\"vera_abi\").window_group, @import(\"window\").Element(@import(\"kernel\")).run));\n}}\n", .{name});
    return .{ .name = name, .made = .{ .vera = .{ .root = b.addWriteFiles().add(b.fmt("{s}_window.zig", .{name}), root), .kernel = inlined.captureStdOut(.{ .basename = "kernel.zig" }), .contract = vera.path("lib/contract.zig") } } };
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
        const wrapper = b.addWriteFiles().add(b.fmt("{s}.va", .{variant.name}), b.fmt("`define {s}\n`include \"{s}\"\n", .{ variant.define, variant.base }));
        found.append(b.allocator, .{ .name = variant.name, .source = wrapper, .module = variant.name, .include = variant.base, .define = variant.define }) catch @panic("OOM");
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
    // The tests' own.
    found.append(b.allocator, .{ .name = "stops", .source = b.path("tests/models/stops.va"), .module = "stops" }) catch @panic("OOM");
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

/// The models of `catalog` that `choice` names, sorted by name. `all` has the delayed channels where they are texts.
fn choose(b: *Build, catalog: []const Model, choice: []const u8, origin: Origin) []const Model {
    var names: std.ArrayList([]const u8) = .empty;
    if (std.mem.eql(u8, choice, "all")) {
        for (catalog) |model| {
            for (unjudged) |name| {
                if (std.mem.eql(u8, model.name, name) and !(std.mem.endsWith(u8, name, "_nqs") and hasText(b, origin, model))) break;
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

fn hasText(b: *Build, origin: Origin, model: Model) bool {
    return switch (origin) {
        .vera => false,
        .compiler => true,
        .folder => |folder| textOf(b, folder, model.stem()) != null,
    };
}

/// The LLVM IR of `text` for `model`: a run of the compiler of `origin`, or the file in its folder; null where that has none, and from VerA. A run is made again
/// when the program, the source, a file it includes or the shape changes.
fn writtenBy(b: *Build, origin: Origin, model: Model, text: Text) ?Build.LazyPath {
    const program = switch (origin) {
        .vera => return null,
        .folder => |folder| return switch (text) {
            .device => textOf(b, folder, model.stem()),
            .values => textOf(b, b.pathJoin(&.{ folder, "values" }), model.stem()),
            .kernel => |shape| textOf(b, b.pathJoin(&.{ folder, "kernels" }), shape.name),
            .nvptx => |shape| textOf(b, b.pathJoin(&.{ folder, "card" }), b.fmt("{s}_window", .{shape.name})),
            .amdgcn => |shape| textOf(b, b.pathJoin(&.{ folder, "card-amdgcn" }), b.fmt("{s}_window", .{shape.name})),
        },
        .compiler => |program| program,
    };
    const run = Build.Step.Run.create(b, b.fmt("model {s}", .{model.name}));
    run.addFileArg(.{ .cwd_relative = program });
    run.addArgs(&.{ "-w", "--emit=core" });
    const name = switch (text) {
        .device => b.fmt("{s}.ll", .{model.name}),
        .values => b.fmt("{s}_values.ll", .{model.name}),
        .kernel => |shape| b.fmt("{s}.ll", .{shape.name}),
        .nvptx => |shape| if (shape.on_card == .no) return null else b.fmt("{s}_window.ll", .{shape.name}),
        .amdgcn => |shape| if (shape.on_card == .no) return null else b.fmt("{s}_window_amdgcn.ll", .{shape.name}),
    };
    switch (text) {
        .device => run.addArg(b.fmt("--name={s}", .{model.name})),
        .values => run.addArgs(&.{ "--values", "-DINSIDE", b.fmt("--name={s}", .{model.name}) }),
        .kernel => {},
        .nvptx => run.addArg("--gpu=nvptx64"),
        .amdgcn => run.addArg("--gpu=amdgcn"),
    }
    switch (text) {
        .device, .values => {},
        .kernel, .nvptx, .amdgcn => |shape| run.addPrefixedFileArg("--shape=", shapes.textOf(b, shape)),
    }
    if (model.define) |define| run.addArg(b.fmt("-D{s}", .{define}));
    _ = run.addPrefixedDepFileOutputArg("--depfile=", "read.d");
    run.addArg("-o");
    const written = run.addOutputFileArg(name);
    run.addFileArg(if (model.define != null) b.path(b.fmt("models/{s}", .{model.include.?})) else model.source);
    return written;
}

/// `<name>.ll` in `folder`; null where it does not stand there, or no such folder does: a set may be without `kernels` or `values`.
fn textOf(b: *Build, folder: []const u8, name: []const u8) ?Build.LazyPath {
    std.Io.Dir.cwd().access(b.graph.io, folder, .{}) catch return null;
    const path = b.pathJoin(&.{ folder, b.fmt("{s}.ll", .{name}) });
    b.dependOnDirectoryContents(.{ .cwd_relative = folder });
    std.Io.Dir.cwd().access(b.graph.io, path, .{}) catch return null;
    return .{ .cwd_relative = path };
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
    for (fatal_models) |name| if (std.mem.eql(u8, name, model.name)) run.addArg("-DFATAL_BY_VARIABLE");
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
