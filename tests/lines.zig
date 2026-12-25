//! Suite: a line without loss (docs/DECISIONS.md T17): its echoes by hand, its small signal against the
//! line's two-port, its wire at rest, and what refuses it. ngspice's points are `ngspice_transient.zig`'s.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const assembly = @import("assembly");
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const plan = @import("plan");
const probe = @import("probe");
const run = @import("run");
const sched = @import("sched");
const integrate = @import("solver").integrate;
const Circuit = core.circuit.Circuit;
const lined = @import("fixtures/lined.zig").lined;

const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

// ---- private ----

/// Row 0 of `analysis` on `circuit`, on one worker; the report lives in `arena`.
fn solve(arena: Allocator, circuit: *const Circuit, comptime analysis: []const u8, parameters: run.Parameters) !run.Report {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .queries = &.{.{ .analysis = run.tagOf(analysis), .params = 0 }}, .parameters = parameters, .machine = &machine });
}

/// 1 V behind 50 ohms into a line of 50 ohms and 1 ns with `loss`, `load` ohms at its end; `lift` of the 50 stand between the line's reference and ground,
/// which makes that a node of its own. The unknowns begin with s, a, b, r.
fn lossy(loss: f64, load: f64, lift: f64, shape: core.circuit.waveform.Shape) !Circuit {
    const ground = core.circuit.ground;
    var b: core.circuit.Builder = try .init(testing.allocator, .{ .nodes = 4, .name_bytes = 4, .voltage_sources = 1, .waveform_values = 8, .resistors = 3, .batches = 1 });
    errdefer b.deinit();
    const s = b.node("s");
    const near = b.node("a");
    const far = b.node("b");
    const reference = if (lift > 0) b.node("r") else ground;
    b.voltageWaveform(s, ground, shape);
    b.resistor(s, near, 50 - lift);
    b.resistor(far, reference, load);
    if (lift > 0) b.resistor(reference, ground, lift);
    (try device.card(&b, .line, .{}, 1)).instance(&b, .{ near, reference, far, reference }, .{ .ohms = 50, .seconds = 1e-9, .loss = loss });
    return b.finish();
}

test "an echo between 10 ohms and an open end is the staircase" {
    // Oracle: by hand. A step of 1 V enters 50 ohms through 10 as 5/6 V, doubles at the open end, and comes back from the
    // source as -2/3 of itself: at the end 2 * 5/6 * sum (-2/3)^k of the edge, delayed by 2k + 1 delays. ngspice 47 as its card leaves it is 0.77 V off.
    const gpa = testing.allocator;
    var circuit = try lined(gpa, 10, .open);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const result = (try solve(arena.allocator(), &circuit, "tran", .{ .op = &.{.{}}, .tran = &.{.{ .end = 4.9e-9, .print_step = 1e-9 }} })).results[0];
    const width = result.varnames.len;
    for (0..result.npoints) |point| {
        const time = result.data[point * width];
        var want: f64 = 0;
        var share: f64 = 2 * 5.0 / 6.0;
        for (0..3) |k| {
            want += share * std.math.clamp((time - 1e-9 - @as(f64, @floatFromInt(2 * k + 1)) * 1.3e-9) / 0.1e-9, 0, 1);
            share *= -2.0 / 3.0;
        }
        try testing.expectApproxEqAbs(want, result.data[point * width + 3], 1e-6);
    }
}

test "the shortest line holds every lane's steps to half its delay, whatever they ask for" {
    // Oracle: by hand. Behind 10 ohms a line of 50 ps ends in 100 ohms: the staircase as above, for 100 ohms send back a third of what arrives and
    // 10 ohms -2/3 of it, for either edge. A second line of 1 ns stands at the source itself and ends in its own 50 ohms: the source, 1 ns later.
    // The lanes ask for nothing, for less than half of 50 ps and for more; the first alone also for a window of four steps, which a line does without. With longer steps each end reads past the last point known; ngspice 47
    // and this program did, and took 959,009 points here where ngspice stops.
    const gpa = testing.allocator;
    const ground = core.circuit.ground;
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 4, .voltage_sources = 1, .waveform_values = 8, .resistors = 3, .batches = 1 });
        errdefer b.deinit();
        const s = b.node("s");
        const near = b.node("a");
        const far = b.node("b");
        const late = b.node("c");
        b.voltageWaveform(s, ground, .{ .pulse = .{ .low = 0, .high = 1, .delay = 1e-9, .rise = 1e-9, .fall = 1e-9, .width = 4e-9, .period = 1 } });
        b.resistor(s, near, 10);
        b.resistor(far, ground, 100);
        b.resistor(late, ground, 50);
        const lines = try device.card(&b, .line, .{}, 2);
        lines.instance(&b, .{ s, ground, late, ground }, .{ .ohms = 50, .seconds = 1e-9 });
        lines.instance(&b, .{ near, ground, far, ground }, .{ .ohms = 50, .seconds = 5e-11 });
        break :built try b.finish();
    };
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const asked = [3]f64{ 0, 1e-11, 1e-10 };
    var rows: [3]std.meta.Elem(@FieldType(run.Parameters, "tran")) = undefined;
    var queries: [3]core.Query = undefined;
    for (asked, &rows, &queries, 0..) |step_max, *row, *query, lane| {
        row.* = .{ .end = 20e-9, .print_step = 2e-10, .step_max = step_max };
        query.* = .{ .analysis = run.tagOf("tran"), .params = @intCast(lane) };
    }
    for ([2]?u32{ null, 4 }, [2]usize{ 3, 1 }) |window, count| {
        var ledger: probe.Ledger = try .init(gpa, 1, 8);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{ .circuit = &circuit, .queries = queries[0..count], .parameters = .{ .op = &.{.{}}, .tran = &rows }, .machine = &machine, .overrides = .{ .window = window } });
        for (report.results, asked[0..count]) |result, step_max| {
            const longest = if (step_max == 1e-11) step_max else 2.5e-11;
            const width = result.varnames.len;
            try testing.expect(@as(f64, @floatFromInt(result.npoints)) < 3 * 20e-9 / longest);
            for (0..result.npoints) |point| {
                const row = result.data[point * width ..][0..width];
                if (point > 0) try testing.expect(row[0] - result.data[(point - 1) * width] <= longest * (1 + 1e-9));
                var want: [2]f64 = .{ 0, 0 };
                for ([2]f64{ 1e-9, 6e-9 }, [2]f64{ 1, -1 }) |edge, height| {
                    want[1] += height * std.math.clamp((row[0] - edge - 1e-9) / 1e-9, 0, 1);
                    var share = height * 5.0 / 6.0 * 4.0 / 3.0;
                    for (0..20) |k| {
                        want[0] += share * std.math.clamp((row[0] - edge - @as(f64, @floatFromInt(2 * k + 1)) * 5e-11) / 1e-9, 0, 1);
                        share *= -2.0 / 9.0;
                    }
                }
                try testing.expectApproxEqAbs(want[0], row[3], 1e-6);
                try testing.expectApproxEqAbs(want[1], row[4], 1e-6);
            }
        }
    }
}

test "a corner that could not move the wave by a microvolt is none, unless the card says so" {
    // Oracle: by hand. An edge of 0.1 ns begins at 1 ns and comes out of a line of 1.3 ns at 2.3 ns to the last bit, where a corner ends a step. Left out, with
    // steps of half a delay at most, it moves the wave by its slope times a sixteenth of the delay: 0.1 uV are 0.08 uV, 0.1 mV are 81. ngspice's 1 V/s takes both.
    const gpa = testing.allocator;
    const ground = core.circuit.ground;
    for ([_]struct { volts: f64, absolute: ?f64, corner: bool }{
        .{ .volts = 1e-7, .absolute = null, .corner = false },
        .{ .volts = 1e-7, .absolute = 1, .corner = true },
        .{ .volts = 1e-4, .absolute = null, .corner = true },
    }) |case| {
        var circuit = built: {
            var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 3, .voltage_sources = 1, .waveform_values = 8, .resistors = 2, .batches = 1 });
            errdefer b.deinit();
            const s = b.node("s");
            const near = b.node("a");
            const far = b.node("b");
            b.voltageWaveform(s, ground, .{ .pulse = .{ .low = 0, .high = case.volts, .delay = 1e-9, .rise = 1e-10, .fall = 1e-10, .width = 1, .period = 2 } });
            b.resistor(s, near, 50);
            b.resistor(far, ground, 50);
            var line: device.Device(.line).Instance = .{ .ohms = 50, .seconds = 1.3e-9 };
            if (case.absolute) |absolute| line.absolute = absolute;
            (try device.card(&b, .line, .{}, 1)).instance(&b, .{ near, ground, far, ground }, line);
            break :built try b.finish();
        };
        defer circuit.deinit();
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const result = (try solve(arena.allocator(), &circuit, "tran", .{ .op = &.{.{}}, .tran = &.{.{ .end = 5e-9, .print_step = 1e-9 }} })).results[0];
        const width = result.varnames.len;
        const found = for (0..result.npoints) |point| {
            if (result.data[point * width] == 1e-9 + 1.3e-9) break true;
        } else false;
        try testing.expectEqual(case.corner, found);
    }
}

test "corners that rounding sets do not crowd until no step fits between them" {
    // Oracle: by hand. The step behind a corner is a tenth of the way to the next, so with corners at least 5e-5 of the longest step apart, 1 fs here, none is under
    // 0.1 fs. With `abs` at ngspice's 1 V/s rounding sets corners, each comes back a delay later with more of it, and here steps fell to 0.014 fs, behind a
    // driver of SkyWater's to 1.5e-19 s, where the run stopped.
    const gpa = testing.allocator;
    const ground = core.circuit.ground;
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 3, .voltage_sources = 1, .waveform_values = 8, .resistors = 1, .capacitors = 2, .batches = 1 });
        errdefer b.deinit();
        const s = b.node("s");
        const near = b.node("a");
        const far = b.node("b");
        b.voltageWaveform(s, ground, .{ .pulse = .{ .low = 0, .high = 1.8, .delay = 5e-10, .rise = 5e-11, .fall = 5e-11, .width = 4e-9, .period = 1e-8 } });
        b.resistor(s, near, 100);
        (try device.card(&b, .line, .{}, 1)).instance(&b, .{ near, ground, far, ground }, .{ .ohms = 50, .seconds = 1e-10, .absolute = 1 });
        b.capacitor(far, ground, 5e-14);
        b.capacitor(near, ground, 1e-13);
        break :built try b.finish();
    };
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const report = try solve(arena.allocator(), &circuit, "tran", .{ .op = &.{.{}}, .tran = &.{.{ .end = 5e-9, .print_step = 2e-11 }} });
    try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    const result = report.results[0];
    const width = result.varnames.len;
    for (1..result.npoints) |point| try testing.expect(result.data[point * width] - result.data[(point - 1) * width] > 0.99e-16);
}

test "at rest a line is a wire, and at a frequency the two-port of its delay" {
    // Oracle: by hand. At rest 1 V over 10 and 100 ohms. At `w` what comes back from 100 ohms is a third of what arrives and from
    // 10 ohms -2/3 of it, so with e = exp(-j w td) v(b) = 5/6 (1 + 1/3) e / (1 + 2/9 e^2) and v(a) = 5/6 (1 + e^2 / 3) / (1 + 2/9 e^2).
    const gpa = testing.allocator;
    var circuit = try lined(gpa, 10, .{ .ohms = 100 });
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const resting = (try solve(arena.allocator(), &circuit, "op", .{ .op = &.{.{ .source = .from(0), .volts = 1 }} })).results[0].data;
    for (resting[1..3]) |volts| try testing.expectApproxEqAbs(100.0 / 110.0, volts, 1e-12);
    const result = (try solve(arena.allocator(), &circuit, "ac", .{ .op = &.{.{}}, .ac = &.{.{ .source = .from(0), .sweep = .{ .points = 7, .start = 1e6, .stop = 1e10 } }} })).results[0];
    const Complex = std.math.Complex(f64);
    const width = 2 * result.varnames.len;
    for (0..result.npoints) |point| {
        const row = result.data[point * width ..][0..width];
        const turned = std.math.complex.exp(Complex.init(0, -2 * std.math.pi * row[0] * 1.3e-9));
        const twice = turned.mul(turned);
        const below = Complex.init(1, 0).add(twice.mul(.init(2.0 / 9.0, 0)));
        const near = Complex.init(1, 0).add(twice.mul(.init(1.0 / 3.0, 0))).div(below).mul(.init(5.0 / 6.0, 0));
        const far = turned.mul(.init(10.0 / 9.0, 0)).div(below);
        for ([4]f64{ near.re, near.im, far.re, far.im }, row[4..8]) |want, got| try testing.expectApproxEqAbs(want, got, 1e-9);
    }
}

test "a line whose ends share a node is a line at a frequency too" {
    // Oracle: by hand. 4 ohms before the line and 6 from its reference `r` to ground carry one current, and what 100 ohms take at the far end comes back at
    // `r`: across the ends stand the volts of the test above, for 10 ohms and 100; with the far end crossed, those from `r` to `b`. Both ends on one node
    // carry the same current, so together they admit 2 j tan(w td / 2) / 50 siemens, behind 10 ohms.
    const Complex = std.math.Complex(f64);
    const ground = core.circuit.ground;
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([_]enum { local, crossed, looped }{ .local, .crossed, .looped }) |wiring| {
        var circuit = built: {
            var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 4, .voltage_sources = 1, .resistors = 3, .batches = 1 });
            errdefer b.deinit();
            const s = b.node("s");
            const near = b.node("a");
            const far = b.node("b");
            const r = b.node("r");
            b.voltageSource(s, ground, 1);
            b.resistor(s, near, if (wiring == .looped) 10 else 4);
            b.resistor(r, ground, 6);
            b.resistor(far, r, 100);
            (try device.card(&b, .line, .{}, 1)).instance(&b, switch (wiring) {
                .local => .{ near, r, far, r },
                .crossed => .{ near, r, r, far },
                .looped => .{ near, ground, near, ground },
            }, .{ .ohms = 50, .seconds = 1.3e-9 });
            break :built try b.finish();
        };
        defer circuit.deinit();
        const result = (try solve(arena.allocator(), &circuit, "ac", .{ .op = &.{.{}}, .ac = &.{.{ .source = .from(0), .sweep = .{ .points = 7, .start = 1e6, .stop = 1e10 } }} })).results[0];
        const width = 2 * result.varnames.len;
        for (0..result.npoints) |point| {
            const row = result.data[point * width ..][0..width];
            const angle = 2 * std.math.pi * row[0] * 1.3e-9;
            const a, const b, const r = .{ Complex.init(row[4], row[5]), Complex.init(row[6], row[7]), Complex.init(row[8], row[9]) };
            if (wiring == .looped) {
                const want = Complex.init(1, 0).div(.init(1, 10 * 2 * @tan(angle / 2) / 50.0));
                for ([2]f64{ want.re, want.im }, [2]f64{ a.re, a.im }) |wanted, got| try testing.expectApproxEqAbs(wanted, got, 1e-9);
                continue;
            }
            const turned = std.math.complex.exp(Complex.init(0, -angle));
            const twice = turned.mul(turned);
            const below = Complex.init(1, 0).add(twice.mul(.init(2.0 / 9.0, 0)));
            const near = Complex.init(1, 0).add(twice.mul(.init(1.0 / 3.0, 0))).div(below).mul(.init(5.0 / 6.0, 0));
            const far = turned.mul(.init(10.0 / 9.0, 0)).div(below);
            const across = if (wiring == .local) b.sub(r) else r.sub(b);
            for ([4]f64{ near.re, near.im, far.re, far.im }, [4]f64{ a.sub(r).re, a.sub(r).im, across.re, across.im }) |want, got| try testing.expectApproxEqAbs(want, got, 1e-9);
        }
    }
}

test "a node at a line's end can be held: the ends are one node at rest, and with loss two behind a resistance" {
    // Oracle: by hand. `a` hangs on 1 V by 30 ohms and is one with `b` by a line, `c` one with the source by another; `d` is behind a line of 50 ohms along it.
    // ngspice 47 starts with both ends at what is held.
    const gpa = testing.allocator;
    const ground = core.circuit.ground;
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 5, .name_bytes = 5, .voltage_sources = 1, .resistors = 4, .batches = 1 });
        errdefer b.deinit();
        var nodes: [5]core.circuit.NodeId = undefined;
        for (&nodes, "sabcd") |*node, name| node.* = b.node(&.{name});
        b.voltageSource(nodes[0], ground, 1);
        b.resistor(nodes[0], nodes[1], 30);
        for (nodes[2..5]) |node| b.resistor(node, ground, 100);
        const lines = try device.card(&b, .line, .{}, 3);
        lines.instance(&b, .{ nodes[1], ground, nodes[2], ground }, .{ .ohms = 50, .seconds = 1e-9 });
        lines.instance(&b, .{ nodes[0], ground, nodes[3], ground }, .{ .ohms = 50, .seconds = 1e-9 });
        lines.instance(&b, .{ nodes[2], ground, nodes[4], ground }, .{ .ohms = 50, .seconds = 1e-9, .loss = 1 });
        break :built try b.finish();
    };
    defer circuit.deinit();
    const Hold = @import("operating_point").Nodeset;
    const Case = struct { held: []const Hold, clash: ?[2]f64 = null, b: f64 = 0, d: f64 = 0 };
    for ([_]Case{
        .{ .held = &.{.{ .node = .from(2), .volts = 0.5 }}, .b = 0.5, .d = 0.5 * 100.0 / 150.0 },
        .{ .held = &.{ .{ .node = .from(1), .volts = 0.5 }, .{ .node = .from(2), .volts = 0.5 }, .{ .node = .from(3), .volts = 1 } }, .b = 0.5, .d = 0.5 * 100.0 / 150.0 },
        .{ .held = &.{ .{ .node = .from(1), .volts = 0.5 }, .{ .node = .from(4), .volts = 0.2 } }, .b = 0.5, .d = 0.2 },
        .{ .held = &.{ .{ .node = .from(1), .volts = 0.5 }, .{ .node = .from(2), .volts = 0.7 } }, .clash = .{ 0.7, 0.5 } },
        .{ .held = &.{.{ .node = .from(3), .volts = 0.3 }}, .clash = .{ 0.3, 1 } },
    }, 0..) |case, index| {
        errdefer std.debug.print("case {d}\n", .{index});
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const report = try solve(arena.allocator(), &circuit, "op", .{ .op = &.{.{ .held = case.held }} });
        if (case.clash) |clash| {
            try testing.expectEqual(clash, .{ report.refusals[0].?.held.asked, report.refusals[0].?.held.stands });
            continue;
        }
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        for ([5]f64{ 1, case.b, case.b, 1, case.d }, report.results[0].data[0..5]) |want, got| try testing.expectApproxEqAbs(want, got, 1e-9);
    }
}

test "a line forgets what no end reads any more" {
    // Oracle: by hand. At steps of 10 ps an end of a line of 1.3 ns reads 130 points back and three around them; the table goes by halves, so it
    // never holds much over twice that, of ten thousand.
    const gpa = testing.allocator;
    var circuit = try lined(gpa, 10, .open);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var layout: assembly.Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var stage: assembly.Stage = try .init(gpa, &circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    var clock: integrate.clock.Clock = try .init(gpa, &.{.{ .end = 1, .print_step = 1e-11, .grid = .of(1e-11), .kind = .ngspice, .method = .trapezoid }}, &.{1}, &.{ 0, 1 });
    defer clock.deinit(gpa);
    const x = try gpa.alloc(f64, circuit.unknown_count + 1);
    defer gpa.free(x);
    @memset(x, 0);
    var lines: assembly.Lines = try .init(arena.allocator(), &circuit, layout, &stage, .{ .column_starts = &.{0}, .row_of = &.{} }, 1e-6);
    try lines.start(arena.allocator(), x, &.{false}, &clock);
    var most: usize = 0;
    for (1..10_001) |step| {
        clock.column(.time)[0] = @as(f64, @floatFromInt(step)) * 1e-11;
        try lines.accept(arena.allocator(), x, &clock, &.{.accepted});
        most = @max(most, lines.times[0].items.len);
        try testing.expectEqual(2 * lines.times[0].items.len, lines.waves[0].items.len);
    }
    try testing.expect(most > 133 and most < 300);
}

test "a line that starts charged gives half its volts for twice its delay" {
    // Oracle: by hand, the pulse-forming line: charged to 1 V, 50 ohms at one end and nothing at the other, it divides with its own
    // 50 ohms until the edge has gone to the open end and back, and is empty then.
    const gpa = testing.allocator;
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 2, .resistors = 1, .batches = 1 });
        errdefer b.deinit();
        const near = b.node("a");
        const lines = try device.card(&b, .line, .{}, 1);
        lines.instance(&b, .{ near, core.circuit.ground, b.node("b"), core.circuit.ground }, .{ .ohms = 50, .seconds = 1e-9, .volts_1 = 1, .volts_2 = 1 });
        b.resistor(near, core.circuit.ground, 50);
        break :built try b.finish();
    };
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const start: [4]f64 = @splat(0);
    const result = (try solve(arena.allocator(), &circuit, "tran", .{ .op = &.{.{}}, .tran = &.{.{ .end = 5e-9, .print_step = 1e-10, .start = .{ .initial = &start } }} })).results[0];
    const width = result.varnames.len;
    var seen: [2]usize = .{ 0, 0 };
    for (1..result.npoints) |point| {
        const time = result.data[point * width];
        // The jump at the start is as long as the first step, and the parabola over it swings for two more, in ngspice to the same digits.
        if (@abs(time - 2e-9) < 2e-12) continue;
        seen[@intFromBool(time > 2e-9)] += 1;
        try testing.expectApproxEqAbs(@as(f64, if (time < 2e-9) 0.5 else 0), result.data[point * width + 1], 1e-9);
    }
    try testing.expect(seen[0] > 5 and seen[1] > 5);
}

test "a line with loss gives the exact answer of the telegraph equation" {
    // Oracle: the answer in Laplace's plane by cosh and sinh, inverted by a damped Fourier sum of 2^20 terms (`exact` of research/lines/loss.py),
    // which knows neither terms nor waves; itself good to 6e-6. Half a neper and three, matched and open, an edge of a tenth of the delay and of ten.
    // ngspice 47's LTRA is up to 2e-3 off at these steps.
    const times = [6]f64{ 2.3e-9, 3e-9, 5e-9, 9e-9, 14e-9, 19e-9 };
    const Case = struct { loss: f64, load: f64, edge: f64, near: [6]f64, far: [6]f64 };
    for ([_]Case{
        .{ .loss = 1, .load = 50, .edge = 1e-10, .near = .{ 0.617795, 0.660537, 0.666644, 0.666671, 0.666671, 0.666671 }, .far = .{ 0.311687, 0.326397, 0.333305, 0.333335, 0.333335, 0.333335 } },
        .{ .loss = 1, .load = 50, .edge = 1e-08, .near = .{ 0.073670, 0.118694, 0.251857, 0.518523, 0.666656, 0.666671 }, .far = .{ 0.009255, 0.031726, 0.098151, 0.231484, 0.333322, 0.333335 } },
        .{ .loss = 1, .load = 1e9, .edge = 1e-10, .near = .{ 0.617797, 0.660560, 0.972088, 0.999477, 1.000003, 1.000006 }, .far = .{ 0.660675, 0.788004, 0.970718, 0.999477, 1.000002, 1.000006 } },
        .{ .loss = 1, .load = 1e9, .edge = 1e-08, .near = .{ 0.073672, 0.118696, 0.302725, 0.700056, 0.992412, 0.999956 }, .far = .{ 0.019187, 0.070711, 0.252761, 0.650056, 0.992632, 0.999956 } },
        .{ .loss = 6, .load = 50, .edge = 1e-10, .near = .{ 0.801260, 0.838704, 0.870565, 0.874938, 0.875005, 0.875005 }, .far = .{ 0.048973, 0.088883, 0.120560, 0.124934, 0.125000, 0.125001 } },
        .{ .loss = 6, .load = 50, .edge = 1e-08, .near = .{ 0.092435, 0.150153, 0.322282, 0.671886, 0.873859, 0.874999 }, .far = .{ 0.001195, 0.006396, 0.028527, 0.078132, 0.123855, 0.124995 } },
        .{ .loss = 6, .load = 1e9, .edge = 1e-10, .near = .{ 0.801260, 0.838705, 0.914474, 0.975802, 0.995011, 0.998975 }, .far = .{ 0.122352, 0.298599, 0.627063, 0.894471, 0.978224, 0.995510 } },
        .{ .loss = 6, .load = 1e9, .edge = 1e-08, .near = .{ 0.092436, 0.150153, 0.326683, 0.707555, 0.964988, 0.992779 }, .far = .{ 0.002814, 0.018661, 0.116323, 0.432921, 0.847321, 0.968493 } },
    }) |case| {
        var circuit = try lossy(case.loss, case.load, 0, .{ .pulse = .{ .low = 0, .high = 1, .delay = 1e-9, .rise = case.edge, .fall = case.edge, .width = 1, .period = 3 } });
        defer circuit.deinit();
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const result = (try solve(arena.allocator(), &circuit, "tran", .{ .op = &.{.{}}, .tran = &.{.{ .end = 20e-9, .print_step = 2e-11 }} })).results[0];
        const width = result.varnames.len;
        var point: usize = 1;
        for (times, case.near, case.far) |time, near, far| {
            while (result.data[point * width] < time) point += 1;
            const before = result.data[(point - 1) * width ..][0..width];
            const after = result.data[point * width ..][0..width];
            const share = (time - before[0]) / (after[0] - before[0]);
            for ([2]f64{ near, far }, before[2..4], after[2..4]) |want, from, to| try testing.expectApproxEqAbs(want, from + share * (to - from), 3e-4);
        }
    }
}

test "at rest a line with loss is its resistance and stands still, and at a frequency the two-port of its equation" {
    // Oracle: by hand. At rest 1 V over 50 ohms, the line's 50 times its loss, and 100. At `w`, with the turn g = sqrt(jw (jw + a)) T and z = 50 sqrt((jw + a) / jw),
    // the far end is 1 / (cosh g + z sinh g / 100 + 50 (sinh g / z + cosh g / 100)) and the near one that times cosh g + z sinh g / 100.
    const Complex = std.math.Complex(f64);
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([3]f64{ 0.1, 6, 6 }, [3]f64{ 0, 0, 20 }) |loss, lift| {
        var circuit = try lossy(loss, 100, lift, .{ .constant = 1 });
        defer circuit.deinit();
        const far = 100 / (150 + 50 * loss);
        const near = far * (100 + 50 * loss) / 100;
        const moved = (try solve(arena.allocator(), &circuit, "tran", .{ .op = &.{.{}}, .tran = &.{.{ .end = 20e-9, .print_step = 1e-9 }} })).results[0];
        for (0..moved.npoints) |point| {
            const row = moved.data[point * moved.varnames.len ..][0..moved.varnames.len];
            for ([2]f64{ near, far }, row[2..4]) |want, got| try testing.expectApproxEqAbs(want, got - if (lift > 0) row[4] else 0, 1e-9);
        }
        const result = (try solve(arena.allocator(), &circuit, "ac", .{ .op = &.{.{}}, .ac = &.{.{ .source = .from(0), .sweep = .{ .points = 7, .start = 1e3, .stop = 1e10 } }} })).results[0];
        const width = 2 * result.varnames.len;
        for (0..result.npoints) |point| {
            const row = result.data[point * width ..][0..width];
            const s: Complex = .init(0, 2 * std.math.pi * row[0]);
            const fading = s.add(.init(loss / 1e-9, 0));
            const turn = std.math.complex.sqrt(s.mul(fading)).mul(.init(1e-9, 0));
            const wave = std.math.complex.sqrt(fading.div(s)).mul(.init(50, 0));
            const c = std.math.complex.cosh(turn);
            const over = std.math.complex.sinh(turn);
            const ahead = c.add(wave.mul(over).div(.init(100, 0)));
            const v = Complex.init(1, 0).div(ahead.add(over.div(wave).add(c.div(.init(100, 0))).mul(.init(50, 0))));
            const u = v.mul(ahead);
            for ([4]f64{ u.re, u.im, v.re, v.im }, row[4..8], 0..) |want, got, part| try testing.expectApproxEqAbs(want, got - if (lift > 0) row[8 + part % 2] else 0, 1e-9);
        }
    }
}

test "what has no way to say a delay refuses a line and names its batch" {
    // Oracle: by hand: a matrix pencil has no delay in it.
    const gpa = testing.allocator;
    var circuit = try lined(gpa, 10, .open);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const report = try solve(arena.allocator(), &circuit, "pz", .{ .op = &.{.{}}, .pz = &.{.{ .source = .from(0), .output = .from(2) }} });
    try testing.expectEqual(sched.Status.failed, report.statuses[0]);
    try testing.expectEqual(core.circuit.BatchId.from(0), report.refusals[0].?.delay);
}
