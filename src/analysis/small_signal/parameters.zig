//! The parameters of a circuit and the derivatives the core has of them: a
//! circuit in; its parameters in a fixed order, which of them have a
//! derivative, their names, and for those that do, the derivative of the
//! residual `df/dp` at a point and the derivative of the admittance
//! `dY/dp` applied to a phasor out. The linear elements' values have exact
//! derivatives, written from their stamps (the technique's): a voltage
//! source's value, a linear resistor's resistance, a linear capacitor's
//! capacitance. A device's have no derivative of their own (the contract
//! declares none): the caller takes them from the device evaluated with the
//! field moved (`changed.zig`, DECISIONS SN1). Every field of a hand-written
//! model is listed; a production model's card holds hundreds of parameters,
//! so those asked for are, by name (`Named`).
//! Cites: circuit-sim-by-hand `analyses/05-noise-and-sensitivity-adjoint.md`
//! section 3 ("Each device supplies df/dp for its own parameters";
//! hand-coded models often lack it); Nagel 1975 eq. 3.28 (the MNA stamps
//! differentiated here).
//!
//! Contents:
//! - `pub const Kind = enum(u8)`: what a parameter is.
//! - `pub const Parameter = struct`: one parameter.
//!     - `pub fn exact(parameter: Parameter) bool`
//! - `pub const Named = struct`: a production model's parameter asked for.
//! - `pub fn exactCount(circuit: *const Circuit) u32`
//! - `pub fn count(circuit: *const Circuit, named: []const Named) u32`
//! - `pub fn at(circuit: *const Circuit, named: []const Named, index: u32) Parameter`
//! - `pub fn name(arena: Allocator, circuit: *const Circuit, named: []const Named, parameter: Parameter) Allocator.Error![]const u8`
//! - `pub fn slopeAlong(circuit: *const Circuit, parameter: Parameter, x: []const f64, y: []const f64, held: ?[]const f64) f64`
//! - `pub fn residualSlope(circuit: *const Circuit, parameter: Parameter, x: []const f64, out: []f64) void`
//! - `pub fn admittanceSlope(circuit: *const Circuit, parameter: Parameter, omega: f64, x: [2][]const f64, out: [2][]f64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;

/// What a parameter is, in the order `at` lists them.
pub const Kind = enum(u8) {
    /// A voltage source's value, in volts.
    source,
    /// A linear resistor's resistance, in ohms.
    resistor,
    /// A grounded linear capacitor's capacitance, in farads.
    grounded_capacitor,
    /// A linear capacitor between two nodes, in farads.
    coupling_capacitor,
    /// An instance field of a device, in its model's units.
    instance_field,
    /// A card field of a hand-written batch, in its model's units.
    card_field,
    /// A production model's parameter, by name: `row` of the list asked for.
    named,
};

/// One parameter: `row` of its linear table, or field `field` of batch
/// `batch` (of instance `row` for an instance field).
pub const Parameter = struct {
    kind: Kind,
    row: u32 = 0,
    batch: u32 = 0,
    field: u16 = 0,

    /// Whether the core writes the derivative of the residual by it: the
    /// linear elements' values, and no device's.
    pub fn exact(parameter: Parameter) bool {
        return switch (parameter.kind) {
            .source, .resistor, .grounded_capacitor, .coupling_capacitor => true,
            .instance_field, .card_field, .named => false,
        };
    }
};

/// A parameter of a production model's card: the derivative is by its value
/// on every device of batch `batch`, or on `instance` alone. A batch is one
/// card, geometry with it, so `w` or `vth0` of one device or of all alike.
pub const Named = struct {
    batch: u32,
    /// Any case, as the model file has it.
    name: []const u8,
    instance: ?u32 = null,
    /// How far the difference moves it, in its unit; null for a ten
    /// thousandth of its value. One that is zero has no size of its own and
    /// needs this.
    step: ?f64 = null,
};

/// What a resistor's or a capacitor's value moves: a current, or a charge, out of row `a` into row `b`.
const Stamp = struct { a: NodeId, b: NodeId, moved: f64 };

/// How many of `circuit`'s parameters have an exact derivative: the linear
/// tables' values. They are the first of `at`'s order.
pub fn exactCount(circuit: *const Circuit) u32 {
    return @intCast(circuit.voltage_sources.volts.len + circuit.resistors.siemens.len +
        circuit.grounded_capacitors.farads.len + circuit.coupling_capacitors.farads.len);
}

/// How many parameters are listed: every linear element's value, every
/// instance and card field of the hand-written models, and the `named`.
pub fn count(circuit: *const Circuit, named: []const Named) u32 {
    var total = exactCount(circuit) + @as(u32, @intCast(named.len));
    for (circuit.batches) |batch| if (isHandWritten(batch)) {
        total += @as(u32, batch.field_count) * batch.instance_count + @as(u32, @intCast(batch.card.len));
    };
    return total;
}

/// Parameter `index`: the sources, the resistors, the grounded and the
/// coupling capacitors in table order, then batch by hand-written batch each
/// instance field (field-major) and each card field, then the `named`.
/// Asserts that the parameter exists.
pub fn at(circuit: *const Circuit, named: []const Named, index: u32) Parameter {
    assert(index < count(circuit, named));
    const tables = [_]struct { kind: Kind, len: usize }{
        .{ .kind = .source, .len = circuit.voltage_sources.volts.len },
        .{ .kind = .resistor, .len = circuit.resistors.siemens.len },
        .{ .kind = .grounded_capacitor, .len = circuit.grounded_capacitors.farads.len },
        .{ .kind = .coupling_capacitor, .len = circuit.coupling_capacitors.farads.len },
    };
    var rest = index;
    for (tables) |table| {
        if (rest < table.len) return .{ .kind = table.kind, .row = rest };
        rest -= @intCast(table.len);
    }
    for (circuit.batches, 0..) |batch, batch_index| {
        if (!isHandWritten(batch)) continue;
        const fields = @as(u32, batch.field_count) * batch.instance_count;
        if (rest < fields) return .{ .kind = .instance_field, .batch = @intCast(batch_index), .field = @intCast(rest / batch.instance_count), .row = rest % batch.instance_count };
        rest -= fields;
        if (rest < batch.card.len) return .{ .kind = .card_field, .batch = @intCast(batch_index), .field = @intCast(rest) };
        rest -= @intCast(batch.card.len);
    }
    return .{ .kind = .named, .row = rest, .batch = named[rest].batch };
}

/// A name for `parameter`: `v<k>`, `r<k>`, `c<k>` (grounded) and `cc<k>`
/// (coupling) for the linear tables' rows; `<model>.<batch>.<instance>.<field>`
/// and `<model>.<batch>.<field>` for a device's fields, a kernel's under its
/// model's name. Allocated from `arena`.
pub fn name(arena: Allocator, circuit: *const Circuit, named: []const Named, parameter: Parameter) Allocator.Error![]const u8 {
    return switch (parameter.kind) {
        .source => std.fmt.allocPrint(arena, "v{d}", .{parameter.row}),
        .resistor => std.fmt.allocPrint(arena, "r{d}", .{parameter.row}),
        .grounded_capacitor => std.fmt.allocPrint(arena, "c{d}", .{parameter.row}),
        .coupling_capacitor => std.fmt.allocPrint(arena, "cc{d}", .{parameter.row}),
        .instance_field, .card_field => {
            const kind = device.kindOf(circuit.batches[parameter.batch]);
            if (parameter.kind == .instance_field) {
                const field = device.layoutOf(kind).field_names[parameter.field];
                return std.fmt.allocPrint(arena, "{s}.{d}.{d}.{s}", .{ device.nameOf(kind), parameter.batch, parameter.row, std.mem.span(field) });
            }
            switch (device.handWrittenOf(kind).?) {
                inline else => |model| {
                    const fields = @typeInfo(device.Device(model).Model).@"struct".field_names;
                    // A model with an empty card (the cubic conductance) has no card field to name.
                    if (fields.len == 0) unreachable else return std.fmt.allocPrint(arena, "{s}.{d}.{s}", .{ device.nameOf(kind), parameter.batch, fields[parameter.field] });
                },
            }
        },
        .named => {
            const one = named[parameter.row];
            // A row refused for naming no batch of the circuit still names its columns.
            if (one.batch >= circuit.batches.len) return std.fmt.allocPrint(arena, "{d}.{s}", .{ one.batch, one.name });
            const model = device.nameOf(device.modelOfKernel(device.kindOf(circuit.batches[one.batch])));
            if (one.instance) |instance| return std.fmt.allocPrint(arena, "{s}.{d}.{d}.{s}", .{ model, one.batch, instance, one.name });
            return std.fmt.allocPrint(arena, "{s}.{d}.{s}", .{ model, one.batch, one.name });
        },
    };
}

/// `y . df/dp` at the point `x`, one value per unknown in each, read at the
/// parameter's own rows alone, with the bits of the product over all of them.
/// A capacitor has a charge and no current: `held . dq/dp`, zero without a
/// `held`. Asserts an exact parameter.
pub fn slopeAlong(circuit: *const Circuit, parameter: Parameter, x: []const f64, y: []const f64, held: ?[]const f64) f64 {
    assert(parameter.exact());
    assert(x.len == circuit.unknown_count);
    assert(y.len == x.len);
    const plane = switch (parameter.kind) {
        .source => return 0 - y[circuit.voltage_sources.first_branch.index() + parameter.row],
        .resistor => y,
        .grounded_capacitor, .coupling_capacitor => held orelse return 0,
        .instance_field, .card_field, .named => unreachable,
    };
    const stamp = stampOf(circuit, parameter, x);
    // A sum begins at zero, and so has zero's sign where nothing moves.
    return 0 + voltageOf(plane, stamp.a) * stamp.moved - voltageOf(plane, stamp.b) * stamp.moved;
}

/// Writes `df/dp` at the point `x` (one value per unknown) into `out`, zero
/// on every row the parameter does not touch. A source's value enters its
/// branch row as `-V`; a resistor's current `(v_a - v_b) / R` its two node
/// rows; a capacitor moves no static current.
/// Asserts an exact parameter and planes of the circuit's unknowns.
pub fn residualSlope(circuit: *const Circuit, parameter: Parameter, x: []const f64, out: []f64) void {
    assert(parameter.exact());
    assert(x.len == circuit.unknown_count);
    assert(out.len == x.len);
    @memset(out, 0);
    switch (parameter.kind) {
        .source => out[circuit.voltage_sources.first_branch.index() + parameter.row] = -1,
        .resistor => {
            const stamp = stampOf(circuit, parameter, x);
            addAcross(out, stamp, stamp.moved);
        },
        .grounded_capacitor, .coupling_capacitor => {},
        .instance_field, .card_field, .named => unreachable,
    }
}

/// Writes `(dG/dp + j w dC/dp) X` into `out` (real and imaginary parts),
/// the admittance's own derivative by `parameter` applied to the phasor
/// `X`, at angular frequency `omega`: what a parameter moves in `Y` without
/// moving the operating point. A source's value is in no admittance.
/// Asserts an exact parameter and planes of the circuit's unknowns.
pub fn admittanceSlope(circuit: *const Circuit, parameter: Parameter, omega: f64, x: [2][]const f64, out: [2][]f64) void {
    assert(parameter.exact());
    for (x, out) |part, slope| {
        assert(part.len == circuit.unknown_count);
        assert(slope.len == part.len);
        @memset(slope, 0);
    }
    if (parameter.kind == .source) return;
    const re = stampOf(circuit, parameter, x[0]);
    const im = stampOf(circuit, parameter, x[1]);
    if (parameter.kind == .resistor) {
        addAcross(out[0], re, re.moved);
        addAcross(out[1], im, im.moved);
    } else {
        // j w (X_a - X_b) on row a, its negative on row b.
        addAcross(out[0], im, -omega * im.moved);
        addAcross(out[1], re, omega * re.moved);
    }
}

// ---- private ----

/// Whether `batch`'s fields and card are a hand-written model's, by position.
fn isHandWritten(batch: core.circuit.Batch) bool {
    return device.handWrittenOf(device.kindOf(batch)) != null;
}

/// The stamp of a resistor or a capacitor at the volts `x`.
fn stampOf(circuit: *const Circuit, parameter: Parameter, x: []const f64) Stamp {
    const row = parameter.row;
    const a, const b = switch (parameter.kind) {
        .resistor => .{ circuit.resistors.a[row], circuit.resistors.b[row] },
        .grounded_capacitor => .{ circuit.grounded_capacitors.node[row], core.circuit.ground },
        .coupling_capacitor => .{ circuit.coupling_capacitors.a[row], circuit.coupling_capacitors.b[row] },
        .source, .instance_field, .card_field, .named => unreachable,
    };
    const drop = voltageOf(x, a) - voltageOf(x, b);
    if (parameter.kind != .resistor) return .{ .a = a, .b = b, .moved = drop };
    // d((v_a - v_b) G) / dR with G = 1 / R: -(v_a - v_b) G^2.
    const siemens = circuit.resistors.siemens[row];
    return .{ .a = a, .b = b, .moved = -drop * siemens * siemens };
}

/// Node `node`'s entry of a plane of unknowns; zero for ground.
fn voltageOf(x: []const f64, node: NodeId) f64 {
    return if (node == core.circuit.ground) 0 else x[node.index()];
}

/// Adds `value` to row `a` of `out` and takes it from row `b`; nothing for ground.
fn addAcross(out: []f64, stamp: Stamp, value: f64) void {
    if (stamp.a != core.circuit.ground) out[stamp.a.index()] += value;
    if (stamp.b != core.circuit.ground) out[stamp.b.index()] -= value;
}

// ---- tests ----

test "parameters are listed in table order, devices last, and only the linear elements' are exact" {
    // Oracle: a circuit drawn by hand: one source, two resistors, one grounded
    // capacitor and one RT device (one instance field, three card fields).
    const gpa = std.testing.allocator;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 2, .voltage_sources = 1, .resistors = 2, .capacitors = 1, .batches = 1 });
    errdefer b.deinit();
    const n1 = b.node("a");
    const n2 = b.node("b");
    b.voltageSource(n1, core.circuit.ground, 1);
    b.resistor(n1, n2, 1e3);
    b.resistor(n2, core.circuit.ground, 2e3);
    b.capacitor(n2, core.circuit.ground, 1e-9);
    (try device.card(&b, .rt, .{}, 1)).instance(&b, .{ n2, core.circuit.ground }, .{ .r0 = 5e3 });
    var circuit = try b.finish();
    defer circuit.deinit();
    try std.testing.expectEqual(@as(u32, 1 + 2 + 1 + 1 + 3), count(&circuit, &.{}));
    const kinds = [_]Kind{ .source, .resistor, .resistor, .grounded_capacitor, .instance_field, .card_field, .card_field, .card_field };
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    for (kinds, 0..) |kind, index| {
        const parameter = at(&circuit, &.{}, @intCast(index));
        try std.testing.expectEqual(kind, parameter.kind);
        try std.testing.expectEqual(kind != .instance_field and kind != .card_field, parameter.exact());
    }
    try std.testing.expectEqualStrings("rt.0.0.r0", try name(arena_state.allocator(), &circuit, &.{}, at(&circuit, &.{}, 4)));
    try std.testing.expectEqualStrings("rt.0.tc1", try name(arena_state.allocator(), &circuit, &.{}, at(&circuit, &.{}, 5)));
    // d f / d R of r0 (1 kOhm from a = 2 V to b = 0.5 V): -(1.5) / 1e6 on a, +1.5e-6 on b.
    var slope: [3]f64 = undefined;
    residualSlope(&circuit, at(&circuit, &.{}, 1), &.{ 2, 0.5, 0 }, &slope);
    try std.testing.expectApproxEqRel(@as(f64, -1.5e-6), slope[0], 1e-15);
    try std.testing.expectApproxEqRel(@as(f64, 1.5e-6), slope[1], 1e-15);
}
