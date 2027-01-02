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
//! - `pub const Sites = struct`: some charge sites of a model.
//! - `pub const Bound = union(enum)`: the charges the time step is tested by.
//!     - `pub const meyer`: the old MOS levels'.
//! - `pub const Properties = struct`: one model's promises.
//! - `pub const rows`: the models that promise something, by name.
//! - `pub fn of(comptime name: []const u8) Properties`: those of the model of that name.

const std = @import("std");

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
    /// One instance of multiplier m is m devices side by side, noise and mismatch as well, though its record does not say so (`abi.Layout.copies`): it reads
    /// `$mfactor` for what it prints or names of itself alone. Circuits fold by it (FO1; the test in `src/session/run/folded.zig`).
    copies: bool = false,
    /// What it keeps reaches no current and no charge that hangs on the path, though its record says that one reads it (`abi.Layout.remembers`; M20, `tests/spine.zig`).
    aside: bool = false,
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

/// The models that promise something.
pub const rows = [_]Properties{
    .{ .name = "asmesd", .emits_by = &.{ "nf", "ne", "nr" } },
    .{ .name = "asmesd_dio", .emits_by = &.{ "nf", "ne", "nr" } },
    .{ .name = "bsim3", .bounded_by = .nodes_but_return },
    .{ .name = "bsim4va", .replays = true, .spares_ground = true, .gate = true, .aside = true, .bounded_by = .nodes_but_return },
    .{ .name = "bsimcmg", .replays = true, .gate = true },
    .{ .name = "diode", .bounded_by = .{ .sites = .{ .first = 0, .count = 1 } }, .stores = .{ .first = 0, .count = 1 }, .emits_by = &.{ "n", "ns", "nr", "nbv" } },
    .{ .name = "gummel_poon", .bipolar = true, .stores = .{ .first = 0, .count = 8 }, .emits_by = &.{ "nf", "nr", "ne", "nc", "ns" } },
    .{ .name = "hicumL0", .bipolar = true },
    .{ .name = "hicumL2_va", .bipolar = true },
    .{ .name = "hisim2_va", .copies = true },
    .{ .name = "ideal_switch", .remembers_by = &.{"vh"} },
    .{ .name = "jfet", .emits_by = &.{"n"} },
    .{ .name = "jfet2", .remembers_by = &.{ "cgs", "cgd" } },
    .{ .name = "mes", .remembers_by = &.{ "cgs", "cgd" } },
    .{ .name = "mesa", .emits_by = &.{"n"} },
    .{ .name = "mextram", .bipolar = true, .aside = true },
    .{ .name = "mextram_t", .bipolar = true },
    .{ .name = "mos1", .remembers_by = &.{"tox"}, .bounded_by = .meyer },
    .{ .name = "mos2", .remembers_by = &.{"tox"}, .bounded_by = .meyer },
    .{ .name = "mos3", .remembers_by = &.{"tox"}, .bounded_by = .meyer },
    .{ .name = "mos6", .remembers_by = &.{"tox"}, .bounded_by = .meyer },
    .{ .name = "mos9", .remembers_by = &.{"tox"}, .bounded_by = .meyer },
    .{ .name = "psp103", .copies = true, .gate = true },
    .{ .name = "psp103t", .copies = true },
    .{ .name = "vbic13_4t", .bipolar = true, .stores = .{ .first = 0, .count = 13 }, .emits_by = &.{ "nf", "nr", "nfp", "nei", "nen", "nci", "ncn", "ncip", "ncnp", "nbbe" } },
    .{ .name = "vdmos", .stores = .{ .first = 0, .count = 1 }, .emits_by = &.{ "n", "nbv" } },
};

/// What the model named `name` promises: its line, or nothing.
pub fn of(comptime name: []const u8) Properties {
    @setEvalBranchQuota(100_000);
    return for (rows) |row| {
        if (std.mem.eql(u8, row.name, name)) break row;
    } else .{ .name = name };
}
