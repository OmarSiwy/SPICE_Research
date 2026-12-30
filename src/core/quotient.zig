//! A smaller circuit made of a circuit whose nodes, and maybe elements, fall into classes: per node its class and per element the one that stands for it in; the
//! circuit of one node a class out, each element in it as often as it stands for one, and per unknown of the whole circuit the unknown of the small one that
//! has its value, by which a solution is spread. A resistor or a capacitor between two nodes of one class goes. The cards, the shapes and every other column
//! that stays as it was are the whole circuit's own.
//! Cites: Golub and Van Loan 2013 section 2.1 (the matrix of the classes is `P^T A P`); docs/DECISIONS.md C21, FO1.
//!
//! Contents:
//! - `pub const Classes = struct`: which nodes are one, and which elements.
//! - `pub const Quotient = struct`
//!     - `pub const none`: a resistor between two nodes that are one.
//!     - `pub fn init(gpa: Allocator, whole: *const Circuit, classes: Classes) Allocator.Error!Quotient`
//!     - `pub fn deinit(quotient: *Quotient) void`
//!     - `pub fn spread(quotient: *const Quotient, small: []const f64, whole: []f64) void`
//! - `pub fn elementCount(circuit: *const Circuit) u32`: the elements `Classes.stands` lists, in its order.
//! - `pub fn nest(gpa: Allocator, copies: circuits.Copies, sizes: []u32) Allocator.Error!bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const circuits = @import("circuit.zig");
const Batch = circuits.Batch;
const Circuit = circuits.Circuit;
const NodeId = circuits.NodeId;
const Part = circuits.Part;
const ground = circuits.ground;

/// Which nodes of a circuit are one, and which elements. The caller owns the slices.
pub const Classes = struct {
    /// Per node its node in the small circuit, one of `node_count`, or ground.
    node_of: []const NodeId,
    node_count: u32,
    /// Per element, the sources, the resistors, the capacitors to ground, those between nodes and then the instances batch by batch, the row in its own
    /// table or batch of the one that stands for it: the first of its class. Null where each stands for itself.
    stands: ?[]const u32 = null,
    /// Per batch the instance field that says how many devices an instance is; read where one stands for more than itself.
    multipliers: []const u8 = &.{},
};

/// The small circuit and who stands for whom. Borrows the whole circuit, which must outlive it.
pub const Quotient = struct {
    /// Its nodes have no names. Freed by `deinit` here and not by its own.
    circuit: Circuit,
    /// Per unknown of the whole circuit, then its ground, the unknown of the small one with its value; that one's ground, at its unknown count, for ground.
    /// A source's current is that of all it stands for (`copies`).
    unknown_of: []const u32,
    /// Per source of the small circuit how many it stands for.
    copies: []const u32,
    /// Per batch, per instance of the whole circuit, the one of the small that stands for it, and per resistor the row; `none` for one between two nodes that are one.
    instance_of: []const []const u32,
    resistor_of: []const u32,

    /// A resistor between two nodes that are one: the small circuit has none for it.
    pub const none = std.math.maxInt(u32);

    /// The circuit in which node `n` of `whole` is node `classes.node_of[n]` and an element stands for all of its class. Errors: `OutOfMemory`.
    /// Asserts a class a node, and that no source has both its ends in one.
    pub fn init(gpa: Allocator, whole: *const Circuit, classes: Classes) Allocator.Error!Quotient {
        assert(classes.node_of.len == whole.nodeCount() and classes.node_count <= classes.node_of.len);
        assert(classes.stands == null or classes.stands.?.len == elementCount(whole) and classes.multipliers.len == whole.batches.len);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const memory = arena.allocator();
        var small = whole.*;
        small.adopted = &.{};
        const name_starts = try memory.alloc(u32, @as(usize, classes.node_count) + 1);
        @memset(name_starts, 0);
        small.name_starts = name_starts;
        small.name_bytes = &.{};
        const unknown_of = try memory.alloc(u32, @as(usize, whole.unknown_count) + 1);
        var cut: Cut = .{ .memory = memory, .classes = classes };

        const sources = &small.voltage_sources;
        const branches = try cut.next(sources.volts.len);
        sources.plus = try branches.nodes(memory, classes.node_of, sources.plus);
        sources.minus = try branches.nodes(memory, classes.node_of, sources.minus);
        if (std.debug.runtime_safety) for (sources.plus, sources.minus) |plus, minus| assert(plus != minus);
        sources.volts = try branches.column(memory, f64, sources.volts);
        sources.shapes = try branches.column(memory, circuits.waveform.Kind, sources.shapes);
        sources.parameter_starts = try branches.column(memory, u32, sources.parameter_starts);
        var next = classes.node_count;
        if (sources.first_branch != .none) {
            for (unknown_of[sources.first_branch.index()..][0..branches.places.len], branches.places) |*of, place| of.* = next + place;
            sources.first_branch = .from(next);
            next += @intCast(branches.rows.len);
        }

        const resistors = try cut.next(whole.resistors.a.len);
        const resistor_of = try memory.alloc(u32, whole.resistors.a.len);
        var joins: u32 = 0;
        for (resistor_of, resistors.places, 0..) |*of, place, row| {
            of.* = if (resistors.rows[place] != row) resistor_of[resistors.rows[place]] else if (at(classes.node_of, whole.resistors.a[row]) == at(classes.node_of, whole.resistors.b[row])) none else joins;
            joins += @intFromBool(of.* == joins);
        }
        const joined: Pairs = try .init(memory, classes.node_of, resistors, whole.resistors.a, whole.resistors.b, whole.resistors.siemens);
        assert(joined.a.len == joins);
        small.resistors = .{ .a = joined.a, .b = joined.b, .siemens = joined.value };
        // One between two nodes may have come to ground.
        const own = try cut.next(whole.grounded_capacitors.node.len);
        const coupling = whole.coupling_capacitors;
        const between: Pairs = try .init(memory, classes.node_of, try cut.next(coupling.a.len), coupling.a, coupling.b, coupling.farads);
        var grounded: Grounded = .{};
        const count = own.rows.len + between.a.len;
        inline for (.{ &grounded.node, &grounded.farads, &grounded.copies }) |list| try list.ensureTotalCapacityPrecise(memory, count);
        for (own.rows, own.copies) |row, copies| grounded.put(classes.node_of[whole.grounded_capacitors.node[row].index()], whole.grounded_capacitors.farads[row], copies);
        var kept: usize = 0;
        for (between.a, between.b, between.value, between.copies) |a, b, value, copies| if (a == ground or b == ground) {
            grounded.put(if (a == ground) b else a, value / @as(f64, @floatFromInt(copies)), copies);
        } else {
            between.a[kept], between.b[kept], between.value[kept], between.copies[kept] = .{ a, b, value, copies };
            kept += 1;
        };
        small.grounded_capacitors = .{ .node = grounded.node.items, .farads = grounded.farads.items };
        small.coupling_capacitors = .{ .a = between.a[0..kept], .b = between.b[0..kept], .farads = between.value[0..kept] };

        const batches = try memory.alloc(Batch, whole.batches.len);
        const instances = try memory.alloc([]const u32, whole.batches.len);
        const places = try memory.alloc([]const u32, whole.batches.len);
        const parts = try memory.alloc(Part, whole.parts.len);
        for (batches, instances, places, whole.batches, 0..) |*batch, *copies, *place, given, index| {
            const rows = try cut.next(given.instance_count);
            batch.* = given;
            batch.instance_count = @intCast(rows.rows.len);
            copies.*, place.* = .{ rows.copies, rows.places };
            const terminals = try memory.alloc(NodeId, @as(usize, given.terminal_count) * rows.rows.len);
            for (0..given.terminal_count) |terminal| for (terminals[terminal * rows.rows.len ..][0..rows.rows.len], rows.rows) |*node, row| {
                node.* = at(classes.node_of, given.terminal(@intCast(terminal))[row]);
            };
            batch.terminals = terminals;
            if (rows.rows.len < given.instance_count) try rows.gather(memory, given, classes.multipliers[index], batch);
            if (given.part_of.len > 0) batch.part_of = try rows.column(memory, u32, given.part_of);
            batch.parts.len = 0;
        }
        for (parts, whole.parts) |*part, given| {
            const batch = &batches[given.batch];
            part.* = given;
            // No instance stands for one of another card, so the first of a card stays.
            const of_card = places[given.batch][given.first..][0..given.count];
            part.first = of_card[0];
            part.count = std.mem.max(u32, of_card) + 1 - part.first;
            const seen = batch.parts.len;
            if (seen == 0) batch.parts = if (batch.part_of.len == 0) part[0..1] else (try memory.alloc(Part, whole.batches[given.batch].parts.len))[0..1] else batch.parts.len += 1;
            @constCast(batch.parts)[seen] = part.*;
        }
        // The inner unknowns stand batch by batch, as in the whole circuit.
        for (batches, places, whole.batches) |*batch, place, old| if (old.first_internal != .none and old.instance_count > 0) {
            batch.first_internal = .from(next);
            for (0..old.internal_count) |internal| if (old.ownsInternal(@intCast(internal))) {
                for (unknown_of[old.internal(@intCast(internal), 0).index()..][0..old.instance_count], place) |*of, instance| of.* = next + instance;
                next += batch.instance_count;
            };
        };
        small.batches = batches;
        small.parts = parts;
        small.unknown_count = next;
        // Made of one that stands for a larger one itself it does not say so: nothing that asks a small circuit for a start reads it.
        small.copies = if (classes.stands == null) null else .{ .instances = instances, .grounded = grounded.copies.items, .coupling = between.copies[0..kept], .whole = whole, .unknown_of = unknown_of };
        for (classes.node_of, unknown_of[0..classes.node_of.len]) |node, *of| of.* = if (node == ground) next else node.index();
        unknown_of[whole.unknown_count] = next;
        small.arena = arena;
        return .{ .circuit = small, .unknown_of = unknown_of, .copies = branches.copies, .instance_of = places, .resistor_of = resistor_of };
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

/// The tables cut one after the other, in the order `Classes.stands` has them.
const Cut = struct {
    memory: Allocator,
    classes: Classes,
    first: usize = 0,

    /// What stays of the next table, of `count` rows.
    fn next(cut: *Cut, count: usize) Allocator.Error!Rows {
        const copies = try cut.memory.alloc(u32, count);
        const places = try cut.memory.alloc(u32, count);
        const rows = try cut.memory.alloc(u32, count);
        const stands = (cut.classes.stands orelse {
            @memset(copies, 1);
            for (places, rows, 0..) |*place, *row, index| place.*, row.* = .{ @intCast(index), @intCast(index) };
            return .{ .rows = rows, .copies = copies, .places = places };
        })[cut.first..][0..count];
        cut.first += count;
        @memset(copies, 0);
        for (stands) |stand| copies[stand] += 1;
        var kept: u32 = 0;
        for (stands, places, 0..) |stand, *place, row| {
            assert(stand <= row);
            if (stand == row) {
                rows[kept], copies[kept] = .{ @intCast(row), copies[row] };
                place.* = kept;
                kept += 1;
            } else place.* = places[stand];
        }
        return .{ .rows = rows[0..kept], .copies = copies[0..kept], .places = places };
    }
};

/// The rows of a table that stay, how many each stands for, and per row of the whole table the place among them of the one that stands for it.
const Rows = struct {
    rows: []const u32,
    copies: []u32,
    places: []const u32,

    fn column(rows: Rows, memory: Allocator, comptime V: type, values: []const V) Allocator.Error![]const V {
        if (rows.rows.len == values.len) return values;
        const out = try memory.alloc(V, rows.rows.len);
        for (out, rows.rows) |*value, row| value.* = values[row];
        return out;
    }

    fn nodes(rows: Rows, memory: Allocator, node_of: []const NodeId, ends: []const NodeId) Allocator.Error![]NodeId {
        const out = try memory.alloc(NodeId, rows.rows.len);
        for (out, rows.rows) |*node, row| node.* = at(node_of, ends[row]);
        return out;
    }

    /// The fields of the instances that stay, each `multiplier` times how many it stands for, and their classes, into `batch`.
    fn gather(rows: Rows, memory: Allocator, given: Batch, multiplier: u8, batch: *Batch) Allocator.Error!void {
        assert(multiplier < given.field_count);
        const count = rows.rows.len;
        const values = try memory.alloc(f64, count * given.field_count);
        for (0..given.field_count) |field| for (values[field * count ..][0..count], rows.rows) |*value, row| {
            value.* = given.field(@intCast(field))[row];
        };
        for (values[@as(usize, multiplier) * count ..][0..count], rows.copies) |*value, copies| value.* *= @floatFromInt(copies);
        batch.values = values;
        // Alike in every field is alike before and as many.
        var known: std.AutoHashMapUnmanaged([2]u32, u32) = .empty;
        defer known.deinit(memory);
        const class_of = try memory.alloc(u32, count);
        for (class_of, rows.rows, rows.copies) |*class, row, copies| {
            const entry = try known.getOrPutValue(memory, .{ given.class_of[row], copies }, known.count());
            class.* = entry.value_ptr.*;
        }
        batch.class_of = class_of;
        batch.class_count = known.count();
    }
};

/// Elements between two nodes, each with the value of all it stands for.
const Pairs = struct {
    a: []NodeId,
    b: []NodeId,
    value: []f64,
    copies: []u32,

    /// Those of `rows` that still have two ends.
    fn init(memory: Allocator, node_of: []const NodeId, rows: Rows, a: []const NodeId, b: []const NodeId, values: []const f64) Allocator.Error!Pairs {
        const out: Pairs = .{ .a = try rows.nodes(memory, node_of, a), .b = try rows.nodes(memory, node_of, b), .value = try memory.alloc(f64, rows.rows.len), .copies = rows.copies };
        var count: usize = 0;
        for (out.a, out.b, rows.rows, rows.copies) |one, other, row, copies| {
            out.a[count], out.b[count], out.value[count], out.copies[count] = .{ one, other, values[row] * @as(f64, @floatFromInt(copies)), copies };
            count += @intFromBool(one != other);
        }
        return .{ .a = out.a[0..count], .b = out.b[0..count], .value = out.value[0..count], .copies = out.copies[0..count] };
    }
};

/// The capacitors to ground as they are met.
const Grounded = struct {
    node: std.ArrayList(NodeId) = .empty,
    farads: std.ArrayList(f64) = .empty,
    copies: std.ArrayList(u32) = .empty,

    /// Adds `copies` of `farads` each, but at ground.
    fn put(grounded: *Grounded, node: NodeId, farads: f64, copies: u32) void {
        if (node == ground) return;
        grounded.node.appendAssumeCapacity(node);
        grounded.farads.appendAssumeCapacity(farads * @as(f64, @floatFromInt(copies)));
        grounded.copies.appendAssumeCapacity(copies);
    }
};

/// How many elements `circuit` has, as `Classes.stands` counts them.
pub fn elementCount(circuit: *const Circuit) u32 {
    var count = circuit.voltage_sources.volts.len + circuit.resistors.a.len + circuit.grounded_capacitors.node.len + circuit.coupling_capacitors.a.len;
    for (circuit.batches) |batch| count += batch.instance_count;
    return @intCast(count);
}

/// Writes into `sizes` how many unknowns of the larger circuit each one of the small stands for; an inner one of a device counts as the most of its terminals, a source's current as none.
/// Returns whether the copies lie in each other in the order they are told: the nodes of every element belong to one copy of the class there are most of, so
/// that with every class up to a size at rest the larger circuit falls into whole copies, two at least on the same resting nodes (DECISIONS P25).
/// A walk over every terminal; where it says no the sizes are not to be read. Allocates scratch from `gpa` and frees it. Errors: `OutOfMemory`. Asserts a size an unknown.
pub fn nest(gpa: Allocator, copies: circuits.Copies, sizes: []u32) Allocator.Error!bool {
    const whole, const unknown_of = .{ copies.whole, copies.unknown_of };
    assert(sizes.len == unknown_of[whole.unknown_count]);
    @memset(sizes, 0);
    const rank = try gpa.alloc(u32, whole.nodeCount());
    defer gpa.free(rank);
    for (rank, unknown_of[0..rank.len]) |*own, unknown| {
        own.* = sizes[unknown];
        sizes[unknown] += 1;
    }
    const pairs = [_][2][]const NodeId{ .{ whole.voltage_sources.plus, whole.voltage_sources.minus }, .{ whole.resistors.a, whole.resistors.b }, .{ whole.coupling_capacitors.a, whole.coupling_capacitors.b } };
    for (pairs) |ends| for (ends[0], ends[1]) |one, other| {
        if (mostOf(copies, sizes, rank, &.{ one, other }) == null) return false;
    };
    var nodes: [64]NodeId = undefined;
    for (whole.batches) |batch| for (0..batch.instance_count) |row| {
        for (nodes[0..batch.terminal_count], 0..) |*node, terminal| node.* = batch.terminal(@intCast(terminal))[row];
        const most = mostOf(copies, sizes, rank, nodes[0..batch.terminal_count]) orelse return false;
        for (0..batch.internal_count) |internal| if (batch.ownsInternal(@intCast(internal))) {
            sizes[unknown_of[batch.internal(@intCast(internal), @intCast(row)).index()]] = most;
        };
    };
    return true;
}

// ---- private ----

/// How many nodes the class has that there are most of among `nodes`, or null where the others are not those its member's copy lies in.
fn mostOf(copies: circuits.Copies, sizes: []const u32, rank: []const u32, nodes: []const NodeId) ?u32 {
    var most: u64 = 1;
    var place: u64 = 0;
    for (nodes) |node| if (node != ground) {
        const size = sizes[copies.unknown_of[node.index()]];
        if (size > most) {
            most, place = .{ size, rank[node.index()] };
        }
    };
    for (nodes) |node| if (node != ground) {
        const size: u64 = sizes[copies.unknown_of[node.index()]];
        if (place * size -% rank[node.index()] * most >= most) return null;
    };
    return @intCast(most);
}

fn at(node_of: []const NodeId, node: NodeId) NodeId {
    return if (node == ground) ground else node_of[node.index()];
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
    var quotient: Quotient = try .init(gpa, &whole, .{ .node_of = &.{ in, a, a, c, ground }, .node_count = 3 });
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

test "an element that stands for its class has all their siemens, farads and devices, and says how many they are" {
    // Oracle: by hand. Two equal stages between `in` and ground, a and b their nodes: a source each, a resistor to `in`, a capacitor and a device of two. One of each is left, with twice the value,
    // four devices, and half of the source's current for each; the third device, unlike them, stays.
    const gpa = testing.allocator;
    var builder: circuits.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 3, .voltage_sources = 3, .resistors = 2, .capacitors = 2, .batches = 1 });
    errdefer builder.deinit();
    const in = builder.node("i");
    const pair = [2]NodeId{ builder.node("a"), builder.node("b") };
    builder.voltageSource(in, ground, 1);
    for (pair) |node| builder.voltageSource(node, in, 2);
    for (pair) |node| builder.resistor(in, node, 4);
    for (pair) |node| builder.capacitor(node, ground, 3e-12);
    const batch = try builder.batch(.{ .kind = 1, .terminal_count = 1, .internal_count = 1, .field_count = 2, .plane = .iteration, .card = &.{7} }, 3);
    for (pair) |node| builder.instance(batch, &.{node}, &.{ 5, 2 });
    builder.instance(batch, &.{in}, &.{ 5, 2 });
    var whole = try builder.finish();
    defer whole.deinit();
    try testing.expectEqual(10, elementCount(&whole));

    const stands = [_]u32{ 0, 1, 1, 0, 0, 0, 0, 0, 0, 2 };
    var quotient: Quotient = try .init(gpa, &whole, .{ .node_of = &.{ .from(0), .from(1), .from(1) }, .node_count = 2, .stands = &stands, .multipliers = &.{1} });
    defer quotient.deinit();
    const small = quotient.circuit;
    try testing.expectEqualSlices(f64, &.{ 1, 2 }, small.voltage_sources.volts);
    try testing.expectEqualSlices(u32, &.{ 1, 2 }, quotient.copies);
    try testing.expectEqualSlices(f64, &.{0.5}, small.resistors.siemens);
    try testing.expectEqualSlices(f64, &.{6e-12}, small.grounded_capacitors.farads);
    try testing.expectEqualSlices(u32, &.{2}, small.copies.?.grounded);
    try testing.expectEqualSlices(u32, &.{ 2, 1 }, small.copies.?.instances[0]);
    // Each stays as many devices as it was, times the copies; and the two are of two kinds now.
    try testing.expectEqualSlices(f64, &.{ 5, 5, 4, 2 }, small.batches[0].values);
    try testing.expectEqual(2, small.batches[0].class_count);
    // Two nodes, two currents, two inner unknowns, for three of each.
    var values: [10]f64 = undefined;
    quotient.spread(&.{ 10, 11, 12, 13, 14, 15, 0 }, &values);
    try testing.expectEqualSlices(f64, &.{ 10, 11, 11, 12, 13, 13, 14, 14, 15, 0 }, &values);
}

test "the inner unknowns of a batch of two cards stand together, though another batch's card was opened between them" {
    // Oracle: by hand. Nodes in, a, b, c, of which the last three are one. Three instances of card 7 and two of card 8 in one batch with two inner unknowns each, and between the two cards two of
    // another batch with one. So whole: 4 nodes, 2 x 5, 2 unknowns; folded: 2 nodes, 2 x 2 and 2.
    const gpa = testing.allocator;
    var builder: circuits.Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 4, .batches = 2, .parts = 1 });
    errdefer builder.deinit();
    var nodes: [4]NodeId = undefined;
    for (&nodes, "iabc") |*node, *name| node.* = builder.node(name[0..1]);
    const both = try builder.joint(.{ .kind = 3, .terminal_count = 1, .internal_count = 2, .field_count = 1, .plane = .iteration, .card = &.{} }, 5);
    const seven = try builder.part(both, &.{7}, .{}, 3);
    const other = try builder.batch(.{ .kind = 4, .terminal_count = 1, .internal_count = 1, .field_count = 1, .plane = .iteration, .card = &.{9} }, 2);
    const eight = try builder.part(both, &.{8}, .{}, 2);
    for (nodes[1..]) |node| builder.place(seven, &.{node}, &.{1});
    for (nodes[0..2]) |node| builder.instance(other, &.{node}, &.{1});
    for (nodes[1..3]) |node| builder.place(eight, &.{node}, &.{1});
    var whole = try builder.finish();
    defer whole.deinit();
    try testing.expectEqual(16, whole.unknown_count);

    const in: NodeId = .from(0);
    const a: NodeId = .from(1);
    var quotient: Quotient = try .init(gpa, &whole, .{ .node_of = &.{ in, a, a, a }, .node_count = 2, .stands = &.{ 0, 0, 0, 3, 3, 0, 1 }, .multipliers = &.{ 0, 0 } });
    defer quotient.deinit();
    const small = quotient.circuit;
    try testing.expectEqualSlices(u32, &.{ 0, 1, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4, 5, 5, 6, 7, 8 }, quotient.unknown_of);
    const joint = small.batches[0];
    try testing.expectEqualSlices(f64, &.{ 3, 2 }, joint.values);
    try testing.expectEqualSlices(u32, &.{ 0, 1 }, joint.part_of);
    try testing.expectEqualSlices(f64, &.{7}, joint.partOf(0).card);
    try testing.expectEqualSlices(f64, &.{8}, joint.partOf(1).card);
    for (0..2) |instance| for (0..2) |inner| try testing.expectEqual(2 + 2 * inner + instance, joint.internal(@intCast(inner), @intCast(instance)).index());
    try testing.expectEqual(7, small.batches[1].internal(0, 1).index());
    for (small.parts, [_]u32{ 1, 2, 1 }) |part, count| try testing.expectEqual(count, part.count);
}
