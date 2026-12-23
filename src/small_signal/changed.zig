//! A circuit with one device parameter moved: a circuit and a parameter in;
//! the same circuit evaluated with that field of a card or an instance at
//! another value, its topology, layout and unknowns shared, out. And what a
//! derivative is then taken from: four such circuits at one and two steps to
//! either side, whose fourth-order difference leaves of a smooth device
//! about the rounding of its evaluation.
//! Cites: Abramowitz and Stegun 25.3.6 (the five-point first derivative);
//! ngspice `cktsens.c`, which moves a parameter and sets the device up again;
//! docs/DECISIONS.md SN1.
//!
//! Contents:
//! - `pub const offsets`, `pub const weights`: the four points, in steps, and their weights over the step.
//! - `pub const Why = enum`: why no derivative is taken by a parameter.
//! - `pub const Fault = struct`: a parameter no derivative is taken by, and why.
//! - `pub const Changed = struct`: the circuit with its parameter moved.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit) Allocator.Error!Changed`
//!     - `pub fn deinit(changed: *Changed, gpa: Allocator) void`
//!     - `pub fn move(changed: *Changed, named: []const Named, parameter: Parameter, by: f64) CardError!void`
//!     - `pub fn instances(changed: Changed, named: []const Named, parameter: Parameter) [2]u32`
//! - `pub fn stepOf(circuit: *const Circuit, named: []const Named, parameter: Parameter) CardError!f64`
//! - `pub fn faultOf(gpa: Allocator, circuit: *const Circuit, named: []const Named) Allocator.Error!?Fault`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const parameters = @import("parameters.zig");
const Batch = core.circuit.Batch;
const Circuit = core.circuit.Circuit;
const CardError = device.CardError;
const Named = parameters.Named;
const Parameter = parameters.Parameter;

/// The points a derivative reads, in steps from the parameter's value.
pub const offsets = [4]f64{ 1, -1, 2, -2 };
/// Their weights, each over the step.
pub const weights = [4]f64{ 8.0 / 12.0, -8.0 / 12.0, -1.0 / 12.0, 1.0 / 12.0 };

/// Why no derivative is taken by a parameter.
pub const Why = enum {
    no_such_batch,
    /// The batch is of a hand-written model, whose fields are all listed already.
    hand_written,
    no_such_device,
    /// The model has no parameter of that name.
    unknown,
    /// It is an integer: a selector or a count.
    integer,
    /// It was not given, and to give it its own value makes another device:
    /// the model asks whether it was.
    not_given,
    /// It is zero and no step is given, so nothing says how far to move it.
    zero,
    /// A step takes it out of its declared range.
    out_of_range,
    /// The device moved has other unknowns, or other equations.
    shape,
    /// The card's set-up writes over it: an alias of it was given.
    overridden,
};

/// A parameter no derivative is taken by.
pub const Fault = struct { batch: u32, name: []const u8, why: Why };

/// A circuit that shares everything with another but one batch's card or
/// instance fields.
pub const Changed = struct {
    circuit: Circuit,
    original: *const Circuit,
    batches: []Batch,
    /// Room for the largest card and the largest batch's fields.
    words: []f64,

    /// The circuit as it is, with room to move any parameter of it. Caller
    /// must `deinit` it with `gpa`, and never the circuit inside it.
    pub fn init(gpa: Allocator, circuit: *const Circuit) Allocator.Error!Changed {
        var room: usize = 0;
        for (circuit.batches) |batch| room = @max(room, batch.card.len, batch.values.len);
        const batches = try gpa.dupe(Batch, circuit.batches);
        errdefer gpa.free(batches);
        const words = try gpa.alloc(f64, room);
        var changed: Changed = .{ .circuit = circuit.*, .original = circuit, .batches = batches, .words = words };
        changed.circuit.batches = batches;
        return changed;
    }

    /// Frees what `init` allocated, with the same `gpa`.
    pub fn deinit(changed: *Changed, gpa: Allocator) void {
        gpa.free(changed.batches);
        gpa.free(changed.words);
        changed.* = undefined;
    }

    /// Makes the circuit the original with `parameter` moved by `by`, and
    /// every other as it was. Errors: a production model's refusal, after
    /// which the circuit is not to be evaluated until moved again.
    /// Asserts a device's parameter of the circuit.
    pub fn move(changed: *Changed, named: []const Named, parameter: Parameter, by: f64) CardError!void {
        @memcpy(changed.batches, changed.original.batches);
        const given = changed.original.batches[parameter.batch];
        const batch = &changed.batches[parameter.batch];
        switch (parameter.kind) {
            .instance_field => {
                const values = changed.words[0..given.values.len];
                @memcpy(values, given.values);
                values[@as(usize, parameter.field) * given.instance_count + parameter.row] += by;
                batch.values = values;
            },
            .card_field => {
                const card = changed.words[0..given.card.len];
                @memcpy(card, given.card);
                card[parameter.field] += by;
                batch.card = card;
            },
            .named => {
                const card = changed.words[0..given.card.len];
                @memcpy(card, given.card);
                const name = named[parameter.row].name;
                try device.changeCard(given, card, name, try device.parameterOf(given, name) + by);
                batch.card = card;
            },
            .source, .resistor, .grounded_capacitor, .coupling_capacitor => unreachable, // these are exact
        }
    }

    /// The devices of its batch `parameter` is of: first, and one past the last.
    pub fn instances(changed: Changed, named: []const Named, parameter: Parameter) [2]u32 {
        const one = switch (parameter.kind) {
            .instance_field => parameter.row,
            .named => named[parameter.row].instance,
            else => null,
        } orelse return .{ 0, changed.original.batches[parameter.batch].instance_count };
        return .{ one, one + 1 };
    }
};

/// A step's share of the parameter: the difference's own error goes as its
/// fourth power, the evaluation's rounding as its inverse. A threshold of
/// 0.3 V moves 30 uV, a thousandth of `kT/q`.
const relative_step = 1e-4;

/// How far one step moves `parameter`. Errors: a production model's refusal.
/// Asserts a device's parameter of the circuit.
pub fn stepOf(circuit: *const Circuit, named: []const Named, parameter: Parameter) CardError!f64 {
    const batch = circuit.batches[parameter.batch];
    const value = switch (parameter.kind) {
        .instance_field => batch.field(@intCast(parameter.field))[parameter.row],
        .card_field => batch.card[parameter.field],
        .named => value: {
            if (named[parameter.row].step) |step| return step;
            break :value try device.parameterOf(batch, named[parameter.row].name);
        },
        .source, .resistor, .grounded_capacitor, .coupling_capacitor => unreachable, // these are exact
    };
    return relative_step * if (value == 0) 1 else @abs(value);
}

/// The first of `named` no derivative can be taken by on `circuit`, and why;
/// null where there is none. It moves each to all four points, so a run that
/// follows meets no refusal.
pub fn faultOf(gpa: Allocator, circuit: *const Circuit, named: []const Named) Allocator.Error!?Fault {
    if (named.len == 0) return null;
    var changed: Changed = try .init(gpa, circuit);
    defer changed.deinit(gpa);
    for (named, 0..) |one, row| if (whyNot(&changed, named, @intCast(row))) |why| {
        return .{ .batch = one.batch, .name = one.name, .why = why };
    };
    return null;
}

// ---- private ----

fn whyNot(changed: *Changed, named: []const Named, row: u32) ?Why {
    const one = named[row];
    const batches = changed.original.batches;
    if (one.batch >= batches.len) return .no_such_batch;
    const batch = batches[one.batch];
    if (device.productionOf(device.kindOf(batch)) == null) return .hand_written;
    if (one.instance) |instance| if (instance >= batch.instance_count) return .no_such_device;
    const value = device.parameterOf(batch, one.name) catch |refused| return reasonOf(refused);
    if (one.step) |step| {
        if (!(step > 0 and std.math.isFinite(step))) return .zero;
    } else if (value == 0) return .zero;
    const parameter: Parameter = .{ .kind = .named, .row = row, .batch = one.batch };
    changed.move(named, parameter, 0) catch |refused| return reasonOf(refused);
    if (!device.sameCard(batch, changed.circuit.batches[one.batch].card)) return .not_given;
    const step = stepOf(changed.original, named, parameter) catch |refused| return reasonOf(refused);
    for (offsets) |offset| changed.move(named, parameter, offset * step) catch |refused| return reasonOf(refused);
    return null;
}

fn reasonOf(refused: CardError) Why {
    return switch (refused) {
        error.UnknownParameter => .unknown,
        error.NotReal, error.NotAnInteger => .integer,
        error.OutOfRange => .out_of_range,
        error.ShapeParameter => .shape,
        error.Overridden => .overridden,
        error.LibraryMismatch => unreachable, // the card is one this library made
    };
}
