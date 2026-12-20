//! The ring oscillator: a stage count, a wire shape and a supply in, a
//! circuit out. An odd number of resistor-load inverters, each driving the
//! next, the last driving the first. Bare, it is the pre-layout single
//! circuit and the autonomous circuit of a periodic steady state; with RC
//! wires between its stages it is the thin post-layout class (a ring with
//! extracted wires); fed through a slow RC it is the two-time-scale
//! oscillator: the ring switches in about a stage delay (a load of 20 kOhm
//! into 10 fF, 0.2 ns) while its supply settles with a time constant of
//! 1 ms, six orders of magnitude slower.
//! Cites: build brief 4.11 (pre-layout single; post-layout thin, "chain or
//! ring with extracted RC"; periodic steady state; widely separated time
//! scales, "an oscillator with a slow envelope"); round-4 oracle report
//! (the ring decks).
//!
//! Contents:
//! - `pub const Supply = enum(u8)`: how the ring is fed.
//! - `pub const Ring = struct`: the ring's shape.
//! - `pub const supply_source: u32`: the row of its one source.
//! - `pub const envelope_ohms: f64`, `pub const envelope_farads: f64`: the slow supply's RC.
//! - `pub fn ring(gpa: Allocator, shape: Ring) Allocator.Error!Circuit`
//! - `pub fn kicked(gpa: Allocator, shape: Ring, volts: f64) Allocator.Error![]f64`: unknowns that start the ring at once.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const cells = @import("cells.zig");
const parasitics = @import("parasitics.zig");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;

/// How the ring is fed.
pub const Supply = enum(u8) {
    /// Straight from the supply source.
    ideal,
    /// Through `envelope_ohms` into a rail with `envelope_farads` to ground.
    slow_rc,
};

/// The shape of one ring.
pub const Ring = struct {
    /// Inverters in the loop: odd, so the loop has no stable logic state.
    stages: u32,
    /// RC segments of the wire into every stage's input; 0 connects the stages directly.
    segments: u32 = 0,
    supply: Supply = .ideal,
};

/// The row of the supply source in the circuit's source table.
pub const supply_source: u32 = 0;

/// The series resistance of the slow supply, in ohms.
pub const envelope_ohms: f64 = 100e3;
/// The rail's capacitance to ground under the slow supply, in farads.
pub const envelope_farads: f64 = 10e-9;

/// Builds the ring. Nodes: `vdd`, then `rail` under the slow supply, then
/// each stage's output (`o<stage>`), then the wires stage by stage
/// (`w<stage>_<segment>`, the last one the stage's input). Caller owns the
/// circuit and must `deinit` it.
/// Asserts that the stage count is odd and at least 3.
pub fn ring(gpa: Allocator, shape: Ring) Allocator.Error!Circuit {
    assert(shape.stages >= 3);
    assert(shape.stages % 2 == 1);
    const slow: u32 = @intFromBool(shape.supply == .slow_rc);
    const wired = shape.stages * shape.segments;
    const nodes = 1 + slow + shape.stages + wired;
    var builder: core.circuit.Builder = try .init(gpa, .{
        .nodes = nodes,
        .name_bytes = nodes * cells.name_bytes_max,
        .voltage_sources = 1,
        .resistors = slow + wired,
        .capacitors = slow + wired,
        .batches = cells.batch_count,
    });
    errdefer builder.deinit();
    var names: cells.Names = .{};
    const vdd = builder.node("vdd");
    builder.voltageSource(vdd, ground, cells.supply_volts);
    const rail = switch (shape.supply) {
        .ideal => vdd,
        .slow_rc => rail: {
            const rail = builder.node("rail");
            builder.resistor(vdd, rail, envelope_ohms);
            builder.capacitor(rail, ground, envelope_farads);
            break :rail rail;
        },
    };
    const gates: cells.Cells = try .open(&builder, .{ .inverters = shape.stages });
    // The outputs exist before any gate, so the first stage can read the
    // last; the builder numbers nodes in creation order.
    const first = builder.node(names.of("o", 0)).index();
    for (1..shape.stages) |stage| {
        const output = builder.node(names.of("o", @intCast(stage)));
        assert(output.index() == first + stage);
    }
    for (0..shape.stages) |stage| {
        const driver: core.circuit.NodeId = .from(first + (stage + shape.stages - 1) % shape.stages);
        const wire: parasitics.Wire = .{ .segments = shape.segments };
        const input = if (shape.segments == 0) driver else parasitics.ladder(&builder, &names, @intCast(stage), driver, wire);
        gates.inverter(&builder, rail, input, .from(first + stage));
    }
    const circuit = try builder.finish();
    assert(circuit.nodeCount() == nodes);
    return circuit;
}

/// The unknowns of `ring(shape)` one disagreement away from a logic state,
/// for a transient's start (ngspice's `uic` with every unknown given): the
/// supply nodes at `volts`, the outputs alternately low (0 V) and high
/// (`volts`) from `o0` low, so stage 0 alone sees an input that disagrees
/// with its output and the ring starts at once; every wire node at its
/// driver's output; the source's branch current 0. The order is `ring`'s:
/// the nodes in creation order, then the branch. Caller owns the slice.
/// Asserts the shape `ring` asserts.
pub fn kicked(gpa: Allocator, shape: Ring, volts: f64) Allocator.Error![]f64 {
    assert(shape.stages >= 3);
    assert(shape.stages % 2 == 1);
    const slow: u32 = @intFromBool(shape.supply == .slow_rc);
    const first = 1 + slow;
    const values = try gpa.alloc(f64, first + shape.stages * (1 + shape.segments) + 1);
    @memset(values[0..first], volts);
    for (0..shape.stages) |stage| values[first + stage] = if (stage % 2 == 0) 0 else volts;
    const wires = first + shape.stages;
    for (0..shape.stages) |stage| {
        const driver = values[first + (stage + shape.stages - 1) % shape.stages];
        @memset(values[wires + stage * shape.segments ..][0..shape.segments], driver);
    }
    values[values.len - 1] = 0;
    return values;
}
