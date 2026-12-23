//! Suite: what an operating point and a DC sweep are off by at the default
//! tolerances, on a chain of the production BSIM4, against the solved
//! answer; no further from it than ngspice 45.2 at its own defaults
//! (docs/DECISIONS.md SC8). ngspice is the competitor here and not the
//! truth: the truth is the same equations solved fully, by two routes of
//! ngspice's in the fixture and by the core's own tight run in the test.
//! What linearises at the operating point (AC, noise, sensitivity, transfer
//! function, poles and zeros, two-port) is judged against the same run on a
//! solved point, and a transient starts at that very point.
//! Cites: `tests/fixtures/ngspice_static.py` (the deck, the truth, the
//! doubt) through `tests/fixtures/ngspice_static.zon`; docs/research/CAMPAIGN.md.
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
const ground = core.circuit.ground;
const cards = @import("fixtures/models/circuits.zig").cards;
const fixture: Fixture = @import("fixtures/ngspice_static.zon");
const ac = analyses.Module(.ac);
const noise = analyses.Module(.noise);
const sens = analyses.Module(.sens);
const tf = analyses.Module(.tf);
const pz = analyses.Module(.pz);
const sp = analyses.Module(.sp);
const tran = analyses.Module(.tran);

const stages = 5;

/// The shape of `fixtures/ngspice_static.zon`: per point of the sweep, every stage's output.
const Fixture = struct {
    version: []const u8,
    step: f64,
    doubt: f64,
    ngspice_worst: f64,
    ngspice_rms: f64,
    solved: []const [stages]f64,
};

/// The input's source, the second one made.
const input = 1;

/// The first stage's output, after the supply and the input.
const first_output = 2;

/// Every tolerance 1e6 times tighter than SPICE's, as the fixture's truth has them.
const solved: core.Accuracy = .{ .reltol = 1e-9, .abstol = 1e-18, .vntol = 1e-12, .itl1 = 1000, .itl2 = 1000 };

/// The inputs the linearised analyses are asked at, in volts: about the stages' threshold, where an output moves most.
const inputs = [_]f64{ 0.5, 0.5125, 0.525, 0.5375, 0.55, 0.5625, 0.575, 0.5875 };

/// An analysis that linearises at the operating point: its name, the reals
/// that lead a row (its frequency), and how many entries are measured against
/// the largest among them (0: the whole row), being of one unit.
const Linearised = struct { name: []const u8, leading: usize = 0, group: usize = 0 };
const linearisations = [_]Linearised{ .{ .name = "ac", .leading = 2 }, .{ .name = "noise", .leading = 1 }, .{ .name = "sens" }, .{ .name = "tf", .group = 1 }, .{ .name = "pz" }, .{ .name = "sp", .leading = 2, .group = 8 } };

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// How far a run is from the truth, in volts.
const Distance = struct { worst: f64, rms: f64 };

// ---- private ----

/// The fixture's deck: five CMOS inverters from 1.2 V, the input at `volts`.
fn chain(gpa: Allocator, volts: f64) !Circuit {
    const geometry_n: []const device.Parameter = &.{ .{ .name = "w", .value = 0.4e-6 }, .{ .name = "l", .value = 0.1e-6 }, .{ .name = "ad", .value = 0.1e-12 }, .{ .name = "as", .value = 0.1e-12 }, .{ .name = "pd", .value = 1.3e-6 }, .{ .name = "ps", .value = 1.3e-6 } };
    const geometry_p: []const device.Parameter = &.{ .{ .name = "w", .value = 0.8e-6 }, .{ .name = "l", .value = 0.1e-6 }, .{ .name = "ad", .value = 0.2e-12 }, .{ .name = "as", .value = 0.2e-12 }, .{ .name = "pd", .value = 2.1e-6 }, .{ .name = "ps", .value = 2.1e-6 } };
    const n_card = try device.prepare(gpa, .bsim4va, cards.bsim4_nch.parameters, geometry_n);
    defer gpa.free(n_card);
    const p_card = try device.prepare(gpa, .bsim4va, cards.bsim4_pch.parameters, geometry_p);
    defer gpa.free(p_card);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = first_output + stages, .name_bytes = 32, .voltage_sources = 2, .batches = 2 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    const in = b.node("in");
    b.voltageSource(vdd, ground, 1.2);
    b.voltageSource(in, ground, volts);
    const downs = try device.productionCard(&b, .bsim4va, n_card, stages);
    const ups = try device.productionCard(&b, .bsim4va, p_card, stages);
    var previous = in;
    for (0..stages) |stage| {
        const out = b.node(&.{ 's', '1' + @as(u8, @intCast(stage)) });
        try downs.instance(&b, &.{ out, previous, ground, ground }, &.{});
        try ups.instance(&b, &.{ out, previous, vdd, vdd }, &.{});
        previous = out;
    }
    return b.finish();
}

/// One session of `queries` under `accuracy`: its results, in `arena`.
fn session(gpa: Allocator, arena: Allocator, circuit: *const Circuit, accuracy: core.Accuracy, queries: []const core.Query, parameters: run.Parameters) ![]const core.Result {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, @intCast(2 * queries.len + 2));
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .queries = queries, .parameters = parameters, .accuracy = accuracy, .machine = &machine });
    for (report.statuses) |status| try testing.expectEqual(sched.Status.complete, status);
    return report.results;
}

/// The fixture's sweep under `accuracy`, against its truth.
fn sweepError(gpa: Allocator, accuracy: core.Accuracy) !Distance {
    var circuit = try chain(gpa, 0);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const stop = fixture.step * @as(f64, @floatFromInt(fixture.solved.len - 1));
    const results = try session(gpa, arena.allocator(), &circuit, accuracy, &.{.{ .analysis = run.tagOf("dc"), .params = 0 }}, .{ .dc = &.{.{ .swept = .{ .source = .from(input) }, .start = 0, .stop = stop, .step = fixture.step }} });
    try testing.expectEqual(fixture.solved.len, results[0].npoints);
    const stride = results[0].varnames.len;
    var worst: f64 = 0;
    var squares: f64 = 0;
    for (fixture.solved, 0..) |outputs, point| for (outputs, 0..) |truth, stage| {
        const apart = @abs(results[0].data[point * stride + 1 + first_output + stage] - truth);
        worst = @max(worst, apart);
        squares += apart * apart;
    };
    return .{ .worst = worst, .rms = @sqrt(squares / @as(f64, @floatFromInt(stages * fixture.solved.len))) };
}

/// Every one of `linearisations` of the first stage's output (the later ones
/// sit at a rail, where a slope is nothing but leakage) at every one of
/// `inputs`, at the operating points `accuracy` gives: one result per query, in `arena`.
fn linearised(gpa: Allocator, arena: Allocator, circuit: *const Circuit, accuracy: core.Accuracy) ![]const core.Result {
    const sweep: @FieldType(ac.Params, "sweep") = .{ .scale = .decade, .points = 2, .start = 1e6, .stop = 1e10 };
    const source: ac.SourceId = .from(input);
    const output: core.UnknownId = .from(first_output);
    var points: [inputs.len]analyses.Module(.op).Params = undefined;
    var responses: [inputs.len]ac.Params = undefined;
    var noises: [inputs.len]noise.Params = undefined;
    var slopes: [inputs.len]sens.Params = undefined;
    var gains: [inputs.len]tf.Params = undefined;
    var poles: [inputs.len]pz.Params = undefined;
    var ports: [inputs.len]sp.Params = undefined;
    var queries: [linearisations.len * inputs.len]core.Query = undefined;
    for (inputs, 0..) |volts, index| {
        const row: u32 = @intCast(index);
        points[index] = .{ .source = .from(input), .volts = volts };
        responses[index] = .{ .operating_point = row, .source = source, .sweep = sweep };
        noises[index] = .{ .operating_point = row, .output = output, .source = source, .sweep = sweep };
        slopes[index] = .{ .operating_point = row, .output = output };
        gains[index] = .{ .operating_point = row, .output = output, .source = source };
        poles[index] = .{ .operating_point = row, .output = output, .source = source };
        ports[index] = .{ .operating_point = row, .ports = .{ source, .from(0) }, .sweep = sweep };
        inline for (linearisations, 0..) |analysis, kind| queries[linearisations.len * index + kind] = .{ .analysis = run.tagOf(analysis.name), .params = row };
    }
    return session(gpa, arena, circuit, accuracy, &queries, .{ .op = &points, .ac = &responses, .noise = &noises, .sens = &slopes, .tf = &gains, .pz = &poles, .sp = &ports });
}

/// The largest share of its scale by which `mine` differs from `truth`.
fn shareApart(mine: core.Result, truth: core.Result, analysis: Linearised) f64 {
    var worst: f64 = 0;
    const stride = truth.data.len / truth.npoints;
    for (0..truth.npoints) |point| {
        const wanted = truth.data[point * stride ..][analysis.leading..stride];
        const got = mine.data[point * stride ..][analysis.leading..stride];
        const group = if (analysis.group == 0) wanted.len else analysis.group;
        for (wanted, got, 0..) |value, given, index| {
            if (!std.math.isFinite(value)) continue;
            var scale: f64 = 0;
            for (wanted[index / group * group ..][0..group]) |other| if (std.math.isFinite(other)) {
                scale = @max(scale, @abs(other));
            };
            if (scale > 0) worst = @max(worst, @abs(given - value) / scale);
        }
    }
    return worst;
}

// ---- tests ----

test "a BSIM4 chain's DC sweep solved fully is ngspice's solved fully" {
    // Oracle: the fixture's truth, within its own doubt and what the core's tolerance leaves.
    const distance = try sweepError(testing.allocator, solved);
    errdefer std.debug.print("{e} V from the solved sweep\n", .{distance.worst});
    try testing.expect(distance.worst <= fixture.doubt + solved.reltol * 1.2 + solved.vntol);
}

test "a BSIM4 chain's DC sweep at the default tolerances is no further from the solved one than ngspice's" {
    // Oracle: the fixture's truth; the bound is ngspice's own distance from it at its
    // defaults, worst and root mean square, and the truth's doubt. A point published
    // before Newton's last update is over it (DECISIONS SC8).
    const distance = try sweepError(testing.allocator, .{});
    errdefer std.debug.print("worst {e} V (ngspice {e}), rms {e} V (ngspice {e})\n", .{ distance.worst, fixture.ngspice_worst, distance.rms, fixture.ngspice_rms });
    try testing.expect(distance.worst <= fixture.ngspice_worst + fixture.doubt);
    try testing.expect(distance.rms <= fixture.ngspice_rms + fixture.doubt);
}

test "what linearises at a default operating point gives what it gives at the solved one, to its own tolerance" {
    // Oracle: the same analyses on the point solved 1e6 times tighter. The bound is that
    // run's own relative tolerance; ngspice's default AC is within 2e-11 of its solved
    // one on such a chain (`research/vs-ngspice/logs/accuracy/ac_amp_100.json`).
    const gpa = testing.allocator;
    var circuit = try chain(gpa, 0);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const ours = try linearised(gpa, arena.allocator(), &circuit, .{});
    const truths = try linearised(gpa, arena.allocator(), &circuit, solved);
    var worst: [linearisations.len]f64 = @splat(0);
    for (ours, truths, 0..) |mine, truth, query| {
        const kind = query % linearisations.len;
        try testing.expectEqual(truth.data.len, mine.data.len);
        worst[kind] = @max(worst[kind], shareApart(mine, truth, linearisations[kind]));
    }
    for (worst, linearisations) |share, analysis| {
        errdefer std.debug.print("{s}: {e} of its scale\n", .{ analysis.name, share });
        try testing.expect(share <= solved.reltol);
    }
}

test "a transient's first point is the operating point its session publishes, bit for bit, whichever point its steps publish" {
    // Oracle: the operating point's own row. In ngspice mode the steps keep the point
    // before Newton's last update, and the start must not (DECISIONS SC8).
    const gpa = testing.allocator;
    var circuit = try chain(gpa, 0.55);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const rows = [_]tran.Params{ .{ .end = 1e-10, .print_step = 1e-11, .published = .linearised }, .{ .end = 1e-10, .print_step = 1e-11, .published = .updated } };
    const queries = [_]core.Query{ .{ .analysis = run.tagOf("op"), .params = 0 }, .{ .analysis = run.tagOf("tran"), .params = 0 }, .{ .analysis = run.tagOf("tran"), .params = 1 } };
    const results = try session(gpa, arena.allocator(), &circuit, .{}, &queries, .{ .op = &.{.{}}, .tran = &rows });
    for (results[1..]) |result| {
        try testing.expectEqual(@as(f64, 0), result.data[0]);
        try testing.expectEqualSlices(u64, @ptrCast(results[0].data), @ptrCast(result.data[1..result.varnames.len]));
    }
}
