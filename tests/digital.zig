//! Suite: the digital primitives in the analog transient. A ripple counter
//! of toggle flip-flops on a pulse clock counts its rising edges, each
//! output edge where an event-driven model of the same counter puts it;
//! the step machine (whose stage points never commit) counts the same;
//! a NAND gate follows its inputs. The flip-flops' bits are committed state,
//! their clock crossings located on the dense output (the transient's
//! watched crossings), their outputs the bridge's RC edges.
//! Cites: build brief 4.7 and 4.10 ("the event path end to end"); this
//! phase's task brief, item 5 (the counter's count and edge times against
//! an independent event-driven reference written in the test).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const plan = @import("plan");
const run = @import("run");
const analyses = @import("analyses");
const circuits = @import("circuits");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;
const digital = circuits.digital;
const tran = analyses.Module(.tran);

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// The bridge's edge: its time constant, the pin capacitance over the drive.
const tau = digital.pin_farads / digital.drive_siemens;

/// Steps of at most a twentieth of an edge, Newton far below the edge's own error.
const accuracy: core.Accuracy = .{ .reltol = 1e-6, .vntol = 1e-9, .abstol = 1e-15, .itl4 = 50 };

// ---- private ----

/// The clock's rising crossings of the threshold before `end`, from the
/// pulse's own shape: a linear rise of `clock_edge` from 0 to the supply.
fn clockRises(end: f64, out: []f64) []f64 {
    var count: usize = 0;
    const first = digital.clock_delay + digital.clock_edge * digital.threshold_volts / circuits.supply_volts;
    var k: f64 = 0;
    while (first + k * digital.clock_period < end) : (k += 1) {
        out[count] = first + k * digital.clock_period;
        count += 1;
    }
    return out[0..count];
}

/// The event-driven model of the counter: each flip-flop flips at every
/// rising threshold crossing of its clock, and its output then crosses the
/// threshold `tau ln 2` later (an RC edge from one rail toward the other,
/// the midpoint threshold); its rising crossings clock the next. Writes
/// stage `s`'s output crossings (both ways, in order) to `crossings[s]`.
fn reference(rises: []const f64, crossings: [][]f64, counts: []usize) void {
    var inputs: [64]f64 = undefined;
    @memcpy(inputs[0..rises.len], rises);
    var input_count = rises.len;
    for (crossings, counts) |stage, *count| {
        count.* = 0;
        var next: usize = 0;
        for (inputs[0..input_count], 0..) |time, edge| {
            stage[count.*] = time + tau * @log(2.0);
            count.* += 1;
            // Every second flip is a rising output: it clocks the next stage.
            if (edge % 2 == 0) {
                inputs[next] = stage[count.* - 1];
                next += 1;
            }
        }
        input_count = next;
    }
}

/// The times unknown `unknown` crosses `level` in a transient result, each
/// by linear interpolation between the two points around it.
fn measuredCrossings(result: core.Result, unknown: usize, level: f64, out: []f64) []f64 {
    const stride = result.varnames.len;
    var count: usize = 0;
    for (1..result.npoints) |point| {
        const before = result.data[(point - 1) * stride + 1 + unknown] - level;
        const after = result.data[point * stride + 1 + unknown] - level;
        if ((before < 0) == (after < 0)) continue;
        const t0 = result.data[(point - 1) * stride];
        const t1 = result.data[point * stride];
        out[count] = t0 + (t1 - t0) * before / (before - after);
        count += 1;
    }
    return out[0..count];
}

/// Runs one transient of `circuit` to `end` watching every flip-flop's clock pin.
fn runCounter(gpa: Allocator, arena: Allocator, pool: *exec.Pool, circuit: *const Circuit, stages: u32, end: f64, overrides: plan.Overrides) !run.Report {
    const watched = try arena.alloc(tran.Crossing, stages);
    for (watched, 0..) |*crossing, stage| crossing.* = .{ .node = digital.clockPin(circuit, @intCast(stage)), .threshold = digital.watch_volts };
    const queries = [_]core.Query{.{ .analysis = run.tagOf("tran"), .params = 0 }};
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), 2);
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, pool, &ledger, .{
        .circuit = circuit,
        .queries = &queries,
        .parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = end, .print_step = tau / 20, .step_max = tau / 20, .crossings = watched }} },
        .accuracy = accuracy,
        .machine = &machine,
        .overrides = overrides.onAll(pool.workerCount()),
    });
}

test "a ripple counter counts the clock's rising edges, each output edge at the event-driven model's time" {
    // Oracle: `reference`, an event-driven model of the same counter written from the
    // primitives' definitions (a flip at each rising clock crossing, an RC edge of
    // tau = 1 ns crossing the midpoint tau ln 2 later) and the clock's own shape; it
    // runs no solver. Each output clocks the next on its rising edge, so the ripple
    // counts down: after 18 rising edges it reads -18 mod 16 = 14. Each measured
    // crossing within 0.01 tau: the edge integrated at steps of tau / 20 and read by
    // linear interpolation. Both integrators: the step machine's first stage is never
    // committed, so it must count the same. Unpinned, the planner takes the step machine
    // (registered item B5: a transient with a digital share and no oscillator hint,
    // DECISIONS OR5); the trapezoid is pinned for the other run.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const stages = 4;
    var circuit = try digital.ripple(gpa, .{ .flip_flops = stages });
    defer circuit.deinit();
    const end = 18 * digital.clock_period;
    var rise_buffer: [32]f64 = undefined;
    const rises = clockRises(end, &rise_buffer);
    try testing.expectEqual(@as(usize, 18), rises.len);
    var buffers: [stages][64]f64 = undefined;
    var slices: [stages][]f64 = undefined;
    for (&slices, &buffers) |*slice, *buffer| slice.* = buffer;
    var counts: [stages]usize = undefined;
    reference(rises, &slices, &counts);
    const runs = [_]plan.Overrides{ .{ .integrator = .trapezoid_gear2 }, .{} };
    for (runs, [_]plan.Integrator{ .trapezoid_gear2, .step_machine }) |overrides, integrator| {
        const report = try runCounter(gpa, arena.allocator(), &pool, &circuit, stages, end, overrides);
        try testing.expectEqual(.complete, report.statuses[0]);
        try testing.expectEqual(integrator, report.plans[0].?.what.integrator);
        const result = report.results[0];
        var count: u32 = 0;
        for (0..stages) |stage| {
            var measured_buffer: [64]f64 = undefined;
            const measured = measuredCrossings(result, 1 + stage, digital.threshold_volts, &measured_buffer);
            try testing.expectEqual(counts[stage], measured.len);
            for (slices[stage][0..counts[stage]], measured) |want, got| try testing.expectApproxEqAbs(want, got, 0.01 * tau);
            const last = result.data[(result.npoints - 1) * result.varnames.len + 2 + stage];
            if (last > digital.threshold_volts) count += @as(u32, 1) << @intCast(stage);
        }
        try testing.expectEqual(@as(u32, (16 - 18 % 16) % 16), count);
    }
}

test "a NAND gate's output falls tau ln 2 after both inputs read high, and rises after one falls" {
    // Oracle: the gate's truth table and its RC edge, by hand: input a the counter's
    // clock, input b held high; the output is NOT a, each crossing of the midpoint
    // tau ln 2 after a's crossing of the threshold, within 0.01 tau. The transient
    // watches a a microvolt on each side of the threshold, so a falling edge is cut
    // at a point that already reads low.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const a: core.circuit.NodeId = .from(0);
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 2, .waveform_values = 8, .batches = 1 });
        errdefer b.deinit();
        _ = b.node("a");
        const high = b.node("b");
        const out = b.node("out");
        b.voltageWaveform(a, ground, .{ .pulse = .{ .low = 0, .high = circuits.supply_volts, .delay = digital.clock_delay, .rise = digital.clock_edge, .fall = digital.clock_edge, .width = digital.clock_period / 2 - digital.clock_edge, .period = digital.clock_period } });
        b.voltageSource(high, ground, circuits.supply_volts);
        const gates = try device.card(&b, .nand, .{ .threshold = digital.threshold_volts, .high = circuits.supply_volts, .conductance = digital.drive_siemens, .capacitance = digital.pin_farads }, 1);
        gates.instance(&b, .{ a, high, out }, .{});
        break :built try b.finish();
    };
    defer circuit.deinit();
    const end = 3 * digital.clock_period;
    const queries = [_]core.Query{.{ .analysis = run.tagOf("tran"), .params = 0 }};
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = &queries,
        .parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = end, .print_step = tau / 20, .step_max = tau / 20, .crossings = &.{ .{ .node = a, .threshold = digital.watch_volts }, .{ .node = a, .threshold = 2 * digital.threshold_volts - digital.watch_volts } } }} },
        .accuracy = accuracy,
        .machine = &machine,
    });
    try testing.expectEqual(.complete, report.statuses[0]);
    var measured_buffer: [16]f64 = undefined;
    const measured = measuredCrossings(report.results[0], 2, digital.threshold_volts, &measured_buffer);
    const rise = digital.clock_delay + digital.clock_edge / 2;
    const fall = digital.clock_delay + digital.clock_period / 2 + digital.clock_edge / 2;
    try testing.expectEqual(@as(usize, 6), measured.len);
    for (measured, 0..) |got, index| {
        const period: f64 = @floatFromInt(index / 2);
        const input = (if (index % 2 == 0) rise else fall) + period * digital.clock_period;
        try testing.expectApproxEqAbs(input + tau * @log(2.0), got, 0.01 * tau);
    }
}
