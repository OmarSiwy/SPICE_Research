//! Suite: a device whose card leaves out what users leave out, or holds a
//! value past the textbook's range that ngspice takes. At two dozen biases a
//! card the current of every terminal at rest and at 1 MHz, against ngspice
//! 47: at rest a wrong default of a resistance shows, at 1 MHz one of a
//! charge. A card whose model is not in the build is left out; `-Dmodels=all`
//! compares them all.
//! Cites: `fixtures/ngspice_defaults.py` through `fixtures/ngspice_defaults.zon`.
//!
//! Contents: tests, and the helpers only they use.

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
const ac = @import("analyses").Module(.ac);
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;
const bench_cards = @import("fixtures/models/circuits.zig").cards;
const fixture: Fixture = @import("fixtures/ngspice_defaults.zon");

/// The fixture: per bias every terminal's volts and its current, at rest and as a phasor.
const Fixture = struct { hertz: f64, cards: []const Card };
/// `on_bench`: the parameters are over the bench's own card. `several`: devices side by side, of a model that leaves them to the core.
const Card = struct { several: f64 = 1, name: []const u8, model: []const u8, on_bench: bool, polarity: f64, parameters: []const device.Parameter, points: []const Point };
const Point = struct { volts: []const f64, rest: []const f64, by_second: []const f64, by_first: []const f64 };

/// How far a terminal's current may be from ngspice's, of itself: a gate's leakage is as wrong beside a milliampere of the drain's as alone.
const line = 5e-4;

/// The fixture's ten digits, of the largest of a bias.
const digits = 2e-9;

/// Under this a current is a leakage by `gmin` or rounding, in amperes.
const least = 1e-13;

/// Newton solved as the fixture's was.
const solved: core.Accuracy = .{ .reltol = 1e-9, .abstol = 1e-18, .vntol = 1e-12, .itl1 = 1000 };

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// The n and the p channel of an inverter at level 4: what both say, and each of its own.
const inverter_both = [_]device.Parameter{ .{ .name = "phi", .value = 0.75 }, .{ .name = "k2", .value = 0.03 }, .{ .name = "u0", .value = 0.05 }, .{ .name = "u1", .value = 0.1 }, .{ .name = "n0", .value = 1.3 }, .{ .name = "tox", .value = 0.02 }, .{ .name = "vdd", .value = 5 }, .{ .name = "l", .value = 1.5e-6 } };
const inverter_n = inverter_both ++ [_]device.Parameter{ .{ .name = "vfb", .value = -0.8 }, .{ .name = "k1", .value = 0.8 }, .{ .name = "muz", .value = 500 }, .{ .name = "mus", .value = 600 }, .{ .name = "w", .value = 5e-6 } };
const inverter_p = inverter_both ++ [_]device.Parameter{ .{ .name = "type", .value = -1 }, .{ .name = "vfb", .value = -0.3 }, .{ .name = "k1", .value = 0.5 }, .{ .name = "muz", .value = 200 }, .{ .name = "mus", .value = 250 }, .{ .name = "w", .value = 1e-5 } };

// ---- private ----

fn columnOf(result: core.Result, name: []const u8) usize {
    return for (result.varnames, 0..) |varname, index| {
        if (std.mem.eql(u8, varname, name)) break index;
    } else unreachable;
}

/// One device a bias, each terminal on a source of its own that hangs, for the first two, on the small signal's.
fn build(gpa: Allocator, card: Card, kind: device.Kind, by_kernel: bool) !Circuit {
    const base: []const device.Parameter = if (!card.on_bench) &.{} else if (card.polarity > 0) bench_cards.bsim4_nch.parameters else bench_cards.bsim4_pch.parameters;
    // SkyWater's cards ask for a noise that no kernel has and nobody reads here.
    const silent: []const device.Parameter = if (by_kernel and std.mem.eql(u8, card.model, "bsim4va")) &.{.{ .name = "tnoimod", .value = 0 }} else &.{};
    const parameters = try std.mem.concat(gpa, device.Parameter, &.{ card.parameters, silent });
    defer gpa.free(parameters);
    const prepared = try device.prepare(gpa, kind, base, parameters);
    defer gpa.free(prepared);
    if (!by_kernel) device.withoutKernel(kind, prepared);
    const copies: u32 = @intCast(card.points.len);
    const terminals: u32 = @intCast(card.points[0].volts.len);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2 + copies * terminals, .name_bytes = 8 * (2 + copies * terminals), .voltage_sources = 2 + copies * terminals, .batches = 1 });
    errdefer b.deinit();
    const first = b.node("first");
    const second = b.node("second");
    b.voltageSource(first, ground, 0);
    b.voltageSource(second, ground, 0);
    const batch = try device.productionCard(&b, kind, prepared, copies);
    for (card.points, 0..) |point, copy| {
        var ends: [4]NodeId = undefined;
        for (point.volts, ends[0..terminals], 0..) |volts, *end, terminal| {
            var label: [8]u8 = undefined;
            end.* = b.node(try std.fmt.bufPrint(&label, "n{d}_{d}", .{ copy, terminal }));
            b.voltageSource(end.*, switch (terminal) {
                0 => first,
                1 => second,
                else => ground,
            }, volts);
        }
        try batch.instance(&b, ends[0..terminals], &.{.{ .name = "mfactor", .value = card.several }});
    }
    return b.finish();
}

/// Whether the card sets `name` to more than zero.
fn gives(card: Card, name: []const u8) bool {
    return for (card.parameters) |parameter| {
        if (std.mem.eql(u8, parameter.name, name)) break parameter.value > 0;
    } else false;
}

/// Expects the currents of `result`, `parts` numbers each, to be `wanted`'s; prints each bias that is off. Returns how many are.
fn compare(card: Card, what: []const u8, result: core.Result, comptime wanted: []const u8, parts: usize) !u32 {
    const terminals = card.points[0].volts.len;
    const start = columnOf(result, "i(v2)");
    var off: u32 = 0;
    // Where the source's velocity is limited ngspice's conductance is not the slope of its own current either (docs/DECISIONS.md M14).
    const allowed: f64 = if (comptime std.mem.eql(u8, wanted, "by_first")) (if (gives(card, "vtl")) 1e-3 else line) else line;
    // ngspice's slopes of levels 3 and 9, and of 2 under VMAX, are not their current's own (`mos3load.c` holds vdsat still, `mos2load.c`
    // moves it by another equation than it solves, and gives a channel that is off the slope of a voltage it has cut at 0): their charges
    // alone are compared.
    // Of BSIM2 it cuts a falling current's at 0 (`b2eval.c:386`), of BSIM1 it counts gmin once where the current has it twice
    // (`b1ld.c:669`), of HFET1 and MESA it approximates them.
    const slopeless = for ([_][]const u8{ "mos3", "mos9", "bsim1", "bsim2", "hfet1", "mesa" }) |model| {
        if (std.mem.eql(u8, card.model, model)) break true;
    } else for ([_][]const u8{ "mos2_vmax", "mos2_narrow" }) |name| {
        if (std.mem.startsWith(u8, card.name, name)) break true;
    } else false;
    const step: usize = if (parts == 2 and slopeless) 2 else 1;
    for (card.points, 0..) |point, copy| {
        const theirs = @field(point, wanted);
        const ours = result.data[(start + copy * terminals) * parts ..][0 .. terminals * parts];
        try testing.expectEqual(theirs.len, ours.len);
        var largest: f64 = 0;
        var index = step - 1;
        while (index < theirs.len) : (index += step) largest = @max(largest, @abs(theirs[index]));
        var wrong = false;
        index = step - 1;
        while (index < theirs.len) : (index += step) {
            const own = if (parts == step) @abs(theirs[index]) else std.math.hypot(theirs[index & ~@as(usize, 1)], theirs[index | 1]);
            wrong = wrong or @abs(theirs[index] - ours[index]) > allowed * own + digits * largest + least;
        }
        var sum: f64 = 0;
        if (parts == 1) for (ours) |amperes| {
            sum += amperes;
        };
        if (!wrong and @abs(sum) <= 1e-9 * largest + least) continue;
        off += 1;
        if (off <= 2) std.debug.print("{s} {s} at {any} V:\n  ngspice {any}\n  core    {any}\n", .{ card.name, what, point.volts, theirs, ours });
    }
    return off;
}

fn check(gpa: Allocator, card: Card, kind: device.Kind, by_kernel: bool) !u32 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try build(gpa, card, kind, by_kernel);
    defer circuit.deinit();
    // The two shapes SkyWater's logic takes, bare and drawn, have a kernel.
    if (by_kernel and std.mem.startsWith(u8, card.name, "sky130_reversed") and device.kindOf(circuit.batches[0]) == kind) return error.NoKernelTakesIt;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 3);
    defer ledger.deinit(gpa);
    const one: @FieldType(ac.Params, "sweep") = .{ .scale = .linear, .points = 1, .start = fixture.hertz, .stop = fixture.hertz };
    const queries = [_]core.Query{ .{ .analysis = run.tagOf("op"), .params = 0 }, .{ .analysis = run.tagOf("ac"), .params = 0 }, .{ .analysis = run.tagOf("ac"), .params = 1 } };
    const responds = card.points[0].by_first.len > 0;
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = queries[0..if (responds) 3 else 1],
        .parameters = .{ .op = &.{.{}}, .ac = &.{ .{ .drives = &.{.{ .source = .from(1) }}, .sweep = one }, .{ .drives = &.{.{ .source = .from(0) }}, .sweep = one } } },
        .accuracy = solved,
        .machine = &machine,
    });
    for (report.statuses) |status| try testing.expectEqual(sched.Status.complete, status);
    var off = try compare(card, "at rest", report.results[0], "rest", 1);
    if (responds) {
        off += try compare(card, "by its second terminal", report.results[1], "by_second", 2);
        off += try compare(card, "by its first terminal", report.results[2], "by_first", 2);
    }
    return off;
}

/// `values`, `parts` numbers a terminal, with those of the first and the third terminal exchanged.
fn exchanged(arena: Allocator, values: []const f64, parts: usize) ![]const f64 {
    return std.mem.concat(arena, f64, &.{ values[2 * parts ..], values[parts .. 2 * parts], values[0..parts] });
}

// ---- tests ----

test "a card draws what it draws in ngspice, at rest and at 1 MHz, with things left out and with its channel reversed, by its model and by its kernel" {
    // Oracle: ngspice 47's own C models, solved (the fixture). And Kirchhoff: a transistor's currents at rest add up to nothing.
    const gpa = testing.allocator;
    var compared: u32 = 0;
    var failures: u32 = 0;
    for (fixture.cards) |card| {
        const kind = std.meta.stringToEnum(device.Kind, card.model) orelse continue;
        compared += 1;
        // By the model, then by the kernel that takes the card, if one does.
        for ([_]bool{ false, true }) |by_kernel| {
            const off = check(gpa, card, kind, by_kernel) catch |failed| failed: {
                std.debug.print("{s}: {t}\n", .{ card.name, failed });
                break :failed 1;
            };
            // Every card speaks, not the first that fails alone.
            if (off > 0) std.debug.print("{s}{s}: {d} rows off, of {d} biases\n", .{ card.name, if (by_kernel) " by its kernel" else "", off, card.points.len });
            failures += @intFromBool(off > 0);
        }
    }
    try testing.expectEqual(0, failures);
    if (compared < fixture.cards.len) return error.SkipZigTest;
}

test "a HEMT or a MESFET is the same transistor with its drain and source exchanged" {
    // Oracle: ngspice's own forward currents (the fixture), their ends exchanged, for ngspice has a reversed HFET wrong (docs/DECISIONS.md M13).
    // What is driven at the new drain is less the sum of the other two drives, for the three together move every terminal alike.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var compared: u32 = 0;
    for (fixture.cards) |card| {
        const alike = for ([_][]const u8{ "hfet1", "hfet2", "mesa" }) |model| {
            if (std.mem.eql(u8, card.model, model)) break true;
        } else false;
        const kind = std.meta.stringToEnum(device.Kind, card.model) orelse continue;
        // A thermionic gate keeps its two currents at the ends they had forward, in `hfetload.c` and here (ISSUES.md).
        if (!alike or gives(card, "gatemod")) continue;
        compared += 1;
        var turned = card;
        const points = try arena.allocator().alloc(Point, card.points.len);
        for (card.points, points) |point, *other| {
            const by_source = try arena.allocator().alloc(f64, point.by_first.len);
            for (by_source, point.by_first, point.by_second) |*sum, first, second| sum.* = -first - second;
            other.* = .{ .volts = try exchanged(arena.allocator(), point.volts, 1), .rest = try exchanged(arena.allocator(), point.rest, 1), .by_second = try exchanged(arena.allocator(), point.by_second, 2), .by_first = try exchanged(arena.allocator(), by_source, 2) };
        }
        turned.points = points;
        errdefer std.debug.print("{s} exchanged\n", .{card.name});
        try testing.expectEqual(0, try check(gpa, turned, kind, false));
    }
    if (compared == 0) return error.SkipZigTest;
}

test "the leak beside a junction is the circuit's gmin in every model that has one" {
    // Oracle: ngspice's load files, which all take `CKTgmin`; at a hundred thousand times the usual gmin the current of some
    // terminal grows by gmin times the volts across its junctions, a tenth of a volt or more at every card here. HFET2 has none.
    const gpa = testing.allocator;
    var compared: u32 = 0;
    for (fixture.cards) |card| for ([_]bool{ false, true }) |by_kernel| {
        const kind = std.meta.stringToEnum(device.Kind, card.model) orelse continue;
        if (card.on_bench or std.mem.eql(u8, card.model, "hfet2")) continue;
        compared += 1;
        var drawn: [2][]const f64 = undefined;
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        for (&drawn, [_]f64{ 1e-12, 1e-7 }) |*currents, gmin| {
            const parameters = try std.mem.concat(arena.allocator(), device.Parameter, &.{ card.parameters, &.{.{ .name = "$gmin", .value = gmin }} });
            var leaky = card;
            leaky.parameters = parameters;
            var circuit = try build(gpa, leaky, kind, by_kernel);
            defer circuit.deinit();
            var pool: exec.Pool = try .init(gpa, testing.io, 1);
            defer pool.deinit(gpa);
            var ledger: probe.Ledger = try .init(gpa, 1, 1);
            defer ledger.deinit(gpa);
            const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{ .circuit = &circuit, .queries = &.{.{ .analysis = run.tagOf("op"), .params = 0 }}, .parameters = .{ .op = &.{.{}} }, .accuracy = solved, .machine = &machine });
            try testing.expectEqual(sched.Status.complete, report.statuses[0]);
            currents.* = report.results[0].data;
        }
        var most: f64 = 0;
        for (drawn[0], drawn[1]) |usual, more| most = @max(most, @abs(more - usual));
        errdefer std.debug.print("{s}: {e} A more\n", .{ card.name, most });
        try testing.expect(most > 1e-8);
    };
    if (compared == 0) return error.SkipZigTest;
}

test "a node held by the channel of a pass gate alone stands where ngspice has it, at rest and in small signal" {
    // Oracle: ngspice 47 on the same circuit, two cards of level 2 with VMAX, the second also with its gate 0.4 V over the source: the
    // current is 0 there and the conductance is not (`mos2load.c:910`). 1 pF at each far end, 100 MHz.
    const kind = std.meta.stringToEnum(device.Kind, "mos2") orelse return error.SkipZigTest;
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 6, .name_bytes = 6, .voltage_sources = 3, .capacitors = 3, .batches = 3 });
    errdefer b.deinit();
    const near, const high, const low = .{ b.node("a"), b.node("g"), b.node("l") };
    b.voltageSource(near, ground, 2);
    b.voltageSource(high, ground, 5);
    b.voltageSource(low, ground, 2.4);
    for ([_][]const u8{ "mos2_rest_nmos", "mos2_rest_states_nmos", "mos2_rest_states_nmos" }, [_]NodeId{ high, high, low }, [_][]const u8{ "b", "c", "d" }) |name, gate, label| {
        const card = for (fixture.cards) |card| {
            if (std.mem.eql(u8, card.name, name)) break card;
        } else unreachable;
        const overlap: f64 = if (std.mem.eql(u8, label, "b")) 3.54e-10 else 2.89e-10;
        const prepared = try device.prepare(gpa, kind, card.parameters, &.{ .{ .name = "cgdo", .value = overlap }, .{ .name = "cgso", .value = overlap } });
        defer gpa.free(prepared);
        const far = b.node(label);
        const batch = try device.productionCard(&b, kind, prepared, 1);
        try batch.instance(&b, &.{ near, gate, far, ground }, &.{});
        b.capacitor(far, ground, 1e-12);
    }
    var circuit = try b.finish();
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = &.{ .{ .analysis = run.tagOf("op"), .params = 0 }, .{ .analysis = run.tagOf("ac"), .params = 0 } },
        .parameters = .{ .op = &.{.{}}, .ac = &.{.{ .drives = &.{.{ .source = .from(0) }}, .sweep = .{ .scale = .linear, .points = 1, .start = 1e8, .stop = 1e8 } }} },
        .accuracy = solved,
        .machine = &machine,
    });
    for (report.statuses) |status| try testing.expectEqual(sched.Status.complete, status);
    const wanted = [_][2]f64{ .{ 3.453218569089e-01, -4.75473102046e-01 }, .{ 9.409330578460e-01, -2.35749948081e-01 }, .{ 6.485791081113e-01, -4.77414125517e-01 } };
    for (wanted, [_][]const u8{ "v(b)", "v(c)", "v(d)" }) |volts, name| {
        try testing.expectApproxEqAbs(2, report.results[0].data[columnOf(report.results[0], name)], 1e-7);
        const at = 2 * columnOf(report.results[1], name);
        for (volts, report.results[1].data[at..][0..2]) |theirs, ours| try testing.expectApproxEqAbs(theirs, ours, 1e-6);
    }
}

test "a bipolar's gain is the slope of its own curve, where its base resistance moves with its current" {
    // Oracle: the central difference of the core's own DC curve, a tenth of a millivolt to
    // either side; and ngspice 47's of its curve, whose AC is 12% off it (-1.26458 and
    // -0.223556), for it leaves the base resistance's slope out (DECISIONS M13).
    const kind = std.meta.stringToEnum(device.Kind, "gummel_poon") orelse return error.SkipZigTest;
    const gpa = testing.allocator;
    const common = [_]device.Parameter{ .{ .name = "is", .value = 1e-15 }, .{ .name = "bf", .value = 100 }, .{ .name = "rb", .value = 100 }, .{ .name = "rbm", .value = 20 } };
    for ([_]struct { device.Parameter, f64 }{ .{ .{ .name = "irb", .value = 1e-4 }, -1.41352020 }, .{ .{ .name = "ikf", .value = 0.01 }, -0.254023117 } }) |case| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const card = try device.prepare(gpa, kind, &common, &.{case[0]});
        defer gpa.free(card);
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 2, .voltage_sources = 2, .batches = 1 });
        errdefer b.deinit();
        const base = b.node("b");
        const collector = b.node("c");
        b.voltageSource(base, ground, 0.85);
        b.voltageSource(collector, ground, 2);
        const batch = try device.productionCard(&b, kind, card, 1);
        try batch.instance(&b, &.{ collector, base, ground, ground }, &.{});
        var circuit = try b.finish();
        defer circuit.deinit();
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 2);
        defer ledger.deinit(gpa);
        const step = 1e-4;
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{ .{ .analysis = run.tagOf("ac"), .params = 0 }, .{ .analysis = run.tagOf("dc"), .params = 0 } },
            .parameters = .{ .op = &.{.{}}, .ac = &.{.{ .drives = &.{.{ .source = .from(0) }}, .sweep = .{ .scale = .linear, .points = 1, .start = 1, .stop = 1 } }}, .dc = &.{.{ .swept = .{ .source = .from(0) }, .start = 0.85 - step, .stop = 0.85 + step, .step = step }} },
            .accuracy = solved,
            .machine = &machine,
        });
        for (report.statuses) |status| try testing.expectEqual(sched.Status.complete, status);
        const gain = report.results[0].data[2 * columnOf(report.results[0], "i(v1)")];
        const curve = report.results[1];
        const at = columnOf(curve, "i(v1)");
        const slope = (curve.data[2 * curve.varnames.len + at] - curve.data[at]) / (2 * step);
        try testing.expectApproxEqRel(slope, gain, 1e-5);
        try testing.expectApproxEqRel(case[1], gain, 1e-5);
    }
}

test "a BSIM1 transistor whose bulk stands at its source's volts has its body effect in a small signal" {
    // Oracle: ngspice 47's `.ac` on this common gate stage, n and p, and the difference of the core's own curve as the source goes away from the
    // bulk, where the threshold has a law; to the other side it is held flat and the gain is 3.342 (DECISIONS M22).
    const kind = std.meta.stringToEnum(device.Kind, "bsim1") orelse return error.SkipZigTest;
    const gpa = testing.allocator;
    const common = [_]device.Parameter{ .{ .name = "vfb", .value = -0.93 }, .{ .name = "phi", .value = 0.77 }, .{ .name = "k1", .value = 0.83 }, .{ .name = "muz", .value = 400 }, .{ .name = "mus", .value = 650 }, .{ .name = "u0", .value = 0.05 }, .{ .name = "u1", .value = 0.13 }, .{ .name = "tox", .value = 0.04 }, .{ .name = "vdd", .value = 5 }, .{ .name = "n0", .value = 1.4 }, .{ .name = "w", .value = 2e-5 }, .{ .name = "l", .value = 2e-6 } };
    for ([_]f64{ 1, -1 }) |polarity| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const card = try device.prepare(gpa, kind, &common, &.{.{ .name = "type", .value = polarity }});
        defer gpa.free(card);
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 4, .voltage_sources = 3, .resistors = 1, .batches = 1 });
        errdefer b.deinit();
        const supply, const gate, const source, const drain = .{ b.node("v"), b.node("g"), b.node("s"), b.node("d") };
        b.voltageSource(supply, ground, 5 * polarity);
        b.voltageSource(gate, ground, 2 * polarity);
        b.voltageSource(source, ground, 0);
        b.resistor(supply, drain, 10e3);
        const batch = try device.productionCard(&b, kind, card, 1);
        try batch.instance(&b, &.{ drain, gate, source, ground }, &.{});
        var circuit = try b.finish();
        defer circuit.deinit();
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 2);
        defer ledger.deinit(gpa);
        const step = 1e-5 * polarity;
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{ .{ .analysis = run.tagOf("ac"), .params = 0 }, .{ .analysis = run.tagOf("dc"), .params = 0 } },
            .parameters = .{ .op = &.{.{}}, .ac = &.{.{ .drives = &.{.{ .source = .from(2) }}, .sweep = .{ .scale = .linear, .points = 1, .start = 1, .stop = 1 } }}, .dc = &.{.{ .swept = .{ .source = .from(2) }, .start = 0, .stop = step, .step = step }} },
            .accuracy = solved,
            .machine = &machine,
        });
        for (report.statuses) |status| try testing.expectEqual(sched.Status.complete, status);
        const gain = report.results[0].data[2 * columnOf(report.results[0], "v(d)")];
        const curve = report.results[1];
        const at = columnOf(curve, "v(d)");
        try testing.expectApproxEqRel(4.600630007554, gain, 1e-6);
        try testing.expectApproxEqRel((curve.data[curve.varnames.len + at] - curve.data[at]) / step, gain, 1e-4);
    }
}

test "a BSIM1 transistor at rest has the capacitances of a drain over its source and a source over its bulk" {
    // Oracle: ngspice 47 with the small signal at the source, 1 GHz, every terminal but the gate at 0 V; and the core's own with the source a
    // nanovolt over the bulk and the drain another over the source, the one of the four sides that meet there which b1eval.c takes.
    const kind = std.meta.stringToEnum(device.Kind, "bsim1") orelse return error.SkipZigTest;
    const gpa = testing.allocator;
    const card = try device.prepare(gpa, kind, &.{ .{ .name = "vfb", .value = -1.5 }, .{ .name = "phi", .value = 0.7 }, .{ .name = "k1", .value = 0.5 }, .{ .name = "muz", .value = 600 }, .{ .name = "mus", .value = 650 }, .{ .name = "tox", .value = 0.02 }, .{ .name = "vdd", .value = 5 }, .{ .name = "n0", .value = 200 }, .{ .name = "w", .value = 2e-5 }, .{ .name = "l", .value = 1e-6 } }, &.{});
    defer gpa.free(card);
    for ([_]f64{ 0, 1e-9 }) |apart| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 4, .voltage_sources = 4, .batches = 1 });
        errdefer b.deinit();
        const ends = [_]NodeId{ b.node("d"), b.node("g"), b.node("s"), b.node("b") };
        for (ends, [_]f64{ 2 * apart, 1.5, apart, 0 }) |end, volts| b.voltageSource(end, ground, volts);
        const batch = try device.productionCard(&b, kind, card, 1);
        try batch.instance(&b, &ends, &.{});
        var circuit = try b.finish();
        defer circuit.deinit();
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 1);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{.{ .analysis = run.tagOf("ac"), .params = 0 }},
            .parameters = .{ .op = &.{.{}}, .ac = &.{.{ .drives = &.{.{ .source = .from(2) }}, .sweep = .{ .scale = .linear, .points = 1, .start = 1e9, .stop = 1e9 } }} },
            .accuracy = solved,
            .machine = &machine,
        });
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        const first = columnOf(report.results[0], "i(v0)");
        for ([_]f64{ -5.62410828789e-05, 1.084791943285e-04, -9.85673181760e-05, 4.632920672648e-05 }, 0..) |theirs, terminal| {
            try testing.expectApproxEqRel(theirs, report.results[0].data[2 * (first + terminal) + 1], 1e-6);
        }
    }
}

test "a chain of BSIM1 inverters stands at its supply and at ground, wherever its input" {
    // Oracle: what a gate is: with its input at a rail no current goes through it, so each output is the supply or ground but for what
    // 1e-12 S of leak drops over a channel. With b1eval.c's step at rest in the file no point of it was found (DECISIONS M23).
    const kind = std.meta.stringToEnum(device.Kind, "bsim1") orelse return error.SkipZigTest;
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const n = try device.prepare(gpa, kind, &inverter_n, &.{.{ .name = "rsh", .value = 30 }});
    defer gpa.free(n);
    const p = try device.prepare(gpa, kind, &inverter_p, &.{.{ .name = "rsh", .value = 80 }});
    defer gpa.free(p);
    const stages = 3;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2 + stages, .name_bytes = 2 * (2 + stages), .voltage_sources = 2, .batches = 2 });
    errdefer b.deinit();
    const supply = b.node("v");
    var ends: [stages + 1]NodeId = undefined;
    for (&ends, [_][]const u8{ "i", "o1", "o2", "o3" }) |*end, name| end.* = b.node(name);
    b.voltageSource(ends[0], ground, 0);
    b.voltageSource(supply, ground, 5);
    const pull = try device.productionCard(&b, kind, n, stages);
    const push = try device.productionCard(&b, kind, p, stages);
    for (ends[0..stages], ends[1..]) |in, out| {
        try pull.instance(&b, &.{ out, in, ground, ground }, &.{});
        try push.instance(&b, &.{ out, in, supply, supply }, &.{});
    }
    var circuit = try b.finish();
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = &.{.{ .analysis = run.tagOf("dc"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .dc = &.{.{ .swept = .{ .source = .from(0) }, .start = 0, .stop = 5, .step = 0.25 }} },
        .accuracy = .{ .reltol = 1e-6, .abstol = 1e-13, .vntol = 1e-8 },
        .machine = &machine,
    });
    try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    const swept = report.results[0];
    for ([_]usize{ 0, swept.npoints - 1 }, [_]f64{ 5, 0 }) |point, first| for ([_][]const u8{ "v(o1)", "v(o2)", "v(o3)" }, 0..) |name, stage| {
        const volts = swept.data[point * swept.varnames.len + columnOf(swept, name)];
        try testing.expectApproxEqAbs(if (stage % 2 == 0) first else 5 - first, volts, 1e-6);
    };
}

test "a BSIM1 channel with its gate on is ngspice's from a tenth of a millivolt on, and half a percent under it at a microvolt" {
    // Oracle: ngspice 47's currents at 3 V on the gate and 1 V under the source at the body, and the law of the departure: what
    // `b1eval.c` lets jump at 0 V, less its own square under 1e-7 V (DECISIONS M23).
    const kind = std.meta.stringToEnum(device.Kind, "bsim1") orelse return error.SkipZigTest;
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const card = try device.prepare(gpa, kind, &inverter_n, &.{.{ .name = "$gmin", .value = 1e-18 }});
    defer gpa.free(card);
    const volts = [_]f64{ 1e-7, 1e-6, 1e-4, 1e-3, 0.1, 2 };
    const theirs = [_]f64{ 8.66316923267e-07, 8.66797227753e-07, 9.19629231930e-07, 1.39978478349e-06, 5.27209445929e-05, 4.59717877876e-04 };
    const off = [_]f64{ 1 - @sqrt(0.5), 4.97e-3, 1e-6, 1e-6, 1e-6, 1e-6 };
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2 + volts.len, .name_bytes = 2 * (2 + volts.len), .voltage_sources = 2 + volts.len, .batches = 1 });
    errdefer b.deinit();
    const gate = b.node("g");
    const body = b.node("b");
    const batch = try device.productionCard(&b, kind, card, volts.len);
    for (volts, [_][]const u8{ "d0", "d1", "d2", "d3", "d4", "d5" }) |drain_volts, name| {
        const drain = b.node(name);
        b.voltageSource(drain, ground, drain_volts);
        try batch.instance(&b, &.{ drain, gate, ground, body }, &.{});
    }
    b.voltageSource(gate, ground, 3);
    b.voltageSource(body, ground, -1);
    var circuit = try b.finish();
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{ .circuit = &circuit, .queries = &.{.{ .analysis = run.tagOf("op"), .params = 0 }}, .parameters = .{ .op = &.{.{}} }, .accuracy = solved, .machine = &machine });
    try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    const first = columnOf(report.results[0], "i(v0)");
    for (theirs, off, report.results[0].data[first..][0..volts.len]) |amperes, share, drawn| {
        errdefer std.debug.print("{e} A for {e}, {e} under it\n", .{ -drawn, amperes, 1 + drawn / amperes });
        if (share == 1e-6) try testing.expectApproxEqRel(amperes, -drawn, share) else try testing.expectApproxEqAbs(share, 1 + drawn / amperes, 0.01 * share);
    }
}
