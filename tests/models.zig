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

// ---- private ----

/// The card each model's own claims are checked at: BSIM4's from the
/// round-4 deck, and the model's defaults for the others, with a 1 um
/// square channel where the model has one. Caller frees it with `gpa`.
fn defaultCard(gpa: std.mem.Allocator, kind: device.Kind) ![]f64 {
    const geometry: []const device.Parameter = &.{ .{ .name = "w", .value = 1e-6 }, .{ .name = "l", .value = 1e-6 } };
    return switch (kind) {
        .bsim4va => device.prepare(gpa, kind, cards.bsim4_nch.parameters, geometry),
        .psp103, .mos1 => device.prepare(gpa, kind, &.{}, geometry),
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
fn call(entry: *const fn (*const abi.Chunk) callconv(.c) void, card: []const f64, points: []const [columns_max]f64, input_count: usize, out: [][columns_max]f64, output_count: usize) void {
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
    entry(&.{ .inputs = &in_pointers, .outputs = &out_pointers, .card = card.ptr, .first = 0, .end = points.len });
    for (out, 0..) |*row, element| for (0..output_count) |column| {
        row[column] = out_columns[column][element];
    };
}

/// The inputs of one evaluation of `record`: unknowns, fields and state.
fn inputCount(record: *const abi.Layout) usize {
    return @as(usize, record.unknown_count) + record.field_count + record.state_count;
}

/// The central difference, by its column and with step `h`, of the
/// residual-only output that `output` differentiates.
fn difference(kind: device.Kind, card: []const f64, in: [columns_max]f64, output: abi.Output, h: f64) f64 {
    const record = device.layoutOf(kind);
    var up = [1][columns_max]f64{in};
    var down = [1][columns_max]f64{in};
    up[0][output.column] += h;
    down[0][output.column] -= h;
    const plane: abi.Plane = if (output.plane == .g) .f else .q;
    const at = for (record.outputs[0..record.linearize_count], 0..) |candidate, index| {
        if (candidate.plane == plane and candidate.row == output.row) break residualPosition(record, index);
    } else unreachable;
    var high: [1][columns_max]f64 = undefined;
    var low: [1][columns_max]f64 = undefined;
    call(device.entriesOf(kind).residual, card, &up, inputCount(record), &high, record.residual_count);
    call(device.entriesOf(kind).residual, card, &down, inputCount(record), &low, record.residual_count);
    return (high[0][at] - low[0][at]) / (2 * h);
}

/// The position among `residual`'s outputs of `linearize`'s output `index`, an `f` or a `q`.
fn residualPosition(record: *const abi.Layout, index: usize) usize {
    var position: usize = 0;
    for (record.outputs[0..index]) |output| position += @intFromBool(output.plane == .f or output.plane == .q);
    return position;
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

test "every production model's derivatives match a central finite difference at random biases" {
    // Oracle: (f(x + h) - f(x - h)) / 2h of the residual-only entry, which
    // runs VerA's values-only family and shares no derivative code with the
    // lanes under test. A point where the differences at h and h / 4
    // disagree straddles a region boundary of the model; it is not compared,
    // and at most a quarter of the points may be such.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    for (production) |kind| {
        const record = device.layoutOf(kind);
        const card = try defaultCard(gpa, kind);
        defer gpa.free(card);
        const outputs = record.outputs[0..record.linearize_count];
        var smooth: u32 = 0;
        for (0..64) |_| {
            var in: [1][columns_max]f64 = undefined;
            inputs(record, &in, prng.random());
            var out: [1][columns_max]f64 = undefined;
            call(device.entriesOf(kind).linearize, card, &in, inputCount(record), &out, record.linearize_count);
            var scale: f64 = 1e-15;
            for (outputs, out[0][0..outputs.len]) |output, value| if (output.plane == .g or output.plane == .c) {
                scale = @max(scale, @abs(value));
            };
            const straddles = for (outputs) |output| {
                if (output.plane != .g and output.plane != .c) continue;
                const coarse = difference(kind, card, in[0], output, 1e-6);
                const fine = difference(kind, card, in[0], output, 0.25e-6);
                if (@abs(coarse - fine) > 1e-6 * scale) break true;
            } else false;
            if (straddles) continue;
            smooth += 1;
            for (outputs, out[0][0..outputs.len]) |output, value| {
                if (output.plane != .g and output.plane != .c) continue;
                const fine = difference(kind, card, in[0], output, 0.25e-6);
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
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xb17);
    for (production) |kind| {
        const record = device.layoutOf(kind);
        const card = try defaultCard(gpa, kind);
        defer gpa.free(card);
        for (0..32) |_| {
            var in: [1][columns_max]f64 = undefined;
            inputs(record, &in, prng.random());
            var full: [1][columns_max]f64 = undefined;
            var values: [1][columns_max]f64 = undefined;
            call(device.entriesOf(kind).linearize, card, &in, inputCount(record), &full, record.linearize_count);
            call(device.entriesOf(kind).residual, card, &in, inputCount(record), &values, record.residual_count);
            for (record.outputs[0..record.linearize_count], 0..) |output, index| {
                if (output.plane != .f and output.plane != .q) continue;
                try testing.expectEqual(@as(u64, @bitCast(full[0][index])), @as(u64, @bitCast(values[0][residualPosition(record, index)])));
            }
        }
    }
}

test "a chunk of points equals each point alone, bitwise, in every entry" {
    // Oracle: the same entry on each point as a chunk of one, as the core
    // calls it when a batch's chunk ends there; elements never read their
    // neighbours, so where the core cuts a batch cannot move a bit.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x1a4e);
    const Case = struct { entry: *const fn (*const abi.Chunk) callconv(.c) void, input_count: usize, output_count: usize, limit: bool = false };
    for (production) |kind| {
        const record = device.layoutOf(kind);
        const entries = device.entriesOf(kind);
        const card = try defaultCard(gpa, kind);
        defer gpa.free(card);
        const n: usize = record.unknown_count;
        var cases: [5]Case = undefined;
        var case_count: usize = 0;
        for ([_]Case{
            .{ .entry = entries.linearize, .input_count = inputCount(record), .output_count = record.linearize_count },
            .{ .entry = entries.residual, .input_count = inputCount(record), .output_count = record.residual_count },
            .{ .entry = entries.noise, .input_count = inputCount(record), .output_count = record.generator_count },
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

test "a card is refused through the library for a name, a fraction or a range the model does not take" {
    // Oracle: bsim4va.va's own declarations: no parameter `vth9`; `capmod` an
    // integer; `u0` from 0 to 1 (in m^2/Vs; 300 is a card in cm^2/Vs); and
    // its instance has `mfactor` but no `vth9`.
    const gpa = testing.allocator;
    try testing.expectError(error.UnknownParameter, device.prepare(gpa, .bsim4va, &.{.{ .name = "vth9", .value = 0.3 }}, &.{}));
    try testing.expectError(error.NotAnInteger, device.prepare(gpa, .bsim4va, &.{.{ .name = "capmod", .value = 1.5 }}, &.{}));
    try testing.expectError(error.OutOfRange, device.prepare(gpa, .bsim4va, &.{.{ .name = "u0", .value = 300 }}, &.{}));
    const card = try device.prepare(gpa, .bsim4va, &.{.{ .name = "U0", .value = 0.03 }}, &.{});
    defer gpa.free(card);
    var builder: Builder = try .init(gpa, .{ .nodes = 1, .name_bytes = 1, .batches = 1 });
    defer builder.deinit();
    const a = builder.node("a");
    const batch = try device.productionCard(&builder, .bsim4va, card, 2);
    try testing.expectError(error.UnknownParameter, batch.instance(&builder, &.{ a, a, a, a }, &.{.{ .name = "vth9", .value = 1 }}));
    try batch.instance(&builder, &.{ a, a, a, a }, &.{.{ .name = "MFACTOR", .value = 2 }});
}

test "every production model's layout passes the start check, and a record that disagrees with this core is refused" {
    // Oracle: the ABI's own description (`vera_abi`): its version and record
    // sizes, the model's name in its symbols, and the bounds of every list
    // the core indexes. Each mutation is one way a library built from
    // another ABI or another model would mislead the core's allocation.
    for (production) |kind| try device.checkLayout(device.productionOf(kind).?, device.layoutOf(kind));
    const index = device.productionOf(.bsim4va).?;
    const real = device.layoutOf(.bsim4va).*;
    var outputs: [columns_max]abi.Output = undefined;
    @memcpy(outputs[0..real.linearize_count], real.outputs[0..real.linearize_count]);
    var stamps: [64]abi.QStamp = undefined;
    @memcpy(stamps[0..real.q_stamp_count], real.q_stamps[0..real.q_stamp_count]);
    const Mutation = enum { version, layout_bytes, chunk_bytes, name, residual_count, output_row, stamp_site, first_output };
    for (std.enums.values(Mutation)) |mutation| {
        var record = real;
        record.outputs = &outputs;
        record.q_stamps = &stamps;
        defer @memcpy(outputs[0..real.linearize_count], real.outputs[0..real.linearize_count]);
        defer @memcpy(stamps[0..real.q_stamp_count], real.q_stamps[0..real.q_stamp_count]);
        switch (mutation) {
            .version => record.version += 1,
            .layout_bytes => record.layout_bytes -= 8,
            .chunk_bytes => record.chunk_bytes += 8,
            .name => record.name = "psp103",
            .residual_count => record.residual_count += 1,
            .output_row => outputs[real.row_count].row = real.unknown_count,
            .stamp_site => stamps[0].site = real.site_count,
            .first_output => outputs[0].plane = .g,
        }
        testing.expectError(error.LibraryMismatch, device.checkLayout(index, &record)) catch |failure| {
            std.debug.print("mutation {s} passed the start check\n", .{@tagName(mutation)});
            return failure;
        };
    }
}

test "committed state: accept writes pending only, commit moves it, a snapshot restores evaluation bit for bit" {
    // Oracle: a model of the state protocol (build brief 4.4). Evaluation
    // reads the committed plane alone, so restoring a snapshot restores
    // every staged output bit for bit; a discarded step leaves the committed
    // plane as it was; a commit makes the pending plane committed.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var stateful: u32 = 0;
    for (production) |kind| if (device.layoutOf(kind).state_count > 0) {
        stateful += 1;
        const record = device.layoutOf(kind);
        const card = try defaultCard(gpa, kind);
        defer gpa.free(card);
        var circuit = built: {
            var builder: Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 4, .batches = 1 });
            errdefer builder.deinit();
            const batch = try device.productionCard(&builder, kind, card, 1);
            var terminals: [4]core.circuit.NodeId = undefined;
            for (terminals[0..record.terminal_count], "abcd"[0..record.terminal_count]) |*terminal, name| terminal.* = builder.node(&.{name});
            try batch.instance(&builder, terminals[0..record.terminal_count], &.{});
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
    try testing.expect(stateful >= 1);
}

test "at a step's end a rejected lane keeps its device state bit for bit, and an accepted lane commits its point's" {
    // Oracle: the state protocol (build brief 4.4 and 4.7) on two lanes of
    // one stateful model: a snapshot of the committed plane taken before the
    // step, which a rejected lane must still hold after `acceptStep`, and
    // `accept` alone at the accepted lane's point, which that lane must hold.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var stateful: u32 = 0;
    for (production) |kind| if (device.layoutOf(kind).state_count > 0) {
        stateful += 1;
        const record = device.layoutOf(kind);
        const card = try defaultCard(gpa, kind);
        defer gpa.free(card);
        var circuit = built: {
            var builder: Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 4, .batches = 1 });
            errdefer builder.deinit();
            const batch = try device.productionCard(&builder, kind, card, 1);
            var terminals: [4]core.circuit.NodeId = undefined;
            for (terminals[0..record.terminal_count], "abcd"[0..record.terminal_count]) |*terminal, name| terminal.* = builder.node(&.{name});
            try batch.instance(&builder, terminals[0..record.terminal_count], &.{});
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
        stage.state.discard(&.{ true, true });

        // The next step: lane 0 accepted, lane 1 rejected.
        assembly.acceptStep(&circuit, layout, &stage, second, &.{ true, false }, &pool, .w1, site);
        for (0..stage.state.committed.len / 2) |entry| {
            try testing.expectEqual(@as(u64, @bitCast(expected[2 * entry])), @as(u64, @bitCast(stage.state.committed[2 * entry])));
            try testing.expectEqual(@as(u64, @bitCast(before[2 * entry + 1])), @as(u64, @bitCast(stage.state.committed[2 * entry + 1])));
        }
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(stage.state.committed), std.mem.sliceAsBytes(stage.state.pending));
        try testing.expect(!std.mem.eql(f64, before, stage.state.committed));
    };
    try testing.expect(stateful >= 1);
}

test "a BSIM4 common-source amplifier's AC response is ngspice's own BSIM4's within the fixture's tolerance" {
    // Oracle: ngspice 45.2's own C BSIM4 on the round-4 card, the deck of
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
    const sweep: ac.Params = .{ .source = .from(1), .sweep = .{ .scale = .decade, .points = 5, .start = 1e6, .stop = 1e11 } };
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

