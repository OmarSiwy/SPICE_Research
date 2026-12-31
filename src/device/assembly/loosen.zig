//! The start of a transient, let go: the point it begins at in; the same with every node that no ideal source holds a trace
//! beside it, out. An oscillator without a push has a point at which every current balances, and Newton finds it to the last bit:
//! then no step moves anything, and a ring that no builder would see at rest stands still for the whole run. ngspice leaves such
//! points because it solves them no better than its tolerance. The trace is a ten-millionth of that tolerance: a point that holds takes it
//! back within its own time constants, one that does not falls from it as from the noise of its transistors.
//! Cites: docs/DECISIONS.md T19; `research/ring_start`.
//!
//! Contents:
//! - `pub const trace: f64`: the most a node is moved by, a share of its volts and one more.
//! - `pub fn loosen(circuit: *const Circuit, start: []const f64, x: []f64, lane: usize, lanes: usize, most: f64) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const device = @import("device");
const Circuit = core.circuit.Circuit;
const laneIndex = core.lanes.laneIndex;

/// Some hundreds of times the last bit of any voltage, and at a volt a ten-millionth of `vntol`.
pub const trace: f64 = 1e-13;

/// Writes `start`'s nodes into lane `lane` of `x`, each moved by up to `most` of its volts and one more, no two alike. Two kinds stay. Those an ideal source holds, a voltage
/// source or a device whose own current a node takes and that stores nothing: the charge behind them would come back
/// through the source at once. And those of a formula, a device that neither limits nor stores: a root at 0 V has no value a trace below it.
/// A linear circuit has one answer, and is left as it is. With `most` zero every node is `start`'s again.
pub fn loosen(circuit: *const Circuit, start: []const f64, x: []f64, lane: usize, lanes: usize, most: f64) void {
    const nodes = circuit.nodeCount();
    assert(start.len >= nodes and x.len >= start.len * lanes and lane < lanes);
    if (circuit.isLinear()) return;
    for (start[0..nodes], 0..) |volts, node| {
        // The golden ratio's multiples fall evenly over a turn, neighbours far apart.
        const turn: i32 = @bitCast(@as(u32, @truncate(node + 1)) *% 0x9e37_79b9);
        x[laneIndex(node, lane, lanes)] = volts + most * (1 + @abs(volts)) * (@as(f64, @floatFromInt(turn)) / (1 << 31));
    }
    const sources = circuit.voltage_sources;
    for ([_][]const core.circuit.NodeId{ sources.plus, sources.minus }) |held| hold(held, start, x, lane, lanes);
    for (circuit.batches) |batch| {
        const record = device.layoutOf(device.kindOf(batch));
        if (record.site_count != 0) continue;
        if (batch.plane == .iteration and !record.limits) for (0..batch.terminal_count) |terminal| hold(batch.terminal(@intCast(terminal)), start, x, lane, lanes);
        for (record.outputs[0..record.linearize_count]) |output| {
            if (output.plane == .g and output.row < batch.terminal_count and record.flows >> @intCast(output.column) & 1 != 0) hold(batch.terminal(output.row), start, x, lane, lanes);
        }
    }
}

// ---- private ----

/// Puts lane `lane` of `x` back at `start` on `nodes`.
fn hold(nodes: []const core.circuit.NodeId, start: []const f64, x: []f64, lane: usize, lanes: usize) void {
    for (nodes) |node| if (node != core.circuit.ground) {
        x[laneIndex(node.index(), lane, lanes)] = start[node.index()];
    };
}
