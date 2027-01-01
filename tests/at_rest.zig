//! Suite: every device model of the build at rest, in a circuit whose
//! terminals stand level behind resistors, but for a gate, which draws
//! nothing. Two things are known there without a simulator. The noise of a
//! node is `4 k T Re Z` of it (Nyquist), which holds `noise` against `ac`;
//! the models that say otherwise do so by their own formulas, C's, and stand
//! here with their number, so that another one is seen. And the impedance
//! is that of a hair's breadth to one side: where the two sides of a `max()`
//! or of a clamp are equal, a slope may be of neither (docs/DECISIONS.md M13).
//! Cites: H. Nyquist, Phys. Rev. 32 (1928) 110.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const plan = @import("plan");
const probe = @import("probe");
const run = @import("run");

const ground = core.circuit.ground;
const P = device.Parameter;

const Complex = std.math.Complex(f64);

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// The size of the MOS cards below, in metres.
const size = [_]P{ .{ .name = "w", .value = 2e-5 }, .{ .name = "l", .value = 1e-6 } };

/// BSIM1 with its threshold under 0 V, without its weak inversion but for `n0`.
const bsim1 = size ++ [_]P{ .{ .name = "vfb", .value = -1.5 }, .{ .name = "phi", .value = 0.7 }, .{ .name = "k1", .value = 0.5 }, .{ .name = "muz", .value = 600 }, .{ .name = "mus", .value = 650 }, .{ .name = "tox", .value = 0.02 }, .{ .name = "vdd", .value = 5 } };

/// Cards beside each kind's defaults, where those carry no current at rest that is worth a noise.
const cards = [_]struct { []const u8, []const P }{
    .{ "bsim1", &(bsim1 ++ .{P{ .name = "n0", .value = 200 }}) },
    .{ "bsim1", &(bsim1 ++ .{P{ .name = "n0", .value = 1.4 }}) },
    .{ "bsim3", &(size ++ .{ P{ .name = "noimod", .value = 2 }, P{ .name = "rdsw", .value = 500 } }) },
    .{ "bsim4va", &(size ++ .{P{ .name = "tnoimod", .value = 1 }}) },
    .{ "diode", &.{.{ .name = "is", .value = 1e-6 }} },
    .{ "gummel_poon", &.{.{ .name = "is", .value = 1e-6 }} },
    .{ "vbic13_4t", &.{.{ .name = "is", .value = 1e-6 }} },
};

/// The volts behind the second terminal's resistor: a transistor's gate on, off and between. Where a current goes in there, the circuit is not at rest.
const gates = [_]f64{ 0, 1.5, -1.5, 5, -5 };

/// The frequencies the impedance is looked at; the noise is of the first.
const hertz = [2]f64{ 1e3, 1e9 };

/// The noise over Nyquist's of the kinds and cards (0 for the defaults) that have another, the furthest of the gates. A source that a current
/// controls is no passive thing, and Nyquist says nothing of it.
const shares = [_]struct { []const u8, usize, f64 }{
    .{ "asmesd", 0, 1.0037 },  .{ "asmesd_dio", 0, 1.0037 }, .{ "b3soidd", 0, 0.8977 }, .{ "b3soifd", 0, 0.8956 },     .{ "bsim1", 1, 0.7921 },
    .{ "bsim2", 0, 0.6565 },   .{ "bsim3", 0, 0.8865 },      .{ "bsim3", 3, 0.9987 },   .{ "bsim4va", 0, 1.0022 },     .{ "bsim4va", 4, 0.9993 },
    .{ "bsimcmg", 0, 1.0094 }, .{ "cccs", 0, 2.4286 },       .{ "diode", 5, 0.7549 },   .{ "gummel_poon", 6, 0.6226 }, .{ "hfet1", 0, 0.9672 },
    .{ "hfet2", 0, 0.9672 },   .{ "jfet", 0, 0.6656 },       .{ "jfet2", 0, 0.6656 },   .{ "mes", 0, 0.8314 },         .{ "mesa", 0, 0.9624 },
    .{ "mos1", 0, 0.6656 },    .{ "mos2", 0, 0.6632 },       .{ "mos3", 0, 0.6632 },    .{ "mos6", 0, 0.6588 },        .{ "mos9", 0, 0.6632 },
    .{ "psp103", 0, 1.0030 },  .{ "psp103t", 0, 1.0030 },    .{ "psp104", 0, 1.0036 },  .{ "psp104t", 0, 1.0036 }, .{ "psp103_nqs", 0, 1.0030 }, .{ "psp104_nqs", 0, 1.0036 },     .{ "vbic13_4t", 7, 0.7694 },
    .{ "vdmos", 0, 0.9940 },
    // HiSIM2 has its channel's thermal noise only where a card says `cothrml=1`; ngspice 47's own C gives the same noise at rest to six digits.
      .{ "hisim2_va", 0, 0.6616 },
};

/// The kinds and cards whose curve is another a nanovolt from rest, by how much of the admittance; all are so in ngspice 47. Under its
/// threshold the power MOS saturates at 3e-8 V. BSIM3-SOI DD has a slope of its own at 0 V alone, 2.7e-3 from that of a picovolt. The weak
/// inversion of BSIM1 brings some microamperes within 1e-7 V, where ngspice has a jump (M23), so its slope has begun to fall at 1e-9 V.
/// BSIM2 goes near and under its threshold by the root of the drain's volts. BSIM1 has a second corner there, where the bulk stands at the
/// source's volts: its capacitances are those of a drain over the source and a source over the bulk, which no push at one terminal meets
/// (`tests/model_defaults.zig` holds them).
const bends = [_]struct { []const u8, usize, f64 }{ .{ "vdmos", 0, 2e-3 }, .{ "b3soidd", 0, 4e-3 }, .{ "bsim1", 1, 2e-2 }, .{ "bsim1", 2, 5e-3 }, .{ "bsim2", 0, 3e-3 } };

/// How far from 0 V a circuit at rest may be, behind all its resistors: a leak of 1e-12 S has it at 5e-8.
const rest = 1e-6;

/// The resistor at each terminal, in ohms: no two alike, so that no two currents cancel.
const ohms = [_]f64{ 10e3, 2e3, 3e3, 4e3, 5e3, 6e3, 7e3, 8e3 };

/// A terminal of a circuit: its noise over what Nyquist gives it, and how far from rest the circuit is.
const Seen = struct { share: f64, volts: f64 };

/// How a device stands: each terminal behind a resistor, or on a source of its own, and which of them is asked. On sources
/// the volts at rest are zeros to the bit, where a slope taken at a tie is what it is and not what a rounding makes of it.
const Stand = union(enum) { behind_resistors: usize, on_sources: usize };

/// The next card of the build: every kind with its defaults, then with each of `cards`.
const Walk = struct {
    kind: usize = 0,
    card: usize = 0,

    fn next(walk: *Walk) ?struct { device.Kind, []const P, usize } {
        const kinds = std.enums.values(device.Kind);
        while (walk.kind < kinds.len) : ({
            walk.kind += 1;
            walk.card = 0;
        }) {
            const kind = kinds[walk.kind];
            if (device.handWrittenOf(kind) != null or device.modelOfKernel(kind) != kind) continue;
            while (walk.card <= cards.len) {
                const card = walk.card;
                walk.card += 1;
                if (card == 0) return .{ kind, &.{}, 0 };
                if (std.mem.eql(u8, cards[card - 1][0], @tagName(kind))) return .{ kind, cards[card - 1][1], card };
            }
        }
        return null;
    }
};

// ---- private ----

/// The first two analyses of `kind` with the card `parameters`, or null for a kind that needs more than its card to stand in a
/// circuit: its points at rest and its small signal, and behind resistors the noise. The second terminal's source is at `gate`
/// volts, that of the terminal asked at `push`, every other at zero.
fn solved(gpa: Allocator, arena: Allocator, kind: device.Kind, parameters: []const P, stand: Stand, gate: f64, push: f64) !?[]const core.Result {
    const count = device.layoutOf(kind).terminal_count;
    if (count > ohms.len) return null;
    const card = device.prepare(gpa, kind, parameters, &.{}) catch return null;
    defer gpa.free(card);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2 * count, .name_bytes = 4 * count, .voltage_sources = count, .resistors = count, .batches = 1 });
    errdefer b.deinit();
    const batch = device.productionCard(&b, kind, card, 1) catch {
        b.deinit();
        return null;
    };
    const asked = switch (stand) {
        inline else => |terminal| terminal,
    };
    if (asked >= count or batch.grounded >> @intCast(asked) & 1 == 1) {
        b.deinit();
        return null;
    }
    var buffer: [4]u8 = undefined;
    var terminals: [ohms.len]core.circuit.NodeId = undefined;
    // The terminal asked goes first, so that its source is the circuit's first.
    for (0..count) |turn| {
        const index = if (turn == 0) asked else if (turn <= asked) turn - 1 else turn;
        const terminal = &terminals[index];
        terminal.* = ground;
        if (batch.grounded >> @intCast(index) & 1 == 1) continue;
        terminal.* = b.node(try std.fmt.bufPrint(&buffer, "t{d}", .{index}));
        const driven = if (stand == .on_sources) terminal.* else b.node(try std.fmt.bufPrint(&buffer, "s{d}", .{index}));
        b.voltageSource(driven, ground, if (index == asked) push else if (index == 1) gate else 0);
        if (driven != terminal.*) b.resistor(terminal.*, driven, ohms[index]);
    }
    try batch.instance(&b, terminals[0..count], &.{});
    var circuit = try b.finish();
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 9);
    defer ledger.deinit(gpa);
    const sweep: @FieldType(@typeInfo(@FieldType(run.Parameters, "ac")).pointer.child, "sweep") = .{ .scale = .linear, .points = 2, .start = hertz[0], .stop = hertz[1] };
    const queries = [_]core.Query{ .{ .analysis = run.tagOf("op"), .params = 0 }, .{ .analysis = run.tagOf("ac"), .params = 0 }, .{ .analysis = run.tagOf("noise"), .params = 0 } };
    const report = try run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = queries[0..if (stand == .on_sources) 2 else 3],
        .parameters = .{ .op = &.{.{}}, .ac = &.{.{ .drives = &.{.{ .source = .from(0) }}, .sweep = sweep }}, .noise = &.{.{ .output = .from(terminals[asked].index()), .sweep = sweep }} },
        .accuracy = .{ .reltol = 1e-9, .vntol = 1e-15, .abstol = 1e-18 },
        .machine = &machine,
    });
    for (report.statuses) |status| if (status != .complete) return null;
    return report.results;
}

/// The device behind resistors, the noise of terminal `port` at the frequency `at`.
fn look(gpa: Allocator, kind: device.Kind, parameters: []const P, port: usize, gate: f64, at: usize) !?Seen {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const results = try solved(gpa, arena.allocator(), kind, parameters, .{ .behind_resistors = port }, gate, 0) orelse return null;
    var seen: Seen = .{ .share = undefined, .volts = 0 };
    for (results[0].varnames, results[0].data) |name, volts| if (std.mem.startsWith(u8, name, "v(t") and !std.mem.eql(u8, name, "v(t1)")) {
        seen.volts = @max(seen.volts, @abs(volts));
    };
    // A volt behind the resistor is a current into it and the rest side by side.
    var buffer: [8]u8 = undefined;
    const volt = results[1].varnames.len * at + try columnOf(results[1], try std.fmt.bufPrint(&buffer, "v(t{d})", .{port}));
    const impedance = ohms[port] * results[1].data[2 * volt];
    const density = results[2].data[results[2].varnames.len * at + 1];
    seen.share = density * density / (4 * device.physics.boltzmann * 300.15 * impedance);
    return seen;
}

/// The current into terminal `port` from a volt there, at both frequencies, with every terminal on a source and `push` volts at this one.
fn admittance(gpa: Allocator, kind: device.Kind, parameters: []const P, port: usize, gate: f64, push: f64) !?[2]Complex {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const results = try solved(gpa, arena.allocator(), kind, parameters, .{ .on_sources = port }, gate, push) orelse return null;
    const table = results[1];
    const column = try columnOf(table, "i(v0)");
    var found: [2]Complex = undefined;
    for (&found, 0..) |*one, point| one.* = .init(-table.data[2 * (point * table.varnames.len + column)], -table.data[2 * (point * table.varnames.len + column) + 1]);
    return found;
}

fn columnOf(table: core.Result, name: []const u8) !usize {
    for (table.varnames, 0..) |column, at| if (std.mem.eql(u8, column, name)) return at;
    std.debug.print("no {s} among", .{name});
    for (table.varnames) |column| std.debug.print(" {s}", .{column});
    std.debug.print("\n", .{});
    return error.NoColumn;
}

// ---- tests ----

test "at rest a device has the admittance it has beside rest, seen from its drain and from its source" {
    // Oracle: the same device with a nanovolt at that terminal, either way. A curve may turn at rest, where drain and source
    // change places, but its slope there is one of the two.
    const gpa = testing.allocator;
    var wrong: u32 = 0;
    var walk: Walk = .{};
    while (walk.next()) |item| for ([_]f64{ 1, -1 }) |polarity| {
        const kind, const given, const number = item;
        const card = try std.mem.concat(gpa, P, &.{ given, if (polarity < 0) &.{.{ .name = "type", .value = -1 }} else &.{} });
        defer gpa.free(card);
        const near = for (bends) |known| {
            if (known[1] == number and std.mem.eql(u8, known[0], @tagName(kind))) break known[2];
        } else 1e-6;
        for ([_]usize{ 0, 2 }) |port| for (gates) |gate| {
            const seen = try admittance(gpa, kind, card, port, gate, 0) orelse continue;
            const above = try admittance(gpa, kind, card, port, gate, 1e-9) orelse continue;
            const below = try admittance(gpa, kind, card, port, gate, -1e-9) orelse continue;
            for (seen, above, below, hertz) |one, over, under, at| {
                const off = @min(over.sub(one).magnitude(), under.sub(one).magnitude()) / @max(one.magnitude(), over.magnitude(), 1e-12);
                // The slope of a charge a nanovolt from rest is a difference of near numbers in BSIM3, good to 1e-4; ngspice's own as well.
                if (off <= if (at == hertz[0]) near else @max(near, 1e-4)) continue;
                std.debug.print("{t}, card {d}, type {d}, terminal {d}, {d} V at the gate, {e} Hz: {e} of it off, {e:.6} {e:.6}j S at rest, {e:.6} {e:.6}j and {e:.6} {e:.6}j beside it\n", .{ kind, number, polarity, port, gate, at, off, one.re, one.im, over.re, over.im, under.re, under.im });
                wrong += 1;
            }
        };
    };
    try testing.expectEqual(0, wrong);
}

test "at rest the noise is Nyquist's, but of the models whose own formula has another" {
    // Oracle: 4 k T Re Z of the same circuit. The numbers are of the models' formulas, which are C's: a channel's noise by `gm`
    // (MOS 1 to 9, the power MOS, JFETs and MESFETs, BSIM3's `noimod` 1) and a junction's by its current are nothing at rest.
    const gpa = testing.allocator;
    var wrong: u32 = 0;
    var walk: Walk = .{};
    while (walk.next()) |item| {
        const kind, const card, const number = item;
        var worst: f64 = 1;
        var rests = false;
        for (gates) |gate| {
            const seen = try look(gpa, kind, card, 0, gate, 0) orelse continue;
            if (seen.volts > rest) continue;
            rests = true;
            if (@abs(seen.share - 1) > @abs(worst - 1)) worst = seen.share;
        }
        const due = for (shares) |known| {
            if (known[1] == number and std.mem.eql(u8, known[0], @tagName(kind))) break known[2];
        } else 1;
        // A behavioural source is its formula, and none is a card's.
        if (std.mem.startsWith(u8, @tagName(kind), "bsource")) continue;
        if (rests and std.math.approxEqAbs(f64, due, worst, 1e-4)) continue;
        std.debug.print(".{{ \"{t}\", {d}, {d:.4} }}, // is {d:.4} here{s}\n", .{ kind, number, worst, due, if (rests) "" else ", and never at rest" });
        wrong += 1;
    }
    try testing.expectEqual(0, wrong);
}

test "a resistance of a VBIC makes its own noise, and makes it where it stands" {
    // Oracle: 4 k T Re Z of the same circuit. At rest with junctions as weak as the default card's, resistances are all that
    // makes noise. A parasitic base of 1 kohm that hangs on 10 pF is heard at the collector at 1 GHz; one that the card leaves out,
    // 0.1 ohm, is heard nowhere. ngspice 47 puts either between the emitter's two nodes, where 0.1 ohm is 100 times as loud as the 10 ohm
    // there, and heard through the emitter's own 10 pF.
    if (!@hasField(device.Kind, "vbic13_4t")) return error.SkipZigTest;
    const gpa = testing.allocator;
    const plain = [_]P{ .{ .name = "re", .value = 10 }, .{ .name = "cje", .value = 1e-11 } };
    const based = plain ++ [_]P{ .{ .name = "rbp", .value = 1e3 }, .{ .name = "cjcp", .value = 1e-11 }, .{ .name = "rcx", .value = 20 } };
    var heard: u32 = 0;
    for ([_][]const P{ &plain, &based }, 0..) |card, number| for ([_]usize{ 0, 2 }) |port| for (0..hertz.len) |at| {
        const seen = (try look(gpa, .vbic13_4t, card, port, 0, at)).?;
        try testing.expect(seen.volts <= rest);
        if (std.math.approxEqAbs(f64, 1, seen.share, 1e-4)) continue;
        std.debug.print("card {d}, terminal {d}, {e} Hz: {d:.4} of it\n", .{ number, port, hertz[at], seen.share });
        heard += 1;
    };
    try testing.expectEqual(0, heard);
}
