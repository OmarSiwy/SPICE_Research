//! The production models of the build: `models/*.va`, the `-Dmodels` choice
//! and the model compiler's program in; per chosen model its LLVM IR as that
//! program writes it here (`docs/MODEL_COMPILER.md`), a run a model, the values
//! it names of itself, a kernel per card shape (`build/shapes.zig`) and a
//! kernel's image for a card, and one object of each, by Zig's own LLVM, always
//! at `-O3` for the build's target, archived into the one library every program
//! and test links.
//! A run is made again when the program, its `.va` file, an include of it or the
//! shape changes. No source of the core, no optimize mode and no worktree is an
//! input, so builds that share a cache share the models.
//! An image is taken once it had the bits of its kernel on this machine
//! (`build/image_check.zig`).
//! Cites: ESpice main 9578555 `build.zig` (`discoverModels`, `model_variants`,
//! `upstream_models`), through docs/PROVENANCE.md; docs/DECISIONS.md M1 to M4,
//! ML1 to ML5, ML11, ML14, ML17 and ML18.
//!
//! Contents:
//! - `pub const Production = struct`: the library and the names in it.
//! - `pub const Image = struct`: a kernel a card gets an image of.
//! - `pub fn compilerOf(b: *std.Build, asked: ?[]const u8) []const u8`: the place of the program.
//! - `pub fn add(b: *std.Build, target: std.Build.ResolvedTarget, choice: []const u8, compiler: []const u8) Production`
//! - `pub fn ptxOf(b: *std.Build, text: std.Build.LazyPath, processor: []const u8) std.Build.LazyPath`: an image's text as NVIDIA's driver reads it.
//! - `pub fn hsacoOf(b: *std.Build, text: std.Build.LazyPath, processor: []const u8) std.Build.LazyPath`: and as AMD's does.
//! - `pub fn noKernels(b: *std.Build, comptime list: []const u8) std.Build.LazyPath`: the names of a build whose models have no kernel.

const std = @import("std");
const shapes = @import("shapes.zig");
const properties = @import("properties.zig");
/// The version of the interface that the core reads.
const version = @import("../src/device/model/abi.zig").version;
const Build = std.Build;

/// What an instance of the graph is given: `names`, the root of its
/// `production` module, and the archive that exports their entries.
pub const Production = struct { names: Build.LazyPath, library: *Build.Step.Compile, images: []const Image };

/// A kernel's image for NVIDIA's cards and AMD's, and the table of their one entry, which is written where the check of both passes.
pub const Image = struct { name: []const u8, model: []const u8, nvptx: Build.LazyPath, amdgcn: Build.LazyPath, names: Build.LazyPath };

/// The models `-Dmodels=default` builds (docs/DECISIONS.md M2), and the four
/// linear controlled sources, which a netlist's E, F, G, H and I are, and formulas (`bsource`, NL19).
const default_choice = [_][]const u8{ "bsim4va", "bsource", "bsource_i", "bsource_q", "cccs", "ccvs", "diode", "ideal_switch", "mos1", "psp103", "resistor", "vccs", "vcvs" };

/// One Verilog-A model: its name (a Zig identifier), its source and, for a variant, the macro that makes it.
const Model = struct { name: []const u8, source: Build.LazyPath, define: ?[]const u8 = null };

/// Variants of one source (ESpice `model_variants`).
const variants = [_]struct { name: []const u8, base: []const u8, define: []const u8 }{
    .{ .name = "bsource_i", .base = "bsource.va", .define = "BSRC_CURRENT" },
    .{ .name = "bsource_q", .base = "bsource.va", .define = "BSRC_CHARGE" },
};

/// Third-party releases that are known here by another name than their file's (ESpice `upstream_models`).
const renamed = [_]struct { name: []const u8, file: []const u8 }{
    .{ .name = "bsimsoi_va", .file = "bsimsoi.va" },
    .{ .name = "l_utsoi", .file = "L_UTSOI_102.va" },
    .{ .name = "hisimhv_va", .file = "hisimhv.va" },
    .{ .name = "hicumL2_va", .file = "hicumL2_v320.va" },
    .{ .name = "hicumL0", .file = "hicumL0_v2p1p0.va" },
    .{ .name = "mextram", .file = "bjt505.va" },
    .{ .name = "mextram_t", .file = "bjt505t.va" },
};

/// The models `all` leaves out: they compile, and naming one builds it, but
/// nobody has judged what they answer (docs/DECISIONS.md M2). No deck
/// reaches `bsimbulk`, `bsimimg`, `bsimsoi_va` and `hisimhv_va`, whose five or
/// six terminals are more than an `M` line gives. The last ones are the tests' own, of `tests/models/`.
const unjudged = [_][]const u8{
    "bsimbulk",
    "bsimimg",
    "bsimsoi_va",
    "hisimhv_va",
    "hisimsoi",
    "hisimsotb",
    "rejects",
    "samples",
    "stops",
    "tells",
};

/// What the compiler is asked for: a model, the values it names of itself, a shape's kernel, or that one's image for a card.
const Text = union(enum) { device, values, kernel: shapes.Shape, nvptx: shapes.Shape, amdgcn: shapes.Shape };

/// Where the program stands when nobody names one: beside `build.zig`, in no commit.
const beside = "core-models";

/// Between the models' names and the kernels' in the root of `production`.
const kernel_names = " };\npub const Kernel = struct { name: [:0]const u8, model: [:0]const u8 };\npub const kernels = [_]Kernel{";

/// Between the kernels' names and those with an image for a card.
const on_card_names = " };\npub const on_card = [_][:0]const u8{";

/// The place of the model compiler's program: the one `asked` for, else `core-models` beside `build.zig`. Ends the build where nothing stands there.
pub fn compilerOf(b: *Build, asked: ?[]const u8) []const u8 {
    // Whether it stands there; a file that does not cannot be waited for by its name.
    if (asked == null) b.dependOnDirectoryContents(b.path("."));
    const place = asked orelse b.root.joinString(b.allocator, beside) catch @panic("OOM");
    const found = std.Io.Dir.cwd().statFile(b.graph.io, place, .{}) catch null;
    if (found == null or found.?.kind == .directory) std.process.fatal(
        \\no model compiler at '{s}'
        \\  It makes the production models from models/*.va: VerA, https://github.com/Scouren/VerA, at the commit that flake.nix names.
        \\  With Nix: nix build .#core-models -o core-models, or work in `nix develop`, which has linked it.
        \\  Without: build it by its README, then ln -s <its program> core-models, beside build.zig; or name it with -Dcore-models=<its program>.
    , .{place});
    return place;
}

/// Makes the models `choice` names, `default`, `all` (every model but
/// the `unjudged`) or a comma list of names, with `compiler`, and declares the
/// library. Panics, naming it, on a name that is no model.
pub fn add(b: *Build, target: Build.ResolvedTarget, choice: []const u8, compiler: []const u8) Production {
    const catalog = discover(b);
    for (properties.rows) |row| {
        for (catalog) |model| {
            if (std.mem.eql(u8, model.name, row.name)) break;
        } else std.debug.panic("build/properties.zig names '{s}', which is no model of models/", .{row.name});
    }
    const library = b.addLibrary(.{
        .name = "vera_models",
        .linkage = .static,
        .root_module = b.createModule(.{ .root_source_file = b.addWriteFiles().add("models.zig", ""), .target = target, .optimize = .fast }),
    });
    var names: std.ArrayList(u8) = .empty;
    var kernels: std.ArrayList(u8) = .empty;
    var on_card: std.ArrayList(u8) = .empty;
    var images: std.ArrayList(Image) = .empty;
    const models = choose(b, catalog, choice);
    names.appendSlice(b.allocator, "pub const names = [_][:0]const u8{") catch @panic("OOM");
    for (models, 0..) |model, index| {
        names.print(b.allocator, " \"{s}\",", .{model.name}) catch @panic("OOM");
        const text = written(b, compiler, model, .device);
        if (index == 0) library.step.dependOn(&versionCheck(b, text).step);
        archive(library, text);
        archive(library, written(b, compiler, model, .values));
    }
    for (shapes.all) |shape| for (models) |model| {
        if (!std.mem.eql(u8, shape.model, model.name)) continue;
        kernels.print(b.allocator, " .{{ .name = \"{s}\", .model = \"{s}\" }},", .{ shape.name, model.name }) catch @panic("OOM");
        archive(library, written(b, compiler, model, .{ .kernel = shape }));
        if (!shape.on_card) continue;
        on_card.print(b.allocator, " \"{s}\",", .{shape.name}) catch @panic("OOM");
        images.append(b.allocator, .{ .name = shape.name, .model = model.name, .nvptx = written(b, compiler, model, .{ .nvptx = shape }), .amdgcn = written(b, compiler, model, .{ .amdgcn = shape }), .names = undefined }) catch @panic("OOM");
    };
    if (images.items.len > 0) {
        const check = imageCheck(b, target, library, images.items);
        for (images.items) |*image| {
            const run = b.addRunArtifact(check);
            run.addArg(image.name);
            image.names = run.captureStdOut(.{ .basename = "names.zig" });
        }
    }
    for ([_][]const u8{ kernel_names, kernels.items, on_card_names, on_card.items, " };\n" }) |part| names.appendSlice(b.allocator, part) catch @panic("OOM");
    return .{ .names = b.addWriteFiles().add("production.zig", names.items), .library = library, .images = images.items };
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

/// Archives the object of the LLVM IR in `text`.
fn archive(library: *Build.Step.Compile, text: Build.LazyPath) void {
    library.root_module.addCSourceFile(.{ .file = text, .flags = &.{ "-O3", "-Wno-override-module" } });
}

/// Ends the build with a sentence where the compiler's `text` is of another version of the interface than the core reads: a linker would name each symbol it misses.
fn versionCheck(b: *Build, text: Build.LazyPath) *Build.Step.Run {
    const check = b.addSystemCommand(&.{
        "sh", "-c",
        b.fmt(
            \\version=$(sed -n 's/^@vera_v\([0-9]*\)_.*__layout = .*/\1/p' "$1")
            \\[ "$version" = {d} ] || {{ echo "the model compiler, core-models, writes version $version of the interface to models and this core reads {d}: take the one that flake.nix names, nix build .#core-models -o core-models" >&2; exit 1; }}
        , .{ version, version }),
        "sh",
    });
    check.addFileArg(text);
    check.expectExitCode(0);
    return check;
}

/// The program that holds each of `images` against its kernel in `library`. It has the texts as this machine's functions, a thread's
/// place asked of the program and AMD's under a name of its own, and runs where the build does.
// ponytail: a build for another machine fails at this run; judge there with this machine's library if anybody needs it.
fn imageCheck(b: *Build, target: Build.ResolvedTarget, library: *Build.Step.Compile, images: []const Image) *Build.Step.Compile {
    const abi = b.createModule(.{ .root_source_file = b.path("src/device/model/abi.zig"), .target = target, .optimize = .fast });
    const module = b.createModule(.{ .root_source_file = b.path("build/image_check.zig"), .target = target, .optimize = .debug, .link_libc = true, .imports = &.{.{ .name = "model_abi", .module = abi }} });
    var list: std.ArrayList(u8) = .empty;
    list.appendSlice(b.allocator, "pub const images = [_]struct { kernel: []const u8, model: []const u8, amdgcn: bool }{") catch @panic("OOM");
    for (images) |image| {
        for ([_]Build.LazyPath{ image.nvptx, image.amdgcn }, [_][]const u8{ "", "_amdgcn" }) |text, end| {
            list.print(b.allocator, " .{{ .kernel = \"{s}\", .model = \"{s}\", .amdgcn = {} }},", .{ image.name, image.model, end.len > 0 }) catch @panic("OOM");
            const here = b.addSystemCommand(&.{ "sed", "-e", "/^target /d", "-e", "s/ addrspace(1)//g", "-e", "s/ byval([^)]*)//", "-e", "s/@llvm\\.\\(nvvm\\.read\\.ptx\\.sreg\\.tid\\|amdgcn\\.workitem\\.id\\)\\.x/@card_thread/", "-e", "s/@llvm\\.\\(nvvm\\.read\\.ptx\\.sreg\\.ctaid\\|amdgcn\\.workgroup\\.id\\)\\.x/@card_group/", "-e" });
            here.addArg(b.fmt("s/ \\(ptx\\|amdgpu\\)_kernel void @\\([a-z0-9_]*\\)(/ void @\\2{s}(/", .{end}));
            here.addFileArg(text);
            module.addCSourceFile(.{ .file = here.captureStdOut(.{ .basename = b.fmt("{s}_window{s}.ll", .{ image.name, end }) }), .flags = &.{ "-O0", "-Wno-override-module" } });
        }
    }
    list.appendSlice(b.allocator, " };\n") catch @panic("OOM");
    module.addAnonymousImport("images", .{ .root_source_file = b.addWriteFiles().add("images.zig", list.items) });
    module.linkLibrary(library);
    return b.addExecutable(.{ .name = "image-check", .root_module = module });
}

/// Every model of `models/`, sorted by name: each `.va` file, by its own
/// name or the one `renamed` gives it, and each variant. Declares the directory
/// as a configure input.
fn discover(b: *Build) []const Model {
    const io = b.graph.io;
    b.dependOnDirectoryContents(b.path("models"));
    var directory = b.root.openDir(io, "models", .{ .iterate = true }) catch @panic("models/ missing");
    defer directory.close(io);
    var found: std.ArrayList(Model) = .empty;
    var iterator = directory.iterate();
    while (iterator.next(io) catch @panic("models/ iterate failed")) |entry| {
        if (entry.kind != .file or !std.mem.eql(u8, std.fs.path.extension(entry.name), ".va")) continue;
        const name = for (renamed) |release| {
            if (std.mem.eql(u8, release.file, entry.name)) break release.name;
        } else b.dupe(std.fs.path.stem(entry.name));
        found.append(b.allocator, .{ .name = name, .source = b.path(b.fmt("models/{s}", .{entry.name})) }) catch @panic("OOM");
    }
    for (variants) |variant| found.append(b.allocator, .{ .name = variant.name, .source = b.path(b.fmt("models/{s}", .{variant.base})), .define = variant.define }) catch @panic("OOM");
    for (unjudged[unjudged.len - 4 ..]) |name| found.append(b.allocator, .{ .name = name, .source = b.path(b.fmt("tests/models/{s}.va", .{name})) }) catch @panic("OOM");
    std.mem.sort(Model, found.items, {}, struct {
        fn lessThan(_: void, a: Model, c: Model) bool {
            return std.mem.lessThan(u8, a.name, c.name);
        }
    }.lessThan);
    return found.items;
}

/// The models of `catalog` that `choice` names, sorted by name.
fn choose(b: *Build, catalog: []const Model, choice: []const u8) []const Model {
    var names: std.ArrayList([]const u8) = .empty;
    if (std.mem.eql(u8, choice, "all")) {
        for (catalog) |model| {
            for (unjudged) |name| {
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

/// The LLVM IR of `text` for `model`: a run of `compiler`, made again when the program, the source, a file it includes or the shape changes.
fn written(b: *Build, compiler: []const u8, model: Model, text: Text) Build.LazyPath {
    const run = Build.Step.Run.create(b, b.fmt("model {s}", .{model.name}));
    run.addFileArg(.{ .cwd_relative = compiler });
    run.addArgs(&.{ "-w", "--emit=core" });
    const name = switch (text) {
        .device => b.fmt("{s}.ll", .{model.name}),
        .values => b.fmt("{s}_values.ll", .{model.name}),
        .kernel => |shape| b.fmt("{s}.ll", .{shape.name}),
        .nvptx => |shape| b.fmt("{s}_window.ll", .{shape.name}),
        .amdgcn => |shape| b.fmt("{s}_window_amdgcn.ll", .{shape.name}),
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
    const output = run.addOutputFileArg(name);
    run.addFileArg(model.source);
    return output;
}
