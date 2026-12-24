//! Whether the currents of an operating point balance: a batch as an
//! iteration left it and a lane in; the row that misses most, and what it
//! misses, out. Newton's own test reads its last step alone, and a step is
//! small beside its voltages where a circuit has run off as a whole.
//! A node's row balances where its residual is within `reltol` of the
//! currents that meet there (every linear element's product, the sources,
//! every device's terminal), or within `abstol` and what `vntol` moves
//! through the node's own conductance. A device's inner node has one current
//! alone, the device's own sum, so it is held against the largest current of
//! its device. Any other row (a source's, a coil's) sums voltages: its floor
//! is `vntol`.
//! The tolerances are SPICE's; no number here is ours. Only `root.zig`
//! imports this file.
//! Cites: Nagel 1975 section 3.2 (Kirchhoff's current law is what is solved);
//! ngspice 47 `niconv.c` (its devices' own currents, tested each iteration);
//! docs/DECISIONS.md C12.
//!
//! Contents:
//! - `pub fn missing(gpa: Allocator, context: anytype, batch: anytype, lane: usize) Allocator.Error!?Missing`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const solver = @import("solver");
const assembly = @import("assembly");
const laneIndex = core.lanes.laneIndex;
const Missing = solver.nonlinear.continuation.Missing;

/// The row of `lane` whose residual is the most times its tolerance, with
/// that residual, or null where every row is within its own: the residual
/// and the devices' currents as `batch` (`operating_point.Batch`) last
/// assembled them. A NaN misses. Allocates scratch from `gpa` and frees it
/// before it returns. Errors: `OutOfMemory`. Asserts a lane of the batch.
pub fn missing(gpa: Allocator, context: anytype, batch: anytype, lane: usize) Allocator.Error!?Missing {
    const system = context.system;
    const lanes = batch.lane_count;
    const n: usize = system.unknown_count;
    assert(lane < lanes);
    const planes = &batch.planes;
    const cells = batch.stage.cells;
    const pattern = system.conductance.pattern;
    const currents = system.currents.iteration;
    const nodes = context.circuit.nodeCount();
    const offsets = context.layout.offsets;
    var instances: usize = 0;
    for (offsets) |of| instances += of.instance_count;
    const memory = try gpa.alloc(f64, 2 * n + instances);
    defer gpa.free(memory);
    @memset(memory, 0);
    const met = memory[0..n];
    const conductances = memory[n..][0..n];
    // Per instance, the largest current of its terminals and inner nodes.
    const largest = memory[2 * n ..];

    for (met, 0..) |*sum, row| {
        sum.* = @abs(planes.offset[laneIndex(row, lane, lanes)]);
        for (currents.terms[currents.segment_starts[row]..currents.segment_starts[row + 1]]) |term| {
            const current = @abs(cells[laneIndex(term.cell, lane, lanes)]);
            sum.* += current;
            if (system.voltage[row]) {
                const most = &largest[instanceOf(offsets, term.cell)];
                most.* = @max(most.*, current);
            }
        }
    }
    for (met[nodes..], nodes..) |*sum, row| if (system.voltage[row]) {
        for (currents.terms[currents.segment_starts[row]..currents.segment_starts[row + 1]]) |term| sum.* += largest[instanceOf(offsets, term.cell)];
    };
    for (0..n) |column| {
        const volts = batch.x[laneIndex(column, lane, lanes)];
        for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const row = pattern.row_of[slot].index();
            const conductance = planes.conductance_step[laneIndex(slot, lane, lanes)];
            met[row] += @abs(conductance * volts);
            if (row == column) conductances[row] += conductance;
        }
    }
    // A device closed over its inner nodes gives its terminals' conductances in its block, and its inner nodes' its own partials.
    const jacobian = if (system.closed) |closed| closed else system.jacobian;
    const plane = batch.stage.padded();
    for (jacobian.slots, 0..) |slot, segment| {
        const row = pattern.row_of[slot].index();
        if (slot < pattern.column_starts[row] or slot >= pattern.column_starts[row + 1]) continue;
        for (jacobian.conductance.terms[jacobian.conductance.segment_starts[segment]..jacobian.conductance.segment_starts[segment + 1]]) |term| {
            const conductance = plane[laneIndex(term.cell, lane, lanes)];
            conductances[row] += if (term.negate) -conductance else conductance;
        }
    }

    const layout = context.layout;
    if (layout.closed) for (layout.blocked) |*blocked| for (0..blocked.shape.node_count) |node| {
        const own = blocked.shape.conductance[assembly.inner.sideOf(node)][assembly.inner.sideOf(node)];
        for (0..blocked.instance_count) |instance| {
            conductances[blocked.first_node + node * blocked.instance_count + instance] = cells[laneIndex(blocked.first_cell + @as(usize, own) * blocked.instance_count + instance, lane, lanes)];
        }
    };

    const accuracy = context.accuracy;
    var found: ?Missing = null;
    var worst: f64 = 1;
    for (met, conductances, 0..) |sum, conductance, row| {
        const floor = if (system.voltage[row]) accuracy.abstol + accuracy.vntol * @abs(conductance) else accuracy.vntol;
        const residual = if (layout.closed and system.voltage[row] and row >= nodes) of_device: {
            // No assembly writes the row of an inner node that a device solves for: it has the device's currents alone.
            var sum_of: f64 = 0;
            for (currents.terms[currents.segment_starts[row]..currents.segment_starts[row + 1]]) |term| {
                const current = cells[laneIndex(term.cell, lane, lanes)];
                sum_of += if (term.negate) -current else current;
            }
            break :of_device sum_of;
        } else planes.residual[laneIndex(row, lane, lanes)];
        const share = @abs(residual) / (accuracy.reltol * sum + floor);
        // `<=` is false on NaN.
        if (share <= worst) continue;
        worst = if (std.math.isNan(share)) std.math.inf(f64) else share;
        found = .{ .unknown = @intCast(row), .amount = residual };
    }
    return found;
}

// ---- private ----

/// The instance, counted through every batch, whose evaluation staged `cell`.
fn instanceOf(offsets: []const assembly.Offsets, cell: u32) usize {
    var before: usize = 0;
    for (offsets, 0..) |of, k| {
        if (k + 1 < offsets.len and cell >= offsets[k + 1].first_cell) {
            before += of.instance_count;
            continue;
        }
        return before + (cell - of.first_cell) % of.instance_count;
    }
    unreachable;
}
