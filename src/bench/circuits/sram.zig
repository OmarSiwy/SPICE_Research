//! The SRAM-like array: rows and columns in, a circuit out. Each cell is a
//! storage pair (two resistor-load inverters, cross-coupled) with two
//! access transistors to its column's bit lines, gated by its row's word
//! line. The parasitics are the thick class: the cells' supply is an RC
//! mesh over the whole array (fed at one corner), the bit lines and word
//! lines are RC lines with a tap at every cell, and each bit-line pair
//! couples at every row. The word lines are held low, so the array holds
//! its data: a checkerboard, set by a 5% mismatch between each cell's two
//! pull-downs.
//! Cites: build brief 2.5 ("Post-layout: what real structure changed"),
//! 4.11 (post-layout thick, "SRAM-like"); round-4 oracle report (the SRAM
//! deck, where the factor is 62% of the transient).
//!
//! Contents:
//! - `pub const Array = struct`: the array's shape.
//! - `pub const supply_source: u32`, `pub const word_line_source: u32`: the rows of its two sources.
//! - `pub fn sram(gpa: Allocator, shape: Array) Allocator.Error!Circuit`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const cells = @import("cells.zig");
const parasitics = @import("parasitics.zig");
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;

/// The shape of one array.
pub const Array = struct {
    rows: u32,
    columns: u32,
};

/// The row of the supply source in the circuit's source table.
pub const supply_source: u32 = 0;
/// The row of the word-line driver in the circuit's source table.
pub const word_line_source: u32 = 1;

/// Each bit line's precharge load, in ohms.
const precharge_ohms: f64 = 5e3;
/// One segment of a bit line or a word line.
const line: parasitics.Plane = .{ .ohms_per_segment = 50, .farads_per_point = 2e-15 };
/// Between the two bit lines of a column at each row, in farads.
const coupling_farads: f64 = 1e-15;
/// The share by which a cell's two pull-downs differ.
const mismatch: f64 = 0.05;

/// Builds the array. Nodes: the supply mesh (`p<row>_<column>`, the
/// supply on the first), the word-line driver `wl`, the bit lines
/// (`bl<column>_<row>`, `bb<column>_<row>`), then row by row each cell's
/// word-line tap (`wl<row>_<column>`) and its storage pair (`q`, `qb`).
/// Caller owns the circuit and must `deinit` it; scratch comes from `gpa`
/// and is freed before return.
/// Asserts that the array has at least one row and one column.
pub fn sram(gpa: Allocator, shape: Array) Allocator.Error!Circuit {
    assert(shape.rows >= 1);
    assert(shape.columns >= 1);
    const r = shape.rows;
    const c = shape.columns;
    const points = r * c;
    const nodes = 6 * points + 1;
    var builder: core.circuit.Builder = try .init(gpa, .{
        .nodes = nodes,
        .name_bytes = nodes * cells.name_bytes_max,
        .voltage_sources = 2,
        .resistors = r * (c - 1) + (r - 1) * c + 2 * c * (r - 1) + points,
        .capacitors = 5 * points,
        .batches = cells.batch_count,
    });
    errdefer builder.deinit();
    const plane = try gpa.alloc(NodeId, points);
    defer gpa.free(plane);
    // Bit line `b` (two per column) at row `row`: `bit_lines[b * rows + row]`.
    const bit_lines = try gpa.alloc(NodeId, 2 * points);
    defer gpa.free(bit_lines);
    var names: cells.Names = .{};

    parasitics.mesh(&builder, &names, c, .{}, plane);
    const pad = plane[0];
    builder.voltageSource(pad, ground, cells.supply_volts);
    const driver = builder.node("wl");
    builder.voltageSource(driver, ground, 0);
    const gates: cells.Cells = try .open(&builder, .{ .latches = points, .transistors = 2 * points, .loads = 2 * c });

    for (0..2 * c) |bit_line| for (0..r) |row| {
        const at = bit_line * r + row;
        const prefix = if (bit_line % 2 == 0) "bl" else "bb";
        bit_lines[at] = builder.node(names.of2(prefix, @intCast(bit_line / 2), @intCast(row)));
        builder.capacitor(bit_lines[at], ground, line.farads_per_point);
        if (row == 0) gates.loads.instance(&builder, .{ pad, bit_lines[at] }, .{ .r0 = precharge_ohms });
        if (row > 0) builder.resistor(bit_lines[at - 1], bit_lines[at], line.ohms_per_segment);
        if (bit_line % 2 == 1) builder.capacitor(bit_lines[at - r], bit_lines[at], coupling_farads);
    };

    for (0..r) |row| {
        var tap_before = driver;
        for (0..c) |column| {
            const tap = builder.node(names.of2("wl", @intCast(row), @intCast(column)));
            builder.resistor(tap_before, tap, line.ohms_per_segment);
            builder.capacitor(tap, ground, line.farads_per_point);
            tap_before = tap;
            const q = builder.node(names.of2("q", @intCast(row), @intCast(column)));
            const q_bar = builder.node(names.of2("qb", @intCast(row), @intCast(column)));
            const sign: f64 = if ((row + column) % 2 == 0) 1 else -1;
            const k = cells.Cells.k;
            gates.latch(&builder, plane[row * c + column], q, q_bar, k * (1 + sign * mismatch), k * (1 - sign * mismatch));
            gates.transistors.instance(&builder, .{ bit_lines[2 * column * r + row], tap, q }, .{ .k = k });
            gates.transistors.instance(&builder, .{ bit_lines[(2 * column + 1) * r + row], tap, q_bar }, .{ .k = k });
        }
    }
    const circuit = try builder.finish();
    assert(circuit.nodeCount() == nodes);
    return circuit;
}
