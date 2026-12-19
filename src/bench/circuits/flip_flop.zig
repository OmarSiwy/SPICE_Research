//! The clocked flip-flop into an RC: a flip-flop count in, a circuit out. A
//! ripple counter of toggling master-slave flip-flops built from
//! resistor-load NOR gates (the analog twin of a digital flip-flop, since
//! none of the five models is digital). Each flip-flop's output drives an
//! RC, and the RC's far end clocks the next flip-flop. The first is
//! clocked by a source, held low here.
//! Cites: build brief 4.10 ("A clocked flip-flop into an RC against its
//! analog twin") and 4.11 (mixed-signal).
//!
//! Contents:
//! - `pub const Counter = struct`: the counter's shape.
//! - `pub const clock_source: u32`: the row of the clock in the circuit's source table.
//! - `pub fn counter(gpa: Allocator, shape: Counter) Allocator.Error!Circuit`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const cells = @import("cells.zig");
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;

/// The shape of one counter.
pub const Counter = struct {
    flip_flops: u32,
};

/// The row of the clock source in the circuit's source table.
pub const clock_source: u32 = 1;

/// The RC each flip-flop drives: series resistance in ohms and the
/// capacitance at its far end in farads.
const rc_ohms: f64 = 10e3;
const rc_farads: f64 = 100e-15;

/// Gates of one flip-flop: the clock's inverter and eight NOR gates.
const nors_per_flip_flop = 8;
/// Nodes of one flip-flop: the inverted clock, four per latch, the RC's far end.
const nodes_per_flip_flop = 10;

/// The four nodes of one set-reset latch of NOR gates.
const Latch = struct {
    set: NodeId,
    reset: NodeId,
    q: NodeId,
    q_bar: NodeId,

    fn create(builder: *core.circuit.Builder, names: *cells.Names, comptime prefix: []const u8, index: u32) Latch {
        return .{
            .set = builder.node(names.of(prefix ++ "s", index)),
            .reset = builder.node(names.of(prefix ++ "r", index)),
            .q = builder.node(names.of(prefix ++ "q", index)),
            .q_bar = builder.node(names.of(prefix ++ "n", index)),
        };
    }

    /// The cross-coupled pair: `q = nor(reset, q_bar)`, `q_bar = nor(set, q)`.
    fn place(latch: Latch, gates: cells.Cells, builder: *core.circuit.Builder, vdd: NodeId) void {
        assert(latch.q != latch.q_bar);
        assert(latch.set != latch.reset);
        gates.nor(builder, vdd, latch.reset, latch.q_bar, latch.q);
        gates.nor(builder, vdd, latch.set, latch.q, latch.q_bar);
    }
};

/// Builds the counter. Nodes: `vdd`, `clk`, then per flip-flop its
/// inverted clock, the master's and the slave's set, reset, output and
/// inverted output, and its RC's far end. Caller owns the circuit and
/// must `deinit` it.
/// Asserts that the counter has at least one flip-flop.
pub fn counter(gpa: Allocator, shape: Counter) Allocator.Error!Circuit {
    assert(shape.flip_flops >= 1);
    const count = shape.flip_flops;
    const nodes = 2 + nodes_per_flip_flop * count;
    var builder: core.circuit.Builder = try .init(gpa, .{
        .nodes = nodes,
        .name_bytes = nodes * cells.name_bytes_max,
        .voltage_sources = 2,
        .resistors = count,
        .capacitors = count,
        .batches = cells.batch_count,
    });
    errdefer builder.deinit();
    var names: cells.Names = .{};
    const vdd = builder.node("vdd");
    var clock = builder.node("clk");
    builder.voltageSource(vdd, ground, cells.supply_volts);
    builder.voltageSource(clock, ground, 0);
    const gates: cells.Cells = try .open(&builder, .{ .inverters = count, .nors = nors_per_flip_flop * count });

    for (0..count) |index| {
        const k: u32 = @intCast(index);
        const clock_bar = builder.node(names.of("cb", k));
        const master: Latch = .create(&builder, &names, "m", k);
        const slave: Latch = .create(&builder, &names, "s", k);
        const far = builder.node(names.of("rc", k));
        gates.inverter(&builder, vdd, clock, clock_bar);
        // The master is open while the clock is low and takes the slave's
        // inverted output: the flip-flop toggles on every rising edge.
        gates.nor(&builder, vdd, slave.q, clock, master.set);
        gates.nor(&builder, vdd, slave.q_bar, clock, master.reset);
        master.place(gates, &builder, vdd);
        // The slave is open while the clock is high and takes the master's output.
        gates.nor(&builder, vdd, master.q_bar, clock_bar, slave.set);
        gates.nor(&builder, vdd, master.q, clock_bar, slave.reset);
        slave.place(gates, &builder, vdd);
        builder.resistor(slave.q, far, rc_ohms);
        builder.capacitor(far, ground, rc_farads);
        clock = far;
    }
    const circuit = try builder.finish();
    assert(circuit.nodeCount() == nodes);
    return circuit;
}
