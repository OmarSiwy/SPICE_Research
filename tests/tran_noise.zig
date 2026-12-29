//! Suite: the noise of a transient at chosen instants (docs/DECISIONS.md
//! TN1), against closed forms where the circuit does not change, against the
//! stationary noise analysis where it has come to rest, against the forward
//! covariance recursion where it does change, and against itself on a finer
//! run; and an output without charge and a digital circuit, which are refused.
//! Cites: `kT / C` (Johnson 1928, Nyquist 1928); circuit-sim-by-hand
//! `analyses/05-noise-and-sensitivity-adjoint.md`.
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
const circuits = @import("circuits");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;
const cards = @import("fixtures/models/circuits.zig").cards;
const noise = analyses.Module(.noise);
const tnoise = analyses.Module(.tnoise);
const tran = analyses.Module(.tran);

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// `kT` at the temperature of the core's linear resistors.
const kt = 1.380649e-23 * 300.0;

// ---- private ----

fn session(gpa: Allocator, arena: Allocator, circuit: *const Circuit, queries: []const core.Query, parameters: run.Parameters, workers: u32) !run.Report {
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, 4);
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .queries = queries, .parameters = parameters, .machine = &machine });
}

/// The variance of `output` at each of `instants`, on a run of `end` seconds.
fn variances(gpa: Allocator, arena: Allocator, circuit: *const Circuit, output: u32, end: f64, print_step: f64, instants: []const f64) ![]f64 {
    const report = try session(gpa, arena, circuit, &.{.{ .analysis = run.tagOf("tnoise"), .params = 0 }}, .{ .op = &.{.{}}, .tran = &.{.{ .end = end, .print_step = print_step }}, .tnoise = &.{.{ .output = .from(output), .instants = instants }} }, 1);
    try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    const result = report.results[0];
    const stride = result.varnames.len;
    try testing.expectEqual(instants.len, result.npoints);
    const out = try arena.alloc(f64, instants.len);
    for (out, instants, 0..) |*one, instant, row| {
        const values = result.data[row * stride ..][0..stride];
        try testing.expectEqual(instant, values[0]);
        one.* = values[1] * values[1];
        var sum: f64 = 0;
        for (values[2..]) |share| sum += share;
        try testing.expectApproxEqRel(sum, one.*, 1e-12);
    }
    return out;
}

// ---- tests ----

test "an RC's noise grows to kT/C as its closed form says, whatever the run's steps, and a slow neighbour's with it" {
    // Oracle: kT/C (1 - exp(-2t / RC)) from a quiet start. The run is at rest, so its steps
    // grow to 100 times the fast RC; the sweep's own must not. Within ten of its tolerances.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 1, .resistors = 2, .capacitors = 2 });
    const in = b.node("in");
    const fast = b.node("f");
    const slow = b.node("s");
    b.voltageSource(in, ground, 1);
    b.resistor(in, fast, 1e3);
    b.capacitor(fast, ground, 1e-15);
    b.resistor(in, slow, 1e6);
    b.capacitor(slow, ground, 1e-13);
    var circuit = try b.finish();
    defer circuit.deinit();
    const instants = [_]f64{ 1e-12, 3e-9, 1e-7, 1e-6 };
    for ([_]struct { output: u32, tau: f64, farads: f64 }{ .{ .output = 1, .tau = 1e-12, .farads = 1e-15 }, .{ .output = 2, .tau = 1e-7, .farads = 1e-13 } }) |node| {
        const got = try variances(gpa, arena.allocator(), &circuit, node.output, 1e-6, 1e-8, &instants);
        for (got, instants) |one, instant| try testing.expectApproxEqRel(kt / node.farads * -std.math.expm1(-2 * instant / node.tau), one, 1e-3);
    }
}

test "a BSIM4 amplifier that has come to rest has the variance its noise spectrum integrates to" {
    // Oracle: `noise`, a frequency sweep of its own (complex factors, no time), on the same
    // circuit without flicker (its card's `noia`, `noib` and `noic` at zero): its integral
    // from 1 Hz to 1 THz, a trapezoid at 200 points a decade. The load of 1 pF puts all of it below 1 GHz.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const card = try device.prepare(gpa, .bsim4va, cards.bsim4_nch.parameters, &.{ .{ .name = "noia", .value = 0 }, .{ .name = "noib", .value = 0 }, .{ .name = "noic", .value = 0 }, .{ .name = "w", .value = 0.4e-6 }, .{ .name = "l", .value = 0.1e-6 } });
    defer gpa.free(card);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 2, .resistors = 1, .capacitors = 1, .batches = 1 });
    const vdd = b.node("vdd");
    const gate = b.node("g");
    const out = b.node("out");
    b.voltageSource(vdd, ground, 1.2);
    b.voltageSource(gate, ground, 0.6);
    b.resistor(vdd, out, 10e3);
    b.capacitor(out, ground, 1e-12);
    const m1 = try device.productionCard(&b, .bsim4va, card, 1);
    try m1.instance(&b, &.{ out, gate, ground, ground }, &.{});
    var circuit = try b.finish();
    defer circuit.deinit();
    const got = try variances(gpa, arena.allocator(), &circuit, 2, 1e-6, 1e-8, &.{1e-6});
    const report = try session(gpa, arena.allocator(), &circuit, &.{.{ .analysis = run.tagOf("noise"), .params = 0 }}, .{ .op = &.{.{}}, .noise = &.{@as(noise.Params, .{ .output = .from(2), .sweep = .{ .scale = .decade, .points = 200, .start = 1, .stop = 1e12 } })} }, 1);
    const result = report.results[0];
    try testing.expectApproxEqRel(result.data[(result.npoints - 1) * result.varnames.len + 3], got[0], 1e-3);
}

test "a peak detector's shot noise is the covariance recursion's while its input moves, and decays as it lets go" {
    // Oracle: the forward recursion written out here for the one charged node, on the
    // published run: dP/dt = -2 (g(t) / C) P + S(t) / (2 C^2), 200 midpoint steps an interval
    // of the run's, by EM1's own formulas (base and collector at the input, the emitter on the
    // capacitor): current is (exp(v / VT) - 1) (1 + 1 / bf), shot noise 2 q of it, slope is / VT
    // exp(v / VT) (1 + 1 / bf), and a resistor's 4 kT / R beside. The input falls from 0.9 V to
    // 0.2 in 1 ns: the junction shuts, and what the node holds leaks through the resistor.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const farads = 1e-13;
    const ohms = 1e5;
    const saturation = 1e-14;
    const bf = 100.0;
    const charge = 1.602176634e-19;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .waveform_values = 7, .resistors = 1, .capacitors = 1, .batches = 1 });
    const in = b.node("in");
    const held = b.node("h");
    b.voltageWaveform(in, ground, .{ .pulse = .{ .low = 0.9, .high = 0.2, .delay = 5e-9, .rise = 1e-9, .fall = 1e-9, .width = 1 } });
    b.resistor(held, ground, ohms);
    b.capacitor(held, ground, farads);
    const q1 = try device.card(&b, .em1, .{ .bf = bf, .br = 2 }, 1);
    q1.instance(&b, .{ in, in, held }, .{ .is = saturation });
    var circuit = try b.finish();
    defer circuit.deinit();
    const instants = [_]f64{ 1e-9, 5.05e-9, 5.5e-9, 9e-9 };
    const report = try session(gpa, arena.allocator(), &circuit, &.{ .{ .analysis = run.tagOf("tran"), .params = 0 }, .{ .analysis = run.tagOf("tnoise"), .params = 0 } }, .{
        .op = &.{.{}},
        .tran = &.{@as(tran.Params, .{ .end = 10e-9, .print_step = 2e-11 })},
        .tnoise = &.{@as(tnoise.Params, .{ .output = .from(1), .instants = &instants })},
    }, 1);
    for (report.statuses) |status| try testing.expectEqual(sched.Status.complete, status);
    const wave = report.results[0];
    const stride = wave.varnames.len;
    const got = report.results[1];
    var p: f64 = 0;
    var next: usize = 0;
    for (1..wave.npoints) |point| {
        const from = wave.data[(point - 1) * stride ..][0..stride];
        const to = wave.data[point * stride ..][0..stride];
        const steps = 200;
        const h = (to[0] - from[0]) / steps;
        for (0..steps) |step| {
            const along = (@as(f64, @floatFromInt(step)) + 0.5) / steps;
            const v = from[1] + along * (to[1] - from[1]) - from[2] - along * (to[2] - from[2]);
            const grown_by = @exp(v / (kt / charge));
            const current = saturation * (grown_by - 1) * (1 + 1.0 / bf);
            const g = saturation * grown_by / (kt / charge) * (1 + 1.0 / bf) + 1.0 / ohms;
            const rate = 2 * g / farads;
            const settled = (2 * charge * @abs(current) + 4 * kt / ohms) / (2 * farads * farads) / rate;
            const start = from[0] + @as(f64, @floatFromInt(step)) * h;
            while (next < instants.len and instants[next] <= start + h) : (next += 1) {
                const there = settled + (p - settled) * @exp(-rate * (instants[next] - start));
                const sigma = got.data[next * got.varnames.len + 1];
                errdefer std.debug.print("at {e}: {e}, by the recursion {e}\n", .{ instants[next], sigma * sigma, there });
                try testing.expectApproxEqRel(there, sigma * sigma, 1e-3);
            }
            p = settled + (p - settled) * @exp(-rate * h);
        }
    }
    try testing.expectEqual(instants.len, next);
}

test "an output without charge has no variance at an instant, and an instant past the run none either: their rows fail" {
    // Oracle: by hand: white noise into a node of resistors alone is as large as the step is short.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 1, .resistors = 3, .capacitors = 1 });
    const in = b.node("in");
    const middle = b.node("m");
    const out = b.node("o");
    b.voltageSource(in, ground, 1);
    b.resistor(in, middle, 1e3);
    b.resistor(middle, ground, 1e3);
    b.resistor(middle, out, 1e3);
    b.capacitor(out, ground, 1e-12);
    var circuit = try b.finish();
    defer circuit.deinit();
    const rows = [_]tnoise.Params{ .{ .output = .from(1), .instants = &.{1e-8} }, .{ .output = .from(2), .instants = &.{1e-6} }, .{ .output = .from(2), .instants = &.{1e-8} } };
    const queries = [_]core.Query{ .{ .analysis = run.tagOf("tnoise"), .params = 0 }, .{ .analysis = run.tagOf("tnoise"), .params = 1 }, .{ .analysis = run.tagOf("tnoise"), .params = 2 } };
    const report = try session(gpa, arena.allocator(), &circuit, &queries, .{ .op = &.{.{}}, .tran = &.{.{ .end = 1e-7, .print_step = 1e-9 }}, .tnoise = &rows }, 1);
    try testing.expectEqual(sched.Status.failed, report.statuses[0]);
    try testing.expectEqual(sched.Status.failed, report.statuses[1]);
    // The charged one: kT/C with 1.5 kohm before it, at 6.7 of its times.
    try testing.expectEqual(sched.Status.complete, report.statuses[2]);
    const sigma = report.results[2].data[1];
    try testing.expectApproxEqRel(kt / 1e-12 * -std.math.expm1(@as(f64, -2.0 * 1e-8 / 1.5e-9)), sigma * sigma, 1e-3);
}

test "a circuit with digital primitives is refused: noise at a clock moves the jump itself" {
    // Oracle: DECISIONS TN1, which leaves that out by name.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try circuits.digital.ripple(gpa, .{ .flip_flops = 1 });
    defer circuit.deinit();
    const report = try session(gpa, arena.allocator(), &circuit, &.{.{ .analysis = run.tagOf("tnoise"), .params = 0 }}, .{ .op = &.{.{}}, .tran = &.{.{ .end = 1e-9, .print_step = 1e-11 }}, .tnoise = &.{.{ .output = .from(1), .instants = &.{5e-10} }} }, 1);
    try testing.expectEqual(sched.Status.failed, report.statuses[0]);
}

test "the noise of a chain of BSIM4 inverters as its input falls has one worker's bytes on three" {
    // Oracle: the run on one worker. 32 transistors are two parts of a pass over the densities. One instant has the whole
    // pool; of five each worker takes the next (docs/DECISIONS.md P21).
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 16, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    for ([_][]const f64{ &.{2e-10}, &.{ 4e-11, 8e-11, 1.2e-10, 1.6e-10, 2e-10 } }) |instants| {
        var reports: [2]run.Report = undefined;
        for (&reports, [_]u32{ 1, 3 }) |*report, workers| {
            report.* = try session(gpa, arena.allocator(), &circuit, &.{.{ .analysis = run.tagOf("tnoise"), .params = 0 }}, .{ .op = &.{.{}}, .tran = &.{.{ .end = 2e-10, .print_step = 1e-11 }}, .tnoise = &.{.{ .output = .from(4), .instants = instants }} }, workers);
            try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        }
        try testing.expectEqualSlices(f64, reports[0].results[0].data, reports[1].results[0].data);
    }
}

test "the instants of a noise in time wake a worker where a pass over the devices repays none, unless the caller pins their number" {
    // Oracle: the pool's own count of who entered a round, by hand from docs/DECISIONS.md P21. The machine's row says that eight
    // threads are slower than one, so the operating point and the transient wake nobody. The structure is worked out in two
    // halves whatever anybody says, so the third worker is the one to ask.
    const gpa = testing.allocator;
    if (exec.coresAllowed(testing.io) < 3) return; // no more workers than cores
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 2, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    const slower: plan.machine.Machine = .{ .host = .{ .name = "slower on eight", .models = &.{.{ .kernel = @tagName(device.kindOf(circuit.batches[0])), .scaling = &.{.{ .threads = 8, .gain = 0.5, .evidence = .measured }} }} } };
    for ([_]struct { noise: bool, pin: ?u32, woken: bool }{
        .{ .noise = false, .pin = null, .woken = false },
        .{ .noise = true, .pin = null, .woken = true },
        .{ .noise = true, .pin = 2, .woken = false },
    }) |case| {
        var pool: exec.Pool = try .init(gpa, testing.io, 3);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 3, 4);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{.{ .analysis = if (case.noise) run.tagOf("tnoise") else run.tagOf("tran"), .params = 0 }},
            .parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 2e-10, .print_step = 1e-11 }}, .tnoise = &.{.{ .output = .from(1), .instants = &.{ 5e-11, 1e-10, 1.5e-10, 2e-10 } }} },
            .machine = &slower,
            .overrides = .{ .threads = case.pin },
        });
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        try testing.expectEqual(case.woken, pool.shared.members[2].entered.load(.seq_cst) != 0);
    }
}
