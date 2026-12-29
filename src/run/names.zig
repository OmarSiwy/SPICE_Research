//! The names of a circuit's unknowns, as the output layer types them: a
//! circuit in; the scale `time`, then one name per unknown in the plane's
//! order out: a node voltage `v(name)`, a source's branch current
//! `i(v<k>)`, a device's internal unknown `i(batch<b>.<instance>.<unknown>)`.
//! Every analysis that publishes the unknowns takes its columns from here.
//! Cites: docs/OUTPUT.md ("Names carry meaning": how a writer types a variable).
//!
//! Contents:
//! - `pub fn names(arena: Allocator, circuit: *const Circuit) Allocator.Error![]const []const u8`
//! - `pub fn writeCurrent(writer: *std.Io.Writer, circuit: *const Circuit, current: core.UnknownId) std.Io.Writer.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;

/// The variable names of a waveform, as the output layer types them: the
/// scale `time`, then the unknowns, a node voltage `v(name)`, a source's
/// branch current `i(v<k>)`, a device's internal unknown
/// `i(batch<b>.<instance>.<unknown>)`; a single point drops the scale.
/// Allocated from `arena`.
pub fn names(arena: Allocator, circuit: *const Circuit) Allocator.Error![]const []const u8 {
    const named_list = try arena.alloc([]const u8, circuit.unknown_count + 1);
    named_list[0] = "time";
    const list = named_list[1..];
    for (0..circuit.nodeCount()) |node| list[node] = try std.fmt.allocPrint(arena, "v({s})", .{circuit.nodeName(.from(node))});
    for (0..circuit.voltage_sources.volts.len) |k| {
        list[circuit.voltage_sources.first_branch.index() + k] = try std.fmt.allocPrint(arena, "i(v{d})", .{k});
    }
    var named: usize = circuit.nodeCount() + circuit.voltage_sources.volts.len;
    for (circuit.batches, 0..) |batch, batch_index| for (0..batch.internal_count) |internal| for (0..batch.instance_count) |instance| {
        if (!batch.ownsInternal(@intCast(internal))) continue;
        const unknown = batch.internal(@intCast(internal), @intCast(instance));
        list[unknown.index()] = try std.fmt.allocPrint(arena, "i(batch{d}.{d}.{d})", .{ batch_index, instance, internal });
        named += 1;
    };
    // Nodes, branches and internal unknowns are every unknown, once.
    assert(named == list.len);
    return named_list;
}

/// Writes which element `current` belongs to, as `names` calls it, with the
/// element's model and its nodes in order: `i(batch2.0.4) vcvs out 0 in 0`, or `i(v3) source vdd core`.
/// Asserts that `current` is a source's branch current or a device's internal unknown.
pub fn writeCurrent(writer: *std.Io.Writer, circuit: *const Circuit, current: core.UnknownId) std.Io.Writer.Error!void {
    const sources = circuit.voltage_sources;
    const from: u32 = circuit.nodeCount();
    assert(current.index() >= from and current.index() < circuit.unknown_count);
    if (current.index() < from + sources.volts.len) {
        const k = current.index() - from;
        try writer.print("i(v{d}) source", .{k});
        for ([_]NodeId{ sources.plus[k], sources.minus[k] }) |node| try writer.print(" {s}", .{nameOf(circuit, node)});
        return;
    }
    for (circuit.parts) |part| for (0..circuit.batches[part.batch].internal_count) |internal| {
        const batch = circuit.batches[part.batch];
        if (!batch.ownsInternal(@intCast(internal)) or part.count == 0) continue;
        const first = batch.internal(@intCast(internal), part.first).index();
        if (current.index() < first or current.index() - first >= part.count) continue;
        const instance = current.index() - first + part.first;
        try writer.print("i(batch{d}.{d}.{d}) {s}", .{ part.batch, instance, internal, device.layoutOf(device.kindOf(batch)).name });
        for (0..batch.terminal_count) |terminal| try writer.print(" {s}", .{nameOf(circuit, batch.terminal(@intCast(terminal))[instance])});
        return;
    };
    unreachable;
}

// ---- private ----

fn nameOf(circuit: *const Circuit, node: NodeId) []const u8 {
    return if (node == core.circuit.ground) "0" else circuit.nodeName(node);
}
