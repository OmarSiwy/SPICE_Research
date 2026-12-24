//! Where the inner nodes of closed transistors start when a transient's
//! start does not say: the start's unknowns in; the inner nodes it leaves at
//! zero where they rest with their terminals held, out. Whoever gives a
//! start by its nodes, as ngspice's `.ic` and `uic` do, cannot name a node inside
//! a transistor, and at zero volts inside one that stands at the supply it would hold a junction on by all of it.
//! Newton's iterations over each transistor's inner equations alone, which `inner.zig` solves.
//! Cites: docs/DECISIONS.md DN1.
//!
//! Contents:
//! - `pub fn settle(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []f64, marks: []f64, pool: *exec.Pool, width: exec.Width, site: Site) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const inner = @import("inner.zig");
const root = @import("root.zig");
const Blocked = @import("blocks.zig").Blocked;
const rows = @import("blocks.zig").rows;
const directions = @import("blocks.zig").directions;
const Circuit = core.circuit.Circuit;
const Layout = root.Layout;
const Stage = root.Stage;
const Site = root.Site;

/// The most iterations: a junction is limited to a few thermal volts each, and the start is an estimate all the same.
const iterations_max = 50;
/// The volts under which an inner node has settled.
const settled = 1e-9;

/// The inner nodes of one element of a closed batch.
const Nodes = struct {
    blocked: *const Blocked,
    layout: Layout,
    instance: usize,
    lane: usize,
    lanes: usize,
    count: usize,

    fn of(blocked: *const Blocked, layout: Layout, lanes: usize, element: usize) Nodes {
        return .{ .blocked = blocked, .layout = layout, .instance = element / lanes, .lane = element % lanes, .lanes = lanes, .count = blocked.shape.node_count };
    }

    /// Where inner node `node` stands in a plane of the unknowns.
    fn at(nodes: *const Nodes, node: usize) usize {
        return core.lanes.laneIndex(nodes.blocked.first_node + node * nodes.blocked.instance_count + nodes.instance, nodes.lane, nodes.lanes);
    }

    /// The volts of terminal `terminal`, by the order of the block's rows.
    fn terminal(nodes: *const Nodes, x: []const f64, which: usize) f64 {
        const entry = nodes.layout.entries[nodes.blocked.first_unknown + @as(usize, nodes.blocked.shape.unknown[which]) * nodes.blocked.instance_count + nodes.instance];
        return x[core.lanes.laneIndex(entry, nodes.lane, nodes.lanes)];
    }

    /// Moves the nodes where the record says they rest, and returns the most volts one moved.
    fn follow(nodes: *const Nodes, stage: *const Stage, x: []f64) f64 {
        const record = (@as(usize, nodes.blocked.first_entry) + nodes.instance * nodes.blocked.column_count + inner.nodes_at) * nodes.lanes + nodes.lane;
        const step = inner.nodesLen(nodes.count) * nodes.lanes;
        const base = nodes.terminal(x, directions);
        var most: f64 = 0;
        for (0..nodes.count) |node| {
            var volts = base - stage.pulled[record + node * nodes.lanes];
            for (0..directions) |k| volts -= stage.pulled[record + (1 + k) * step + node * nodes.lanes] * (nodes.terminal(x, k) - base);
            most = @max(most, @abs(volts - x[nodes.at(node)]));
            x[nodes.at(node)] = volts;
        }
        return most;
    }
};

/// Moves the inner nodes of every transistor that has them all at zero in `x` to where they rest with its terminals as `x` has
/// them, a transistor at zero volts too, and leaves every other unknown. `x` is laid out as `linearize`'s, `marks` is scratch as long. Allocates nothing.
/// Does nothing where no batch is closed over its inner nodes.
pub fn settle(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []f64, marks: []f64, pool: *exec.Pool, width: exec.Width, site: Site) void {
    assert(marks.len + stage.lane_count >= x.len);
    if (!layout.closed) return;
    const lanes = stage.lane_count;
    var any = false;
    for (layout.blocked) |*blocked| if (blocked.shape.node_count > 0) for (0..blocked.instance_count * lanes) |element| {
        const nodes: Nodes = .of(blocked, layout, lanes, element);
        const left = for (0..nodes.count) |node| {
            if (x[nodes.at(node)] != 0) break false;
        } else true;
        marks[nodes.at(0)] = @floatFromInt(@intFromBool(left));
        if (!left) continue;
        any = true;
        for (0..nodes.count) |node| x[nodes.at(node)] = nodes.terminal(x, directions);
    };
    if (!any) return;
    root.seedLimits(circuit, layout, stage, x, pool);
    for (0..iterations_max) |_| {
        root.linearize(.iteration, circuit, layout, stage, x, pool, width, site);
        inner.close(&.{ .blocked = layout.blocked, .cells = stage.cells, .out = stage.padded(), .unknowns = stage.unknowns, .lane_count = lanes, .weights = &.{}, .history = &.{} }, pool);
        var most: f64 = 0;
        for (layout.blocked) |*blocked| if (blocked.shape.node_count > 0) for (0..blocked.instance_count * lanes) |element| {
            const nodes: Nodes = .of(blocked, layout, lanes, element);
            if (marks[nodes.at(0)] != 0) most = @max(most, nodes.follow(stage, x));
        };
        if (most <= settled) break;
    }
}

comptime {
    assert(directions + 1 == rows);
}
