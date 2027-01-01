//! What a production model promises the core beyond what its layout record
//! declares: a line a model, beside the tables that register it
//! (`build/models.zig`), asked for with `device.propertiesOf`. The core names
//! no model; it asks for a property. A model without a line promises nothing
//! and runs, right and slower: each of its transistors is evaluated, each of
//! its nodes bounds the step, and an analysis that walks no path refuses it if it
//! remembers. What a promise means, and what is judged before it is given,
//! stands at its field; the tests named there hold it for every model of a build.
//! Cites: docs/DECISIONS.md M21; docs/EXTENDING.md (a production model).
//!
//! Contents:
//! - `pub const Memory = enum`: what a model's state is.
//! - `pub const Sites = struct`: some charge sites of a model.
//! - `pub const Bound = union(enum)`: the charges the time step is tested by.
//!     - `pub const meyer`: the old MOS levels'.
//! - `pub const Properties = struct`: one model's promises.
//! - `pub const rows`: the models that promise something, by name.
//! - `pub fn of(comptime name: []const u8) Properties`: those of the model of that name.

const std = @import("std");

/// What a model keeps from one accepted point to the next, where VerA gives it a state.
pub const Memory = enum {
    /// A charge that only the path gives, or nobody has looked: an analysis without a path refuses it.
    charge,
    /// The position of a switch.
    position,
    /// A number of the card or of the noise, or a charge that is the same by every path.
    aside,
};

/// Charge sites `first` up to `first + count`, in the order the model declares them.
pub const Sites = struct { first: u8, count: u8 };

/// The charges the time step is tested by, as ngspice tests them.
pub const Bound = union(enum) {
    /// Each node's, as ngspice does for a model it loads (`osditrunc.c`).
    nodes,
    /// Each node's but that of the node the others return to, one device's whatever the multiplier.
    nodes_but_return,
    /// These sites' alone.
    sites: Sites,

    /// Meyer's three gate charges of the old MOS levels, declared behind the two junctions': `mos1trun.c` and its like test qgs, qgd and qgb.
    pub const meyer: Bound = .{ .sites = .{ .first = 2, .count = 3 } };
};

/// One model's promises. Each default is the answer for a model nobody has judged.
pub const Properties = struct {
    /// As the build registers the model; its kernels promise what it does.
    name: []const u8 = "",
    /// Its transistors may be carried along their slopes in place of an evaluation where they moved little: with a limiter always, without one by
    /// its kernels alone and without inner nodes. Judged on the error of whole transients against a careful run (docs/DECISIONS.md RB5, RB11).
    replays: bool = false,
    /// What a carried transistor adds to a row at ground needs no budget. Judged as `replays` is, with chains in wires: FinFETs failed (RB12).
    spares_ground: bool = false,
    /// It has a gate: what leaks through the oxide counts as nothing, and no card of it is asked for its pattern at DC (RM6; `tests/model_kernels.zig`).
    gate: bool = false,
    /// One instance of multiplier m is m devices side by side, noise and mismatch as well: circuits fold by it (FO1; the test in `src/session/run/folded.zig`).
    copies: bool = false,
    /// What its state is (M20; `tests/spine.zig`).
    remembers: Memory = .charge,
    /// The parameters that give it what it remembers: a card on which each is zero or not given remembers nothing. None named: every card does.
    remembers_by: []const []const u8 = &.{},
    /// Its first terminals are a collector, a base and an emitter: two of them can hold each other on, and a point between two states is left (C25, C26; `src/analysis/operating_point/risen.zig`).
    bipolar: bool = false,
    /// The charges its step is tested by (SC1; the tests in `src/device/assembly/step_charges.zig`).
    bounded_by: Bound = .nodes,
    /// The parameters that are emission coefficients of its junctions: one that stands too far on comes back by so many times kT/q an iteration, and where
    /// that is under what Newton's test allows the volts beside it a step is asked for its balance (T23, T27). None named: 1.
    emits_by: []const []const u8 = &.{},
    /// The charge sites, all of its kernels', that hold a current by its transit time: where a limiter moved the device, they go back to the iterate
    /// with the current they follow (T20). Not a gate's, whose slope is no guide over volts (`mos1.va`, Meyer).
    stores: Sites = .{ .first = 0, .count = 0 },
};

/// The models that promise something. The diode leaks its `gmin` once and heats one resistance whatever its multiplier, and two resistors
/// draw their mismatch by it: these three are no copies.
pub const rows = [_]Properties{
    .{ .name = "asmesd", .copies = true, .emits_by = &.{ "nf", "ne", "nr" } },
    .{ .name = "asmesd_dio", .copies = true, .emits_by = &.{ "nf", "ne", "nr" } },
    .{ .name = "b3soidd", .copies = true },
    .{ .name = "b3soifd", .copies = true },
    .{ .name = "bsim1", .copies = true },
    .{ .name = "bsim2", .copies = true },
    .{ .name = "bsim3", .copies = true, .bounded_by = .nodes_but_return },
    .{ .name = "bsim4va", .copies = true, .replays = true, .spares_ground = true, .gate = true, .remembers = .aside, .bounded_by = .nodes_but_return },
    .{ .name = "bsimcmg", .copies = true, .replays = true, .gate = true },
    .{ .name = "bsource", .copies = true },
    .{ .name = "bsource_i", .copies = true },
    .{ .name = "bsource_q", .copies = true },
    .{ .name = "capacitor", .copies = true },
    .{ .name = "cccs", .copies = true },
    .{ .name = "ccvs", .copies = true },
    .{ .name = "diode", .bounded_by = .{ .sites = .{ .first = 0, .count = 1 } }, .stores = .{ .first = 0, .count = 1 }, .emits_by = &.{ "n", "ns", "nr", "nbv" } },
    .{ .name = "diode_cmc", .copies = true },
    .{ .name = "gummel_poon", .copies = true, .bipolar = true, .stores = .{ .first = 0, .count = 8 }, .emits_by = &.{ "nf", "nr", "ne", "nc", "ns" } },
    .{ .name = "hfet1", .copies = true },
    .{ .name = "hfet2", .copies = true },
    .{ .name = "hicumL0", .copies = true, .bipolar = true },
    .{ .name = "hicumL2_va", .copies = true, .bipolar = true, .remembers = .aside },
    .{ .name = "hisim2_va", .copies = true },
    .{ .name = "ideal_switch", .copies = true, .remembers = .position, .remembers_by = &.{"vh"} },
    .{ .name = "inductor", .copies = true },
    .{ .name = "isource", .copies = true, .remembers = .aside },
    .{ .name = "jfet", .copies = true, .emits_by = &.{"n"} },
    .{ .name = "jfet2", .copies = true, .remembers_by = &.{ "cgs", "cgd" } },
    .{ .name = "juncap200", .copies = true },
    .{ .name = "kinduc", .copies = true },
    .{ .name = "l_utsoi", .copies = true },
    .{ .name = "mes", .copies = true, .remembers_by = &.{ "cgs", "cgd" } },
    .{ .name = "mesa", .copies = true, .emits_by = &.{"n"} },
    .{ .name = "mextram", .copies = true, .bipolar = true, .remembers = .aside },
    .{ .name = "mextram_t", .copies = true, .bipolar = true },
    .{ .name = "mos1", .copies = true, .remembers_by = &.{"tox"}, .bounded_by = .meyer },
    .{ .name = "mos2", .copies = true, .remembers_by = &.{"tox"}, .bounded_by = .meyer },
    .{ .name = "mos3", .copies = true, .remembers_by = &.{"tox"}, .bounded_by = .meyer },
    .{ .name = "mos6", .copies = true, .remembers_by = &.{"tox"}, .bounded_by = .meyer },
    .{ .name = "mos9", .copies = true, .remembers_by = &.{"tox"}, .bounded_by = .meyer },
    .{ .name = "mosvar", .copies = true },
    .{ .name = "psp103", .copies = true, .gate = true },
    .{ .name = "psp103t", .copies = true },
    .{ .name = "psp104", .copies = true, .remembers = .aside },
    .{ .name = "psp104t", .copies = true, .remembers = .aside },
    .{ .name = "resistor", .copies = true },
    .{ .name = "vbic13_4t", .copies = true, .bipolar = true, .remembers = .aside, .stores = .{ .first = 0, .count = 13 }, .emits_by = &.{ "nf", "nr", "nfp", "nei", "nen", "nci", "ncn", "ncip", "ncnp", "nbbe" } },
    .{ .name = "vccs", .copies = true },
    .{ .name = "vcvs", .copies = true },
    .{ .name = "vdmos", .copies = true, .stores = .{ .first = 0, .count = 1 }, .emits_by = &.{ "n", "nbv" } },
    .{ .name = "vsource", .copies = true, .remembers = .aside },
};

/// What the model named `name` promises: its line, or nothing.
pub fn of(comptime name: []const u8) Properties {
    @setEvalBranchQuota(100_000);
    return for (rows) |row| {
        if (std.mem.eql(u8, row.name, name)) break row;
    } else .{ .name = name };
}
