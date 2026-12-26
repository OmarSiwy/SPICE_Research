//! Suite: the poles and zeros nearest a point (docs/DECISIONS.md SS13), of
//! ladders of thousands of unknowns whose every root is a closed form, real
//! and in conjugate pairs; of many equal cells, whose one pole is as many;
//! and of circuits small enough to be given every root, against those.
//! Cites: the tridiagonal Toeplitz matrix with one end fixed and one free,
//! `2 - 2 cos((2k - 1) pi / (2N + 1))`; `src/solver/linear/dense_eigen.zig`.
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
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;
const pz = analyses.Module(.pz);
const Complex = std.math.Complex(f64);

/// A ladder's section: a series branch of `ohms` and `henries`, `farads` to ground.
/// `slow` farads stand behind 1 kohm at the middle node.
const Section = struct { ohms: f64, henries: f64 = 0, farads: f64, slow: f64 = 0 };

/// What one pole-zero analysis gave.
const Roots = struct { plotname: []const u8, poles: []const Complex, zeros: []const Complex };

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

// ---- private ----

/// `sections` equal sections from a source to an open end; node `k` ends section `k`.
fn ladder(gpa: Allocator, sections: u32, section: Section) !Circuit {
    const coils = section.henries != 0;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = sections + 2, .name_bytes = 8 * (sections + 2), .voltage_sources = 1, .resistors = if (coils) 1 else sections + 1, .capacitors = sections + 1, .batches = @intFromBool(coils) });
    errdefer b.deinit();
    var label: [8]u8 = undefined;
    var from = b.node("in");
    b.voltageSource(from, ground, 1);
    const coil = if (coils) try device.card(&b, .lrs, .{}, sections) else null;
    for (1..sections + 1) |k| {
        const to = b.node(try std.fmt.bufPrint(&label, "n{d}", .{k}));
        if (coil) |card| card.instance(&b, .{ from, to }, .{ .l = section.henries, .rs = section.ohms }) else b.resistor(from, to, section.ohms);
        b.capacitor(to, ground, section.farads);
        if (section.slow != 0 and k == sections / 2) {
            const behind = b.node("slow");
            b.resistor(to, behind, 1e3);
            b.capacitor(behind, ground, section.slow);
        }
        from = to;
    }
    return b.finish();
}

fn rootsOf(gpa: Allocator, arena: Allocator, circuit: *const Circuit, row: pz.Params) !Roots {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .queries = &.{.{ .analysis = run.tagOf("pz"), .params = 0 }}, .parameters = .{ .op = &.{.{}}, .pz = &.{row} }, .machine = &machine });
    if (report.statuses[0] != .complete) return error.Failed;
    const result = report.results[0];
    const all = try arena.alloc(Complex, result.data.len / 2);
    for (all, 0..) |*root, k| root.* = .init(result.data[2 * k], result.data[2 * k + 1]);
    var poles: usize = 0;
    for (result.varnames) |name| poles += @intFromBool(result.npoints > 0 and std.mem.startsWith(u8, name, "pole"));
    return .{ .plotname = result.plotname, .poles = all[0..poles], .zeros = all[poles..] };
}

/// The `k`th eigenvalue, from the smallest, of a ladder of `sections` seen from its source.
fn mode(sections: usize, k: usize) f64 {
    const half = std.math.pi * @as(f64, @floatFromInt(2 * k - 1)) / @as(f64, @floatFromInt(2 * (2 * sections + 1)));
    return 4 * @sin(half) * @sin(half);
}

/// Expects `got` to be `want` as sets, each within `line` of the root's size.
fn expectSame(want: []const Complex, got: []const Complex, line: f64) !void {
    errdefer std.debug.print("wanted {any}\ngot {any}\n", .{ want, got });
    try testing.expectEqual(want.len, got.len);
    var taken: [256]bool = @splat(false);
    for (want) |root| {
        var best: usize = 0;
        var distance = std.math.inf(f64);
        for (got, 0..) |other, k| if (!taken[k] and root.sub(other).magnitude() < distance) {
            distance = root.sub(other).magnitude();
            best = k;
        };
        try testing.expect(distance <= line * root.magnitude());
        taken[best] = true;
    }
}

// ---- tests ----

test "the 40 poles nearest zero of an RC line of 3000 sections are its closed form's, and its zeros those of what hangs beyond the output" {
    // Oracle: the line's matrix is Toeplitz but for its open end: pole k is
    // -(4 / RC) sin^2((2k - 1) pi / (2 (2N + 1))). Held at zero, the output node cuts the
    // line: its zeros are the poles of the 1000 sections beyond. At the open end there is
    // nothing beyond, and no zero. The slowest is 7e-8 of the fastest, so an answer to
    // rounding stands to about 1e-9.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const sections = 3000;
    const section: Section = .{ .ohms = 100, .farads = 1e-15 };
    var circuit = try ladder(gpa, sections, section);
    defer circuit.deinit();
    var want: [2][pz.nearest_default]Complex = undefined;
    for (&want, [_]usize{ sections, 1000 }) |*roots, length| for (roots, 1..) |*root, k| {
        root.* = .init(-mode(length, k) / (section.ohms * section.farads), 0);
    };
    const middle = try rootsOf(gpa, arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(sections - 1000) });
    try expectSame(&want[0], middle.poles, 1e-8);
    try expectSame(&want[1], middle.zeros, 1e-8);
    try testing.expectEqualStrings("Pole-Zero Analysis (the 40 poles and 40 zeros nearest 0 rad/s)", middle.plotname);
    const end = try rootsOf(gpa, arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(sections) });
    try expectSame(&want[0], end.poles, 1e-8);
    try testing.expectEqual(0, end.zeros.len);
}

test "the poles of a lossy LC line of 1500 sections come in its closed form's pairs, none cut" {
    // Oracle: with a coil's `r + s L` in place of R, s^2 L C + s r C + mode k = 0. An odd
    // number wanted ends inside a pair, whose other half is given too.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const sections = 1500;
    const section: Section = .{ .ohms = 1e-3, .henries = 1e-9, .farads = 1e-12 };
    var circuit = try ladder(gpa, sections, section);
    defer circuit.deinit();
    var want: [22]Complex = undefined;
    for (0..want.len / 2) |k| {
        const damping = section.ohms / (2 * section.henries);
        const swing = @sqrt(mode(sections, k + 1) / (section.henries * section.farads) - damping * damping);
        want[2 * k] = .init(-damping, -swing);
        want[2 * k + 1] = .init(-damping, swing);
    }
    const got = try rootsOf(gpa, arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(sections), .nearest = 21 });
    try expectSame(&want, got.poles, 1e-8);
}

test "a pole that 250 equal cells share is found as often as it is asked for, after the one that stands alone" {
    // Oracle: by hand: each cell is R and C from the source, -1 / RC; one more cell ten times slower.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 252, .name_bytes = 8 * 252, .voltage_sources = 1, .resistors = 251, .capacitors = 251 });
        errdefer b.deinit();
        const in = b.node("in");
        b.voltageSource(in, ground, 1);
        var label: [8]u8 = undefined;
        for (0..251) |k| {
            const node: NodeId = b.node(try std.fmt.bufPrint(&label, "n{d}", .{k}));
            b.resistor(in, node, 1e3);
            b.capacitor(node, ground, if (k == 7) 1e-11 else 1e-12);
        }
        break :built try b.finish();
    };
    defer circuit.deinit();
    var want: [12]Complex = @splat(.init(-1e9, 0));
    want[0] = .init(-1e8, 0);
    const got = try rootsOf(gpa, arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(5), .nearest = 12 });
    try expectSame(&want, got.poles, 1e-9);
}

test "poles or zeros that are not found are named in the plot, with the reason" {
    // Oracle: by hand, from what `run` writes in the place of a count: -1 for a search that does not converge, -2 for a singular pencil. The search
    // gives up after 600 vectors, a minute and more in this build: the SRAM of 16 by 32 cells started cold is such a one, seen by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try ladder(testing.allocator, 3, .{ .ohms = 1e3, .farads = 1e-12 });
    defer circuit.deinit();
    for ([_]struct { []const f64, []const u8, u32 }{
        .{ &.{ -1, 0 }, "Pole-Zero Analysis (the poles are not found: their search does not converge)", 0 },
        .{ &.{ -2, 0 }, "Pole-Zero Analysis (the poles are not found: the circuit's equations are singular at every frequency)", 0 },
        .{ &.{ 1, -1, -5, 0, 0 }, "Pole-Zero Analysis (the zeros are not found: their search does not converge)", 1 },
        .{ &.{ 0, 0 }, "Pole-Zero Analysis", 0 },
        .{ &.{}, "Pole-Zero Analysis", 0 },
    }) |case| {
        const result = try pz.publish(arena.allocator(), &circuit, .{ .source = .from(0), .output = .from(1) }, case[0], &.{});
        try testing.expectEqualStrings(case[1], result.plotname);
        try testing.expectEqual(case[2], result.npoints);
        try testing.expectEqual(1, result.varnames.len);
    }
}

test "the nearest are the nearest of every root" {
    // Oracle: every root, which the dense QR gives of each block (`dense_eigen`), an algorithm
    // of its own, sorted by distance: an LC line of 60 sections, and five inverting stages with two of them
    // bridged, whose zeros stand on both sides. Around a point of its own too.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var line = try ladder(gpa, 60, .{ .ohms = 0.5, .henries = 1e-9, .farads = 1e-12 });
    defer line.deinit();
    // The same with a farad to ground behind 1 kohm at its middle: one root at a thousandth of a radian a second, the others from 1e7 on.
    var slowed = try ladder(gpa, 150, .{ .ohms = 1e3, .farads = 1e-15, .slow = 1 });
    defer slowed.deinit();
    var amplifier = built: {
        const stages = 5;
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2 + stages, .name_bytes = 32, .voltage_sources = 2, .resistors = stages + 1, .capacitors = 2 * stages, .batches = 1 });
        errdefer b.deinit();
        const vdd = b.node("vdd");
        var nodes: [stages + 1]NodeId = undefined;
        for (&nodes, 0..) |*node, k| {
            var label: [4]u8 = undefined;
            node.* = b.node(try std.fmt.bufPrint(&label, "s{d}", .{k}));
        }
        b.voltageSource(vdd, ground, 5);
        b.voltageSource(nodes[0], ground, 1);
        const card = try device.card(&b, .sql, .{ .vth = 0.5 }, stages);
        for (nodes[0..stages], nodes[1..], 1..) |gate, drain, k| {
            const step: f64 = @floatFromInt(k);
            card.instance(&b, .{ drain, gate, ground }, .{ .k = 2e-3 });
            b.resistor(vdd, drain, 16e3);
            b.capacitor(drain, ground, 1e-14 * step);
            b.capacitor(gate, drain, 1e-15 / step);
        }
        b.resistor(nodes[2], nodes[4], 20e3);
        break :built try b.finish();
    };
    defer amplifier.deinit();
    const Case = struct { circuit: *const Circuit, source: u32, output: u32, nearest: u16, around: f64 };
    for ([_]Case{
        .{ .circuit = &line, .source = 0, .output = 40, .nearest = 14, .around = 0 },
        .{ .circuit = &line, .source = 0, .output = 40, .nearest = 9, .around = 3e10 },
        .{ .circuit = &slowed, .source = 0, .output = 40, .nearest = 12, .around = 0 },
        .{ .circuit = &amplifier, .source = 1, .output = 6, .nearest = 3, .around = 0 },
        .{ .circuit = &amplifier, .source = 1, .output = 6, .nearest = 2, .around = -4e9 },
    }) |case| {
        const all = try rootsOf(gpa, arena.allocator(), case.circuit, .{ .source = .from(case.source), .output = .from(case.output) });
        const near = try rootsOf(gpa, arena.allocator(), case.circuit, .{ .source = .from(case.source), .output = .from(case.output), .nearest = case.nearest, .around = case.around });
        for ([_][]const Complex{ all.poles, all.zeros }, [_][]const Complex{ near.poles, near.zeros }) |whole, got| {
            const sorted = try arena.allocator().dupe(Complex, whole);
            std.mem.sort(Complex, sorted, case.around, struct {
                fn nearer(around: f64, x: Complex, y: Complex) bool {
                    return x.sub(.init(around, 0)).magnitude() < y.sub(.init(around, 0)).magnitude();
                }
            }.nearer);
            try testing.expect(got.len >= @min(case.nearest, whole.len));
            try expectSame(sorted[0..got.len], got, 1e-7);
        }
    }
}

test "in a closed loop of 150 stages four equal poles are given, and a ring of rounding around 149 is not" {
    // Oracle: by hand: stage k passes a tenth of its gate's voltage to a pole at -1 / (R C_k),
    // and the last hardly reaches the first, so the poles are the stages' own. Four alike come out of rounding
    // some 1e-5 apart. Where 149 are alike rounding puts them 0.08 of the pole away from it:
    // no answer is the right one. Equal all round, the loop's matrix is a circulant, `(1 - 0.1 w) / R C`, `w^150 = 1`.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const Loop = struct { equal: u32, closing: f64, line: ?f64 };
    for ([_]Loop{ .{ .equal = 4, .closing = 2e-63, .line = 1e-4 }, .{ .equal = 150, .closing = 2e-3, .line = 1e-8 }, .{ .equal = 150, .closing = 2e-63, .line = null } }) |loop| {
        var want: [7]Complex = undefined;
        var circuit = built: {
            const stages = 150;
            const farads = 1e-12;
            var b: core.circuit.Builder = try .init(gpa, .{ .nodes = stages + 1, .name_bytes = 8 * stages, .voltage_sources = 1, .resistors = stages, .capacitors = stages, .batches = 1 });
            errdefer b.deinit();
            const supply = b.node("vdd");
            b.voltageSource(supply, ground, 1);
            var label: [8]u8 = undefined;
            var nodes: [stages]NodeId = undefined;
            for (&nodes, 0..) |*node, k| node.* = b.node(try std.fmt.bufPrint(&label, "s{d}", .{k}));
            const card = try device.card(&b, .sql, .{ .vth = 0.5 }, stages);
            for (nodes, 0..) |drain, k| {
                const load = farads * if (k < loop.equal) 1 else 1 / (1 + 0.02 * @as(f64, @floatFromInt(k)));
                card.instance(&b, .{ drain, nodes[(k + stages - 1) % stages], ground }, .{ .k = if (k == 0) loop.closing else 2e-3 });
                b.resistor(supply, drain, 100);
                b.capacitor(drain, ground, load);
                if (k < want.len) want[k] = .init(-1 / (100 * load), 0);
            }
            break :built try b.finish();
        };
        defer circuit.deinit();
        const row: pz.Params = .{ .source = .from(0), .output = .from(1), .nearest = want.len };
        const line = loop.line orelse {
            try testing.expectError(error.Failed, rootsOf(gpa, arena.allocator(), &circuit, row));
            continue;
        };
        const got = try rootsOf(gpa, arena.allocator(), &circuit, row);
        // All alike: the gates stand at 0.5 + u with u + 0.1 u^2 = 0.5, and a stage passes 0.2 u.
        const share = @sqrt(1.2) - 1;
        if (loop.equal == 150) for (&want, 0..) |*root, k| {
            const angle = std.math.pi / 75.0 * @as(f64, @floatFromInt((k + 1) / 2)) * @as(f64, if (k % 2 == 0) 1 else -1);
            root.* = .init(-1e10 * (1 - share * @cos(angle)), 1e10 * share * @sin(angle));
        };
        try expectSame(&want, got.poles, line);
    }
}
