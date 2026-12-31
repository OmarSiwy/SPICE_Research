//! The card shapes the build makes straight-line kernels of: per shape its
//! model, its cards with their geometry, the terminal the others'
//! potentials are taken against, and its tier; and the step that runs the
//! device's own set-up code on those cards and writes the shape file
//! (`src/device/vera/shape.zig`). A card is offered to its model's kernels in the
//! order of `all`: first those that also fold the card's zeros and ones
//! (`units`), then those that serve every card with the same flags. A card
//! none admits keeps VerA's evaluation.
//! Cites: docs/DECISIONS.md VK1 to VK3.
//!
//! Contents:
//! - `pub const Shape = struct`
//! - `pub const all`: every shape, in the order a card is offered to them.
//! - `pub fn textOf(b: *Build, shape: Shape) Build.LazyPath`: the shape as another compiler reads it.
//! - `pub fn cardsModule(b: *Build, shape: Shape) *Build.Module`: the shape as the module `src/device/vera/` reads.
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
    /// Whose kernel is also compiled for a card (`src/device/vera/window.zig`), a device without a node inside: everybody's, or another compiler's alone, whose
    /// images are written in a second where VerA's would move every build (docs/DECISIONS.md ML17).
    on_card: enum { no, texts, every } = .no,

    /// A card: its ZON file (`bench/cards`, `models/cards`; none for the
    /// model's defaults) and what the shape adds, as `.{ .name, .value }` text.
    const Card = struct { path: ?[]const u8 = null, parameters: []const u8 };
};

/// Every shape, in the order a card is offered to them.
pub const all = [_]Shape{
    .{ .name = "bsim4va_bench", .model = "bsim4va", .reference = "s", .units = true, .cards = &bench, .on_card = .every },
    .{ .name = "bsim4va_bare", .model = "bsim4va", .reference = "s", .units = true, .cards = &bare, .on_card = .every },
    .{ .name = "bsim4va_ptm45", .model = "bsim4va", .reference = "s", .units = true, .cards = &ptm45 },
    .{ .name = "bsim4va_sky130_n", .model = "bsim4va", .reference = "s", .units = true, .cards = &sky130_n },
    .{ .name = "bsim4va_sky130_p", .model = "bsim4va", .reference = "s", .units = true, .cards = &sky130_p },
    .{ .name = "bsim4va_sky130_n_ends", .model = "bsim4va", .reference = "s", .units = true, .cards = &sky130_n_ends },
    .{ .name = "bsim4va_sky130_p_ends", .model = "bsim4va", .reference = "s", .units = true, .cards = &sky130_p_ends },
    .{ .name = "bsim4va_ends_flags", .model = "bsim4va", .reference = "s", .units = false, .cards = &ends },
    .{ .name = "bsim4va_sky130_n_flags", .model = "bsim4va", .reference = "s", .units = false, .cards = &sky130_n },
    .{ .name = "bsim4va_sky130_p_flags", .model = "bsim4va", .reference = "s", .units = false, .cards = &sky130_p },
    .{ .name = "bsim4va_sky130_n_ends_flags", .model = "bsim4va", .reference = "s", .units = false, .cards = &sky130_n_ends },
    .{ .name = "bsim4va_sky130_p_ends_flags", .model = "bsim4va", .reference = "s", .units = false, .cards = &sky130_p_ends },
    .{ .name = "bsim4va_bench_flags", .model = "bsim4va", .reference = "s", .units = false, .cards = &bench, .on_card = .every },
    .{ .name = "bsim4va_bare_flags", .model = "bsim4va", .reference = "s", .units = false, .cards = &bare, .on_card = .every },
    .{ .name = "bsim4va_ptm45_flags", .model = "bsim4va", .reference = "s", .units = false, .cards = &ptm45 },
    .{ .name = "psp103_n", .model = "psp103", .reference = "S", .units = false, .cards = &psp_n },
    .{ .name = "psp103_p", .model = "psp103", .reference = "S", .units = false, .cards = &psp_p },
    .{ .name = "bsimcmg_asap7_n", .model = "bsimcmg", .reference = "s", .units = true, .cards = &asap7_n, .on_card = .every },
    .{ .name = "bsimcmg_asap7_n_cold", .model = "bsimcmg", .reference = "s", .units = true, .cards = &asap7_n_cold, .on_card = .every },
    .{ .name = "bsimcmg_asap7_n_nominal", .model = "bsimcmg", .reference = "s", .units = true, .cards = &asap7_n_nominal, .on_card = .every },
    .{ .name = "bsimcmg_asap7_p", .model = "bsimcmg", .reference = "s", .units = true, .cards = &asap7_p, .on_card = .every },
    .{ .name = "bsimcmg_asap7_p_long", .model = "bsimcmg", .reference = "s", .units = true, .cards = &asap7_p_long, .on_card = .every },
    .{ .name = "bsimcmg_asap7_n_flags", .model = "bsimcmg", .reference = "s", .units = false, .cards = &asap7_n, .on_card = .every },
    .{ .name = "bsimcmg_asap7_n_cold_flags", .model = "bsimcmg", .reference = "s", .units = false, .cards = &asap7_n_cold, .on_card = .every },
    .{ .name = "bsimcmg_asap7_n_nominal_flags", .model = "bsimcmg", .reference = "s", .units = false, .cards = &asap7_n_nominal, .on_card = .every },
    .{ .name = "bsimcmg_asap7_p_flags", .model = "bsimcmg", .reference = "s", .units = false, .cards = &asap7_p, .on_card = .every },
    .{ .name = "bsimcmg_asap7_p_long_flags", .model = "bsimcmg", .reference = "s", .units = false, .cards = &asap7_p_long, .on_card = .every },
    .{ .name = "diode_plain", .model = "diode", .reference = "c", .units = false, .cards = &diode_plain },
    .{ .name = "diode_stored", .model = "diode", .reference = "c", .units = false, .cards = &diode_stored },
    .{ .name = "diode_bare", .model = "diode", .reference = "c", .units = false, .cards = &diode_bare, .on_card = .texts },
    .{ .name = "diode_zener", .model = "diode", .reference = "c", .units = false, .cards = &diode_zener },
    .{ .name = "diode_power", .model = "diode", .reference = "c", .units = false, .cards = &diode_power },
    .{ .name = "mos1_oxide", .model = "mos1", .reference = "s", .units = false, .cards = &mos1_oxide },
    .{ .name = "mos2_ends", .model = "mos2", .reference = "s", .units = false, .cards = &mos2_ends },
    .{ .name = "mos2_sharp", .model = "mos2", .reference = "s", .units = false, .cards = &mos2_sharp },
    .{ .name = "mos3_ends", .model = "mos3", .reference = "s", .units = false, .cards = &mos3_ends },
    .{ .name = "mos3_bare", .model = "mos3", .reference = "s", .units = false, .cards = &mos3_bare },
    .{ .name = "mos2_square", .model = "mos2", .reference = "s", .units = false, .cards = &mos2_square },
    .{ .name = "mos2_series", .model = "mos2", .reference = "s", .units = false, .cards = &mos2_series },
    .{ .name = "mos3_plain", .model = "mos3", .reference = "s", .units = false, .cards = &mos3_plain },
    .{ .name = "b3soidd_n", .model = "b3soidd", .reference = "s", .units = false, .cards = &soidd_n },
    .{ .name = "b3soidd_p", .model = "b3soidd", .reference = "s", .units = false, .cards = &soidd_p },
    .{ .name = "gummel_poon_npn_plain", .model = "gummel_poon", .reference = "e", .units = true, .cards = &npn_plain },
    .{ .name = "gummel_poon_npn", .model = "gummel_poon", .reference = "e", .units = false, .cards = &npn },
    .{ .name = "gummel_poon_npn_graded", .model = "gummel_poon", .reference = "e", .units = false, .cards = &npn_graded },
    .{ .name = "gummel_poon_pnp_graded", .model = "gummel_poon", .reference = "e", .units = false, .cards = &pnp_graded },
    .{ .name = "gummel_poon_npn_flat", .model = "gummel_poon", .reference = "e", .units = false, .cards = &npn_flat },
    .{ .name = "gummel_poon_npn_base", .model = "gummel_poon", .reference = "e", .units = false, .cards = &npn_base },
    .{ .name = "gummel_poon_npn_bare", .model = "gummel_poon", .reference = "e", .units = false, .cards = &npn_bare, .on_card = .texts },
    .{ .name = "gummel_poon_pnp_bare", .model = "gummel_poon", .reference = "e", .units = false, .cards = &pnp_bare, .on_card = .texts },
};

const Parameter = struct { name: []const u8, value: f64 };

/// What the simulator says of itself where the shape does not, the first lines of a card: by `$`, for a card may have a `tnom` of its own.
const simulator = [_]Parameter{ .{ .name = "$gmin", .value = 1e-12 }, .{ .name = "$temperature", .value = 300.15 }, .{ .name = "$tnom", .value = 27 }, .{ .name = "$reltol", .value = 1e-3 } };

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
/// SkyWater's 130 nm process, the kit's own cards: a body network (`rbodymod`), so three nodes inside, a depleted gate;
/// the p card also leaks at its drain (`agidl`). `tnoimod = 0`: at 1 the model keeps a drain and a source node for the
/// channel's noise, which ngspice makes only where a noise analysis is asked for, and so should who builds the circuit.
const sky130_n = [_]Shape.Card{.{ .path = "models/cards/sky130_nfet_01v8.zon", .parameters = mos("1e-6", "0.15e-6", junctions("0.265e-12", "2.53e-6") ++ squares("0")) }};
const sky130_p = [_]Shape.Card{.{ .path = "models/cards/sky130_pfet_01v8.zon", .parameters = mos("2e-6", "0.15e-6", junctions("0.53e-12", "4.53e-6") ++ squares("0")) }};
const sky130_n_ends = [_]Shape.Card{.{ .path = "models/cards/sky130_nfet_01v8.zon", .parameters = mos("1e-6", "0.15e-6", junctions("0.29e-12", "2.58e-6") ++ squares("0.29")) }};
const sky130_p_ends = [_]Shape.Card{.{ .path = "models/cards/sky130_pfet_01v8.zon", .parameters = mos("2e-6", "0.15e-6", junctions("0.58e-12", "4.58e-6") ++ squares("0.145")) }};
/// PTM 45 nm HP: gate leakage, gate and body resistance, junctions.
const ptm45 = [_]Shape.Card{
    .{ .path = "models/cards/ptm45hp_nmos.zon", .parameters = mos("0.1e-6", "45e-9", junctions("0.0105e-12", "0.41e-6")) },
    .{ .path = "models/cards/ptm45hp_pmos.zon", .parameters = mos("0.2e-6", "45e-9", junctions("0.021e-12", "0.61e-6")) },
};
/// PSP103's defaults with gates that overlap the junctions, as every card fitted to a transistor has them: the one
/// parameter that parts the default card's decisions from a kit's. A shape a polarity: its body branches on `TYPE`.
const psp_n = [_]Shape.Card{.{ .parameters = mos("1e-6", "0.1e-6", ".{ .name = \"type\", .value = 1 }, .{ .name = \"lov\", .value = 1e-8 },") }};
const psp_p = [_]Shape.Card{.{ .parameters = mos("1e-6", "0.1e-6", ".{ .name = \"type\", .value = -1 }, .{ .name = \"lov\", .value = 1e-8 },") }};
/// ASAP7's 7 nm FinFETs (`tests/fixtures/frontend/asap7_rvt.pm`), three fins of 20 nm: no resistance outside the channel,
/// no self-heating, so nothing inside and four terminals. The kit's eight cards share these flags. An n card's `ucs` is an
/// exponent that is 1 at the 25 degrees it was fitted at, and falls through 1 there; a p channel's short-channel term
/// ends between 20 and 24 nm. So three shapes and two serve the kit at any temperature, up to 100 nm and more. The second card of each keeps
/// from folding what is 0 or 1 by chance: a factor that rounds to 1 on most cards, and the numbers that mismatch moves.
const asap7_n = asap7("n", "20e-9", .{ "300.15", "300.15" });
const asap7_n_cold = asap7("n", "20e-9", .{ "273.15", "258.15" });
const asap7_n_nominal = asap7("n", "20e-9", .{ "298.15", "298.15" });
const asap7_p = asap7("p", "20e-9", .{ "300.15", "348.15" });
const asap7_p_long = asap7("p", "30e-9", .{ "300.15", "348.15" });
/// A vertical npn with its three resistances: an ECL gate's card and one of MCNC's, with leakages and a base resistance that falls.
const npn = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"type\", .value = 1 }, .{ .name = \"is\", .value = 1e-17 }, .{ .name = \"bf\", .value = 100 }, .{ .name = \"vaf\", .value = 40 }, .{ .name = \"ikf\", .value = 0.005 }, .{ .name = \"rb\", .value = 120 }, .{ .name = \"rc\", .value = 40 }, .{ .name = \"re\", .value = 8 }, .{ .name = \"cje\", .value = 3e-14 }, .{ .name = \"cjc\", .value = 2e-14 }, .{ .name = \"cjs\", .value = 4e-14 }, .{ .name = \"tf\", .value = 1e-11 }," },
    .{ .parameters = ".{ .name = \"type\", .value = 1 }, .{ .name = \"is\", .value = 5.33e-17 }, .{ .name = \"bf\", .value = 235.9 }, .{ .name = \"br\", .value = 0.3272 }, .{ .name = \"vaf\", .value = 632.9 }, .{ .name = \"var\", .value = 2.473 }, .{ .name = \"ikf\", .value = 0.01086 }, .{ .name = \"ikr\", .value = 0.001388 }, .{ .name = \"ise\", .value = 1.567e-18 }, .{ .name = \"isc\", .value = 1.06e-15 }, .{ .name = \"nf\", .value = 0.9724 }, .{ .name = \"nr\", .value = 0.9916 }, .{ .name = \"ne\", .value = 1.046 }, .{ .name = \"nc\", .value = 0.9955 }, .{ .name = \"rb\", .value = 182.2 }, .{ .name = \"rbm\", .value = 1e-5 }, .{ .name = \"rc\", .value = 207.6 }, .{ .name = \"re\", .value = 1.876 }, .{ .name = \"cje\", .value = 1.006e-12 }, .{ .name = \"pe\", .value = 0.4938 }, .{ .name = \"mje\", .value = 0.1034 }, .{ .name = \"cjc\", .value = 7.867e-13 }, .{ .name = \"pc\", .value = 0.3367 }, .{ .name = \"mjc\", .value = 0.1233 }, .{ .name = \"cjs\", .value = 2.488e-12 }, .{ .name = \"ps\", .value = 0.2636 }, .{ .name = \"tf\", .value = 1.5e-10 }, .{ .name = \"tr\", .value = 1.5e-9 }," },
};
/// A vertical npn as most decks write one: three resistances, no leakage, ideal slopes, an ungraded substrate.
const npn_plain = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"type\", .value = 1 }, .{ .name = \"is\", .value = 1e-17 }, .{ .name = \"bf\", .value = 100 }, .{ .name = \"vaf\", .value = 40 }, .{ .name = \"ikf\", .value = 0.005 }, .{ .name = \"rb\", .value = 120 }, .{ .name = \"rc\", .value = 40 }, .{ .name = \"re\", .value = 8 }, .{ .name = \"cje\", .value = 3e-14 }, .{ .name = \"cjc\", .value = 2e-14 }, .{ .name = \"cjs\", .value = 4e-14 }, .{ .name = \"tf\", .value = 1e-11 }, .{ .name = \"tr\", .value = 1e-9 }," },
    .{ .parameters = ".{ .name = \"type\", .value = 1 }, .{ .name = \"is\", .value = 5e-17 }, .{ .name = \"bf\", .value = 80 }, .{ .name = \"vaf\", .value = 60 }, .{ .name = \"ikf\", .value = 0.02 }, .{ .name = \"rb\", .value = 200 }, .{ .name = \"rc\", .value = 50 }, .{ .name = \"re\", .value = 5 }, .{ .name = \"cje\", .value = 4e-14 }, .{ .name = \"cjc\", .value = 3e-14 }, .{ .name = \"cjs\", .value = 1e-14 }, .{ .name = \"tf\", .value = 5e-11 }, .{ .name = \"tr\", .value = 2e-9 }," },
};
/// The same with a graded substrate junction: MCNC's and most kits' cards.
const npn_graded = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"type\", .value = 1 }, .{ .name = \"is\", .value = 5.33e-17 }, .{ .name = \"bf\", .value = 235.9 }, .{ .name = \"br\", .value = 0.3272 }, .{ .name = \"vaf\", .value = 632.9 }, .{ .name = \"var\", .value = 2.473 }, .{ .name = \"ikf\", .value = 0.01086 }, .{ .name = \"ikr\", .value = 0.001388 }, .{ .name = \"ise\", .value = 1.567e-18 }, .{ .name = \"isc\", .value = 1.06e-15 }, .{ .name = \"nf\", .value = 0.9724 }, .{ .name = \"nr\", .value = 0.9916 }, .{ .name = \"ne\", .value = 1.046 }, .{ .name = \"nc\", .value = 0.9955 }, .{ .name = \"rb\", .value = 182.2 }, .{ .name = \"rbm\", .value = 1e-5 }, .{ .name = \"rc\", .value = 207.6 }, .{ .name = \"re\", .value = 1.876 }, .{ .name = \"cje\", .value = 1.006e-12 }, .{ .name = \"pe\", .value = 0.4938 }, .{ .name = \"mje\", .value = 0.1034 }, .{ .name = \"cjc\", .value = 7.867e-13 }, .{ .name = \"pc\", .value = 0.3367 }, .{ .name = \"mjc\", .value = 0.1233 }, .{ .name = \"cjs\", .value = 2.488e-12 }, .{ .name = \"ps\", .value = 0.2636 }, .{ .name = \"mjs\", .value = 0.1262 }, .{ .name = \"tf\", .value = 1.5e-10 }, .{ .name = \"tr\", .value = 1.5e-9 }," },
};
/// A lateral pnp of the same process.
const pnp_graded = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"type\", .value = -1 }, .{ .name = \"is\", .value = 7.278e-16 }, .{ .name = \"bf\", .value = 4284 }, .{ .name = \"br\", .value = 25990 }, .{ .name = \"vaf\", .value = 22.13 }, .{ .name = \"var\", .value = 18.09 }, .{ .name = \"ikf\", .value = 2.982e-5 }, .{ .name = \"ikr\", .value = 1.28e-5 }, .{ .name = \"ise\", .value = 4.379e-16 }, .{ .name = \"isc\", .value = 1.709e-14 }, .{ .name = \"nf\", .value = 0.9943 }, .{ .name = \"nr\", .value = 0.9743 }, .{ .name = \"ne\", .value = 1.205 }, .{ .name = \"nc\", .value = 1.021 }, .{ .name = \"rb\", .value = 618 }, .{ .name = \"rbm\", .value = 1e-5 }, .{ .name = \"rc\", .value = 103.3 }, .{ .name = \"re\", .value = 4.083 }, .{ .name = \"cje\", .value = 7.05106e-13 }, .{ .name = \"pe\", .value = 1.108 }, .{ .name = \"mje\", .value = 0.99 }, .{ .name = \"cjc\", .value = 1.467e-12 }, .{ .name = \"pc\", .value = 0.899 }, .{ .name = \"mjc\", .value = 0.99 }, .{ .name = \"cjs\", .value = 3.508e-12 }, .{ .name = \"ps\", .value = 1.893 }, .{ .name = \"mjs\", .value = 1.98e-22 }, .{ .name = \"tf\", .value = 5e-8 }, .{ .name = \"tr\", .value = 5e-8 }," },
};
/// A vertical npn without an emitter resistance.
const npn_flat = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"type\", .value = 1 }, .{ .name = \"is\", .value = 1e-14 }, .{ .name = \"bf\", .value = 50 }, .{ .name = \"br\", .value = 0.1 }, .{ .name = \"vaf\", .value = 50 }, .{ .name = \"rb\", .value = 50 }, .{ .name = \"rc\", .value = 10 }, .{ .name = \"cje\", .value = 4e-13 }, .{ .name = \"pe\", .value = 0.8 }, .{ .name = \"mje\", .value = 0.4 }, .{ .name = \"cjc\", .value = 5e-13 }, .{ .name = \"pc\", .value = 0.8 }, .{ .name = \"mjc\", .value = 0.333 }, .{ .name = \"tf\", .value = 1.2e-10 }, .{ .name = \"tr\", .value = 5e-9 }," },
    .{ .parameters = ".{ .name = \"type\", .value = 1 }, .{ .name = \"is\", .value = 1e-15 }, .{ .name = \"bf\", .value = 80 }, .{ .name = \"vaf\", .value = 50 }, .{ .name = \"rb\", .value = 100 }, .{ .name = \"rc\", .value = 10 }, .{ .name = \"cje\", .value = 1e-13 }, .{ .name = \"cjc\", .value = 1e-13 }, .{ .name = \"tf\", .value = 1e-10 }, .{ .name = \"tr\", .value = 1e-9 }," },
};
/// A vertical npn with a base resistance alone.
const npn_base = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"type\", .value = 1 }, .{ .name = \"bf\", .value = 80 }, .{ .name = \"vaf\", .value = 50 }, .{ .name = \"rb\", .value = 100 }, .{ .name = \"cje\", .value = 3e-12 }, .{ .name = \"cjc\", .value = 2e-12 }, .{ .name = \"tf\", .value = 3e-10 }, .{ .name = \"tr\", .value = 6e-9 }," },
};
/// A vertical npn without a resistance.
const npn_bare = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"type\", .value = 1 }, .{ .name = \"bf\", .value = 130 }, .{ .name = \"vaf\", .value = 80 }," },
};
/// A lateral pnp without a resistance.
const pnp_bare = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"type\", .value = -1 }, .{ .name = \"bf\", .value = 20 }, .{ .name = \"vaf\", .value = 50 }," },
};
/// A junction diode as most decks write one: a resistance and a depletion charge.
const diode_plain = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"is\", .value = 1e-9 }, .{ .name = \"n\", .value = 1.05 }, .{ .name = \"rs\", .value = 20 }, .{ .name = \"cjo\", .value = 5e-14 }, .{ .name = \"eg\", .value = 0.69 }, .{ .name = \"xti\", .value = 2 }," },
    .{ .parameters = ".{ .name = \"is\", .value = 1e-16 }, .{ .name = \"rs\", .value = 2 }, .{ .name = \"cjo\", .value = 4e-13 }, .{ .name = \"vj\", .value = 0.7 }, .{ .name = \"m\", .value = 0.4 }," },
};
/// The same with a transit time: a rectifier.
const diode_stored = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"is\", .value = 7e-9 }, .{ .name = \"n\", .value = 1.8 }, .{ .name = \"rs\", .value = 0.04 }, .{ .name = \"cjo\", .value = 2.5e-11 }, .{ .name = \"tt\", .value = 5e-6 }," },
    .{ .parameters = ".{ .name = \"is\", .value = 1e-14 }, .{ .name = \"rs\", .value = 1 }, .{ .name = \"cjo\", .value = 1e-12 }, .{ .name = \"vj\", .value = 0.7 }, .{ .name = \"m\", .value = 0.4 }, .{ .name = \"tt\", .value = 1e-8 }," },
};
/// A junction and nothing else: a macro model's clamp.
const diode_bare = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"is\", .value = 1e-14 }, .{ .name = \"n\", .value = 0.05 }," },
    .{ .parameters = ".{ .name = \"is\", .value = 1e-12 }, .{ .name = \"n\", .value = 1.2 }," },
};
/// The plain one with a breakdown; at 2 V on the first card, so that the kernel suite's points, 2.4 V apart at most, cross it.
const diode_zener = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"is\", .value = 1e-12 }, .{ .name = \"rs\", .value = 3 }, .{ .name = \"cjo\", .value = 1e-10 }, .{ .name = \"bv\", .value = 2 }, .{ .name = \"ibv\", .value = 0.005 }," },
    .{ .parameters = ".{ .name = \"is\", .value = 1e-14 }, .{ .name = \"n\", .value = 1.1 }, .{ .name = \"rs\", .value = 1 }, .{ .name = \"cjo\", .value = 1e-12 }, .{ .name = \"vj\", .value = 0.7 }, .{ .name = \"m\", .value = 0.4 }, .{ .name = \"bv\", .value = 60 }, .{ .name = \"ibv\", .value = 0.001 }," },
};
/// A breakdown, at 2 V as above, and a transit time: a power switch's own diode.
const diode_power = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"is\", .value = 1e-9 }, .{ .name = \"n\", .value = 1.05 }, .{ .name = \"rs\", .value = 0.05 }, .{ .name = \"cjo\", .value = 2e-10 }, .{ .name = \"bv\", .value = 2 }, .{ .name = \"ibv\", .value = 0.001 }, .{ .name = \"tt\", .value = 2e-8 }," },
    .{ .parameters = ".{ .name = \"is\", .value = 1e-12 }, .{ .name = \"rs\", .value = 3 }, .{ .name = \"cjo\", .value = 1e-10 }, .{ .name = \"vj\", .value = 0.7 }, .{ .name = \"m\", .value = 0.4 }, .{ .name = \"bv\", .value = 10 }, .{ .name = \"ibv\", .value = 0.005 }, .{ .name = \"tt\", .value = 1e-7 }," },
};
/// A dynamically depleted SOI transistor with a floating body, its card a threshold, a mobility and three thicknesses.
const soidd_n = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"type\", .value = 1 }, .{ .name = \"vth0\", .value = 0.4 }, .{ .name = \"u0\", .value = 400 }, .{ .name = \"tox\", .value = 5e-09 }, .{ .name = \"tsi\", .value = 1e-07 }, .{ .name = \"tbox\", .value = 1e-07 }, .{ .name = \"w\", .value = 2e-06 }, .{ .name = \"l\", .value = 2.5e-07 }" },
    .{ .parameters = ".{ .name = \"type\", .value = 1 }, .{ .name = \"vth0\", .value = 0.35 }, .{ .name = \"u0\", .value = 350 }, .{ .name = \"tox\", .value = 5e-09 }, .{ .name = \"tsi\", .value = 1e-07 }, .{ .name = \"tbox\", .value = 1e-07 }, .{ .name = \"w\", .value = 1e-06 }, .{ .name = \"l\", .value = 2.5e-07 }" },
};
/// The same, a p channel.
const soidd_p = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"type\", .value = -1 }, .{ .name = \"vth0\", .value = -0.4 }, .{ .name = \"u0\", .value = 130 }, .{ .name = \"tox\", .value = 5e-09 }, .{ .name = \"tsi\", .value = 1e-07 }, .{ .name = \"tbox\", .value = 1e-07 }, .{ .name = \"w\", .value = 4e-06 }, .{ .name = \"l\", .value = 2.5e-07 }" },
    .{ .parameters = ".{ .name = \"type\", .value = -1 }, .{ .name = \"vth0\", .value = -0.35 }, .{ .name = \"u0\", .value = 120 }, .{ .name = \"tox\", .value = 5e-09 }, .{ .name = \"tsi\", .value = 1e-07 }, .{ .name = \"tbox\", .value = 1e-07 }, .{ .name = \"w\", .value = 2e-06 }, .{ .name = \"l\", .value = 2.5e-07 }" },
};
/// A level-1 transistor with an oxide, a body effect and junctions, no resistance.
const mos1_oxide = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"ad\", .value = 1e-11 }, .{ .name = \"as\", .value = 1e-11 }, .{ .name = \"l\", .value = 1e-06 }, .{ .name = \"pd\", .value = 2.2e-05 }, .{ .name = \"ps\", .value = 2.2e-05 }, .{ .name = \"w\", .value = 9.999999999999999e-06 }, .{ .name = \"cgdo\", .value = 3e-10 }, .{ .name = \"cgso\", .value = 3e-10 }, .{ .name = \"cj\", .value = 0.0009 }, .{ .name = \"cjsw\", .value = 3e-10 }, .{ .name = \"gamma\", .value = 0.5 }, .{ .name = \"kp\", .value = 0.00017 }, .{ .name = \"lambda\", .value = 0.06 }, .{ .name = \"phi\", .value = 0.8 }, .{ .name = \"tnom\", .value = 27.0 }, .{ .name = \"tox\", .value = 7.6e-09 }, .{ .name = \"type\", .value = 1.0 }, .{ .name = \"vto\", .value = 0.6 }," },
    .{ .parameters = ".{ .name = \"ad\", .value = 4e-11 }, .{ .name = \"as\", .value = 4e-11 }, .{ .name = \"l\", .value = 1e-06 }, .{ .name = \"pd\", .value = 8.199999999999999e-05 }, .{ .name = \"ps\", .value = 8.199999999999999e-05 }, .{ .name = \"w\", .value = 3.9999999999999996e-05 }, .{ .name = \"cgdo\", .value = 3e-10 }, .{ .name = \"cgso\", .value = 3e-10 }, .{ .name = \"cj\", .value = 0.0009 }, .{ .name = \"cjsw\", .value = 3e-10 }, .{ .name = \"gamma\", .value = 0.5 }, .{ .name = \"kp\", .value = 5.8e-05 }, .{ .name = \"lambda\", .value = 0.06 }, .{ .name = \"phi\", .value = 0.8 }, .{ .name = \"tnom\", .value = 27.0 }, .{ .name = \"tox\", .value = 7.6e-09 }, .{ .name = \"type\", .value = -1.0 }, .{ .name = \"vto\", .value = -0.7 }," },
};
/// A level-2 transistor as MCNC's decks have it: subthreshold slope, velocity limit, narrow width, a square of diffusion at each end.
const mos2_ends = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"ad\", .value = 1.709e-11 }, .{ .name = \"as\", .value = 1.32e-11 }, .{ .name = \"l\", .value = 1.1e-06 }, .{ .name = \"nrd\", .value = 0.27 }, .{ .name = \"nrs\", .value = 0.21 }, .{ .name = \"pd\", .value = 2.054e-05 }, .{ .name = \"ps\", .value = 1.13e-05 }, .{ .name = \"w\", .value = 8e-06 }, .{ .name = \"cgdo\", .value = 3.54e-10 }, .{ .name = \"cgso\", .value = 3.54e-10 }, .{ .name = \"cj\", .value = 0.000363 }, .{ .name = \"cjsw\", .value = 1.83e-10 }, .{ .name = \"delta\", .value = 2.72869 }, .{ .name = \"gamma\", .value = 0.399818 }, .{ .name = \"kp\", .value = 4.769e-05 }, .{ .name = \"ld\", .value = 0.0 }, .{ .name = \"mj\", .value = 0.916 }, .{ .name = \"mjsw\", .value = 0.195 }, .{ .name = \"neff\", .value = 2.18502 }, .{ .name = \"nfs\", .value = 10.0 }, .{ .name = \"nss\", .value = 30000000000.0 }, .{ .name = \"nsub\", .value = 1.79246e+16 }, .{ .name = \"phi\", .value = 0.85 }, .{ .name = \"rsh\", .value = 70.0 }, .{ .name = \"tox\", .value = 2.15e-08 }, .{ .name = \"tpg\", .value = 1.0 }, .{ .name = \"type\", .value = 1.0 }, .{ .name = \"ucrit\", .value = 200.0 }, .{ .name = \"uexp\", .value = 0.0177713 }, .{ .name = \"uo\", .value = 683.594 }, .{ .name = \"vmax\", .value = 81459.2 }, .{ .name = \"vto\", .value = 0.688434 }, .{ .name = \"xj\", .value = 9e-07 }," },
    .{ .parameters = ".{ .name = \"ad\", .value = 4.06e-11 }, .{ .name = \"as\", .value = 2.38e-11 }, .{ .name = \"l\", .value = 1.1e-06 }, .{ .name = \"nrd\", .value = 0.05 }, .{ .name = \"nrs\", .value = 0.03 }, .{ .name = \"pd\", .value = 6.61e-05 }, .{ .name = \"ps\", .value = 2.97e-05 }, .{ .name = \"w\", .value = 2.8e-05 }, .{ .name = \"cgdo\", .value = 4.01e-10 }, .{ .name = \"cgso\", .value = 4.01e-10 }, .{ .name = \"cj\", .value = 0.000442 }, .{ .name = \"cjsw\", .value = 2.34e-10 }, .{ .name = \"delta\", .value = 4.72482 }, .{ .name = \"gamma\", .value = 0.335224 }, .{ .name = \"kp\", .value = 1.91591e-05 }, .{ .name = \"ld\", .value = 0.0 }, .{ .name = \"mj\", .value = 0.3285 }, .{ .name = \"mjsw\", .value = 0.307 }, .{ .name = \"neff\", .value = 0.0107262 }, .{ .name = \"nfs\", .value = 85.3597 }, .{ .name = \"nss\", .value = 30000000000.0 }, .{ .name = \"nsub\", .value = 6e+17 }, .{ .name = \"phi\", .value = 0.85 }, .{ .name = \"rsh\", .value = 164.0 }, .{ .name = \"tox\", .value = 2.15e-08 }, .{ .name = \"tpg\", .value = -1.0 }, .{ .name = \"type\", .value = -1.0 }, .{ .name = \"ucrit\", .value = 50408.2 }, .{ .name = \"uexp\", .value = 0.0976377 }, .{ .name = \"uo\", .value = 41.2542 }, .{ .name = \"vmax\", .value = 42755.1 }, .{ .name = \"vto\", .value = -0.635779 }, .{ .name = \"xj\", .value = 1e-09 }," },
};
/// A level-3 transistor with squares of diffusion at its ends.
const mos3_ends = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"ad\", .value = 1e-14 }, .{ .name = \"as\", .value = 1e-14 }, .{ .name = \"l\", .value = 2e-06 }, .{ .name = \"w\", .value = 9.999999999999999e-05 }, .{ .name = \"cj\", .value = 0.000227692 }, .{ .name = \"eta\", .value = 1.57677 }, .{ .name = \"gamma\", .value = 0.618987 }, .{ .name = \"js\", .value = 1e-07 }, .{ .name = \"kappa\", .value = 0.02 }, .{ .name = \"nfs\", .value = 1676110000000.0 }, .{ .name = \"nsub\", .value = 5544200000000000.0 }, .{ .name = \"pb\", .value = 0.89383 }, .{ .name = \"phi\", .value = 1.19566 }, .{ .name = \"rsh\", .value = 149.57 }, .{ .name = \"theta\", .value = 0.150551 }, .{ .name = \"tox\", .value = 3.15e-08 }, .{ .name = \"tpg\", .value = -1.0 }, .{ .name = \"type\", .value = -1.0 }, .{ .name = \"uo\", .value = 353.096 }, .{ .name = \"vmax\", .value = 278427.0 }, .{ .name = \"vto\", .value = -1.16509 }, .{ .name = \"xj\", .value = 3e-07 }," },
    .{ .parameters = ".{ .name = \"ad\", .value = 3.5e-11 }, .{ .name = \"as\", .value = 3.5e-11 }, .{ .name = \"l\", .value = 2e-06 }, .{ .name = \"w\", .value = 5.5e-06 }, .{ .name = \"cj\", .value = 0.000977838 }, .{ .name = \"eta\", .value = 0.399308 }, .{ .name = \"gamma\", .value = 1.74402 }, .{ .name = \"js\", .value = 1e-07 }, .{ .name = \"kappa\", .value = 0.02 }, .{ .name = \"nfs\", .value = 1812110000000.0 }, .{ .name = \"nsub\", .value = 1.11136e+17 }, .{ .name = \"pb\", .value = 0.971479 }, .{ .name = \"phi\", .value = 0.810335 }, .{ .name = \"rsh\", .value = 40.791 }, .{ .name = \"theta\", .value = 0.0605549 }, .{ .name = \"tox\", .value = 3.15e-08 }, .{ .name = \"tpg\", .value = 1.0 }, .{ .name = \"type\", .value = 1.0 }, .{ .name = \"uo\", .value = 701.737 }, .{ .name = \"vmax\", .value = 187637.0 }, .{ .name = \"vto\", .value = 1.20269 }, .{ .name = \"xj\", .value = 3e-07 }," },
};
/// The same without the resistance.
const mos3_bare = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"ad\", .value = 1.4044e-10 }, .{ .name = \"as\", .value = 4.8e-12 }, .{ .name = \"l\", .value = 1.6e-06 }, .{ .name = \"nrd\", .value = 2.19 }, .{ .name = \"nrs\", .value = 0.07 }, .{ .name = \"pd\", .value = 6.109e-05 }, .{ .name = \"ps\", .value = 9.2e-06 }, .{ .name = \"w\", .value = 8e-06 }, .{ .name = \"cgbo\", .value = 4.3e-10 }, .{ .name = \"cgdo\", .value = 2.45e-10 }, .{ .name = \"cgso\", .value = 2.45e-10 }, .{ .name = \"cj\", .value = 0.0007199999999999999 }, .{ .name = \"cjsw\", .value = 2.55e-10 }, .{ .name = \"delta\", .value = 0.0 }, .{ .name = \"eta\", .value = 0.02 }, .{ .name = \"fc\", .value = 1e-06 }, .{ .name = \"gamma\", .value = 0.5 }, .{ .name = \"js\", .value = 0.001 }, .{ .name = \"kappa\", .value = 10.0 }, .{ .name = \"ld\", .value = -2.5e-08 }, .{ .name = \"mjsw\", .value = 0.3 }, .{ .name = \"nsub\", .value = 2.8e+16 }, .{ .name = \"pb\", .value = 0.9 }, .{ .name = \"phi\", .value = 0.6 }, .{ .name = \"theta\", .value = 0.12 }, .{ .name = \"tox\", .value = 2.65e-08 }, .{ .name = \"tpg\", .value = -1.0 }, .{ .name = \"type\", .value = -1.0 }, .{ .name = \"uo\", .value = 193.0 }, .{ .name = \"vmax\", .value = 230000.0 }, .{ .name = \"vto\", .value = -0.8 }, .{ .name = \"xj\", .value = 2e-07 }," },
    .{ .parameters = ".{ .name = \"ad\", .value = 9.206e-11 }, .{ .name = \"as\", .value = 9.6e-12 }, .{ .name = \"l\", .value = 1.6e-06 }, .{ .name = \"nrd\", .value = 4.0 }, .{ .name = \"nrs\", .value = 0.42 }, .{ .name = \"pd\", .value = 4.311e-05 }, .{ .name = \"ps\", .value = 8.8e-06 }, .{ .name = \"w\", .value = 4.8e-06 }, .{ .name = \"cgbo\", .value = 4.3e-10 }, .{ .name = \"cgdo\", .value = 2.45e-10 }, .{ .name = \"cgso\", .value = 2.45e-10 }, .{ .name = \"cj\", .value = 0.00025 }, .{ .name = \"cjsw\", .value = 2.9e-10 }, .{ .name = \"delta\", .value = 0.2 }, .{ .name = \"eta\", .value = 0.02 }, .{ .name = \"fc\", .value = 1e-06 }, .{ .name = \"gamma\", .value = 0.45 }, .{ .name = \"js\", .value = 0.001 }, .{ .name = \"kappa\", .value = 0.3 }, .{ .name = \"ld\", .value = 2.0499999999999997e-07 }, .{ .name = \"mjsw\", .value = 0.3 }, .{ .name = \"nsub\", .value = 2.8e+16 }, .{ .name = \"pb\", .value = 0.8 }, .{ .name = \"phi\", .value = 0.56 }, .{ .name = \"theta\", .value = 0.045 }, .{ .name = \"tox\", .value = 2.65e-08 }, .{ .name = \"tpg\", .value = 1.0 }, .{ .name = \"type\", .value = 1.0 }, .{ .name = \"uo\", .value = 515.0 }, .{ .name = \"vmax\", .value = 143000.0 }, .{ .name = \"vto\", .value = 0.88 }, .{ .name = \"xj\", .value = 2.5e-07 }," },
};
/// The same with no perimeter to its junctions.
const mos2_square = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"ad\", .value = 1.36e-10 }, .{ .name = \"as\", .value = 1.36e-10 }, .{ .name = \"l\", .value = 2e-06 }, .{ .name = \"w\", .value = 3.4e-05 }, .{ .name = \"cgdo\", .value = 3.35e-10 }, .{ .name = \"cgso\", .value = 3.35e-10 }, .{ .name = \"cj\", .value = 0.000475 }, .{ .name = \"cjsw\", .value = 2.23e-10 }, .{ .name = \"delta\", .value = 0.0 }, .{ .name = \"gamma\", .value = 0.618101 }, .{ .name = \"kp\", .value = 2.63544e-05 }, .{ .name = \"lambda\", .value = 0.0 }, .{ .name = \"ld\", .value = 3e-08 }, .{ .name = \"mj\", .value = 0.341 }, .{ .name = \"mjsw\", .value = 0.307 }, .{ .name = \"neff\", .value = 0.64354 }, .{ .name = \"nfs\", .value = 166843700000.0 }, .{ .name = \"nss\", .value = 30000000000.0 }, .{ .name = \"nsub\", .value = 6.575441e+16 }, .{ .name = \"phi\", .value = 0.541111 }, .{ .name = \"rsh\", .value = 150.0 }, .{ .name = \"tox\", .value = 2.25e-08 }, .{ .name = \"tpg\", .value = -1.0 }, .{ .name = \"type\", .value = -1.0 }, .{ .name = \"ucrit\", .value = 637449.0 }, .{ .name = \"uexp\", .value = 0.08886957 }, .{ .name = \"uo\", .value = 361.941 }, .{ .name = \"vmax\", .value = 63253.3 }, .{ .name = \"vto\", .value = -0.63025 }, .{ .name = \"xj\", .value = 1.1279899999999999e-07 }," },
    .{ .parameters = ".{ .name = \"ad\", .value = 1.36e-10 }, .{ .name = \"as\", .value = 1.36e-10 }, .{ .name = \"l\", .value = 2e-06 }, .{ .name = \"w\", .value = 3.4e-05 }, .{ .name = \"cgdo\", .value = 2.89e-10 }, .{ .name = \"cgso\", .value = 2.89e-10 }, .{ .name = \"cj\", .value = 0.000327 }, .{ .name = \"cjsw\", .value = 1.74e-10 }, .{ .name = \"delta\", .value = 0.0 }, .{ .name = \"gamma\", .value = 0.639243 }, .{ .name = \"kp\", .value = 6.32664e-05 }, .{ .name = \"lambda\", .value = 0.0 }, .{ .name = \"ld\", .value = 0.0 }, .{ .name = \"mj\", .value = 0.99 }, .{ .name = \"mjsw\", .value = 0.195 }, .{ .name = \"neff\", .value = 4.6883 }, .{ .name = \"nfs\", .value = 4551680000000.0 }, .{ .name = \"nss\", .value = 30000000000.0 }, .{ .name = \"nsub\", .value = 1.066e+16 }, .{ .name = \"phi\", .value = 0.31 }, .{ .name = \"rsh\", .value = 60.0 }, .{ .name = \"tox\", .value = 2.25e-08 }, .{ .name = \"tpg\", .value = 1.0 }, .{ .name = \"type\", .value = 1.0 }, .{ .name = \"ucrit\", .value = 174667.0 }, .{ .name = \"uexp\", .value = 0.04612355 }, .{ .name = \"uo\", .value = 1215.74 }, .{ .name = \"vmax\", .value = 177269.0 }, .{ .name = \"vto\", .value = 0.62249 }, .{ .name = \"xj\", .value = 9e-07 }," },
};
/// The same with a resistance of its own at each end and no junction area.
const mos2_series = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"l\", .value = 1e-06 }, .{ .name = \"w\", .value = 9.999999999999999e-06 }, .{ .name = \"cgdo\", .value = 4.01e-10 }, .{ .name = \"cgso\", .value = 4.01e-10 }, .{ .name = \"cj\", .value = 0.000499 }, .{ .name = \"cjsw\", .value = 2.34e-10 }, .{ .name = \"delta\", .value = 0.0 }, .{ .name = \"gamma\", .value = 0.618101 }, .{ .name = \"kp\", .value = 1.601e-05 }, .{ .name = \"lambda\", .value = 0.0 }, .{ .name = \"ld\", .value = 0.0 }, .{ .name = \"mj\", .value = 0.341 }, .{ .name = \"mjsw\", .value = 0.307 }, .{ .name = \"neff\", .value = 0.64354 }, .{ .name = \"nfs\", .value = 166843700000.0 }, .{ .name = \"nss\", .value = 30000000000.0 }, .{ .name = \"nsub\", .value = 6.575441e+16 }, .{ .name = \"phi\", .value = 0.541111 }, .{ .name = \"rd\", .value = 50.0 }, .{ .name = \"rs\", .value = 100.0 }, .{ .name = \"rsh\", .value = 165.0 }, .{ .name = \"tox\", .value = 2.41e-08 }, .{ .name = \"tpg\", .value = -1.0 }, .{ .name = \"type\", .value = -1.0 }, .{ .name = \"ucrit\", .value = 637449.0 }, .{ .name = \"uexp\", .value = 0.08886957 }, .{ .name = \"uo\", .value = 235.0 }, .{ .name = \"vmax\", .value = 637449.0 }, .{ .name = \"vto\", .value = -0.79 }, .{ .name = \"xj\", .value = 1.1279899999999999e-07 }," },
    .{ .parameters = ".{ .name = \"l\", .value = 1e-06 }, .{ .name = \"w\", .value = 4.9999999999999996e-06 }, .{ .name = \"cgdo\", .value = 3.54e-10 }, .{ .name = \"cgso\", .value = 3.54e-10 }, .{ .name = \"cj\", .value = 0.000343 }, .{ .name = \"cjsw\", .value = 1.83e-10 }, .{ .name = \"delta\", .value = 0.0 }, .{ .name = \"gamma\", .value = 0.639243 }, .{ .name = \"kp\", .value = 3.843e-05 }, .{ .name = \"lambda\", .value = 0.0 }, .{ .name = \"ld\", .value = 0.0 }, .{ .name = \"mj\", .value = 0.99 }, .{ .name = \"mjsw\", .value = 0.195 }, .{ .name = \"neff\", .value = 4.6883 }, .{ .name = \"nfs\", .value = 4551680000000.0 }, .{ .name = \"nss\", .value = 30000000000.0 }, .{ .name = \"nsub\", .value = 1.066e+16 }, .{ .name = \"phi\", .value = 0.31 }, .{ .name = \"rd\", .value = 50.0 }, .{ .name = \"rs\", .value = 100.0 }, .{ .name = \"rsh\", .value = 66.0 }, .{ .name = \"tox\", .value = 2.41e-08 }, .{ .name = \"tpg\", .value = 1.0 }, .{ .name = \"type\", .value = 1.0 }, .{ .name = \"ucrit\", .value = 174667.0 }, .{ .name = \"uexp\", .value = 0.04612355 }, .{ .name = \"uo\", .value = 790.0 }, .{ .name = \"vmax\", .value = 177269.0 }, .{ .name = \"vto\", .value = 0.761 }, .{ .name = \"xj\", .value = 9e-07 }," },
};
/// A level-3 transistor without ends, sidewalls or a body effect given.
const mos3_plain = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"ad\", .value = 4e-10 }, .{ .name = \"as\", .value = 4e-10 }, .{ .name = \"l\", .value = 3e-06 }, .{ .name = \"w\", .value = 4.9999999999999996e-05 }, .{ .name = \"cj\", .value = 0.00013 }, .{ .name = \"delta\", .value = 0.7698 }, .{ .name = \"eta\", .value = 3.778 }, .{ .name = \"js\", .value = 1e-07 }, .{ .name = \"kappa\", .value = 0.2 }, .{ .name = \"nsub\", .value = 1843000000000000.0 }, .{ .name = \"pb\", .value = 0.9 }, .{ .name = \"rd\", .value = 5.9 }, .{ .name = \"rs\", .value = 5.9 }, .{ .name = \"theta\", .value = 0.06226 }, .{ .name = \"tox\", .value = 4.27e-08 }, .{ .name = \"tpg\", .value = -1.0 }, .{ .name = \"type\", .value = -1.0 }, .{ .name = \"uo\", .value = 181.7 }, .{ .name = \"vmax\", .value = 200000.0 }, .{ .name = \"vto\", .value = -1.281 }, .{ .name = \"xj\", .value = 6e-09 }," },
    .{ .parameters = ".{ .name = \"ad\", .value = 1.6e-10 }, .{ .name = \"as\", .value = 1.6e-10 }, .{ .name = \"l\", .value = 3e-06 }, .{ .name = \"w\", .value = 1.9999999999999998e-05 }, .{ .name = \"cj\", .value = 0.0004 }, .{ .name = \"delta\", .value = 8.729 }, .{ .name = \"eta\", .value = 1.645 }, .{ .name = \"js\", .value = 1e-07 }, .{ .name = \"kappa\", .value = 0.2 }, .{ .name = \"nsub\", .value = 3.545e+16 }, .{ .name = \"pb\", .value = 0.92 }, .{ .name = \"rd\", .value = 2.6 }, .{ .name = \"rs\", .value = 2.6 }, .{ .name = \"theta\", .value = 0.03811 }, .{ .name = \"tox\", .value = 4.2e-08 }, .{ .name = \"tpg\", .value = 1.0 }, .{ .name = \"type\", .value = 1.0 }, .{ .name = \"uo\", .value = 666.8 }, .{ .name = \"vmax\", .value = 181800.0 }, .{ .name = \"vto\", .value = 1.004 }, .{ .name = \"xj\", .value = 6e-09 }," },
};
/// The same without a subthreshold slope.
const mos2_sharp = [_]Shape.Card{
    .{ .parameters = ".{ .name = \"ad\", .value = 2.855e-11 }, .{ .name = \"as\", .value = 6.218e-11 }, .{ .name = \"l\", .value = 1.1e-06 }, .{ .name = \"nrd\", .value = 0.05 }, .{ .name = \"nrs\", .value = 0.12 }, .{ .name = \"pd\", .value = 1.1e-06 }, .{ .name = \"ps\", .value = 3.712e-05 }, .{ .name = \"w\", .value = 2.28e-05 }, .{ .name = \"cgdo\", .value = 3.54e-10 }, .{ .name = \"cgso\", .value = 3.54e-10 }, .{ .name = \"cj\", .value = 0.000363 }, .{ .name = \"cjsw\", .value = 1.83e-10 }, .{ .name = \"delta\", .value = 2.72869 }, .{ .name = \"gamma\", .value = 0.399818 }, .{ .name = \"kp\", .value = 4.769e-05 }, .{ .name = \"ld\", .value = 0.0 }, .{ .name = \"mj\", .value = 0.916 }, .{ .name = \"mjsw\", .value = 0.195 }, .{ .name = \"neff\", .value = 2.18502 }, .{ .name = \"nfs\", .value = 0.0 }, .{ .name = \"nss\", .value = 30000000000.0 }, .{ .name = \"nsub\", .value = 1.79246e+16 }, .{ .name = \"phi\", .value = 0.85 }, .{ .name = \"rsh\", .value = 70.0 }, .{ .name = \"tox\", .value = 2.15e-08 }, .{ .name = \"tpg\", .value = 1.0 }, .{ .name = \"type\", .value = 1.0 }, .{ .name = \"ucrit\", .value = 200.0 }, .{ .name = \"uexp\", .value = 0.0177713 }, .{ .name = \"uo\", .value = 683.594 }, .{ .name = \"vmax\", .value = 81459.2 }, .{ .name = \"vto\", .value = 0.688434 }, .{ .name = \"xj\", .value = 9e-07 }," },
};

/// The shape as text (docs/MODEL_COMPILER.md, section 4): its tier, its reference and its cards, each with what the simulator says of itself and every
/// parameter by name, which the compiler sets up itself.
pub fn textOf(b: *Build, shape: Shape) Build.LazyPath {
    var out: std.ArrayList(u8) = .empty;
    out.print(b.allocator, "model {s}\nkernel {s}\nreference {s}\n{s}\n", .{ shape.model, shape.name, shape.reference, if (shape.units) "units" else "flags" }) catch @panic("OOM");
    for (shape.cards) |card| {
        var lines: std.StringArrayHashMapUnmanaged(f64) = .empty;
        for (simulator) |said| put(b, &lines, said);
        if (card.path) |path| {
            b.dependOnFileContents(b.path(path));
            const given = std.Io.Dir.cwd().readFileAllocOptions(b.graph.io, b.root.joinString(b.allocator, path) catch @panic("OOM"), b.allocator, .limited(1 << 20), .of(u8), 0) catch |err| std.process.fatal("{s}: {t}", .{ path, err });
            for (parse(struct { parameters: []const Parameter }, b, path, given).parameters) |parameter| put(b, &lines, parameter);
        }
        const added = std.fmt.allocPrintSentinel(b.allocator, ".{{ {s} }}", .{card.parameters}, 0) catch @panic("OOM");
        for (parse([]const Parameter, b, shape.name, added)) |parameter| put(b, &lines, parameter);
        out.appendSlice(b.allocator, "\ncard\n") catch @panic("OOM");
        for (lines.keys(), lines.values()) |name, value| {
            const parts: [2][]const u8 = if (name[0] == '$') .{ "", name[1..] } else .{ "p ", name };
            out.print(b.allocator, "{s}{s} {e}\n", .{ parts[0], parts[1], value }) catch @panic("OOM");
        }
    }
    return b.addWriteFiles().add(b.fmt("{s}.shape", .{shape.name}), out.items);
}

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
    const abi = b.createModule(.{ .root_source_file = b.path("src/device/vera/abi.zig"), .target = host, .optimize = .debug });
    const dump = b.addExecutable(.{
        .name = b.fmt("shape_{s}", .{shape.name}),
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/device/vera/shape.zig"),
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

/// `source`, ZON, as a `T`; ends the build on what is none, naming `place`.
fn parse(comptime T: type, b: *Build, place: []const u8, source: [:0]const u8) T {
    var wrong: std.zon.parse.Diagnostics = undefined;
    return std.zon.parse.fromSlice(T, .{ .gpa = b.allocator, .arena = b.allocator, .source = source, .diagnostics = &wrong, .ignore_unknown_fields = true }) catch |err|
        std.process.fatal("a card of {s}: {t}", .{ place, err });
}

/// Among `lines`; in the place of an earlier one of its name.
fn put(b: *Build, lines: *std.StringArrayHashMapUnmanaged(f64), parameter: Parameter) void {
    lines.put(b.allocator, parameter.name, parameter.value) catch @panic("OOM");
}

/// `more` parameters, then a channel's `width` and `length` in metres, as ZON text.
fn mos(comptime width: []const u8, comptime length: []const u8, comptime more: []const u8) []const u8 {
    return more ++ " .{ .name = \"w\", .value = " ++ width ++ " }, .{ .name = \"l\", .value = " ++ length ++ " }";
}

/// ASAP7's card of `polarity`, three fins of `length` metres, at the first of `kelvins`; and at the second as one of many unlike
/// transistors, with the mobility of the kit's fastest n card.
fn asap7(comptime polarity: []const u8, comptime length: []const u8, comptime kelvins: [2][]const u8) [2]Shape.Card {
    const path = "models/cards/asap7_" ++ polarity ++ "mos_rvt.zon";
    const same = " .{ .name = \"l\", .value = " ++ length ++ " }, .{ .name = \"nfin\", .value = 3 }, .{ .name = \"$temperature\", .value = ";
    const unlike = " }, .{ .name = \"u0\", .value = 0.0303 }, .{ .name = \"u0mult\", .value = 1.01 }, .{ .name = \"ids0mult\", .value = 1.01 }, .{ .name = \"delvtrand\", .value = 0.01 }";
    return .{ .{ .path = path, .parameters = same ++ kelvins[0] ++ " }" }, .{ .path = path, .parameters = same ++ kelvins[1] ++ unlike } };
}

/// A drain and a source of `area` square metres and `perimeter` metres, as ZON text.
fn junctions(comptime area: []const u8, comptime perimeter: []const u8) []const u8 {
    comptime var text: []const u8 = "";
    inline for (.{ "ad", "as" }) |name| text = text ++ ".{ .name = \"" ++ name ++ "\", .value = " ++ area ++ " }, ";
    inline for (.{ "pd", "ps" }) |name| text = text ++ ".{ .name = \"" ++ name ++ "\", .value = " ++ perimeter ++ " }, ";
    return text;
}

/// `count` squares of diffusion at either end and no noise asked for, as ZON text.
fn squares(comptime count: []const u8) []const u8 {
    return " .{ .name = \"nrd\", .value = " ++ count ++ " }, .{ .name = \"nrs\", .value = " ++ count ++ " }, .{ .name = \"tnoimod\", .value = 0 },";
}
