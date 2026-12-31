//! The CMOS chain of a production model: a stage count, an input value, a
//! wire shape and the two cards in; a circuit out. Complementary
//! inverters of a four-terminal model (BSIM4 here) in a row on a 1.2 V
//! supply, the first driven by an input source, each output the next
//! stage's input, optionally through an RC ladder: the pre-layout single
//! and post-layout thin classes of brief 4.11 with the device the research
//! timed (round 4: BSIM4, one card, ngspice 45.2).
//! Cites: build brief 2.2 and 4.11; round-4 oracle decks
//! (`pre_chain_bsim4_1k.sp`, its inverter sizes).
//!
//! Contents:
//! - `pub const Card = struct`: a card of `bench/cards/`, as `tools/cards.py` writes it.
//! - `pub const supply_volts: f64`: the CMOS supply.
//! - `pub const CmosChain = struct`: the chain's shape and cards.
//! - `pub fn cmosChain(gpa: Allocator, kind: device.Kind, shape: CmosChain) Allocator.Error!Circuit`
//! - `pub fn pulseInput(builder: *core.circuit.Builder, input: core.circuit.NodeId) void`: the switching input.
//! - `pub fn cmosLow(gpa: Allocator, shape: CmosChain) Allocator.Error![]f64`: unknowns at the input-low logic state.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const cells = @import("cells.zig");
const parasitics = @import("parasitics.zig");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;

/// A card, as `tools/cards.py` writes it: where it came from and its parameters.
pub const Card = struct {
    model: []const u8,
    deck: []const u8,
    deck_sha256: []const u8,
    line: []const u8,
    parameters: []const device.Parameter,
};

/// The CMOS supply, in volts: the round-4 decks' process.
pub const supply_volts: f64 = 1.2;

/// The shape of one chain and the cards of its two transistors.
pub const CmosChain = struct {
    stages: u32,
    /// The input source's value, in volts.
    input_volts: f64 = 0,
    /// Whether the input is `pulseInput`'s in place of `input_volts`.
    pulse: bool = false,
    /// RC segments of the wire into every stage after the first; 0 connects the stages directly.
    segments: u32 = 0,
    /// Stages after which a row ends and the next begins at the input again,
    /// so that every row switches at once; 0 for one row.
    row: u32 = 0,
    /// Toggle flip-flops in a row, the first clocked by the input: a model
    /// that keeps state beside the transistors, which it does not touch.
    dividers: u32 = 0,
    /// The pull-down's card, 0.4 um by 0.1 um as the decks size it.
    n: []const device.Parameter,
    /// The pull-up's card, 0.8 um by 0.1 um.
    p: []const device.Parameter,
};

/// Builds the chain from production model `kind`. Nodes: `vdd`, `in`, then
/// each stage's output (`o<stage>`) and its wire (`w<stage>_<segment>`),
/// then each divider's output (`d<divider>`).
/// Caller owns the circuit and must `deinit` it.
/// Asserts that the chain has a stage and that both cards are the model's:
/// a bench card that the model refuses is a bug in the bench.
pub fn cmosChain(gpa: Allocator, kind: device.Kind, shape: CmosChain) Allocator.Error!Circuit {
    assert(shape.stages >= 1);
    const wired = (shape.stages - 1) * shape.segments;
    const nodes = 2 + shape.stages + wired + shape.dividers;
    var builder: core.circuit.Builder = try .init(gpa, .{
        .nodes = nodes,
        .name_bytes = nodes * cells.name_bytes_max,
        .voltage_sources = 2,
        .waveform_values = if (shape.pulse) 7 else 0,
        .resistors = wired,
        .capacitors = wired,
        .batches = 2 + @as(u16, @intFromBool(shape.dividers > 0)),
    });
    errdefer builder.deinit();
    const pull_down = try prepared(gpa, kind, shape.n, &.{ .{ .name = "w", .value = 0.4e-6 }, .{ .name = "l", .value = 0.1e-6 } });
    defer gpa.free(pull_down);
    const pull_up = try prepared(gpa, kind, shape.p, &.{ .{ .name = "w", .value = 0.8e-6 }, .{ .name = "l", .value = 0.1e-6 } });
    defer gpa.free(pull_up);
    const downs = try device.productionCard(&builder, kind, pull_down, shape.stages);
    const ups = try device.productionCard(&builder, kind, pull_up, shape.stages);
    var names: cells.Names = .{};
    const vdd = builder.node("vdd");
    const input = builder.node("in");
    builder.voltageSource(vdd, ground, supply_volts);
    if (shape.pulse) {
        pulseInput(&builder, input);
    } else builder.voltageSource(input, ground, shape.input_volts);
    var drive = input;
    for (0..shape.stages) |stage| {
        if (shape.row != 0 and stage % shape.row == 0) drive = input;
        const gate = if (stage == 0 or shape.segments == 0) drive else parasitics.ladder(&builder, &names, @intCast(stage), drive, .{ .segments = shape.segments });
        const output = builder.node(names.of("o", @intCast(stage)));
        downs.instance(&builder, &.{ output, gate, ground, ground }, &.{}) catch unreachable;
        ups.instance(&builder, &.{ output, gate, vdd, vdd }, &.{}) catch unreachable;
        drive = output;
    }
    if (shape.dividers > 0) {
        const divider = try device.card(&builder, .toggle, .{ .threshold = supply_volts / 2, .high = supply_volts, .capacitance = 1e-14 }, shape.dividers);
        var clock = input;
        for (0..shape.dividers) |index| {
            const output = builder.node(names.of("d", @intCast(index)));
            divider.instance(&builder, .{ clock, output }, .{});
            clock = output;
        }
    }
    const circuit = try builder.finish();
    assert(circuit.nodeCount() == nodes);
    return circuit;
}

/// Drives `input` with the pulse train of the transient fixture's CMOS
/// chain (`tests/fixtures/ngspice_transient.py`): 0 V to the supply after
/// 0.1 ns, 50 ps edges, 0.45 ns high, period 1 ns.
pub fn pulseInput(builder: *core.circuit.Builder, input: core.circuit.NodeId) void {
    builder.voltageWaveform(input, ground, .{ .pulse = .{ .low = 0, .high = supply_volts, .delay = 0.1e-9, .rise = 50e-12, .fall = 50e-12, .width = 0.45e-9, .period = 1e-9 } });
}

/// The unknowns of `cmosChain(shape)` at the logic state a low input
/// gives, for a transient's start (ngspice's `uic` with every unknown
/// given): `vdd` at the supply, `in` at 0 V, the outputs alternately high
/// and low from `o0` high, every wire node at its driver's output, both
/// branch currents 0. The order is `cmosChain`'s: the nodes in creation
/// order (`vdd`, `in`, `o0`, then per stage its wire and its output), then
/// the two branches. Caller owns the slice.
/// Asserts the shape `cmosChain` asserts, in one row and without dividers.
pub fn cmosLow(gpa: Allocator, shape: CmosChain) Allocator.Error![]f64 {
    assert(shape.stages >= 1);
    assert(shape.dividers == 0 and shape.row == 0);
    const values = try gpa.alloc(f64, 2 + shape.stages + (shape.stages - 1) * shape.segments + 2);
    values[0] = supply_volts;
    values[1] = 0;
    var next: usize = 2;
    var driver: f64 = 0;
    for (0..shape.stages) |stage| {
        if (stage > 0) {
            @memset(values[next..][0..shape.segments], driver);
            next += shape.segments;
        }
        driver = if (stage % 2 == 0) supply_volts else 0;
        values[next] = driver;
        next += 1;
    }
    @memset(values[next..], 0);
    assert(next + 2 == values.len);
    return values;
}

// ---- private ----

/// The prepared card of `kind` from `parameters` and `geometry`, which the
/// caller frees with `gpa`. A card the model refuses is a bug in the bench.
fn prepared(gpa: Allocator, kind: device.Kind, parameters: []const device.Parameter, geometry: []const device.Parameter) Allocator.Error![]f64 {
    return device.prepare(gpa, kind, parameters, geometry) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => unreachable,
    };
}
