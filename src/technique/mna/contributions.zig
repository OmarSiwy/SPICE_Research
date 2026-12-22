//! Every contribution of a circuit to one plane of the charge/flux system,
//! as rows, columns and what stamps them: a circuit and its device layout
//! in; the devices' staged cells, place by place, and the linear elements'
//! values out, in the order every sum of the system keeps.
//! Cites: build brief 4.3; Nagel 1975 eq. 3.28 (the source's incidences).
//!
//! Contents:
//! - `pub const none`: a contribution to ground.
//! - `pub const Kind = enum(u8)`: the value plane a contribution belongs to.
//! - `pub const Contributions = struct`: the contributions of one plane, one array per field.
//!     - `pub const empty`, `pub fn deinit(list: *Contributions, gpa: Allocator) void`
//! - `pub fn of(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, comptime plane: contract.Plane) Allocator.Error!Contributions`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const assembly = @import("assembly");
const contract = device.contract;
const Circuit = core.circuit.Circuit;
const UnknownId = core.UnknownId;
const Term = device.staging.Term;

/// A slot or row index that names nothing: a contribution to ground.
pub const none = std.math.maxInt(u32);

/// Which value plane a contribution belongs to.
pub const Kind = enum(u8) { step, iteration, linear };

/// The contributions of one plane, one array per field. Device
/// contributions name a staging cell; linear ones carry their value.
pub const Contributions = struct {
    rows: []UnknownId,
    columns: []UnknownId,
    kinds: []Kind,
    terms: []Term,
    values: []f64,

    /// No contribution.
    pub const empty: Contributions = .{ .rows = &.{}, .columns = &.{}, .kinds = &.{}, .terms = &.{}, .values = &.{} };

    /// Frees the arrays with the `gpa` that `of` allocated them from.
    pub fn deinit(list: *Contributions, gpa: Allocator) void {
        gpa.free(list.rows);
        gpa.free(list.columns);
        gpa.free(list.kinds);
        gpa.free(list.terms);
        gpa.free(list.values);
    }
};

/// Every contribution to `plane`: the devices' staged outputs, then, for
/// `G` and `C`, the linear elements' stamps. Rows and columns are unknowns
/// (`none` for ground); the column of `f` is unknown 0.
pub fn of(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, comptime plane: contract.Plane) Allocator.Error!Contributions {
    const count = devices(circuit, layout, plane, null) + linear(circuit, plane, null, 0);
    var made: Contributions = undefined;
    made.rows = try gpa.alloc(UnknownId, count);
    errdefer gpa.free(made.rows);
    made.columns = try gpa.alloc(UnknownId, count);
    errdefer gpa.free(made.columns);
    made.kinds = try gpa.alloc(Kind, count);
    errdefer gpa.free(made.kinds);
    made.terms = try gpa.alloc(Term, count);
    errdefer gpa.free(made.terms);
    made.values = try gpa.alloc(f64, count);
    errdefer gpa.free(made.values);
    const from_devices = devices(circuit, layout, plane, &made);
    const written = linear(circuit, plane, &made, from_devices);
    assert(from_devices + written == count);
    return made;
}

comptime {
    assert(@backingInt(Kind.step) == 0);
    assert(@backingInt(Kind.iteration) == 1);
}

// ---- private ----

/// Writes (or, with no list, counts) the device contributions to `plane`:
/// batch by batch, output by output, instance by instance, each output at
/// every place it enters (`assembly.placesOf`). Counting takes an output's places
/// times its instances, with no walk of them.
fn devices(circuit: *const Circuit, layout: assembly.Layout, comptime plane: contract.Plane, list: ?*Contributions) u32 {
    var next: u32 = 0;
    const wanted: device.abi.Plane = @fromBackingInt(@backingInt(plane));
    for (circuit.batches, 0..) |batch, batch_index| {
        const record = device.layoutOf(device.kindOf(batch));
        const kind_of: Kind = if (batch.plane == .step_size) .step else .iteration;
        for (layout.staged[batch_index].outputs, 0..) |output, index| {
            if (output.plane != wanted) continue;
            var buffer: [assembly.places_max]assembly.Place = undefined;
            const places = assembly.placesOf(record, output, &buffer);
            const out = list orelse {
                next += @as(u32, @intCast(places.len)) * batch.instance_count;
                continue;
            };
            for (0..batch.instance_count) |at| {
                const instance: u32 = @intCast(at);
                const cell = layout.cell(.from(batch_index), @intCast(index), instance);
                for (places) |place| {
                    out.rows[next] = batch.unknownOf(place.row, instance);
                    out.columns[next] = if (place.column) |column| batch.unknownOf(column, instance) else .from(0);
                    out.kinds[next] = kind_of;
                    out.terms[next] = .{ .cell = @intCast(cell), .negate = place.minus };
                    out.values[next] = 0;
                    next += 1;
                }
            }
        }
    }
    return next;
}

/// Writes (or counts) the linear elements' stamps from position `first`:
/// for `G`, each voltage source's incidences (plus and minus rows take the
/// branch current, the branch row reads the two node voltages) and each
/// resistor's conductance; for `C`, each capacitor. Returns how many.
fn linear(circuit: *const Circuit, comptime plane: contract.Plane, list: ?*Contributions, first: u32) u32 {
    var next = first;
    const Writer = struct {
        fn stamp(out: ?*Contributions, at: *u32, row: core.circuit.NodeId, column: UnknownId, value: f64) void {
            stampUnknowns(out, at, Circuit.unknownOf(row), column, value);
        }
        fn stampUnknowns(out: ?*Contributions, at: *u32, row: UnknownId, column: UnknownId, value: f64) void {
            if (out) |o| {
                o.rows[at.*] = row;
                o.columns[at.*] = column;
                o.kinds[at.*] = .linear;
                o.terms[at.*] = .{ .cell = 0 };
                o.values[at.*] = value;
            }
            at.* += 1;
        }
        fn conductance(out: ?*Contributions, at: *u32, a: core.circuit.NodeId, b: core.circuit.NodeId, value: f64) void {
            stamp(out, at, a, Circuit.unknownOf(a), value);
            stamp(out, at, a, Circuit.unknownOf(b), -value);
            stamp(out, at, b, Circuit.unknownOf(a), -value);
            stamp(out, at, b, Circuit.unknownOf(b), value);
        }
    };
    switch (plane) {
        .g => {
            const sources = circuit.voltage_sources;
            for (sources.plus, sources.minus, 0..) |plus, minus, k| {
                const branch: UnknownId = .from(sources.first_branch.index() + k);
                Writer.stamp(list, &next, plus, branch, 1);
                Writer.stamp(list, &next, minus, branch, -1);
                Writer.stampUnknowns(list, &next, branch, Circuit.unknownOf(plus), 1);
                Writer.stampUnknowns(list, &next, branch, Circuit.unknownOf(minus), -1);
            }
            const resistors = circuit.resistors;
            for (resistors.a, resistors.b, resistors.siemens) |a, b, siemens| Writer.conductance(list, &next, a, b, siemens);
        },
        .c => {
            const grounded = circuit.grounded_capacitors;
            for (grounded.node, grounded.farads) |node, farads| Writer.stamp(list, &next, node, Circuit.unknownOf(node), farads);
            const coupling = circuit.coupling_capacitors;
            for (coupling.a, coupling.b, coupling.farads) |a, b, farads| Writer.conductance(list, &next, a, b, farads);
        },
        .f, .q => {},
    }
    return next - first;
}
