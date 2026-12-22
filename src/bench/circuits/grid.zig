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
    /// A load between the two meshes at every point, in ohms, so that the
    /// supplies drop along them at an operating point; null for none.
    load_ohms: ?f64 = null,
    /// The pull-down's card, 0.4 um by 0.1 um.
    n: []const device.Parameter,
    /// The pull-up's card, 0.8 um by 0.1 um.
    p: []const device.Parameter,
};

/// Builds the grid from production model `kind`, every row's input held
/// at `input_volts`. Nodes: both meshes (`p<row>_<stage>`), `vdd`'s pad is the first
/// supply point, `in`, then row by row each stage's wire and output.
/// Caller owns the circuit and must `deinit` it.
/// Asserts at least one row, one stage and one segment.
pub fn cmosGrid(gpa: Allocator, kind: device.Kind, shape: CmosGrid) Allocator.Error!Circuit {
    assert(shape.rows >= 1);
    assert(shape.stages >= 1);
    assert(shape.segments >= 1);
    const points = shape.rows * shape.stages;
    const wired = shape.rows * (shape.stages - 1) * shape.segments;
    const nodes = 2 * points + 1 + points + wired;
    const mesh_resistors = 2 * (shape.rows * (shape.stages - 1) + (shape.rows - 1) * shape.stages);
    var builder: core.circuit.Builder = try .init(gpa, .{
        .nodes = nodes,
        .name_bytes = nodes * cells.name_bytes_max,
        .voltage_sources = 3,
        .resistors = mesh_resistors + wired + if (shape.load_ohms != null) points else 0,
        .capacitors = 2 * points + 2 * wired,
        .batches = 2,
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
    builder.voltageSource(vdd[0], ground, cmos.supply_volts);
    builder.voltageSource(vss[0], ground, 0);
    const input = builder.node("in");
    builder.voltageSource(input, ground, shape.input_volts);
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
    assert(circuit.nodeCount() == nodes);
    return circuit;
}

// ---- private ----

/// The card's values for `kind`; a bench card the model refuses is a bug in the bench.
fn prepared(gpa: Allocator, kind: device.Kind, parameters: []const device.Parameter, geometry: []const device.Parameter) Allocator.Error![]f64 {
    return device.prepare(gpa, kind, parameters, geometry) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => unreachable,
    };
}
