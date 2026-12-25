//! Suite: a line without loss (docs/DECISIONS.md T17): its echoes by hand, its small signal against the
//! line's two-port, its wire at rest, and what refuses it. ngspice's points are `ngspice_transient.zig`'s.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const plan = @import("plan");
const probe = @import("probe");
const run = @import("run");
const sched = @import("sched");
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
