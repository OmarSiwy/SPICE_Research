//! The circuit: builder calls in, one immutable description out. Nodes,
//! the unknowns they and the branches give rise to, one batch of instances
//! per device card with one array per terminal and per instance field, and
//! the linear elements in tables of their own, whose stamps change only
//! with the step size. A batch may merge some of its device's unknowns
//! into others (a series resistance of zero, VerA's collapse): a merged
//! unknown shares its root's unknown, and only the unmerged internal
//! unknowns are unknowns of the circuit. A batch may hold several cards that
//! one kernel serves: then its instances lie card by card, and whatever
//! goes by an order, the unknowns' numbers and every sum over devices, goes
//! by the cards' own (`Circuit.parts`), as if each had its batch. A capacitor between two nodes
//! is a coupling capacitor and sits apart from the ones to ground, and each
//! batch says which of the two value planes it stamps. Instances of a batch
//! with bit-equal declared inputs share a class. A
//! voltage source has a shape over time (`waveform.zig`); its value at
//! t = 0 is the one an operating point solves at.
//! This file knows no device model: a batch is a tag, counts and columns.
//! Cites: build brief 4.2; ESpice `development` `src/core/design.zig`
//! (`Design`, `Batch`, `Model`), the starting point of the builder
//! (docs/PROVENANCE.md); the `spice-engine` skill, step 1.
//!
//! Contents:
//! - `pub const NodeId`, `pub const BatchId`, `pub const PartId`, `pub const ground: NodeId`
//! - `pub const ValuePlane = enum(u8)`: which value plane a batch stamps.
//! - `pub const Capacity = struct`: what a `Builder` is sized for.
//! - `pub const BatchSpec = struct`: the shape of one batch.
//! - `pub const held_words_max`, `pub const Moved = struct`: a card held as another's words and those it has otherwise.
//! - `pub const Part = struct`: the instances of one card within their batch.
//!     - `pub fn words(part: Part, room: *[held_words_max]f64) []const f64`, `pub fn copy(part: Part, into: []f64) void`
//! - `pub const Batch = struct`: the columns of the instances of one card, or of several.
//!     - `pub fn terminal(batch: Batch, index: u8) []const NodeId`
//!     - `pub fn field(batch: Batch, index: u8) []const f64`
//!     - `pub fn internal(batch: Batch, index: u8, instance: u32) UnknownId`
//!     - `pub fn ownsInternal(batch: Batch, index: u8) bool`
//!     - `pub fn unknownOf(batch: Batch, unknown: u8, instance: u32) UnknownId`
//!     - `pub fn partOf(batch: Batch, instance: u32) *const Part`, `pub fn cardOf(batch: Batch, instance: u32, room: *[held_words_max]f64) []const f64`
//! - `pub const waveform`: source shapes, their values and their breakpoints.
//! - `pub const VoltageSources`, `pub const Resistors`, `pub const GroundedCapacitors`,
//!   `pub const CouplingCapacitors`: the linear tables, one array per field.
//! - `pub const Copies`: how many equal elements each one stands for.
//! - `pub const Alternating = struct`: a resistor of another value to small signals.
//! - `pub const Circuit = struct`
//!     - `pub fn deinit(circuit: *Circuit) void`
//!     - `pub fn nodeCount(circuit: Circuit) u32`, `pub fn nodeName(circuit: Circuit, node: NodeId) []const u8`
//!     - `pub fn unknownOf(node: NodeId) UnknownId`
//!     - `pub fn isLinear(circuit: Circuit) bool`
//! - `pub const Builder = struct`
//!     - `pub fn init(gpa: Allocator, capacity: Capacity) Allocator.Error!Builder`
//!     - `pub fn deinit(builder: *Builder) void`
//!     - `pub fn adopt(builder: *Builder, cards: *[]f64) void`
//!     - `pub fn node(builder: *Builder, name: []const u8) NodeId`
//!     - `pub fn voltageSource(builder: *Builder, plus: NodeId, minus: NodeId, volts: f64) void`
//!     - `pub fn voltageWaveform(builder: *Builder, plus: NodeId, minus: NodeId, shape: waveform.Shape) void`
//!     - `pub fn resistor(builder: *Builder, a: NodeId, b: NodeId, ohms: f64) void`
//!     - `pub fn capacitor(builder: *Builder, a: NodeId, b: NodeId, farads: f64) void`
//!     - `pub fn batch(builder: *Builder, spec: BatchSpec, instance_capacity: u32) Allocator.Error!BatchId`
//!     - `pub fn joint(builder: *Builder, spec: BatchSpec, instance_capacity: u32) Allocator.Error!BatchId`
//!     - `pub fn part(builder: *Builder, id: BatchId, card: []const f64, moved: Moved, count: u32) Allocator.Error!PartId`
//!     - `pub fn onlyPart(builder: *const Builder, id: BatchId) PartId`
//!     - `pub fn instance(builder: *Builder, id: BatchId, terminals: []const NodeId, values: []const f64) void`
//!     - `pub fn place(builder: *Builder, id: PartId, terminals: []const NodeId, values: []const f64) void`
//!     - `pub fn finish(builder: *Builder) Allocator.Error!Circuit`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const handles = @import("handles.zig");
const Table = @import("tables.zig").Table;
const UnknownId = handles.UnknownId;

/// Source shapes over time: their values and the breakpoints their edges imply.
pub const waveform = @import("waveform.zig");

/// A node of the circuit. Ground is no row of the node table.
pub const NodeId = handles.Handle("node");
/// One batch: a row of `Circuit.batches`.
pub const BatchId = handles.Handle("batch");
/// The instances of one card: a row of `Circuit.parts`.
pub const PartId = handles.Handle("part");

/// The reference node. A terminal on it reads zero volts and its stamps
/// land nowhere.
pub const ground: NodeId = .none;

/// A resistor, a row of `Circuit.resistors`, that conducts small signals otherwise than it does at rest and in time: ngspice's `ac=`.
pub const Alternating = struct { resistor: u32, siemens: f64 };

/// The value plane a batch stamps into.
pub const ValuePlane = enum(u8) {
    /// Stamps that change only with the step size: linear elements and
    /// batches whose Jacobians are constant.
    step_size,
    /// Stamps that change every Newton iteration.
    iteration,
};

/// What a `Builder` is sized for. A count past its capacity is a bug in
/// the caller and hits an assertion.
pub const Capacity = struct {
    /// Nodes, ground not counted.
    nodes: u32,
    /// Bytes of all node names together.
    name_bytes: u32 = 0,
    voltage_sources: u32 = 0,
    /// Parameters of every source's shape together (`waveform.Shape.parameterCount`);
    /// a constant source needs none.
    waveform_values: u32 = 0,
    resistors: u32 = 0,
    /// Capacitors of both classes together.
    capacitors: u32 = 0,
    batches: u32 = 0,
    /// Cards beyond one a batch: those a joint batch has more than one of.
    parts: u32 = 0,
};

/// The shape of one batch: what the device model behind `kind` declares.
pub const BatchSpec = struct {
    /// The device model, as the tag value of the device module's own enum.
    kind: u16,
    terminal_count: u8,
    /// Unknowns each instance adds: internal nodes and branch flows.
    internal_count: u8 = 0,
    /// Fields of one instance; one column each.
    field_count: u8,
    plane: ValuePlane,
    /// The card every instance of the batch shares, one value per field of
    /// the model. Copied, but where it lies in what the builder was given (`Builder.adopt`).
    card: []const f64,
    /// Per device unknown (terminals, then internal unknowns), the device
    /// unknown it merges into: itself, or a lower one that merges into
    /// nothing. Empty when no unknown merges. Copied.
    merges: []const u8 = &.{},
    /// Bit `u` set when the card holds device unknown `u` at ground: it is no
    /// unknown of the circuit, reads zero and its row is dropped, as a
    /// terminal at ground does. One set for a terminal asks that of each instance.
    grounded: u64 = 0,
};

/// The most words of a card that is held as another's (`Moved`): what a reader of one keeps on its stack.
pub const held_words_max = 8192;

/// The words in which a card differs from the one it is held by: at `which`, ascending, it has `words`. Sizes by the thousand of one
/// `.model` are kept so, some hundred numbers each in place of BSIM4's 1,500.
pub const Moved = struct { which: []const u16 = &.{}, words: []const f64 = &.{} };

/// The instances of one card, side by side in their batch.
pub const Part = struct {
    /// Its words where nothing is `moved`; else those of a card like it.
    card: []const f64,
    moved: Moved = .{},
    batch: u32,
    /// Its instances, counted in the batch.
    first: u32,
    count: u32,

    /// Its words: `card`, or put together in `room`.
    pub fn words(part: Part, room: *[held_words_max]f64) []const f64 {
        if (part.moved.which.len == 0) return part.card;
        part.copy(room[0..part.card.len]);
        return room[0..part.card.len];
    }

    /// Writes its words into `into`, one for each of `card`.
    pub fn copy(part: Part, into: []f64) void {
        @memcpy(into, part.card);
        for (part.moved.which, part.moved.words) |at, word| into[at] = word;
    }
};

/// The instances of one card, or of several that one kernel serves, as columns. A view into the circuit's
/// memory: valid until `Circuit.deinit`.
pub const Batch = struct {
    kind: u16,
    plane: ValuePlane,
    terminal_count: u8,
    internal_count: u8,
    field_count: u8,
    instance_count: u32,
    /// How many classes the instances fall into.
    class_count: u32,
    /// The unknown of the first unmerged internal unknown of instance 0;
    /// `none` without one.
    first_internal: UnknownId,
    /// Its first part's card, for what all of them share: the model, its unknowns, its kernel.
    card: []const f64,
    /// Its cards, in the order of their instances: one but for a joint batch.
    parts: []const Part,
    /// Of a joint batch the part of each instance; else empty.
    part_of: []const u32,
    /// As `BatchSpec.merges`: each device unknown's root, or empty for none merged.
    merges: []const u8,
    /// As `BatchSpec.grounded`.
    grounded: u64,
    /// Terminal `t` of instance `i` at `t * instance_count + i`.
    terminals: []const NodeId,
    /// Field `f` of instance `i` at `f * instance_count + i`.
    values: []const f64,
    /// The class of each instance, dense from zero in order of first appearance.
    class_of: []const u32,

    /// The node of terminal `index` of every instance.
    /// Asserts that `index < terminal_count`.
    pub fn terminal(batch: Batch, index: u8) []const NodeId {
        assert(index < batch.terminal_count);
        assert(batch.terminals.len == @as(usize, batch.terminal_count) * batch.instance_count);
        return batch.terminals[@as(usize, index) * batch.instance_count ..][0..batch.instance_count];
    }

    /// Instance field `index` of every instance.
    /// Asserts that `index < field_count`.
    pub fn field(batch: Batch, index: u8) []const f64 {
        assert(index < batch.field_count);
        assert(batch.values.len == @as(usize, batch.field_count) * batch.instance_count);
        return batch.values[@as(usize, index) * batch.instance_count ..][0..batch.instance_count];
    }

    /// The unknown of internal unknown `index` of `instance`: one array
    /// per unmerged internal unknown, instances adjacent.
    /// Asserts that `index < internal_count`, that the internal unknown
    /// merges into nothing, and that `instance < instance_count`.
    pub fn internal(batch: Batch, index: u8, instance: u32) UnknownId {
        assert(batch.ownsInternal(index));
        assert(instance < batch.instance_count);
        var rank: usize = 0;
        for (0..index) |earlier| rank += @intFromBool(batch.ownsInternal(@intCast(earlier)));
        return .from(@as(usize, batch.first_internal.index()) + rank * batch.instance_count + instance);
    }

    /// The part `instance` is of. Asserts that `instance < instance_count`.
    pub fn partOf(batch: Batch, instance: u32) *const Part {
        assert(instance < batch.instance_count);
        return &batch.parts[if (batch.part_of.len == 0) 0 else batch.part_of[instance]];
    }

    /// The words of `instance`'s card, in `room` where they are held as another's. Asserts that `instance < instance_count`.
    pub fn cardOf(batch: Batch, instance: u32, room: *[held_words_max]f64) []const f64 {
        return batch.partOf(instance).words(room);
    }

    /// Whether internal unknown `index` is an unknown of the circuit, neither merged into another nor held at ground.
    /// Asserts that `index < internal_count`.
    pub fn ownsInternal(batch: Batch, index: u8) bool {
        assert(index < batch.internal_count);
        const unknown = batch.terminal_count + index;
        return !batch.isGrounded(unknown) and (batch.merges.len == 0 or batch.merges[unknown] == unknown);
    }

    /// The unknown device unknown `unknown` of `instance` lands in: its
    /// terminal's node (`none` for ground), or its internal unknown (`none`
    /// where the card grounds it), after following its merge.
    /// Asserts that `unknown` is a device unknown and `instance < instance_count`.
    pub fn unknownOf(batch: Batch, unknown: u8, instance: u32) UnknownId {
        assert(unknown < batch.terminal_count + batch.internal_count);
        const root = if (batch.merges.len == 0) unknown else batch.merges[unknown];
        assert(batch.merges.len == 0 or batch.merges[root] == root);
        if (batch.isGrounded(root)) return .none;
        if (root < batch.terminal_count) return Circuit.unknownOf(batch.terminal(root)[instance]);
        return batch.internal(root - batch.terminal_count, instance);
    }

    fn isGrounded(batch: Batch, unknown: u8) bool {
        return unknown < 64 and batch.grounded >> @intCast(unknown) & 1 == 1;
    }

    /// Unmerged internal unknowns per instance: the circuit's unknowns each instance adds.
    fn ownedCount(batch: Batch) u32 {
        var count: u32 = 0;
        for (0..batch.internal_count) |index| count += @intFromBool(batch.ownsInternal(@intCast(index)));
        return count;
    }
};

/// Ideal voltage sources: `v(plus) - v(minus) = volts` at t = 0, and the
/// source's shape after. Source `k` owns the branch unknown `first_branch + k`.
pub const VoltageSources = struct {
    plus: []const NodeId,
    minus: []const NodeId,
    /// The value at t = 0: what an operating point solves at.
    volts: []const f64,
    /// Each source's shape; a constant source's parameters are its `volts`.
    shapes: []const waveform.Kind,
    /// Source `k`'s parameters start at `parameters[parameter_starts[k]]`.
    parameter_starts: []const u32,
    parameters: []const f64,
    /// The unknown of source 0's branch current; `none` without sources.
    first_branch: UnknownId,
};

/// Linear resistors, stored as the conductance their stamp needs.
pub const Resistors = struct { a: []const NodeId, b: []const NodeId, siemens: []const f64 };

/// Linear capacitors from a node to ground.
pub const GroundedCapacitors = struct { node: []const NodeId, farads: []const f64 };

/// Linear capacitors between two nodes: the class a tearing solver lumps
/// and a reduction cuts.
pub const CouplingCapacitors = struct { a: []const NodeId, b: []const NodeId, farads: []const f64 };

/// How many equal elements of a larger circuit each one stands for: per batch its instances, and both classes of capacitors.
/// And the larger one, with the unknown here that each of its own has the value of, ground's behind them (`quotient.zig`).
pub const Copies = struct { instances: []const []const u32, grounded: []const u32, coupling: []const u32, whole: *const Circuit, unknown_of: []const u32 };

/// The immutable circuit. Every slice lives in `arena` and is valid until
/// `deinit`. Unknowns: node `n` is unknown `n`; then one branch per voltage
/// source; then the internal unknowns of each batch, batch by batch.
pub const Circuit = struct {
    arena: std.heap.ArenaAllocator,
    /// The cards the builder was given (`Builder.adopt`), beside the arena and of its allocator.
    adopted: []f64,
    /// One offset per node plus the total; node `n` is named `name_bytes[name_starts[n]..name_starts[n + 1]]`.
    name_starts: []const u32,
    name_bytes: []const u8,
    unknown_count: u32,
    batches: []const Batch,
    /// The instances card by card, in the order the cards were given: what every sum over devices goes by.
    parts: []const Part,
    voltage_sources: VoltageSources,
    resistors: Resistors,
    grounded_capacitors: GroundedCapacitors,
    coupling_capacitors: CouplingCapacitors,
    /// Where it stands for a larger one, whose equal elements it has once (`quotient.zig`): how many each is.
    copies: ?Copies = null,
    /// The temperature its resistors make their thermal noise at; who builds it for another than 27 degrees sets it. A device has its own on its card.
    kelvin: f64 = 300.15,
    /// Empty but for who sets it, who keeps it as long. No two of one resistor.
    alternating: []const Alternating = &.{},

    /// Frees everything the circuit owns. Invalidates every slice and batch view.
    pub fn deinit(circuit: *Circuit) void {
        circuit.arena.child_allocator.free(circuit.adopted);
        circuit.arena.deinit();
        circuit.* = undefined;
    }

    /// Nodes, ground not counted.
    pub fn nodeCount(circuit: Circuit) u32 {
        assert(circuit.name_starts.len >= 1);
        return @intCast(circuit.name_starts.len - 1);
    }

    /// Whether no batch stamps anew every iteration: the matrix then moves
    /// with the step size alone, and a factor of it stands.
    pub fn isLinear(circuit: Circuit) bool {
        return for (circuit.batches) |batch| {
            if (batch.plane == .iteration) break false;
        } else true;
    }

    /// The name `node` was created with.
    /// Asserts that `node` is a node of this circuit, not ground.
    pub fn nodeName(circuit: Circuit, node: NodeId) []const u8 {
        assert(node.index() < circuit.nodeCount());
        return circuit.name_bytes[circuit.name_starts[node.index()]..circuit.name_starts[node.index() + 1]];
    }

    /// The unknown that holds the potential of `node`; `none` for ground.
    pub fn unknownOf(node: NodeId) UnknownId {
        return if (node == ground) .none else .from(node.index());
    }
};

/// Collects a circuit. Sized once by `init`; `batch` allocates the columns
/// of one batch; every other call appends without allocating. `finish`
/// hands the memory to the `Circuit`. Use `errdefer builder.deinit()`:
/// after a successful `finish` the builder is spent.
pub const Builder = struct {
    arena: std.heap.ArenaAllocator,
    adopted: []f64 = &.{},
    capacity: Capacity,
    name_starts: []u32,
    name_bytes: []u8,
    node_count: u32,
    sources: Table(SourceRow, RowId),
    /// Every source's shape parameters, in source order; `parameter_count` are filled.
    parameters: []f64,
    parameter_count: u32,
    resistors: Table(ResistorRow, RowId),
    grounded: Table(GroundedRow, RowId),
    coupling: Table(CouplingRow, RowId),
    batches: []Batch,
    filling: []Filling,
    batch_count: u32,
    parts: []Part,
    /// How many instances each part holds so far.
    filled: []u32,
    part_count: u32,

    /// Allocates the node and linear tables for `capacity`.
    /// Caller owns the builder and must `finish` or `deinit` it.
    pub fn init(gpa: Allocator, capacity: Capacity) Allocator.Error!Builder {
        assert(capacity.nodes <= handles.index_max);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const memory = arena.allocator();
        const name_starts = try memory.alloc(u32, @as(usize, capacity.nodes) + 1);
        name_starts[0] = 0;
        var builder: Builder = .{
            .arena = undefined,
            .capacity = capacity,
            .name_starts = name_starts,
            .name_bytes = try memory.alloc(u8, capacity.name_bytes),
            .node_count = 0,
            .sources = try .init(memory, capacity.voltage_sources),
            .parameters = try memory.alloc(f64, @as(usize, capacity.waveform_values) + capacity.voltage_sources),
            .parameter_count = 0,
            .resistors = try .init(memory, capacity.resistors),
            .grounded = try .init(memory, capacity.capacitors),
            .coupling = try .init(memory, capacity.capacitors),
            .batches = try memory.alloc(Batch, capacity.batches),
            .filling = try memory.alloc(Filling, capacity.batches),
            .batch_count = 0,
            .parts = try memory.alloc(Part, capacity.batches + capacity.parts),
            .filled = try memory.alloc(u32, capacity.batches + capacity.parts),
            .part_count = 0,
        };
        builder.arena = arena;
        assert(builder.name_starts.len == @as(usize, capacity.nodes) + 1);
        return builder;
    }

    /// Frees a builder that was not finished.
    pub fn deinit(builder: *Builder) void {
        assert(builder.node_count <= builder.capacity.nodes);
        builder.arena.child_allocator.free(builder.adopted);
        builder.arena.deinit();
        builder.* = undefined;
    }

    /// Takes `cards`, asked of the `gpa` the builder was made with, and frees them with the circuit; the caller is left
    /// with none. A batch whose card lies in them holds it there: a circuit of a card a transistor would else have each
    /// twice while it is built. Asserts that it was given none before.
    pub fn adopt(builder: *Builder, cards: *[]f64) void {
        assert(builder.adopted.len == 0);
        builder.adopted = cards.*;
        cards.* = &.{};
    }

    /// Adds a node named `name` (copied) and returns it.
    /// Asserts that the node and name capacities are not exceeded.
    pub fn node(builder: *Builder, name: []const u8) NodeId {
        assert(builder.node_count < builder.capacity.nodes);
        const first = builder.name_starts[builder.node_count];
        assert(first + name.len <= builder.name_bytes.len);
        @memcpy(builder.name_bytes[first..][0..name.len], name);
        builder.node_count += 1;
        builder.name_starts[builder.node_count] = @intCast(first + name.len);
        return .from(builder.node_count - 1);
    }

    /// Adds an ideal voltage source, `v(plus) - v(minus) = volts`.
    /// Asserts that both nodes exist or are ground, and that they differ.
    pub fn voltageSource(builder: *Builder, plus: NodeId, minus: NodeId, volts: f64) void {
        builder.voltageWaveform(plus, minus, .{ .constant = volts });
    }

    /// Adds an ideal voltage source whose value follows `shape` (copied).
    /// Asserts what `voltageSource` asserts, a shape `waveform.Shape.store`
    /// accepts, and that the parameter capacity is not exceeded.
    pub fn voltageWaveform(builder: *Builder, plus: NodeId, minus: NodeId, shape: waveform.Shape) void {
        builder.assertNode(plus);
        builder.assertNode(minus);
        assert(plus != minus);
        const first = builder.parameter_count;
        const count = shape.parameterCount();
        assert(first + count <= builder.parameters.len);
        const parameters = builder.parameters[first..][0..count];
        shape.store(parameters);
        builder.parameter_count += count;
        const volts = waveform.value(std.meta.activeTag(shape), parameters, 0);
        _ = builder.sources.append(.{ .plus = plus, .minus = minus, .volts = volts, .shape = std.meta.activeTag(shape), .parameter_start = first });
    }

    /// Adds a linear resistor of `ohms` between `a` and `b`.
    /// Asserts that `ohms` is positive and finite and that the nodes differ.
    pub fn resistor(builder: *Builder, a: NodeId, b: NodeId, ohms: f64) void {
        builder.assertNode(a);
        builder.assertNode(b);
        assert(a != b);
        assert(ohms > 0);
        assert(std.math.isFinite(ohms));
        _ = builder.resistors.append(.{ .a = a, .b = b, .siemens = 1 / ohms });
    }

    /// Adds a linear capacitor of `farads` between `a` and `b`. One with a
    /// ground terminal joins the grounded class, any other the coupling class.
    /// Asserts that the nodes differ.
    pub fn capacitor(builder: *Builder, a: NodeId, b: NodeId, farads: f64) void {
        builder.assertNode(a);
        builder.assertNode(b);
        assert(a != b);
        if (a == ground or b == ground) {
            _ = builder.grounded.append(.{ .node = if (a == ground) b else a, .farads = farads });
        } else {
            _ = builder.coupling.append(.{ .a = a, .b = b, .farads = farads });
        }
    }

    /// Opens a batch of shape `spec` for at most `instance_capacity`
    /// instances and returns it. Allocates the batch's columns.
    /// Asserts that the batch capacity is not exceeded.
    pub fn batch(builder: *Builder, spec: BatchSpec, instance_capacity: u32) Allocator.Error!BatchId {
        const id = try builder.joint(spec, instance_capacity);
        _ = try builder.part(id, spec.card, .{}, instance_capacity);
        return id;
    }

    /// Opens a batch for several cards that agree in all of `spec` but the card: one `part` for each has to follow.
    /// Asserts what `batch` does.
    pub fn joint(builder: *Builder, spec: BatchSpec, instance_capacity: u32) Allocator.Error!BatchId {
        assert(builder.batch_count < builder.capacity.batches);
        assert(instance_capacity <= handles.index_max);
        assert(spec.merges.len == 0 or spec.merges.len == spec.terminal_count + spec.internal_count);
        if (std.debug.runtime_safety) for (spec.merges, 0..) |root, unknown| assert(root <= unknown and spec.merges[root] == root);
        const memory = builder.arena.allocator();
        const terminals = try memory.alloc(NodeId, @as(usize, spec.terminal_count) * instance_capacity);
        const values = try memory.alloc(f64, @as(usize, spec.field_count) * instance_capacity);
        const id: BatchId = .from(builder.batch_count);
        builder.batches[id.index()] = .{
            .kind = spec.kind,
            .plane = spec.plane,
            .terminal_count = spec.terminal_count,
            .internal_count = spec.internal_count,
            .field_count = spec.field_count,
            .instance_count = instance_capacity,
            .class_count = 0,
            .first_internal = .none,
            .card = &.{},
            .parts = &.{},
            .part_of = &.{},
            .merges = try memory.dupe(u8, spec.merges),
            .grounded = spec.grounded,
            .terminals = terminals,
            .values = values,
            .class_of = &.{},
        };
        builder.filling[id.index()] = .{
            .terminals = terminals,
            .values = values,
            .given = 0,
            .part_count = 0,
            .first_part = undefined,
        };
        builder.batch_count += 1;
        return id;
    }

    /// Gives batch `id` room for `count` instances of `card`, but for its words that are `moved`, behind those of its parts
    /// before. The order in which the parts of all batches are opened is the circuit's (`Circuit.parts`).
    /// Asserts that the batch has that room, that the part capacity is not exceeded, and that `moved` lies in what was adopted.
    pub fn part(builder: *Builder, id: BatchId, card: []const f64, moved: Moved, count: u32) Allocator.Error!PartId {
        assert(builder.part_count < builder.parts.len);
        const own = &builder.batches[id.index()];
        const columns = &builder.filling[id.index()];
        assert(count <= own.instance_count - columns.given);
        const kept = if (builder.holds(card)) card else try builder.arena.allocator().dupe(f64, card);
        assert(moved.which.len == moved.words.len);
        assert(moved.which.len == 0 or card.len <= held_words_max and builder.holds(moved.words));
        const opened: PartId = .from(builder.part_count);
        const made: Part = .{ .card = kept, .moved = moved, .batch = id.index(), .first = columns.given, .count = count };
        if (columns.part_count == 0) {
            if (moved.which.len == 0) own.card = kept else {
                const whole = try builder.arena.allocator().alloc(f64, card.len);
                made.copy(whole);
                own.card = whole;
            }
            columns.first_part = opened;
        }
        builder.parts[opened.index()] = made;
        builder.filled[opened.index()] = 0;
        columns.given += count;
        columns.part_count += 1;
        builder.part_count += 1;
        return opened;
    }

    /// The part of batch `id`. Asserts that it has one.
    pub fn onlyPart(builder: *const Builder, id: BatchId) PartId {
        assert(builder.filling[id.index()].part_count == 1);
        return builder.filling[id.index()].first_part;
    }

    /// Appends one instance to batch `id`, which has one card: its terminal nodes and its field values.
    /// Asserts what `place` does.
    pub fn instance(builder: *Builder, id: BatchId, terminals: []const NodeId, values: []const f64) void {
        builder.place(builder.onlyPart(id), terminals, values);
    }

    /// Appends one instance to part `id`: its terminal nodes and its field values.
    /// Asserts that the part is not full and that both slices have the
    /// batch's terminal and field counts.
    pub fn place(builder: *Builder, id: PartId, terminals: []const NodeId, values: []const f64) void {
        assert(id.index() < builder.part_count);
        const own = builder.parts[id.index()];
        const shape = builder.batches[own.batch];
        const columns = &builder.filling[own.batch];
        assert(builder.filled[id.index()] < own.count);
        assert(terminals.len == shape.terminal_count);
        assert(values.len == shape.field_count);
        if (std.debug.runtime_safety) for (terminals, 0..) |at, index| assert(at == ground or !shape.isGrounded(@intCast(index)));
        const into = own.first + builder.filled[id.index()];
        for (terminals, 0..) |terminal, index| {
            builder.assertNode(terminal);
            columns.terminals[index * shape.instance_count + into] = terminal;
        }
        for (values, 0..) |value, index| columns.values[index * shape.instance_count + into] = value;
        builder.filled[id.index()] += 1;
    }

    /// Lays out the unknowns, computes the classes and returns the circuit,
    /// which takes the builder's memory. On error the builder is unchanged
    /// and still needs `deinit`; on success it is spent.
    /// Asserts that every batch holds exactly the instances it was opened for.
    pub fn finish(builder: *Builder) Allocator.Error!Circuit {
        const memory = builder.arena.allocator();
        const scratch = builder.arena.child_allocator;
        const batches = builder.batches[0..builder.batch_count];
        const parts = builder.parts[0..builder.part_count];

        var unknown_count: u64 = builder.node_count + builder.sources.len();
        if (std.debug.runtime_safety) for (parts, builder.filled[0..parts.len]) |own, filled| assert(filled == own.count);
        for (batches) |*own| {
            const owned = own.ownedCount();
            own.first_internal = if (owned == 0) .none else .from(unknown_count);
            unknown_count += @as(u64, owned) * own.instance_count;
        }
        assert(unknown_count <= handles.index_max);

        // Fallible work is done before the first batch row changes, but for the parts of joint batches, which another call makes again.
        try gatherParts(memory, batches, builder.filling[0..batches.len], parts);
        const classes = try memory.alloc(Classes, batches.len);
        for (batches, classes) |shape, *result| {
            result.* = try classify(memory, scratch, shape);
        }
        for (batches, classes) |*shape, result| {
            shape.class_of = result.class_of;
            shape.class_count = result.count;
        }

        const circuit: Circuit = .{
            .arena = builder.arena,
            .adopted = builder.adopted,
            .name_starts = builder.name_starts[0 .. builder.node_count + 1],
            .name_bytes = builder.name_bytes[0..builder.name_starts[builder.node_count]],
            .unknown_count = @intCast(unknown_count),
            .batches = batches,
            .parts = parts,
            .voltage_sources = .{
                .plus = builder.sources.column(.plus),
                .minus = builder.sources.column(.minus),
                .volts = builder.sources.column(.volts),
                .shapes = builder.sources.column(.shape),
                .parameter_starts = builder.sources.column(.parameter_start),
                .parameters = builder.parameters[0..builder.parameter_count],
                .first_branch = if (builder.sources.len() == 0) .none else .from(builder.node_count),
            },
            .resistors = .{
                .a = builder.resistors.column(.a),
                .b = builder.resistors.column(.b),
                .siemens = builder.resistors.column(.siemens),
            },
            .grounded_capacitors = .{ .node = builder.grounded.column(.node), .farads = builder.grounded.column(.farads) },
            .coupling_capacitors = .{
                .a = builder.coupling.column(.a),
                .b = builder.coupling.column(.b),
                .farads = builder.coupling.column(.farads),
            },
        };
        builder.* = undefined;
        return circuit;
    }

    // ---- private ----

    /// Whether `card` lies in what the builder was given.
    fn holds(builder: *const Builder, card: []const f64) bool {
        const first = @intFromPtr(builder.adopted.ptr);
        return @intFromPtr(card.ptr) >= first and @intFromPtr(card.ptr) + 8 * card.len <= first + 8 * builder.adopted.len;
    }

    /// Asserts that `id` is ground or a node this builder created.
    fn assertNode(builder: *const Builder, id: NodeId) void {
        assert(id == ground or id.index() < builder.node_count);
    }
};

/// Row types of the builder's linear tables.
const SourceRow = struct { plus: NodeId, minus: NodeId, volts: f64, shape: waveform.Kind, parameter_start: u32 };
const ResistorRow = struct { a: NodeId, b: NodeId, siemens: f64 };
const GroundedRow = struct { node: NodeId, farads: f64 };
const CouplingRow = struct { a: NodeId, b: NodeId, farads: f64 };
const RowId = handles.Handle("linear_row");

/// A batch while it fills: its writable columns, how many instances its
/// parts were given, and how many and which first those are.
const Filling = struct { terminals: []NodeId, values: []f64, given: u32, part_count: u32, first_part: PartId };

/// The classes of one batch.
const Classes = struct { class_of: []const u32, count: u32 };

comptime {
    assert(@sizeOf(NodeId) == 4);
    assert(@sizeOf(ValuePlane) == 1);
}

// ---- private ----

/// Gives every batch its parts: a view of `parts`, or for a joint one a list of its own, in its instances' order, and
/// each instance's place in it.
fn gatherParts(memory: Allocator, batches: []Batch, filling: []const Filling, parts: []const Part) Allocator.Error!void {
    for (batches, filling) |*shape, columns| {
        assert(columns.part_count >= 1 and columns.given == shape.instance_count);
        shape.parts = if (columns.part_count == 1) parts[columns.first_part.index()..][0..1] else (try memory.alloc(Part, columns.part_count))[0..0];
        if (columns.part_count > 1) shape.part_of = try memory.alloc(u32, shape.instance_count);
    }
    for (parts) |own| {
        const shape = &batches[own.batch];
        if (shape.part_of.len == 0) continue;
        @memset(@constCast(shape.part_of)[own.first..][0..own.count], @intCast(shape.parts.len));
        shape.parts.len += 1;
        @constCast(shape.parts)[shape.parts.len - 1] = own;
    }
}

/// Groups the instances of `shape` by their part and the bits of their fields. Classes are numbered in order of first appearance, so
/// instance 0 is always class 0. O(n log n) in the instance count; the
/// result lives in `memory`, the sort's arrays in `scratch`.
fn classify(memory: Allocator, scratch: Allocator, shape: Batch) Allocator.Error!Classes {
    const count = shape.instance_count;
    const class_of = try memory.alloc(u32, count);
    const leaders = try scratch.alloc(u32, count);
    defer scratch.free(leaders);
    const order = try scratch.alloc(u32, count);
    defer scratch.free(order);
    for (order, 0..) |*slot, index| slot.* = @intCast(index);

    const Key = struct {
        shape: Batch,

        /// Compares two instances by their parts and the bits of their fields.
        fn compare(key: @This(), a: u32, b: u32) std.math.Order {
            if (key.shape.part_of.len > 0 and key.shape.part_of[a] != key.shape.part_of[b]) return std.math.order(key.shape.part_of[a], key.shape.part_of[b]);
            for (0..key.shape.field_count) |index| {
                const column = key.shape.field(@intCast(index));
                const left: u64 = @bitCast(column[a]);
                const right: u64 = @bitCast(column[b]);
                if (left != right) return std.math.order(left, right);
            }
            return .eq;
        }

        /// Equal keys keep instance order, so a run starts at its lowest instance.
        fn lessThan(key: @This(), a: u32, b: u32) bool {
            return switch (key.compare(a, b)) {
                .lt => true,
                .gt => false,
                .eq => a < b,
            };
        }
    };
    const key: Key = .{ .shape = shape };
    std.mem.sort(u32, order, key, Key.lessThan);

    // Each run of equal keys is one class, led by its lowest instance.
    for (order, 0..) |member, position| {
        leaders[member] = if (position > 0 and key.compare(order[position - 1], member) == .eq)
            leaders[order[position - 1]]
        else
            member;
    }
    var class_count: u32 = 0;
    for (leaders, 0..) |leader, member| {
        assert(leader <= member);
        if (leader == member) {
            class_of[member] = class_count;
            class_count += 1;
        } else {
            class_of[member] = class_of[leader];
        }
    }
    assert(class_count <= count);
    assert(count == 0 or class_count >= 1);
    return .{ .class_of = class_of, .count = class_count };
}

// ---- tests ----

const testing = std.testing;

/// A two-node circuit: a source, both capacitor classes, a resistor, one
/// linear batch and one nonlinear batch with an internal unknown.
fn buildSample(gpa: Allocator) !Circuit {
    var builder: Builder = try .init(gpa, .{
        .nodes = 3,
        .name_bytes = 16,
        .voltage_sources = 1,
        .resistors = 1,
        .capacitors = 2,
        .batches = 2,
    });
    errdefer builder.deinit();
    const in = builder.node("in");
    const mid = builder.node("mid");
    const out = builder.node("out");
    builder.voltageSource(in, ground, 1.5);
    builder.resistor(in, mid, 2e3);
    builder.capacitor(ground, mid, 1e-12);
    builder.capacitor(mid, out, 2e-12);
    const linear = try builder.batch(.{ .kind = 7, .terminal_count = 2, .field_count = 1, .plane = .step_size, .card = &.{0.5} }, 1);
    builder.instance(linear, &.{ in, mid }, &.{4e3});
    const nonlinear = try builder.batch(.{
        .kind = 9,
        .terminal_count = 2,
        .internal_count = 1,
        .field_count = 2,
        .plane = .iteration,
        .card = &.{ 1, 2, 3 },
    }, 3);
    builder.instance(nonlinear, &.{ out, ground }, &.{ 1e-3, 10 });
    builder.instance(nonlinear, &.{ out, ground }, &.{ 2e-3, 10 });
    builder.instance(nonlinear, &.{ ground, out }, &.{ 1e-3, 30 });
    return builder.finish();
}

test {
    _ = waveform;
}

test "a source's shape is kept with its value at t = 0, and a constant source's is its value" {
    // Oracle: the shapes as given; a ramp from 1 V holds 1 V at t = 0 (waveform.zig's
    // definition), and the parameters read back are the ones stored, in source order.
    var b: Builder = try .init(testing.allocator, .{ .nodes = 2, .name_bytes = 2, .voltage_sources = 2, .waveform_values = 4 });
    errdefer b.deinit();
    const in = b.node("i");
    const vdd = b.node("v");
    b.voltageWaveform(in, ground, .{ .step = .{ .from = 1, .to = 1.1, .rise = 2e-6 } });
    b.voltageSource(vdd, ground, 5);
    var circuit = try b.finish();
    defer circuit.deinit();
    const sources = circuit.voltage_sources;
    try testing.expectEqualSlices(f64, &.{ 1, 5 }, sources.volts);
    try testing.expectEqualSlices(waveform.Kind, &.{ .step, .constant }, sources.shapes);
    try testing.expectEqualSlices(u32, &.{ 0, 4 }, sources.parameter_starts);
    try testing.expectEqualSlices(f64, &.{ 1, 1.1, 0, 2e-6, 5 }, sources.parameters);
}

test "a built circuit holds its nodes, tables, batches and unknowns as they were given" {
    // Oracle: worked by hand from the calls of `buildSample`. Unknowns: nodes 0 to 2, the
    // source's branch 3, then the nonlinear batch's internal unknowns 4 to 6.
    var circuit = try buildSample(testing.allocator);
    defer circuit.deinit();
    try testing.expectEqual(@as(u32, 3), circuit.nodeCount());
    try testing.expectEqualStrings("mid", circuit.nodeName(.from(1)));
    try testing.expectEqual(@as(u32, 7), circuit.unknown_count);
    try testing.expectEqual(UnknownId.from(3), circuit.voltage_sources.first_branch);
    try testing.expectEqualSlices(f64, &.{1.5}, circuit.voltage_sources.volts);
    try testing.expectEqualSlices(f64, &.{0.5e-3}, circuit.resistors.siemens);
    try testing.expectEqualSlices(NodeId, &.{.from(1)}, circuit.grounded_capacitors.node);
    try testing.expectEqualSlices(f64, &.{2e-12}, circuit.coupling_capacitors.farads);
    try testing.expectEqual(UnknownId.none, Circuit.unknownOf(ground));
    try testing.expectEqual(UnknownId.from(2), Circuit.unknownOf(.from(2)));

    const linear = circuit.batches[0];
    try testing.expectEqual(@as(u16, 7), linear.kind);
    try testing.expectEqual(UnknownId.none, linear.first_internal);
    try testing.expectEqualSlices(f64, &.{0.5}, linear.card);
    const nonlinear = circuit.batches[1];
    try testing.expectEqualSlices(NodeId, &.{ .from(2), .from(2), ground }, nonlinear.terminal(0));
    try testing.expectEqualSlices(NodeId, &.{ ground, ground, .from(2) }, nonlinear.terminal(1));
    try testing.expectEqualSlices(f64, &.{ 10, 10, 30 }, nonlinear.field(1));
    try testing.expectEqual(UnknownId.from(4), nonlinear.internal(0, 0));
    try testing.expectEqual(UnknownId.from(6), nonlinear.internal(0, 2));
}

test "a card that lies in what the builder was given is held there and goes with the circuit" {
    // Oracle: its address; and the testing allocator, which finds what is freed twice or never.
    const gpa = testing.allocator;
    var builder: Builder = try .init(gpa, .{ .nodes = 0, .batches = 2 });
    errdefer builder.deinit();
    var cards = try gpa.dupe(f64, &.{ 1, 2, 3 });
    const own = cards[1..3];
    builder.adopt(&cards);
    try testing.expectEqual(0, cards.len);
    for ([_][]const f64{ own, &.{ 2, 3 } }) |card| _ = try builder.batch(.{ .kind = 0, .terminal_count = 0, .field_count = 0, .plane = .iteration, .card = card }, 0);
    var circuit = try builder.finish();
    defer circuit.deinit();
    try testing.expectEqual(own.ptr, circuit.batches[0].card.ptr);
    try testing.expect(own.ptr != circuit.batches[1].card.ptr);
    try testing.expectEqualSlices(f64, own, circuit.batches[1].card);
}

test "instances share a class exactly when their fields agree bit for bit" {
    // Oracle: every pair compared field by field, which uses no sort and no class id.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xc1a55);
    const random = prng.random();
    const pool = [_]f64{ 1.0, 2.0, 0.0, -0.0, std.math.nan(f64), 1e-3 };
    for ([_]u32{ 0, 1, 2, 37, 300 }) |count| {
        var builder: Builder = try .init(gpa, .{ .nodes = 1, .batches = 1 });
        errdefer builder.deinit();
        const only = builder.node("");
        const id = try builder.batch(.{
            .kind = 0,
            .terminal_count = 1,
            .field_count = 3,
            .plane = .iteration,
            .card = &.{},
        }, count);
        for (0..count) |_| {
            var values: [3]f64 = undefined;
            for (&values) |*value| value.* = pool[random.uintLessThan(usize, pool.len)];
            builder.instance(id, &.{only}, &values);
        }
        var circuit = try builder.finish();
        defer circuit.deinit();
        const shape = circuit.batches[0];

        var classes: u32 = 0;
        for (0..count) |a| {
            var seen = false;
            for (0..a) |b| {
                var agree = true;
                for ([_]u8{ 0, 1, 2 }) |index| {
                    agree = agree and @as(u64, @bitCast(shape.field(index)[a])) == @as(u64, @bitCast(shape.field(index)[b]));
                }
                try testing.expectEqual(agree, shape.class_of[a] == shape.class_of[b]);
                seen = seen or agree;
            }
            // Classes are numbered as they appear.
            if (!seen) try testing.expectEqual(classes, shape.class_of[a]);
            classes += @intFromBool(!seen);
        }
        try testing.expectEqual(shape.class_count, classes);
    }
}

test "a builder leaks nothing when an allocation fails" {
    // Oracle: std.testing.checkAllAllocationFailures, which fails each allocation in turn.
    try testing.checkAllAllocationFailures(testing.allocator, buildAndDeinit, .{});
}

fn buildAndDeinit(gpa: Allocator) !void {
    var circuit = try buildSample(gpa);
    defer circuit.deinit();
}
