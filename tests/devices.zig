//! Suite: the five models through their evaluation kernel bodies. A device
//! kind, a card and input columns in; the claims of the contract checked
//! out, for every hand-written kind at once: derivatives against a
//! finite difference, the residual-only mode against the full one, every
//! width against width 1, lanes that do not leak, the staged output order,
//! and the values against the research collection; each GPU entry against
//! the host is `tests/gpu_oracle.zig`'s. Three mock
//! devices take the contract's paths no hand-written model takes: a `ddx`
//! read in `eval`, a device's own `evalQ` and `residual`, and `State` with
//! its `accept`.
//! Cites: build brief 4.10 (the oracle table); circuit-sim-by-hand
//! `00-shared-example.md` sections 2 and 4, through `fixtures/devices.zon`.
//!
//! Contents: tests, and three mock devices only they use, each a device
//! namespace under the contract:
//! - `Sloped`: `pub const name`, `Unknown`, `terminal_count`, `Model`, `Instance`,
//!   `jac_rows`, `jac_pattern`, `ddx_reads`, and `pub inline fn eval`.
//! - `Fused`: the same without `ddx_reads`, with `q_pattern`, `q_stamps`, and
//!   `pub inline fn eval`, `q`, `evalQ`, `residual`.
//! - `Latched`: the same as `Sloped` without `ddx_reads`, with `State`, and
//!   `pub inline fn eval`, `accept`.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const kernel = @import("kernel");
const contract = device.contract;
const Evaluate = kernel.evaluate.Evaluate;
const Lanes = core.lanes.Lanes;
/// `fixtures/devices.zon`, written by `fixtures/generate.py`.
const fixture: Fixture = @import("fixtures/devices.zon");

/// The five hand-written models: the production models have their own suite (`tests/models.zig`).
const kinds = std.enums.values(device.HandWritten);
const wide_widths = [_]usize{ 2, 4, 8 };

/// One reference evaluation: a card, the kernel's input columns and its
/// `linearize` outputs, each in the kernel's own order, and the noise densities.
const Case = struct {
    kind: device.Kind,
    label: []const u8,
    card: []const f64,
    inputs: []const f64,
    outputs: []const f64,
    noise: []const f64,
};

/// The shape of `fixtures/devices.zon`.
const Fixture = struct {
    source: []const u8,
    models_sha256: []const u8,
    cases: []const Case,
    circuit: struct { x: [4]f64, f: [4]f64, q: [4]f64, g: [16]f64, c: [16]f64 },
};

/// A diode whose current adds a fraction of its own slope, read with
/// `ddxAt` as Verilog-A `ddx` reads it: a value that needs a derivative
/// lane in every family, the residual-only one included.
const Sloped = struct {
    pub const name = "sloped";
    pub const Unknown = enum(u8) { p, n };
    pub const terminal_count = 2;
    pub const Model = extern struct { fraction: f64 = 0.25 };
    pub const Instance = extern struct { is: f64 = 1e-3 };
    pub const jac_rows = both;
    pub const jac_pattern = [_]contract.Mask{ both, both };
    pub const ddx_reads = contract.mask(Unknown, .{.p});

    const both = contract.mask(Unknown, .{ .p, .n });

    pub inline fn eval(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S) {
        const v = contract.probes(@This(), S, x);
        const junction = v.p.sub(v.n).exp().mul(S.lift(instance.is));
        const current = junction.add(S.lift(junction.ddxAt(0)).scale(model.fraction));
        return contract.rows(@This(), S, .{ .p = current, .n = current.neg() });
    }

    comptime {
        contract.validate(@This());
    }
};

/// A conductance scaled by its committed state, and an `accept` that holds
/// the branch voltage: the smallest device with `State`, for the kernels
/// that read and update it.
const Latched = struct {
    pub const name = "latched";
    pub const Unknown = enum(u8) { p, n };
    pub const terminal_count = 2;
    pub const Model = extern struct { scale: f64 = 2 };
    pub const Instance = extern struct { g: f64 = 1 };
    pub const State = extern struct { held: f64 = 0.5 };
    pub const jac_rows = both;
    pub const jac_pattern = [_]contract.Mask{ both, both };

    const both = contract.mask(Unknown, .{ .p, .n });

    pub inline fn eval(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V), state: contract.Lanes(State, S.V)) contract.Rows(@This(), S) {
        const v = contract.probes(@This(), S, x);
        const current = v.p.sub(v.n).mul(S.lift(instance.g * state.held)).scale(model.scale);
        return contract.rows(@This(), S, .{ .p = current, .n = current.neg() });
    }

    pub inline fn accept(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V), state: contract.Lanes(State, S.V)) contract.Lanes(State, S.V) {
        _ = model;
        _ = instance;
        _ = state;
        return .{ .held = x[0] - x[1] };
    }

    comptime {
        contract.validate(@This());
    }
};

/// A nonlinear capacitor beside a conductance that declares its own fused
/// `evalQ` and its own `residual` on plain lane values, as a generated
/// device with sliced bodies would.
const Fused = struct {
    pub const name = "fused";
    pub const Unknown = enum(u8) { p, n };
    pub const terminal_count = 2;
    pub const Model = extern struct { a: f64 = 0.1 };
    pub const Instance = extern struct { g: f64 = 1e-3, c0: f64 = 1e-9 };
    pub const jac_rows = both;
    pub const jac_pattern = [_]contract.Mask{ both, both };
    pub const q_pattern = [_]contract.Mask{both};
    pub const q_stamps = [_]contract.QStamp(Unknown){
        .{ .site = 0, .row = .p, .sign = .plus },
        .{ .site = 0, .row = .n, .sign = .minus },
    };

    const both = contract.mask(Unknown, .{ .p, .n });

    pub inline fn eval(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S) {
        return evalQ(S, x, model, instance).f;
    }

    pub inline fn q(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Sites(@This(), S) {
        return evalQ(S, x, model, instance).q;
    }

    pub inline fn evalQ(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.EvalQ(@This(), S) {
        const v = contract.probes(@This(), S, x);
        const voltage = v.p.sub(v.n);
        const current = voltage.mul(S.lift(instance.g));
        const charge = voltage.add(voltage.mul(voltage).scale(0.5 * model.a)).mul(S.lift(instance.c0));
        return .{
            .f = contract.rows(@This(), S, .{ .p = current, .n = current.neg() }),
            .q = contract.sites(@This(), S, .{charge}),
        };
    }

    /// The expressions of `evalQ`, in its order, on plain lane values.
    pub inline fn residual(comptime F: type, x: [2]F.V, model: Model, instance: contract.Lanes(Instance, F.V)) contract.Residual(@This(), F) {
        const voltage = x[0] - x[1];
        const current = voltage * instance.g;
        const charge = (voltage + voltage * voltage * F.splat(0.5 * model.a)) * instance.c0;
        return .{ .f = .{ current, -current }, .q = .{charge} };
    }

    comptime {
        contract.validate(@This());
    }
};

// ---- private ----

/// A card with every parameter away from the value that would hide it.
fn card(comptime kind: device.HandWritten) device.Device(kind).Model {
    return switch (kind) {
        .rt => .{ .tc1 = 1e-3, .tnom = 300, .temperature = 345 },
        .cnl => .{ .a = 0.1 },
        .lrs => .{ .temperature = 310 },
        .sql => .{ .vth = 0.5, .lambda = 0.05, .gamma = 0.667, .temperature = 310 },
        .em1 => .{ .bf = 100, .br = 2, .temperature = 310 },
        .cubic => .{},
        .toggle => .{ .threshold = 0.45, .low = 0.1, .high = 1.1, .conductance = 2e-3, .capacitance = 3e-12 },
        .line => .{},
        .nand => .{ .threshold = 0.55, .low = 0.05, .high = 0.95, .conductance = 5e-4, .capacitance = 2e-12 },
    };
}

/// Random inputs of one element of `K`: unknowns in -0.4 to 1.2 (volts or
/// amperes), instance fields within a factor of two of their defaults, and
/// each committed bit of a stateful model 0 or 1.
fn randomInputs(comptime K: type, comptime D: type, random: std.Random) [K.input_count]f64 {
    var in: [K.input_count]f64 = undefined;
    const unknown_count = contract.unknownCount(D);
    for (in[0..unknown_count]) |*value| value.* = random.float(f64) * 1.6 - 0.4;
    const defaults: D.Instance = .{};
    const field_names = @typeInfo(D.Instance).@"struct".field_names;
    inline for (field_names, 0..) |field, index| {
        in[unknown_count + index] = @field(defaults, field) * (0.5 + 1.5 * random.float(f64));
    }
    // Left undefined, a state input read 0xAA bytes in Debug and anything,
    // a NaN among them, in ReleaseFast.
    for (in[unknown_count + field_names.len ..]) |*bit| bit.* = @floatFromInt(random.int(u1));
    return in;
}

/// The index in the `residual` outputs of the value an output of
/// `linearize` in plane `g` or `c` differentiates.
fn valueIndex(comptime D: type, comptime output: contract.Output) usize {
    const wanted: contract.Plane = switch (output.plane) {
        .g => .f,
        .c => .q,
        .f, .q => unreachable,
    };
    for (contract.outputs(D, .residual), 0..) |candidate, index| {
        if (candidate.plane == wanted and candidate.row == output.row) return index;
    }
    unreachable;
}

/// The bit pattern of `value`, with one pattern for every NaN: IEEE 754 leaves a
/// NaN's sign and payload to the order of the operands, which the compiler chooses
/// for each width and CPU.
fn bits(value: f64) u64 {
    return @bitCast(if (std.math.isNan(value)) std.math.nan(f64) else value);
}

test "every model's derivatives match a central finite difference at random voltages" {
    @setEvalBranchQuota(1_000_000);
    // Oracle: (v(x + h) - v(x - h)) / 2h on the residual-only mode, which runs in the family
    // that carries no derivative. Tolerance: the difference's own truncation (1e-5 relative,
    // which covers the jump of the square law's second derivative) plus its rounding floor,
    // taken from the largest value the two evaluations return: a junction current in
    // reverse is a difference of terms that large.
    const F = Lanes(f64, 1);
    const h = 1e-6;
    var prng: std.Random.DefaultPrng = .init(0xd1ff);
    const random = prng.random();
    inline for (kinds) |kind| {
        const D = device.Device(kind);
        const Full = Evaluate(D, .linearize);
        const Values = Evaluate(D, .residual);
        var checked: usize = 0;
        for (0..300) |_| {
            const in = randomInputs(Full, D, random);
            const full = Full.body(F, in, card(kind));
            inline for (Full.outputs, 0..) |output, index| {
                if (output.plane == .f or output.plane == .q) continue;
                var up = in;
                var down = in;
                up[output.column] += h;
                down[output.column] -= h;
                const value = comptime valueIndex(D, output);
                const above = Values.body(F, up, card(kind));
                const below = Values.body(F, down, card(kind));
                const slope = (above[value] - below[value]) / (2 * h);
                var largest: f64 = 0;
                for (above, below) |a, b| largest = @max(largest, @max(@abs(a), @abs(b)));
                const floor = 16 * std.math.floatEps(f64) * largest / h;
                try testing.expectApproxEqAbs(slope, full[index], 1e-5 * @abs(slope) + floor + 1e-300);
                checked += 1;
            }
        }
        try testing.expectEqual(300 * (Full.output_count - Values.output_count), checked);
    }
}

test "the residual-only mode equals the values of the full evaluation, bitwise" {
    @setEvalBranchQuota(1_000_000);
    // Oracle: the full evaluation. Every seventh input is a NaN, an infinity, a zero,
    // a subnormal or a huge value. The two mocks take the derived residual through a
    // `ddx` read and the device's own `residual`.
    const F = Lanes(f64, 1);
    const specials = [_]f64{ std.math.nan(f64), std.math.inf(f64), -std.math.inf(f64), 0.0, -0.0, 4.9e-324, 1e300, -1e300 };
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    const subjects = .{
        .{ device.Device(.rt), card(.rt) },   .{ device.Device(.cnl), card(.cnl) },
        .{ device.Device(.lrs), card(.lrs) }, .{ device.Device(.sql), card(.sql) },
        .{ device.Device(.em1), card(.em1) }, .{ Sloped, Sloped.Model{} },
        .{ Fused, Fused.Model{} },
    };
    inline for (subjects) |subject| {
        const D = subject[0];
        const Full = Evaluate(D, .linearize);
        const Values = Evaluate(D, .residual);
        for (0..500) |round| {
            var in = randomInputs(Full, D, random);
            if (round % 7 == 3) in[round / 7 % in.len] = specials[round / 7 % specials.len];
            const full = Full.body(F, in, subject[1]);
            const values = Values.body(F, in, subject[1]);
            var matched: usize = 0;
            inline for (Full.outputs, 0..) |output, index| {
                if (output.plane == .g or output.plane == .c) continue;
                try testing.expectEqual(bits(full[index]), bits(values[matched]));
                matched += 1;
            }
            try testing.expectEqual(@as(usize, Values.output_count), matched);
        }
    }
}

test "every width equals the width-1 instantiation and no lane leaks, bitwise" {
    @setEvalBranchQuota(1_000_000);
    // Oracle: each lane run alone at width 1. Lane 0 of every second vector is a NaN and
    // lane 1 an infinity, so a leak into a neighbour would change that neighbour's bits.
    var prng: std.Random.DefaultPrng = .init(0x1a9e);
    const random = prng.random();
    inline for (kinds) |kind| inline for (.{ contract.Mode.linearize, contract.Mode.residual }) |mode| {
        const D = device.Device(kind);
        const K = Evaluate(D, mode);
        inline for (wide_widths) |W| for (0..100) |round| {
            var scalar: [W][K.input_count]f64 = undefined;
            for (&scalar) |*in| in.* = randomInputs(K, D, random);
            if (round % 2 == 1) {
                scalar[0][round % K.input_count] = std.math.nan(f64);
                scalar[1][(round / 2) % K.input_count] = std.math.inf(f64);
            }
            var wide: [K.input_count]@Vector(W, f64) = undefined;
            for (&wide, 0..) |*column, input| {
                var lanes: [W]f64 = undefined;
                for (&lanes, scalar) |*value, in| value.* = in[input];
                column.* = lanes;
            }
            const out = K.body(Lanes(f64, W), wide, card(kind));
            for (0..W) |lane| {
                const alone = K.body(Lanes(f64, 1), scalar[lane], card(kind));
                for (alone, out) |expected, column| {
                    try testing.expectEqual(bits(expected), bits(@as([W]f64, column)[lane]));
                }
            }
        };
    };
}

test "outputs are staged f, g, q, c with rows, sites and columns ascending" {
    // Oracle: the lists worked by hand from each model's declared patterns.
    const Output = contract.Output;
    try testing.expectEqualSlices(Output, &.{
        .{ .plane = .f, .row = 0, .column = 0 }, .{ .plane = .f, .row = 2, .column = 0 },
        .{ .plane = .g, .row = 0, .column = 0 }, .{ .plane = .g, .row = 0, .column = 1 },
        .{ .plane = .g, .row = 0, .column = 2 }, .{ .plane = .g, .row = 2, .column = 0 },
        .{ .plane = .g, .row = 2, .column = 1 }, .{ .plane = .g, .row = 2, .column = 2 },
    }, &contract.outputs(device.Device(.sql), .linearize));
    try testing.expectEqualSlices(Output, &.{
        .{ .plane = .f, .row = 0, .column = 0 }, .{ .plane = .f, .row = 1, .column = 0 },
        .{ .plane = .f, .row = 2, .column = 0 }, .{ .plane = .g, .row = 0, .column = 2 },
        .{ .plane = .g, .row = 1, .column = 2 }, .{ .plane = .g, .row = 2, .column = 0 },
        .{ .plane = .g, .row = 2, .column = 1 }, .{ .plane = .g, .row = 2, .column = 2 },
        .{ .plane = .q, .row = 0, .column = 0 }, .{ .plane = .c, .row = 0, .column = 2 },
    }, &contract.outputs(device.Device(.lrs), .linearize));
    try testing.expectEqualSlices(Output, &.{.{ .plane = .q, .row = 0, .column = 0 }}, &contract.outputs(device.Device(.cnl), .residual));
    try testing.expectEqual(12, contract.outputCount(device.Device(.em1), .linearize));
    try testing.expectEqual(2, contract.outputCount(device.Device(.rt), .residual));
}

test "model values, Jacobians and noise match the research collection" {
    @setEvalBranchQuota(1_000_000);
    // Oracle: `fixtures/devices.zon`, computed by the collection's `scripts/models.py`
    // (Python, analytic derivatives) and arranged by `fixtures/generate.py`. Tolerance: both
    // sides are f64 with a different operation order and a different `exp`, so 1e-12
    // relative, with a floor for the values that cancel to zero.
    const F = Lanes(f64, 1);
    var seen: std.enums.EnumSet(device.HandWritten) = .empty;
    // The fixtures are the five hand-written models'.
    for (fixture.cases) |case| switch (device.handWrittenOf(case.kind) orelse return error.NotHandWritten) {
        inline else => |kind| {
            const D = device.Device(kind);
            const K = Evaluate(D, .linearize);
            var model: D.Model = undefined;
            const fields = @typeInfo(D.Model).@"struct".field_names;
            try testing.expectEqual(fields.len, case.card.len);
            inline for (fields, 0..) |field, index| @field(model, field) = case.card[index];
            try testing.expectEqual(@as(usize, K.input_count), case.inputs.len);
            try testing.expectEqual(@as(usize, K.output_count), case.outputs.len);
            const in: [K.input_count]f64 = case.inputs[0..K.input_count].*;
            const out = K.body(F, in, model);
            var scale: f64 = 0;
            for (case.outputs) |expected| scale = @max(scale, @abs(expected));
            for (case.outputs, out) |expected, actual| {
                testing.expectApproxEqAbs(expected, actual, 1e-12 * @abs(expected) + 1e-15 * scale) catch |failure| {
                    std.debug.print("{s}: {s}\n", .{ @tagName(kind), case.label });
                    return failure;
                };
            }
            try testing.expectEqual(@as(usize, contract.generatorCount(D)), case.noise.len);
            if (contract.generatorCount(D) != 0) {
                const unknown_count = contract.unknownCount(D);
                var instance: contract.Lanes(D.Instance, f64) = undefined;
                inline for (@typeInfo(D.Instance).@"struct".field_names, 0..) |field, index| {
                    @field(instance, field) = in[unknown_count + index];
                }
                const density = contract.noise(D, F, in[0..unknown_count].*, model, instance);
                for (case.noise, density) |expected, actual| try testing.expectApproxEqRel(expected, actual, 1e-12);
            }
            seen.insert(kind);
        },
    };
    // Every model of the shared example is in the fixtures; the cubic conductance and
    // the digital primitives and the line are not of it.
    try testing.expectEqual(kinds.len - 4, seen.count());
    for ([_]device.HandWritten{ .cubic, .toggle, .nand, .line }) |kind| try testing.expect(!seen.contains(kind));
}

test "a generator is white unless it says flicker, and a flicker one falls as one over the frequency unless it says otherwise" {
    // Oracle: the contract (docs/DEVICE_INTERFACE.md section 2), on two mocks written here.
    const Plain = struct {
        const Unknown = enum(u8) { p, n };
        pub const Model = struct { ef: f64 = 0.9 };
        pub const Instance = struct {};
        pub const noise_generators = [_]contract.NoiseGenerator(Unknown){ .{ .name = "shot", .row = .p }, .{ .name = "flicker", .row = .p, .return_row = .n, .kind = .flicker } };
    };
    const Given = struct {
        pub const Model = Plain.Model;
        pub const Instance = Plain.Instance;
        pub const noise_generators = Plain.noise_generators;
        pub fn noise_exponents(comptime F: type, model: Model, _: contract.Lanes(Instance, F.V)) [2]F.V {
            return @splat(F.splat(model.ef));
        }
    };
    const F = Lanes(f64, 1);
    try testing.expectEqual(contract.NoiseKind.white, Plain.noise_generators[0].kind);
    try testing.expectEqual([2]f64{ 0, 1 }, contract.noiseExponents(Plain, F, .{}, .{}));
    try testing.expectEqual([2]f64{ 0, 0.9 }, contract.noiseExponents(Given, F, .{}, .{}));
}

test "RT follows its temperature coefficient" {
    // Oracle: by hand. r0 = 1 kOhm, tc1 = 1e-3 /K, 100 K above tnom: R = 1.1 kOhm, so 1.1 V
    // drives 1 mA and the thermal noise is 4kT / R at 400 K.
    const D = device.Device(.rt);
    const K = Evaluate(D, .linearize);
    const model: D.Model = .{ .tc1 = 1e-3, .tnom = 300, .temperature = 400 };
    const out = K.body(Lanes(f64, 1), .{ 1.6, 0.5, 1e3 }, model);
    try testing.expectApproxEqRel(@as(f64, 1e-3), out[0], 1e-14);
    try testing.expectApproxEqRel(@as(f64, -1e-3), out[1], 1e-14);
    try testing.expectApproxEqRel(@as(f64, 1.0 / 1100.0), out[2], 1e-14);
    const density = contract.noise(D, Lanes(f64, 1), .{ 1.6, 0.5 }, model, .{ .r0 = 1e3 });
    try testing.expectApproxEqRel(4 * 1.380649e-23 * 400.0 / 1100.0, density[0], 1e-14);
}

test "a constant Jacobian is declared only by the linear models" {
    // Oracle: the model table of 00-shared-example.md section 2: RT and LRS are linear in
    // the unknowns, CNL, SQL and EM1 are not.
    try testing.expect(contract.constant(device.Device(.rt)).g);
    try testing.expect(contract.constant(device.Device(.lrs)).g);
    try testing.expect(contract.constant(device.Device(.lrs)).c);
    inline for (.{ device.HandWritten.cnl, device.HandWritten.sql, device.HandWritten.em1 }) |kind| {
        try testing.expect(!contract.constant(device.Device(kind)).g);
        try testing.expect(!contract.constant(device.Device(kind)).c);
    }
}

test "a stateful device evaluates on its committed state and accepts the next one, every width as width 1" {
    // Oracle: the device's arithmetic by hand on exact binary fractions,
    // f_p = scale * g * held * (p - n) with partials of plus and minus
    // scale * g * held, and `accept` holding p - n; widths 2, 4 and 8
    // against width 1 lane by lane, bitwise.
    const Full = Evaluate(Latched, .linearize);
    const Next = kernel.accept.Accept(Latched);
    const one = Lanes(f64, 1);
    // Inputs: p, n, the instance's g, the committed state's held.
    const in = [Full.input_count]f64{ 0.75, 0.25, 1, 0.25 };
    try testing.expectEqualSlices(f64, &.{ 0.25, -0.25, 0.5, -0.5, -0.5, 0.5 }, &Full.body(one, in, .{}));
    try testing.expectEqualSlices(f64, &.{0.5}, &Next.body(one, in, .{}));
    var prng: std.Random.DefaultPrng = .init(0x1a7c);
    inline for (wide_widths) |W| {
        const F = Lanes(f64, W);
        var lanes: [W][Full.input_count]f64 = undefined;
        for (&lanes) |*lane| for (lane) |*value| {
            value.* = prng.random().float(f64);
        };
        var wide: [Full.input_count]F.V = undefined;
        for (&wide, 0..) |*column, input| {
            var values: [W]f64 = undefined;
            for (&values, lanes) |*value, lane| value.* = lane[input];
            column.* = values;
        }
        const out = Full.body(F, wide, .{});
        const held = Next.body(F, wide, .{});
        for (lanes, 0..) |lane, index| {
            for (Full.body(one, lane, .{}), out) |alone, column| try testing.expectEqual(bits(alone), bits(@as([W]f64, column)[index]));
            try testing.expectEqual(bits(Next.body(one, lane, .{})[0]), bits(@as([W]f64, held[0])[index]));
        }
    }
}

test "every hand-written model declares its DC pattern and its cold start, and the pattern holds every DC partial" {
    @setEvalBranchQuota(1_000_000);
    // Oracle: the full evaluation's Jacobian at 300 random points, which
    // shares no code with the declared tables: a nonzero partial of a row
    // by an unknown outside its DC pattern would be a DC edge the
    // wave-order start's graph misses. The pattern stays inside
    // `jac_pattern` (`contract.dcPattern` asserts it), and a model that
    // limits declares what its cold start sets.
    const F = Lanes(f64, 1);
    var prng: std.Random.DefaultPrng = .init(0xdc5);
    const random = prng.random();
    inline for (kinds) |kind| {
        const D = device.Device(kind);
        try testing.expect(contract.declares(D, .dcPattern));
        try testing.expectEqual(contract.declares(D, .limit), contract.declares(D, .seeds));
        const pattern = contract.dcPattern(D, card(kind));
        const Full = Evaluate(D, .linearize);
        for (0..300) |_| {
            const in = randomInputs(Full, D, random);
            const out = Full.body(F, in, card(kind));
            inline for (Full.outputs, 0..) |output, index| {
                if (comptime output.plane == .g) {
                    if (out[index] != 0) try testing.expect(pattern[output.row] >> output.column & 1 != 0);
                }
            }
        }
    }
}

test "a cold start is ngspice's MODEINITJCT: EM1 at its critical voltage, SQL at its threshold" {
    // Oracles: ngspice 45.2 `bjtload.c` (vbe = tVcrit, vbc = 0) with
    // `bjttemp.c`'s tVcrit = vt ln(vt / (sqrt 2 Is)), worked at 310 K and
    // Is = 1e-14 A with CODATA's k and q: vt = 0.0267137 V, tVcrit =
    // 0.7551182 V; and
    // `mos1load.c` (vgs = tVto, vds = 0), with the base and the source at 0 V.
    const F = Lanes(f64, 1);
    const em1 = device.Device(.em1).seed(F, card(.em1), .{ .is = 1e-14 });
    try testing.expectEqual(@as(f64, 0), em1[0]);
    try testing.expectApproxEqAbs(@as(f64, -0.7551182), em1[2], 1e-7);
    const sql = device.Device(.sql).seed(F, card(.sql), .{ .k = 2e-3 });
    try testing.expectEqual(@as(f64, 0), sql[0]);
    try testing.expectEqual(@as(f64, 0.5), sql[1]);
}
