//! Which of the nodes that a point holds need holding: a circuit, its
//! system and a point in; out, those that nothing holds yet, or the first that is held at other volts already. A source holds
//! a node through sources and coils, which are wires at rest, and gives it exact volts: asked for the same it is left out, and
//! asked for others the source would carry the difference through the hold, 1e10 A a volt, as it does in ngspice without a word.
//! Two nodes that a coil joins are one here, and so are the ends of a line without loss that share their reference. What a controlled source gives is not known before the solve, so its node is not held.
//! Cites: ngspice 47 `cktload.c` (the `.ic` of a transient's operating point); docs/DECISIONS.md C16.
//!
//! Contents:
//! - `pub const Clash = struct`: a node asked for at other volts than it has.
//! - `pub const Held = union(enum)`: what `of` finds.
//! - `pub fn of(gpa: Allocator, context: anytype, point: Point) Allocator.Error!Held`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const solver = @import("solver");
const root = @import("root.zig");
const Supplies = @import("supplies.zig").Supplies;
const Circuit = core.circuit.Circuit;

/// A node asked for at `asked` volts that has `stands`, NaN where a controlled source gives it.
pub const Clash = struct { node: core.UnknownId, asked: f64, stands: f64 };

/// The nodes to hold, or why they cannot be. The caller frees the list.
pub const Held = union(enum) { free: []root.Nodeset, clash: Clash };

const loss_field = std.meta.fieldIndex(device.Device(.line).Instance, "loss").?;

/// The volts under which two values of a node are the same: SPICE's `vntol`.
const same = 1e-6;

/// Those of `point.held` that need a hold on the circuit and system of `context`. One Dijkstra over the resistors where there are any.
pub fn of(gpa: Allocator, context: anytype, point: root.Point) Allocator.Error!Held {
    if (point.held.len == 0) return .{ .free = &.{} };
    const circuit: *const Circuit = context.circuit;
    var free: std.ArrayList(root.Nodeset) = .empty;
    errdefer free.deinit(gpa);
    var supplies: Supplies = try .init(gpa, circuit);
    defer supplies.deinit(gpa);
    const sources = try gpa.dupe(f64, circuit.voltage_sources.volts);
    defer gpa.free(sources);
    if (point.source != .none) sources[point.source.index()] = point.volts;
    // Per node that stands for those coils join, its volts: a source's, then what is asked; NaN for none yet.
    const volts = try gpa.alloc(f64, circuit.nodeCount() + 1);
    defer gpa.free(volts);
    supplies.write(circuit, sources, 1, volts);
    for (volts, supplies.origin, 0..) |*value, origin, node| if (origin != node) {
        value.* = std.math.nan(f64);
    };
    volts[volts.len - 1] = 0;
    // A coil's current is no source's.
    const voltage = try gpa.dupe(bool, context.system.voltage);
    defer gpa.free(voltage);
    for (supplies.coils) |coil| voltage[coil.current] = true;
    const joined = try gpa.dupe(u32, supplies.joined);
    defer gpa.free(joined);
    for (circuit.batches) |batch| if (device.kindOf(batch) == .line) for (0..batch.instance_count) |instance| {
        // Between references of their own its ends stay as a source's are: refused.
        if (batch.terminal(1)[instance] != batch.terminal(3)[instance]) continue;
        for (0..2) |end| voltage[batch.internal(@intCast(end), @intCast(instance)).index()] = true;
        if (batch.field(loss_field)[instance] != 0) continue;
        const near, const far = .{ joined[indexOf(circuit, batch.terminal(0)[instance])], joined[indexOf(circuit, batch.terminal(2)[instance])] };
        const stays, const goes = if (supplies.origin[far] == far) .{ far, near } else .{ near, far };
        for (joined) |*of_one| if (of_one.* == goes) {
            of_one.* = stays;
        };
    };
    for (point.held) |hold| {
        const node = Circuit.unknownOf(hold.node);
        const stands = &volts[joined[node.index()]];
        const wired = supplies.origin[joined[node.index()]] == joined[node.index()];
        if (@abs(stands.* - hold.volts) > same or !wired and solver.nonlinear.homotopy.carriesCurrent(context.system.conductance.pattern, voltage, node.index())) {
            free.deinit(gpa);
            return .{ .clash = .{ .node = node, .asked = hold.volts, .stands = stands.* } };
        }
        if (wired) continue;
        stands.* = hold.volts;
        try free.append(gpa, hold);
    }
    return .{ .free = try free.toOwnedSlice(gpa) };
}

// ---- private ----

fn indexOf(circuit: *const Circuit, node: core.circuit.NodeId) usize {
    return if (node == .none) circuit.nodeCount() else node.index();
}
