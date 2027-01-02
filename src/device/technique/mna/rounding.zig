//! Whether what a system is left with is the rounding of what it was summed from, for a solve that ends nowhere else: a system, its planes as an assembly left
//! them and a point in; the answer out. Read where an iteration may be the last, never in a loop.
//! Cites: Higham, Accuracy and Stability of Numerical Algorithms, 2nd ed., 4.2 (the error of a sum is by its terms' sizes); docs/DECISIONS.md SC18, SC31.
//!
//! Contents:
//! - `pub fn isRounding(system: anytype, circuit: *const Circuit, layout: assembly.Layout, planes: anytype, cells: []const f64, x: []const f64, step: ?Companion, vntol: f64, lane: usize, scratch: [2][]f64) bool`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const device = @import("device");
const assembly = @import("assembly");
const Circuit = core.circuit.Circuit;
const laneIndex = core.lanes.laneIndex;
const pulled = @import("pulled.zig");
const Companion = @import("../charge_flux_mna.zig").Companion;

/// Whether lane `lane`'s residual at `x`, as the last assembly left it, `step`'s or at rest without one, is no more than the
/// rounding of what it was summed from (DECISIONS SC18): on every row under 1e-12 of those terms' magnitudes, and on a
/// branch, whose terms may all be zero, or under `vntol`. A node has no such floor: where next to nothing holds
/// it, `abstol` is volts. A term is a slope, a device's in `cells` too, times the unknown it is taken at: one last digit of that moves the row by as
/// much, whatever little current the device makes of the difference of two. No voltage is known better than `vntol` is, so a
/// node at zero volts has terms as well. A step can be so short that one last digit of a voltage is a large
/// current in a capacitor, and no iteration brings two iterates closer. A device's slope is taken at the
/// farthest of its own nodes (`farthestOf`). A NaN is none. `scratch` is of one value an unknown each. Allocates nothing. Asserts its size and that of `x`.
pub fn isRounding(system: anytype, circuit: *const Circuit, layout: assembly.Layout, planes: anytype, cells: []const f64, x: []const f64, step: ?Companion, vntol: f64, lane: usize, scratch: [2][]f64) bool {
    const lanes, const magnitude, const farthest = .{ planes.lane_count, scratch[0], scratch[1] };
    assert(x.len == @as(usize, system.unknown_count) * lanes);
    assert(magnitude.len == system.unknown_count);
    farthestOf(circuit, layout, x, system.voltage, lane, lanes, farthest);
    const weight = if (step) |given| given.weights[lane] else 0;
    const constant = if (step) |given| given.jacobian_step else planes.conductance_step;
    for (magnitude, 0..) |*sum, row| {
        const at = laneIndex(row, lane, lanes);
        sum.* = @abs(planes.offset[at]);
        if (step) |given| sum.* += @abs(weight * planes.charge[at]) + @abs(given.history[at]);
    }
    const pattern = system.conductance.pattern;
    const slopes = system.closed orelse system.jacobian;
    for (0..system.unknown_count) |column| {
        const size = sizeOf(system, x, vntol, column, lane, lanes);
        for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            magnitude[pattern.row_of[slot].index()] += @abs(constant[laneIndex(slot, lane, lanes)]) * size;
        }
    }
    for (slopes.slots, 0..) |slot, at| {
        const column = std.sort.upperBound(u32, pattern.column_starts, slot, struct {
            fn order(wanted: u32, start: u32) std.math.Order {
                return std.math.order(wanted, start);
            }
        }.order) - 1;
        const size = @max(sizeOf(system, x, vntol, column, lane, lanes), farthest[column]);
        const sum = &magnitude[pattern.row_of[slot].index()];
        for (pulled.segmentOf(slopes.conductance, at)) |term| sum.* += @abs(cells[laneIndex(term.cell, lane, lanes)]) * size;
        if (step != null) for (pulled.segmentOf(slopes.capacitance, at)) |term| {
            sum.* += @abs(weight * cells[laneIndex(term.cell, lane, lanes)]) * size;
        };
    }
    return for (magnitude, system.voltage, 0..) |sum, node, row| {
        // A wire's row at rest is over its size.
        if (step == null) if (system.summed) |*rows| if (rows.shareOf(planes, row)) |share| if (share <= 1) continue;
        if (!(@abs(planes.residual[laneIndex(row, lane, lanes)]) <= 1e-12 * sum + if (node) 0 else vntol)) break false;
    } else true;
}

// ---- private ----

/// How large unknown `column` is, for `isRounding`.
fn sizeOf(system: anytype, x: []const f64, vntol: f64, column: usize, lane: usize, lanes: u32) f64 {
    return @max(@abs(x[laneIndex(column, lane, lanes)]), if (system.voltage[column]) vntol else 0);
}

/// Of each unknown the volts of the farthest node of any device of its iteration plane that reads it, zero where none does. A kernel takes its device's volts from
/// one of its own nodes, so what a device makes of the difference of two others is known to the last digit of the farthest alone: 10 siemens between two
/// nodes at 0 V, whose device ends at 20 V, move by 3.6e-14 A. Asserts the sizes. Scalar: asked once in a solve that would else fail.
fn farthestOf(circuit: *const Circuit, layout: assembly.Layout, x: []const f64, voltage: []const bool, lane: usize, lanes: u32, into: []f64) void {
    assert(into.len == voltage.len and x.len == voltage.len * lanes);
    @memset(into, 0);
    for (circuit.batches, layout.offsets) |batch, offsets| if (batch.plane == .iteration) for (0..offsets.instance_count) |instance| {
        const own = layout.entries[offsets.first_unknown + instance ..];
        var most: f64 = 0;
        for ([_]bool{ false, true }) |known| for (0..device.layoutOf(device.kindOf(batch)).unknown_count) |row| {
            const entry = own[row * offsets.instance_count];
            if (entry == voltage.len or !voltage[entry]) continue;
            if (known) into[entry] = @max(into[entry], most) else most = @max(most, @abs(x[laneIndex(entry, lane, lanes)]));
        };
    };
}
