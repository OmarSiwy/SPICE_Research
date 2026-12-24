//! The card shapes the build makes straight-line kernels of: per shape its
//! model, its cards with their geometry, the terminal the others'
//! potentials are taken against, and its tier; and the step that runs the
//! device's own set-up code on those cards and writes the shape file
//! (`src/vera/shape.zig`). A card is offered to its model's kernels in the
//! order of `all`: first those that also fold the card's zeros and ones
//! (`units`), then those that serve every card with the same flags. A card
//! none admits keeps VerA's evaluation.
//! Cites: docs/DECISIONS.md VK1 to VK3.
//!
//! Contents:
//! - `pub const Shape = struct`
//! - `pub const all`: every shape, in the order a card is offered to them.
//! - `pub fn cardsModule(b: *Build, shape: Shape) *Build.Module`: the shape as the module `src/vera/` reads.
//! - `pub fn file(b: *Build, vera: *Build.Dependency, shape: Shape, cards: *Build.Module, device: Build.LazyPath) Build.LazyPath`

const std = @import("std");
const Build = std.Build;

/// One shape: the kernel's name (a Zig identifier), what it is made of, and its tier.
pub const Shape = struct {
    name: []const u8,
    model: []const u8,
    reference: []const u8,
    /// Whether card values that are 0, 1 or -1 on every card are folded.
    units: bool,
    cards: []const Card,

    /// A card: its ZON file (`bench/cards`, `models/cards`; none for the
    /// model's defaults) and what the shape adds, as `.{ .name, .value }` text.
    const Card = struct { path: ?[]const u8 = null, parameters: []const u8 };
};

/// Every shape, in the order a card is offered to them.
pub const all = [_]Shape{
    .{ .name = "bsim4va_bench", .model = "bsim4va", .reference = "s", .units = true, .cards = &bench },
    .{ .name = "bsim4va_bare", .model = "bsim4va", .reference = "s", .units = true, .cards = &bare },
    .{ .name = "bsim4va_ptm45", .model = "bsim4va", .reference = "s", .units = true, .cards = &ptm45 },
    .{ .name = "bsim4va_ends_flags", .model = "bsim4va", .reference = "s", .units = false, .cards = &ends },
    .{ .name = "bsim4va_bench_flags", .model = "bsim4va", .reference = "s", .units = false, .cards = &bench },
    .{ .name = "bsim4va_bare_flags", .model = "bsim4va", .reference = "s", .units = false, .cards = &bare },
    .{ .name = "bsim4va_ptm45_flags", .model = "bsim4va", .reference = "s", .units = false, .cards = &ptm45 },
    .{ .name = "psp103_n", .model = "psp103", .reference = "S", .units = false, .cards = &psp_n },
    .{ .name = "psp103_p", .model = "psp103", .reference = "S", .units = false, .cards = &psp_p },
    .{ .name = "gummel_poon_npn", .model = "gummel_poon", .reference = "e", .units = false, .cards = &npn },
};

/// The round-4 bench cards with their junctions, as the decks give them:
/// no gate leakage, no parasitic resistance.
const bench = [_]Shape.Card{
    .{ .path = "bench/cards/bsim4_nch.zon", .parameters = mos("0.4e-6", "0.1e-6", junctions("0.1e-12", "1.3e-6")) },
    .{ .path = "bench/cards/bsim4_pch.zon", .parameters = mos("0.8e-6", "0.1e-6", junctions("0.2e-12", "2.1e-6")) },
};
/// The bench cards with a square of resistive diffusion at each end: a drain and a source node inside.
const ends = [_]Shape.Card{
    .{ .path = "bench/cards/bsim4_nch.zon", .parameters = mos("0.4e-6", "0.1e-6", junctions("0.1e-12", "1.3e-6") ++ resistive) },
    .{ .path = "bench/cards/bsim4_pch.zon", .parameters = mos("0.8e-6", "0.1e-6", junctions("0.2e-12", "2.1e-6") ++ resistive) },
};
const resistive = " .{ .name = \"rdsmod\", .value = 1 }, .{ .name = \"rsh\", .value = 5 }, .{ .name = \"nrd\", .value = 1 }, .{ .name = \"nrs\", .value = 1 },";
/// The same cards with no junction area: `eval` skips both diodes, so it is another shape.
const bare = [_]Shape.Card{
    .{ .path = "bench/cards/bsim4_nch.zon", .parameters = mos("0.4e-6", "0.1e-6", "") },
    .{ .path = "bench/cards/bsim4_pch.zon", .parameters = mos("0.8e-6", "0.1e-6", "") },
};
/// PTM 45 nm HP: gate leakage, gate and body resistance, junctions.
const ptm45 = [_]Shape.Card{
    .{ .path = "models/cards/ptm45hp_nmos.zon", .parameters = mos("0.1e-6", "45e-9", junctions("0.0105e-12", "0.41e-6")) },
    .{ .path = "models/cards/ptm45hp_pmos.zon", .parameters = mos("0.2e-6", "45e-9", junctions("0.021e-12", "0.61e-6")) },
};
/// PSP103's defaults with gates that overlap the junctions, as every card fitted to a transistor has them: the one
/// parameter that parts the default card's decisions from a kit's. A shape a polarity: its body branches on `TYPE`.
const psp_n = [_]Shape.Card{.{ .parameters = mos("1e-6", "0.1e-6", ".{ .name = \"type\", .value = 1 }, .{ .name = \"lov\", .value = 1e-8 },") }};
const psp_p = [_]Shape.Card{.{ .parameters = mos("1e-6", "0.1e-6", ".{ .name = \"type\", .value = -1 }, .{ .name = \"lov\", .value = 1e-8 },") }};
/// A vertical npn with its three resistances: an ECL gate's card and one of MCNC's, with leakages and a base resistance that falls.
const npn = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"type\", .value = 1 }, .{ .name = \"is\", .value = 1e-17 }, .{ .name = \"bf\", .value = 100 }, .{ .name = \"vaf\", .value = 40 }, .{ .name = \"ikf\", .value = 0.005 }, .{ .name = \"rb\", .value = 120 }, .{ .name = \"rc\", .value = 40 }, .{ .name = \"re\", .value = 8 }, .{ .name = \"cje\", .value = 3e-14 }, .{ .name = \"cjc\", .value = 2e-14 }, .{ .name = \"cjs\", .value = 4e-14 }, .{ .name = \"tf\", .value = 1e-11 }," },
    .{ .parameters = ".{ .name = \"type\", .value = 1 }, .{ .name = \"is\", .value = 5.33e-17 }, .{ .name = \"bf\", .value = 235.9 }, .{ .name = \"br\", .value = 0.3272 }, .{ .name = \"vaf\", .value = 632.9 }, .{ .name = \"var\", .value = 2.473 }, .{ .name = \"ikf\", .value = 0.01086 }, .{ .name = \"ikr\", .value = 0.001388 }, .{ .name = \"ise\", .value = 1.567e-18 }, .{ .name = \"isc\", .value = 1.06e-15 }, .{ .name = \"nf\", .value = 0.9724 }, .{ .name = \"nr\", .value = 0.9916 }, .{ .name = \"ne\", .value = 1.046 }, .{ .name = \"nc\", .value = 0.9955 }, .{ .name = \"rb\", .value = 182.2 }, .{ .name = \"rbm\", .value = 1e-5 }, .{ .name = \"rc\", .value = 207.6 }, .{ .name = \"re\", .value = 1.876 }, .{ .name = \"cje\", .value = 1.006e-12 }, .{ .name = \"pe\", .value = 0.4938 }, .{ .name = \"mje\", .value = 0.1034 }, .{ .name = \"cjc\", .value = 7.867e-13 }, .{ .name = \"pc\", .value = 0.3367 }, .{ .name = \"mjc\", .value = 0.1233 }, .{ .name = \"cjs\", .value = 2.488e-12 }, .{ .name = \"ps\", .value = 0.2636 }, .{ .name = \"tf\", .value = 1.5e-10 }, .{ .name = \"tr\", .value = 1.5e-9 }," },
};

/// The shape as Zig: `units`, `reference` and `cards`, each card its
/// file's `parameters` and the `geometry` the shape adds.
pub fn cardsModule(b: *Build, shape: Shape) *Build.Module {
    const written = b.addWriteFiles();
    var source: std.ArrayList(u8) = .empty;
    source.print(b.allocator, "//! Generated by build/shapes.zig: shape `{s}`.\n\npub const units = {};\npub const reference = \"{s}\";\npub const cards = .{{\n", .{ shape.name, shape.units, shape.reference }) catch @panic("OOM");
    for (shape.cards, 0..) |card, index| {
        const from = if (card.path) |path| given: {
            const name = b.fmt("card{d}.zon", .{index});
            _ = written.addCopyFile(b.path(path), name);
            break :given b.fmt("@import(\"{s}\").parameters", .{name});
        } else ".{}";
        source.print(b.allocator, "    .{{ .parameters = {s}, .geometry = .{{ {s} }} }},\n", .{ from, card.parameters }) catch @panic("OOM");
    }
    source.appendSlice(b.allocator, "};\n") catch @panic("OOM");
    return b.createModule(.{ .root_source_file = written.add("shape.zig", source.items) });
}

/// The shape file of `shape`, whose module is `cards`: one run, on the
/// build host, of the set-up code of the model's generated `device` on them.
pub fn file(b: *Build, vera: *Build.Dependency, shape: Shape, cards: *Build.Module, device: Build.LazyPath) Build.LazyPath {
    const host = b.graph.host;
    const contract = b.createModule(.{ .root_source_file = vera.path("lib/contract.zig"), .target = host, .optimize = .debug });
    const abi = b.createModule(.{ .root_source_file = b.path("src/vera/abi.zig"), .target = host, .optimize = .debug });
    const dump = b.addExecutable(.{
        .name = b.fmt("shape_{s}", .{shape.name}),
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/vera/shape.zig"),
            .target = host,
            .optimize = .debug,
            .imports = &.{
                .{ .name = "contract", .module = contract },
                .{ .name = "vera_abi", .module = abi },
                .{ .name = "shape", .module = cards },
                .{ .name = "generated", .module = b.createModule(.{
                    .root_source_file = device,
                    .target = host,
                    .optimize = .debug,
                    .imports = &.{.{ .name = "contract", .module = contract }},
                }) },
            },
        }),
    });
    return b.addRunArtifact(dump).captureStdOut(.{ .basename = b.fmt("{s}.shape", .{shape.name}) });
}

// ---- private ----

/// `more` parameters, then a channel's `width` and `length` in metres, as ZON text.
fn mos(comptime width: []const u8, comptime length: []const u8, comptime more: []const u8) []const u8 {
    return more ++ " .{ .name = \"w\", .value = " ++ width ++ " }, .{ .name = \"l\", .value = " ++ length ++ " }";
}

/// A drain and a source of `area` square metres and `perimeter` metres, as ZON text.
fn junctions(comptime area: []const u8, comptime perimeter: []const u8) []const u8 {
    comptime var text: []const u8 = "";
    inline for (.{ "ad", "as" }) |name| text = text ++ ".{ .name = \"" ++ name ++ "\", .value = " ++ area ++ " }, ";
    inline for (.{ "pd", "ps" }) |name| text = text ++ ".{ .name = \"" ++ name ++ "\", .value = " ++ perimeter ++ " }, ";
    return text;
}
