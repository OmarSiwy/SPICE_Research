//! Typed batches: a device kind in, the typed calls that put its cards and
//! instances into a circuit builder and read them back out. The circuit
//! stores a batch as a tag, counts and `f64` columns; this file is the one
//! place that converts between that and a model's `Model` and `Instance`.
//! Cites: build brief 4.2 (one SoA batch per device model, instance
//! classes); docs/DEVICE_INTERFACE.md section 5.
//!
//! Contents:
//! - `pub fn Card(comptime kind: Kind) type`: a batch being filled, typed by its model.
//!     - `pub fn instance(card: Self, builder: *Builder, terminals: [terminal_count]NodeId, values: D.Instance) void`
//! - `pub fn card(builder: *Builder, comptime kind: Kind, model: Device(kind).Model, instance_capacity: u32) Allocator.Error!Card(kind)`
//! - `pub fn kindOf(batch: Batch) Kind`: the model of a circuit batch.
//! - `pub fn modelOf(comptime kind: Kind, batch: Batch) Device(kind).Model`: its card, typed.
//! - `pub fn plane(comptime D: type) ValuePlane`: the value plane a device stamps.
//! - `pub fn classFields(comptime D: type) u64`: the instance fields that determine an evaluation.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const circuit = @import("core").circuit;
const contract = @import("contract.zig");
const models = @import("models.zig");
const Kind = models.Kind;
const Device = models.Device;
const Builder = circuit.Builder;
const Batch = circuit.Batch;
const NodeId = circuit.NodeId;
const ValuePlane = circuit.ValuePlane;

/// A batch of model `kind` in a builder: the handle instances are added through.
pub fn Card(comptime kind: Kind) type {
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

/// Opens a batch of model `kind` with card `model` for at most
/// `instance_capacity` instances. The batch stamps the step-size plane when
/// the model declares both Jacobians constant, the iteration plane
/// otherwise, and merges the unknowns the card merges (`models.merges`).
pub fn card(
    builder: *Builder,
    comptime kind: Kind,
    model: Device(kind).Model,
    instance_capacity: u32,
) Allocator.Error!Card(kind) {
    const D = Device(kind);
    const fields = @typeInfo(D.Model).@"struct".field_names;
    var flat: [fields.len]f64 = undefined;
    inline for (fields, &flat) |field, *value| value.* = @field(model, field);
    var roots: [contract.unknownCount(D)]u8 = undefined;
    return .{ .id = try builder.batch(.{
        .kind = @backingInt(kind),
        .terminal_count = D.terminal_count,
        .internal_count = contract.unknownCount(D) - D.terminal_count,
        .field_count = @typeInfo(D.Instance).@"struct".field_names.len,
        .plane = plane(D),
        .class_fields = classFields(D),
        .card = &flat,
        .merges = models.merges(kind, &model, &roots),
    }, instance_capacity) };
}

/// The model of `batch`.
/// Asserts that the batch's tag is a tag of `Kind`.
pub fn kindOf(batch: Batch) Kind {
    assert(batch.kind < std.enums.values(Kind).len);
    return @fromBackingInt(batch.kind);
}

/// The card of `batch` as the model's own struct.
/// Asserts that the batch is of model `kind`.
pub fn modelOf(comptime kind: Kind, batch: Batch) Device(kind).Model {
    const D = Device(kind);
    const fields = @typeInfo(D.Model).@"struct".field_names;
    assert(batch.kind == @backingInt(kind));
    assert(batch.card.len == fields.len);
    var model: D.Model = undefined;
    inline for (fields, 0..) |field, index| @field(model, field) = batch.card[index];
    return model;
}

/// The value plane device `D` stamps: the step-size plane when neither
/// Jacobian depends on the unknowns.
pub fn plane(comptime D: type) ValuePlane {
    const fixed = contract.constant(D);
    return if (fixed.g and fixed.c) .step_size else .iteration;
}

/// One bit per field of `D.Instance` that determines an evaluation: the
/// fields `class_inputs` names, or every field when the device does not
/// declare it.
pub fn classFields(comptime D: type) u64 {
    const count = @typeInfo(D.Instance).@"struct".field_names.len;
    comptime assert(count <= 64);
    if (comptime !contract.declares(D, .class_inputs)) return if (count == 64) ~@as(u64, 0) else (@as(u64, 1) << count) - 1;
    var set: u64 = 0;
    for (D.class_inputs) |field| set |= @as(u64, 1) << @backingInt(field);
    return set;
}
