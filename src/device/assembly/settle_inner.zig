//! Where the inner nodes of devices start when a transient's start does not
//! say: the start's unknowns in; the inner nodes it leaves at
//! zero where they rest with their terminals held, out. Whoever gives a
//! start by its nodes, as ngspice's `.ic` and `uic` do, cannot name a node inside
//! a device, and at zero volts inside one that stands at the supply it would hold a junction on by all of it.
//! Newton's iterations over each device's own inner equations, read from what its batch stages, so that a batch
//! closed over its inner nodes and one that keeps them in the matrix start alike.
//! Cites: ngspice 47 `mos1ic.c`, `bjtgetic.c` and `dioload.c` (`MODEUIC`: the volts of a device are its outer nodes'); docs/DECISIONS.md DN1 and DN5.
//!
//! Contents:
//! - `pub fn settle(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []f64, marks: []f64, pool: *exec.Pool, width: exec.Width, site: Site) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const solver = @import("solver");
const root = @import("root.zig");
const Circuit = core.circuit.Circuit;
const Layout = root.Layout;
const Stage = root.Stage;
const Site = root.Site;

/// The most iterations: a junction is limited to a few thermal volts each, and the start is an estimate all the same.
const iterations_max = 50;
/// The volts under which an inner node has settled.
const settled = 1e-9;
const unknowns_max = device.contract.unknowns_max;
const absent = std.math.maxInt(u8);

/// The inner nodes of one batch whose equations change with the iterate.
const Inside = struct {
    layout: Layout,
    index: usize,
    lanes: usize,
    /// The device's unknown of each inner node of its own, and the reverse, `absent` for any other.
    unknown: [unknowns_max]u8 = undefined,
    place: [unknowns_max]u8 = @splat(absent),
    count: usize = 0,

    fn of(circuit: *const Circuit, layout: Layout, index: usize, lanes: usize) ?Inside {
        const batch = circuit.batches[index];
        if (batch.plane != .iteration) return null;
        var inside: Inside = .{ .layout = layout, .index = index, .lanes = lanes };
        for (0..batch.internal_count) |node| if (batch.ownsInternal(@intCast(node))) {
            const unknown: u8 = @intCast(batch.terminal_count + node);
            inside.unknown[inside.count] = unknown;
            inside.place[unknown] = @intCast(inside.count);
            inside.count += 1;
        };
        return if (inside.count > 0) inside else null;
    }

    fn elements(inside: *const Inside) usize {
        return inside.layout.offsets[inside.index].instance_count * inside.lanes;
    }

    /// Where the device's unknown `unknown` of `element` stands in a plane of the unknowns.
    fn at(inside: *const Inside, unknown: usize, element: usize) usize {
        const offsets = inside.layout.offsets[inside.index];
        const entry = inside.layout.entries[offsets.first_unknown + unknown * offsets.instance_count + element / inside.lanes];
        return core.lanes.laneIndex(entry, element % inside.lanes, inside.lanes);
    }

    /// Moves the inner nodes of `element` by one step of Newton at rest, and returns the most volts one moved: none where they hang on a charge alone.
    fn follow(inside: *const Inside, stage: *const Stage, x: []f64, element: usize) f64 {
        const n = inside.count;
        const offsets = inside.layout.offsets[inside.index];
        var room: [unknowns_max * unknowns_max]f64 = undefined;
        var step_room: [unknowns_max]f64 = @splat(0);
        const matrix = room[0 .. n * n];
        const step = step_room[0..n];
        @memset(matrix, 0);
        for (inside.layout.staged[inside.index].outputs, 0..) |output, number| {
            if (output.plane != .f and output.plane != .g) continue;
            const row = inside.place[output.row];
            if (row == absent) continue;
            const value = stage.cells[(offsets.first_cell + number * offsets.instance_count) * inside.lanes + element];
            if (output.plane == .f) step[row] -= value else if (inside.place[output.column] != absent) matrix[row * n + inside.place[output.column]] += value;
        }
        solver.linear.dense_lu.solveDense(n, matrix, step) catch return 0;
        var most: f64 = 0;
        for (step, inside.unknown[0..n]) |volts, unknown| {
            x[inside.at(unknown, element)] += volts;
            most = @max(most, @abs(volts));
        }
        return most;
    }
};

/// Moves the inner nodes of every device that has them all at zero in `x` to where they rest with its terminals as `x` has
/// them, a device at zero volts too, and leaves every other unknown. `x` is laid out as `linearize`'s, `marks` is scratch as long. Allocates nothing.
/// Does nothing where no device has nodes of its own.
pub fn settle(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []f64, marks: []f64, pool: *exec.Pool, width: exec.Width, site: Site) void {
    assert(marks.len + stage.lane_count >= x.len);
    const lanes = stage.lane_count;
    var any = false;
    for (0..circuit.batches.len) |index| {
        const inside = Inside.of(circuit, layout, index, lanes) orelse continue;
        const record = device.layoutOf(device.kindOf(circuit.batches[index]));
        const from = if (record.reference < record.terminal_count) record.reference else 0;
        for (0..inside.elements()) |element| {
            const left = for (inside.unknown[0..inside.count]) |unknown| {
                if (x[inside.at(unknown, element)] != 0) break false;
            } else true;
            marks[inside.at(inside.unknown[0], element)] = @floatFromInt(@intFromBool(left));
            if (!left) continue;
            any = true;
            for (inside.unknown[0..inside.count]) |unknown| x[inside.at(unknown, element)] = x[inside.at(from, element)];
        }
    }
    if (!any) return;
    root.seedLimits(circuit, layout, stage, x, pool);
    for (0..iterations_max) |_| {
        root.linearize(.iteration, circuit, layout, stage, x, pool, width, site);
        var most: f64 = 0;
        for (0..circuit.batches.len) |index| {
            const inside = Inside.of(circuit, layout, index, lanes) orelse continue;
            for (0..inside.elements()) |element| {
                if (marks[inside.at(inside.unknown[0], element)] != 0) most = @max(most, inside.follow(stage, x, element));
            }
        }
        if (most <= settled) break;
    }
}
