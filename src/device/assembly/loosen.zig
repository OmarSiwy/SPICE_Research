//! The start of a transient, let go: the point it begins at in; the same with every node that no ideal source holds a trace
//! beside it, out. An oscillator without a push has a point at which every current balances, and Newton finds it to the last bit:
//! then no step moves anything, and a ring that no builder would see at rest stands still for the whole run. ngspice leaves such
//! points because it solves them no better than its tolerance. The trace is a ten-millionth of that tolerance: a point that holds takes it
//! back within its own time constants, one that does not falls from it as from the noise of its transistors.
//! Cites: docs/DECISIONS.md T19, T24; `research/ring_start`.
//!
//! Contents:
//! - `pub const trace: f64`: the most a node is moved by, a share of its volts and one more.
//! - `pub fn loosen(gpa: Allocator, circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, most: []const f64, begun: []f64, pool: *exec.Pool, width: exec.Width, site: Site) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const root = @import("root.zig");
const Circuit = core.circuit.Circuit;
const Layout = root.Layout;
const Site = root.Site;
const Stage = root.Stage;
const laneIndex = core.lanes.laneIndex;

/// Some hundreds of times the last bit of any voltage, and at a volt a ten-millionth of `vntol`.
pub const trace: f64 = 1e-13;

/// A batch of formulas at two points: what each staged at `x` and at `side`, a trace beside it.
const Formulas = struct {
    outputs: []const device.abi.Output,
    /// The batch's own unknowns in the circuit's, `count` for each of its own.
    entries: []const u32,
    count: usize,
    lanes: usize,
    x: []const f64,
    side: []const f64,
    before: []const f64,
    after: []const f64,

    /// Where unknown `own` of an instance lies in `x`.
    fn at(of: *const Formulas, own: usize, instance: usize, lane: usize) usize {
        return laneIndex(of.entries[own * of.count + instance], lane, of.lanes);
    }

    /// Whether some current of the instance is at `side` another than its slopes at `x` say, by over half of what they say and its rounding, or is no number there.
    fn strays(of: *const Formulas, instance: usize, lane: usize) bool {
        for (of.outputs, 0..) |row, number| {
            if (row.plane != .f) continue;
            const cell = laneIndex(number * of.count + instance, lane, of.lanes);
            var gap = of.after[cell] - of.before[cell];
            var moved: f64 = 0;
            var size = @abs(of.after[cell]) + @abs(of.before[cell]);
            for (of.outputs, 0..) |partial, other| if (partial.plane == .g and partial.row == row.row) {
                const slope = of.before[laneIndex(other * of.count + instance, lane, of.lanes)];
                const unknown = of.at(partial.column, instance, lane);
                const step = slope * (of.side[unknown] - of.x[unknown]);
                gap -= step;
                moved += @abs(step);
                size += @abs(slope * of.x[unknown]);
            };
            if (!(@abs(gap) <= moved / 2 + 1e-14 * size) or !std.math.isFinite(moved)) return true;
        }
        return false;
    }
};

/// Writes `x` into `begun`, each node moved by up to its lane's `most` of its volts and one more, no two alike. Three kinds stay. Those an ideal source holds,
/// a voltage source or a device whose own current a node takes and that stores nothing: the charge behind them would come back
/// through the source at once. Those of a switch. And those of a formula, a device that neither limits nor stores, that does not go there by its slope: at the edge of a
/// root, or where two volts that are compared are equal, it has no value or another a trace beside, on one side or the other (`strays`);
/// with what only resistors tie to them, which would take them along.
/// A linear circuit has one answer, and is left as it is. Evaluates the formulas three times, more often where one strays; scratch from `gpa`.
/// Asserts planes as `linearize`'s and one `most` a lane.
pub fn loosen(gpa: Allocator, circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, most: []const f64, begun: []f64, pool: *exec.Pool, width: exec.Width, site: Site) Allocator.Error!void {
    const lanes: usize = stage.lane_count;
    assert(x.len == @as(usize, layout.entry_count) * lanes and begun.len == x.len and most.len == lanes);
    @memcpy(begun, x);
    if (circuit.isLinear() or std.mem.allEqual(f64, most, 0)) return;
    for (0..circuit.nodeCount()) |node| {
        // The golden ratio's multiples fall evenly over a turn, neighbours far apart.
        const turn: i32 = @bitCast(@as(u32, @truncate(node + 1)) *% 0x9e37_79b9);
        for (most, 0..) |own, lane| {
            const volts = x[laneIndex(node, lane, lanes)];
            begun[laneIndex(node, lane, lanes)] = volts + own * (1 + @abs(volts)) * (@as(f64, @floatFromInt(turn)) / (1 << 31));
        }
    }
    const sources = circuit.voltage_sources;
    for ([_][]const core.circuit.NodeId{ sources.plus, sources.minus }) |held| hold(held, x, begun, lanes);
    for (circuit.batches) |batch| {
        const record = device.layoutOf(device.kindOf(batch));
        if (record.site_count != 0) continue;
        if (batch.plane == .iteration and !record.limits and record.state_count != 0) for (0..batch.terminal_count) |terminal| hold(batch.terminal(@intCast(terminal)), x, begun, lanes);
        for (record.outputs[0..record.linearize_count]) |output| {
            if (output.plane == .g and output.row < batch.terminal_count and record.flows >> @intCast(output.column) & 1 != 0) hold(batch.terminal(output.row), x, begun, lanes);
        }
    }
    for (circuit.batches) |batch| {
        if (isFormula(batch)) break;
    } else return;
    // As far on the other side: a node comes there on its way back.
    const mirrored = try gpa.dupe(f64, x);
    defer gpa.free(mirrored);
    for (mirrored, begun) |*value, one| value.* += value.* - one;
    // The nodes that stay for a formula's sake, by their place in `x`.
    const stays = try gpa.alloc(bool, x.len);
    defer gpa.free(stays);
    @memset(stays, false);
    // A node that one formula keeps may have been what another compared with: each round keeps one more at least.
    var strayed = true;
    while (strayed) {
        strayed = false;
        for (circuit.batches, 0..) |batch, index| if (isFormula(batch)) {
            const offsets = layout.offsets[index];
            const cells = stage.cells[offsets.first_cell * lanes ..][0 .. layout.staged[index].outputs.len * batch.instance_count * lanes];
            root.linearizeInstances(circuit, layout, stage, x, index, 0, batch.instance_count, pool, width, site);
            const before = try gpa.dupe(f64, cells);
            defer gpa.free(before);
            for ([_][]const f64{ begun, mirrored }) |side| {
                root.linearizeInstances(circuit, layout, stage, side, index, 0, batch.instance_count, pool, width, site);
                const of: Formulas = .{ .outputs = layout.staged[index].outputs, .entries = layout.entries[offsets.first_unknown..], .count = batch.instance_count, .lanes = lanes, .x = x, .side = side, .before = before, .after = cells };
                for (0..batch.instance_count) |instance| for (0..lanes) |lane| if (of.strays(instance, lane)) for (0..batch.terminal_count) |terminal| {
                    const at = of.at(terminal, instance, lane);
                    if (begun[at] == x[at]) continue; // it stays as it is: a source holds it, or it is ground
                    begun[at], mirrored[at], stays[at], strayed = .{ x[at], x[at], true, true };
                };
            }
        };
        // What only resistors tie to such a node would take it along.
        var spreads = strayed;
        while (spreads) {
            spreads = false;
            for (circuit.resistors.a, circuit.resistors.b) |one, other| if (one != core.circuit.ground and other != core.circuit.ground) for (0..lanes) |lane| {
                const ends = .{ laneIndex(one.index(), lane, lanes), laneIndex(other.index(), lane, lanes) };
                if (stays[ends[0]] == stays[ends[1]]) continue;
                const at = if (stays[ends[0]]) ends[1] else ends[0];
                if (begun[at] == x[at]) continue;
                begun[at], mirrored[at], stays[at], spreads = .{ x[at], x[at], true, true };
            };
        }
    }
}

// ---- private ----

/// Whether `batch` is of formulas: it follows the iterate, and neither limits nor stores nor remembers.
fn isFormula(batch: core.circuit.Batch) bool {
    const record = device.layoutOf(device.kindOf(batch));
    return batch.plane == .iteration and batch.instance_count > 0 and !record.limits and record.site_count == 0 and record.state_count == 0;
}

/// Puts every lane of `begun` back at `x` on `nodes`.
fn hold(nodes: []const core.circuit.NodeId, x: []const f64, begun: []f64, lanes: usize) void {
    for (nodes) |node| if (node != core.circuit.ground) for (0..lanes) |lane| {
        const at = laneIndex(node.index(), lane, lanes);
        begun[at] = x[at];
    };
}
