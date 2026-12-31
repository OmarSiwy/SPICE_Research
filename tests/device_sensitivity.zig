//! Suite: the derivative of an output by a device's parameter, at DC and over
//! an AC response, for production models by name and for every field of the
//! hand-written ones, each against the circuit built again with the parameter
//! moved and solved again (docs/DECISIONS.md SN1); and every parameter no
//! derivative is taken by, refused by name before the run.
//! Cites: Abramowitz and Stegun 25.3.6 (the oracle's differences).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const sched = @import("sched");
const plan = @import("plan");
const run = @import("run");
const analyses = @import("analyses");
const small_signal = @import("small_signal");
const shared_example = @import("shared_example.zig");
const cards = @import("fixtures/models/circuits.zig").cards;
const Circuit = core.circuit.Circuit;
const Named = small_signal.parameters.Named;
const Why = small_signal.changed.Why;
const ground = core.circuit.ground;
const ac = analyses.Module(.ac);
const sens = analyses.Module(.sens);
const Complex = std.math.Complex(f64);

/// One parameter of a stage's device at another value than its card's.
const Moved = struct { name: []const u8, value: f64 };

/// A device between a supply and an output, and the parameters asked for.
const Stage = struct {
    name: []const u8,
    kind: device.Kind,
    card: []const device.Parameter,
    supply: f64,
    input: f64,
    /// The load from the supply to the output, in ohms.
    load: f64,
    parameters: []const []const u8,
};

/// A stage's output with one of its device's parameters at a value.
const StageAt = struct {
    gpa: Allocator,
    arena: Allocator,
    stage: Stage,
    name: []const u8,
    /// Devices beside the moved one, as they are.
    beside: u32 = 0,
    sweep: ?small_signal.Sweep,

    fn at(context: StageAt, value: f64) ![]Complex {
        const moved = [2]?Moved{ .{ .name = context.name, .value = value }, null };
        var circuit = try build(context.gpa, context.stage, moved[0 .. 1 + context.beside]);
        defer circuit.deinit();
        return outputOf(context.gpa, context.arena, &circuit, 2, context.sweep);
    }
};

/// The hand-written example's output with one word of a batch at a value.
const FieldAt = struct {
    gpa: Allocator,
    arena: Allocator,
    batch: u32,
    word: usize,
    card: bool,
    sweep: ?small_signal.Sweep,

    fn at(context: FieldAt, value: f64) ![]Complex {
        var circuit = try shared_example.build(context.gpa, .reference);
        defer circuit.deinit();
        const batch = circuit.batches[context.batch];
        const words = @constCast(if (context.card) batch.card else batch.values);
        words[context.word] = value;
        return outputOf(context.gpa, context.arena, &circuit, shared_example.Nodes.out.index(), context.sweep);
    }
};

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// Newton to its last bits, so that a difference of two points sees no residual of it.
const solved: core.Accuracy = .{ .reltol = 1e-10, .vntol = 1e-13, .abstol = 1e-18, .itl1 = 1000 };

/// The lines of SN1.
const direct_line = 1e-6;
const alternating_line = 1e-5;

/// From where a stage's capacitances are nothing to where they are most.
const stage_sweep: small_signal.Sweep = .{ .scale = .decade, .points = 1, .start = 1e6, .stop = 1e11 };
/// The same of the shared example, whose resonance is at 14 kHz.
const shared_sweep: small_signal.Sweep = .{ .scale = .decade, .points = 1, .start = 10, .stop = 1e5 };

/// The devices' own card and the geometry each stage gives with it. MOS1's has overlaps and no
/// oxide: with one the alternating sensitivity is refused (`run.Refusal.charge`).
const stages = [_]Stage{
    .{ .name = "bsim4", .kind = .bsim4va, .card = cards.bsim4_nch.parameters ++ &[_]device.Parameter{ .{ .name = "w", .value = 0.4e-6 }, .{ .name = "l", .value = 0.1e-6 } }, .supply = 1.2, .input = 0.6, .load = 10e3, .parameters = &.{ "vth0", "u0", "w", "l", "voff", "k1", "vsat" } },
    .{ .name = "psp103", .kind = .psp103, .card = cards.psp103_n.parameters ++ &[_]device.Parameter{ .{ .name = "w", .value = 1e-6 }, .{ .name = "l", .value = 0.1e-6 } }, .supply = 1.2, .input = 0.6, .load = 5e3, .parameters = &.{ "w", "l", "vfbo", "toxo", "uo" } },
    .{ .name = "mos1", .kind = .mos1, .card = &.{ .{ .name = "vto", .value = 0.5 }, .{ .name = "kp", .value = 1e-4 }, .{ .name = "lambda", .value = 0.05 }, .{ .name = "gamma", .value = 0.4 }, .{ .name = "phi", .value = 0.7 }, .{ .name = "cgso", .value = 1e-9 }, .{ .name = "cgdo", .value = 1e-9 }, .{ .name = "w", .value = 10e-6 }, .{ .name = "l", .value = 1e-6 } }, .supply = 3, .input = 1.2, .load = 10e3, .parameters = &.{ "vto", "kp", "lambda", "w", "l", "cgdo" } },
    .{ .name = "diode", .kind = .diode, .card = &.{ .{ .name = "is", .value = 1e-14 }, .{ .name = "n", .value = 1.05 }, .{ .name = "rs", .value = 10 }, .{ .name = "cjo", .value = 1e-12 }, .{ .name = "vj", .value = 0.8 }, .{ .name = "tt", .value = 1e-9 } }, .supply = 1, .input = 0.1, .load = 1e3, .parameters = &.{ "is", "n", "rs", "cjo", "tt" } },
};

// ---- private ----

/// `stage` solved: a supply (node 0) through the load to the output (node
/// 2), an input (node 1), and the device from the output to ground, its gate
/// at the input; for the diode its cathode there. One batch per entry of
/// `moved`, all in parallel, each the stage's card but for that parameter.
fn build(gpa: Allocator, stage: Stage, moved: []const ?Moved) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 2, .resistors = 1, .batches = @intCast(moved.len) });
    errdefer b.deinit();
    const supply = b.node("s");
    const in = b.node("in");
    const out = b.node("out");
    b.voltageSource(supply, ground, stage.supply);
    b.voltageSource(in, ground, stage.input);
    b.resistor(supply, out, stage.load);
    for (moved) |change| {
        // Set after the card's own, so it stands in its place.
        const last: []const device.Parameter = if (change) |one| &.{.{ .name = one.name, .value = one.value }} else &.{};
        const card = try device.prepare(gpa, stage.kind, stage.card, last);
        defer gpa.free(card);
        const batch = try device.productionCard(&b, stage.kind, card, 1);
        try batch.instance(&b, if (stage.kind == .diode) &.{ out, in } else &.{ out, in, ground, ground }, &.{});
    }
    return b.finish();
}

/// One analysis of `circuit` at its operating point.
fn session(gpa: Allocator, arena: Allocator, circuit: *const Circuit, comptime name: []const u8, row: anytype) !run.Report {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    var parameters: run.Parameters = .{ .op = &.{.{}} };
    @field(parameters, name) = &.{row};
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .queries = &.{.{ .analysis = run.tagOf(name), .params = 0 }}, .parameters = parameters, .accuracy = solved, .machine = &machine });
}

/// The output of `circuit`: its voltage alone, or its phasor per frequency of
/// `sweep` under a unit input. In `arena`.
fn outputOf(gpa: Allocator, arena: Allocator, circuit: *const Circuit, output: u32, sweep: ?small_signal.Sweep) ![]Complex {
    if (sweep == null) {
        const report = try session(gpa, arena, circuit, "op", @as(analyses.Module(.op).Params, .{}));
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        return arena.dupe(Complex, &.{.init(report.results[0].data[output], 0)});
    }
    const report = try session(gpa, arena, circuit, "ac", @as(ac.Params, .{ .source = .from(1), .sweep = sweep.? }));
    try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    const result = report.results[0];
    const out = try arena.alloc(Complex, result.npoints);
    for (out, 0..) |*one, point| {
        const at = 2 * (point * result.varnames.len + 1 + output);
        one.* = .init(result.data[at], result.data[at + 1]);
    }
    return out;
}

/// Column `name` of a sensitivity's result, per frequency. In `arena`.
fn columnOf(arena: Allocator, result: core.Result, name: []const u8) ![]Complex {
    const column = for (result.varnames, 0..) |varname, index| {
        if (std.mem.eql(u8, varname, name)) break index;
    } else return error.NoSuchColumn;
    const out = try arena.alloc(Complex, result.npoints);
    for (out, 0..) |*one, point| {
        const at = point * result.varnames.len + column;
        one.* = if (result.is_complex) .init(result.data[2 * at], result.data[2 * at + 1]) else .init(result.data[at], 0);
    }
    return out;
}

/// Expects `got` to be the derivative of what `outputAt(context, value)` gives
/// at `value`, by the five-point difference at a thousandth of it, within
/// `line` of it, what the difference at half the step says of its own doubt,
/// and the rounding of a solved output over that step.
fn expectDerivative(name: []const u8, got: []const Complex, value: f64, line: f64, context: anytype) !void {
    var slopes: [2][]Complex = undefined;
    var largest: f64 = 0;
    for (&slopes, [_]f64{ 1e-3, 0.5e-3 }) |*slope, relative| {
        const step = relative * value;
        slope.* = try context.arena.alloc(Complex, got.len);
        @memset(slope.*, .init(0, 0));
        for ([_]f64{ 1, -1, 2, -2 }, [_]f64{ 8, -8, -1, 1 }) |offset, weight| {
            const outputs = try context.at(value + offset * step);
            const scale = weight / (12 * step);
            for (outputs) |output| largest = @max(largest, output.magnitude());
            for (slope.*, outputs) |*sum, output| sum.* = sum.add(.init(output.re * scale, output.im * scale));
        }
    }
    const rounding = 1e-14 * largest / @abs(0.5e-3 * value);
    for (got, slopes[0], slopes[1], 0..) |one, coarse, want, point| {
        const doubt = coarse.sub(want).magnitude();
        errdefer std.debug.print("{s}, point {d}: {e} {e}, wanted {e} {e}, doubt {e}\n", .{ name, point, one.re, one.im, want.re, want.im, doubt });
        // An oracle that doubts itself by more than the line proves nothing.
        try testing.expect(doubt <= line * want.magnitude() + rounding);
        try testing.expect(one.sub(want).magnitude() <= line * want.magnitude() + doubt + rounding);
    }
}

// ---- tests ----

test "a derivative by a production model's parameter is the slope of the circuit solved with it moved, at DC and over AC" {
    // Oracle: the stage built from its card with the parameter at four other values, each
    // solved, and their five-point difference (`expectDerivative`); the lines of SN1. A
    // charge's parameter moves no operating point: both are zero.
    const gpa = testing.allocator;
    for (stages) |stage| for ([_]?small_signal.Sweep{ null, stage_sweep }) |sweep| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var circuit = try build(gpa, stage, &.{null});
        defer circuit.deinit();
        const named = try arena.allocator().alloc(Named, stage.parameters.len);
        for (named, stage.parameters) |*one, name| one.* = .{ .batch = 0, .name = name };
        const report = try session(gpa, arena.allocator(), &circuit, "sens", @as(sens.Params, .{ .output = .from(2), .alternating = if (sweep) |one| .{ .source = .from(1), .sweep = one } else null, .devices = named }));
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        for (stage.parameters) |name| {
            const column = try std.fmt.allocPrint(arena.allocator(), "{s}.0.{s}", .{ @tagName(stage.kind), name });
            const got = try columnOf(arena.allocator(), report.results[0], column);
            try expectDerivative(column, got, try device.parameterOf(circuit.batches[0], name), if (sweep != null) alternating_line else direct_line, StageAt{ .gpa = gpa, .arena = arena.allocator(), .stage = stage, .name = name, .sweep = sweep });
        }
    };
}

test "a derivative by one device's parameter moves that device alone" {
    // Oracle: the two devices built as two batches, the card of one moved. The batch's own
    // derivative is the sum over its devices, here twice one's.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const stage = stages[0];
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 2, .resistors = 1, .batches = 1 });
        errdefer b.deinit();
        const supply = b.node("s");
        const in = b.node("in");
        const out = b.node("out");
        b.voltageSource(supply, ground, stage.supply);
        b.voltageSource(in, ground, stage.input);
        b.resistor(supply, out, stage.load);
        const card = try device.prepare(gpa, stage.kind, stage.card, &.{});
        defer gpa.free(card);
        const batch = try device.productionCard(&b, stage.kind, card, 2);
        for (0..2) |_| try batch.instance(&b, &.{ out, in, ground, ground }, &.{});
        break :built try b.finish();
    };
    defer circuit.deinit();
    const named = [_]Named{ .{ .batch = 0, .name = "vth0", .instance = 1 }, .{ .batch = 0, .name = "VTH0" } };
    for ([_]?small_signal.Sweep{ null, stage_sweep }) |sweep| {
        const report = try session(gpa, arena.allocator(), &circuit, "sens", @as(sens.Params, .{ .output = .from(2), .alternating = if (sweep) |one| .{ .source = .from(1), .sweep = one } else null, .devices = &named }));
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        const line: f64 = if (sweep != null) alternating_line else direct_line;
        const alone = try columnOf(arena.allocator(), report.results[0], "bsim4va.0.1.vth0");
        const both = try columnOf(arena.allocator(), report.results[0], "bsim4va.0.VTH0");
        for (alone, both) |one, two| try testing.expect(two.sub(one).sub(one).magnitude() <= line * two.magnitude());
        try expectDerivative("vth0 of one", alone, try device.parameterOf(circuit.batches[0], "vth0"), line, StageAt{ .gpa = gpa, .arena = arena.allocator(), .stage = stage, .name = "vth0", .beside = 1, .sweep = sweep });
    }
}

test "every field of the hand-written models has its derivative, at DC and over AC" {
    // Oracle: the shared example with that word of its batch at four other values, each
    // solved, and their five-point difference; the lines of SN1.
    const gpa = testing.allocator;
    for ([_]?small_signal.Sweep{ null, shared_sweep }) |sweep| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var circuit = try shared_example.build(gpa, .reference);
        defer circuit.deinit();
        const report = try session(gpa, arena.allocator(), &circuit, "sens", @as(sens.Params, .{ .output = .from(shared_example.Nodes.out.index()), .alternating = if (sweep) |one| .{ .source = .from(1), .sweep = one } else null }));
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        var compared: usize = 0;
        for (0..small_signal.parameters.count(&circuit, &.{})) |index| {
            const parameter = small_signal.parameters.at(&circuit, &.{}, @intCast(index));
            if (parameter.exact()) continue;
            const batch = circuit.batches[parameter.batch];
            const card = parameter.kind == .card_field;
            const word = if (card) parameter.field else @as(usize, parameter.field) * batch.instance_count + parameter.row;
            const value = if (card) batch.card[word] else batch.values[word];
            const column = try small_signal.parameters.name(arena.allocator(), &circuit, &.{}, parameter);
            const got = try columnOf(arena.allocator(), report.results[0], column);
            for (got) |slope| try testing.expect(std.math.isFinite(slope.re) and std.math.isFinite(slope.im));
            if (value == 0) continue; // no size to step the oracle by
            compared += 1;
            try expectDerivative(column, got, value, if (sweep != null) alternating_line else direct_line, FieldAt{ .gpa = gpa, .arena = arena.allocator(), .batch = parameter.batch, .word = word, .card = card, .sweep = sweep });
        }
        try testing.expect(compared > 10);
    }
}

test "a parameter no derivative is taken by refuses its row by name, with the reason, and nothing runs" {
    // Oracle: the model files: `diode.va` copies a given `js` over `is` and declares `rs`
    // from 0; `bsim4va.va` has the integer `mobmod`; `mos1.va` takes
    // `kp` from `tox` unless `kp` is given.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const Case = struct { stage: Stage, card: []const device.Parameter = &.{}, named: Named, why: Why };
    const bsim4 = stages[0];
    const diode = stages[3];
    // A hand-written batch: its fields are all listed already.
    var shared = try shared_example.build(gpa, .reference);
    defer shared.deinit();
    try testing.expectEqual(Why.hand_written, (try small_signal.changed.faultOf(gpa, &shared, &.{.{ .batch = 0, .name = "r0" }})).?.why);
    for ([_]Case{
        .{ .stage = bsim4, .named = .{ .batch = 0, .name = "nonsense" }, .why = .unknown },
        .{ .stage = bsim4, .named = .{ .batch = 0, .name = "mobmod" }, .why = .integer },
        .{ .stage = bsim4, .named = .{ .batch = 1, .name = "vth0" }, .why = .no_such_batch },
        .{ .stage = bsim4, .named = .{ .batch = 0, .name = "vth0", .instance = 1 }, .why = .no_such_device },
        .{ .stage = bsim4, .named = .{ .batch = 0, .name = "vth0", .step = -1 }, .why = .zero },
        .{ .stage = diode, .card = &.{.{ .name = "is", .value = 1e-14 }}, .named = .{ .batch = 0, .name = "rs" }, .why = .zero },
        .{ .stage = diode, .card = &.{.{ .name = "is", .value = 1e-14 }}, .named = .{ .batch = 0, .name = "rs", .step = 1e-3 }, .why = .shape },
        .{ .stage = diode, .card = &.{.{ .name = "js", .value = 1e-14 }}, .named = .{ .batch = 0, .name = "is" }, .why = .overridden },
        .{ .stage = stages[2], .card = &.{ .{ .name = "vto", .value = 0.5 }, .{ .name = "tox", .value = 1e-8 } }, .named = .{ .batch = 0, .name = "kp" }, .why = .not_given },
        .{ .stage = diode, .named = .{ .batch = 0, .name = "n", .step = 1 }, .why = .out_of_range },
    }) |case| {
        errdefer std.debug.print("{s} of {s}, wanted {t}\n", .{ case.named.name, case.stage.name, case.why });
        // VerA copies one over the other; to another compiler `aliasparam` is two names of one parameter, whose derivative is as good by either.
        if (case.why == .overridden and comptime @import("fixtures/models/circuits.zig").isText("diode")) continue;
        var stage = case.stage;
        if (case.card.len > 0) stage.card = case.card;
        var circuit = try build(gpa, stage, &.{null});
        defer circuit.deinit();
        const fault = (try small_signal.changed.faultOf(gpa, &circuit, &.{case.named})) orelse return error.NotRefused;
        try testing.expectEqual(case.why, fault.why);
        const report = try session(gpa, arena.allocator(), &circuit, "sens", @as(sens.Params, .{ .output = .from(2), .devices = &.{case.named} }));
        try testing.expectEqual(sched.Status.failed, report.statuses[0]);
        try testing.expectEqual(case.why, report.refusals[0].?.parameter.why);
        try testing.expectEqualStrings(case.named.name, report.refusals[0].?.parameter.name);
    }
}
