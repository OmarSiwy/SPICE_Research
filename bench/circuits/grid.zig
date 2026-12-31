//! A production model's CMOS logic on extracted supply meshes: a shape and
//! two cards in, a circuit out. `rows` chains of `stages` inverters, every
//! pull-up's source on a point of an RC mesh fed by the supply at one
//! corner and every pull-down's on a point of a second mesh fed by a 0 V
//! source, each wire between stages an RC ladder, and each wire coupled to
//! the next row's by a capacitor at every segment. The structure N2 is
//! registered for (brief 2.5 item 5): supply meshes stiff against their
//! taps, cells and wires coupled sideways by capacitors that nothing else
//! joins. Values are stand-ins of the right order, not extracted numbers.
//! Cites: build brief 2.5 ("Post-layout: what real structure changed"),
//! 4.11; round 4 `bigdesigns/lib.py` (`Ckt`: rails, coupling capacitors
//! between neighbouring wires).
//!
//! Contents:
//! - `pub const Feed = enum`: what holds the grid's supplies.
//! - `pub const CmosGrid = struct`: the grid's shape and cards.
//! - `pub fn cmosGrid(gpa: Allocator, kind: device.Kind, shape: CmosGrid) Allocator.Error!Circuit`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const cells = @import("cells.zig");
const parasitics = @import("parasitics.zig");
const cmos = @import("cmos.zig");
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;

/// What holds the grid's supplies at their first points. Square-law
/// transistors stand for the regulator's: 1 A/V^2 passes, `vth` 0.5 V.
pub const Feed = enum {
    /// Ideal sources: the supply on one mesh, 0 V on the other.
    source,
    /// The supply through an nMOS source follower from 2.5 V, its gate at 1.8 V.
    follower,
    /// The follower's gate driven by a common-source stage that reads the
    /// rail (10 kohm from 2.5 V): a loop that settles near the supply.
    regulator,
    /// The supply through an inductor with no resistance.
    inductor,
    /// An ideal supply, and the other mesh on a transistor in saturation
    /// that sinks 3.5 mA.
    sink,
};

/// The shape of one grid and the cards of its two transistors.
pub const CmosGrid = struct {
    rows: u32,
    stages: u32,
    /// RC segments of the wire into every stage after the first.
    segments: u32,
    /// The capacitor between two neighbouring rows' wires at each segment, in farads.
    coupling_farads: f64 = 0.5e-15,
    /// Every row's input, in volts.
    input_volts: f64 = 0,
    /// Whether the input is `cmos.pulseInput`'s in place of `input_volts`.
    pulse: bool = false,
    /// A load between the two meshes at every point, in ohms, so that the
    /// supplies drop along them at an operating point; null for none.
    load_ohms: ?f64 = null,
    /// What holds the two meshes.
    feed: Feed = .source,
    /// The pull-down's card, 0.4 um by 0.1 um.
    n: []const device.Parameter,
    /// The pull-up's card, 0.8 um by 0.1 um.
    p: []const device.Parameter,
};

/// Builds the grid from production model `kind`, every row's input held
/// at `input_volts`, or pulsed. Nodes: both meshes (`p<row>_<stage>`), `vdd`'s pad is the first
/// supply point, `in`, then row by row each stage's wire and output.
/// Caller owns the circuit and must `deinit` it.
/// Asserts at least one row, one stage and one segment.
pub fn cmosGrid(gpa: Allocator, kind: device.Kind, shape: CmosGrid) Allocator.Error!Circuit {
    assert(shape.rows >= 1);
    assert(shape.stages >= 1);
    assert(shape.segments >= 1);
    const points = shape.rows * shape.stages;
    const wired = shape.rows * (shape.stages - 1) * shape.segments;
    // Beside the grid's own nodes, 2.5 V and a gate (`feed`).
    const nodes = 2 * points + 1 + points + wired + 2;
    const mesh_resistors = 2 * (shape.rows * (shape.stages - 1) + (shape.rows - 1) * shape.stages);
    var builder: core.circuit.Builder = try .init(gpa, .{
        .nodes = nodes,
        .name_bytes = nodes * cells.name_bytes_max,
        .voltage_sources = 5,
        .waveform_values = if (shape.pulse) 7 else 0,
        .resistors = mesh_resistors + wired + 1 + if (shape.load_ohms != null) points else 0,
        .capacitors = 2 * points + 2 * wired,
        .batches = 3,
    });
    errdefer builder.deinit();
    const pull_down = try prepared(gpa, kind, shape.n, &.{ .{ .name = "w", .value = 0.4e-6 }, .{ .name = "l", .value = 0.1e-6 } });
    defer gpa.free(pull_down);
    const pull_up = try prepared(gpa, kind, shape.p, &.{ .{ .name = "w", .value = 0.8e-6 }, .{ .name = "l", .value = 0.1e-6 } });
    defer gpa.free(pull_up);
    const downs = try device.productionCard(&builder, kind, pull_down, points);
    const ups = try device.productionCard(&builder, kind, pull_up, points);
    var names: cells.Names = .{};
    const supplies = try gpa.alloc(NodeId, 2 * points);
    defer gpa.free(supplies);
    const vdd = supplies[0..points];
    const vss = supplies[points..];
    parasitics.mesh(&builder, &names, shape.stages, .{}, vdd);
    parasitics.mesh(&builder, &names, shape.stages, .{}, vss);
    try feedMeshes(&builder, shape.feed, vdd[0], vss[0]);
    const input = builder.node("in");
    if (shape.pulse) cmos.pulseInput(&builder, input) else builder.voltageSource(input, ground, shape.input_volts);
    if (shape.load_ohms) |ohms| for (vdd, vss) |high, low| builder.resistor(high, low, ohms);

    // Each row's wires, kept to couple the next row's to them segment by segment.
    const wires = try gpa.alloc(NodeId, 2 * (shape.stages - 1) * shape.segments);
    defer gpa.free(wires);
    const per_row = (shape.stages - 1) * shape.segments;
    for (0..shape.rows) |row| {
        const previous = wires[(row % 2) * per_row ..][0..per_row];
        const current = wires[((row + 1) % 2) * per_row ..][0..per_row];
        var drive = input;
        for (0..shape.stages) |stage| {
            var gate = drive;
            if (stage > 0) for (0..shape.segments) |segment| {
                const node = builder.node(names.of2("w", @intCast(row * shape.stages + stage), @intCast(segment)));
                builder.resistor(gate, node, 50);
                builder.capacitor(node, ground, 1e-15);
                const at = (stage - 1) * shape.segments + segment;
                current[at] = node;
                if (row > 0) builder.capacitor(previous[at], node, shape.coupling_farads);
                gate = node;
            };
            const output = builder.node(names.of("o", @intCast(row * shape.stages + stage)));
            const point = row * shape.stages + stage;
            downs.instance(&builder, &.{ output, gate, vss[point], vss[point] }, &.{}) catch unreachable;
            ups.instance(&builder, &.{ output, gate, vdd[point], vdd[point] }, &.{}) catch unreachable;
            drive = output;
        }
    }
    const circuit = try builder.finish();
    assert(circuit.nodeCount() <= nodes);
    return circuit;
}

// ---- private ----

/// Holds the meshes' first points `vdd` and `vss` as `feed` says.
fn feedMeshes(builder: *core.circuit.Builder, feed: Feed, vdd: NodeId, vss: NodeId) Allocator.Error!void {
    if (feed != .sink) builder.voltageSource(vss, ground, 0);
    switch (feed) {
        .source => builder.voltageSource(vdd, ground, cmos.supply_volts),
        .follower, .regulator => {
            const raw = builder.node("raw");
            const gate = builder.node("gate");
            builder.voltageSource(raw, ground, 2.5);
            const transistors = try device.card(builder, .sql, .{ .vth = 0.5 }, if (feed == .regulator) 2 else 1);
            transistors.instance(builder, .{ raw, gate, vdd }, .{ .k = 1 });
            if (feed == .follower) return builder.voltageSource(gate, ground, 1.8);
            builder.resistor(raw, gate, 10e3);
            transistors.instance(builder, .{ gate, vdd, ground }, .{ .k = 2.86e-4 });
        },
        .inductor => {
            const raw = builder.node("raw");
            builder.voltageSource(raw, ground, cmos.supply_volts);
            const coils = try device.card(builder, .lrs, .{}, 1);
            coils.instance(builder, .{ raw, vdd }, .{ .l = 1e-9, .rs = 0 });
        },
        .sink => {
            builder.voltageSource(vdd, ground, cmos.supply_volts);
            const gate = builder.node("gate");
            builder.voltageSource(gate, ground, 0.65);
            const transistors = try device.card(builder, .sql, .{ .vth = 0.5 }, 1);
            // k / 2 * (0.65 - 0.5)^2 = 3.5 mA.
            transistors.instance(builder, .{ vss, gate, ground }, .{ .k = 2 * 3.5e-3 / (0.15 * 0.15) });
        },
    }
}

/// The card's values for `kind`; a bench card the model refuses is a bug in the bench.
fn prepared(gpa: Allocator, kind: device.Kind, parameters: []const device.Parameter, geometry: []const device.Parameter) Allocator.Error![]f64 {
    return device.prepare(gpa, kind, parameters, geometry) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => unreachable,
    };
}
