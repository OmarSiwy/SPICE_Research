//! The driven junction ladder: a section count in, a circuit out. A sine
//! source drives an RC ladder whose every node holds a junction to ground
//! (EM1, base and collector tied), so the ladder is mildly nonlinear near
//! its drive and almost linear at its far end: round 3's workload for the
//! harmonic-balance preconditioners, the periodic steady state of a driven
//! circuit.
//! Cites: round 3 `timescales/REPORT.md` 3.1 (a driven diode-RC ladder,
//! block-diagonal preconditioning in harmonics); circuit-sim-by-hand
//! `analyses/07-harmonic-balance.md` section 2 (the diode bench it repeats).
//!
//! Contents:
//! - `pub const Ladder = struct`: the ladder's shape.
//! - `pub const drive_hertz`: the drive's frequency.
//! - `pub fn ladder(gpa: Allocator, shape: Ladder) Allocator.Error!Circuit`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const cells = @import("cells.zig");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;

/// The shape of one ladder.
pub const Ladder = struct { sections: u32 };

/// The drive's frequency, in hertz: a period of 100 us against sections of 10 us.
pub const drive_hertz: f64 = 1e4;

/// Each section's series resistance in ohms, and its node's capacitance in farads.
const section_ohms: f64 = 1e3;
const section_farads: f64 = 10e-9;

/// Builds the ladder. Nodes: `in`, then each section's far end `n<i>`.
/// The source is `0.6 + 0.3 cos(2 pi f t)` volts. Caller owns the circuit
/// and must `deinit` it. Asserts at least one section.
pub fn ladder(gpa: Allocator, shape: Ladder) Allocator.Error!Circuit {
    assert(shape.sections >= 1);
    const nodes = 1 + shape.sections;
    var builder: core.circuit.Builder = try .init(gpa, .{
        .nodes = nodes,
        .name_bytes = nodes * cells.name_bytes_max,
        .voltage_sources = 1,
        .waveform_values = 6,
        .resistors = shape.sections,
        .capacitors = shape.sections,
        .batches = 1,
    });
    errdefer builder.deinit();
    var names: cells.Names = .{};
    var previous = builder.node("in");
    builder.voltageWaveform(previous, ground, .{ .sine = .{ .offset = 0.6, .amplitude = 0.3, .frequency = drive_hertz, .phase = 90 } });
    const junctions = try device.card(&builder, .em1, .{ .bf = 100, .br = 2 }, shape.sections);
    for (0..shape.sections) |index| {
        const node = builder.node(names.of("n", @intCast(index)));
        builder.resistor(previous, node, section_ohms);
        builder.capacitor(node, ground, section_farads);
        junctions.instance(&builder, .{ node, node, ground }, .{ .is = 1e-14 });
        previous = node;
    }
    const circuit = try builder.finish();
    assert(circuit.nodeCount() == nodes);
    return circuit;
}
