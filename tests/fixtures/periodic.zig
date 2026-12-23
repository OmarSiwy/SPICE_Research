//! The circuits of the periodic suites and the collection's numbers for
//! three of them: `steady.zon` in; a circuit per case, through the public
//! builder, out.
//! Cites: circuit-sim-by-hand `analyses/07-harmonic-balance.md` and
//! `08-shooting-pss-and-oscillators.md`, through `tests/fixtures/steady.py`.
//!
//! Contents:
//! - `pub const Fixture = struct`, `pub const Balanced = struct`: the shape of `steady.zon`.
//! - `pub const fixture`: `steady.zon`.
//! - `pub fn driven(gpa: Allocator) !Circuit`: the shared example under the collection's pump.
//! - `pub fn oscillator(gpa: Allocator) !Circuit`: its Van der Pol oscillator.
//! - `pub fn diodeBench(gpa: Allocator) !Circuit`: its diode bench.
//! - `pub fn rectifier(gpa: Allocator) !Circuit`: a diode into a load five periods slow.
//! - `pub fn clipper(gpa: Allocator) !Circuit`: a MOS stage driven through its two conducting regions.

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const shared_example = @import("../shared_example.zig");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;

/// `steady.zon`, written by `steady.py`.
pub const fixture: Fixture = @import("steady.zon");

/// The shape of `fixtures/steady.zon`.
pub const Fixture = struct {
    source: []const u8,
    driven: struct { amplitude: f64, hertz: f64, steps: u32, vo: [4]f64, multipliers: [2]f64, orbit: []const [4]f64 },
    settled: struct { steps: u32, vo: [4]f64 },
    oscillator: struct {
        inductance: f64,
        capacitance: f64,
        loss: f64,
        gain: f64,
        cubic: f64,
        guess_volts: f64,
        guess_period: f64,
        volts: f64,
        period: f64,
        multipliers: [2]f64,
        harmonics: [2]f64,
    },
    diode: struct { resistance: f64, offset: f64, amplitude: f64, hertz: f64, k3: Balanced, k10: Balanced },
    harmonic_balance: struct { harmonics: u16, iterations: u32, vo: [4]f64, samples: []const [4]f64 },
    pac: struct { harmonics: u16, hertz: f64, sidebands: [5][2]f64, brute: [5]f64 },
    pnoise: struct { harmonics: u16, hertz: f64, total: f64, stationary: f64, shares: []const struct { name: []const u8, density: f64 } },
};

/// One harmonic-balance run of the diode bench.
pub const Balanced = struct { samples: []const f64, iterations: u32, harmonics: [4]f64, phase_degrees: f64 };

/// The shared example driven at its gate by the collection's pump
/// `1 + A cos(2 pi f t)`, a sine at 90 degrees.
pub fn driven(gpa: Allocator) !Circuit {
    return shared_example.buildDriven(gpa, .reference, .{ .sine = .{ .offset = 1, .amplitude = fixture.driven.amplitude, .frequency = fixture.driven.hertz, .phase = 90 } });
}

/// The collection's Van der Pol oscillator: `v` to ground through C, the
/// loss conductance, an LRS coil with no series resistance and the cubic
/// conductance. Unknowns: `v`, then the coil's current.
pub fn oscillator(gpa: Allocator) !Circuit {
    const o = fixture.oscillator;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 1, .name_bytes = 4, .resistors = 1, .capacitors = 1, .batches = 2 });
    errdefer b.deinit();
    const v = b.node("v");
    b.capacitor(v, ground, o.capacitance);
    b.resistor(v, ground, 1.0 / o.loss);
    const coil = try device.card(&b, .lrs, .{}, 1);
    coil.instance(&b, .{ v, ground }, .{ .l = o.inductance, .rs = 0 });
    const active = try device.card(&b, .cubic, .{}, 1);
    active.instance(&b, .{ v, ground }, .{ .g1 = -o.gain, .g3 = o.cubic });
    return b.finish();
}

/// The collection's diode bench driven by `1 + 0.5 cos(2 pi f t)`: the
/// source, R, Q1 diode-connected and C1 at node `a`.
pub fn diodeBench(gpa: Allocator) !Circuit {
    const d = fixture.diode;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .waveform_values = 6, .batches = 3 });
    errdefer b.deinit();
    const in = b.node("in");
    const a = b.node("a");
    b.voltageWaveform(in, ground, .{ .sine = .{ .offset = d.offset, .amplitude = d.amplitude, .frequency = d.hertz, .phase = 90 } });
    const r = try device.card(&b, .rt, .{}, 1);
    r.instance(&b, .{ in, a }, .{ .r0 = d.resistance });
    const q1 = try device.card(&b, .em1, .{ .bf = 100, .br = 2 }, 1);
    q1.instance(&b, .{ a, a, ground }, .{ .is = 1e-14 });
    const c1 = try device.card(&b, .cnl, .{ .a = 0.1 }, 1);
    c1.instance(&b, .{ a, ground }, .{ .c0 = 100e-9 });
    return b.finish();
}

/// A 1 GHz sine of 2 V through a diode-connected npn into 1 kohm and 5 pF:
/// the load keeps `e^-0.2` of a disturbance a period, less while the diode conducts.
pub fn rectifier(gpa: Allocator) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .waveform_values = 6, .resistors = 1, .capacitors = 1, .batches = 1 });
    errdefer b.deinit();
    const in = b.node("in");
    const out = b.node("out");
    b.voltageWaveform(in, ground, .{ .sine = .{ .offset = 0, .amplitude = 2, .frequency = 1e9 } });
    const q1 = try device.card(&b, .em1, .{ .bf = 100, .br = 2 }, 1);
    q1.instance(&b, .{ in, in, out }, .{ .is = 1e-14 });
    b.capacitor(out, ground, 5e-12);
    b.resistor(out, ground, 1e3);
    return b.finish();
}

/// A resistor-loaded nMOS (20 kohm from 1.8 V, 10 fF) whose gate swings
/// from 0.55 to 1.25 V at 100 MHz: saturated and in triode every period, and
/// never cut off, where its current has a corner no harmonics resolve.
pub fn clipper(gpa: Allocator) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 2, .waveform_values = 6, .resistors = 1, .capacitors = 1, .batches = 1 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    const in = b.node("in");
    const out = b.node("out");
    b.voltageSource(vdd, ground, 1.8);
    b.voltageWaveform(in, ground, .{ .sine = .{ .offset = 0.9, .amplitude = 0.35, .frequency = 1e8 } });
    b.resistor(vdd, out, 20e3);
    const m1 = try device.card(&b, .sql, .{ .vth = 0.5, .lambda = 0.05 }, 1);
    m1.instance(&b, .{ out, in, ground }, .{ .k = 1e-3 });
    b.capacitor(out, ground, 10e-15);
    return b.finish();
}
