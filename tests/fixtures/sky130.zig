//! SkyWater's own cards as a circuit, for the suites that run one: the
//! kit's two 1.8 V transistors of `models/cards/` in, inverters in a row
//! out, as the deck `sky130_chain` of `ngspice_transient.py` has them.
//!
//! Contents:
//! - `pub fn nfet(drawn: bool) [9]device.Parameter`, `pub fn pfet(drawn: bool) [9]device.Parameter`: the instance parameters of the inverter's two transistors.
//! - `pub fn chain(gpa: Allocator, stages: u32, drawn: bool) !Circuit`, `pub fn ownWidths(gpa: Allocator, stages: u32) !Circuit`, `pub fn cells(gpa: Allocator, count: u32) !Circuit`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const cards = @import("model_cards");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;

/// The two transistors of the kit's inverter: their width, length and junctions, and no noise asked, which is a kernel's
/// shape. Without squares of diffusion three inner nodes are left; `drawn` as a layout has them, 0.29 um of it at
/// either end of the gate, five.
pub fn nfet(drawn: bool) [9]device.Parameter {
    return if (drawn) sized(1e-6, 0.29e-12, 2.58e-6, 0.29) else sized(1e-6, 0.265e-12, 2.53e-6, 0);
}

pub fn pfet(drawn: bool) [9]device.Parameter {
    return if (drawn) sized(2e-6, 0.58e-12, 4.58e-6, 0.145) else sized(2e-6, 0.53e-12, 4.53e-6, 0);
}

/// `stages` inverters in a row on a 1.8 V supply, 2 fF at each output, a pulse at the input.
pub fn chain(gpa: Allocator, stages: u32, drawn: bool) !Circuit {
    return row(gpa, stages, drawn, stages);
}

/// The same as drawn, every transistor a little wider than the one before: a geometry, and so a batch, of its own.
pub fn ownWidths(gpa: Allocator, stages: u32) !Circuit {
    return row(gpa, stages, true, 1);
}

/// `count` memory cells of the drawn inverters on a 1.8 V supply, nodes `q` and `b` and their number, at each of them 1 fF
/// and a pass transistor to the supply that is off: the deck `sky130_cells` of `ngspice_transient.py`.
pub fn cells(gpa: Allocator, count: u32) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2 * count + 1, .name_bytes = 8 * (2 * count + 1), .voltage_sources = 1, .capacitors = 2 * count, .batches = 2 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    b.voltageSource(vdd, ground, 1.8);
    const pull_down = try cardOf(gpa, cards.sky130_nfet_01v8.parameters, nfet(true), 0);
    defer gpa.free(pull_down);
    const pull_up = try cardOf(gpa, cards.sky130_pfet_01v8.parameters, pfet(true), 0);
    defer gpa.free(pull_up);
    const downs = try device.productionCard(&b, .bsim4va, pull_down, 4 * count);
    const ups = try device.productionCard(&b, .bsim4va, pull_up, 2 * count);
    var buffer: [16]u8 = undefined;
    for (0..count) |cell| {
        const pair = [2]core.circuit.NodeId{ b.node(std.fmt.bufPrint(buffer[0..8], "q{}", .{cell}) catch unreachable), b.node(std.fmt.bufPrint(buffer[8..], "b{}", .{cell}) catch unreachable) };
        for (pair, [2]core.circuit.NodeId{ pair[1], pair[0] }) |out, gate| {
            try downs.instance(&b, &.{ out, gate, ground, ground }, &.{});
            try downs.instance(&b, &.{ vdd, ground, out, ground }, &.{});
            try ups.instance(&b, &.{ out, gate, vdd, vdd }, &.{});
            b.capacitor(out, ground, 1e-15);
        }
    }
    return b.finish();
}

// ---- private ----

/// `chain`, `alike` inverters in a row with the same two cards.
fn row(gpa: Allocator, stages: u32, drawn: bool, alike: u32) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = stages + 2, .name_bytes = 8 * (stages + 2), .voltage_sources = 2, .waveform_values = 7, .capacitors = stages, .batches = @intCast(2 * @divExact(stages, alike)) });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    var gate = b.node("in");
    b.voltageSource(vdd, ground, 1.8);
    b.voltageWaveform(gate, ground, .{ .pulse = .{ .low = 0, .high = 1.8, .delay = 0.1e-9, .rise = 50e-12, .fall = 50e-12, .width = 0.45e-9, .period = 1e-9 } });
    var buffer: [8]u8 = undefined;
    for (0..@divExact(stages, alike)) |group| {
        const pull_down = try cardOf(gpa, cards.sky130_nfet_01v8.parameters, nfet(drawn), group);
        defer gpa.free(pull_down);
        const pull_up = try cardOf(gpa, cards.sky130_pfet_01v8.parameters, pfet(drawn), group);
        defer gpa.free(pull_up);
        const downs = try device.productionCard(&b, .bsim4va, pull_down, alike);
        const ups = try device.productionCard(&b, .bsim4va, pull_up, alike);
        for (0..alike) |k| {
            const out = b.node(std.fmt.bufPrint(&buffer, "o{}", .{group * alike + k}) catch unreachable);
            try downs.instance(&b, &.{ out, gate, ground, ground }, &.{});
            try ups.instance(&b, &.{ out, gate, vdd, vdd }, &.{});
            b.capacitor(out, ground, 2e-15);
            gate = out;
        }
    }
    return b.finish();
}

/// The model card of `parameters` at `size`, `group` ten-thousandths wider. The caller owns it.
fn cardOf(gpa: Allocator, parameters: []const device.Parameter, size: [9]device.Parameter, group: usize) ![]f64 {
    var wider = size;
    wider[0].value *= 1 + 1e-4 * @as(f64, @floatFromInt(group));
    return device.prepare(gpa, .bsim4va, parameters, &wider);
}

fn sized(width: f64, area: f64, perimeter: f64, squares: f64) [9]device.Parameter {
    return .{
        .{ .name = "w", .value = width },      .{ .name = "l", .value = 0.15e-6 },
        .{ .name = "ad", .value = area },      .{ .name = "as", .value = area },
        .{ .name = "pd", .value = perimeter }, .{ .name = "ps", .value = perimeter },
        .{ .name = "nrd", .value = squares },  .{ .name = "nrs", .value = squares },
        .{ .name = "tnoimod", .value = 0 },
    };
}
