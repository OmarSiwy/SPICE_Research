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
    /// RC segments of the wire into every stage after the first; 0 connects the stages directly.
    segments: u32 = 0,
    /// The pull-down's card, 0.4 um by 0.1 um as the decks size it.
    n: []const device.Parameter,
    /// The pull-up's card, 0.8 um by 0.1 um.
    p: []const device.Parameter,
};

/// Builds the chain from production model `kind`. Nodes: `vdd`, `in`, then
/// each stage's output (`o<stage>`) and its wire (`w<stage>_<segment>`).
/// Caller owns the circuit and must `deinit` it.
/// Asserts that the chain has a stage and that both cards are the model's:
/// a bench card that the model refuses is a bug in the bench.
pub fn cmosChain(gpa: Allocator, kind: device.Kind, shape: CmosChain) Allocator.Error!Circuit {
    assert(shape.stages >= 1);
    const wired = (shape.stages - 1) * shape.segments;
    const nodes = 2 + shape.stages + wired;
    var builder: core.circuit.Builder = try .init(gpa, .{
        .nodes = nodes,
        .name_bytes = nodes * cells.name_bytes_max,
        .voltage_sources = 2,
        .resistors = wired,
        .capacitors = wired,
        .batches = 2,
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
    builder.voltageSource(input, ground, shape.input_volts);
    var drive = input;
    for (0..shape.stages) |stage| {
        const gate = if (stage == 0 or shape.segments == 0) drive else parasitics.ladder(&builder, &names, @intCast(stage), drive, .{ .segments = shape.segments });
        const output = builder.node(names.of("o", @intCast(stage)));
        downs.instance(&builder, &.{ output, gate, ground, ground }, &.{}) catch unreachable;
        ups.instance(&builder, &.{ output, gate, vdd, vdd }, &.{}) catch unreachable;
        drive = output;
    }
    const circuit = try builder.finish();
    assert(circuit.nodeCount() == nodes);
    return circuit;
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
