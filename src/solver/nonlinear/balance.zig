//! Whether the currents of a point balance: a batch as an assembly left it
//! and a lane in; the row that misses most, and what it misses, out.
//! Newton's own test reads its last step alone, and a step is small beside
//! its voltages where a circuit has run off as a whole.
//! What a node's row misses is held against the currents that meet there
//! (every linear element's product, the sources, every device's terminal,
//! what its charges move), by `reltol`, and against `abstol` and what
//! `vntol` moves through the node's own conductance. A device's inner node
//! has one current alone, the device's own sum, so it is held against the
//! largest current of its device; where the devices solve for those nodes themselves (`Layout.closeInner`) no assembly
//! writes such a row, and that sum is what it misses. Any other row (a source's, a coil's) sums
//! voltages: its floor is `vntol`.
//! A row may miss `1 / sqrt(reltol)` of those tolerances: halfway, in orders
//! of magnitude, from SPICE's tolerance to the whole of the currents. Newton
//! accepts by its step, and at a point it was right to accept a row misses
//! up to 3 tolerances; where it was wrong, over 950 of the 1,000 there are
//! (docs/DECISIONS.md C12).
//! Cites: Nagel 1975 section 3.2 (Kirchhoff's current law is what is solved);
//! ngspice 47 `niconv.c` (its devices' own currents, tested each iteration).
//!
//! Contents:
//! - `pub const Missing = struct`: a row that does not balance.
//! - `pub fn roomOf(context: anytype) usize`: the scratch `missing` works in.
//! - `pub fn holds(context: anytype, point: anytype, lane: usize) bool`
//! - `pub fn missing(room: []f64, context: anytype, point: anytype, lane: usize) ?Missing`
//! - `pub fn refuse(room: []f64, context: anytype, point: anytype, state: *newton.State, step: []const f64, lane: usize) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const newton = @import("newton.zig");

/// A row whose currents (a branch's: voltages) do not sum to zero, and what
/// they sum to, in amperes (volts), to be told: narrow, for every lane's record holds one.
pub const Missing = struct { unknown: u32, amount: f32 };

/// How many numbers `missing` works in on the circuit of `context`.
pub fn roomOf(context: anytype) usize {
    var instances: usize = 0;
    for (context.layout.offsets) |of| instances += of.instance_count;
    return 3 * @as(usize, context.system.unknown_count) + instances;
}

/// Whether `missing` finds nothing for certain, row by row: by the floor alone, or by most of the currents that meet
/// there. What is left out only adds to what a row may miss (docs/DECISIONS.md SI1 has the inequality). False says nothing. A cell that is
/// no number is in the residual, and not within it; an unknown may have become one since.
pub fn holds(context: anytype, point: anytype, lane: usize) bool {
    if (context.layout.closed) return false;
    const system = context.system;
    const currents = system.currents.iteration;
    const products = system.whole.rows.products.?;
    // A thousandth under the limit of `worstRow`, which divides where this multiplies.
    const worst = 0.999 / @sqrt(context.accuracy.reltol);
    return for (0..system.unknown_count) |row| {
        const residual = @abs(point.residual[laneIndex(row, lane, point.lanes)]);
        if (!std.math.isFinite(point.x[laneIndex(row, lane, point.lanes)])) break false;
        var within: f64 = if (system.voltage[row]) context.accuracy.abstol else context.accuracy.vntol;
        if (residual <= worst * within) continue;
        var size = @abs(point.planes.offset[laneIndex(row, lane, point.lanes)]);
        for (currents.terms[currents.segment_starts[row]..currents.segment_starts[row + 1]]) |term| size += @abs(point.cells[laneIndex(term.cell, lane, point.lanes)]);
        for (products.slots[products.starts[row]..products.starts[row + 1]], products.columns[products.starts[row]..products.starts[row + 1]]) |slot, column|
            size += @abs(point.planes.conductance_step[laneIndex(slot, lane, point.lanes)] * point.x[laneIndex(column, lane, point.lanes)]);
        within += context.accuracy.reltol * size;
        if (!(residual <= worst * within)) break false;
    } else true;
}

/// The row of `lane` that misses the most of its tolerance, with what it
/// misses, or null where none misses too much. `context` names the circuit,
/// its layout, its system and the accuracy; `point` is `.{ .lanes, .x,
/// .planes, .cells, .residual }`: the unknowns, the technique's planes and
/// the devices' staged cells, their blocks behind them, as the assembly left them, and every row's
/// residual, a time step's or a period's with what its charges move. With a
/// field `strict` a row may miss its tolerance once and no more. A NaN
/// misses. Works in `room`, `roomOf` numbers long, which the caller keeps.
/// Asserts a lane of the batch.
pub fn missing(room: []f64, context: anytype, point: anytype, lane: usize) ?Missing {
    return worstRow(room, context, point, lane, true);
}

/// Takes back the acceptance of `lane`, whose solve of a time step in `state` just converged,
/// where its point does not balance (`missing`, by its `room`, `context` and
/// `point`): the lane takes its Newton step `step` and goes on, or fails if
/// that was its last iteration.
pub fn refuse(room: []f64, context: anytype, point: anytype, state: *newton.State, step: []const f64, lane: usize) void {
    if (worstRow(room, context, point, lane, false) == null) return;
    state.refuse(lane);
    for (0..context.system.unknown_count) |unknown| {
        const at = laneIndex(unknown, lane, @as(u32, point.lanes));
        point.x[at] += step[at];
    }
}

// ---- private ----

/// `missing` of a point at rest, or of a time step's: there the inner nodes that devices solve for themselves are
/// not judged, for their currents move charges besides and the staged ones may be an earlier point's.
fn worstRow(room: []f64, context: anytype, point: anytype, lane: usize, resting: bool) ?Missing {
    const system = context.system;
    const lanes: u32 = point.lanes;
    const n: usize = system.unknown_count;
    assert(lane < lanes);
    const pattern = system.conductance.pattern;
    const currents = system.currents.iteration;
    const offsets = context.layout.offsets;
    const memory = room[0..roomOf(context)];
    @memset(memory, 0);
    // Per row, the currents that meet there by size and their sum, and the node's conductance.
    const met = memory[0..n];
    const sums = memory[n..][0..n];
    const conductances = memory[2 * n ..][0..n];
    // Per instance, the largest current of its terminals and inner nodes.
    const largest = memory[3 * n ..];

    for (met, sums, 0..) |*size, *sum, row| {
        sum.* = point.planes.offset[laneIndex(row, lane, lanes)];
        size.* = @abs(sum.*);
        for (currents.terms[currents.segment_starts[row]..currents.segment_starts[row + 1]]) |term| {
            const current = point.cells[laneIndex(term.cell, lane, lanes)];
            sum.* += if (term.negate) -current else current;
            size.* += @abs(current);
            if (system.voltage[row]) {
                const most = &largest[instanceOf(offsets, term.cell)];
                most.* = @max(most.*, @abs(current));
            }
        }
    }
    const nodes = context.circuit.nodeCount();
    for (met[nodes..], nodes..) |*size, row| if (system.voltage[row]) {
        for (currents.terms[currents.segment_starts[row]..currents.segment_starts[row + 1]]) |term| size.* += largest[instanceOf(offsets, term.cell)];
    };
    for (0..n) |column| {
        const volts = point.x[laneIndex(column, lane, lanes)];
        for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const row = pattern.row_of[slot].index();
            const conductance = point.planes.conductance_step[laneIndex(slot, lane, lanes)];
            sums[row] += conductance * volts;
            met[row] += @abs(conductance * volts);
            if (row == column) conductances[row] += conductance;
        }
    }
    // Devices closed over their inner nodes give their terminals' conductances in blocks, and those nodes' own as they are staged.
    const layout = context.layout;
    const jacobian = if (system.closed) |closed| closed else system.jacobian;
    for (jacobian.slots, 0..) |slot, segment| {
        const row = pattern.row_of[slot].index();
        if (slot < pattern.column_starts[row] or slot >= pattern.column_starts[row + 1]) continue;
        for (jacobian.conductance.terms[jacobian.conductance.segment_starts[segment]..jacobian.conductance.segment_starts[segment + 1]]) |term| {
            const conductance = point.cells[laneIndex(term.cell, lane, lanes)];
            conductances[row] += if (term.negate) -conductance else conductance;
        }
    }

    if (layout.closed) for (layout.blocked) |*blocked| for (0..blocked.shape.node_count) |node| {
        const own = blocked.first_cell + @as(usize, blocked.shape.ownConductance(node)) * blocked.instance_count;
        const first = blocked.first_node + node * blocked.instance_count;
        for (conductances[first..][0..blocked.instance_count], own..) |*conductance, cell| conductance.* = point.cells[laneIndex(cell, lane, lanes)];
    };

    // What holds a node gives it whatever current it needs.
    if (@hasField(@TypeOf(point), "anchors")) for (point.anchors) |anchor| if (anchor.lane == lane and anchor.isHeld()) {
        met[anchor.node.index()] = std.math.inf(f64);
    };
    const accuracy = context.accuracy;
    var found: ?Missing = null;
    var worst: f64 = if (@hasField(@TypeOf(point), "strict")) 1 else 1 / @sqrt(accuracy.reltol);
    for (met, sums, conductances, 0..) |size, sum, conductance, row| {
        const solved_within = solvedWithin(layout, row);
        if (solved_within and !resting) continue;
        const residual = if (solved_within) sum else point.residual[laneIndex(row, lane, lanes)];
        const floor = if (system.voltage[row]) accuracy.abstol + accuracy.vntol * @abs(conductance) else accuracy.vntol;
        // What the residual holds beyond the resting currents is what the charges move.
        const share = @abs(residual) / (accuracy.reltol * (size + @abs(residual - sum)) + floor);
        // `<=` is false on NaN.
        if (share <= worst) continue;
        worst = if (std.math.isNan(share)) std.math.inf(f64) else share;
        found = .{ .unknown = @intCast(row), .amount = @floatCast(residual) };
    }
    return found;
}

/// Whether unknown `row` is an inner node of a batch closed over those: the matrix has no equation of it.
fn solvedWithin(layout: anytype, row: usize) bool {
    if (!layout.closed) return false;
    return for (layout.blocked) |*blocked| {
        if (row >= blocked.first_node and row - blocked.first_node < @as(usize, blocked.shape.node_count) * blocked.instance_count) break true;
    } else false;
}

/// The instance, counted through every batch, whose evaluation staged `cell`.
fn instanceOf(offsets: anytype, cell: u32) usize {
    var before: usize = 0;
    for (offsets, 0..) |of, k| {
        if (k + 1 == offsets.len or cell < offsets[k + 1].first_cell) return before + (cell - of.first_cell) % of.instance_count;
        before += of.instance_count;
    }
    unreachable;
}
