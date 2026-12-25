//! Suite: the noise a circuit gives its ports (`src/analysis/port_noise.zig`).
//! A passive network against Nyquist's theorem, which needs no simulator, and
//! an amplifier against ngspice's `.sp` with noise.
//! Cites: H. Bosma, "On the theory of linear noisy systems", Philips Res.
//! Rep. Suppl. 10 (1967); R. Q. Twiss, "Nyquist's and Thevenin's theorems
//! generalized for nonreciprocal linear networks", J. Appl. Phys. 26 (1955),
//! 599-602; `fixtures/ngspice_ports.py`.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const plan = @import("plan");
const probe = @import("probe");
const device = @import("device");
const run = @import("run");
const sched = @import("sched");
const port_noise = @import("analyses").Module(.port_noise);
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;
const fixture: []const Row = @import("fixtures/ngspice_ports.zon");
const Complex = std.math.Complex(f64);

/// ngspice's two-port at one frequency: its admittances and the correlation of its shorted ports' currents.
const Row = struct { hertz: f64, admittance: [4][2]f64, currents: [4][2]f64 };

/// `4 k T` at SPICE's 300.15 K, `k` the exact one of the SI since 2019.
const thermal = 4 * 1.380649e-23 * 300.15;

// ---- private ----

/// The correlation matrix of `ports`, a row of `ports.len` squared numbers a frequency.
fn noiseOf(gpa: Allocator, arena: Allocator, circuit: *const Circuit, ports: []const port_noise.Port, sweep: @FieldType(port_noise.Params, "sweep")) ![]Complex {
    const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 2, 4);
    defer ledger.deinit(gpa);
    const accuracy: core.Accuracy = .{ .reltol = 1e-9, .abstol = 1e-18, .vntol = 1e-12 };
    const report = try run.run(gpa, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .accuracy = accuracy, .queries = &.{.{ .analysis = run.tagOf("port_noise"), .params = 0 }}, .parameters = .{ .op = &.{.{}}, .port_noise = &.{.{ .ports = ports, .sweep = sweep }} }, .machine = &machine });
    try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    const result = report.results[0];
    const found = try arena.alloc(Complex, result.npoints);
    for (found, 0..) |*value, point| {
        const row = result.data[point * result.varnames.len ..][0..result.varnames.len];
        const pairs = ports.len * ports.len;
        try testing.expectEqual(sweep.frequency(@intCast(point / pairs)), row[0]);
        try testing.expectEqual(point % pairs, @as(usize, @intFromFloat(row[1])) * ports.len + @as(usize, @intFromFloat(row[2])));
        value.* = .init(row[3], row[4]);
    }
    return found;
}

/// The inverse of `matrix`, of `n` rows, by elimination without a search for pivots: a passive network's needs none.
fn inverse(comptime n: usize, matrix: [n][n]Complex) [n][n]Complex {
    var left = matrix;
    var right: [n][n]Complex = @splat(@splat(.init(0, 0)));
    for (0..n) |k| right[k][k] = .init(1, 0);
    for (0..n) |k| {
        const scale = left[k][k].reciprocal();
        for (0..n) |j| {
            left[k][j] = left[k][j].mul(scale);
            right[k][j] = right[k][j].mul(scale);
        }
        for (0..n) |i| if (i != k) {
            const factor = left[i][k];
            for (0..n) |j| {
                left[i][j] = left[i][j].sub(factor.mul(left[k][j]));
                right[i][j] = right[i][j].sub(factor.mul(right[k][j]));
            }
        };
    }
    return right;
}

// ---- tests ----

test "a passive network gives its ports the noise its impedances say, with and without the resistors that close them" {
    // Oracle: Nyquist's theorem for several ports. At one temperature the voltages correlate as
    // 2 k T (Z + Z*), whatever is inside, and a resistor R across a port sends 4 k T / R through
    // its column of Z, which is what goes when it is named as that port's own. `Z` is the
    // inverse of the nodes' admittances, written down here. Three unlike ports on a tee with
    // two capacitors; the first between two nodes, neither of them ground.
    const gpa = testing.allocator;
    const conductance = [_]struct { a: usize, b: ?usize, ohms: f64 }{
        .{ .a = 0, .b = 4, .ohms = 50 },  .{ .a = 1, .b = null, .ohms = 75 },  .{ .a = 2, .b = null, .ohms = 100 },
        .{ .a = 0, .b = 3, .ohms = 30 },  .{ .a = 1, .b = 3, .ohms = 45 },     .{ .a = 2, .b = 3, .ohms = 80 },
        .{ .a = 3, .b = 4, .ohms = 120 }, .{ .a = 4, .b = null, .ohms = 200 },
    };
    const farads = [_]struct { a: usize, b: ?usize, value: f64 }{ .{ .a = 1, .b = null, .value = 3e-12 }, .{ .a = 2, .b = 0, .value = 1e-12 } };
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 5, .name_bytes = 16, .resistors = conductance.len, .capacitors = farads.len });
        errdefer b.deinit();
        var nodes: [5]NodeId = undefined;
        for (&nodes, [_][]const u8{ "p", "q", "r", "m", "k" }) |*node, label| node.* = b.node(label);
        for (conductance) |one| b.resistor(nodes[one.a], if (one.b) |other| nodes[other] else ground, one.ohms);
        for (farads) |one| b.capacitor(nodes[one.a], if (one.b) |other| nodes[other] else ground, one.value);
        break :built try b.finish();
    };
    defer circuit.deinit();
    const ends = [3][2]?usize{ .{ 0, 4 }, .{ 1, null }, .{ 2, null } };
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([_]bool{ false, true }) |silent| {
        var ports: [3]port_noise.Port = undefined;
        for (&ports, ends, 0..) |*port, pair, index| port.* = .{ .plus = .from(@intCast(pair[0].?)), .minus = if (pair[1]) |node| .from(@intCast(node)) else ground, .resistor = if (silent) @intCast(index) else null };
        const found = try noiseOf(gpa, arena.allocator(), &circuit, &ports, .{ .points = 1, .start = 1e8, .stop = 1e11 });
        for ([_]f64{ 1e8, 1e9, 1e10, 1e11 }, 0..) |hertz, point| {
            var admittance: [5][5]Complex = @splat(@splat(.init(0, 0)));
            const omega = 2 * std.math.pi * hertz;
            const Branch = struct {
                fn add(matrix: *[5][5]Complex, a: usize, b: ?usize, value: Complex) void {
                    matrix[a][a] = matrix[a][a].add(value);
                    const other = b orelse return;
                    matrix[other][other] = matrix[other][other].add(value);
                    matrix[a][other] = matrix[a][other].sub(value);
                    matrix[other][a] = matrix[other][a].sub(value);
                }
            };
            for (conductance) |one| Branch.add(&admittance, one.a, one.b, .init(1 / one.ohms, 0));
            for (farads) |one| Branch.add(&admittance, one.a, one.b, .init(0, omega * one.value));
            const nodal = inverse(5, admittance);
            var z: [3][3]Complex = undefined;
            for (ends, 0..) |into, i| for (ends, 0..) |from, j| {
                z[i][j] = nodal[into[0].?][from[0].?];
                if (into[1]) |a| z[i][j] = z[i][j].sub(nodal[a][from[0].?]);
                if (from[1]) |c| z[i][j] = z[i][j].sub(nodal[into[0].?][c]);
                if (into[1]) |a| if (from[1]) |c| {
                    z[i][j] = z[i][j].add(nodal[a][c]);
                };
            };
            for (0..3) |i| for (0..3) |j| {
                var want = z[i][j].add(z[j][i].conjugate()).mul(.init(thermal / 2.0, 0));
                if (silent) for (0..3) |k| {
                    want = want.sub(z[i][k].mul(z[j][k].conjugate()).mul(.init(thermal / conductance[k].ohms, 0)));
                };
                const got = found[point * 9 + 3 * i + j];
                errdefer std.debug.print("silent {}, {e} Hz, ports {d} and {d}\n", .{ silent, hertz, i, j });
                try testing.expectApproxEqAbs(want.re, got.re, 1e-12 * thermal * 50);
                try testing.expectApproxEqAbs(want.im, got.im, 1e-12 * thermal * 50);
            };
        }
    }
}

test "an amplifier's noise at two ports of unlike impedance is ngspice's, turned into the currents of shorted ports" {
    // Oracle: ngspice's `Cy` and `Y` (the fixture). Its currents are these voltages through
    // `J = 1/z0 + Y`: `Cy = J C J*`. Within 0.01% of the largest, both programs solved tightly.
    const gpa = testing.allocator;
    const impedance = [2]f64{ 50, 75 };
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 6, .name_bytes = 24, .voltage_sources = 1, .resistors = 6, .capacitors = 3, .batches = 2 });
        errdefer b.deinit();
        const in, const out, const supply, const gate, const drain, const source = .{ b.node("in"), b.node("out"), b.node("vdd"), b.node("g"), b.node("d"), b.node("s") };
        b.resistor(in, ground, impedance[0]);
        b.resistor(out, ground, impedance[1]);
        b.voltageSource(supply, ground, 3);
        b.capacitor(in, gate, 10e-12);
        b.resistor(supply, gate, 20e3);
        b.resistor(gate, ground, 10e3);
        b.resistor(source, ground, 100);
        b.capacitor(source, ground, 5e-12);
        b.resistor(supply, drain, 1e3);
        b.capacitor(drain, out, 10e-12);
        const mos = try device.prepare(gpa, .mos1, &.{ .{ .name = "vto", .value = 0.5 }, .{ .name = "kp", .value = 2e-4 }, .{ .name = "lambda", .value = 0.05 }, .{ .name = "tox", .value = 1e-8 }, .{ .name = "cgso", .value = 2e-10 }, .{ .name = "cgdo", .value = 2e-10 }, .{ .name = "rd", .value = 20 }, .{ .name = "rs", .value = 10 } }, &.{ .{ .name = "w", .value = 100e-6 }, .{ .name = "l", .value = 1e-6 } });
        defer gpa.free(mos);
        const junction = try device.prepare(gpa, .diode, &.{ .{ .name = "is", .value = 1e-14 }, .{ .name = "rs", .value = 5 }, .{ .name = "cjo", .value = 0.2e-12 }, .{ .name = "tt", .value = 1e-9 } }, &.{});
        defer gpa.free(junction);
        const m1 = try device.productionCard(&b, .mos1, mos, 1);
        try m1.instance(&b, &.{ drain, gate, source, ground }, &.{});
        const d1 = try device.productionCard(&b, .diode, junction, 1);
        try d1.instance(&b, &.{ gate, supply }, &.{});
        break :built try b.finish();
    };
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const ports = [2]port_noise.Port{ .{ .plus = .from(0), .resistor = 0 }, .{ .plus = .from(1), .resistor = 1 } };
    const found = try noiseOf(gpa, arena.allocator(), &circuit, &ports, .{ .scale = .linear, .points = @intCast(fixture.len), .start = fixture[0].hertz, .stop = fixture[fixture.len - 1].hertz });
    for (fixture, 0..) |row, point| {
        var through: [2][2]Complex = undefined;
        for (0..2) |i| for (0..2) |j| {
            const y = row.admittance[2 * i + j];
            through[i][j] = .init(y[0] + if (i == j) 1 / impedance[i] else 0, y[1]);
        };
        for (0..2) |i| for (0..2) |j| {
            var got: Complex = .init(0, 0);
            for (0..2) |k| for (0..2) |l| {
                got = got.add(through[i][k].mul(found[4 * point + 2 * k + l]).mul(through[j][l].conjugate()));
            };
            const want = row.currents[2 * i + j];
            errdefer std.debug.print("{e} Hz, ports {d} and {d}\n", .{ row.hertz, i, j });
            try testing.expectApproxEqAbs(want[0], got.re, 1e-4 * row.currents[3][0]);
            try testing.expectApproxEqAbs(want[1], got.im, 1e-4 * row.currents[3][0]);
        };
    }
}
