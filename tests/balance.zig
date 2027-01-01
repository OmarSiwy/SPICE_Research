//! Suite: a point is accepted only where its currents balance
//! (docs/DECISIONS.md C12, T20): operating points from starts that lose the
//! nodes' common level, alone and in lanes; the row and the current it
//! names; the ladder's end where no point balances; shooting and harmonic
//! balance from the same starts; the deck that came back at -330 kV; and time
//! steps whose diode stands beside a hundred volts, where Newton's own test lets it pass on its way.
//! `slow/balance_starts.zig` starts from 20,000 points.
//! Cites: ngspice 47's operating points of `spice-work/coverage/found/schmitt_op_330kV.txt`.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const probe = @import("probe");
const assembly = @import("assembly");
const plan = @import("plan");
const run = @import("run");
const sched = @import("sched");
const periodic = @import("periodic");
const op = @import("analyses").Module(.op);
const dc = @import("analyses").Module(.dc);
const tran = @import("analyses").Module(.tran);
const technique = @import("technique");
const Topology = @import("fixtures/topology.zig").Topology;
const trigger = @import("fixtures/trigger.zig");
const laneIndex = core.lanes.laneIndex;
const balance = @import("nonlinear").balance;
const continuation = @import("nonlinear").continuation;
const newton = @import("nonlinear").newton;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// The trigger and all that drives it without the spine, on one worker.
const Bench = struct {
    pool: exec.Pool,
    circuit: core.circuit.Circuit,
    topology: Topology,
    ledger: probe.Ledger,

    fn init(bench: *Bench) !void {
        bench.pool = try .init(testing.allocator, testing.io, 1);
        bench.circuit = try trigger.build(testing.allocator);
        bench.topology = try .init(testing.allocator, &bench.circuit);
        bench.ledger = try .init(testing.allocator, 1, 1);
    }

    fn deinit(bench: *Bench) void {
        bench.ledger.deinit(testing.allocator);
        bench.topology.deinit(testing.allocator);
        bench.circuit.deinit();
        bench.pool.deinit(testing.allocator);
    }

    fn context(bench: *Bench) op.Context(technique) {
        return bench.topology.context(&bench.circuit, &bench.pool, &bench.ledger);
    }

    /// The operating point from zero. The caller must `deinit` it.
    fn cold(bench: *Bench) !op.Batch(technique) {
        var batch: op.Batch(technique) = try .init(testing.allocator, bench.context(), 1);
        errdefer batch.deinit(testing.allocator);
        try batch.prepare(testing.allocator, bench.context(), &.{.{}});
        batch.stampStepSize(bench.context());
        try batch.solve(testing.allocator, bench.context());
        return batch;
    }
};

/// The saturation current of the tests' plain diode, in amperes.
const saturation = 1e-14;

// ---- private ----

/// A diode of one ampere at `vt ln(1 A / is)` that clamps a pulse of 200 V, behind 1 kOhm and with 1 pF at its node, to `rail`, or that a coil of 5 uH drives in place of the
/// resistor, from -100 V to 95.2 V. Nodes: the source's, the diode's, the rail.
fn clamp(gpa: Allocator, coil: bool, rail: f64) !core.circuit.Circuit {
    const diode = std.meta.stringToEnum(device.Kind, "diode") orelse return error.SkipZigTest;
    const card = try device.prepare(gpa, diode, if (coil) &.{ .{ .name = "is", .value = 4e-12 }, .{ .name = "rs", .value = 7e-3 }, .{ .name = "cjo", .value = 112e-12 } } else &.{.{ .name = "is", .value = saturation }}, &.{});
    defer gpa.free(card);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .voltage_sources = 2, .waveform_values = 7, .resistors = 1, .capacitors = 1, .batches = 2 });
    errdefer b.deinit();
    const source, const node, const top = .{ b.node("s"), b.node("y"), b.node("o") };
    b.voltageWaveform(source, ground, .{ .pulse = if (coil) .{ .low = -100, .high = 95.2, .delay = 1e-6, .rise = 10e-9, .fall = 10e-9, .width = 1e-6, .period = 3e-6 } else .{ .low = 0, .high = 200, .delay = 0.1e-6, .rise = 10e-9, .fall = 10e-9, .width = 1e-6, .period = 2e-6 } });
    b.voltageSource(top, ground, rail);
    if (coil) (try device.card(&b, .lrs, .{}, 1)).instance(&b, .{ source, node }, .{ .l = 5e-6, .rs = 0 }) else {
        b.resistor(source, node, 1e3);
        b.capacitor(node, ground, 1e-12);
    }
    try (try device.productionCard(&b, diode, card, 1)).instance(&b, &.{ node, top }, &.{});
    return b.finish();
}

/// The transients of `rows` on `circuit`, `steps` of each together, on `workers`; the report lives in `arena`.
fn transients(arena: Allocator, circuit: *const core.circuit.Circuit, rows: []const tran.Params, points: []const op.Params, steps: u16, workers: u32) !run.Report {
    var pool: exec.Pool = try .init(testing.allocator, testing.io, workers);
    defer pool.deinit(testing.allocator);
    const queries = try arena.alloc(core.Query, rows.len);
    for (queries, 0..) |*query, row| query.* = .{ .analysis = run.tagOf("tran"), .params = @intCast(row) };
    var ledger: probe.Ledger = try .init(testing.allocator, workers, @intCast(2 * rows.len));
    defer ledger.deinit(testing.allocator);
    return run.run(testing.allocator, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .queries = queries, .parameters = .{ .op = points, .tran = rows }, .machine = &machine, .overrides = .{ .window = steps, .bypass = .none } });
}

/// `trigger.build`'s circuit of Gummel-Poon transistors, `coverage/found/schmitt_op_330kV.txt`; the test skips without the model.
fn gummelPoon(gpa: Allocator) !core.circuit.Circuit {
    const kind = std.meta.stringToEnum(device.Kind, "gummel_poon") orelse return error.SkipZigTest;
    const card = try device.prepare(gpa, kind, &.{ .{ .name = "bf", .value = 80 }, .{ .name = "is", .value = 1e-15 }, .{ .name = "rb", .value = 100 }, .{ .name = "rc", .value = 10 }, .{ .name = "vaf", .value = 50 } }, &.{});
    defer gpa.free(card);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = trigger.nodes, .name_bytes = 32, .resistors = 6, .voltage_sources = 2, .batches = 1 });
    errdefer b.deinit();
    var node: [trigger.nodes]NodeId = undefined;
    for (&node, [_][]const u8{ "vdd", "s", "c1", "c2", "b2", "e", "b1" }) |*id, name| id.* = b.node(name);
    b.voltageSource(node[0], ground, 5);
    b.voltageSource(node[1], ground, 0);
    for ([_]struct { u8, ?u8, f64 }{ .{ 0, 2, 2200 }, .{ 0, 3, 1000 }, .{ 2, 4, 1000 }, .{ 4, null, 10_000 }, .{ 5, null, 330 }, .{ 1, 6, 1000 } }) |r| b.resistor(node[r[0]], if (r[1]) |k| node[k] else ground, r[2]);
    const pair = try device.productionCard(&b, kind, card, 2);
    try pair.instance(&b, &.{ node[2], node[6], node[5], ground }, &.{});
    try pair.instance(&b, &.{ node[3], node[4], node[5], ground }, &.{});
    return b.finish();
}

// ---- tests ----

test "from anywhere, Newton ends where the currents balance: each start gives the circuit's one operating point" {
    // Oracle: the point Newton reaches from zero (`fixtures/trigger.zig`). Some lane must have been refused on its way.
    try testing.expect(try trigger.refusedFrom(testing.allocator, 100) > 0);
}

test "a lane looked at once more leaves the lanes beside it as they are alone, bit for bit" {
    // Oracle: each start of the test above solved as a batch of one lane.
    const gpa = testing.allocator;
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    var prng: std.Random.DefaultPrng = .init(0xba1a);
    for (0..100) |_| {
        const starts = try trigger.startAnywhere(gpa, prng.random());
        defer gpa.free(starts);
        var together = try trigger.solveFrom(gpa, bench.context(), starts);
        defer together.deinit(gpa);
        for (0..trigger.lanes) |lane| {
            var alone = try trigger.solveFrom(gpa, bench.context(), starts[lane * trigger.nodes ..][0..trigger.nodes]);
            defer alone.deinit(gpa);
            try testing.expectEqual(alone.ladder.records[0].total(), together.ladder.records[lane].total());
            for (alone.x[0..bench.circuit.unknown_count], 0..) |value, unknown| {
                try testing.expectEqual(@as(u64, @bitCast(value)), @as(u64, @bitCast(together.x[laneIndex(unknown, lane, trigger.lanes)])));
            }
        }
    }
}

test "a point that does not balance names its row and the current that is missing there" {
    // Oracle: Ohm's law. With its base 0.1 V under the input the first transistor is off, and
    // all that meets at the base is the 1 kOhm to the input: 0.1 mA flows in and nothing out.
    const gpa = testing.allocator;
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const context = bench.context();
    var batch = try bench.cold();
    defer batch.deinit(gpa);
    const room = try gpa.alloc(f64, balance.roomOf(context));
    defer gpa.free(room);
    const point = .{ .lanes = 1, .x = batch.x, .planes = &batch.planes, .cells = batch.stage.cells, .residual = batch.planes.residual };
    try testing.expectEqual(@as(?balance.Missing, null), balance.missing(room, context, point, 0));
    const base = 6;
    batch.x[base] = 0.88;
    assembly.linearize(.iteration, &bench.circuit, context.layout, &batch.stage, batch.x, &bench.pool, .w1, context.site);
    technique.assemble(context.system, batch.stage, &batch.planes, batch.x[0..bench.circuit.unknown_count], &bench.pool, .w1, context.site);
    const missing = (balance.missing(room, context, point, 0)).?;
    try testing.expectEqual(@as(u32, base), missing.unknown);
    try testing.expectApproxEqAbs(-1e-4, missing.amount, 1e-10);
}

test "the short look calls no point balanced that the whole sheet does not, and a planted false one neither" {
    // Oracle: the sheet itself, `missing`, at 20,000 points anywhere about the circuit's own: evaluated there, then moved on
    // as Newton's last step does, by a picovolt to ten volts each.
    const gpa = testing.allocator;
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const context = bench.context();
    const n = bench.circuit.unknown_count;
    var batch = try bench.cold();
    defer batch.deinit(gpa);
    const room = try gpa.alloc(f64, balance.roomOf(context));
    defer gpa.free(room);
    const rest = try gpa.dupe(f64, batch.x);
    defer gpa.free(rest);
    const point = .{ .lanes = 1, .x = batch.x, .planes = &batch.planes, .cells = batch.stage.cells, .residual = batch.planes.residual };
    try testing.expect(balance.holds(context, point, 0));
    var prng: std.Random.DefaultPrng = .init(0x511);
    const random = prng.random();
    var seen: [2][2]u32 = @splat(@splat(0));
    for (0..20_000) |_| {
        for ([2]bool{ true, false }) |evaluated| {
            const size = std.math.pow(f64, 10, 13 * random.float(f64) - 12);
            for (batch.x[0..n], rest[0..n]) |*x, at| x.* = (if (evaluated) at else x.*) + size * (2 * random.float(f64) - 1);
            if (!evaluated) continue;
            assembly.linearize(.iteration, &bench.circuit, context.layout, &batch.stage, batch.x, &bench.pool, .w1, context.site);
            technique.assemble(context.system, batch.stage, &batch.planes, batch.x[0..n], &bench.pool, .w1, context.site);
        }
        const short, const whole = .{ balance.holds(context, point, 0), balance.missing(room, context, point, 0) == null };
        try testing.expect(whole or !short);
        seen[@intFromBool(short)][@intFromBool(whole)] += 1;
    }
    // Both ways were asked of right points and of false ones.
    try testing.expect(seen[1][1] > 1000 and seen[0][0] > 1000);
    // False points planted in each row: far off, none, and the smallest that the sheet refuses, which a look three times
    // too generous takes for right. And an unknown that ran off after the evaluation.
    @memcpy(batch.x, rest);
    assembly.linearize(.iteration, &bench.circuit, context.layout, &batch.stage, batch.x, &bench.pool, .w1, context.site);
    technique.assemble(context.system, batch.stage, &batch.planes, batch.x[0..n], &bench.pool, .w1, context.site);
    for (0..n) |row| {
        const right = batch.planes.residual[row];
        var least: [2]f64 = .{ 0, 1e3 };
        for (0..200) |_| {
            const middle = if (least[0] == 0) least[1] / 2 else @sqrt(least[0] * least[1]);
            batch.planes.residual[row] = middle;
            least[@intFromBool(balance.missing(room, context, point, 0) != null)] = middle;
        }
        for ([_]f64{ 1e3, -1e3, std.math.nan(f64), least[1] }) |wrong| {
            batch.planes.residual[row] = wrong;
            try testing.expect(!balance.holds(context, point, 0));
            try testing.expectEqual(row, balance.missing(room, context, point, 0).?.unknown);
        }
        batch.planes.residual[row] = right;
        batch.x[row] = std.math.inf(f64);
        try testing.expect(!balance.holds(context, point, 0));
        batch.x[row] = rest[row];
    }
}

test "a lane whose points never balance takes every rung once and fails: it goes round no ladder" {
    // Oracle: the ladder's own bound (`Options.iterationsMax`), with every solve converging in
    // two iterations and every point that would end the climb refused.
    const gpa = testing.allocator;
    for ([_]core.Accuracy{ .{}, .{ .gminsteps = 10, .srcsteps = 10 }, .{ .gminsteps = 0, .srcsteps = 0 } }) |accuracy| {
        const options: continuation.Options = .of(accuracy);
        var ladder: continuation.Ladder = try .init(gpa, 1, 1, options);
        defer ladder.deinit(gpa);
        var state: newton.State = try .init(gpa, 1, options.itl1);
        defer state.deinit(gpa);
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var x: [1]f64 = .{1};
        var refused: u32 = 0;
        var iterations: u64 = 0;
        while (state.running()) : (iterations += 1) {
            try testing.expect(iterations < options.iterationsMax());
            newton.accept(&state, &x, &.{0}, &.{true}, .of(accuracy), &pool, .w1);
            if (state.verdicts[0] == .converged and ladder.ends(0)) {
                state.refuse(0);
                refused += 1;
            }
            _ = ladder.advance(&state, &x);
        }
        try testing.expectEqual(newton.Verdict.failed, state.verdicts[0]);
        try testing.expectEqual(@as(?continuation.Rung, null), ladder.records[0].converged_on);
        try testing.expect(refused >= options.itl1 - 1);
    }
}

test "a period of shooting stays at the operating point from any start, or says that it failed" {
    // Oracle: with its sources constant the trigger's only orbit is its operating point, so
    // every time step ends there. Shooting puts a period's start where its own Newton wants
    // it. Without the check some start gives steps of millions of volts called converged.
    const gpa = testing.allocator;
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const context = bench.context();
    const n = bench.circuit.unknown_count;
    var cold = try bench.cold();
    defer cold.deinit(gpa);
    const steps = 3;
    var flow: periodic.Flow(technique) = try .init(gpa, context, trigger.lanes, steps, false);
    defer flow.deinit(gpa);
    const given = try gpa.alloc(f64, n * trigger.lanes);
    defer gpa.free(given);
    var prng: std.Random.DefaultPrng = .init(0xba1a);
    var reached: u32 = 0;
    for (0..200) |_| {
        const starts = try trigger.startAnywhere(gpa, prng.random());
        defer gpa.free(starts);
        @memset(given, 0);
        for (starts, 0..) |volts, k| given[laneIndex(k % trigger.nodes, k / trigger.nodes, trigger.lanes)] = volts;
        try flow.period(gpa, context, given, &@as([trigger.lanes]f64, @splat(1e-6)));
        for (flow.failed, 0..) |failed, lane| {
            if (failed) continue;
            reached += 1;
            for (1..steps + 1) |step| try trigger.expectPoint(cold.x, context.accuracy, flow.point(step), lane, trigger.lanes);
        }
    }
    try testing.expect(reached > 0);
}

test "a transient from given voltages runs through points that balance, or says that it failed" {
    // Oracle: the trigger has no charge and constant sources, so every time point is its
    // operating point. Without the check start 339 of this seed publishes points of 1e9 V one
    // step at a time, and start 237 of 1e14 V in a window of steps.
    const gpa = testing.allocator;
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    var cold = try bench.cold();
    defer cold.deinit(gpa);
    const n = bench.circuit.unknown_count;
    var prng: std.Random.DefaultPrng = .init(0xba1a);
    var reached: u32 = 0;
    for (0..420) |k| {
        const starts = try trigger.startAnywhere(gpa, prng.random());
        defer gpa.free(starts);
        if (k < 230) continue;
        const given = try gpa.alloc(f64, n);
        defer gpa.free(given);
        @memset(given, 0);
        @memcpy(given[0..trigger.nodes], starts[0..trigger.nodes]);
        for ([_]u16{ 1, 6 }) |steps| {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            const report = try run.run(gpa, arena.allocator(), testing.io, &bench.pool, &bench.ledger, .{ .circuit = &bench.circuit, .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }}, .parameters = .{ .tran = &[_]tran.Params{.{ .end = 1e-9, .print_step = 1e-11, .start = .{ .initial = given } }} }, .machine = &machine, .overrides = .{ .window = steps } });
            // One step at a time every start comes to the point; a window of steps may give up.
            if (steps == 1) try testing.expectEqual(.complete, report.statuses[0]);
            if (report.statuses[0] != .complete) continue;
            reached += 1;
            const result = report.results[0];
            errdefer std.debug.print("start {d}, window {d}\n", .{ k, steps });
            for (1..result.npoints) |point| try trigger.expectPoint(cold.x, .{}, result.data[point * result.varnames.len + 1 ..][0..n], 0, 1);
        }
    }
    try testing.expect(reached > 10);
}

test "a diode beside a hundred volts stands where its own law puts it at every step, in the loop, in a window and in lanes" {
    // Oracle: the diode's law with the resistor's: once the pulse is flat, i = (200 - v) / 1 kOhm = is (exp((v - rail) / vt) - 1), by bisection. `reltol` of 100 V is four times
    // the 26 mV a junction comes down in an iteration, and the point after the edge was published with it 0.2 V too far on. A row may miss a thirtieth of the currents that meet there, 1.6 mV by that law. A lane has the bytes of its run alone, and several workers those of one.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const memory = arena.allocator();
    const rails = [_]f64{ 100, 5, 150 };
    var circuit = try clamp(gpa, false, rails[0]);
    defer circuit.deinit();
    var points: [rails.len]op.Params = undefined;
    var rows: [rails.len]tran.Params = undefined;
    for (rails, &points, &rows, 0..) |rail, *point, *row, k| {
        point.* = .{ .source = .from(1), .volts = rail };
        row.* = .{ .end = 1e-6, .print_step = 10e-9, .start = .{ .operating_point = @intCast(k) }, .source = .from(1), .volts = rail };
    }
    const together = try transients(memory, &circuit, &rows, &points, 1, 1);
    for (rails, points, rows, together.results) |rail, point, row, lane| {
        var first = row;
        first.start = .{ .operating_point = 0 };
        const vt = 1.380649e-23 * 300.15 / 1.602176634e-19;
        var low: f64 = 0;
        var high: f64 = 1;
        for (0..60) |_| {
            const middle = (low + high) / 2;
            if (saturation * (@exp(middle / vt) - 1) > (200 - rail - middle) / 1e3) high = middle else low = middle;
        }
        for ([_]u16{ 1, 4 }) |steps| {
            const alone = (try transients(memory, &circuit, &.{first}, &.{point}, steps, 1)).results[0];
            const crew = (try transients(memory, &circuit, &.{first}, &.{point}, steps, 4)).results[0];
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(alone.data), std.mem.sliceAsBytes(crew.data));
            if (steps == 1) try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(alone.data), std.mem.sliceAsBytes(lane.data));
            var flat: u32 = 0;
            for (0..alone.npoints) |at| {
                const values = alone.data[at * alone.varnames.len ..];
                // 50 time constants of the node behind the diode, which are of picoseconds.
                if (values[0] < 0.1102e-6) continue;
                flat += 1;
                errdefer std.debug.print("rail {d}, {d} steps together, {e} s: {d} for {d}\n", .{ rail, steps, values[0], values[2] - rail, low });
                try testing.expectApproxEqAbs(rail + low, values[2], 2e-3);
            }
            try testing.expect(flat > 40);
        }
    }
}

test "a point at rest beside a hundred volts balances by the currents that flow, not by what the volts would drive to ground" {
    // Oracle: a divider's, for the diode across its middle blocks: 50 of the 70 kOhm. Its point was 96.8 V for 71.4, complete: 8 mA were missing at a node of 200 Ohm, which at 97 V to ground would carry half an ampere on
    // either side of it and carries 0.04 mA.
    const gpa = testing.allocator;
    const diode = std.meta.stringToEnum(device.Kind, "diode") orelse return error.SkipZigTest;
    const card = try device.prepare(gpa, diode, &.{.{ .name = "is", .value = saturation }}, &.{});
    defer gpa.free(card);
    const ohms = [_]f64{ 2e3, 100, 17e3, 700, 200, 50e3 };
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = ohms.len, .name_bytes = 16, .voltage_sources = 1, .resistors = ohms.len, .batches = 1 });
    errdefer b.deinit();
    var node: [ohms.len]NodeId = undefined;
    for (&node, [_][]const u8{ "a", "0", "1", "2", "3", "4" }) |*id, name| id.* = b.node(name);
    b.voltageSource(node[0], ground, 0);
    for (node, ohms, 1..) |from, ohm, next| b.resistor(from, if (next < node.len) node[next] else ground, ohm);
    try (try device.productionCard(&b, diode, card, 1)).instance(&b, &.{ node[5], node[1] }, &.{});
    var circuit = try b.finish();
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 5);
    defer ledger.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var points: [5]op.Params = undefined;
    var queries: [5]core.Query = undefined;
    for (&points, &queries, [_]f64{ 5, 50, 100, 400, 1000 }, 0..) |*point, *query, volts, row| point.*, query.* = .{ .{ .source = .from(0), .volts = volts }, .{ .analysis = run.tagOf("op"), .params = @intCast(row) } };
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{ .circuit = &circuit, .queries = &queries, .parameters = .{ .op = &points }, .machine = &machine });
    for (points, report.results, report.statuses) |point, result, status| {
        try testing.expectEqual(.complete, status);
        try testing.expectApproxEqRel(point.volts * 50.0 / 70.0, result.data[5], 1e-5);
    }
}

test "a coil that rings with a diode's junction is never handed a current that the diode does not carry" {
    // Oracle: this simulator and ngspice 47 at reltol 1e-6 and a tenth of a nanosecond a step, which agree to seven digits: -422.45 V at the least and -0.34780 A in the coil. At the usual tolerances the ringing is a tenth off
    // in either (-337 V in ngspice). A diode 1 V forward at the end of a step handed the coil -4.9 A, and the node went to -8,043 V, in a run called complete.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try clamp(gpa, true, 68);
    defer circuit.deinit();
    const report = try transients(arena.allocator(), &circuit, &.{.{ .end = 20e-6, .print_step = 20e-9 }}, &.{.{}}, 1, 1);
    try testing.expectEqual(.complete, report.statuses[0]);
    const result = report.results[0];
    var volts: f64 = 0;
    for (0..result.npoints) |at| volts = @min(volts, result.data[at * result.varnames.len + 2]);
    try testing.expectApproxEqRel(-422.45, volts, 0.15);
}

test "harmonic balance from any guess ends at the operating point, or says that it failed" {
    // Oracle: as for shooting: every sample is the operating point. The mean conductance takes
    // another pivot order from one iteration to the next here, which the factor must follow.
    const gpa = testing.allocator;
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const context = bench.context();
    var cold = try bench.cold();
    defer cold.deinit(gpa);
    const harmonics = 1;
    const samples = 2 * harmonics + 1;
    const guess = try gpa.alloc(f64, bench.circuit.unknown_count * samples);
    defer gpa.free(guess);
    var prng: std.Random.DefaultPrng = .init(0xba1a);
    var reached: u32 = 0;
    for (0..150) |_| {
        const starts = try trigger.startAnywhere(gpa, prng.random());
        defer gpa.free(starts);
        @memset(guess, 0);
        for (0..trigger.nodes) |node| @memset(guess[node * samples ..][0..samples], starts[node]);
        var tones: periodic.Balance(technique) = try .init(gpa, context, harmonics, false);
        defer tones.deinit(gpa);
        const solved = try tones.solve(gpa, context, guess, 1e-6, null, .{});
        if (!solved.converged) continue;
        reached += 1;
        for (0..samples) |sample| try trigger.expectPoint(cold.x, context.accuracy, tones.solution(), sample, samples);
    }
    try testing.expect(reached > 0);
}

test "a sweep through hysteresis follows its own branch, up and down, joined from segments on any workers" {
    // Oracle: what a sweep is (ngspice's `dctrcurv.c`): every point solved from the one before
    // it, here one after the other. Between the trigger's two thresholds the way up and the way
    // down are two solutions, and a segment that starts afresh there finds a third between them.
    // That one piece's iterations are the measure of the cut one's (ST13): a tenth more for the
    // walk and one more jump past the threshold, its costliest point, which the walk makes too.
    const gpa = testing.allocator;
    var bench: Bench = undefined;
    try bench.init();
    defer bench.deinit();
    const context = bench.context();
    const n = bench.circuit.unknown_count;
    const count = 401;
    var ways: [2][]f64 = undefined;
    for (&ways) |*way| way.* = try gpa.alloc(f64, count * n);
    defer for (ways) |way| gpa.free(way);
    for (ways, [_]dc.Params{ .{ .swept = .{ .source = .from(1) }, .start = 0, .stop = 4, .step = 0.01 }, .{ .swept = .{ .source = .from(1) }, .start = 4, .stop = 0, .step = -0.01 } }) |way, sweep| {
        try testing.expectEqual(count, sweep.count());
        var batch: op.Batch(technique) = try .init(gpa, context, 1);
        defer batch.deinit(gpa);
        try batch.prepare(gpa, context, &.{.{ .source = .from(1), .volts = sweep.value(0) }});
        batch.stampStepSize(context);
        try batch.solve(gpa, context);
        const last = try gpa.alloc(f64, batch.x.len);
        defer gpa.free(last);
        var alone: u64 = 0;
        var jump: u64 = 0;
        for (0..count) |k| {
            if (k > 0) {
                @memcpy(last, batch.x);
                try batch.solveNext(gpa, context, .{ .source = .from(1), .volts = sweep.value(@intCast(k)) }, last);
            }
            try testing.expectEqual(newton.Verdict.converged, batch.state.verdicts[0]);
            @memcpy(way[k * n ..][0..n], batch.x[0..n]);
            alone += batch.ladder.records[0].total();
            jump = @max(jump, batch.ladder.records[0].total());
        }
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var published: std.enums.EnumArray(plan.Initialiser, ?[]const f64) = .initFill(null);
        for ([_]u32{ 1, 3, 1, 3 }, [_]plan.Initialiser{ .wave_order, .wave_order, .continuation, .continuation }) |workers, initialiser| {
            var pool: exec.Pool = try .init(gpa, testing.io, workers);
            defer pool.deinit(gpa);
            var ledger: probe.Ledger = try .init(gpa, workers, 1);
            defer ledger.deinit(gpa);
            const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{ .circuit = &bench.circuit, .queries = &.{.{ .analysis = run.tagOf("dc"), .params = 0 }}, .parameters = .{ .dc = &.{sweep} }, .machine = &machine, .overrides = .{ .initialiser = initialiser } });
            try testing.expectEqual(sched.Status.complete, report.statuses[0]);
            errdefer std.debug.print("{t}: {d} iterations, in one piece {d}, its jump {d}\n", .{ initialiser, report.iterations[0], alone, jump });
            if (initialiser == .continuation) try testing.expect(10 * @as(u64, report.iterations[0]) <= 11 * alone + 10 * jump);
            const data = report.results[0].data;
            for (0..count) |k| for (0..trigger.nodes) |node| {
                const volts = way[k * n + node];
                errdefer std.debug.print("input {d}, node {d}\n", .{ sweep.value(@intCast(k)), node });
                try testing.expectApproxEqAbs(volts, data[k * (n + 1) + 1 + node], 2 * (context.accuracy.reltol * @abs(volts) + context.accuracy.vntol));
            };
            if (published.get(initialiser)) |first| try testing.expectEqualSlices(u64, @ptrCast(first), @ptrCast(data));
            published.set(initialiser, data);
        }
    }
    // The two ways part between the thresholds: collector 2 a volt and more.
    var parted: u32 = 0;
    for (0..count) |k| parted += @intFromBool(@abs(ways[0][k * n + 3] - ways[1][(count - 1 - k) * n + 3]) > 1);
    try testing.expect(parted > 20);
}

test "the trigger of Gummel-Poon transistors stands where ngspice has it at every input, from the wave-order start too" {
    // Oracle: ngspice 47's operating points. Base and collector resistance and the Early
    // voltage together sent four of these inputs to hundreds of kilovolts (48a28319).
    const gpa = testing.allocator;
    var circuit = try gummelPoon(gpa);
    defer circuit.deinit();
    for ([_]struct { input: f64, c1: f64, e: f64 }{ .{ .input = 0.5, .c1 = 3.0759718374, .e = 1.380844458 }, .{ .input = 0.93, .c1 = 3.0759718379, .e = 1.3808444581 }, .{ .input = 0.94, .c1 = 3.0759718379, .e = 1.3808444581 }, .{ .input = 0.98, .c1 = 3.0759718379, .e = 1.3808444582 }, .{ .input = 1.0, .c1 = 3.0759718379, .e = 1.3808444582 }, .{ .input = 3.0, .c1 = 1.006754687, .e = 0.95661204112 } }) |case| for ([_]plan.Initialiser{ .wave_order, .continuation }) |initialiser| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 1);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{ .circuit = &circuit, .queries = &.{.{ .analysis = run.tagOf("op"), .params = 0 }}, .parameters = .{ .op = &[_]op.Params{.{ .source = .from(1), .volts = case.input }} }, .machine = &machine, .overrides = .{ .initialiser = initialiser } });
        errdefer std.debug.print("input {d}, {t}\n", .{ case.input, initialiser });
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        const data = report.results[0].data;
        try testing.expectApproxEqAbs(case.c1, data[2], 2 * (1e-3 * case.c1 + 1e-6));
        try testing.expectApproxEqAbs(case.e, data[5], 2 * (1e-3 * case.e + 1e-6));
    };
}

test "the trigger of Gummel-Poon transistors sweeps up and down as ngspice does" {
    // Oracle: ngspice 47's own two sweeps, `dc vin 0 4 0.01` and back: the two collectors on
    // both sides of the thresholds, 1.29 V on the way down and 2.16 V on the way up.
    const gpa = testing.allocator;
    const Row = struct { input: f64, up: [2]f64, down: [2]f64 };
    const rows = [_]Row{
        .{ .input = 0.5, .up = .{ 3.075972, 1.47004 }, .down = .{ 3.075972, 1.47004 } },
        .{ .input = 1.29, .up = .{ 3.075972, 1.47004 }, .down = .{ 1.204281, 4.997835 } },
        .{ .input = 1.33, .up = .{ 3.075972, 1.47004 }, .down = .{ 1.000275, 5.0 } },
        .{ .input = 1.5, .up = .{ 3.075972, 1.47004 }, .down = .{ 0.752014, 5.0 } },
        .{ .input = 1.8, .up = .{ 3.075964, 1.470041 }, .down = .{ 0.78696, 5.0 } },
        .{ .input = 2.0, .up = .{ 3.059831, 1.472296 }, .down = .{ 0.820144, 5.0 } },
        .{ .input = 2.1, .up = .{ 2.828769, 1.506545 }, .down = .{ 0.837712, 5.0 } },
        .{ .input = 2.15, .up = .{ 2.551228, 1.562276 }, .down = .{ 0.846656, 5.0 } },
        .{ .input = 2.17, .up = .{ 0.85023, 5.0 }, .down = .{ 0.85026, 5.0 } },
        .{ .input = 3.0, .up = .{ 1.006755, 5.0 }, .down = .{ 1.006755, 5.0 } },
    };
    var circuit = try gummelPoon(gpa);
    defer circuit.deinit();
    const stride = circuit.unknown_count + 1;
    for ([_]dc.Params{ .{ .swept = .{ .source = .from(1) }, .start = 0, .stop = 4, .step = 0.01 }, .{ .swept = .{ .source = .from(1) }, .start = 4, .stop = 0, .step = -0.01 } }, 0..) |sweep, way| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 1);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{ .circuit = &circuit, .queries = &.{.{ .analysis = run.tagOf("dc"), .params = 0 }}, .parameters = .{ .dc = &.{sweep} }, .machine = &machine, .overrides = .{ .initialiser = .wave_order } });
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        for (rows) |row| {
            const point: usize = @intFromFloat(@round((row.input - sweep.start) / sweep.step));
            for (if (way == 0) row.up else row.down, [_]usize{ 2, 3 }) |volts, node| {
                errdefer std.debug.print("input {d}, way {d}, node {d}\n", .{ row.input, way, node });
                try testing.expectApproxEqAbs(volts, report.results[0].data[point * stride + 1 + node], 2 * (1e-3 * volts + 1e-6));
            }
        }
    }
}
