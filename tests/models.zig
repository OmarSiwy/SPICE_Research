//! Suite: the production models through the model library, from the
//! caller's side. Cards from `tests/cards/` in; the contract's claims for
//! every production model of the build (through its library's entries),
//! the start check of its layout record, its committed state, and operating
//! points of small BSIM4 and PSP103 circuits against ngspice out.
//! Cites: docs/DEVICE_INTERFACE.md sections 3, 4 and 6; docs/DECISIONS.md
//! M1 to M12 and ML1 to ML10; `fixtures/models/generate.py` (the
//! operating-point oracles) and `fixtures/ngspice_ac.py` (the AC oracle).
//!
//! Contents: tests, and the helpers only they use.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const assembly = @import("assembly");
const plan = @import("plan");
const run = @import("run");
const analyses = @import("analyses");
const circuits = @import("fixtures/models/circuits.zig");
const abi = device.abi;
const Builder = core.circuit.Builder;
const ground = core.circuit.ground;
const cards = circuits.cards;
const ac_fixture: AcFixture = @import("fixtures/ngspice_ac.zon");
/// Rows over the bench's n card and what ngspice says of each, null where it runs.
const fatals: []const struct { card: []const u8, parameters: []const device.Parameter, refused: ?[]const u8 } = @import("fixtures/ngspice_fatals.zon");

/// The shape of `fixtures/ngspice_ac.zon`.
const AcFixture = struct {
    version: []const u8,
    relative: f64,
    reason: []const u8,
    operating_volts: f64,
    points: []const struct { hertz: f64, real: f64, imaginary: f64 },
};

/// The production models of this build: every tag after the hand-written ones.
const production = std.enums.values(device.Kind)[std.enums.values(device.HandWritten).len..];

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// The most columns one entry call of these tests takes.
const columns_max = 1024;

/// What a comparison of a point's partials with differences finds.
const Partials = union(enum) { straddles, right, wrong: struct { output: abi.Output, staged: f64, fine: f64 } };

// ---- private ----

/// Every partial `kind` stages at `in` against the difference of its values, columns the card merges (`roots`) taken together.
/// Each is held beside the largest of its own row and plane: beside all of them a capacitance of 1e-15 F could be anything where some
/// conductance is 1e-3 S. One whose differences at two steps disagree is not held.
fn partialsAt(kind: device.Kind, card: []const f64, in: [1][columns_max]f64, roots: []const u8) Partials {
    const record = device.layoutOf(kind);
    const outputs = record.outputs[0..record.linearize_count];
    var out: [1][columns_max]f64 = undefined;
    call(device.entriesOf(kind).linearize, card, &in, inputCount(record), &out, record.linearize_count);
    var straddles = false;
    for (outputs) |output| {
        if (output.plane != .g and output.plane != .c) continue;
        // The staged partials of this row by every column merged with this one, and the row's largest.
        var staged: f64 = 0;
        var largest: f64 = 0;
        for (outputs, out[0][0..outputs.len]) |other, value| {
            if (other.plane != output.plane or other.row != output.row) continue;
            largest = @max(largest, @abs(value));
            if (roots[other.column] == roots[output.column]) staged += value;
        }
        const coarse = difference(kind, card, in[0], output, roots, 1e-6);
        const fine = difference(kind, card, in[0], output, roots, 0.25e-6);
        largest = @max(largest, @abs(fine));
        const rounding = 1e-8 * @abs(out[0][valueOf(record, output)]);
        if (@abs(coarse - fine) > 1e-5 * largest + rounding) {
            straddles = true;
            continue;
        }
        if (@abs(fine - staged) <= 1e-4 * largest + rounding) continue;
        // What a step of a microvolt loses beside a larger current of the same node, a wide one shows. A NaN is wrong too.
        const wide = difference(kind, card, in[0], output, roots, 1e-4);
        const floor: f64 = if (output.plane == .g) 1e-16 else 1e-24;
        if (!(@abs(wide - staged) <= 1e-3 * largest + floor)) return .{ .wrong = .{ .output = output, .staged = staged, .fine = wide } };
    }
    return if (straddles) .straddles else .right;
}

/// Names a wrong partial and fails.
fn disagree(kind: device.Kind, where: []const u8, found: @FieldType(Partials, "wrong")) error{TestUnexpectedResult} {
    std.debug.print("{t} {s}: {t} {d} by {d} is {e}, by differences {e}\n", .{ kind, where, found.output.plane, found.output.row, found.output.column, found.staged, found.fine });
    return error.TestUnexpectedResult;
}

/// The card each model's own claims are checked at: BSIM4's from the
/// round-4 deck, and the model's defaults for the others, with a 1 um
/// square channel where the model has one, and an oxide where the default
/// MOS1 and MOS6 have none and so no gate charge. A model's is its own, whatever kernel would serve it. Caller frees it with `gpa`.
fn defaultCard(gpa: std.mem.Allocator, kind: device.Kind) ![]f64 {
    if (device.inLanes(kind)) return device.example(gpa, kind); // a kernel's own card
    const card = try preparedCard(gpa, kind);
    device.withoutKernel(kind, card);
    return card;
}

fn preparedCard(gpa: std.mem.Allocator, kind: device.Kind) ![]f64 {
    const geometry: []const device.Parameter = &.{ .{ .name = "w", .value = 1e-6 }, .{ .name = "l", .value = 1e-6 } };
    for ([_][]const u8{ "mos1", "mos2", "mos3", "mos6", "mos9" }) |name| {
        if (std.mem.eql(u8, @tagName(kind), name)) return device.prepare(gpa, kind, &.{.{ .name = "tox", .value = 2e-8 }}, geometry);
    }
    return switch (kind) {
        .bsim4va => device.prepare(gpa, kind, cards.bsim4_nch.parameters, geometry),
        .psp103 => device.prepare(gpa, kind, &.{}, geometry),
        else => device.prepare(gpa, kind, &.{}, &.{}),
    };
}

/// `points` random inputs of an evaluation of `record`, one row of
/// `columns_max` per point: unknowns in 0 to 1.2 (volts, and amperes for a
/// branch flow), the instance fields and the state at their defaults.
fn inputs(record: *const abi.Layout, points: [][columns_max]f64, random: std.Random) void {
    const n = record.unknown_count;
    for (points) |*point| {
        for (point[0..n]) |*value| value.* = 1.2 * random.float(f64);
        @memcpy(point[n..][0..record.field_count], record.field_defaults[0..record.field_count]);
        @memcpy(point[n + record.field_count ..][0..record.state_count], record.state_defaults[0..record.state_count]);
    }
}

/// Runs `entry` on `points` as one chunk: input column `c` holds element
/// `p` at `points[p][c]`, and output column `k` writes `out[p][k]`.
fn call(entry: *const fn (*const abi.Chunk) callconv(.c) abi.Flags, card: []const f64, points: []const [columns_max]f64, input_count: usize, out: [][columns_max]f64, output_count: usize) void {
    std.debug.assert(points.len == out.len);
    std.debug.assert(points.len <= 8);
    std.debug.assert(input_count <= columns_max);
    std.debug.assert(output_count <= columns_max);
    var in_columns: [columns_max][8]f64 = undefined;
    var out_columns: [columns_max][8]f64 = undefined;
    var in_pointers: [columns_max][*]const f64 = undefined;
    var out_pointers: [columns_max][*]f64 = undefined;
    for (0..input_count) |column| {
        for (points, 0..) |point, element| in_columns[column][element] = point[column];
        in_pointers[column] = &in_columns[column];
    }
    for (0..output_count) |column| out_pointers[column] = &out_columns[column];
    _ = entry(&.{ .inputs = &in_pointers, .outputs = &out_pointers, .card = card.ptr, .first = 0, .end = points.len });
    for (out, 0..) |*row, element| for (0..output_count) |column| {
        row[column] = out_columns[column][element];
    };
}

/// The inputs of one evaluation of `record`: unknowns, fields and state.
fn inputCount(record: *const abi.Layout) usize {
    return @as(usize, record.unknown_count) + record.field_count + record.state_count;
}

/// The central difference, by its column with every unknown `roots`
/// merges with it and with step `h`, of the value that
/// `output` differentiates.
fn difference(kind: device.Kind, card: []const f64, in: [columns_max]f64, output: abi.Output, roots: []const u8, h: f64) f64 {
    const record = device.layoutOf(kind);
    var up = [1][columns_max]f64{in};
    var down = [1][columns_max]f64{in};
    for (0..record.unknown_count) |unknown| if (roots[unknown] == roots[output.column]) {
        up[0][unknown] += h;
        down[0][unknown] -= h;
    };
    const at = valueOf(record, output);
    var high: [1][columns_max]f64 = undefined;
    var low: [1][columns_max]f64 = undefined;
    call(device.entriesOf(kind).linearize, card, &up, inputCount(record), &high, record.linearize_count);
    call(device.entriesOf(kind).linearize, card, &down, inputCount(record), &low, record.linearize_count);
    return (high[0][at] - low[0][at]) / (2 * h);
}

/// Stages every batch of `circuit` at `x`: a limiter whose last point was `x` leaves it there.
fn evaluateAll(circuit: *const core.circuit.Circuit, layout: assembly.Layout, stage: *assembly.Stage, x: []const f64, pool: *exec.Pool, site: assembly.Site) void {
    assembly.seedLimits(circuit, layout, stage, x, pool);
    for (std.enums.values(core.circuit.ValuePlane)) |plane| assembly.linearize(plane, circuit, layout, stage, x, pool, .w1, site);
}

/// Expects every partial of `kind` on `card` to be the slope of its value at 64 random biases, and at the point each remembers.
fn expectSlopes(kind: device.Kind, card: []const f64) !void {
    // Its own points, whichever models are built beside it.
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const record = device.layoutOf(kind);
    var roots: [64]u8 = undefined;
    _ = device.mergesOf(kind, card, roots[0..record.unknown_count]);
    var smooth: u32 = 0;
    for (0..64) |_| {
        var in: [1][columns_max]f64 = undefined;
        inputs(record, &in, prng.random());
        for (in[0][0..record.unknown_count], 0..) |*value, unknown| value.* = in[0][roots[unknown]];
        switch (partialsAt(kind, card, in, &roots)) {
            .straddles => {},
            .right => smooth += 1,
            .wrong => |found| return disagree(kind, "at a random point", found),
        }
        if (record.state_count == 0) continue;
        var accepted: [1][columns_max]f64 = undefined;
        call(device.entriesOf(kind).accept, card, &in, inputCount(record), &accepted, record.state_count);
        @memcpy(in[0][inputCount(record) - record.state_count ..][0..record.state_count], accepted[0][0..record.state_count]);
        switch (partialsAt(kind, card, in, &roots)) {
            .straddles, .right => {},
            .wrong => |found| return disagree(kind, "at the point it remembers", found),
        }
    }
    errdefer std.debug.print("{t}: {d} of 64 points away from a boundary\n", .{ kind, smooth });
    try testing.expect(2 * smooth >= 64);
}

/// The position of the value that `output` differentiates.
fn valueOf(record: *const abi.Layout, output: abi.Output) usize {
    const plane: abi.Plane = if (output.plane == .g) .f else .q;
    return for (record.outputs[0..record.linearize_count], 0..) |candidate, index| {
        if (candidate.plane == plane and candidate.row == output.row) break index;
    } else unreachable;
}

test "a model without a line promises nothing, and those that replay are the two judged" {
    // Oracle: docs/DECISIONS.md RB5, RB11 and RB12, which name them; what is new in a build has been judged for nothing (M21).
    const nothing = @import("model_properties").of("nobody_registered_this");
    try testing.expect(!nothing.replays and !nothing.spares_ground and !nothing.gate and !nothing.copies);
    try testing.expect(!nothing.aside and nothing.remembers_by.len == 0 and nothing.bounded_by == .nodes);
    for (std.enums.values(device.Kind)) |kind| {
        errdefer std.debug.print("{t}\n", .{kind});
        const model = @tagName(device.modelOfKernel(kind));
        const is_bsim4 = std.mem.eql(u8, model, "bsim4va");
        try testing.expectEqual(is_bsim4 or std.mem.eql(u8, model, "bsimcmg"), device.propertiesOf(kind).replays);
        try testing.expectEqual(is_bsim4, device.propertiesOf(kind).spares_ground);
        // What its record says itself nobody says again: a line goes once the compiler sees as much.
        const own = device.layoutOf(device.modelOfKernel(kind));
        try testing.expect(!device.propertiesOf(kind).copies or !own.copies);
        try testing.expect(!device.propertiesOf(kind).aside or own.remembers == .charge or own.remembers == .position);
        try testing.expect(device.productionOf(kind) == null or (own.state_count == 0) == (own.remembers == .none));
    }
}

test "a BSIM4 inverter from its cards, at its operating point" {
    // Oracle: ngspice 47 loading the same bsim4va.va through OSDI
    // (`fixtures/models.zon`, circuit `bsim4_inverter_060`), within its tolerance.
    const gpa = testing.allocator;
    var builder: Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 2, .batches = 2 });
    errdefer builder.deinit();
    const vdd = builder.node("vdd");
    const in = builder.node("in");
    const out = builder.node("out");
    builder.voltageSource(vdd, ground, 1.2);
    builder.voltageSource(in, ground, 0.6);
    const n_card = try device.prepare(gpa, .bsim4va, cards.bsim4_nch.parameters, &.{ .{ .name = "w", .value = 0.4e-6 }, .{ .name = "l", .value = 0.1e-6 } });
    defer gpa.free(n_card);
    const n = try device.productionCard(&builder, .bsim4va, n_card, 1);
    try n.instance(&builder, &.{ out, in, ground, ground }, &.{});
    const p_card = try device.prepare(gpa, .bsim4va, cards.bsim4_pch.parameters, &.{ .{ .name = "w", .value = 0.8e-6 }, .{ .name = "l", .value = 0.1e-6 } });
    defer gpa.free(p_card);
    const p = try device.productionCard(&builder, .bsim4va, p_card, 1);
    try p.instance(&builder, &.{ out, in, vdd, vdd }, &.{});
    var circuit = try builder.finish();
    defer circuit.deinit();

    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const result = try circuits.operatingPoint(gpa, arena.allocator(), &circuit, circuits.tight, &pool);
    const expected = circuits.exampleNamed("bsim4_inverter_060", "osdi");
    const volts = expected.expected[0].volts;
    try testing.expectApproxEqAbs(volts, circuits.voltageOf(result, "out"), expected.absolute + expected.relative * @abs(volts));
}

test "operating points of BSIM4 and PSP103 circuits match ngspice" {
    // Oracles, per circuit (`fixtures/models.zon`): ngspice 47 loading the
    // same `.va` through OSDI, and for BSIM4 also ngspice's own C BSIM4 on the
    // deck's original card. Tolerances are the fixture's, from ngspice's
    // reltol 1e-10 and vntol 1e-13. The rung of the continuation ladder each
    // converges on is the one ngspice's log shows: plain Newton for all but
    // `psp103_chain` and `psp103_pair`, which take dynamic gmin stepping.
    // `bsim4_inverter_modes` has source, gate and body networks, whose nodes no source
    // holds: limiting refused it for ever before DECISIONS SC6.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    for (circuits.fixture.circuits) |example| try circuits.expectOperatingPoint(gpa, &pool, example);
}

test "a chain whose transistors share two cards matches the chain with a card per transistor" {
    // Oracle: ngspice 47 through OSDI on the fixture's `bsim4_chain`, which
    // the fixture builds with one batch per transistor; here each card is
    // one batch of five instances, so only the batching differs.
    const gpa = testing.allocator;
    const example = circuits.exampleNamed("bsim4_chain", "osdi");
    var builder: Builder = try .init(gpa, .{ .nodes = 7, .name_bytes = 16, .voltage_sources = 2, .batches = 2 });
    errdefer builder.deinit();
    const vdd = builder.node("vdd");
    var nodes: [6]core.circuit.NodeId = undefined;
    for (&nodes, [_][]const u8{ "in", "s1", "s2", "s3", "s4", "s5" }) |*id, name| id.* = builder.node(name);
    builder.voltageSource(vdd, ground, 1.2);
    builder.voltageSource(nodes[0], ground, 0.55);
    const n_card = try device.prepare(gpa, .bsim4va, cards.bsim4_nch.parameters, example.devices[1].geometry);
    defer gpa.free(n_card);
    const p_card = try device.prepare(gpa, .bsim4va, cards.bsim4_pch.parameters, example.devices[0].geometry);
    defer gpa.free(p_card);
    const downs = try device.productionCard(&builder, .bsim4va, n_card, 5);
    const ups = try device.productionCard(&builder, .bsim4va, p_card, 5);
    for (nodes[0..5], nodes[1..6]) |input, output| {
        try downs.instance(&builder, &.{ output, input, ground, ground }, &.{});
        try ups.instance(&builder, &.{ output, input, vdd, vdd }, &.{});
    }
    var circuit = try builder.finish();
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    const result = try circuits.operatingPoint(gpa, arena.allocator(), &circuit, circuits.tight, &pool);
    for (example.expected) |node| {
        try testing.expectApproxEqAbs(node.volts, circuits.voltageOf(result, node.node), example.absolute + example.relative * @abs(node.volts));
    }
}

test "every production model's derivatives match a central finite difference at random biases, and at the point it remembers" {
    // Oracle: (f(x + h) - f(x - h)) / 2h of the residual-only entry, which
    // runs VerA's values-only family and shares no derivative code with the
    // lanes under test. The unknowns the card's collapse merges move
    // together, as the core gathers them from one entry: the difference
    // perturbs each merged set at once and is compared with the sum of the
    // set's partials. A partial whose differences at h and h / 4 disagree
    // straddles a region boundary of the model and is not compared; at most
    // half of the points may hold one.
    const gpa = testing.allocator;
    for (production) |kind| {
        const card = try defaultCard(gpa, kind);
        defer gpa.free(card);
        try expectSlopes(kind, card);
    }
}

test "BSIM4's derivatives are its values' slopes under the settings its default card leaves out" {
    // Oracle: as above. Whatever `b4ld.c` stamps: a model's currents and charges are its definition, and
    // its partials are their slopes (DECISIONS M13).
    const gpa = testing.allocator;
    for ([_][]const device.Parameter{
        &.{.{ .name = "vtl", .value = 1e5 }},
        &.{ .{ .name = "rgatemod", .value = 2 }, .{ .name = "rshg", .value = 5 } },
        &.{ .{ .name = "rgatemod", .value = 3 }, .{ .name = "rshg", .value = 5 }, .{ .name = "cgso", .value = 1e-10 }, .{ .name = "cgdo", .value = 1e-10 } },
        &.{ .{ .name = "rsh", .value = 20 }, .{ .name = "nrd", .value = 3 }, .{ .name = "nrs", .value = 1 } },
        &.{ .{ .name = "rdsmod", .value = 1 }, .{ .name = "agidl", .value = 1e-9 }, .{ .name = "ngate", .value = 1e20 } },
    }) |setting| {
        const said = try std.mem.concat(gpa, device.Parameter, &.{ &.{ .{ .name = "w", .value = 1e-6 }, .{ .name = "l", .value = 1e-7 } }, setting });
        defer gpa.free(said);
        const card = try device.prepare(gpa, .bsim4va, cards.bsim4_nch.parameters, said);
        defer gpa.free(card);
        errdefer std.debug.print("with {s} {d}\n", .{ setting[0].name, setting[0].value });
        try expectSlopes(.bsim4va, card);
    }
}

test "the old MOS levels' derivatives are their values' slopes with a body effect and short-channel terms" {
    // Oracle: as above. A default card has `gamma` 0, and a bulk junction at a volt conducts so much that no slope of
    // the channel shows beside it: these cards have the first and hardly any of the second. A body biased forward,
    // where the root of the body effect goes on as a straight line, is among the biases (DECISIONS M13).
    const gpa = testing.allocator;
    const P = device.Parameter;
    const every = [_]P{ .{ .name = "w", .value = 1e-5 }, .{ .name = "l", .value = 2e-6 }, .{ .name = "vto", .value = 0.4 }, .{ .name = "gamma", .value = 0.5 }, .{ .name = "phi", .value = 0.7 }, .{ .name = "tox", .value = 2e-8 }, .{ .name = "is", .value = 1e-30 } };
    const short = [_]P{ .{ .name = "nsub", .value = 1e16 }, .{ .name = "nfs", .value = 1e11 }, .{ .name = "delta", .value = 1 }, .{ .name = "xj", .value = 3e-7 }, .{ .name = "vmax", .value = 1e5 } };
    const third = short ++ [_]P{ .{ .name = "theta", .value = 0.1 }, .{ .name = "eta", .value = 0.5 }, .{ .name = "kappa", .value = 0.3 } };
    var wrong: u32 = 0;
    var left_out = false;
    for ([_]struct { []const u8, []const P }{
        .{ "mos1", &.{.{ .name = "lambda", .value = 0.05 }} },
        .{ "mos2", &(short ++ [_]P{ .{ .name = "ucrit", .value = 1e4 }, .{ .name = "uexp", .value = 0.1 }, .{ .name = "neff", .value = 2 } }) },
        .{ "mos3", &third },
        .{ "mos6", &.{ .{ .name = "gamma1", .value = 0.05 }, .{ .name = "sigma", .value = 0.05 }, .{ .name = "lambda0", .value = 0.05 }, .{ .name = "lambda1", .value = 0.01 } } },
        .{ "mos9", &third },
    }) |case| {
        const kind = std.meta.stringToEnum(device.Kind, case[0]) orelse {
            left_out = true;
            continue;
        };
        const said = try std.mem.concat(gpa, P, &.{ &every, case[1] });
        defer gpa.free(said);
        const card = try device.prepare(gpa, kind, said, &.{});
        defer gpa.free(card);
        // The model's own evaluation is asked, whatever kernel serves the card.
        device.withoutKernel(kind, card);
        expectSlopes(kind, card) catch |err| {
            if (err == error.OutOfMemory) return err;
            wrong += 1;
        };
    }
    try testing.expectEqual(0, wrong);
    if (left_out) return error.SkipZigTest;
}

test "BSIM1's derivatives with a body effect and a hot power MOS's with THETA are their values' slopes" {
    // Oracle: as above. Neither shows on a default card; where the two laws bend is held in `tests/model_defaults.zig`.
    const gpa = testing.allocator;
    const P = device.Parameter;
    var left_out = false;
    for ([_]struct { []const u8, []const P }{
        .{ "bsim1", &.{ .{ .name = "vfb", .value = -0.9 }, .{ .name = "phi", .value = 0.77 }, .{ .name = "k1", .value = 0.8 }, .{ .name = "muz", .value = 400 }, .{ .name = "mus", .value = 650 }, .{ .name = "u0", .value = 0.05 }, .{ .name = "u1", .value = 0.1 }, .{ .name = "tox", .value = 0.04 }, .{ .name = "vdd", .value = 5 }, .{ .name = "n0", .value = 1.4 } } },
        .{ "vdmos", &.{ .{ .name = "vto", .value = 0.5 }, .{ .name = "kp", .value = 1 }, .{ .name = "theta", .value = 0.8 }, .{ .name = "subshift", .value = 0.2 }, .{ .name = "lambda", .value = 0.05 }, .{ .name = "tcvth", .value = -6.5e-3 }, .{ .name = "temp", .value = 60 }, .{ .name = "is", .value = 1e-30 } } },
    }) |case| {
        const kind = std.meta.stringToEnum(device.Kind, case[0]) orelse {
            left_out = true;
            continue;
        };
        const card = try device.prepare(gpa, kind, case[1], &.{});
        defer gpa.free(card);
        try expectSlopes(kind, card);
    }
    if (left_out) return error.SkipZigTest;
}

test "a SOI transistor's slopes with both ends of its channel at one voltage are those a nanovolt beside" {
    // Oracle: the charges are smooth in vds on the forward side, so their slopes are continuous there. A drain-source voltage
    // that rounding left at -1e-17 V met a clamp at 0, which kept the value and dropped its slope (DECISIONS M13).
    const gpa = testing.allocator;
    var left_out = false;
    for ([_][]const u8{ "b3soifd", "b3soidd" }) |name| {
        const kind = std.meta.stringToEnum(device.Kind, name) orelse {
            left_out = true;
            continue;
        };
        const card = try device.prepare(gpa, kind, &.{ .{ .name = "capmod", .value = 3 }, .{ .name = "k1", .value = 0.4964 } }, &.{ .{ .name = "w", .value = 3e-6 }, .{ .name = "l", .value = 1e-6 } });
        defer gpa.free(card);
        const record = device.layoutOf(kind);
        var roots: [64]u8 = undefined;
        _ = device.mergesOf(kind, card, roots[0..record.unknown_count]);
        const drain = 0;
        const source = 2;
        for (0..64) |step| {
            var in: [2][columns_max]f64 = undefined;
            var prng: std.Random.DefaultPrng = .init(step);
            inputs(record, in[0..1], prng.random());
            in[0][source] = 0;
            in[0][drain] = 0;
            in[1] = in[0];
            in[1][drain] = 1e-9;
            for (&in) |*point| for (point[0..record.unknown_count], 0..) |*value, unknown| {
                value.* = point[roots[unknown]];
            };
            var out: [2][columns_max]f64 = undefined;
            call(device.entriesOf(kind).linearize, card, &in, inputCount(record), &out, record.linearize_count);
            for (record.outputs[0..record.linearize_count], 0..) |output, index| {
                if (output.plane != .c) continue;
                var largest: f64 = 0;
                for (record.outputs[0..record.linearize_count], out[1][0..record.linearize_count]) |other, value| {
                    if (other.plane == .c and other.row == output.row) largest = @max(largest, @abs(value));
                }
                errdefer std.debug.print("{s}: {d} by {d} is {e}, beside it {e}\n", .{ name, output.row, output.column, out[0][index], out[1][index] });
                try testing.expectApproxEqAbs(out[1][index], out[0][index], 1e-4 * largest);
            }
        }
    }
    if (left_out) return error.SkipZigTest;
}

test "a chunk of points equals each point alone, bitwise, in every entry" {
    // Oracle: the same entry on each point as a chunk of one, as the core
    // calls it when a batch's chunk ends there; elements never read their
    // neighbours, so where the core cuts a batch cannot move a bit.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x1a4e);
    const Case = struct { entry: *const fn (*const abi.Chunk) callconv(.c) abi.Flags, input_count: usize, output_count: usize, limit: bool = false };
    for (production) |kind| {
        const record = device.layoutOf(kind);
        const entries = device.entriesOf(kind);
        const card = try defaultCard(gpa, kind);
        defer gpa.free(card);
        const n: usize = record.unknown_count;
        var cases: [4]Case = undefined;
        var case_count: usize = 0;
        for ([_]Case{
            .{ .entry = entries.linearize, .input_count = inputCount(record), .output_count = record.linearize_count },
            .{ .entry = entries.noise, .input_count = inputCount(record), .output_count = 2 * @as(usize, record.generator_count) },
            .{ .entry = entries.accept, .input_count = inputCount(record), .output_count = record.state_count },
            .{ .entry = entries.limit, .input_count = 2 * n + record.field_count, .output_count = n, .limit = true },
        }) |case| {
            if (case.output_count == 0 or (case.limit and !record.limits)) continue;
            cases[case_count] = case;
            case_count += 1;
        }
        for (cases[0..case_count]) |case| {
            var points: [4][columns_max]f64 = undefined;
            inputs(record, &points, prng.random());
            if (case.limit) for (&points) |*point| {
                // `limit` reads the iterate, the previous point, then the fields.
                for (point[n..][0..n]) |*value| value.* = 1.2 * prng.random().float(f64);
                @memcpy(point[2 * n ..][0..record.field_count], record.field_defaults[0..record.field_count]);
            };
            var together: [4][columns_max]f64 = undefined;
            call(case.entry, card, &points, case.input_count, &together, case.output_count);
            for (points, together) |point, wide| {
                var alone: [1][columns_max]f64 = undefined;
                call(case.entry, card, &.{point}, case.input_count, &alone, case.output_count);
                for (alone[0][0..case.output_count], wide[0..case.output_count]) |expected, value| {
                    try testing.expectEqual(@as(u64, @bitCast(expected)), @as(u64, @bitCast(value)));
                }
            }
        }
    }
}

test "a point a device accepts moves none of its own charges" {
    // Oracle: a charge is a function of the path to a point, and accepting the point adds
    // nothing to the path. A device that remembered the point before, a step late, would
    // answer with another charge, which over the next step is a current that grows as the
    // step shrinks (DECISIONS M6). Four points one after another, from the default state.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xacce);
    var remembering: u32 = 0;
    for (production) |kind| {
        const record = device.layoutOf(kind);
        if (record.state_count == 0) continue;
        remembering += 1;
        const card = try defaultCard(gpa, kind);
        defer gpa.free(card);
        const state = @as(usize, record.unknown_count) + record.field_count;
        for (0..16) |_| {
            var in: [1][columns_max]f64 = undefined;
            inputs(record, &in, prng.random());
            for (0..4) |_| {
                for (in[0][0..record.unknown_count]) |*value| value.* = 5 * prng.random().float(f64);
                var before: [1][columns_max]f64 = undefined;
                var after: [1][columns_max]f64 = undefined;
                var accepted: [1][columns_max]f64 = undefined;
                call(device.entriesOf(kind).linearize, card, &in, inputCount(record), &before, record.linearize_count);
                call(device.entriesOf(kind).accept, card, &in, inputCount(record), &accepted, record.state_count);
                @memcpy(in[0][state..][0..record.state_count], accepted[0][0..record.state_count]);
                call(device.entriesOf(kind).linearize, card, &in, inputCount(record), &after, record.linearize_count);
                for (record.outputs[0..record.linearize_count], 0..) |output, index| if (output.plane == .q) {
                    testing.expectApproxEqAbs(before[0][index], after[0][index], 1e-12 * @abs(before[0][index]) + 1e-26) catch |failure| {
                        std.debug.print("{t}: charge {d}\n", .{ kind, output.row });
                        return failure;
                    };
                };
            }
        }
    }
    // MOS1's gate charge at the least.
    try testing.expect(remembering >= 1);
}

test "a production model's DC pattern holds every DC partial at random biases, and BSIM4's gate carries none" {
    // Oracle: the one-point `linearize` entry's Jacobian at 64 random
    // biases per model, VerA's dual family, which shares no code with the
    // structure family behind `dc_pattern`: a nonzero partial outside the
    // pattern is a DC edge it misses. The pattern stays inside the staged
    // outputs, both closed over the card's merges (one value in the
    // circuit). BSIM4's round-4 card sets no gate current (`igcmod` and
    // `igbmod` at their default 0), so ngspice's BSIM4 loads no DC current
    // at its gate: the rows of the gate and the internal gate (unknowns 1
    // and 6) are empty.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xdc9a);
    for (production) |kind| {
        const record = device.layoutOf(kind);
        const card = try defaultCard(gpa, kind);
        defer gpa.free(card);
        var rows: [64]u64 = @splat(0);
        device.entriesOf(kind).dc_pattern(card.ptr, &rows);
        // The staged columns of each row, closed over the card's merges as the pattern is.
        var roots: [64]u8 = undefined;
        _ = device.mergesOf(kind, card, roots[0..record.unknown_count]);
        var staged: [64]u64 = @splat(0);
        for (record.outputs[0..record.linearize_count]) |output| {
            if (output.plane != .g) continue;
            for (0..record.unknown_count) |unknown| if (roots[unknown] == roots[output.column]) {
                staged[output.row] |= @as(u64, 1) << @intCast(unknown);
            };
            // A kernel's reference has the row and column the others leave it.
            if (record.floating >> @intCast(output.column) & 1 != 0) staged[output.row] |= @as(u64, 1) << @intCast(record.reference);
            if (record.floating >> @intCast(output.row) & 1 != 0) staged[record.reference] |= staged[output.row];
        }
        for (rows[0..record.unknown_count], staged[0..record.unknown_count]) |row, structural| try testing.expect(row & ~structural == 0);
        for (0..64) |_| {
            var in: [1][columns_max]f64 = undefined;
            inputs(record, &in, prng.random());
            var out: [1][columns_max]f64 = undefined;
            call(device.entriesOf(kind).linearize, card, &in, inputCount(record), &out, record.linearize_count);
            for (record.outputs[0..record.linearize_count], out[0][0..record.linearize_count]) |output, value| {
                if (output.plane != .g or value == 0) continue;
                testing.expect(rows[output.row] >> @intCast(output.column) & 1 != 0) catch |failure| {
                    std.debug.print("{s}: row {d} depends on {d} at DC\n", .{ @tagName(kind), output.row, output.column });
                    return failure;
                };
            }
        }
        if (kind == .bsim4va) {
            try testing.expectEqual(@as(u64, 0), rows[1]);
            try testing.expectEqual(@as(u64, 0), rows[6]);
        }
    }
}

test "BSIM4's cold start is ngspice's MODEINITJCT in each card's polarity" {
    // Oracle: ngspice 45.2 `b4ld.c`, MODEINITJCT with no initial
    // conditions: vds = 0.1, vbs = 0 and vgs = type * vth0 + 0.1, in the
    // card's normalised frame, so V(d,s) = 0.1 type and V(g,s) = type (type
    // vth0 + 0.1); the round-4 cards' vth0 are 0.3 and -0.35, with no
    // binning. VerA's seed sets the internal drain, source, gate and bulk
    // nodes (unknowns 4, 5, 6 and 8).
    const gpa = testing.allocator;
    const record = device.layoutOf(.bsim4va);
    try testing.expectEqual(@as(u64, 0x170), record.seeds);
    for ([_]struct { card: circuits.Card, sign: f64, vth0: f64 }{
        .{ .card = cards.bsim4_nch, .sign = 1, .vth0 = 0.3 },
        .{ .card = cards.bsim4_pch, .sign = -1, .vth0 = -0.35 },
    }) |case| {
        const geometry: []const device.Parameter = &.{ .{ .name = "w", .value = 1e-6 }, .{ .name = "l", .value = 1e-7 } };
        const card = try device.prepare(gpa, .bsim4va, case.card.parameters, geometry);
        defer gpa.free(card);
        var fields: [16][1]f64 = undefined;
        var field_pointers: [16][*]const f64 = undefined;
        for (0..record.field_count) |index| {
            fields[index][0] = record.field_defaults[index];
            field_pointers[index] = &fields[index];
        }
        var point: [64][1]f64 = undefined;
        var point_pointers: [64][*]f64 = undefined;
        for (&point, &point_pointers) |*column, *pointer| {
            column[0] = std.math.nan(f64);
            pointer.* = column;
        }
        _ = device.entriesOf(.bsim4va).seed(&.{ .inputs = &field_pointers, .outputs = &point_pointers, .card = card.ptr, .first = 0, .end = 1 });
        const drain = point[4][0];
        const source = point[5][0];
        try testing.expectApproxEqAbs(0.1 * case.sign, drain - source, 1e-15);
        try testing.expectApproxEqAbs(case.sign * (case.sign * case.vth0 + 0.1), point[6][0] - source, 1e-12);
        try testing.expectEqual(@as(f64, 0), point[8][0] - source);
        try testing.expect(std.math.isNan(point[0][0]));
    }
}

test "a HEMT's currents, charges and partials are numbers wherever its terminals stand, up to 30 V" {
    // Oracle: the device: a finite voltage has a finite current, a finite charge, and finite slopes of both. Far below
    // threshold the channel's charge underflows, and a slope that divides by its square is none. The card of ngspice's own
    // inverter (`tests/hfet/inverter.cir`).
    var prng: std.Random.DefaultPrng = .init(0x30);
    const parameters = [_]device.Parameter{
        .{ .name = "rd", .value = 60 },       .{ .name = "rs", .value = 60 },       .{ .name = "m", .value = 2.57 },
        .{ .name = "lambda", .value = 0.17 }, .{ .name = "vs", .value = 1.5e5 },    .{ .name = "mu", .value = 0.385 },
        .{ .name = "vto", .value = 0.3 },     .{ .name = "eta", .value = 1.32 },    .{ .name = "sigma0", .value = 0.04 },
        .{ .name = "vsigma", .value = 0.1 },  .{ .name = "vsigmat", .value = 0.3 }, .{ .name = "nmax", .value = 6e15 },
    };
    for ([_][]const u8{ "hfet1", "hfet2" }) |name| {
        const kind = std.meta.stringToEnum(device.Kind, name) orelse continue; // built with other models
        const card = try device.prepare(testing.allocator, kind, &parameters, &.{ .{ .name = "l", .value = 1e-6 }, .{ .name = "w", .value = 1e-5 } });
        defer testing.allocator.free(card);
        const record = device.layoutOf(kind);
        for (0..4000) |point| {
            var in: [1][columns_max]f64 = undefined;
            inputs(record, &in, prng.random());
            for (in[0][0..record.unknown_count]) |*volts| volts.* = 60 * prng.random().float(f64) - 30;
            var out: [1][columns_max]f64 = undefined;
            call(device.entriesOf(kind).linearize, card, &in, inputCount(record), &out, record.linearize_count);
            for (record.outputs[0..record.linearize_count], out[0][0..record.linearize_count]) |output, value| {
                errdefer std.debug.print("{s}, point {d}: {t} of row {d}, column {d} is {d} at {any}\n", .{ name, point, output.plane, output.row, output.column, value, in[0][0..record.unknown_count] });
                try testing.expect(std.math.isFinite(value));
            }
        }
    }
}

test "a MESFET or a HEMT has a node inside for each resistance its card gives, and none for the others" {
    // Oracle: ngspice 47's `mesasetup.c` and `hfetsetup.c`, which make a node where the resistance is not 0 and take the
    // outer one where it is.
    const Case = struct { []const u8, []const device.Parameter, usize };
    const rd: device.Parameter = .{ .name = "rd", .value = 20 };
    const rs: device.Parameter = .{ .name = "rs", .value = 20 };
    const rg: device.Parameter = .{ .name = "rg", .value = 5 };
    var left_out = false;
    for ([_]Case{
        .{ "mesa", &.{}, 0 },
        .{ "mesa", &.{ rd, rs }, 2 },
        .{ "mesa", &.{ rd, rs, rg, .{ .name = "ri", .value = 1 }, .{ .name = "rf", .value = 1 } }, 5 },
        .{ "hfet1", &.{}, 0 },
        .{ "hfet1", &.{ rd, rs }, 2 },
        .{ "hfet1", &.{ rd, rs, rg }, 3 },
    }) |case| {
        const kind = std.meta.stringToEnum(device.Kind, case[0]) orelse {
            left_out = true; // built with other models
            continue;
        };
        const card = try device.prepare(testing.allocator, kind, case[1], &.{});
        defer testing.allocator.free(card);
        const record = device.layoutOf(kind);
        var roots: [64]u8 = undefined;
        _ = device.mergesOf(kind, card, roots[0..record.unknown_count]);
        var inside: usize = 0;
        for (roots[record.terminal_count..record.unknown_count], record.terminal_count..) |root, unknown| inside += @intFromBool(root == unknown);
        errdefer std.debug.print("{s} with {d} resistances\n", .{ case[0], case[1].len });
        try testing.expectEqual(case[2], inside);
    }
    if (left_out) return error.SkipZigTest;
}

test "a card is refused through the library for a name, a fraction or a range the model does not take" {
    // Oracle: the models' own declarations. bsim4va.va: no parameter `vth9`; `capmod` an
    // integer; its instance has `mfactor` but no `vth9`. diode.va: `n` above zero.
    const gpa = testing.allocator;
    try testing.expectError(error.UnknownParameter, device.prepare(gpa, .bsim4va, &.{.{ .name = "vth9", .value = 0.3 }}, &.{}));
    try testing.expectError(error.NotAnInteger, device.prepare(gpa, .bsim4va, &.{.{ .name = "capmod", .value = 1.5 }}, &.{}));
    try testing.expectError(error.OutOfRange, device.prepare(gpa, .diode, &.{.{ .name = "n", .value = 0 }}, &.{}));
    const card = try device.prepare(gpa, .bsim4va, &.{.{ .name = "U0", .value = 0.03 }}, &.{});
    defer gpa.free(card);
    var builder: Builder = try .init(gpa, .{ .nodes = 1, .name_bytes = 1, .batches = 1 });
    defer builder.deinit();
    const a = builder.node("a");
    const batch = try device.productionCard(&builder, .bsim4va, card, 2);
    try testing.expectError(error.UnknownParameter, batch.instance(&builder, &.{ a, a, a, a }, &.{.{ .name = "vth9", .value = 1 }}));
    try batch.instance(&builder, &.{ a, a, a, a }, &.{.{ .name = "MFACTOR", .value = 2 }});
}

test "a BSIM4 card is refused where ngspice calls it fatal, and nowhere else" {
    // Oracle: ngspice 47, asked row by row (the fixture): on the card's own number, on the number of the size at hand, on
    // what the model works out, and cards beside them that it runs.
    const gpa = testing.allocator;
    var off: u32 = 0;
    for (fatals) |row| {
        const size = [_]device.Parameter{ .{ .name = "w", .value = 1e-6 }, .{ .name = "l", .value = 1e-7 } };
        const said = try std.mem.concat(gpa, device.Parameter, &.{ &size, row.parameters });
        defer gpa.free(said);
        const taken = if (device.prepare(gpa, .bsim4va, circuits.cards.bsim4_nch.parameters, said)) |card| taken: {
            gpa.free(card);
            break :taken true;
        } else |failure| refused: {
            try testing.expectEqual(error.OutOfRange, failure);
            break :refused false;
        };
        if (taken == (row.refused == null)) continue;
        off += 1;
        std.debug.print("{s}: {s} here, ngspice: {s}\n", .{ row.card, if (taken) "taken" else "refused", row.refused orelse "runs" });
    }
    try testing.expectEqual(0, off);
}

test "every production model's layout passes the start check, and a record that disagrees with this core is refused" {
    // Oracle: the ABI's own description (`model_abi`): its version and record
    // sizes, the model's name in its symbols, and the bounds of every list
    // the core indexes. Each mutation is one way a library built from
    // another ABI or another model would mislead the core's allocation.
    // And the models' text: a current source is a function of time alone, so it remembers nothing between two points;
    // a coil's third unknown is its current; BSIM4 has four terminals,
    // seven internal nodes, then a current for each of its seven branches of zero volts, which every card merges.
    for (production) |kind| {
        const record = device.layoutOf(kind);
        try device.checkLayout(device.productionOf(kind).?, record);
        try testing.expectEqual(@as(u64, 0), record.flows & ((@as(u64, 1) << @intCast(record.terminal_count)) - 1));
        if (std.mem.eql(u8, std.mem.span(record.name), "isource")) try testing.expectEqual(@as(u32, 0), record.state_count);
        if (std.mem.eql(u8, std.mem.span(record.name), "inductor")) try testing.expectEqual(@as(u64, 1 << 2), record.flows);
        if (std.mem.eql(u8, std.mem.span(record.name), "bsim4va")) try testing.expectEqual(@as(u64, 0x7f << 11) & (@as(u64, 1) << @intCast(record.unknown_count)) - 1, record.flows); // another compiler may need none of them
    }
    const index = device.productionOf(.bsim4va).?;
    const real = device.layoutOf(.bsim4va).*;
    var outputs: [columns_max]abi.Output = undefined;
    @memcpy(outputs[0..real.linearize_count], real.outputs[0..real.linearize_count]);
    var stamps: [64]abi.QStamp = undefined;
    @memcpy(stamps[0..real.q_stamp_count], real.q_stamps[0..real.q_stamp_count]);
    const Mutation = enum { version, older, layout_bytes, chunk_bytes, name, output_row, stamp_site, first_output, return_row, no_return, unsaid_state, jumped };
    for (std.enums.values(Mutation)) |mutation| {
        var record = real;
        record.outputs = &outputs;
        record.q_stamps = &stamps;
        defer @memcpy(outputs[0..real.linearize_count], real.outputs[0..real.linearize_count]);
        defer @memcpy(stamps[0..real.q_stamp_count], real.q_stamps[0..real.q_stamp_count]);
        switch (mutation) {
            .version => record.version += 1,
            .older => record.version = 14,
            .layout_bytes => record.layout_bytes -= 8,
            .chunk_bytes => record.chunk_bytes += 8,
            .name => record.name = "psp103",
            .output_row => outputs[real.row_count].row = real.unknown_count,
            .stamp_site => stamps[0].site = real.site_count,
            .first_output => outputs[0].plane = .g,
            .return_row => record.return_row = real.unknown_count,
            // ngspice bounds BSIM4's step by every node but the one its charges return to: which that is has to be said, never guessed.
            .no_return => record.return_row = abi.no_row,
            // It has five numbers of state.
            .unsaid_state => record.remembers = .none,
            .jumped => record.jumped = real.state_count,
        }
        testing.expectError(error.LibraryMismatch, device.checkLayout(index, &record)) catch |failure| {
            std.debug.print("mutation {s} passed the start check\n", .{@tagName(mutation)});
            return failure;
        };
    }
}

test "a model that carries nothing from step to step has no state, whatever VerA keeps for its host" {
    // Oracle: the generated files, read model by model on 26 December 2026: these three keep `bound_step` and
    // `discontinuity_order` alone, which are the host's, for their text has a `$error`; the other two carry variables of their own.
    var found: u32 = 0;
    for ([_][]const u8{ "bsimcmg", "mosvar", "r3_cmc", "bsim4va", "mos1" }, [_]bool{ false, false, false, true, true }) |name, carries| {
        const kind = std.meta.stringToEnum(device.Kind, name) orelse continue;
        found += 1;
        errdefer std.debug.print("{s}: {d} values\n", .{ name, device.layoutOf(kind).state_count });
        try testing.expectEqual(carries, device.layoutOf(kind).state_count > 0);
    }
    if (found == 0) return error.SkipZigTest;
}

test "committed state: accept writes pending only, an accepted end moves it, and the state put back gives the evaluation bit for bit" {
    // Oracle: a model of the state protocol (build brief 4.4). Evaluation
    // reads the committed plane alone, so the plane put back restores
    // every staged output bit for bit; a rejected step leaves the committed
    // plane as it was; an accepted one makes the pending plane committed.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var stateful: u32 = 0;
    for (production) |kind| if (device.layoutOf(kind).state_count > 0) {
        stateful += 1;
        const card = try defaultCard(gpa, kind);
        defer gpa.free(card);
        var circuit = built: {
            var builder: Builder = try .init(gpa, .{ .nodes = 8, .name_bytes = 8, .batches = 1 });
            errdefer builder.deinit();
            const batch = try device.productionCard(&builder, kind, card, 1);
            var terminals: [8]core.circuit.NodeId = undefined;
            const named = device.layoutOf(device.modelOfKernel(kind)).terminal_count;
            for (terminals[0..named], "abcdefgh"[0..named]) |*terminal, name| terminal.* = builder.node(&.{name});
            batch.tie(terminals[0..named]);
            try batch.instance(&builder, terminals[0..named], &.{});
            break :built try builder.finish();
        };
        defer circuit.deinit();
        var layout: assembly.Layout = try .init(gpa, &circuit);
        defer layout.deinit(gpa);
        var stage: assembly.Stage = try .init(gpa, &circuit, layout, 1, .none);
        defer stage.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 1);
        defer ledger.deinit(gpa);
        const site: assembly.Site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) };

        const first = try gpa.alloc(f64, layout.entry_count);
        defer gpa.free(first);
        const second = try gpa.alloc(f64, layout.entry_count);
        defer gpa.free(second);
        for (first, second, 0..) |*a, *b, entry| {
            a.* = 0.1 * @as(f64, @floatFromInt(entry % 7));
            b.* = 0.9 - 0.07 * @as(f64, @floatFromInt(entry % 5));
        }
        first[first.len - 1] = 0;
        second[second.len - 1] = 0;

        evaluateAll(&circuit, layout, &stage, first, &pool, site);
        const before = try gpa.dupe(f64, stage.cells);
        defer gpa.free(before);
        const saved = try gpa.dupe(f64, stage.state.committed);
        defer gpa.free(saved);

        assembly.accept(&circuit, layout, &stage, second, &pool, .w1, site);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(saved), std.mem.sliceAsBytes(stage.state.committed));
        stage.state.settle(&.{false});
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(saved), std.mem.sliceAsBytes(stage.state.pending));

        assembly.accept(&circuit, layout, &stage, second, &pool, .w1, site);
        const pending = try gpa.dupe(f64, stage.state.pending);
        defer gpa.free(pending);
        stage.state.settle(&.{true});
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(pending), std.mem.sliceAsBytes(stage.state.committed));

        @memcpy(stage.state.committed, saved);
        evaluateAll(&circuit, layout, &stage, first, &pool, site);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(before), std.mem.sliceAsBytes(stage.cells));
    };
    try testing.expect(stateful >= 1);
}

test "at a step's end a rejected lane keeps its device state bit for bit, and an accepted lane commits its point's" {
    // Oracle: the state protocol (build brief 4.4 and 4.7) on two lanes of
    // one stateful model: a copy of the committed plane taken before the
    // step, which a rejected lane must still hold after `acceptStep`, and
    // `accept` alone at the accepted lane's point, which that lane must hold.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var moved: u32 = 0;
    for (production) |kind| if (device.layoutOf(kind).state_count > 0) {
        const card = try defaultCard(gpa, kind);
        defer gpa.free(card);
        var circuit = built: {
            var builder: Builder = try .init(gpa, .{ .nodes = 8, .name_bytes = 8, .batches = 1 });
            errdefer builder.deinit();
            const batch = try device.productionCard(&builder, kind, card, 1);
            var terminals: [8]core.circuit.NodeId = undefined;
            const named = device.layoutOf(device.modelOfKernel(kind)).terminal_count;
            for (terminals[0..named], "abcdefgh"[0..named]) |*terminal, name| terminal.* = builder.node(&.{name});
            batch.tie(terminals[0..named]);
            try batch.instance(&builder, terminals[0..named], &.{});
            break :built try builder.finish();
        };
        defer circuit.deinit();
        var layout: assembly.Layout = try .init(gpa, &circuit);
        defer layout.deinit(gpa);
        var stage: assembly.Stage = try .init(gpa, &circuit, layout, 2, .none);
        defer stage.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 1);
        defer ledger.deinit(gpa);
        const site: assembly.Site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) };

        // Two points per lane, the ground entry zero in both.
        const first = try gpa.alloc(f64, 2 * layout.entry_count);
        defer gpa.free(first);
        const second = try gpa.alloc(f64, 2 * layout.entry_count);
        defer gpa.free(second);
        for (first, second, 0..) |*a, *b, at| {
            a.* = 0.1 * @as(f64, @floatFromInt(at % 7));
            b.* = 0.9 - 0.07 * @as(f64, @floatFromInt(at % 5));
        }
        @memset(first[first.len - 2 ..], 0);
        @memset(second[second.len - 2 ..], 0);

        // A step both lanes accept, so the planes hold state of their own.
        assembly.acceptStep(&circuit, layout, &stage, first, &.{ true, true }, &pool, .w1, site);
        const before = try gpa.dupe(f64, stage.state.committed);
        defer gpa.free(before);
        assembly.accept(&circuit, layout, &stage, second, &pool, .w1, site);
        const expected = try gpa.dupe(f64, stage.state.pending);
        defer gpa.free(expected);
        stage.state.settle(&.{ false, false });

        // The next step: lane 0 accepted, lane 1 rejected.
        assembly.acceptStep(&circuit, layout, &stage, second, &.{ true, false }, &pool, .w1, site);
        for (0..stage.state.committed.len / 2) |entry| {
            try testing.expectEqual(@as(u64, @bitCast(expected[2 * entry])), @as(u64, @bitCast(stage.state.committed[2 * entry])));
            try testing.expectEqual(@as(u64, @bitCast(before[2 * entry + 1])), @as(u64, @bitCast(stage.state.committed[2 * entry + 1])));
        }
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(stage.state.committed), std.mem.sliceAsBytes(stage.state.pending));
        moved += @intFromBool(!std.mem.eql(f64, before, stage.state.committed));
    };
    // mos1's charges move. BSIM4's one held variable does not at any card of these (DECISIONS VK10).
    try testing.expect(moved >= 1);
}

test "below threshold the gate's AC current is Meyer's capacitance, split between drain and source" {
    // Oracle: the closed form of `DEVqmeyer` in weak inversion, by ESpice's deck
    // `mos2_mos3_meyer_weak_inversion`: with cb = vgst Cox / (1.5 phi) + Cox / 3,
    // Cgd = 2 cb (1 - v^2 / (2 v - vds)^2) and Cgs = 2 cb (1 - (v - vds)^2 / (2 v - vds)^2) at
    // ngspice's von = 0.7861055 V and v = vdsat = 0.1068236 V (level 2), 0.1271265 V (level 3),
    // which ngspice 44.2 and 45 meet to 1e-4. The drain or the source moves, the gate is held.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const card_values = [_]device.Parameter{ .{ .name = "vto", .value = 0.62249 }, .{ .name = "gamma", .value = 0.639243 }, .{ .name = "phi", .value = 0.31 }, .{ .name = "tox", .value = 225e-10 }, .{ .name = "nsub", .value = 1.066e16 }, .{ .name = "nfs", .value = 4.55168e12 } };
    const width = 5e-6;
    const length = 1.25e-6;
    const vds = 0.01;
    for (production) |kind| {
        const saturation: f64 = if (std.mem.eql(u8, @tagName(kind), "mos2")) 0.1068236 else if (std.mem.eql(u8, @tagName(kind), "mos3")) 0.1271265 else continue;
        const oxide = 3.9 * 8.854214871e-12 / 225e-10 * width * length;
        const base = (0.68 - 0.7861055) * oxide / (1.5 * 0.31) + oxide / 3.0;
        const far = 2 * saturation - vds;
        const capacitances = [2]f64{ 2 * base * (1 - saturation * saturation / (far * far)), 2 * base * (1 - (saturation - vds) * (saturation - vds) / (far * far)) };
        const card = try device.prepare(gpa, kind, &card_values, &.{ .{ .name = "w", .value = width }, .{ .name = "l", .value = length } });
        defer gpa.free(card);
        var b: Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 3, .voltage_sources = 3, .batches = 1 });
        const drain = b.node("d");
        const gate = b.node("g");
        const source = b.node("s");
        b.voltageSource(drain, ground, vds);
        b.voltageSource(source, ground, 0);
        b.voltageSource(gate, ground, 0.68);
        const transistor = try device.productionCard(&b, kind, card, 1);
        try transistor.instance(&b, &.{ drain, gate, source, ground }, &.{});
        var circuit = try b.finish();
        defer circuit.deinit();
        for (capacitances, 0..) |capacitance, driven| {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            var ledger: probe.Ledger = try .init(gpa, 1, 2);
            defer ledger.deinit(gpa);
            const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
                .circuit = &circuit,
                .queries = &.{.{ .analysis = run.tagOf("ac"), .params = 0 }},
                .parameters = .{ .op = &.{.{}}, .ac = &.{.{ .drives = &.{.{ .source = .from(@intCast(driven)) }}, .sweep = .{ .points = 1, .start = 1e6, .stop = 1e6 } }} },
                .machine = &machine,
            });
            // The frequency, then every unknown, real and imaginary: the gate's branch current is the last.
            const point = report.results[0].data[0 .. 2 * report.results[0].varnames.len];
            errdefer std.debug.print("{t}, driven at terminal {d}\n", .{ kind, driven });
            try testing.expectApproxEqRel(2 * std.math.pi * 1e6 * capacitance, point[point.len - 1], 1e-4);
        }
    }
}

test "a BSIM4 common-source amplifier's AC response is ngspice's own BSIM4's within the fixture's tolerance" {
    // Oracle: ngspice 47's own C BSIM4 on the round-4 card, the deck of
    // `fixtures/ngspice_ac.py`: the output phasor at 26 frequencies from
    // 1 MHz to 100 GHz, each within the fixture's relative tolerance of
    // its magnitude, and the operating point under it.
    const gpa = testing.allocator;
    const card = try device.prepare(gpa, .bsim4va, cards.bsim4_nch.parameters, &.{ .{ .name = "w", .value = 0.4e-6 }, .{ .name = "l", .value = 0.1e-6 }, .{ .name = "ad", .value = 0.1e-12 }, .{ .name = "as", .value = 0.1e-12 }, .{ .name = "pd", .value = 1.3e-6 }, .{ .name = "ps", .value = 1.3e-6 } });
    defer gpa.free(card);
    var circuit = built: {
        var builder: Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 2, .resistors = 1, .capacitors = 1, .batches = 1 });
        errdefer builder.deinit();
        const vdd = builder.node("vdd");
        const gate = builder.node("g");
        const out = builder.node("out");
        builder.voltageSource(vdd, ground, 1.2);
        builder.voltageSource(gate, ground, 0.8);
        builder.resistor(vdd, out, 10e3);
        builder.capacitor(out, ground, 10e-15);
        const m1 = try device.productionCard(&builder, .bsim4va, card, 1);
        try m1.instance(&builder, &.{ out, gate, ground, ground }, &.{});
        break :built try builder.finish();
    };
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const ac = analyses.Module(.ac);
    const sweep: ac.Params = .{ .drives = &.{.{ .source = .from(1) }}, .sweep = .{ .scale = .decade, .points = 5, .start = 1e6, .stop = 1e11 } };
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = &.{.{ .analysis = run.tagOf("ac"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .ac = &.{sweep} },
        .accuracy = circuits.tight,
        .machine = &machine,
    });
    const result = report.results[0];
    try testing.expectEqual(ac_fixture.points.len, result.npoints);
    // `out` is the third node made, so the third unknown; each column is a
    // real and an imaginary part, the frequency first.
    const out_column = 1 + 2;
    const stride = 2 * result.varnames.len;
    var worst: f64 = 0;
    for (ac_fixture.points, 0..) |point, index| {
        try testing.expectApproxEqRel(point.hertz, result.data[index * stride], 1e-12);
        const real = result.data[index * stride + 2 * out_column];
        const imaginary = result.data[index * stride + 2 * out_column + 1];
        const magnitude = std.math.hypot(point.real, point.imaginary);
        worst = @max(worst, std.math.hypot(real - point.real, imaginary - point.imaginary) / magnitude);
    }
    try testing.expect(worst <= ac_fixture.relative);
    // The point under the sweep, within the Newton tolerance of `tight`
    // (a relative 1e-10 of the output's 0.87 V).
    const point = try circuits.operatingPoint(gpa, arena.allocator(), &circuit, circuits.tight, &pool);
    try testing.expectApproxEqAbs(ac_fixture.operating_volts, circuits.voltageOf(point, "out"), 1e-10);
}
