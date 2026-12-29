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
//! - `pub const At = struct`: the point a derivative is taken at, and what evaluates there.
//! - `pub const Changed = struct`: the circuit with its parameter moved.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, named: []const Named) Allocator.Error!Changed`
//!     - `pub fn deinit(changed: *Changed, gpa: Allocator) void`
//!     - `pub fn move(changed: *Changed, stage: *assembly.Stage, parameter: Parameter, by: f64) void`
//!     - `pub fn restore(changed: *Changed, stage: *assembly.Stage, parameter: Parameter) void`
//!     - `pub fn instances(changed: Changed, parameter: Parameter) [2]u32`
//!     - `pub fn difference(changed: *Changed, at: At, parameter: Parameter) []const f64`
//!     - `pub fn slopeAlong(changed: Changed, differences: []const f64, parameter: Parameter, y: []const f64, lane: usize, lanes: usize) f64`
//! - `pub fn stepOf(circuit: *const Circuit, named: []const Named, parameter: Parameter) CardError!f64`
//! - `pub fn faultOf(gpa: Allocator, circuit: *const Circuit, named: []const Named) Allocator.Error!?Fault`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const assembly = @import("assembly");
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

/// The point a derivative is taken at, one lane of it, and what evaluates there.
pub const At = struct {
    /// Whatever its cells hold is overwritten; its limiting batches have been
    /// evaluated at `x` or seeded with it.
    stage: *assembly.Stage,
    /// The unknowns, and ground's zero after them.
    x: []const f64,
    pool: *exec.Pool,
    width: exec.Width,
    site: assembly.Site,
};

/// A circuit that shares everything with another but one batch's card, and
/// one instance field, which a stage holds, not the circuit.
pub const Changed = struct {
    circuit: Circuit,
    original: *const Circuit,
    layout: assembly.Layout,
    named: []const Named,
    batches: []Batch,
    /// The part of the batch whose card is moved.
    part: core.circuit.Part = undefined,
    /// Room for the largest card.
    words: []f64,
    /// Room for what the largest batch stages.
    cells: []f64,

    /// The circuit as it is, with room to move any parameter of it. Caller
    /// must `deinit` it with `gpa`, and never the circuit inside it.
    pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, named: []const Named) Allocator.Error!Changed {
        const words = try roomOf(gpa, circuit);
        errdefer gpa.free(words);
        var staged: usize = 0;
        for (circuit.batches, layout.staged) |batch, stages| staged = @max(staged, stages.outputs.len * batch.instance_count);
        const cells = try gpa.alloc(f64, staged);
        errdefer gpa.free(cells);
        const batches = try gpa.dupe(Batch, circuit.batches);
        var changed: Changed = .{ .circuit = circuit.*, .original = circuit, .layout = layout, .named = named, .batches = batches, .words = words, .cells = cells };
        changed.circuit.batches = batches;
        return changed;
    }

    /// Frees what `init` allocated, with the same `gpa`.
    pub fn deinit(changed: *Changed, gpa: Allocator) void {
        gpa.free(changed.batches);
        gpa.free(changed.words);
        gpa.free(changed.cells);
        changed.* = undefined;
    }

    /// Moves `parameter`, and nothing else, by `by` from its value: on the
    /// circuit for a card's, on every lane of `stage` for an instance's.
    /// `restore` it before another is moved.
    /// Asserts a device's parameter that `faultOf` found no fault in.
    pub fn move(changed: *Changed, stage: *assembly.Stage, parameter: Parameter, by: f64) void {
        const given = changed.original.batches[parameter.batch];
        switch (parameter.kind) {
            .instance_field => changed.setField(stage, parameter, given.field(@intCast(parameter.field))[parameter.row] + by),
            .card_field => {
                const card = changed.words[0..given.card.len];
                @memcpy(card, given.card);
                card[parameter.field] += by;
                changed.give(parameter.batch, card);
            },
            .named => changed.give(parameter.batch, movedCard(given, changed.words, changed.named[parameter.row].name, by) catch unreachable),
            .source, .resistor, .grounded_capacitor, .coupling_capacitor => unreachable, // these are exact
        }
    }

    /// Undoes `move` of `parameter` on the same stage.
    pub fn restore(changed: *Changed, stage: *assembly.Stage, parameter: Parameter) void {
        const given = changed.original.batches[parameter.batch];
        if (parameter.kind == .instance_field) return changed.setField(stage, parameter, given.field(@intCast(parameter.field))[parameter.row]);
        changed.batches[parameter.batch] = given;
    }

    /// The devices of its batch `parameter` is of: first, and one past the last.
    pub fn instances(changed: Changed, parameter: Parameter) [2]u32 {
        const one = switch (parameter.kind) {
            .instance_field => parameter.row,
            .named => changed.named[parameter.row].instance,
            else => null,
        } orelse return .{ 0, changed.original.batches[parameter.batch].instance_count };
        return .{ one, one + 1 };
    }

    /// What `parameter`'s devices stage at `at`, by the parameter: the
    /// five-point difference of every output with nothing else moved, output by
    /// output, a device each. It lasts until the next.
    pub fn difference(changed: *Changed, at: At, parameter: Parameter) []const f64 {
        assert(at.stage.lane_count == 1);
        const step = stepOf(changed.original, changed.named, parameter) catch unreachable;
        const first, const end = changed.instances(parameter);
        const outputs = changed.layout.staged[parameter.batch].outputs.len;
        const differences = changed.cells[0 .. outputs * (end - first)];
        @memset(differences, 0);
        for (offsets, weights) |offset, weight| {
            changed.move(at.stage, parameter, offset * step);
            assembly.linearizeInstances(&changed.circuit, changed.layout, at.stage, at.x, parameter.batch, first, end, at.pool, at.width, at.site);
            for (0..outputs) |output| {
                const staged = at.stage.cells[changed.layout.cell(.from(parameter.batch), @intCast(output), first)..][0 .. end - first];
                for (differences[output * (end - first) ..][0 .. end - first], staged) |*sum, cell| sum.* += weight / step * cell;
            }
        }
        changed.restore(at.stage, parameter);
        return differences;
    }

    /// `y . df/dp`, from `differences` of `parameter`: `y` is lane `lane` of a
    /// plane of `lanes`, one value per unknown.
    pub fn slopeAlong(changed: Changed, differences: []const f64, parameter: Parameter, y: []const f64, lane: usize, lanes: usize) f64 {
        assert(y.len == changed.original.unknown_count * lanes);
        const batch = changed.original.batches[parameter.batch];
        const record = device.layoutOf(device.kindOf(batch));
        const first, const end = changed.instances(parameter);
        var sum: f64 = 0;
        for (changed.layout.staged[parameter.batch].outputs, 0..) |output, index| {
            if (output.plane != .f) continue;
            const currents = differences[index * (end - first) ..][0 .. end - first];
            var buffer: [assembly.places_max]assembly.Place = undefined;
            for (assembly.placesOf(record, output, &buffer)) |place| for (currents, first..) |current, instance| {
                const row = batch.unknownOf(place.row, @intCast(instance));
                if (row == .none) continue; // ground's
                sum += (if (place.minus) -current else current) * y[core.lanes.laneIndex(row.index(), lane, lanes)];
            };
        }
        return sum;
    }

    /// Has batch `batch`, which has one card, read `card` in its place. `changed` must not move before `restore`.
    fn give(changed: *Changed, batch: u32, card: []const f64) void {
        const own = &changed.batches[batch];
        assert(own.parts.len == 1);
        changed.part = own.parts[0];
        changed.part.card = card;
        own.card = card;
        own.parts = (&changed.part)[0..1];
    }

    fn setField(changed: Changed, stage: *assembly.Stage, parameter: Parameter, value: f64) void {
        for (0..stage.lane_count) |lane| {
            stage.setField(changed.layout.offsets[parameter.batch], @intCast(parameter.field), core.lanes.laneIndex(parameter.row, lane, stage.lane_count), value);
        }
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
    const words = try roomOf(gpa, circuit);
    defer gpa.free(words);
    for (named) |one| if (whyNot(circuit, words, one)) |why| return .{ .batch = one.batch, .name = one.name, .why = why };
    return null;
}

// ---- private ----

/// Room for the largest card of `circuit`.
fn roomOf(gpa: Allocator, circuit: *const Circuit) Allocator.Error![]f64 {
    var room: usize = 0;
    for (circuit.batches) |batch| room = @max(room, batch.card.len);
    return gpa.alloc(f64, room);
}

/// The card of `batch` with parameter `name` moved by `by`, in `words`.
fn movedCard(batch: Batch, words: []f64, name: []const u8, by: f64) CardError![]f64 {
    const card = words[0..batch.card.len];
    @memcpy(card, batch.card);
    try device.changeCard(batch, card, name, try device.parameterOf(batch, name) + by);
    return card;
}

fn whyNot(circuit: *const Circuit, words: []f64, one: Named) ?Why {
    if (one.batch >= circuit.batches.len) return .no_such_batch;
    const batch = circuit.batches[one.batch];
    if (device.productionOf(device.kindOf(batch)) == null) return .hand_written;
    if (one.instance) |instance| if (instance >= batch.instance_count) return .no_such_device;
    const value = device.parameterOf(batch, one.name) catch |refused| return reasonOf(refused);
    if (one.step) |step| {
        if (!(step > 0 and std.math.isFinite(step))) return .zero;
    } else if (value == 0) return .zero;
    const same = movedCard(batch, words, one.name, 0) catch |refused| return reasonOf(refused);
    if (!device.sameCard(batch, same)) return .not_given;
    const step = stepOf(circuit, &.{one}, .{ .kind = .named, .batch = one.batch }) catch |refused| return reasonOf(refused);
    for (offsets) |offset| _ = movedCard(batch, words, one.name, offset * step) catch |refused| return reasonOf(refused);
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
