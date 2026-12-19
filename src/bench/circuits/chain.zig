//! The inverter chain: a stage count and an input value in, a circuit out.
//! Resistor-load inverters in a row, the first driven by an input source,
//! each output the next stage's input: the deep chain whose cold operating
//! point the research timed on ngspice (31 to 552 iterations from 50 to
//! 10,000 stages, 1,511 at 200 stages with a mid-rail input).
//! Cites: build brief 2.5 (the win table's cold-operating-point row) and
//! 4.11 (cold operating point on a deep chain).
//!
//! Contents:
//! - `pub const Chain = struct`: the chain's shape.
//! - `pub const supply_source: u32`, `pub const input_source: u32`: the rows of its two sources.
//! - `pub fn chain(gpa: Allocator, shape: Chain) Allocator.Error!Circuit`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const cells = @import("cells.zig");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;

/// The shape of one chain.
pub const Chain = struct {
    stages: u32,
    /// The input source's value, in volts.
    input_volts: f64 = 0,
};

/// The row of the supply source in the circuit's source table.
pub const supply_source: u32 = 0;
/// The row of the input source in the circuit's source table.
pub const input_source: u32 = 1;

/// Builds the chain. Nodes: `vdd`, `in`, then each stage's output
/// (`o<stage>`). Caller owns the circuit and must `deinit` it.
/// Asserts that the chain has at least one stage.
pub fn chain(gpa: Allocator, shape: Chain) Allocator.Error!Circuit {
    assert(shape.stages >= 1);
    const nodes = 2 + shape.stages;
    var builder: core.circuit.Builder = try .init(gpa, .{
        .nodes = nodes,
        .name_bytes = nodes * cells.name_bytes_max,
        .voltage_sources = 2,
        .batches = cells.batch_count,
    });
    errdefer builder.deinit();
    var names: cells.Names = .{};
    const vdd = builder.node("vdd");
    const input = builder.node("in");
    builder.voltageSource(vdd, ground, cells.supply_volts);
    builder.voltageSource(input, ground, shape.input_volts);
    const gates: cells.Cells = try .open(&builder, .{ .inverters = shape.stages });
    var drive = input;
    for (0..shape.stages) |stage| {
        const output = builder.node(names.of("o", @intCast(stage)));
        gates.inverter(&builder, vdd, drive, output);
        drive = output;
    }
    const circuit = try builder.finish();
    assert(circuit.nodeCount() == nodes);
    return circuit;
}
