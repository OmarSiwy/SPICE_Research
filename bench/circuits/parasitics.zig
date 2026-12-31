//! Extracted parasitics as linear elements: a builder in, a wire or a
//! supply plane appended. A wire is an RC ladder, the thin class of
//! post-layout structure (a chain or ring with extracted wires); a supply
//! plane is an RC mesh, the thick class (an array on a power grid, where
//! every node couples to its neighbours in two directions). Values are
//! stand-ins of the right order, not extracted numbers.
//! Cites: build brief 2.5 ("Post-layout: what real structure changed"),
//! 4.11 (post-layout thin and thick); round-4 oracle report (thin decks:
//! chain and ring; thick: SRAM).
//!
//! Contents:
//! - `pub const Wire = struct`: one RC ladder's shape.
//! - `pub fn ladder(builder: *Builder, names: *Names, wire_index: u32, from: NodeId, wire: Wire) NodeId`
//! - `pub const Plane = struct`: one RC mesh's values.
//! - `pub fn mesh(builder: *Builder, names: *Names, columns: u32, plane: Plane, nodes: []NodeId) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const Names = @import("cells.zig").Names;
const Builder = core.circuit.Builder;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;

/// One wire: `segments` series resistors, each followed by a node with a
/// capacitor to ground. It adds `segments` nodes, resistors and capacitors.
pub const Wire = struct {
    segments: u32,
    ohms_per_segment: f64 = 50,
    farads_per_segment: f64 = 2e-15,
};

/// The values of one supply mesh.
pub const Plane = struct {
    /// Between two neighbouring points, in ohms.
    ohms_per_segment: f64 = 0.5,
    /// From each point to ground: the decoupling the plane carries, in farads.
    farads_per_point: f64 = 20e-15,
};

/// Appends the ladder of `wire` from node `from` and returns its far end,
/// the last node appended. Its nodes are named `w<wire_index>_<segment>`.
/// Asserts that the wire has at least one segment.
pub fn ladder(builder: *Builder, names: *Names, wire_index: u32, from: NodeId, wire: Wire) NodeId {
    assert(wire.segments >= 1);
    assert(wire.ohms_per_segment > 0);
    var previous = from;
    for (0..wire.segments) |segment| {
        const next = builder.node(names.of2("w", wire_index, @intCast(segment)));
        builder.resistor(previous, next, wire.ohms_per_segment);
        builder.capacitor(next, ground, wire.farads_per_segment);
        previous = next;
    }
    assert(previous != from);
    return previous;
}

/// Appends a mesh of `nodes.len / columns` rows by `columns` columns: one
/// node per point (named `p<row>_<column>`), a resistor to its right and to
/// its lower neighbour, and a capacitor to ground. Writes the points into
/// `nodes`, row by row. It adds rows x columns nodes and capacitors and
/// rows x (columns - 1) + (rows - 1) x columns resistors.
/// Asserts that `nodes` holds whole rows.
pub fn mesh(builder: *Builder, names: *Names, columns: u32, plane: Plane, nodes: []NodeId) void {
    assert(columns >= 1);
    assert(nodes.len % columns == 0);
    const rows: u32 = @intCast(nodes.len / columns);
    for (0..rows) |row| for (0..columns) |column| {
        const point = builder.node(names.of2("p", @intCast(row), @intCast(column)));
        nodes[row * columns + column] = point;
        builder.capacitor(point, ground, plane.farads_per_point);
        if (column > 0) builder.resistor(nodes[row * columns + column - 1], point, plane.ohms_per_segment);
        if (row > 0) builder.resistor(nodes[(row - 1) * columns + column], point, plane.ohms_per_segment);
    };
    assert(rows * columns == nodes.len);
}
