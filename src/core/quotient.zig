//! A smaller circuit made of a circuit whose nodes fall into classes: per node its class in; the circuit with one node a class out, and per unknown of the
//! whole one the unknown of the small one that stands for it, by which a solution is spread. A resistor or a capacitor between two nodes of one class goes.
//! The cards, the shapes and every other column that stays as it was are the whole circuit's own.
//! Cites: Golub and Van Loan 2013 section 2.1 (the matrix of the classes is `P^T A P`); docs/DECISIONS.md C21.
//!
//! Contents:
//! - `pub const Quotient = struct`
//!     - `pub fn init(gpa: Allocator, whole: *const Circuit, node_of: []const NodeId, node_count: u32) Allocator.Error!Quotient`
//!     - `pub fn deinit(quotient: *Quotient) void`
//!     - `pub fn spread(quotient: *const Quotient, small: []const f64, whole: []f64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const circuits = @import("circuit.zig");
const Circuit = circuits.Circuit;
const NodeId = circuits.NodeId;
const ground = circuits.ground;

/// The small circuit and who stands for whom. Borrows the whole circuit, which must outlive it.
pub const Quotient = struct {
    /// Its nodes have no names. Freed by `deinit` here and not by its own.
    circuit: Circuit,
    /// Per unknown of the whole circuit, then its ground, the unknown of the small one with its value; that one's ground, at its unknown count, for ground.
    unknown_of: []const u32,

    /// The circuit in which node `n` of `whole` is node `node_of[n]`, one of `node_count` or ground. Errors: `OutOfMemory`.
    /// Asserts a class a node, and that no source has both its ends in one.
    pub fn init(gpa: Allocator, whole: *const Circuit, node_of: []const NodeId, node_count: u32) Allocator.Error!Quotient {
        assert(node_of.len == whole.nodeCount());
        assert(node_count <= node_of.len);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const memory = arena.allocator();
        const gone: u32 = whole.nodeCount() - node_count;
        var small = whole.*;
        small.adopted = &.{};
        small.unknown_count = whole.unknown_count - gone;
        const name_starts = try memory.alloc(u32, @as(usize, node_count) + 1);
        @memset(name_starts, 0);
        small.name_starts = name_starts;
        small.name_bytes = &.{};

        const sources = &small.voltage_sources;
        sources.plus = try mapped(memory, node_of, sources.plus);
        sources.minus = try mapped(memory, node_of, sources.minus);
        if (std.debug.runtime_safety) for (sources.plus, sources.minus) |plus, minus| assert(plus != minus);
        if (sources.first_branch != .none) sources.first_branch = .from(sources.first_branch.index() - gone);

        const resistors = whole.resistors;
        const joined = try pairs(memory, node_of, resistors.a, resistors.b, resistors.siemens);
        small.resistors = .{ .a = joined.a, .b = joined.b, .siemens = joined.value };

        // A capacitor of the coupling class may have come to ground.
        const coupling = whole.coupling_capacitors;
        const between = try pairs(memory, node_of, coupling.a, coupling.b, coupling.farads);
        const grounded = whole.grounded_capacitors;
        var nodes: std.ArrayList(NodeId) = try .initCapacity(memory, grounded.node.len + between.a.len);
        var farads: std.ArrayList(f64) = try .initCapacity(memory, grounded.node.len + between.a.len);
        for (grounded.node, grounded.farads) |node, value| if (node_of[node.index()] != ground) {
            nodes.appendAssumeCapacity(node_of[node.index()]);
            farads.appendAssumeCapacity(value);
        };
        var kept: usize = 0;
        for (between.a, between.b, between.value) |a, b, value| if (a == ground or b == ground) {
            nodes.appendAssumeCapacity(if (a == ground) b else a);
            farads.appendAssumeCapacity(value);
        } else {
            between.a[kept], between.b[kept], between.value[kept] = .{ a, b, value };
            kept += 1;
        };
        small.grounded_capacitors = .{ .node = nodes.items, .farads = farads.items };
        small.coupling_capacitors = .{ .a = between.a[0..kept], .b = between.b[0..kept], .farads = between.value[0..kept] };

        const batches = try memory.dupe(circuits.Batch, whole.batches);
        for (batches) |*batch| {
            batch.terminals = try mapped(memory, node_of, batch.terminals);
            if (batch.first_internal != .none) batch.first_internal = .from(batch.first_internal.index() - gone);
            batch.parts = try moved(memory, batch.parts, gone);
        }
        small.batches = batches;
        small.parts = try moved(memory, whole.parts, gone);

        // Every branch and inner unknown stays, in its order behind the nodes.
        const unknown_of = try memory.alloc(u32, @as(usize, whole.unknown_count) + 1);
        for (unknown_of, 0..) |*of, unknown| of.* = if (unknown >= node_of.len) @intCast(unknown - gone) else if (node_of[unknown] == ground) small.unknown_count else node_of[unknown].index();
        small.arena = arena;
        return .{ .circuit = small, .unknown_of = unknown_of };
    }

    /// Frees the small circuit and what stands beside it, and nothing of the whole one.
    pub fn deinit(quotient: *Quotient) void {
        quotient.circuit.arena.deinit();
        quotient.* = undefined;
    }

    /// Gives every unknown of the whole circuit, then its ground, the value in `small` (its unknowns, then ground) of what stands for it. Asserts both sizes.
    pub fn spread(quotient: *const Quotient, small: []const f64, whole: []f64) void {
        assert(small.len == quotient.circuit.unknown_count + 1);
        for (whole, quotient.unknown_of) |*value, of| value.* = small[of];
    }
};

/// Elements between two nodes.
const Pairs = struct { a: []NodeId, b: []NodeId, value: []f64 };

// ---- private ----

/// `nodes` as the small circuit has them.
fn mapped(memory: Allocator, node_of: []const NodeId, nodes: []const NodeId) Allocator.Error![]NodeId {
    const out = try memory.alloc(NodeId, nodes.len);
    for (out, nodes) |*to, node| to.* = if (node == ground) ground else node_of[node.index()];
    return out;
}

/// `parts` with their inner unknowns `gone` places further on.
fn moved(memory: Allocator, parts: []const circuits.Part, gone: u32) Allocator.Error![]const circuits.Part {
    const out = try memory.dupe(circuits.Part, parts);
    for (out) |*part| if (part.first_internal != .none) {
        part.first_internal = .from(part.first_internal.index() - gone);
    };
    return out;
}

/// Those of the elements between `a` and `b` that still have two ends.
fn pairs(memory: Allocator, node_of: []const NodeId, a: []const NodeId, b: []const NodeId, values: []const f64) Allocator.Error!Pairs {
    const out: Pairs = .{ .a = try mapped(memory, node_of, a), .b = try mapped(memory, node_of, b), .value = try memory.alloc(f64, values.len) };
    var count: usize = 0;
    for (out.a, out.b, values) |one, other, value| {
        out.a[count], out.b[count], out.value[count] = .{ one, other, value };
        count += @intFromBool(one != other);
    }
    return .{ .a = out.a[0..count], .b = out.b[0..count], .value = out.value[0..count] };
}

// ---- tests ----

const testing = std.testing;

test "the circuit of the classes has their elements, and gives every unknown its class's value" {
    // Oracle: by hand. Nodes in, a, b, c, d; b joins a and d joins ground. The resistor from a to b and the capacitor from d to ground lie within a class; the capacitor from c to d comes
    // to ground. Unknowns: five nodes, the source's current, the inner unknowns of two instances; without two nodes the current is the fourth and those follow.
    const gpa = testing.allocator;
    var builder: circuits.Builder = try .init(gpa, .{ .nodes = 5, .name_bytes = 5, .voltage_sources = 1, .resistors = 3, .capacitors = 3, .batches = 1 });
    errdefer builder.deinit();
    var nodes: [5]NodeId = undefined;
    for (&nodes, "iabcd") |*node, *name| node.* = builder.node(name[0..1]);
    builder.voltageSource(nodes[0], ground, 1.5);
    for ([_][2]u8{ .{ 0, 1 }, .{ 1, 2 }, .{ 2, 3 } }, [_]f64{ 1e3, 1, 2e3 }) |ends, ohms| builder.resistor(nodes[ends[0]], nodes[ends[1]], ohms);
    builder.capacitor(nodes[4], ground, 1e-12);
    builder.capacitor(nodes[3], nodes[4], 2e-12);
    builder.capacitor(nodes[2], nodes[3], 3e-12);
    const batch = try builder.batch(.{ .kind = 3, .terminal_count = 2, .internal_count = 1, .field_count = 1, .plane = .iteration, .card = &.{7} }, 2);
    builder.instance(batch, &.{ nodes[2], nodes[4] }, &.{1});
    builder.instance(batch, &.{ nodes[3], ground }, &.{2});
    var whole = try builder.finish();
    defer whole.deinit();

    const in: NodeId = .from(0);
    const a: NodeId = .from(1);
    const c: NodeId = .from(2);
    var quotient: Quotient = try .init(gpa, &whole, &.{ in, a, a, c, ground }, 3);
    defer quotient.deinit();
    const small = quotient.circuit;
    try testing.expectEqual(3, small.nodeCount());
    try testing.expectEqual(6, small.unknown_count);
    try testing.expectEqual(3, small.voltage_sources.first_branch.index());
    try testing.expectEqualSlices(NodeId, &.{ in, a }, small.resistors.a);
    try testing.expectEqualSlices(NodeId, &.{ a, c }, small.resistors.b);
    try testing.expectEqualSlices(f64, &.{ 1e-3, 0.5e-3 }, small.resistors.siemens);
    try testing.expectEqualSlices(NodeId, &.{c}, small.grounded_capacitors.node);
    try testing.expectEqualSlices(f64, &.{2e-12}, small.grounded_capacitors.farads);
    try testing.expectEqualSlices(NodeId, &.{a}, small.coupling_capacitors.a);
    try testing.expectEqualSlices(f64, &.{3e-12}, small.coupling_capacitors.farads);
    try testing.expectEqualSlices(NodeId, &.{ a, c, ground, ground }, small.batches[0].terminals);
    try testing.expectEqual(5, small.batches[0].internal(0, 1).index());

    var values: [9]f64 = undefined;
    quotient.spread(&.{ 10, 11, 12, 13, 14, 15, 0 }, &values);
    try testing.expectEqualSlices(f64, &.{ 10, 11, 11, 12, 0, 13, 14, 15, 0 }, &values);
}
