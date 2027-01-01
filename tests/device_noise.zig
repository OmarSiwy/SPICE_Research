//! Suite: the noise of production models, white and flicker, against
//! ngspice's own over nine decades and integrated (docs/DECISIONS.md NO2);
//! what a circuit without flicker is given, bit for bit the trapezoid of its
//! columns; the noise sources an analysis leaves out, named (NO1); and the
//! models outside the default build whose files once had less noise than
//! ngspice's (NO3): BSIM3 by its two thermal and two flicker equations, both
//! BSIM3SOI models, the power MOS and a resistor with flicker; and MOS level 3
//! and a JFET, whose channel noise read a slope the library gave as 0; and M
//! devices of a model against as many side by side (M22). A deck whose model the build has not is skipped; the gate's job
//! `test other models` builds them all.
//! Cites: `tests/fixtures/ngspice_noise.py` (the decks) through
//! `tests/fixtures/ngspice_noise.zon`; docs/DEVICE_INTERFACE.md section 7, V18.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const sched = @import("sched");
const plan = @import("plan");
const run = @import("run");
const analyses = @import("analyses");
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;
const cards = @import("fixtures/models/circuits.zig").cards;
const model_cards = @import("model_cards");
const sky130 = @import("fixtures/sky130.zig");
const fixture: Fixture = @import("fixtures/ngspice_noise.zon");
const noise = analyses.Module(.noise);

/// One deck of `fixtures/ngspice_noise.zon`: densities at the output, whole
/// and one device's flicker, in volts per root hertz; and the band's noise in volts.
const Deck = struct {
    integrated: f64,
    points: []const struct { hertz: f64, total: f64, flicker: f64 },
};

const Fixture = struct { version: []const u8, per_decade: u32, amplifier: Deck, diode: Deck, mirror: Deck, bsim3: Deck, bsim3_charge: Deck, soi_dd: Deck, soi_fd: Deck, soi_dd_charge: Deck, soi_fd_charge: Deck, vdmos: Deck, resistor: Deck, bsim4_slopes: Deck, mos3: Deck, jfet2: Deck, jfet2_many: Deck, mes_many: Deck, mos9_many: Deck, bsim3_sheet: Deck, bsim3_older: Deck, bsim3_older_weak: Deck, bsim3_oldest: Deck, vdmos_theta: Deck, vbic: Deck, hicum_inner: Deck, hicum_outer: Deck, sky130_n: Deck, sky130_p: Deck };

/// One end of an element: a node of the deck or ground.
const Node = enum(u32) { a, b, c, none = std.math.maxInt(u32) };

/// A deck of a model outside the default build: `sources` between nodes and ground in volts, the
/// second the input where there is one, `resistors`, and one device.
const Bench = struct {
    name: []const u8,
    model: []const u8,
    sources: []const struct { node: Node, volts: f64 },
    resistors: []const struct { ends: [2]Node, ohms: f64 },
    terminals: []const Node,
    card: []const device.Parameter,
    /// How the model names its flicker source.
    flicker: []const u8 = ".1overf",
};

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// Newton solved as the fixture's was.
const solved: core.Accuracy = .{ .reltol = 1e-9, .abstol = 1e-18, .vntol = 1e-12, .itl1 = 1000 };

/// The line of NO2.
const line = 1e-3;

/// The decks 4 to 7 and 9 to 16 of `fixtures/ngspice_noise.py`, node `b` the output of each and
/// source 1 the input of those that have two.
const benches = [_]Bench{
    .{ .name = "bsim3", .model = "bsim3", .sources = &.{ .{ .node = .a, .volts = 3 }, .{ .node = .c, .volts = 1.2 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 5e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "tox", .value = 7e-9 }, .{ .name = "toxm", .value = 7e-9 }, .{ .name = "vth0", .value = 0.6 }, .{ .name = "u0", .value = 400 }, .{ .name = "rsh", .value = 150 }, .{ .name = "kf", .value = 2e-28 }, .{ .name = "af", .value = 1.1 }, .{ .name = "ef", .value = 0.95 }, .{ .name = "cgso", .value = 0 }, .{ .name = "cgdo", .value = 0 }, .{ .name = "cgbo", .value = 0 }, .{ .name = "cj", .value = 0 }, .{ .name = "cjsw", .value = 0 }, .{ .name = "cjswg", .value = 0 }, .{ .name = "w", .value = 2e-6 }, .{ .name = "l", .value = 0.5e-6 } } },
    .{ .name = "bsim3_charge", .model = "bsim3", .sources = &.{ .{ .node = .a, .volts = 3 }, .{ .node = .c, .volts = 1.7 } }, .resistors = &.{.{ .ends = .{ .b, .none }, .ohms = 10e3 }}, .terminals = &.{ .b, .c, .a, .a }, .card = &.{ .{ .name = "type", .value = -1 }, .{ .name = "tox", .value = 7e-9 }, .{ .name = "toxm", .value = 7e-9 }, .{ .name = "vth0", .value = -0.6 }, .{ .name = "u0", .value = 150 }, .{ .name = "rsh", .value = 300 }, .{ .name = "rdsw", .value = 500 }, .{ .name = "noimod", .value = 2 }, .{ .name = "ef", .value = 0.9 }, .{ .name = "cgso", .value = 0 }, .{ .name = "cgdo", .value = 0 }, .{ .name = "cgbo", .value = 0 }, .{ .name = "cj", .value = 0 }, .{ .name = "cjsw", .value = 0 }, .{ .name = "cjswg", .value = 0 }, .{ .name = "w", .value = 4e-6 }, .{ .name = "l", .value = 0.5e-6 } } },
    .{ .name = "soi_dd", .model = "b3soidd", .sources = &.{ .{ .node = .a, .volts = 1.5 }, .{ .node = .c, .volts = 0.8 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 2e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "tox", .value = 5e-9 }, .{ .name = "tsi", .value = 1e-7 }, .{ .name = "tbox", .value = 1e-7 }, .{ .name = "vth0", .value = 0.4 }, .{ .name = "u0", .value = 400 }, .{ .name = "rsh", .value = 200 }, .{ .name = "noimod", .value = 3 }, .{ .name = "noif", .value = 2 }, .{ .name = "w", .value = 4e-6 }, .{ .name = "l", .value = 0.4e-6 } } },
    .{ .name = "soi_fd", .model = "b3soifd", .sources = &.{ .{ .node = .a, .volts = 1.5 }, .{ .node = .c, .volts = 0.8 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 2e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "tox", .value = 5e-9 }, .{ .name = "tsi", .value = 5e-8 }, .{ .name = "tbox", .value = 1e-7 }, .{ .name = "vth0", .value = 0.4 }, .{ .name = "u0", .value = 400 }, .{ .name = "rsh", .value = 200 }, .{ .name = "noimod", .value = 4 }, .{ .name = "kf", .value = 1e-28 }, .{ .name = "af", .value = 1.1 }, .{ .name = "ef", .value = 1.05 }, .{ .name = "w", .value = 4e-6 }, .{ .name = "l", .value = 0.4e-6 } } },
    .{ .name = "soi_dd_charge", .model = "b3soidd", .sources = &.{ .{ .node = .a, .volts = 1.5 }, .{ .node = .c, .volts = 0.8 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 8e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "vth0", .value = 0.4 }, .{ .name = "noimod", .value = 4 }, .{ .name = "w", .value = 4e-6 }, .{ .name = "l", .value = 0.4e-6 } } },
    .{ .name = "soi_fd_charge", .model = "b3soifd", .sources = &.{ .{ .node = .a, .volts = 1.5 }, .{ .node = .c, .volts = 0.8 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 60e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "vth0", .value = 0.4 }, .{ .name = "noimod", .value = 2 }, .{ .name = "w", .value = 4e-6 }, .{ .name = "l", .value = 0.4e-6 } } },
    .{ .name = "vdmos", .model = "vdmos", .sources = &.{ .{ .node = .a, .volts = 10 }, .{ .node = .c, .volts = 3.5 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 50 }}, .terminals = &.{ .b, .c, .none }, .card = &.{ .{ .name = "vto", .value = 3 }, .{ .name = "kp", .value = 0.5 }, .{ .name = "lambda", .value = 0.01 }, .{ .name = "rd", .value = 2 }, .{ .name = "rs", .value = 1 }, .{ .name = "rg", .value = 10 }, .{ .name = "cgs", .value = 20e-12 }, .{ .name = "cgdmin", .value = 2e-12 }, .{ .name = "cgdmax", .value = 40e-12 }, .{ .name = "a", .value = 1 }, .{ .name = "cjo", .value = 30e-12 }, .{ .name = "is", .value = 1e-14 }, .{ .name = "rb", .value = 0.1 }, .{ .name = "kf", .value = 1e-22 }, .{ .name = "af", .value = 1.2 } } },
    // Its noise area: 10 um by 2 um.
    .{ .name = "resistor", .model = "resistor", .sources = &.{.{ .node = .a, .volts = 2 }}, .resistors = &.{.{ .ends = .{ .b, .none }, .ohms = 1e3 }}, .terminals = &.{ .a, .b }, .card = &.{ .{ .name = "r", .value = 1e3 }, .{ .name = "kf", .value = 1e-19 }, .{ .name = "af", .value = 2 }, .{ .name = "ef", .value = 0.9 }, .{ .name = "area", .value = 2e-11 } } },
    .{ .name = "mos3", .model = "mos3", .flicker = ".flicker", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = 2 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 40e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "vto", .value = 0.7 }, .{ .name = "kp", .value = 50e-6 }, .{ .name = "tox", .value = 20e-9 }, .{ .name = "gamma", .value = 0.5 }, .{ .name = "phi", .value = 0.7 }, .{ .name = "theta", .value = 0.05 }, .{ .name = "kappa", .value = 0.2 }, .{ .name = "nsub", .value = 1e16 }, .{ .name = "vmax", .value = 1e5 }, .{ .name = "kf", .value = 1e-26 }, .{ .name = "af", .value = 1 }, .{ .name = "w", .value = 10e-6 }, .{ .name = "l", .value = 2e-6 } } },
    .{ .name = "vbic", .model = "vbic13_4t", .flicker = "Ibei flicker noise", .sources = &.{ .{ .node = .a, .volts = 2 }, .{ .node = .c, .volts = 0.82 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 500 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "is", .value = 5e-18 }, .{ .name = "ibei", .value = 2e-20 }, .{ .name = "iben", .value = 1e-17 }, .{ .name = "ibci", .value = 1e-20 }, .{ .name = "cje", .value = 3e-13 }, .{ .name = "cjc", .value = 8e-14 }, .{ .name = "rcx", .value = 8 }, .{ .name = "rbx", .value = 12 }, .{ .name = "re", .value = 20 }, .{ .name = "rs", .value = 20 }, .{ .name = "rbp", .value = 1e6 }, .{ .name = "tf", .value = 1.2e-12 }, .{ .name = "kfn", .value = 1e-9 } } },
    .{ .name = "jfet2", .model = "jfet2", .flicker = ".flicker", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = -0.5 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none }, .card = &.{ .{ .name = "vto", .value = -2 }, .{ .name = "beta", .value = 1e-3 }, .{ .name = "lambda", .value = 0.02 }, .{ .name = "rd", .value = 20 }, .{ .name = "rs", .value = 30 }, .{ .name = "is", .value = 1e-14 }, .{ .name = "kf", .value = 1e-17 }, .{ .name = "af", .value = 1 } } },
    // Of M devices.
    .{ .name = "jfet2_many", .model = "jfet2", .flicker = ".flicker", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = -0.5 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 200 }}, .terminals = &.{ .b, .c, .none }, .card = &.{ .{ .name = "vto", .value = -2 }, .{ .name = "beta", .value = 1e-3 }, .{ .name = "lambda", .value = 0.02 }, .{ .name = "rd", .value = 20 }, .{ .name = "rs", .value = 30 }, .{ .name = "is", .value = 1e-14 }, .{ .name = "kf", .value = 1e-17 }, .{ .name = "af", .value = 1.3 }, .{ .name = "area", .value = 2 }, .{ .name = "m", .value = 3 } } },
    .{ .name = "mes_many", .model = "mes", .flicker = ".flicker", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = -0.5 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 200 }}, .terminals = &.{ .b, .c, .none }, .card = &.{ .{ .name = "vto", .value = -2 }, .{ .name = "beta", .value = 1e-3 }, .{ .name = "lambda", .value = 0.02 }, .{ .name = "rd", .value = 20 }, .{ .name = "rs", .value = 30 }, .{ .name = "is", .value = 1e-14 }, .{ .name = "kf", .value = 1e-17 }, .{ .name = "af", .value = 1.3 }, .{ .name = "area", .value = 2 }, .{ .name = "m", .value = 3 } } },
    .{ .name = "mos9_many", .model = "mos9", .flicker = ".flicker", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = 2 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 15e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "vto", .value = 0.7 }, .{ .name = "kp", .value = 50e-6 }, .{ .name = "tox", .value = 20e-9 }, .{ .name = "gamma", .value = 0.5 }, .{ .name = "phi", .value = 0.7 }, .{ .name = "theta", .value = 0.05 }, .{ .name = "kappa", .value = 0.2 }, .{ .name = "nsub", .value = 1e16 }, .{ .name = "vmax", .value = 1e5 }, .{ .name = "kf", .value = 1e-24 }, .{ .name = "af", .value = 1.3 }, .{ .name = "w", .value = 10e-6 }, .{ .name = "l", .value = 2e-6 }, .{ .name = "m", .value = 3 } } },
    // By CAPMOD 0's charge, and by the releases before 3.2.4, over the threshold and within 0.1 V of it.
    .{ .name = "bsim3_sheet", .model = "bsim3", .sources = &.{ .{ .node = .a, .volts = 3 }, .{ .node = .c, .volts = 1.2 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 5e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "version", .value = 3.3 }, .{ .name = "capmod", .value = 0 }, .{ .name = "noimod", .value = 2 }, .{ .name = "tox", .value = 7e-9 }, .{ .name = "toxm", .value = 7e-9 }, .{ .name = "vth0", .value = 0.6 }, .{ .name = "u0", .value = 400 }, .{ .name = "rdsw", .value = 600 }, .{ .name = "rsh", .value = 150 }, .{ .name = "ef", .value = 0.95 }, .{ .name = "cgso", .value = 0 }, .{ .name = "cgdo", .value = 0 }, .{ .name = "cgbo", .value = 0 }, .{ .name = "cj", .value = 0 }, .{ .name = "cjsw", .value = 0 }, .{ .name = "cjswg", .value = 0 }, .{ .name = "w", .value = 2e-6 }, .{ .name = "l", .value = 0.5e-6 } } },
    .{ .name = "bsim3_older", .model = "bsim3", .sources = &.{ .{ .node = .a, .volts = 3 }, .{ .node = .c, .volts = 1.2 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 5e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "version", .value = 3.22 }, .{ .name = "noimod", .value = 2 }, .{ .name = "tox", .value = 7e-9 }, .{ .name = "toxm", .value = 7e-9 }, .{ .name = "vth0", .value = 0.6 }, .{ .name = "u0", .value = 400 }, .{ .name = "rdsw", .value = 600 }, .{ .name = "rsh", .value = 150 }, .{ .name = "ef", .value = 0.95 }, .{ .name = "cgso", .value = 0 }, .{ .name = "cgdo", .value = 0 }, .{ .name = "cgbo", .value = 0 }, .{ .name = "cj", .value = 0 }, .{ .name = "cjsw", .value = 0 }, .{ .name = "cjswg", .value = 0 }, .{ .name = "w", .value = 2e-6 }, .{ .name = "l", .value = 0.5e-6 } } },
    .{ .name = "bsim3_older_weak", .model = "bsim3", .sources = &.{ .{ .node = .a, .volts = 3 }, .{ .node = .c, .volts = 0.62 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 50e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "version", .value = 3.22 }, .{ .name = "noimod", .value = 3 }, .{ .name = "tox", .value = 7e-9 }, .{ .name = "toxm", .value = 7e-9 }, .{ .name = "vth0", .value = 0.6 }, .{ .name = "u0", .value = 400 }, .{ .name = "rdsw", .value = 600 }, .{ .name = "rsh", .value = 150 }, .{ .name = "ef", .value = 0.95 }, .{ .name = "cgso", .value = 0 }, .{ .name = "cgdo", .value = 0 }, .{ .name = "cgbo", .value = 0 }, .{ .name = "cj", .value = 0 }, .{ .name = "cjsw", .value = 0 }, .{ .name = "cjswg", .value = 0 }, .{ .name = "w", .value = 2e-6 }, .{ .name = "l", .value = 0.5e-6 } } },
    .{ .name = "bsim3_oldest", .model = "bsim3", .sources = &.{ .{ .node = .a, .volts = 3 }, .{ .node = .c, .volts = 1.2 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 5e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "version", .value = 3.1 }, .{ .name = "noimod", .value = 2 }, .{ .name = "tox", .value = 7e-9 }, .{ .name = "toxm", .value = 7e-9 }, .{ .name = "vth0", .value = 0.6 }, .{ .name = "u0", .value = 400 }, .{ .name = "rdsw", .value = 600 }, .{ .name = "rsh", .value = 150 }, .{ .name = "ef", .value = 0.95 }, .{ .name = "cgso", .value = 0 }, .{ .name = "cgdo", .value = 0 }, .{ .name = "cgbo", .value = 0 }, .{ .name = "cj", .value = 0 }, .{ .name = "cjsw", .value = 0 }, .{ .name = "cjswg", .value = 0 }, .{ .name = "w", .value = 2e-6 }, .{ .name = "l", .value = 0.5e-6 } } },
    .{ .name = "vdmos_theta", .model = "vdmos", .sources = &.{ .{ .node = .a, .volts = 10 }, .{ .node = .c, .volts = 3.4 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 50 }}, .terminals = &.{ .b, .c, .none }, .card = &.{ .{ .name = "vto", .value = 3 }, .{ .name = "kp", .value = 0.5 }, .{ .name = "lambda", .value = 0.01 }, .{ .name = "theta", .value = 0.8 }, .{ .name = "subshift", .value = 0.2 }, .{ .name = "cgs", .value = 20e-12 }, .{ .name = "cgdmin", .value = 2e-12 }, .{ .name = "cgdmax", .value = 40e-12 }, .{ .name = "a", .value = 1 }, .{ .name = "cjo", .value = 30e-12 }, .{ .name = "is", .value = 1e-14 }, .{ .name = "kf", .value = 1e-22 }, .{ .name = "af", .value = 1.2 } } },
    // Its flicker source stands in one of two places, which the card says.
    .{ .name = "hicum_inner", .model = "hicumL2_va", .flicker = ".flicker", .sources = &.{ .{ .node = .a, .volts = 1.5 }, .{ .node = .c, .volts = 0.8 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none, .none }, .card = &.{ .{ .name = "flcomp", .value = 2.4 }, .{ .name = "c10", .value = 2e-30 }, .{ .name = "qp0", .value = 2e-14 }, .{ .name = "t0", .value = 5e-12 }, .{ .name = "rbx", .value = 20 }, .{ .name = "rcx", .value = 5 }, .{ .name = "re", .value = 200 }, .{ .name = "rbi0", .value = 300 }, .{ .name = "kf", .value = 1e-7 }, .{ .name = "cfbe", .value = -1 } } },
    .{ .name = "hicum_outer", .model = "hicumL2_va", .flicker = ".flicker", .sources = &.{ .{ .node = .a, .volts = 1.5 }, .{ .node = .c, .volts = 0.8 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none, .none }, .card = &.{ .{ .name = "flcomp", .value = 2.4 }, .{ .name = "c10", .value = 2e-30 }, .{ .name = "qp0", .value = 2e-14 }, .{ .name = "t0", .value = 5e-12 }, .{ .name = "rbx", .value = 20 }, .{ .name = "rcx", .value = 5 }, .{ .name = "re", .value = 200 }, .{ .name = "rbi0", .value = 300 }, .{ .name = "kf", .value = 1e-7 }, .{ .name = "cfbe", .value = -2 } } },
    .{ .name = "sky130_n", .model = "bsim4va", .flicker = ".flicker", .sources = &.{ .{ .node = .a, .volts = 1.8 }, .{ .node = .c, .volts = 0.7 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 10e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = model_cards.sky130_nfet_01v8.parameters ++ sky130.nfet(false)[0..8] },
    .{ .name = "sky130_p", .model = "bsim4va", .flicker = ".flicker", .sources = &.{ .{ .node = .a, .volts = 1.8 }, .{ .node = .c, .volts = 0.8 } }, .resistors = &.{.{ .ends = .{ .b, .none }, .ohms = 10e3 }}, .terminals = &.{ .b, .c, .a, .a }, .card = model_cards.sky130_pfet_01v8.parameters ++ sky130.pfet(false)[0..8] },
};

/// A device of each model with an `m` of its own and flicker noise, AF 1.3: the drain or collector's stage of `benches`.
const many = [_]Bench{
    .{ .name = "jfet", .model = "jfet", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = -0.5 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 200 }}, .terminals = &.{ .b, .c, .none }, .card = &.{ .{ .name = "vto", .value = -2 }, .{ .name = "beta", .value = 1e-3 }, .{ .name = "rd", .value = 20 }, .{ .name = "rs", .value = 30 }, .{ .name = "kf", .value = 1e-17 }, .{ .name = "af", .value = 1.3 } } },
    .{ .name = "jfet2", .model = "jfet2", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = -0.5 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 200 }}, .terminals = &.{ .b, .c, .none }, .card = &.{ .{ .name = "vto", .value = -2 }, .{ .name = "beta", .value = 1e-3 }, .{ .name = "rd", .value = 20 }, .{ .name = "rs", .value = 30 }, .{ .name = "kf", .value = 1e-17 }, .{ .name = "af", .value = 1.3 }, .{ .name = "area", .value = 2 } } },
    .{ .name = "mes", .model = "mes", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = -0.5 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 200 }}, .terminals = &.{ .b, .c, .none }, .card = &.{ .{ .name = "vto", .value = -2 }, .{ .name = "beta", .value = 1e-3 }, .{ .name = "rd", .value = 20 }, .{ .name = "rs", .value = 30 }, .{ .name = "kf", .value = 1e-17 }, .{ .name = "af", .value = 1.3 }, .{ .name = "area", .value = 2 } } },
    .{ .name = "vdmos", .model = "vdmos", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = 2 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 100 }}, .terminals = &.{ .b, .c, .none }, .card = &.{ .{ .name = "vto", .value = 1 }, .{ .name = "kp", .value = 0.01 }, .{ .name = "rd", .value = 1 }, .{ .name = "rs", .value = 1 }, .{ .name = "kf", .value = 1e-22 }, .{ .name = "af", .value = 1.3 } } },
    .{ .name = "gummel_poon", .model = "gummel_poon", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = 0.75 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 300 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "bf", .value = 100 }, .{ .name = "kf", .value = 1e-14 }, .{ .name = "af", .value = 1.3 }, .{ .name = "rb", .value = 100 }, .{ .name = "re", .value = 5 } } },
    .{ .name = "vbic", .model = "vbic13_4t", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = 0.8 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 300 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "is", .value = 1e-16 }, .{ .name = "ibei", .value = 1e-18 }, .{ .name = "iben", .value = 5e-15 }, .{ .name = "rcx", .value = 10 }, .{ .name = "rbx", .value = 20 }, .{ .name = "re", .value = 1 }, .{ .name = "kfn", .value = 1e-14 }, .{ .name = "afn", .value = 1.3 } } },
    .{ .name = "mos1", .model = "mos1", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = 1.5 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "vto", .value = 0.7 }, .{ .name = "kp", .value = 100e-6 }, .{ .name = "tox", .value = 20e-9 }, .{ .name = "kf", .value = 1e-24 }, .{ .name = "af", .value = 1.3 }, .{ .name = "rd", .value = 10 }, .{ .name = "rs", .value = 10 }, .{ .name = "w", .value = 10e-6 }, .{ .name = "l", .value = 1e-6 } } },
    .{ .name = "mos2", .model = "mos2", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = 1.5 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "vto", .value = 0.7 }, .{ .name = "kp", .value = 100e-6 }, .{ .name = "tox", .value = 20e-9 }, .{ .name = "kf", .value = 1e-24 }, .{ .name = "af", .value = 1.3 }, .{ .name = "rd", .value = 10 }, .{ .name = "rs", .value = 10 }, .{ .name = "w", .value = 10e-6 }, .{ .name = "l", .value = 1e-6 } } },
    .{ .name = "mos3", .model = "mos3", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = 1.5 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "vto", .value = 0.7 }, .{ .name = "kp", .value = 100e-6 }, .{ .name = "tox", .value = 20e-9 }, .{ .name = "kf", .value = 1e-24 }, .{ .name = "af", .value = 1.3 }, .{ .name = "rd", .value = 10 }, .{ .name = "rs", .value = 10 }, .{ .name = "w", .value = 10e-6 }, .{ .name = "l", .value = 1e-6 } } },
    .{ .name = "mos9", .model = "mos9", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = 1.5 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "vto", .value = 0.7 }, .{ .name = "kp", .value = 100e-6 }, .{ .name = "tox", .value = 20e-9 }, .{ .name = "kf", .value = 1e-24 }, .{ .name = "af", .value = 1.3 }, .{ .name = "rd", .value = 10 }, .{ .name = "rs", .value = 10 }, .{ .name = "w", .value = 10e-6 }, .{ .name = "l", .value = 1e-6 } } },
    .{ .name = "mos6", .model = "mos6", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = 1.5 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "vto", .value = 0.7 }, .{ .name = "kc", .value = 50e-6 }, .{ .name = "nc", .value = 1 }, .{ .name = "kv", .value = 2 }, .{ .name = "nv", .value = 0.5 }, .{ .name = "tox", .value = 20e-9 }, .{ .name = "kf", .value = 1e-24 }, .{ .name = "af", .value = 1.3 }, .{ .name = "rd", .value = 10 }, .{ .name = "rs", .value = 10 }, .{ .name = "w", .value = 10e-6 }, .{ .name = "l", .value = 1e-6 } } },
    .{ .name = "bsim1", .model = "bsim1", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = 1.5 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "vfb", .value = -0.8 }, .{ .name = "phi", .value = 0.75 }, .{ .name = "k1", .value = 0.8 }, .{ .name = "tox", .value = 0.02 }, .{ .name = "vdd", .value = 5 }, .{ .name = "n0", .value = 1.3 }, .{ .name = "kf", .value = 1e-24 }, .{ .name = "af", .value = 1.3 }, .{ .name = "rsh", .value = 10 }, .{ .name = "w", .value = 10e-6 }, .{ .name = "l", .value = 1e-6 }, .{ .name = "muz", .value = 500 }, .{ .name = "mus", .value = 600 }, .{ .name = "u0", .value = 0.05 }, .{ .name = "u1", .value = 0.1 } } },
    .{ .name = "bsim2", .model = "bsim2", .sources = &.{ .{ .node = .a, .volts = 5 }, .{ .node = .c, .volts = 1.5 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "vfb", .value = -0.8 }, .{ .name = "phi", .value = 0.75 }, .{ .name = "k1", .value = 0.8 }, .{ .name = "tox", .value = 0.02 }, .{ .name = "vdd", .value = 5 }, .{ .name = "n0", .value = 1.3 }, .{ .name = "kf", .value = 1e-24 }, .{ .name = "af", .value = 1.3 }, .{ .name = "rsh", .value = 10 }, .{ .name = "w", .value = 10e-6 }, .{ .name = "l", .value = 1e-6 }, .{ .name = "mu0", .value = 500 }, .{ .name = "mus0", .value = 600 } } },
    .{ .name = "bsim3_1", .model = "bsim3", .sources = &.{ .{ .node = .a, .volts = 3 }, .{ .node = .c, .volts = 1.2 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "noimod", .value = 1 }, .{ .name = "kf", .value = 1e-24 }, .{ .name = "af", .value = 1.3 }, .{ .name = "rsh", .value = 10 }, .{ .name = "w", .value = 10e-6 }, .{ .name = "l", .value = 1e-6 } } },
    .{ .name = "bsim3_2", .model = "bsim3", .sources = &.{ .{ .node = .a, .volts = 3 }, .{ .node = .c, .volts = 1.2 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "noimod", .value = 2 }, .{ .name = "kf", .value = 1e-24 }, .{ .name = "af", .value = 1.3 }, .{ .name = "rsh", .value = 10 }, .{ .name = "w", .value = 10e-6 }, .{ .name = "l", .value = 1e-6 } } },
    .{ .name = "bsim3_older", .model = "bsim3", .sources = &.{ .{ .node = .a, .volts = 3 }, .{ .node = .c, .volts = 1.2 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "version", .value = 3.1 }, .{ .name = "noimod", .value = 2 }, .{ .name = "rsh", .value = 10 }, .{ .name = "w", .value = 10e-6 }, .{ .name = "l", .value = 1e-6 } } },
    .{ .name = "b3soidd_1", .model = "b3soidd", .sources = &.{ .{ .node = .a, .volts = 1.5 }, .{ .node = .c, .volts = 0.8 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "noimod", .value = 1 }, .{ .name = "tox", .value = 5e-9 }, .{ .name = "tbox", .value = 1e-7 }, .{ .name = "vth0", .value = 0.4 }, .{ .name = "u0", .value = 400 }, .{ .name = "kf", .value = 1e-26 }, .{ .name = "af", .value = 1.3 }, .{ .name = "rsh", .value = 200 }, .{ .name = "w", .value = 4e-6 }, .{ .name = "l", .value = 0.4e-6 } } },
    .{ .name = "b3soidd_2", .model = "b3soidd", .sources = &.{ .{ .node = .a, .volts = 1.5 }, .{ .node = .c, .volts = 0.8 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "noimod", .value = 2 }, .{ .name = "tox", .value = 5e-9 }, .{ .name = "tbox", .value = 1e-7 }, .{ .name = "vth0", .value = 0.4 }, .{ .name = "u0", .value = 400 }, .{ .name = "kf", .value = 1e-26 }, .{ .name = "af", .value = 1.3 }, .{ .name = "rsh", .value = 200 }, .{ .name = "w", .value = 4e-6 }, .{ .name = "l", .value = 0.4e-6 } } },
    .{ .name = "b3soifd_1", .model = "b3soifd", .sources = &.{ .{ .node = .a, .volts = 1.5 }, .{ .node = .c, .volts = 0.8 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "noimod", .value = 1 }, .{ .name = "tox", .value = 5e-9 }, .{ .name = "tbox", .value = 1e-7 }, .{ .name = "vth0", .value = 0.4 }, .{ .name = "u0", .value = 400 }, .{ .name = "kf", .value = 1e-26 }, .{ .name = "af", .value = 1.3 }, .{ .name = "rsh", .value = 200 }, .{ .name = "w", .value = 4e-6 }, .{ .name = "l", .value = 0.4e-6 } } },
    .{ .name = "b3soifd_2", .model = "b3soifd", .sources = &.{ .{ .node = .a, .volts = 1.5 }, .{ .node = .c, .volts = 0.8 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none }, .card = &.{ .{ .name = "noimod", .value = 2 }, .{ .name = "tox", .value = 5e-9 }, .{ .name = "tbox", .value = 1e-7 }, .{ .name = "vth0", .value = 0.4 }, .{ .name = "u0", .value = 400 }, .{ .name = "kf", .value = 1e-26 }, .{ .name = "af", .value = 1.3 }, .{ .name = "rsh", .value = 200 }, .{ .name = "w", .value = 4e-6 }, .{ .name = "l", .value = 0.4e-6 } } },
};

// ---- private ----

/// The decks' transistor card, `w` wide, its thermal noise by equation `tnoimod`.
fn transistor(gpa: Allocator, w: f64, tnoimod: f64) ![]f64 {
    return device.prepare(gpa, .bsim4va, cards.bsim4_nch.parameters, &.{ .{ .name = "tnoimod", .value = tnoimod }, .{ .name = "w", .value = w }, .{ .name = "l", .value = 0.1e-6 }, .{ .name = "ad", .value = 0.1e-12 }, .{ .name = "as", .value = 0.1e-12 }, .{ .name = "pd", .value = 1.3e-6 }, .{ .name = "ps", .value = 1.3e-6 } });
}

/// The fixture's `amplifier`: its output is node 2, its input source 1.
fn amplifier(gpa: Allocator) !Circuit {
    return amplifierOf(gpa, 0);
}

/// The fixture's `bsim4_slopes`: thermal noise by `gm`, `gds` and `gmbs`.
fn slopes(gpa: Allocator) !Circuit {
    return amplifierOf(gpa, 1);
}

fn amplifierOf(gpa: Allocator, tnoimod: f64) !Circuit {
    const card = try transistor(gpa, 0.4e-6, tnoimod);
    defer gpa.free(card);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 2, .resistors = 1, .batches = 1 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    const gate = b.node("g");
    const out = b.node("out");
    b.voltageSource(vdd, ground, 1.2);
    b.voltageSource(gate, ground, 0.6);
    b.resistor(vdd, out, 10e3);
    const m1 = try device.productionCard(&b, .bsim4va, card, 1);
    try m1.instance(&b, &.{ out, gate, ground, ground }, &.{});
    return b.finish();
}

/// The fixture's `diode`: its output is node 1, its input source 0.
fn diode(gpa: Allocator) !Circuit {
    const card = try device.prepare(gpa, .diode, &.{ .{ .name = "is", .value = 1e-14 }, .{ .name = "rs", .value = 10 }, .{ .name = "cjo", .value = 1e-12 }, .{ .name = "tt", .value = 1e-9 }, .{ .name = "kf", .value = 1e-14 }, .{ .name = "af", .value = 1.2 } }, &.{});
    defer gpa.free(card);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .resistors = 1, .capacitors = 1, .batches = 1 });
    errdefer b.deinit();
    const in = b.node("in");
    const out = b.node("out");
    b.voltageSource(in, ground, 1);
    b.resistor(in, out, 1e3);
    b.capacitor(out, ground, 1e-12);
    const d1 = try device.productionCard(&b, .diode, card, 1);
    try d1.instance(&b, &.{ out, ground }, &.{});
    return b.finish();
}

/// The fixture's `mirror`: its output is node 2, its input source 0.
fn mirror(gpa: Allocator) !Circuit {
    const narrow = try transistor(gpa, 0.4e-6, 0);
    defer gpa.free(narrow);
    const wide = try transistor(gpa, 0.8e-6, 0);
    defer gpa.free(wide);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 12, .voltage_sources = 1, .resistors = 2, .batches = 2 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    const reference = b.node("ref");
    const out = b.node("out");
    b.voltageSource(vdd, ground, 1.2);
    b.resistor(vdd, reference, 20e3);
    b.resistor(vdd, out, 5e3);
    const m1 = try device.productionCard(&b, .bsim4va, narrow, 1);
    try m1.instance(&b, &.{ reference, reference, ground, ground }, &.{});
    const m2 = try device.productionCard(&b, .bsim4va, wide, 1);
    try m2.instance(&b, &.{ out, reference, ground, ground }, &.{});
    return b.finish();
}

/// The circuit of `deck` with `copies` of its device side by side.
fn benchCircuit(gpa: Allocator, deck: Bench, kind: device.Kind, copies: u32) !Circuit {
    const card = try device.prepare(gpa, kind, deck.card, &.{});
    defer gpa.free(card);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 3, .voltage_sources = @intCast(deck.sources.len), .resistors = @intCast(deck.resistors.len), .batches = 1 });
    errdefer b.deinit();
    // A deck of one source has no third node.
    const nodes = [_]NodeId{ b.node("a"), b.node("b"), if (deck.sources.len == 2) b.node("c") else ground };
    for (deck.sources) |source| b.voltageSource(at(nodes, source.node), ground, source.volts);
    for (deck.resistors) |resistor| b.resistor(at(nodes, resistor.ends[0]), at(nodes, resistor.ends[1]), resistor.ohms);
    var terminals: [5]NodeId = undefined;
    for (deck.terminals, terminals[0..deck.terminals.len]) |node, *terminal| terminal.* = at(nodes, node);
    const batch = try device.productionCard(&b, kind, card, copies);
    for (0..copies) |_| try batch.instance(&b, terminals[0..deck.terminals.len], &.{});
    return b.finish();
}

fn at(nodes: [3]NodeId, node: Node) NodeId {
    return if (node == .none) ground else nodes[@backingInt(node)];
}

/// The noise at `output` from 1 Hz to 1 GHz, `per_decade` points a decade.
fn noiseOf(gpa: Allocator, arena: Allocator, circuit: *const Circuit, output: u32, source: u32, per_decade: u32) !core.Result {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const row: noise.Params = .{ .output = .from(output), .source = .from(source), .sweep = .{ .scale = .decade, .points = per_decade, .start = 1, .stop = 1e9 }, .contributions = true };
    const report = try run.run(gpa, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .queries = &.{.{ .analysis = run.tagOf("noise"), .params = 0 }}, .parameters = .{ .op = &.{.{}}, .noise = &.{row} }, .accuracy = solved, .machine = &machine });
    try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    // White and flicker are all these models have, so nothing is left out.
    try testing.expectEqual(0, report.omitted_noise[0].len);
    return report.results[0];
}

/// The results of `queries` on `workers` at lane width `width`.
fn runAt(gpa: Allocator, arena: Allocator, circuit: *const Circuit, rows: []const noise.Params, queries: []const core.Query, workers: u32, width: exec.Width) ![]const core.Result {
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, @intCast(2 * queries.len + 2));
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .queries = queries, .parameters = .{ .op = &.{.{}}, .noise = rows }, .accuracy = solved, .machine = &machine, .overrides = .{ .lane_width = width } });
    for (report.statuses) |status| try testing.expectEqual(sched.Status.complete, status);
    return report.results;
}

/// Expects `result` to be `deck`: the output's density and, by the columns of the first name that ends in `flicker`, its device's own.
/// A model may write one source in two rows of one name, of which a card has one.
fn expectDeck(name: []const u8, result: core.Result, flicker: []const u8, deck: Deck) !void {
    const stride = result.varnames.len;
    const named = for (result.varnames) |varname| {
        if (std.mem.endsWith(u8, varname, flicker)) break varname;
    } else "";
    for (deck.points, 0..) |point, decade| {
        const row = result.data[decade * fixture.per_decade * stride ..][0..stride];
        var squared: f64 = 0;
        for (result.varnames, row) |varname, value| if (std.mem.eql(u8, varname, named)) {
            squared += value;
        };
        const part = @sqrt(squared);
        errdefer std.debug.print("{s} at {e} Hz: {e} of which flicker {e}; ngspice {e}, {e}\n", .{ name, point.hertz, row[1], part, point.total, point.flicker });
        try testing.expectApproxEqRel(point.hertz, row[0], 1e-9);
        try testing.expectApproxEqRel(point.total, row[1], line);
        try testing.expectApproxEqRel(point.flicker, part, line);
    }
    const whole = @sqrt(result.data[(result.npoints - 1) * stride + 3]);
    errdefer std.debug.print("{s} integrated: {e}, ngspice {e}\n", .{ name, whole, deck.integrated });
    try testing.expectApproxEqRel(deck.integrated, whole, line);
}

/// Expects the noise of `bench`, on model `kind`, to be its deck's.
fn compare(gpa: Allocator, bench: Bench, kind: device.Kind, deck: Deck) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try benchCircuit(gpa, bench, kind, 1);
    defer circuit.deinit();
    const result = try noiseOf(gpa, arena.allocator(), &circuit, 1, @intCast(bench.sources.len - 1), fixture.per_decade);
    try expectDeck(bench.name, result, bench.flicker, deck);
}

// ---- tests ----

test "the noise of a BSIM4 amplifier by both its thermal equations, a diode and a BSIM4 mirror is ngspice's within 0.1%, at every decade and integrated" {
    // Oracle: ngspice's densities and its integral, solved (the fixture); the first
    // device's flicker alone by its own column, which is squared and needs no resistor.
    const gpa = testing.allocator;
    const Case = struct { name: []const u8, build: *const fn (Allocator) anyerror!Circuit, output: u32, source: u32, deck: Deck };
    for ([_]Case{
        .{ .name = "amplifier", .build = amplifier, .output = 2, .source = 1, .deck = fixture.amplifier },
        .{ .name = "bsim4_slopes", .build = slopes, .output = 2, .source = 1, .deck = fixture.bsim4_slopes },
        .{ .name = "diode", .build = diode, .output = 1, .source = 0, .deck = fixture.diode },
        .{ .name = "mirror", .build = mirror, .output = 2, .source = 0, .deck = fixture.mirror },
    }) |case| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var circuit = try case.build(gpa);
        defer circuit.deinit();
        const result = try noiseOf(gpa, arena.allocator(), &circuit, case.output, case.source, fixture.per_decade);
        try expectDeck(case.name, result, ".flicker", case.deck);
    }
}

test "a frequency's noise has the bits of its run alone, at every lane width and on one worker or three" {
    // Oracle: each of 109 frequencies of a BSIM4 mirror as a sweep of one point, on one worker at width 1: its densities and
    // every source's part, white and flicker. The sweep takes them in two stretches, 64 and 45 (SS14). The integrals run over
    // the sweep: theirs is width 1 on one worker, whose values the fixtures judge.
    const gpa = testing.allocator;
    const points = 109;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try mirror(gpa);
    defer circuit.deinit();
    const whole: noise.Params = .{ .output = .from(2), .source = .from(0), .sweep = .{ .scale = .decade, .points = 12, .start = 1, .stop = 1e9 }, .contributions = true };
    try testing.expectEqual(points, whole.sweep.count());
    var rows: [points]noise.Params = @splat(whole);
    var queries: [points]core.Query = undefined;
    for (&rows, &queries, 0..) |*row, *query, point| {
        row.sweep = .{ .points = 1, .start = whole.sweep.frequency(@intCast(point)), .stop = whole.sweep.frequency(@intCast(point)) };
        query.* = .{ .analysis = run.tagOf("noise"), .params = @intCast(point) };
    }
    const alone = try runAt(gpa, arena.allocator(), &circuit, &rows, &queries, 1, .w1);
    const first = (try runAt(gpa, arena.allocator(), &circuit, &.{whole}, queries[0..1], 1, .w1))[0];
    const stride = first.varnames.len;
    for (alone, 0..) |one, point| {
        const row = first.data[point * stride ..][0..stride];
        try testing.expectEqualSlices(u64, @ptrCast(one.data[0..3]), @ptrCast(row[0..3]));
        try testing.expectEqualSlices(u64, @ptrCast(one.data[noise.leading_columns..]), @ptrCast(row[noise.leading_columns..]));
    }
    for ([_]u32{ 1, 3 }) |workers| for (std.enums.values(exec.Width)) |width| {
        const other = (try runAt(gpa, arena.allocator(), &circuit, &.{whole}, queries[0..1], workers, width))[0];
        try testing.expectEqualSlices(u64, @ptrCast(first.data), @ptrCast(other.data));
    };
}

test "the noise of the models once silent, and of two that read a slope, is ngspice's within 0.1%, at every decade and integrated" {
    // Oracle: ngspice's densities and its integral, solved (the fixture); the device's
    // flicker alone by its own column.
    const gpa = testing.allocator;
    var compared: u32 = 0;
    var failures: u32 = 0;
    inline for (benches) |bench| if (std.meta.stringToEnum(device.Kind, bench.model)) |kind| {
        compared += 1;
        // Every deck speaks, not the first that fails alone.
        compare(gpa, bench, kind, @field(fixture, bench.name)) catch |failed| {
            std.debug.print("{s}: {t}\n", .{ bench.name, failed });
            failures += 1;
        };
    };
    try testing.expectEqual(0, failures);
    if (compared < benches.len) return error.SkipZigTest;
}

test "the noise of M devices of a model is that of as many side by side" {
    // Oracle: three of them beside one another, each with noise of its own: ngspice has none at level 6, another oxide in level 4's, and
    // takes AF of all their current at once in both BSIM3SOI (docs/DECISIONS.md M22). AF is not 1, or a slip there would not show.
    const gpa = testing.allocator;
    var failures: u32 = 0;
    var compared: u32 = 0;
    inline for (many) |bench| if (std.meta.stringToEnum(device.Kind, bench.model)) |kind| {
        compared += 1;
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var results: [2]core.Result = undefined;
        for (&results, [_]f64{ 3, 1 }, [_]u32{ 1, 3 }) |*result, m, copies| {
            var one = bench;
            one.card = bench.card ++ [_]device.Parameter{.{ .name = "m", .value = m }};
            var circuit = try benchCircuit(gpa, one, kind, copies);
            defer circuit.deinit();
            result.* = try noiseOf(gpa, arena.allocator(), &circuit, 1, 1, 1);
        }
        // Three devices have three times the columns; the output's density is the second of each.
        for (0..results[0].npoints) |point| {
            const together = results[0].data[point * results[0].varnames.len + 1];
            const apart = results[1].data[point * results[1].varnames.len + 1];
            if (@abs(together - apart) <= 1e-6 * apart) continue;
            std.debug.print("{s}, point {d}: M=3 has {e}, three have {e}\n", .{ bench.name, point, together, apart });
            failures += 1;
        }
    };
    try testing.expectEqual(0, failures);
    if (compared < many.len) return error.SkipZigTest;
}

test "BSIM-CMG has one thermal source of its channel in each of its two equations, never both" {
    // Oracle: `models/bsimcmg.va` by hand. `tnoimod` 0: `id` with the density sid. `tnoimod` 1: `corl` with sid,
    // and beside it an `id` of its own with sid (1 - ctnoi^2), 0 < ctnoi < 1. The first `id` stood in both,
    // for sid is worked out before the condition.
    if (!@hasField(device.Kind, "bsimcmg")) return error.SkipZigTest;
    const gpa = testing.allocator;
    const kind = std.meta.stringToEnum(device.Kind, "bsimcmg").?;
    const record = device.layoutOf(kind);
    for ([_]f64{ 0, 1 }) |tnoimod| {
        const card = try device.prepare(gpa, kind, &.{.{ .name = "tnoimod", .value = tnoimod }}, &.{});
        defer gpa.free(card);
        var values: [128]f64 = @splat(0);
        const n: usize = record.unknown_count;
        // Its drains (d, di, di1, di2) at 0.7 V, its gates (g, ge, gi, gint, gints, gintd) at 0.6.
        for ([_]usize{ 0, 5, 7, 9 }) |drain| values[drain] = 0.7;
        for ([_]usize{ 1, 10, 11, 12, 13, 14 }) |gate| values[gate] = 0.6;
        @memcpy(values[n..][0..record.field_count], record.field_defaults[0..record.field_count]);
        @memcpy(values[n + record.field_count ..][0..record.state_count], record.state_defaults[0..record.state_count]);
        var densities: [128]f64 = undefined;
        var in: [128][*]const f64 = undefined;
        var out: [128][*]f64 = undefined;
        for (&in, &values, &out, &densities) |*from, *value, *to, *density| {
            from.* = @ptrCast(value);
            to.* = @ptrCast(density);
        }
        _ = device.entriesOf(kind).noise(&.{ .inputs = &in, .outputs = &out, .card = card.ptr, .first = 0, .end = 1 });
        var channel: [2]f64 = undefined;
        var found: usize = 0;
        var correlated: f64 = 0;
        for (record.generators[0..record.generator_count], densities[0..record.generator_count]) |generator, density| {
            const name = std.mem.span(generator.name);
            if (std.mem.eql(u8, name, "corl")) correlated = density;
            if (!std.mem.eql(u8, name, "id")) continue;
            channel[found] = density;
            found += 1;
        }
        errdefer std.debug.print("tnoimod {d}: id {e} and {e}, corl {e}\n", .{ tnoimod, channel[0], channel[1], correlated });
        try testing.expectEqual(2, found);
        if (tnoimod == 0) {
            try testing.expect(channel[0] > 0);
            try testing.expectEqual(0, channel[1]);
            try testing.expectEqual(0, correlated);
        } else {
            try testing.expectEqual(0, channel[0]);
            try testing.expect(channel[1] > 0 and channel[1] < correlated);
        }
    }
}

test "BSIM-CMG's channel has one thermal noise, whatever part of it the gate's follows" {
    // Oracle: `models/bsimcmg.va` by hand, `tnoimod` 1. The channel has sid (1 - c^2) of its own and, through a node
    // of 1 S, c^2 sid of what the gate's noise follows: sid together. `rnoic` moves c and nothing else, and
    // c = 0 leaves the second out. As good as no flicker (`noia` is to be above 0), and 1 Hz, where the gate's part, a capacitance's, is nothing.
    if (!@hasField(device.Kind, "bsimcmg")) return error.SkipZigTest;
    const gpa = testing.allocator;
    var whole: [2]f64 = undefined;
    var channel: [2]f64 = undefined;
    for (&whole, &channel, [_]f64{ 0, 0.395 }) |*density, *own, rnoic| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const bench: Bench = .{ .name = "bsimcmg", .model = "bsimcmg", .sources = &.{ .{ .node = .a, .volts = 0.8 }, .{ .node = .c, .volts = 0.6 } }, .resistors = &.{.{ .ends = .{ .a, .b }, .ohms = 1e3 }}, .terminals = &.{ .b, .c, .none, .none, .none }, .card = &.{ .{ .name = "tnoimod", .value = 1 }, .{ .name = "rnoic", .value = rnoic }, .{ .name = "noia", .value = 1 }, .{ .name = "noib", .value = 0 }, .{ .name = "noic", .value = 0 } } };
        var circuit = try benchCircuit(gpa, bench, std.meta.stringToEnum(device.Kind, "bsimcmg").?, 1);
        defer circuit.deinit();
        const result = try noiseOf(gpa, arena.allocator(), &circuit, 1, 1, 1);
        density.* = result.data[1];
        own.* = 0;
        for (result.varnames, result.data[0..result.varnames.len]) |varname, value| {
            if (std.mem.endsWith(u8, varname, ".id")) own.* += value;
        }
    }
    errdefer std.debug.print("whole {e} and {e}, the channel's own {e} and {e}\n", .{ whole[0], whole[1], channel[0], channel[1] });
    try testing.expect(channel[1] < 0.99 * channel[0]);
    try testing.expectApproxEqRel(whole[0], whole[1], 1e-6);
}

test "no noise source of a model leaves by the row it enters" {
    // Oracle: what a source is: such a one adds nothing anywhere. VerA writes a source to ground with one row
    // twice, and the core's record says `no_row`; psp103's `igig`, on a node of its own, is one. A kernel may
    // have merged the two ends, and is held to its model by `model_kernels`.
    for (std.enums.values(device.Kind)) |kind| {
        if (device.handWrittenOf(kind) == null and device.inLanes(kind)) continue;
        const record = device.layoutOf(kind);
        for (record.generators[0..record.generator_count]) |generator| {
            errdefer std.debug.print("{t}: {s}\n", .{ kind, generator.name });
            try testing.expect(generator.row != generator.return_row);
        }
    }
}

test "a flicker source integrates alike at 1 point a decade and at 50, where its transfer is flat" {
    // Oracle: the finer sweep. By the trapezoid nine decades of 1/f at 1 point each come
    // out 2.1 times too large, and the amplifier's flicker is flat to 100 MHz.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try amplifier(gpa);
    defer circuit.deinit();
    var at_hundred_kilohertz: [2]f64 = undefined;
    for (&at_hundred_kilohertz, [_]u32{ 1, 50 }) |*whole, per_decade| {
        const result = try noiseOf(gpa, arena.allocator(), &circuit, 2, 1, per_decade);
        whole.* = result.data[5 * per_decade * result.varnames.len + 3];
    }
    try testing.expectApproxEqRel(at_hundred_kilohertz[1], at_hundred_kilohertz[0], 1e-6);
}

test "a circuit without flicker keeps its noise: the sum of its columns, and their trapezoid, bit for bit" {
    // Oracle: the sweep as it was before flicker (`noise.zig` at 8978e13), on the published
    // columns: the total the sum of the sources in order, the integral the trapezoid of
    // the published density squared.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .resistors = 1, .capacitors = 1, .batches = 1 });
        errdefer b.deinit();
        const in = b.node("in");
        const out = b.node("out");
        b.voltageSource(in, ground, 1);
        b.resistor(in, out, 1e3);
        b.capacitor(out, ground, 1e-12);
        const q1 = try device.card(&b, .em1, .{ .bf = 100, .br = 2 }, 1);
        q1.instance(&b, .{ out, out, ground }, .{ .is = 1e-14 });
        break :built try b.finish();
    };
    defer circuit.deinit();
    const result = try noiseOf(gpa, arena.allocator(), &circuit, 1, 0, 3);
    const stride = result.varnames.len;
    var integral: f64 = 0;
    for (0..result.npoints) |point| {
        const row = result.data[point * stride ..][0..stride];
        var total: f64 = 0;
        for (row[noise.leading_columns..]) |contribution| total += contribution;
        try testing.expectEqual(@sqrt(total), row[1]);
        if (point > 0) {
            const before = result.data[(point - 1) * stride ..][0..stride];
            integral += (row[0] - before[0]) * (total + before[1] * before[1]) / 2;
        }
        try testing.expectEqual(integral, row[3]);
    }
}

test "a periodic noise run, which folds white sources alone, names the flicker sources it leaves out" {
    // Oracle: BSIM4 writes one flicker source (`models/bsim4va.va`) and the diode one;
    // `noise` carries them, `pnoise` does not, and an operating point reads none.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try mirror(gpa);
    defer circuit.deinit();
    const queries = [_]core.Query{ .{ .analysis = run.tagOf("pnoise"), .params = 0 }, .{ .analysis = run.tagOf("noise"), .params = 0 }, .{ .analysis = run.tagOf("op"), .params = 0 } };
    const lists = try run.omittedNoise(arena.allocator(), .{ .circuit = &circuit, .queries = &queries, .parameters = .{}, .machine = &machine });
    try testing.expectEqual(2, lists[0].len);
    for (lists[0], 0..) |one, batch| {
        try testing.expectEqualStrings("bsim4va", one.model);
        try testing.expectEqualStrings("flicker", one.source);
        try testing.expectEqual(batch, one.batch);
        try testing.expectEqual(1, one.devices);
    }
    try testing.expectEqual(0, lists[1].len);
    try testing.expectEqual(0, lists[2].len);
}
