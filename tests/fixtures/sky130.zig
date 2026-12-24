//! SkyWater's own cards as a circuit, for the suites that run one: the
//! kit's two 1.8 V transistors of `models/cards/` in, inverters in a row
//! out, as the deck `sky130_chain` of `ngspice_transient.py` has them.
//!
//! Contents:
//! - `pub const nfet`, `pub const pfet`: the instance parameters of the inverter's two transistors.
//! - `pub fn chain(gpa: Allocator, stages: u32) !Circuit`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const cards = @import("model_cards");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;

/// The two transistors of the kit's inverter: their width, length, junctions, no squares of diffusion and no noise
/// asked, which leaves three inner nodes and is a kernel's shape.
pub const nfet = sized(1e-6, 0.265e-12, 2.53e-6);
pub const pfet = sized(2e-6, 0.53e-12, 4.53e-6);

/// `stages` inverters in a row on a 1.8 V supply, 2 fF at each output, a pulse at the input.
pub fn chain(gpa: Allocator, stages: u32) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = stages + 2, .name_bytes = 8 * (stages + 2), .voltage_sources = 2, .waveform_values = 7, .capacitors = stages, .batches = 2 });
    errdefer b.deinit();
    const pull_down = try device.prepare(gpa, .bsim4va, cards.sky130_nfet_01v8.parameters, &nfet);
    defer gpa.free(pull_down);
    const pull_up = try device.prepare(gpa, .bsim4va, cards.sky130_pfet_01v8.parameters, &pfet);
    defer gpa.free(pull_up);
    const downs = try device.productionCard(&b, .bsim4va, pull_down, stages);
    const ups = try device.productionCard(&b, .bsim4va, pull_up, stages);
    const vdd = b.node("vdd");
    var gate = b.node("in");
    b.voltageSource(vdd, ground, 1.8);
    b.voltageWaveform(gate, ground, .{ .pulse = .{ .low = 0, .high = 1.8, .delay = 0.1e-9, .rise = 50e-12, .fall = 50e-12, .width = 0.45e-9, .period = 1e-9 } });
    var buffer: [8]u8 = undefined;
    for (0..stages) |stage| {
        const out = b.node(std.fmt.bufPrint(&buffer, "o{}", .{stage}) catch unreachable);
        try downs.instance(&b, &.{ out, gate, ground, ground }, &.{});
        try ups.instance(&b, &.{ out, gate, vdd, vdd }, &.{});
        b.capacitor(out, ground, 2e-15);
        gate = out;
    }
    return b.finish();
}

// ---- private ----

fn sized(comptime width: f64, comptime area: f64, comptime perimeter: f64) [9]device.Parameter {
    return .{
        .{ .name = "w", .value = width },      .{ .name = "l", .value = 0.15e-6 },
        .{ .name = "ad", .value = area },      .{ .name = "as", .value = area },
        .{ .name = "pd", .value = perimeter }, .{ .name = "ps", .value = perimeter },
        .{ .name = "nrd", .value = 0 },        .{ .name = "nrs", .value = 0 },
        .{ .name = "tnoimod", .value = 0 },
    };
}
