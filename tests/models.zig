//! Suite: the production models through the mapping file, from the caller's
//! side. Cards from `tests/cards/` in; the contract's claims for every
//! production model of the build, their committed state, and operating
//! points of small BSIM4 and PSP103 circuits against ngspice out.
//! Cites: docs/DEVICE_INTERFACE.md sections 3, 4 and 6; docs/DECISIONS.md
//! M1 to M9; `fixtures/models/generate.py` (the operating-point oracles).
//!
//! Contents: tests, and the helpers only they use.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const kernel = @import("kernel");
const assembly = @import("assembly");
const circuits = @import("fixtures/models/circuits.zig");
const contract = device.contract;
const Evaluate = kernel.evaluate.Evaluate;
const Lanes = core.lanes.Lanes;
const Builder = core.circuit.Builder;
const ground = core.circuit.ground;
const cards = circuits.cards;

/// The production models of this build: every tag after the five hand-written ones.
const production = std.enums.values(device.Kind)[5..];

// ---- private ----

/// The card each model's own claims are checked at: BSIM4's from the
/// round-4 deck, and the model's defaults for the others, with a 1 um
/// square channel where the model has one.
fn defaultCard(comptime kind: device.Kind) device.CardError!device.Device(kind).Model {
    const geometry: []const device.Parameter = &.{ .{ .name = "w", .value = 1e-6 }, .{ .name = "l", .value = 1e-6 } };
    return switch (kind) {
        .bsim4va => device.model(kind, cards.bsim4_nch.parameters, geometry),
        .psp103, .mos1 => device.model(kind, &.{}, geometry),
        else => device.model(kind, &.{}, &.{}),
    };
}

/// A random kernel input: unknowns in 0 to 1.2 (volts, and amperes for a
/// branch flow), the instance fields and the state at their defaults.
fn inputs(comptime D: type, comptime count: usize, random: std.Random) [count]f64 {
    var in: [count]f64 = undefined;
    const n = contract.unknownCount(D);
    for (in[0..n]) |*value| value.* = 1.2 * random.float(f64);
    const fields = @typeInfo(D.Instance).@"struct".field_names;
    inline for (fields, n..) |field, at| in[at] = @field(D.Instance{}, field);
    inline for (comptime kernel.evaluate.stateNames(D), n + fields.len..) |field, at| in[at] = @field(D.State{}, field);
    return in;
}

/// The central difference, by its column and with step `h`, of the
/// residual-only output that `output` differentiates.
fn difference(comptime D: type, comptime Values: type, model: D.Model, in: anytype, output: contract.Output, h: f64) f64 {
    var up = in;
    var down = in;
    up[output.column] += h;
    down[output.column] -= h;
    const plane: contract.Plane = if (output.plane == .g) .f else .q;
    const at = for (Values.outputs, 0..) |candidate, index| {
        if (candidate.plane == plane and candidate.row == output.row) break index;
    } else unreachable;
    return (Values.body(Lanes(f64, 1), up, model)[at] - Values.body(Lanes(f64, 1), down, model)[at]) / (2 * h);
}

test "a BSIM4 inverter from its cards, at its operating point" {
    // Oracle: ngspice 45.2 loading the same bsim4va.va through OSDI
    // (`fixtures/models.zon`, circuit `bsim4_inverter_060`), within its tolerance.
    const gpa = testing.allocator;
    var builder: Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 2, .batches = 2 });
    errdefer builder.deinit();
    const vdd = builder.node("vdd");
    const in = builder.node("in");
    const out = builder.node("out");
    builder.voltageSource(vdd, ground, 1.2);
    builder.voltageSource(in, ground, 0.6);
    const n = try device.card(&builder, .bsim4va, try device.model(.bsim4va, cards.bsim4_nch.parameters, &.{ .{ .name = "w", .value = 0.4e-6 }, .{ .name = "l", .value = 0.1e-6 } }), 1);
    n.instance(&builder, .{ out, in, ground, ground }, .{});
    const p = try device.card(&builder, .bsim4va, try device.model(.bsim4va, cards.bsim4_pch.parameters, &.{ .{ .name = "w", .value = 0.8e-6 }, .{ .name = "l", .value = 0.1e-6 } }), 1);
    p.instance(&builder, .{ out, in, vdd, vdd }, .{});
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
    // Oracles, per circuit (`fixtures/models.zon`): ngspice 45.2 loading the
    // same `.va` through OSDI, and for BSIM4 also ngspice's own C BSIM4 on the
    // deck's original card. Tolerances are the fixture's, from ngspice's
    // reltol 1e-10 and vntol 1e-13. The rung of the continuation ladder each
    // converges on is the one ngspice's log shows: plain Newton for all but
    // `psp103_chain` and `psp103_pair`, which take dynamic gmin stepping.
    // The circuits of `circuits.gaps` are known-gap checks instead.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    for (circuits.gaps) |name| _ = circuits.exampleNamed(name, "osdi");
    for (circuits.fixture.circuits) |example| {
        for (circuits.gaps) |name| {
            if (std.mem.eql(u8, name, example.name)) break;
        } else try circuits.expectOperatingPoint(gpa, &pool, example);
    }
}

test "a chain whose transistors share two cards matches the chain with a card per transistor" {
    // Oracle: ngspice 45.2 through OSDI on the fixture's `bsim4_chain`, which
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
    const geometry_n = example.devices[1].geometry;
    const geometry_p = example.devices[0].geometry;
    const downs = try device.card(&builder, .bsim4va, try device.model(.bsim4va, cards.bsim4_nch.parameters, geometry_n), 5);
    const ups = try device.card(&builder, .bsim4va, try device.model(.bsim4va, cards.bsim4_pch.parameters, geometry_p), 5);
    for (nodes[0..5], nodes[1..6]) |input, output| {
        downs.instance(&builder, .{ output, input, ground, ground }, .{});
        ups.instance(&builder, .{ output, input, vdd, vdd }, .{});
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

test "every production model's derivatives match a central finite difference at random biases" {
    // Oracle: (f(x + h) - f(x - h)) / 2h of the residual-only kernel, which
    // runs VerA's values-only family and shares no derivative code with the
    // lanes under test. A point where the differences at h and h / 4
    // disagree straddles a region boundary of the model; it is not compared,
    // and at most a quarter of the points may be such.
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    inline for (production) |kind| {
        const D = device.Device(kind);
        const model = try defaultCard(kind);
        const Full = Evaluate(D, .linearize);
        const Values = Evaluate(D, .residual);
        var smooth: u32 = 0;
        for (0..64) |_| {
            const in = inputs(D, Full.input_count, prng.random());
            const out = Full.body(Lanes(f64, 1), in, model);
            var scale: f64 = 1e-15;
            for (Full.outputs, out) |output, value| if (output.plane == .g or output.plane == .c) {
                scale = @max(scale, @abs(value));
            };
            const straddles = for (Full.outputs) |output| {
                if (output.plane != .g and output.plane != .c) continue;
                const coarse = difference(D, Values, model, in, output, 1e-6);
                const fine = difference(D, Values, model, in, output, 0.25e-6);
                if (@abs(coarse - fine) > 1e-6 * scale) break true;
            } else false;
            if (straddles) continue;
            smooth += 1;
            for (Full.outputs, out) |output, value| {
                if (output.plane != .g and output.plane != .c) continue;
                const fine = difference(D, Values, model, in, output, 0.25e-6);
                testing.expectApproxEqAbs(fine, value, 1e-6 * scale + 1e-4 * @abs(value)) catch |failure| {
                    std.debug.print("{s}: {s} {d} by {d}\n", .{ @tagName(kind), @tagName(output.plane), output.row, output.column });
                    return failure;
                };
            }
        }
        try testing.expect(smooth >= 48);
    }
}

test "the residual-only mode equals the values of the full evaluation, bitwise" {
    // Oracle: the full evaluation, whose values VerA computes in a family
    // that carries every lane; the residual-only one carries the `ddx` lanes only.
    var prng: std.Random.DefaultPrng = .init(0xb17);
    inline for (production) |kind| {
        const D = device.Device(kind);
        const model = try defaultCard(kind);
        const Full = Evaluate(D, .linearize);
        const Values = Evaluate(D, .residual);
        for (0..32) |_| {
            const in = inputs(D, Full.input_count, prng.random());
            const full = Full.body(Lanes(f64, 1), in, model);
            const values = Values.body(Lanes(f64, 1), in, model);
            for (Values.outputs, values) |output, value| {
                const at = for (Full.outputs, 0..) |candidate, index| {
                    if (std.meta.eql(candidate, output)) break index;
                } else unreachable;
                try testing.expectEqual(@as(u64, @bitCast(full[at])), @as(u64, @bitCast(value)));
            }
        }
    }
}

test "every width equals the width-1 instantiation, lane by lane, bitwise" {
    // Oracle: the width-1 kernel body at each lane's point alone.
    var prng: std.Random.DefaultPrng = .init(0x1a4e);
    inline for (production) |kind| {
        const D = device.Device(kind);
        const model = try defaultCard(kind);
        inline for (.{ contract.Mode.linearize, contract.Mode.residual }) |mode| {
            const K = Evaluate(D, mode);
            const F = Lanes(f64, 4);
            var points: [4][K.input_count]f64 = undefined;
            for (&points) |*point| point.* = inputs(D, K.input_count, prng.random());
            var wide: [K.input_count]F.V = undefined;
            for (&wide, 0..) |*column, input| column.* = .{ points[0][input], points[1][input], points[2][input], points[3][input] };
            const out = K.body(F, wide, model);
            for (points, 0..) |point, lane| {
                const alone = K.body(Lanes(f64, 1), point, model);
                for (alone, out) |expected, column| {
                    const lanes: [4]f64 = column;
                    try testing.expectEqual(@as(u64, @bitCast(expected)), @as(u64, @bitCast(lanes[lane])));
                }
            }
        }
    }
}

test "a card is refused for a name, a fraction or a range the model does not take" {
    // Oracle: bsim4va.va's own declarations: no parameter `vth9`; `capmod` an
    // integer; `u0` from 0 to 1 (in m^2/Vs; 300 is a card in cm^2/Vs).
    try testing.expectError(error.UnknownParameter, device.model(.bsim4va, &.{.{ .name = "vth9", .value = 0.3 }}, &.{}));
    try testing.expectError(error.NotAnInteger, device.model(.bsim4va, &.{.{ .name = "capmod", .value = 1.5 }}, &.{}));
    try testing.expectError(error.OutOfRange, device.model(.bsim4va, &.{.{ .name = "u0", .value = 300 }}, &.{}));
    _ = try device.model(.bsim4va, &.{.{ .name = "U0", .value = 0.03 }}, &.{});
}

test "committed state: accept writes pending only, commit moves it, a snapshot restores evaluation bit for bit" {
    // Oracle: a model of the state protocol (build brief 4.4). Evaluation
    // reads the committed plane alone, so restoring a snapshot restores
    // every staged output bit for bit; a discarded step leaves the committed
    // plane as it was; a commit makes the pending plane committed.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    inline for (production) |kind| if (comptime kernel.evaluate.stateNames(device.Device(kind)).len > 0) {
        const D = device.Device(kind);
        var builder: Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 4, .batches = 1 });
        errdefer builder.deinit();
        const batch = try device.card(&builder, kind, try defaultCard(kind), 1);
        var terminals: [D.terminal_count]core.circuit.NodeId = undefined;
        for (&terminals, "abcd"[0..D.terminal_count]) |*terminal, name| terminal.* = builder.node(&.{name});
        batch.instance(&builder, terminals, .{});
        var circuit = try builder.finish();
        defer circuit.deinit();
        var layout: assembly.Layout = try .init(gpa, &circuit);
        defer layout.deinit(gpa);
        var stage: assembly.Stage = try .init(gpa, &circuit, layout, 1);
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

        assembly.evaluate(.linearize, &circuit, layout, &stage, first, &pool, .w1, site);
        const before = try gpa.dupe(f64, stage.cells);
        defer gpa.free(before);
        const saved = try gpa.dupe(f64, stage.state.committed);
        defer gpa.free(saved);

        assembly.accept(&circuit, layout, &stage, second, &pool, .w1, site);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(saved), std.mem.sliceAsBytes(stage.state.committed));
        stage.state.discard(&.{true});
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(saved), std.mem.sliceAsBytes(stage.state.pending));

        assembly.accept(&circuit, layout, &stage, second, &pool, .w1, site);
        const pending = try gpa.dupe(f64, stage.state.pending);
        defer gpa.free(pending);
        stage.state.commit(&.{true});
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(pending), std.mem.sliceAsBytes(stage.state.committed));

        stage.state.restore(saved);
        assembly.evaluate(.linearize, &circuit, layout, &stage, first, &pool, .w1, site);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(before), std.mem.sliceAsBytes(stage.cells));
    };
}
