//! The names of a circuit's unknowns, as the output layer types them: a
//! circuit in; the scale `time`, then one name per unknown in the plane's
//! order out: a node voltage `v(name)`, a source's branch current
//! `i(v<k>)`, a device's internal unknown `i(batch<b>.<instance>.<unknown>)`.
//! Every analysis that publishes the unknowns takes its columns from here.
//! Cites: docs/OUTPUT.md ("Names carry meaning": how a writer types a variable).
//!
//! Contents:
//! - `pub fn names(arena: Allocator, circuit: *const Circuit) Allocator.Error![]const []const u8`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Circuit = core.circuit.Circuit;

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
