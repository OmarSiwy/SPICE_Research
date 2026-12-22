//! Suite: a window of time steps (`src/window/`). A window of one lane
//! against the loop that solves one step at a time; every width on one
//! worker and on several; each accepted point checked again on its own, by
//! ngspice's test and its grid rule; the rounds a window saves; what a
//! window refuses, and memory running out inside one.
//! Cites: docs/DECISIONS.md TW1 to TW9; round 5 `window`; ngspice `niconv.c`,
//! `cktterr.c` and `dctran.c` through `solver.integrate`.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const solver = @import("solver");
const assembly = @import("assembly");
const registry = @import("registry");
const plan = @import("plan");
const run = @import("run");
const events = @import("events");
const circuits = @import("circuits");
const cards = @import("bench_cards");
const technique = @import("techniques").Module(.charge_flux_mna);
const tran = @import("analyses").Module(.tran);
const windowed = @import("window");
const Circuit = core.circuit.Circuit;
const newton = solver.nonlinear.newton;
const clock = solver.integrate.clock;

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// The chain under test: BSIM4 inverters behind a pulse train, all of
/// them switching, edges as breakpoints and steps cut by truncation.
const shape: circuits.CmosChain = .{ .stages = 7, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters };
const end = 1.2e-9;
const print_step = 20e-12;

/// The free ring: square-law transistors that limit, no state, no edge.
const ring: circuits.Ring = .{ .stages = 5 };
/// Two of its outputs at half the supply.
const ring_watched = [_]tran.Crossing{
    .{ .node = .from(1), .threshold = circuits.supply_volts / 2 },
    .{ .node = .from(3), .threshold = circuits.supply_volts / 2 },
};

/// A transient through the spine and what it reports.
const Ran = struct { data: []const f64, events: []const f64, steps: registry.analysis.Steps, status: @import("sched").Status };

/// The parts of a session the certificate and the bare window run on.
const Bench = struct {
    pool: exec.Pool,
    ledger: probe.Ledger,
    layout: assembly.Layout,
    system: technique.System,
    symbolic: solver.linear.sparse_lu.Symbolic,

    fn init(gpa: Allocator, circuit: *const Circuit) !Bench {
        var bench: Bench = undefined;
        bench.pool = try .init(gpa, testing.io, 1);
        errdefer bench.pool.deinit(gpa);
        bench.ledger = try .init(gpa, 1, 1);
        errdefer bench.ledger.deinit(gpa);
        bench.layout = try .init(gpa, circuit);
        errdefer bench.layout.deinit(gpa);
        bench.system = try technique.unknowns(gpa, circuit, bench.layout);
        errdefer bench.system.deinit();
        bench.symbolic = try .init(gpa, bench.system.conductance.pattern, .minimum_degree);
        return bench;
    }

    fn deinit(bench: *Bench, gpa: Allocator) void {
        bench.symbolic.deinit(gpa);
        bench.system.deinit();
        bench.layout.deinit(gpa);
        bench.ledger.deinit(gpa);
        bench.pool.deinit(gpa);
    }

    fn context(bench: *Bench, circuit: *const Circuit) tran.Context(technique) {
        return .{
            .circuit = circuit,
            .layout = bench.layout,
            .system = &bench.system,
            .linear = .{ .sparse_lu = .{ .symbolic = &bench.symbolic } },
            .accuracy = .{},
            .pool = &bench.pool,
            .width = .w4,
            .site = .{ .io = testing.io, .ledger = &bench.ledger, .worker = 0, .query = .from(0) },
        };
    }
};

// ---- private ----

/// Runs `params` on `circuit` through the spine with `lanes` steps at once
/// on `workers`; the waveform lives in `arena`.
fn transient(gpa: Allocator, arena: Allocator, circuit: *const Circuit, params: tran.Params, lanes: u32, workers: u32) !Ran {
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .tran = &.{params} },
        .machine = &machine,
        .overrides = .{ .window = lanes },
    });
    try testing.expectEqual(lanes, report.plans[0].?.where.window);
    return .{ .data = report.results[0].data, .events = report.events[0], .steps = report.steps[0], .status = report.statuses[0] };
}

/// The run of the chain from its input-low state.
fn chainParams(start: []const f64, step: f64) tran.Params {
    return .{ .end = end, .print_step = step, .start = .{ .initial = start } };
}

/// A few periods of the ring from its kicked state.
fn ringParams(start: []const f64, watched: []const tran.Crossing) tran.Params {
    return .{ .end = 5e-9, .print_step = 50e-12, .start = .{ .initial = start }, .crossings = watched };
}

/// The first of every run of events closer than 0.1 ps, in `arena`.
fn placesOf(arena: Allocator, times: []const f64) ![]const f64 {
    var places: std.ArrayList(f64) = .empty;
    for (times, 0..) |at, index| {
        if (index == 0 or at - times[index - 1] > 0.1e-12) try places.append(arena, at);
    }
    return places.items;
}

/// How far the furthest event of `ran` stands from the nearest watched
/// level, in volts; an event that is no accepted point is an error. `row`
/// is a point's length.
fn offLevel(ran: Ran, watched: []const tran.Crossing, row: usize) !f64 {
    var furthest: f64 = 0;
    for (ran.events) |at| {
        const point = for (0..ran.data.len / row) |index| {
            if (ran.data[index * row] == at) break ran.data[index * row + 1 ..][0 .. row - 1];
        } else return error.EventIsNoPoint;
        var nearest = std.math.inf(f64);
        for (watched) |crossing| nearest = @min(nearest, @abs(point[crossing.node.index()] - crossing.threshold));
        furthest = @max(furthest, nearest);
    }
    return furthest;
}

/// The lane of a transient that takes ngspice's grid.
fn laneOf(params: tran.Params) clock.Lane {
    return .{ .end = params.end, .print_step = params.print_step, .grid = .of(solver.integrate.policy.stepMax(params.step_max, params.print_step, params.end)), .kind = .ngspice, .method = params.method };
}

/// Checks each point of `data` (time, then the unknowns) as `every accepted
/// step` says; returns how many steps end before the clock's own proposal.
fn certify(gpa: Allocator, circuit: *const Circuit, params: tran.Params, data: []const f64) !u32 {
    const n: usize = circuit.unknown_count;
    var bench: Bench = try .init(gpa, circuit);
    defer bench.deinit(gpa);
    const context = bench.context(circuit);
    const pool = context.pool;
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    const own = memory.allocator();
    var stage: assembly.Stage = try .init(own, circuit, bench.layout, 1, .none);
    var planes: technique.Planes = try .init(own, &bench.system, 1);
    var numeric: solver.linear.direct.Numeric = try .init(gpa, context.linear, 1);
    defer numeric.deinit(gpa);
    var rows: solver.integrate.past.Past = try .init(own, @intCast(n), 1);
    var bounding: assembly.StepCharges = try .init(own, circuit, bench.layout, 1);
    var state: newton.State = try .init(own, 1, 2);
    const jacobian_step = try own.alloc(f64, bench.system.conductance.pattern.slotCount());
    const volts = try own.alloc(f64, circuit.voltage_sources.volts.len);
    const x = try own.alloc(f64, n + 1);
    const dx = try own.alloc(f64, n);
    const history = try own.alloc(f64, n);
    const lane = laneOf(params);
    var starts: [2]u32 = undefined;
    const breakpoints = try events.breakpoints.gather(own, circuit, &.{.{ .end = lane.end, .merge = lane.grid.merge }}, &starts);

    @memset(x, 0);
    @memset(volts, 0);
    assembly.linearize(.step_size, circuit, bench.layout, &stage, x, pool, .w4, context.site);
    technique.stampLinear(&bench.system, circuit, stage, &planes, volts, pool, .w4, context.site);
    const base = try own.dupe(f64, planes.offset);
    @memcpy(x[0..n], data[1..][0..n]);
    assembly.seedLimits(circuit, bench.layout, &stage, x, pool);
    assembly.linearize(.iteration, circuit, bench.layout, &stage, x, pool, .w4, context.site);
    technique.deviceCharges(&bench.system, stage, &planes, pool, .w4);
    technique.charges(&bench.system, &planes, x[0..n], dx, pool, .w4);
    rows.start(dx);
    bounding.start(circuit, stage, x, pool, .w4);

    var grid: clock.State = .init(lane, breakpoints[0]);
    var cut: u32 = 0;
    const points = data.len / (n + 1);
    for (1..points) |point| {
        const at = data[point * (n + 1)];
        @memcpy(x[0..n], data[point * (n + 1) + 1 ..][0..n]);
        var attempt, var weights = clock.propose(lane, breakpoints[0..starts[1]], grid);
        if (attempt.target != at) {
            // The certificate's bounds are the run's but for their rounding; a rejected step ends earlier.
            try testing.expect(at < attempt.target + 1e-9 * attempt.step);
            cut += @intFromBool(at < attempt.target - 1e-9 * attempt.step);
            grid.proposed = at - grid.time;
            attempt, weights = clock.propose(lane, breakpoints[0..starts[1]], grid);
            try testing.expectApproxEqRel(at, attempt.target, 1e-14);
            attempt.target = at;
        }
        const weight = [1]f64{weights.current};
        const columns: [4][]const f64 = .{ &.{weights.previous}, &.{weights.before}, &.{weights.slope}, &.{0} };
        technique.stampCompanion(&bench.system, &planes, &weight, jacobian_step, pool, .w4);
        const sources = circuit.voltage_sources;
        core.circuit.waveform.valuesAt(sources.shapes, sources.parameter_starts, sources.parameters, &.{at}, &.{std.math.maxInt(u32)}, &.{0}, volts);
        technique.stampSources(&bench.system, &planes, base, volts);
        solver.integrate.companion.history(pool, .w4, columns, rows.reads(), history);
        assembly.seedLimits(circuit, bench.layout, &stage, x, pool);
        assembly.linearize(.iteration, circuit, bench.layout, &stage, x, pool, .w4, context.site);
        technique.assembleTransient(&bench.system, stage, &planes, x[0..n], .{ .weights = &weight, .jacobian_step = jacobian_step, .history = history }, pool, .w4, context.site);
        _ = try solver.linear.direct.factor(context.linear, &numeric, .{ .jacobian = planes.jacobian, .jacobian_step = jacobian_step, .weights = &weight }, .{}, gpa, pool, .w4);
        for (dx, planes.residual) |*entry, residual| entry.* = -residual;
        try solver.linear.direct.solve(context.linear, &numeric, dx, gpa, pool, .w4);
        state.verdicts[0] = .active;
        state.iterations[0] = 1;
        state.limited[0] = false;
        newton.accept(&state, x[0..n], dx, bench.system.voltage, .of(.{}), pool, .w4);
        try testing.expectEqual(newton.Verdict.converged, state.verdicts[0]);

        technique.charges(&bench.system, &planes, x[0..n], rows.at[0], pool, .w4);
        rows.rate(&weight, history, pool, .w4);
        bounding.measure(circuit, stage, x, columns, &weight, pool, .w4);
        var bound: [2][1]f64 = undefined;
        for (&bound, [_]u8{ attempt.order, 2 }) |*out, order| solver.integrate.policy.bounds(lane.method, &.{order}, .{
            .charges = .{ bounding.past.at[0], bounding.past.at[1], bounding.past.at[2], bounding.past.at[3] },
            .rates = bounding.past.rates,
            .steps = .{ &.{attempt.step}, &.{attempt.taken}, &.{attempt.taken_before} },
            .lane_count = 1,
        }, .{}, out, pool, .w4);
        grid, const result = clock.verdict(lane, breakpoints[0..starts[1]], attempt, .{ .converged = true, .bound = bound[0][0], .promoted = bound[1][0] });
        try testing.expectEqual(clock.Result.accepted, result);
        rows.accept(&.{true});
        bounding.past.accept(&.{true});
    }
    try testing.expectEqual(clock.Status.done, grid.status);
    return cut;
}

/// A window of one lane on `params`, which the spine leaves to the loop,
/// against that loop: the same steps, iterations and events, and every
/// value within `ulps` units in the last place of the greatest one.
fn expectLoop(gpa: Allocator, circuit: *const Circuit, params: tran.Params, start: []const f64, ulps: f64) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var bench: Bench = try .init(gpa, circuit);
    defer bench.deinit(gpa);
    const loop = try transient(gpa, arena.allocator(), circuit, params, 1, 1);
    var waveform: registry.analysis.Waveform = .{};
    defer waveform.points.deinit(gpa);
    defer waveform.events.deinit(gpa);
    const last = try gpa.alloc(f64, circuit.unknown_count);
    defer gpa.free(last);
    const outcome = try windowed.run(technique, gpa, bench.context(circuit), .{ .lane = laneOf(params), .held = std.math.maxInt(u32), .held_volts = 0, .start = start, .crossings = params.crossings, .lanes = 1 }, &waveform, last);
    try testing.expect(outcome.ran.done);
    try testing.expect(loop.steps.accepted > 50);
    try testing.expectEqual(loop.steps.accepted, outcome.ran.accepted);
    try testing.expectEqual(loop.steps.rejected, outcome.ran.rejected);
    try testing.expectEqual(loop.steps.iterations, outcome.ran.iterations);
    try testing.expectEqual(loop.steps.iterations, outcome.ran.rounds);
    try testing.expectEqual(loop.steps.events, outcome.ran.events);
    try testing.expectEqual(loop.data.len, waveform.points.items.len);
    if (ulps == 0) {
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(loop.data), std.mem.sliceAsBytes(waveform.points.items));
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(loop.events), std.mem.sliceAsBytes(waveform.events.items));
        return;
    }
    for (loop.data, waveform.points.items) |want, value| {
        try testing.expectApproxEqAbs(want, value, ulps * std.math.floatEps(f64) * @max(@abs(want), 1));
    }
}

test "a window of one lane is the loop that solves one step at a time, bit for bit" {
    // Oracle: the loop itself, through the spine: a window of one lane makes its attempts,
    // iterates and verdicts through other code (the sweep, the turns, a point's ring) and
    // must publish the same points, steps, iterations and events. On a ring of limiting
    // square-law transistors, by the trapezoid and by Gear-2, with nothing watched and with
    // two nodes watched, whose crossings cut steps short or are landed on.
    const gpa = testing.allocator;
    var circuit = try circuits.ring(gpa, ring);
    defer circuit.deinit();
    const start = try circuits.kicked(gpa, ring, circuits.supply_volts);
    defer gpa.free(start);
    for ([_]solver.integrate.coefficients.Method{ .trapezoid, .gear2 }) |method| {
        for ([_][]const tran.Crossing{ &.{}, &ring_watched }) |watched| {
            var params = ringParams(start, watched);
            params.method = method;
            try expectLoop(gpa, &circuit, params, start, 0);
        }
    }
}

test "a window of one lane keeps the loop's steps and iterations on BSIM4" {
    // Oracle: the loop, whose BSIM4 also commits path charges that come to the same but for
    // their rounding (`Window.readsState`): the same steps and iterations, the values within
    // the rounding of a few thousand such sums.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    const start = try circuits.cmosLow(gpa, shape);
    defer gpa.free(start);
    try expectLoop(gpa, &circuit, chainParams(start, print_step), start, 4096);
}

test "watched crossings settle on every width where the loop has them" {
    // Oracle: the loop's own events on the driven chain, whose phase its source fixes: a
    // node crosses its level at as many places, each within 2 ps of the loop's, what the
    // truncation tolerance leaves two step sequences on an edge; and every event is an
    // accepted point, no further from a watched level than twice the loop's furthest (a step
    // taken again to land on a crossing is solved afresh and lands beside it). A crossing cut an ulp short of its level is
    // crossed again at once, in the loop too, so events within 0.1 ps count as one.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    const start = try circuits.cmosLow(gpa, shape);
    defer gpa.free(start);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const watched = [_]tran.Crossing{
        .{ .node = .from(4), .threshold = circuits.cmos_supply_volts / 2 },
        .{ .node = .from(6), .threshold = circuits.cmos_supply_volts / 2 },
    };
    var params = chainParams(start, print_step);
    params.crossings = &watched;
    const row = circuit.unknown_count + 1;
    const loop = try transient(gpa, arena.allocator(), &circuit, params, 1, 1);
    const places = try placesOf(arena.allocator(), loop.events);
    try testing.expect(places.len >= 4);
    const off = try offLevel(loop, &watched, row);
    try testing.expectApproxEqAbs(0, off, 20e-3);
    for ([_]u32{ 2, 4, 8 }) |lanes| {
        const alone = try transient(gpa, arena.allocator(), &circuit, params, lanes, 1);
        const ran = try transient(gpa, arena.allocator(), &circuit, params, lanes, 2);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(alone.data), std.mem.sliceAsBytes(ran.data));
        const found = try placesOf(arena.allocator(), ran.events);
        try testing.expectEqual(places.len, found.len);
        for (places, found) |want, at| try testing.expectApproxEqAbs(want, at, 2e-12);
        try testing.expectApproxEqAbs(0, try offLevel(ran, &watched, row), 2 * off);
    }
}

test "every width gives the same bytes on one worker and on several" {
    // Oracle: the same window on one worker, whose lanes run one after another: any value a
    // lane read before it was final, or after it was overwritten, would differ on some run.
    // Several runs a worker count, since the interleaving is the host's; and a second grid,
    // of steps five times as long, which the truncation test cuts and the guesses miss, so
    // lanes move and enter while others sweep.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    const start = try circuits.cmosLow(gpa, shape);
    defer gpa.free(start);
    for ([_]f64{ print_step, 5 * print_step }) |step| for ([_]u32{ 2, 3, 4, 8, 13 }) |lanes| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const alone = try transient(gpa, arena.allocator(), &circuit, chainParams(start, step), lanes, 1);
        try testing.expectEqual(.complete, alone.status);
        for ([_]u32{ 2, 3, 4, 2, 2 }) |workers| {
            const together = try transient(gpa, arena.allocator(), &circuit, chainParams(start, step), lanes, workers);
            try testing.expectEqualDeep(alone.steps.accepted, together.steps.accepted);
            try testing.expectEqual(alone.steps.rejected, together.steps.rejected);
            try testing.expectEqual(alone.steps.iterations, together.steps.iterations);
            try testing.expectEqual(alone.steps.rounds, together.steps.rounds);
            try testing.expectEqual(alone.steps.moves, together.steps.moves);
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(alone.data), std.mem.sliceAsBytes(together.data));
        }
    };
}

test "every accepted step of a window passes ngspice's test and stands on ngspice's grid" {
    // Oracle: a certificate, step by step from the published points alone. At each, one
    // Newton iteration built with the loop's own companion against the points before it must
    // move no unknown by more than its tolerance (`niconv.c`), with no device limited, and
    // the truncation bound of the devices' charges must accept the step (`cktterr.c`,
    // `dctran.c`), whose end the clock proposes from the step before; only a step that was
    // rejected first may end earlier, and none later.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    const start = try circuits.cmosLow(gpa, shape);
    defer gpa.free(start);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([_]u32{ 4, 8, 16 }) |lanes| {
        const ran = try transient(gpa, arena.allocator(), &circuit, chainParams(start, print_step), lanes, 2);
        const cut = try certify(gpa, &circuit, chainParams(start, print_step), ran.data);
        try testing.expect(cut <= ran.steps.rejected);
    }
}

test "a window accepts and rejects the steps the loop does, corner after corner" {
    // Oracle: the loop's own counts. The driven chain has a corner every edge of its pulse:
    // a step cut to land on one ends there whatever length was asked, and that length sets
    // the first step after it, so a guess kept for its end alone takes other steps from
    // there on. On the fine grid and on the coarse one, which the truncation test cuts.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    const start = try circuits.cmosLow(gpa, shape);
    defer gpa.free(start);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([_]f64{ print_step, 5 * print_step }) |step| {
        const loop = try transient(gpa, arena.allocator(), &circuit, chainParams(start, step), 1, 1);
        for ([_]u32{ 8, 16 }) |lanes| {
            const ran = try transient(gpa, arena.allocator(), &circuit, chainParams(start, step), lanes, 2);
            try testing.expectEqual(loop.steps.accepted, ran.steps.accepted);
            try testing.expectEqual(loop.steps.rejected, ran.steps.rejected);
        }
    }
}

test "a window needs a fraction of the rounds and a little more work" {
    // Oracle: round 5's counts on real BSIM4 (`win.cpp`): at 4, 8 and 16 lanes busy
    // circuits need at most 1/2.7, 1/4 and 1/4.7 of the rounds for at most 1.61, 2.29 and
    // 3.83 times the evaluations, its worst case; and the points keep to the loop's within
    // what two acceptance tests allow on an edge.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    const start = try circuits.cmosLow(gpa, shape);
    defer gpa.free(start);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const loop = try transient(gpa, arena.allocator(), &circuit, chainParams(start, print_step), 1, 1);
    try testing.expectEqual(loop.steps.iterations, loop.steps.rounds);
    const one: f64 = @floatFromInt(loop.steps.iterations);
    for ([_]u32{ 4, 8, 16 }, [_]f64{ 2.7, 4.0, 4.7 }, [_]f64{ 1.61, 2.29, 3.83 }) |lanes, fewer, more| {
        const ran = try transient(gpa, arena.allocator(), &circuit, chainParams(start, print_step), lanes, 2);
        try testing.expect(@as(f64, @floatFromInt(ran.steps.rounds)) * fewer <= one);
        try testing.expect(@as(f64, @floatFromInt(ran.steps.iterations)) <= more * one);
        const last = ran.data.len - circuit.unknown_count;
        for (ran.data[last..], loop.data[loop.data.len - circuit.unknown_count ..]) |value, want| {
            if (@abs(want) > 1e-2) try testing.expectApproxEqAbs(want, value, 5e-3);
        }
    }
}

test "devices that read their own committed state leave a pinned window to the loop" {
    // Oracle: the loop, bitwise. A ripple counter's flip-flops hold their bits as committed
    // state and drive their outputs from them, so no step can be evaluated ahead.
    const gpa = testing.allocator;
    var circuit = try circuits.digital.ripple(gpa, .{ .flip_flops = 2 });
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const params: tran.Params = .{ .end = 40e-9, .print_step = 1e-9 };
    const loop = try transient(gpa, arena.allocator(), &circuit, params, 1, 1);
    const pinned = try transient(gpa, arena.allocator(), &circuit, params, 8, 2);
    try testing.expectEqual(loop.steps.rounds, pinned.steps.rounds);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(loop.data), std.mem.sliceAsBytes(pinned.data));
}

test "a window that runs out of memory anywhere ends with the error and frees everything" {
    // Oracle: std.testing.checkAllAllocationFailures, which fails each allocation in turn.
    var circuit = built: {
        var b: core.circuit.Builder = try .init(testing.allocator, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .waveform_values = 4, .resistors = 1, .capacitors = 1 });
        errdefer b.deinit();
        const in = b.node("in");
        const out = b.node("out");
        b.voltageWaveform(in, core.circuit.ground, .{ .step = .{ .from = 0, .to = 1, .delay = 1e-9, .rise = 1e-9 } });
        b.resistor(in, out, 1e3);
        b.capacitor(out, core.circuit.ground, 1e-12);
        break :built try b.finish();
    };
    defer circuit.deinit();
    var bench: Bench = try .init(testing.allocator, &circuit);
    defer bench.deinit(testing.allocator);
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn attempt(gpa: Allocator, of: *Bench, on: *const Circuit) !void {
            var waveform: registry.analysis.Waveform = .{};
            defer waveform.points.deinit(gpa);
            defer waveform.events.deinit(gpa);
            var last: [3]f64 = undefined;
            const outcome = try windowed.run(technique, gpa, of.context(on), .{
                .lane = laneOf(.{ .end = 4e-9, .print_step = 1e-9 }),
                .held = std.math.maxInt(u32),
                .held_volts = 0,
                .start = &.{ 0, 0, 0 },
                .crossings = &.{.{ .node = .from(1), .threshold = 0.5 }},
                .lanes = 3,
            }, &waveform, &last);
            try testing.expect(outcome.ran.done);
        }
    }.attempt, .{ &bench, &circuit });
}
