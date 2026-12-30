//! Where a circuit comes to rest, begun without its wires: a circuit that only time brings to rest in; its volts near that rest out. Nodes that wires join are
//! one, their capacitors add up, and the smaller circuit settles from zero volts; every node of a wire is given its volts. After layout most nodes are of
//! wires, and their steps are what the settling costs. It is a start alone: the whole circuit's own Newton ends there or refuses it.
//! Cites: `research/near`; docs/DECISIONS.md C21.
//!
//! Contents:
//! - `pub fn start(comptime T: type, gpa: Allocator, context: anytype, own: *const assembly.Stage, volts: []const f64, x: []f64) Allocator.Error!bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const assembly = @import("assembly");
const adrift = @import("adrift.zig");
const late = @import("late.zig");
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;

/// A resistor of 1 kilohm or less is a wire.
const wire_siemens = 1e-3;

/// Writes into `x` (the unknowns, then ground) where the circuit without its wires comes to rest from the volts there, its sources at `volts` and its instance
/// fields those of `own`. False, with `x` as it was, where it comes to none or less than a third of the nodes would go. Errors: `OutOfMemory`. Asserts one lane.
pub fn start(comptime T: type, gpa: Allocator, context: anytype, own: *const assembly.Stage, volts: []const f64, x: []f64) Allocator.Error!bool {
    assert(own.lane_count == 1);
    const whole = context.circuit;
    const node_of = try gpa.alloc(NodeId, whole.nodeCount());
    defer gpa.free(node_of);
    const count = try netsOf(gpa, whole, node_of);
    if (3 * @as(u64, count) > 2 * @as(u64, whole.nodeCount())) return false;
    var quotient: core.quotient.Quotient = try .init(gpa, whole, .{ .node_of = node_of, .node_count = count });
    defer quotient.deinit();
    const circuit = &quotient.circuit;
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    layout.widths = context.layout.widths;
    const voltage = try T.voltagesOf(gpa, circuit);
    defer gpa.free(voltage);
    const nodes = try adrift.of(gpa, circuit, context.pool, context.site, null);
    defer gpa.free(nodes);
    const island_of = try adrift.islandsOf(gpa, circuit, voltage, context.pool, context.site, null);
    defer gpa.free(island_of);
    var stage: assembly.Stage = try .init(gpa, circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    @memcpy(stage.fields, own.fields);
    const near = try gpa.alloc(f64, circuit.unknown_count + 1);
    defer gpa.free(near);
    @memset(near, 0);
    for (x[0..whole.nodeCount()], node_of) |begins, net| if (begins != 0 and net != .none) {
        near[net.index()] = begins;
    };
    const alone = .{ .circuit = circuit, .layout = layout, .accuracy = context.accuracy, .pool = context.pool, .width = context.width, .site = context.site };
    if (!try late.settle(T, gpa, alone, &stage, volts, near, .{ .nodes = nodes, .of = island_of, .always = true }, .as_a_start)) return false;
    quotient.spread(near, x);
    return true;
}

// ---- private ----

/// Writes per node of `circuit` the net it is on, or ground, and returns how many there are: two nodes are on one where wires join them. A node of a source stays
/// apart from another's and from ground, whatever joins them.
fn netsOf(gpa: Allocator, circuit: *const Circuit, node_of: []NodeId) Allocator.Error!u32 {
    const n = circuit.nodeCount();
    const parent = try gpa.alloc(u32, n + 1);
    defer gpa.free(parent);
    for (parent, 0..) |*of, node| of.* = @intCast(node);
    // The root of a set with a node of a source is that node.
    const is_fixed = try gpa.alloc(bool, n + 1);
    defer gpa.free(is_fixed);
    @memset(is_fixed, false);
    is_fixed[n] = true;
    for ([_][]const NodeId{ circuit.voltage_sources.plus, circuit.voltage_sources.minus }) |ends| for (ends) |node| {
        if (node != .none) is_fixed[node.index()] = true;
    };
    for (circuit.resistors.a, circuit.resistors.b, circuit.resistors.siemens) |a, b, siemens| if (siemens >= wire_siemens) {
        const one = adrift.rootOf(parent, if (a == .none) n else a.index());
        const other = adrift.rootOf(parent, if (b == .none) n else b.index());
        if (is_fixed[one] and is_fixed[other]) continue;
        if (is_fixed[one]) parent[other] = one else parent[one] = other;
    };
    var count: u32 = 0;
    for (node_of, 0..) |*net, node| if (adrift.rootOf(parent, @intCast(node)) == node) {
        net.* = .from(count);
        count += 1;
    };
    for (node_of, 0..) |*net, node| {
        const root = adrift.rootOf(parent, @intCast(node));
        net.* = if (root == n) .none else node_of[root];
    }
    return count;
}
