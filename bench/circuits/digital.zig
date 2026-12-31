//! The ripple counter of digital primitives: a flip-flop count and a
//! wiring in, a circuit out. A clock source drives the first toggle
//! flip-flop; each flip-flop's output clocks the next, straight or through
//! an RC, so flip-flop `i` divides the clock by `2^(i+1)` and the outputs
//! read the count. The flip-flops are the `toggle` primitive with its
//! bridge (thresholds in, a drive and a pin capacitance out), so the
//! analog transient carries only the clock, the outputs and the wires,
//! while the flip-flops' bits are committed state. The clock's period and
//! edges and the bridge's card are this file's constants; a transient
//! watches each flip-flop's clock pin at `watch_volts`.
//! Cites: build brief 4.7 (a digital block reaches the solver through
//! breakpoints, crossings and its bridge stamps) and 4.11 (mixed-signal, a
//! clocked flip-flop into an RC); circuit-sim-by-hand
//! `analyses/11-relaxation-and-event-driven.md` (event-driven simulation).
//!
//! Contents:
//! - `pub const Ripple = struct`: the counter's shape.
//! - `pub const clock_period`, `pub const clock_edge`, `pub const clock_delay`: the clock source.
//! - `pub const threshold_volts`, `pub const watch_volts`, `pub const drive_siemens`, `pub const pin_farads`: the bridge.
//! - `pub fn ripple(gpa: Allocator, shape: Ripple) Allocator.Error!Circuit`
//! - `pub fn clockPin(circuit: *const Circuit, stage: u32) core.circuit.NodeId`: the node clocking flip-flop `stage`.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const cells = @import("cells.zig");
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;

/// The shape of one counter.
pub const Ripple = struct {
    flip_flops: u32,
    /// Whether each output reaches the next clock pin through an RC (`rc_ohms`, `rc_farads`).
    wired: bool = false,
};

/// The clock's period, in seconds.
pub const clock_period: f64 = 20e-9;
/// The clock's rise and fall times, in seconds.
pub const clock_edge: f64 = 0.5e-9;
/// The clock's first rise starts here, in seconds.
pub const clock_delay: f64 = 1e-9;
/// The flip-flops' logic threshold: half the supply.
pub const threshold_volts: f64 = cells.supply_volts / 2;
/// Where a transient watches a clock pin: a microvolt above the threshold,
/// so the point a located crossing cuts the step at already reads high.
pub const watch_volts: f64 = threshold_volts + 1e-6;
/// The bridge's drive conductance, in siemens.
pub const drive_siemens: f64 = 1e-3;
/// The bridge's pin capacitance, in farads: edges of 1 ns.
pub const pin_farads: f64 = 1e-12;

/// The RC between an output and the next clock pin when wired.
const rc_ohms: f64 = 1e3;
const rc_farads: f64 = 0.5e-12;

/// Builds the counter. Nodes: `clk`, then per flip-flop its output `q<i>`
/// and, when wired, the RC's far end `w<i>`. Caller owns the circuit and
/// must `deinit` it. Asserts at least one flip-flop.
pub fn ripple(gpa: Allocator, shape: Ripple) Allocator.Error!Circuit {
    assert(shape.flip_flops >= 1);
    const count = shape.flip_flops;
    const wires: u32 = if (shape.wired) count else 0;
    const nodes = 1 + count + wires;
    var builder: core.circuit.Builder = try .init(gpa, .{
        .nodes = nodes,
        .name_bytes = nodes * cells.name_bytes_max,
        .voltage_sources = 1,
        .waveform_values = 7,
        .resistors = wires,
        .capacitors = wires,
        .batches = 1,
    });
    errdefer builder.deinit();
    var names: cells.Names = .{};
    var clock = builder.node("clk");
    builder.voltageWaveform(clock, ground, .{ .pulse = .{
        .low = 0,
        .high = cells.supply_volts,
        .delay = clock_delay,
        .rise = clock_edge,
        .fall = clock_edge,
        .width = clock_period / 2 - clock_edge,
        .period = clock_period,
    } });
    const flip_flops = try device.card(&builder, .toggle, .{
        .threshold = threshold_volts,
        .low = 0,
        .high = cells.supply_volts,
        .conductance = drive_siemens,
        .capacitance = pin_farads,
    }, count);
    for (0..count) |index| {
        const out = builder.node(names.of("q", @intCast(index)));
        flip_flops.instance(&builder, .{ clock, out }, .{});
        clock = out;
        if (!shape.wired) continue;
        const far = builder.node(names.of("w", @intCast(index)));
        builder.resistor(out, far, rc_ohms);
        builder.capacitor(far, ground, rc_farads);
        clock = far;
    }
    const circuit = try builder.finish();
    assert(circuit.nodeCount() == nodes);
    return circuit;
}

/// The node clocking flip-flop `stage` of a counter `ripple` built:
/// `clk`, or the output (or its wire's far end) of the one before.
/// Asserts the stage exists.
pub fn clockPin(circuit: *const Circuit, stage: u32) NodeId {
    const wired = circuit.resistors.siemens.len != 0;
    const per_stage: u32 = if (wired) 2 else 1;
    assert(1 + per_stage * stage < circuit.nodeCount());
    return if (stage == 0) .from(0) else .from(per_stage * stage);
}
