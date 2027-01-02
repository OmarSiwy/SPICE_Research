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
//! A lane is loose where some node stands so far from ground that Newton's test lets a junction pass on its way (T23): a time step is asked for its
//! balance there, and a linear element counts by the volts across it.
//! A row that speaks for a whole wire says by itself what it misses of its own, tighter measure (`System.summed`, docs/DECISIONS.md C27).
//! Cites: Nagel 1975 section 3.2 (Kirchhoff's current law is what is solved);
//! ngspice 47 `niconv.c` (its devices' own currents, tested each iteration).
//!
//! Contents:
//! - `pub const Missing = struct`: a row that does not balance.
//! - `pub fn roomOf(context: anytype) usize`: the scratch `missing` works in.
//! - `pub fn looseOver(accuracy: core.Accuracy, emission: f64) f64`: the volts beside which Newton's test lets a junction pass on its way.
//! - `pub fn isLoose(context: anytype, x: []const f64, lane: usize, lanes: u32) bool`: whether some node of a lane stands over them.
//! - `pub fn hasValue(residual: []const f64, lanes: usize, lane: usize) bool`
//! - `pub fn holds(context: anytype, point: anytype, lane: usize) bool`
//! - `pub fn stands(room: []f64, context: anytype, point: anytype, lane: usize) bool`: of a time step's point.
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

/// The share of what the volts at a row would drive to ground through its linear elements that the row may miss, for it is their rounding (docs/DECISIONS.md SC18).
const rounding = 1e-12;

/// How many numbers `missing` works in on the circuit of `context`.
pub fn roomOf(context: anytype) usize {
    var instances: usize = 0;
    for (context.layout.offsets) |of| instances += of.instance_count;
    return 3 * @as(usize, context.system.unknown_count) + instances;
}

/// The volts of a node over which Newton's test under `accuracy` allows a voltage kT/q and more, `emission` times. An exponential that is too far on comes back by that much an
/// iteration, so beside such a node a junction passes on its way, with a current that is still e to the many of the right one (docs/DECISIONS.md T23, T27). 26 V at the defaults
/// where the sharpest junction's emission coefficient is 1 (`device.leastEmission`), 2.6 V at 0.1.
pub fn looseOver(accuracy: core.Accuracy, emission: f64) f64 {
    return (0.026 * emission - accuracy.vntol) / accuracy.reltol;
}

/// Whether some node of `lane` stands over `looseOver`, in a circuit that is not linear: a time step's point is then accepted only where it `stands`, all of it,
/// for a junction of a few volts beside the rest is as far on. A lane alone asks all its unknowns first, the currents too, whole vectors at a time: in nearly every
/// circuit nothing there is so large. Lanes side by side do not, or each would ask the plane of all. Asserts the plane's size.
pub fn isLoose(context: anytype, x: []const f64, lane: usize, lanes: u32) bool {
    const over = looseOver(context.accuracy, context.layout.emission);
    const voltage = context.system.voltage;
    if (lanes == 1 and !passes(x[0..voltage.len], over)) return false;
    return for (voltage, 0..) |is_voltage, unknown| {
        if (is_voltage and @abs(x[laneIndex(unknown, lane, lanes)]) > over) break !context.circuit.isLinear();
    } else false;
}

/// Whether every row of `lane` has a number in `residual`, `lanes` side by side: a device that has no value at a point leaves none there.
pub fn hasValue(residual: []const f64, lanes: usize, lane: usize) bool {
    var at = lane;
    return while (at < residual.len) : (at += lanes) {
        if (!std.math.isFinite(residual[at])) break false;
    } else true;
}

/// Whether `missing` finds nothing for certain, row by row: by the floor alone, or by most of the currents that meet
/// there. What is left out only adds to what a row may miss (docs/DECISIONS.md SI1 has the inequality). False says nothing. A cell that is
/// no number is in the residual, and not within it; an unknown may have become one since. Of a loose lane the
/// linear elements are left out, which the sheet counts otherwise there.
pub fn holds(context: anytype, point: anytype, lane: usize) bool {
    if (context.layout.closed or context.system.summed != null) return false;
    const loose = isLoose(context, point.x, lane, point.lanes);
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
        if (!loose) for (products.slots[products.starts[row]..products.starts[row + 1]], products.columns[products.starts[row]..products.starts[row + 1]]) |slot, column| {
            size += @abs(point.planes.conductance_step[laneIndex(slot, lane, point.lanes)] * point.x[laneIndex(column, lane, point.lanes)]);
        };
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

/// Whether the point of a time step balances: by the short look, else by the whole sheet, whose arguments and `room` it takes. The inner nodes
/// that devices solve for themselves are not judged.
pub fn stands(room: []f64, context: anytype, point: anytype, lane: usize) bool {
    return holds(context, point, lane) or worstRow(room, context, point, lane, false) == null;
}

/// Takes back the acceptance of `lane`, whose solve of a time step in `state` just converged,
/// where its point does not balance (`stands`, by its `room`, `context` and
/// `point`): the lane takes its Newton step `step` and goes on, or fails if
/// that was its last iteration.
pub fn refuse(room: []f64, context: anytype, point: anytype, state: *newton.State, step: []const f64, lane: usize) void {
    if (stands(room, context, point, lane)) return;
    state.refuse(lane);
    for (0..context.system.unknown_count) |unknown| {
        const at = laneIndex(unknown, lane, @as(u32, point.lanes));
        point.x[at] += step[at];
    }
}

// ---- private ----

/// Whether some number of `plane` is over `most`, either way. The last vector may take some numbers a second time.
fn passes(plane: []const f64, most: f64) bool {
    const W = 4;
    const F = core.lanes.Lanes(f64, W);
    if (plane.len < W) return for (plane) |value| {
        if (@abs(value) > most) break true;
    } else false;
    var beyond = F.cmp(.gt, @abs(F.load(plane, plane.len - W)), F.splat(most));
    var at: usize = 0;
    while (at < plane.len - W) : (at += W) beyond = F.either(beyond, F.cmp(.gt, @abs(F.load(plane, at)), F.splat(most)));
    return F.any(beyond);
}

/// `missing` of a point at rest, or of a time step's: there the inner nodes that devices solve for themselves are
/// not judged, for their currents move charges besides and the staged ones may be an earlier point's.
fn worstRow(room: []f64, context: anytype, point: anytype, lane: usize, resting: bool) ?Missing {
    return if (isLoose(context, point.x, lane, point.lanes)) sheet(true, room, context, point, lane, resting) else sheet(false, room, context, point, lane, resting);
}

/// `worstRow` of a lane that is `loose` or not. Where it is, a linear element counts by the volts across it, where that is less than what they would drive to ground, for a node of 200 Ohm at 100 V meets no
/// half ampere; and what `vntol` moves counts once, for a junction of a small emission coefficient comes down by less than thirty times that.
fn sheet(comptime loose: bool, room: []f64, context: anytype, point: anytype, lane: usize, resting: bool) ?Missing {
    const system = context.system;
    const lanes: u32 = point.lanes;
    const n: usize = system.unknown_count;
    assert(lane < lanes);
    const pattern = system.conductance.pattern;
    const currents = system.currents.iteration;
    const layout = context.layout;
    const memory = room[0..roomOf(context)];
    @memset(memory, 0);
    // Per row, the currents that meet there by size and their sum, and the node's conductance.
    const met = memory[0..n];
    const sums = memory[n..][0..n];
    const conductances = memory[2 * n ..][0..n];
    const slack: f64 = if (@hasField(@TypeOf(point), "strict")) 1 else 1 / @sqrt(context.accuracy.reltol);
    // Per instance, the largest current of its terminals and inner nodes.
    const largest = memory[3 * n ..];

    // What several nodes of a device bring to a wire together is no current of the device.
    const wire_of: []const u32 = if (system.summed) |rested| rested.wires.wire_of else &.{};
    for (met, sums, 0..) |*size, *sum, row| {
        const of_devices = system.voltage[row] and (wire_of.len == 0 or wire_of[row] == std.math.maxInt(u32));
        sum.* = point.planes.offset[laneIndex(row, lane, lanes)];
        size.* = @abs(sum.*);
        for (currents.terms[currents.segment_starts[row]..currents.segment_starts[row + 1]]) |term| {
            const current = point.cells[laneIndex(term.cell, lane, lanes)];
            sum.* += if (term.negate) -current else current;
            size.* += @abs(current);
            if (of_devices) {
                const most = &largest[instanceOf(layout, term.cell)];
                most.* = @max(most.*, @abs(current));
            }
        }
    }
    const nodes = context.circuit.nodeCount();
    for (met[nodes..], nodes..) |*size, row| if (system.voltage[row]) {
        for (currents.terms[currents.segment_starts[row]..currents.segment_starts[row + 1]]) |term| size.* += largest[instanceOf(layout, term.cell)];
    };
    for (0..n) |column| {
        const volts = point.x[laneIndex(column, lane, lanes)];
        for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const row = pattern.row_of[slot].index();
            const conductance = point.planes.conductance_step[laneIndex(slot, lane, lanes)];
            sums[row] += conductance * volts;
            if (!loose) met[row] += @abs(conductance * volts);
            if (row == column) conductances[row] += conductance;
        }
    }
    // Devices closed over their inner nodes give their terminals' conductances in blocks, and those nodes' own as they are staged.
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

    const products = if (loose) system.whole.rows.products.? else {};
    if (loose) for (met, products.starts[0..n], products.starts[1..][0..n], 0..) |*size, first, end, row| {
        const own = point.x[laneIndex(row, lane, lanes)];
        var driven: f64 = 0;
        var across: f64 = 0;
        var grounded: f64 = 0;
        for (products.slots[first..end], products.columns[first..end]) |slot, column| {
            const conductance = point.planes.conductance_step[laneIndex(slot, lane, lanes)];
            const volts = point.x[laneIndex(column, lane, lanes)];
            driven += @abs(conductance * volts);
            // A branch's current is none of a node's volts; an inner unknown that says it is one may be a current too, and then the first sum is the less.
            const from = if (system.voltage[row] and system.voltage[column]) own else 0;
            across += @abs(conductance * (volts - from));
            grounded += conductance * from;
        }
        size.* += @min(driven, across + @abs(grounded)) + rounding / (context.accuracy.reltol * slack) * driven;
    };
    // What holds a node gives it whatever current it needs.
    if (@hasField(@TypeOf(point), "anchors")) for (point.anchors) |anchor| if (anchor.lane == lane and anchor.isHeld()) {
        met[anchor.node.index()] = std.math.inf(f64);
    };
    const accuracy = context.accuracy;
    var found: ?Missing = null;
    var worst = slack;
    // Those batches ascend in their inner nodes, of which the matrix has no equation.
    var closed = if (layout.closed) layout.blocked else layout.blocked[0..0];
    for (met, sums, conductances, 0..) |size, sum, conductance, row| {
        while (closed.len > 0 and row >= closed[0].first_node + @as(usize, closed[0].shape.node_count) * closed[0].instance_count) closed = closed[1..];
        const solved_within = closed.len > 0 and row >= closed[0].first_node;
        if (solved_within and !resting) continue;
        if (resting) if (system.summed) |*wires| if (wires.shareOf(point.planes, row)) |share| {
            // `<=` is false on NaN.
            if (share <= 1 or share * slack <= worst) continue;
            worst = if (std.math.isNan(share)) std.math.inf(f64) else share * slack;
            found = .{ .unknown = @intCast(row), .amount = @floatCast(wires.missedBy(point.planes, row)) };
            continue;
        };
        const residual = if (solved_within) sum else point.residual[laneIndex(row, lane, lanes)];
        const by_volts = accuracy.vntol * @abs(conductance);
        const floor = if (system.voltage[row]) accuracy.abstol + if (loose) by_volts / slack else by_volts else accuracy.vntol;
        // What the residual holds beyond the resting currents is what the charges move.
        const share = @abs(residual) / (accuracy.reltol * (size + @abs(residual - sum)) + floor);
        // `<=` is false on NaN.
        if (share <= worst) continue;
        worst = if (std.math.isNan(share)) std.math.inf(f64) else share;
        found = .{ .unknown = @intCast(row), .amount = @floatCast(residual) };
    }
    return found;
}

/// The instance, counted through every batch, whose evaluation staged `cell`.
fn instanceOf(layout: anytype, cell: u32) usize {
    const by = layout.stagedBy(cell);
    return layout.offsets[by.batch].first_instance + by.instance;
}
