//! Circuits of five stages that two suites each solve: BSIM4's inverters
//! against ngspice at rest and in time, and an amplifier whose poles and
//! zeros are known.
//! Cites: `tests/fixtures/ngspice_static.py` and `ngspice_transient.py` (the same decks).
//!
//! Contents:
//! - `pub const count`: the stages of each.
//! - `pub fn bsim4Chain(gpa: Allocator, input: core.circuit.waveform.Shape) !Circuit`
//! - `pub fn amplifier(gpa: Allocator, bridged: bool) !Circuit`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const cards = @import("fixtures/models/circuits.zig").cards;
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;

pub const count = 5;

/// Five CMOS inverters of the production BSIM4 on the round-4 cards from 1.2 V, as the
/// generators' `bsim4_chain` deck, the first gate at `input`: each transistor its own geometry,
/// so one card (and one batch) per polarity.
pub fn bsim4Chain(gpa: Allocator, input: core.circuit.waveform.Shape) !Circuit {
    const geometry_n: []const device.Parameter = &.{ .{ .name = "w", .value = 0.4e-6 }, .{ .name = "l", .value = 0.1e-6 }, .{ .name = "ad", .value = 0.1e-12 }, .{ .name = "as", .value = 0.1e-12 }, .{ .name = "pd", .value = 1.3e-6 }, .{ .name = "ps", .value = 1.3e-6 } };
    const geometry_p: []const device.Parameter = &.{ .{ .name = "w", .value = 0.8e-6 }, .{ .name = "l", .value = 0.1e-6 }, .{ .name = "ad", .value = 0.2e-12 }, .{ .name = "as", .value = 0.2e-12 }, .{ .name = "pd", .value = 2.1e-6 }, .{ .name = "ps", .value = 2.1e-6 } };
    const n_card = try device.prepare(gpa, .bsim4va, cards.bsim4_nch.parameters, geometry_n);
    defer gpa.free(n_card);
    const p_card = try device.prepare(gpa, .bsim4va, cards.bsim4_pch.parameters, geometry_p);
    defer gpa.free(p_card);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2 + count, .name_bytes = 32, .voltage_sources = 2, .waveform_values = 8, .batches = 2 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    const in = b.node("in");
    b.voltageSource(vdd, ground, 1.2);
    b.voltageWaveform(in, ground, input);
    const downs = try device.productionCard(&b, .bsim4va, n_card, count);
    const ups = try device.productionCard(&b, .bsim4va, p_card, count);
    var previous = in;
    for (0..count) |stage| {
        var name: [2]u8 = .{ 's', '1' + @as(u8, @intCast(stage)) };
        const out = b.node(&name);
        try downs.instance(&b, &.{ out, previous, ground, ground }, &.{});
        try ups.instance(&b, &.{ out, previous, vdd, vdd }, &.{});
        previous = out;
    }
    return b.finish();
}

/// Five square-law inverting stages, each biased at 1 V in and out (vov = 0.5 V, 0.25 mA through 16 kOhm
/// from 5 V), each with a load and a gate-to-drain capacitor; `bridged`, 20 kOhm join two of them.
pub fn amplifier(gpa: Allocator, bridged: bool) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2 + count, .name_bytes = 32, .voltage_sources = 2, .resistors = count + 1, .capacitors = 2 * count, .batches = 1 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    var nodes: [count + 1]core.circuit.NodeId = undefined;
    for (&nodes, 0..) |*node, k| node.* = b.node(&.{ 's', '0' + @as(u8, @intCast(k)) });
    b.voltageSource(vdd, ground, 5);
    b.voltageSource(nodes[0], ground, 1);
    const card = try device.card(&b, .sql, .{ .vth = 0.5 }, count);
    for (nodes[0..count], nodes[1..], 1..) |gate, drain, k| {
        const step: f64 = @floatFromInt(k);
        card.instance(&b, .{ drain, gate, ground }, .{ .k = 2e-3 });
        b.resistor(vdd, drain, 16e3);
        b.capacitor(drain, ground, 1e-14 * step);
        b.capacitor(gate, drain, 1e-15 / step);
    }
    if (bridged) b.resistor(nodes[2], nodes[4], 20e3);
    return b.finish();
}
