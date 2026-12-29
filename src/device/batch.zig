//! Batches: a device kind in, the calls that put its cards and instances
//! into a circuit builder and read them back out. The circuit stores a
//! batch as a tag, counts and `f64` columns; this file is the one place
//! that converts between that and a model's card and instances. A
//! hand-written model's doors are typed by its namespace (`Card`, `card`);
//! a production model's take its prepared card as words and its instance
//! values by name (`prepare`, `ProductionCard`, `productionCard`), sized
//! from its layout record.
//! Cites: build brief 4.2 (one SoA batch per device model, instance
//! classes); docs/DEVICE_INTERFACE.md section 5; docs/DECISIONS.md ML1.
//!
//! Contents:
//! - `pub fn Card(comptime kind: HandWritten) type`: a batch of a hand-written model being filled.
//!     - `pub fn instance(card: Self, builder: *Builder, terminals: [terminal_count]NodeId, values: D.Instance) void`
//! - `pub fn card(builder: *Builder, comptime kind: HandWritten, model: Device(kind).Model, instance_capacity: u32) Allocator.Error!Card(kind)`
//! - `pub fn prepare(gpa: Allocator, kind: Kind, parameters: []const Parameter, geometry: []const Parameter) (CardError || Allocator.Error)![]f64`
//! - `pub fn cardWords(kind: Kind) usize`: the words a card is prepared in, by one who has their memory.
//! - `pub fn begin(kind: Kind, words: []f64, parameters: []const Parameter) CardError!void`: what cards of the same parameters share.
//! - `pub fn finish(kind: Kind, words: []f64, geometry: []const Parameter) CardError![]f64`
//! - `pub fn example(gpa: Allocator, kind: Kind) (CardError || Allocator.Error)![]f64`: a card `kind` evaluates.
//! - `pub fn withoutKernel(kind: Kind, words: []f64) void`: a card back to its model's evaluation.
//! - `pub fn parameterOf(batch: Batch, name: []const u8) CardError!f64`: a parameter of its card.
//! - `pub fn changeCard(batch: Batch, words: []f64, name: []const u8, value: f64) CardError!void`: its card with one moved.
//! - `pub fn changeCardAll(batch: Batch, words: []f64, parameters: []const Parameter) CardError!void`: with several moved.
//! - `pub fn setGmin(batch: Batch, words: []f64, siemens: f64) CardError!void`: its card under another `gmin`.
//! - `pub fn sameCard(batch: Batch, words: []const f64) bool`: whether that card holds the batch's values.
//! - `pub const ProductionCard = struct`: a batch of a production model being filled.
//!     - `pub fn instance(card: ProductionCard, builder: *Builder, terminals: []const NodeId, values: []const Parameter) (CardError || error{GroundedTerminal})!void`
//!     - `pub fn tie(self: ProductionCard, terminals: []NodeId) void`
//! - `pub fn productionCard(builder: *Builder, kind: Kind, model_card: []const f64, instance_capacity: u32) Allocator.Error!ProductionCard`
//! - `pub const Among = struct`, `pub fn productionCardAmong(builder: *Builder, kind: Kind, model_card: []const f64, instance_capacity: u32, among: ?Among) Allocator.Error!ProductionCard`
//! - `pub fn joins(kind: Kind, model_card: []const f64) ?Kind`: the kernel whose cards one batch may hold together.
//! - `pub fn kindOf(batch: Batch) Kind`: the model of a circuit batch.
//! - `pub fn sumsCharge(kind: Kind) bool`: whether a model may have a charge that is a sum along a path.
//! - `pub fn chargeOfPath(gpa: Allocator, batch: Batch) Allocator.Error!bool`: whether the batch's card has one.
//! - `pub fn hasHysteresis(batch: Batch) bool`: whether it is of switches that remember.
//! - `pub fn holdsPosition(batch: Batch) bool`: whether it is of digital primitives or switches.
//! - `pub fn modelOf(comptime kind: HandWritten, batch: Batch) Device(kind).Model`: its card, typed.
//! - `pub fn mergesOf(kind: Kind, model_card: []const f64, buffer: []u8) Merges`: the unknowns a card merges or grounds.
//! - `pub fn dcPatternOf(batch: Batch, rows: []u64) void`: its card's DC pattern, per row.
//! - `pub fn insideOf(batch: Batch) []const [*:0]const u8`: the values its model names of itself.
//! - `pub const Points = struct`: solved points of a circuit.
//! - `pub fn inside(gpa: Allocator, batch: Batch, instance: u32, points: Points, out: []f64) Allocator.Error!void`: those of one instance at them.
//! - `pub fn gated(batch: Batch) bool`: whether a terminal steers it without DC current of its own.
//! - `pub fn plane(comptime D: type) ValuePlane`: the value plane a device stamps.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const circuit = @import("core").circuit;
const contract = @import("contract.zig");
const models = @import("models.zig");
const vera_map = @import("vera_map.zig");
const Kind = models.Kind;
const HandWritten = models.HandWritten;
const Device = models.Device;
const Parameter = vera_map.Parameter;
const CardError = vera_map.CardError;
const Builder = circuit.Builder;
const Batch = circuit.Batch;
const NodeId = circuit.NodeId;
const ValuePlane = circuit.ValuePlane;

/// Points of a solved circuit, as a result holds them: each point `stride`
/// values, the circuit's unknowns in their order from the `first` on.
pub const Points = struct { data: []const f64, stride: usize, first: usize = 0 };

/// A batch of a production model in a builder: the handle instances are added through.
pub const ProductionCard = struct {
    id: circuit.BatchId,
    /// Where its instances go.
    part: circuit.PartId,
    kind: Kind,
    /// The unknowns the card holds at ground, a bit each: a terminal of them is given no other node.
    grounded: u64,

    /// Appends one instance: its terminal nodes in the model's unknown
    /// order and its instance values by name over VerA's defaults (`.{}`
    /// for the defaults). Never allocates.
    /// `GroundedTerminal` for a node at a terminal the card holds at ground (`tie`).
    /// Asserts that the batch is not full and that `terminals` holds one node per terminal of the model.
    pub fn instance(self: ProductionCard, builder: *Builder, terminals: []const NodeId, values: []const Parameter) (CardError || error{GroundedTerminal})!void {
        const index = models.productionOf(self.kind).?;
        const record = vera_map.layout(index);
        // A kernel leaves out what its cards hold at ground.
        assert(terminals.len == vera_map.layout(vera_map.baseOf(index)).terminal_count);
        for (terminals, 0..) |node, terminal| if (node != circuit.ground and self.grounded >> @intCast(terminal) & 1 == 1) return error.GroundedTerminal;
        var fields: [std.math.maxInt(u8)]f64 = undefined;
        try vera_map.instance(index, fields[0..record.field_count], values);
        builder.place(self.part, terminals[0..record.terminal_count], fields[0..record.field_count]);
    }

    /// Puts ground in the place of each of `terminals`, in the model's order, that the card holds there: a temperature
    /// without self-heating. For a caller whose nodes are its own to choose.
    pub fn tie(self: ProductionCard, terminals: []NodeId) void {
        assert(terminals.len <= 64);
        for (terminals, 0..) |*node, terminal| if (self.grounded >> @intCast(terminal) & 1 == 1) {
            node.* = circuit.ground;
        };
    }
};

/// The batch that several cards of one kernel share (`joins`), opened by the first of them, and the instances of all of them together.
/// `held`: the card's words are kept as those of another and what it has otherwise.
pub const Among = struct { joint: *?circuit.BatchId, instance_count: u32, held: ?struct { card: []const f64, moved: circuit.Moved } = null };

/// Production models that remember, from accepted point to accepted point, something else than a charge of theirs: a number of the
/// card, a value for the noise, a switch's position; HICUM and MEXTRAM a charge at nodes that noise alone moves, or one whose factor is the card's.
const remember_no_charge = [_][]const u8{ "bsim4va", "hicumL2_va", "ideal_switch", "isource", "mextram", "psp104", "psp104t", "vbic13_4t", "vsource" };

/// A batch of hand-written model `kind` in a builder: the handle instances are added through.
pub fn Card(comptime kind: HandWritten) type {
    const D = Device(kind);
    return struct {
        id: circuit.BatchId,

        const Self = @This();

        /// Appends one instance: its terminal nodes in `D.Unknown` order
        /// and its field values. Never allocates.
        /// Asserts that the batch is not full.
        pub fn instance(self: Self, builder: *Builder, terminals: [D.terminal_count]NodeId, values: D.Instance) void {
            const fields = @typeInfo(D.Instance).@"struct".field_names;
            var flat: [fields.len]f64 = undefined;
            inline for (fields, &flat) |field, *value| value.* = @field(values, field);
            builder.instance(self.id, &terminals, &flat);
        }
    };
}

/// Whether a terminal of `batch`'s devices is read by another unknown's row
/// at DC and has none of its own: a gate, where the card gives it no leakage.
/// The MOS models with kernels have one and are not asked, which takes 20 us a card.
pub fn gated(batch: Batch) bool {
    const name = std.mem.span(models.layoutOf(kindOf(batch)).name);
    if (models.productionOf(kindOf(batch))) |index| if (vera_map.hasKernels(index) and
        (std.mem.startsWith(u8, name, "bsim4va") or std.mem.startsWith(u8, name, "psp103") or std.mem.startsWith(u8, name, "bsimcmg"))) return true;
    var memory: [64]u64 = undefined;
    const rows = memory[0..models.layoutOf(kindOf(batch)).unknown_count];
    dcPatternOf(batch, rows);
    var read: u64 = 0;
    for (rows) |row| read |= row;
    for (rows[0..batch.terminal_count], 0..) |row, terminal| {
        if (row == 0 and read >> @intCast(terminal) & 1 == 1) return true;
    }
    return false;
}

/// Opens a batch of hand-written model `kind` with card `model` for at
/// most `instance_capacity` instances. The batch stamps the step-size
/// plane when the model declares both Jacobians constant, the iteration
/// plane otherwise.
pub fn card(
    builder: *Builder,
    comptime kind: HandWritten,
    model: Device(kind).Model,
    instance_capacity: u32,
) Allocator.Error!Card(kind) {
    const D = Device(kind);
    const fields = @typeInfo(D.Model).@"struct".field_names;
    var flat: [fields.len]f64 = undefined;
    inline for (fields, &flat) |field, *value| value.* = @field(model, field);
    return .{ .id = try builder.batch(.{
        .kind = @backingInt(kind),
        .terminal_count = D.terminal_count,
        .internal_count = contract.unknownCount(D) - D.terminal_count,
        .field_count = @typeInfo(D.Instance).@"struct".field_names.len,
        .plane = plane(D),
        .card = &flat,
    }, instance_capacity) };
}

/// The card of production model `kind` from `parameters`, then `geometry`,
/// over VerA's defaults, prepared by the model's own set-up code. These
/// models keep instance geometry (`l`, `w`, ...) on the card, so each
/// geometry is a card and a batch of its own. Caller owns the words and
/// frees them with `gpa`; nothing is left allocated on an error.
/// Asserts that `kind` is a production model.
pub fn prepare(gpa: Allocator, kind: Kind, parameters: []const Parameter, geometry: []const Parameter) (CardError || Allocator.Error)![]f64 {
    const index = models.productionOf(kind).?;
    const words = try gpa.alloc(f64, vera_map.cardWords(index));
    errdefer gpa.free(words);
    try vera_map.prepare(index, words, parameters, geometry);
    return words;
}

/// The words a card of `kind` is prepared in. Asserts that `kind` is a production model.
pub fn cardWords(kind: Kind) usize {
    return vera_map.cardWords(models.productionOf(kind).?);
}

/// The first half of `prepare`, in the caller's `words`: a copy of them is where every card of `parameters` may `finish`
/// from, whatever its geometry, so that a model with many sizes has its parameters looked up once.
/// Asserts `cardWords` of them.
pub fn begin(kind: Kind, words: []f64, parameters: []const Parameter) CardError!void {
    return vera_map.begin(models.productionOf(kind).?, words, parameters);
}

/// Makes the `words` that `begin` left the card `prepare` makes of its parameters and `geometry`, to the bit, and
/// returns the part of them that a circuit has to hold.
pub fn finish(kind: Kind, words: []f64, geometry: []const Parameter) CardError![]f64 {
    const index = models.productionOf(kind).?;
    try vera_map.finish(index, words, geometry);
    return words[0..vera_map.keptWords(index, words)];
}

/// A prepared card that `kind` evaluates: a kernel's own, one of the shape
/// it was generated on, or a model's defaults. For what measures or tests
/// every kind of the build. Caller owns the words and frees them with `gpa`.
/// Asserts that `kind` is a production model.
pub fn example(gpa: Allocator, kind: Kind) (CardError || Allocator.Error)![]f64 {
    const index = models.productionOf(kind).?;
    const words = try gpa.alloc(f64, vera_map.cardWords(vera_map.baseOf(index)));
    errdefer gpa.free(words);
    try vera_map.example(index, words);
    return words;
}

/// Hands the prepared `words` of production model `kind` back to the
/// model's own evaluation, whatever kernel admitted them: the path every
/// kernel is held against.
/// Asserts that `kind` is a model and `words` one of its cards.
pub fn withoutKernel(kind: Kind, words: []f64) void {
    vera_map.withoutKernel(models.productionOf(kind).?, words);
}

/// The value of parameter `name` (any case) on the card of `batch`, a
/// production model's. Errors: `UnknownParameter`, `NotReal` for an integer.
/// Asserts a batch of a production model that has one card.
pub fn parameterOf(batch: Batch, name: []const u8) CardError!f64 {
    assert(batch.parts.len == 1);
    return vera_map.value(models.productionOf(kindOf(batch)).?, batch.card, name);
}

/// Makes `words`, a copy of `batch`'s card, that card with `name` at `value`:
/// one the batch can be evaluated on in its place. Errors, after which the
/// words are not to be used: those of `prepare`; `ShapeParameter` where the
/// device would have other unknowns or another kernel; `Overridden` where the
/// card's own set-up writes over it.
/// Asserts a batch of a production model and words of its card's size.
pub fn changeCard(batch: Batch, words: []f64, name: []const u8, value: f64) CardError!void {
    return vera_map.change(models.productionOf(kindOf(batch)).?, words, name, value);
}

/// `changeCard` of several parameters together, which costs one set-up.
pub fn changeCardAll(batch: Batch, words: []f64, parameters: []const Parameter) CardError!void {
    return vera_map.changeAll(models.productionOf(kindOf(batch)).?, words, parameters);
}

/// Makes `words`, a copy of `batch`'s card, that card where the simulator's
/// `gmin` is `siemens`. Errors, after which the words are not to be used:
/// `changeCard`'s of its shape. Asserts a batch of a production model.
pub fn setGmin(batch: Batch, words: []f64, siemens: f64) CardError!void {
    return vera_map.setGmin(models.productionOf(kindOf(batch)).?, words, siemens);
}

/// Whether `words`, a card of `changeCard`, holds the values `batch`'s does.
/// Asserts a batch of a production model.
pub fn sameCard(batch: Batch, words: []const f64) bool {
    return vera_map.same(models.productionOf(kindOf(batch)).?, batch.card, words);
}

/// Opens a batch of production model `kind` with the prepared `model_card` (from
/// `prepare`) for at most `instance_capacity` instances. The batch stamps
/// the step-size plane where the model's partials are constant, else the
/// iteration plane, and merges the unknowns the card collapses
/// (docs/DECISIONS.md M8); every instance field determines an evaluation.
/// A card a straight-line kernel admitted opens a batch of that kernel: its
/// unknowns are the ones the card leaves free, terminals first as the model's.
/// Asserts that `kind` is a production model and that `model_card` is its size.
pub fn productionCard(builder: *Builder, kind: Kind, model_card: []const f64, instance_capacity: u32) Allocator.Error!ProductionCard {
    return productionCardAmong(builder, kind, model_card, instance_capacity, null);
}

/// `productionCard`, whose instances with `among` lie in the batch that names, behind those of its other cards.
pub fn productionCardAmong(builder: *Builder, kind: Kind, model_card: []const f64, instance_capacity: u32, among: ?Among) Allocator.Error!ProductionCard {
    const model = vera_map.baseOf(models.productionOf(kind).?);
    const index = vera_map.served(model, model_card);
    const record = vera_map.layout(index);
    const evaluated = models.kindOfProduction(index);
    var roots: [contract.unknowns_max]u8 = undefined;
    const merges = vera_map.merges(index, model_card, roots[0..record.unknown_count]);
    // A kernel has no place for a terminal its cards hold at ground.
    const left_out = (@as(u64, 1) << @intCast(vera_map.layout(model).terminal_count)) - (@as(u64, 1) << @intCast(record.terminal_count));
    const spec: circuit.BatchSpec = .{
        .kind = @backingInt(evaluated),
        .terminal_count = record.terminal_count,
        .internal_count = record.unknown_count - record.terminal_count,
        .field_count = record.field_count,
        .plane = if (record.constant) .step_size else .iteration,
        .card = model_card[0..vera_map.keptWords(model, model_card)],
        .merges = merges.roots,
        .grounded = merges.grounded,
    };
    const grounded = merges.grounded | left_out;
    if (among) |cards| {
        if (cards.joint.* == null) cards.joint.* = try builder.joint(spec, cards.instance_count);
        return .{ .kind = evaluated, .grounded = grounded, .id = cards.joint.*.?, .part = if (cards.held) |held| try builder.part(cards.joint.*.?, held.card, held.moved, instance_capacity) else try builder.part(cards.joint.*.?, spec.card, .{}, instance_capacity) };
    }
    const id = try builder.batch(spec, instance_capacity);
    return .{ .kind = evaluated, .grounded = grounded, .id = id, .part = builder.onlyPart(id) };
}

/// The kernel that serves the prepared `model_card` of `kind`, where one batch may hold it beside other cards of that kernel
/// (`Among`): the vectors of a kernel take transistors of any of its cards. Null for a card its model evaluates itself, and for a kernel whose inner nodes
/// leave the matrix inside each device (`assembly.closeInner`), which goes by the size of a batch.
pub fn joins(kind: Kind, model_card: []const f64) ?Kind {
    const model = models.productionOf(kind) orelse return null;
    const index = vera_map.served(vera_map.baseOf(model), model_card);
    const record = vera_map.layout(index);
    if (index == vera_map.baseOf(index) or (record.unknown_count > record.terminal_count and record.state_count == 0)) return null;
    return models.kindOfProduction(index);
}

/// The model of `batch`.
/// Asserts that the batch's tag is a tag of `Kind`.
pub fn kindOf(batch: Batch) Kind {
    assert(batch.kind < std.enums.values(Kind).len);
    return @fromBackingInt(batch.kind);
}

/// Whether `kind` sums a charge along the path: a production model, or a kernel of one, to which VerA gives a state
/// (`abi.Layout.state_count`) and that is not known to remember something else. So a new model is refused until somebody has looked.
pub fn sumsCharge(kind: Kind) bool {
    if (models.handWrittenOf(kind) != null) return false;
    const model = models.modelOfKernel(kind);
    if (models.layoutOf(model).state_count == 0) return false;
    for (remember_no_charge) |other| if (std.mem.eql(u8, @tagName(model), other)) return false;
    return true;
}

/// Whether `batch` stages a charge that only a path gives: Meyer's of the gate, and
/// that of the MESFETs and HEMTs, capacitances that are no derivative of a charge, added up from accepted
/// point to accepted point (DECISIONS M6, M20). A periodic analysis walks none, and
/// an alternating sensitivity leaves the point the device remembers. A card
/// without an oxide has no such charge, and one oxide more than it had tells
/// it apart: MOS1 has none until `tox` is given; a MESFET or a JFET of level 2 has none without its two capacitances. In doubt it has.
pub fn chargeOfPath(gpa: Allocator, batch: Batch) Allocator.Error!bool {
    if (!sumsCharge(kindOf(batch))) return false;
    return for (batch.parts) |part| {
        const is_charged = if (part.moved.which.len == 0) try chargeOfWords(gpa, batch, part, part.card) else try chargeOfHeld(gpa, batch, part);
        if (is_charged) break true;
    } else false;
}

/// Whether `batch` is of switches with hysteresis: inside the band they stay
/// where the points before left them (`ideal_switch.va`).
pub fn hasHysteresis(batch: Batch) bool {
    return isSwitch(batch) and (parameterOf(batch, "vh") catch return true) != 0;
}

/// Whether `batch` is of a model whose position moves along a run: the
/// digital primitives, hand-written with a `State`, and switches.
pub fn holdsPosition(batch: Batch) bool {
    const kind = kindOf(batch);
    return isSwitch(batch) or models.handWrittenOf(kind) != null and models.layoutOf(kind).state_count > 0;
}

/// The card of `batch` as the hand-written model's own struct.
/// Asserts that the batch is of model `kind`.
pub fn modelOf(comptime kind: HandWritten, batch: Batch) Device(kind).Model {
    const D = Device(kind);
    const fields = @typeInfo(D.Model).@"struct".field_names;
    assert(batch.kind == @backingInt(kind));
    assert(batch.card.len == fields.len);
    var model: D.Model = undefined;
    inline for (fields, 0..) |field, index| @field(model, field) = batch.card[index];
    return model;
}

/// The unknown each unknown of a batch of `kind` with the prepared
/// `model_card` merges into, itself when none, written into `buffer`,
/// which the result borrows, and those the card holds at ground.
/// Asserts that `kind` is a production model and `buffer` one entry per unknown.
pub fn mergesOf(kind: Kind, model_card: []const f64, buffer: []u8) vera_map.Merges {
    return vera_map.merges(models.productionOf(kind).?, model_card, buffer);
}

/// Writes into `rows`, one mask per unknown of the batch's model, the
/// unknowns each row's current depends on at DC under the batch's card:
/// the model's `dcPattern` (`contract.dcPattern`), from its library for a
/// production model, every member of a set of merged unknowns with the
/// row of the whole set, which is what the circuit gives them. Cost: a
/// production model's library evaluates its device three times; a
/// hand-written one reads a table.
/// Asserts that `rows` holds one mask per unknown of the model.
pub fn dcPatternOf(batch: Batch, rows: []u64) void {
    const kind = kindOf(batch);
    assert(rows.len == models.layoutOf(kind).unknown_count);
    if (models.handWrittenOf(kind)) |hand| switch (hand) {
        inline else => |model| {
            const D = Device(model);
            for (rows, contract.dcPattern(D, modelOf(model, batch))) |*row, mask| row.* = mask;
        },
    } else models.entriesOf(kind).dc_pattern(batch.card.ptr, rows.ptr);
    if (batch.merges.len != 0) {
        for (batch.merges, rows) |root, row| rows[root] |= row;
        for (batch.merges, rows) |root, *row| row.* = rows[root];
    }
    if (std.debug.runtime_safety and rows.len < 64) for (rows) |row| assert(row >> @intCast(rows.len) == 0);
}

/// The values the model of `batch` names of itself, in the order `inside`
/// gives them, as its source spells them; none for a model without any and
/// for a hand-written one.
pub fn insideOf(batch: Batch) []const [*:0]const u8 {
    return vera_map.insideOf(models.productionOf(kindOf(batch)) orelse return &.{});
}

/// Writes into `out` the values `insideOf` names of `instance` at every one
/// of `points`, value by value: value `k` at point `p` stands at
/// `k * points + p`. For a caller with solved points in hand: it costs the
/// card's set-up and a full evaluation of the model a point, which no run
/// pays. A kernel's batch is asked through its model, whose merged unknowns
/// are at their root's value, at the state a circuit starts with. `gpa`
/// holds its columns while it works.
/// Asserts that the model names a value and that `out` holds them all.
pub fn inside(gpa: Allocator, batch: Batch, instance: u32, points: Points, out: []f64) Allocator.Error!void {
    const served = models.productionOf(kindOf(batch)).?;
    const model = vera_map.baseOf(served);
    const record = vera_map.layout(model);
    const count = points.data.len / points.stride;
    const names = vera_map.insideOf(model);
    assert(names.len > 0 and out.len == names.len * count);
    const unknowns: usize = record.unknown_count;
    const inputs = try gpa.alloc([*]const f64, unknowns + record.field_count + record.state_count);
    defer gpa.free(inputs);
    const outputs = try gpa.alloc([*]f64, names.len);
    defer gpa.free(outputs);
    const columns = try gpa.alloc(f64, inputs.len * count);
    defer gpa.free(columns);
    for (inputs, 0..) |*input, at| input.* = columns[at * count ..].ptr;
    for (outputs, 0..) |*output, at| output.* = out[at * count ..].ptr;

    var buffer: [64]u8 = undefined;
    const part = batch.partOf(instance);
    const held = if (part.moved.which.len == 0) null else try gpa.create([circuit.held_words_max]f64);
    defer if (held) |room| gpa.destroy(room);
    const card_of = if (held) |room| part.words(room) else part.card;
    const merges = vera_map.merges(model, card_of, buffer[0..unknowns]);
    const roots = merges.roots;
    for (roots, 0..) |root, unknown| {
        const column = columns[unknown * count ..][0..count];
        if (root != unknown) {
            inputs[unknown] = inputs[root];
            continue;
        }
        if (merges.grounded >> @intCast(unknown) & 1 == 1) {
            @memset(column, 0);
            continue;
        }
        // A kernel's unknowns are the model's that merge into nothing and are not at ground, in their order.
        var own: u8 = 0;
        for (roots[0..unknown], 0..) |other, earlier| own += @intFromBool(other == earlier and merges.grounded >> @intCast(earlier) & 1 == 0);
        const at = batch.unknownOf(if (served == model) root else own, instance);
        for (column, 0..) |*value, point| value.* = if (at == .none) 0 else points.data[point * points.stride + points.first + at.index()];
    }
    for (0..record.field_count) |field| @memset(columns[(unknowns + field) * count ..][0..count], batch.field(@intCast(field))[instance]);
    for (record.state_defaults[0..record.state_count], unknowns + record.field_count..) |value, at| @memset(columns[at * count ..][0..count], value);
    vera_map.inside(model, card_of, inputs, outputs, count);
}

/// The value plane device `D` stamps: the step-size plane when neither
/// Jacobian depends on the unknowns.
pub fn plane(comptime D: type) ValuePlane {
    const fixed = contract.constant(D);
    return if (fixed.g and fixed.c) .step_size else .iteration;
}

// ---- private ----

/// `chargeOfPath` of `part`, whose card is held as another's. Apart, so that no other call has its room on the stack.
noinline fn chargeOfHeld(gpa: Allocator, batch: Batch, part: circuit.Part) Allocator.Error!bool {
    var room: [circuit.held_words_max]f64 = undefined;
    return chargeOfWords(gpa, batch, part, part.words(&room));
}

/// The same of a card of these `words`.
fn chargeOfWords(gpa: Allocator, batch: Batch, part: circuit.Part, words: []const f64) Allocator.Error!bool {
    var alone = batch;
    alone.card = words;
    const whole: circuit.Part = .{ .card = words, .batch = part.batch, .first = part.first, .count = part.count };
    alone.parts = (&whole)[0..1];
    return chargeOf(gpa, alone);
}

/// `chargeOfPath` of a batch of one card.
fn chargeOf(gpa: Allocator, batch: Batch) Allocator.Error!bool {
    const name = @tagName(models.modelOfKernel(kindOf(batch)));
    for ([_][]const u8{ "mes", "jfet2" }) |gate| if (std.mem.eql(u8, name, gate)) {
        for ([_][]const u8{ "cgs", "cgd" }) |capacitance| if ((parameterOf(batch, capacitance) catch return true) != 0) return true;
        return false;
    };
    for ([_][]const u8{ "mos1", "mos2", "mos3", "mos6", "mos9" }) |meyer| {
        if (std.mem.eql(u8, name, meyer)) break;
    } else return true;
    const thickness = parameterOf(batch, "tox") catch return true;
    if (thickness == 0) return false;
    const given = try gpa.dupe(f64, batch.card);
    defer gpa.free(given);
    changeCard(batch, given, "tox", thickness) catch return true;
    return sameCard(batch, given);
}

/// Whether `batch` is of switches (`models/ideal_switch.va`).
fn isSwitch(batch: Batch) bool {
    return std.mem.eql(u8, @tagName(kindOf(batch)), "ideal_switch");
}
