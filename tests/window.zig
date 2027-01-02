//! Suite: a window of time steps (`src/analysis/window/`). A window of one lane
//! against the loop that solves one step at a time; every width on one
//! worker and on several; each accepted point checked again on its own, by
//! ngspice's test and its grid rule; the rounds a window saves; what a
//! window refuses, and memory running out inside one.
//! Cites: docs/DECISIONS.md TW1 to TW10; round 5 `window`; ngspice `niconv.c`,
//! `cktterr.c` and `dctran.c` through `integrate`.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const integrate = @import("integrate");
const assembly = @import("assembly");
const registry = @import("registry");
const plan = @import("plan");
const run = @import("run");
const events = @import("events");
const circuits = @import("circuits");
const cards = @import("bench_cards");
const technique = @import("technique");
const tran = @import("analyses").Module(.tran);
const windowed = @import("window");
const fixture = @import("fixtures/time_window.zig");
const Bench = fixture.Bench;
const Circuit = core.circuit.Circuit;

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

/// Hands out memory `shift` times 16 bytes past a multiple of 128 where the
/// alignment asked for allows it, and counts the requests.
const Shifted = struct {
    under: Allocator,
    shift: usize,
    count: usize = 0,
    fn allocator(self: *Shifted) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = Allocator.noResize, .remap = Allocator.noRemap, .free = free } };
    }
    fn offset(self: *const Shifted, alignment: std.mem.Alignment) usize {
        return if (alignment.toByteUnits() <= 16) self.shift * 16 else 0;
    }
    fn alloc(raw: *anyopaque, len: usize, alignment: std.mem.Alignment, at: usize) ?[*]u8 {
        const self: *Shifted = @ptrCast(@alignCast(raw));
        self.count += 1;
        const got = self.under.rawAlloc(len + 128, .fromByteUnits(128), at) orelse return null;
        return got + self.offset(alignment);
    }
    fn free(raw: *anyopaque, memory: []u8, alignment: std.mem.Alignment, at: usize) void {
        const self: *Shifted = @ptrCast(@alignCast(raw));
        self.under.rawFree((memory.ptr - self.offset(alignment))[0 .. memory.len + 128], .fromByteUnits(128), at);
    }
};

// ---- private ----

/// Runs `params` on `circuit` through the spine with `lanes` steps at once
/// on `workers`; the waveform lives in `arena`.
fn transient(gpa: Allocator, arena: Allocator, circuit: *const Circuit, params: tran.Params, lanes: u32, workers: u32) !Ran {
    return pinned(gpa, arena, circuit, params, .{ .window = lanes }, workers);
}

/// `transient` with every pin given.
fn pinned(gpa: Allocator, arena: Allocator, circuit: *const Circuit, params: tran.Params, pins: plan.Overrides, workers: u32) !Ran {
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .tran = &.{params} },
        .machine = &machine,
        .overrides = pins,
    });
    const where = report.plans[0].?.where;
    try testing.expectEqual(pins.window.?, where.window);
    const updates = params.published == .updated or where.window > 1;
    try testing.expectEqual(if (updates) tran.Published.updated else .linearised, report.published[0].?);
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

/// The points of `two`, a row that keeps unknowns 2 and 0, are the time and those columns of `every`, points of `stride`.
fn expectColumns(every: []const f64, two: []const f64, stride: usize) !void {
    try testing.expect(two.len > 3 * 50);
    try testing.expectEqual(every.len / stride, two.len / 3);
    for (0..two.len / 3) |point| {
        const row = every[point * stride ..][0..stride];
        try testing.expectEqualSlices(f64, &.{ row[0], row[3], row[1] }, two[point * 3 ..][0..3]);
    }
}

/// A window of one lane on `params`, which the spine leaves to the loop,
/// against that loop: the same steps, iterations and events, and every
/// value within `ulps` units in the last place of the greatest one.
fn expectLoop(gpa: Allocator, circuit: *const Circuit, params: tran.Params, start: []const f64, ulps: f64) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var bench: Bench = try .init(gpa, testing.io, circuit);
    defer bench.deinit(gpa);
    const loop = try transient(gpa, arena.allocator(), circuit, params, 1, 1);
    var waveform: registry.analysis.Waveform = .{};
    defer waveform.points.deinit(gpa);
    defer waveform.events.deinit(gpa);
    const last = try gpa.alloc(f64, circuit.unknown_count);
    defer gpa.free(last);
    const outcome = try windowed.run(technique, gpa, bench.context(circuit), .{ .lane = fixture.laneOf(params), .held = std.math.maxInt(u32), .held_volts = 0, .start = start, .crossings = params.crossings, .lanes = 1, .published = params.published.? }, &waveform, last);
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
    // two nodes watched, whose crossings cut steps short or are landed on; publishing
    // ngspice's point and the updated one.
    const gpa = testing.allocator;
    var circuit = try circuits.ring(gpa, ring);
    defer circuit.deinit();
    const start = try circuits.kicked(gpa, ring, circuits.supply_volts);
    defer gpa.free(start);
    for ([_]integrate.coefficients.Method{ .trapezoid, .gear2 }) |method| {
        for ([_][]const tran.Crossing{ &.{}, &ring_watched }) |watched| {
            var params = ringParams(start, watched);
            params.method = method;
            for ([_]tran.Published{ .linearised, .updated }) |published| {
                params.published = published;
                try expectLoop(gpa, &circuit, params, start, 0);
            }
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
    for ([_]tran.Published{ .linearised, .updated }) |published| {
        var params = chainParams(start, print_step);
        params.published = published;
        try expectLoop(gpa, &circuit, params, start, 4096);
    }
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

test "the latest order the waits allow gives the bytes of the earliest" {
    // Oracle: one worker, which readies every lane before any lane sweeps. `late_ready` has
    // each lane take up a round only after the step before it is through all of it: the
    // opposite end of what threads may do, forced, so a value one phase shows and a later
    // phase of the round overwrites differs on every run and not on some. On the fine grid,
    // on the coarse one, whose guesses miss, and with crossings, which cut steps.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    const start = try circuits.cmosLow(gpa, shape);
    defer gpa.free(start);
    const watched = [_]tran.Crossing{.{ .node = .from(4), .threshold = circuits.cmos_supply_volts / 2 }};
    defer windowed.late_ready = false;
    for ([_]f64{ print_step, 5 * print_step }) |step| for ([_][]const tran.Crossing{ &.{}, &watched }) |crossings| {
        var params = chainParams(start, step);
        params.crossings = crossings;
        for ([_]u32{ 2, 3, 4, 8 }) |lanes| {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            windowed.late_ready = false;
            const earliest = try transient(gpa, arena.allocator(), &circuit, params, lanes, 1);
            windowed.late_ready = true;
            const latest = try transient(gpa, arena.allocator(), &circuit, params, lanes, lanes);
            try testing.expectEqual(earliest.steps.rounds, latest.steps.rounds);
            try testing.expectEqual(earliest.steps.moves, latest.steps.moves);
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(earliest.data), std.mem.sliceAsBytes(latest.data));
        }
    };
}

test "every accepted step of a window passes its grid's test and stands on that grid, ngspice's or ours" {
    // Oracle: a certificate, step by step from the published points alone (`certify`). At
    // each, one Newton iteration built with the loop's own companion against the points
    // before it must move no unknown by more than its tolerance (`niconv.c`), and the
    // truncation bound of the devices' charges must accept the step (`cktterr.c`,
    // `dctran.c`), whose end the clock proposes from the step before; only a step that was
    // rejected first may end earlier, and none later. On our grid the bound is the tighter one
    // (DECISIONS SC28), which steps five times as long feel, and the loop is held to the same.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    const start = try circuits.cmosLow(gpa, shape);
    defer gpa.free(start);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([_]integrate.clock.Grid{ .ngspice, .own }) |grid| for ([_]u32{ 1, 4, 8, 16 }) |lanes| {
        var params = chainParams(start, if (grid == .own) 5 * print_step else print_step);
        params.grid = grid;
        const ran = try transient(gpa, arena.allocator(), &circuit, params, lanes, 2);
        const found = try fixture.certify(gpa, testing.io, &circuit, params, ran.data, .each_step);
        try testing.expect(found.cut <= ran.steps.rejected);
    };
}

test "every window wider than one publishes the point after the last update, charge and current with it" {
    // Oracle: the same grid solved to convergence at every step from its own converged past
    // (`certify`). ngspice's rule, which the loop keeps, publishes the point before the last
    // update and stands a good part of its tolerance away. A window must stand a hundred
    // times closer, at every width: at the steps after each corner, the shortest of the run,
    // a charge left at the old point is a current of `C dx` over that step, which the
    // trapezoid then carries on. No width over 1 can be asked for
    // ngspice's point: the next test.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    const start = try circuits.cmosLow(gpa, shape);
    defer gpa.free(start);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([_]f64{ print_step, 5 * print_step }) |step| {
        const params = chainParams(start, step);
        const loop = try transient(gpa, arena.allocator(), &circuit, params, 1, 1);
        const ngspice = try fixture.certify(gpa, testing.io, &circuit, params, loop.data, .each_step);
        // The loop, asked for the same point, is held to the same.
        var updating = params;
        updating.published = .updated;
        for ([_]u32{ 1, 2, 4, 8, 16 }) |lanes| {
            const ran = try transient(gpa, arena.allocator(), &circuit, updating, lanes, 2);
            const found = try fixture.certify(gpa, testing.io, &circuit, params, ran.data, .each_step);
            try testing.expectApproxEqAbs(0, found.added, ngspice.added / 100);
        }
    }
}

test "a row that asks for ngspice's point is refused a pinned window by name, and kept from a planned one" {
    // Oracle: the rule (`integrate.published`). The refusal names the point; the row that asks
    // without a pin runs one step at a time and publishes it, and the report says so.
    const gpa = testing.allocator;
    var circuit = try circuits.ring(gpa, ring);
    defer circuit.deinit();
    const start = try circuits.kicked(gpa, ring, circuits.supply_volts);
    defer gpa.free(start);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    var params = ringParams(start, &.{});
    params.published = .linearised;
    const Case = struct { pins: plan.Overrides, refusal: ?run.Refusal, published: ?tran.Published };
    for ([_]Case{
        .{ .pins = .{ .window = 8 }, .refusal = .{ .published = .linearised }, .published = null },
        .{ .pins = .{}, .refusal = null, .published = .linearised },
    }) |case| {
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
            .parameters = .{ .op = &.{.{}}, .tran = &.{params} },
            .machine = &machine,
            .overrides = case.pins,
        });
        try testing.expectEqualDeep(case.refusal, report.refusals[0]);
        try testing.expectEqual(case.published, report.published[0]);
    }
}

test "a window accepts and rejects the steps the loop does, corner after corner" {
    // Oracle: the loop's own counts. The driven chain has a corner every edge of its pulse:
    // a step cut to land on one ends there whatever length was asked, and that length sets
    // the first step after it, so a guess kept for its end alone takes other steps from
    // there on. On the fine grid and on the coarse one, which the truncation test cuts, by ngspice's rule and by ours.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    const start = try circuits.cmosLow(gpa, shape);
    defer gpa.free(start);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([_]integrate.clock.Grid{ .ngspice, .own }) |grid| for ([_]f64{ print_step, 5 * print_step }) |step| {
        var params = chainParams(start, step);
        params.grid = grid;
        // What a step publishes sets the next on our grid, where the loop chooses it: here the point that a window has.
        if (grid == .own) params.published = .updated;
        const loop = try transient(gpa, arena.allocator(), &circuit, params, 1, 1);
        for ([_]u32{ 8, 16 }) |lanes| {
            const ran = try transient(gpa, arena.allocator(), &circuit, params, lanes, 2);
            try testing.expectEqual(loop.steps.accepted, ran.steps.accepted);
            try testing.expectEqual(loop.steps.rejected, ran.steps.rejected);
        }
    };
}

test "a transient that keeps two unknowns holds the whole one's columns of them, bit for bit: alone, in a window and beside another lane" {
    // Oracle: the same runs with every unknown held. The two are named against the
    // plane's order, and the other lane of the batch keeps every one.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try circuits.ring(gpa, ring);
    defer circuit.deinit();
    const start = try circuits.kicked(gpa, ring, circuits.supply_volts);
    defer gpa.free(start);
    const whole = ringParams(start, &.{});
    var keeping = whole;
    keeping.kept = &.{ .from(2), .from(0) };
    const stride = circuit.unknown_count + 1;
    for ([_]u32{ 1, 4 }) |lanes| {
        const every = try transient(gpa, arena.allocator(), &circuit, whole, lanes, 1);
        const two = try transient(gpa, arena.allocator(), &circuit, keeping, lanes, 1);
        try testing.expectEqual(every.steps, two.steps);
        try expectColumns(every.data, two.data, stride);
    }
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const tag = run.tagOf("tran");
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = &.{ .{ .analysis = tag, .params = 0 }, .{ .analysis = tag, .params = 1 } },
        .parameters = .{ .tran = &.{ whole, keeping } },
        .machine = &machine,
        .overrides = .{ .lane_width = .w2, .window = 1 },
    });
    try testing.expectEqual(@as(usize, 3), report.results[1].varnames.len);
    try testing.expectEqualStrings(report.results[0].varnames[3], report.results[1].varnames[1]);
    try expectColumns(report.results[0].data, report.results[1].data, stride);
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
    // Oracle: the loop publishing the point a window does, bitwise. A ripple counter's flip-flops hold their bits as committed
    // state and drive their outputs from them, so no step can be evaluated ahead.
    const gpa = testing.allocator;
    var circuit = try circuits.digital.ripple(gpa, .{ .flip_flops = 2 });
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const params: tran.Params = .{ .end = 40e-9, .print_step = 1e-9, .published = .updated };
    const loop = try pinned(gpa, arena.allocator(), &circuit, params, .{ .window = 1, .integrator = .trapezoid_gear2 }, 1);
    const wide = try pinned(gpa, arena.allocator(), &circuit, params, .{ .window = 8, .integrator = .trapezoid_gear2 }, 2);
    try testing.expectEqual(loop.steps.rounds, wide.steps.rounds);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(loop.data), std.mem.sliceAsBytes(wide.data));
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
    var bench: Bench = try .init(testing.allocator, testing.io, &circuit);
    defer bench.deinit(testing.allocator);
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn attempt(gpa: Allocator, of: *Bench, on: *const Circuit) !void {
            var waveform: registry.analysis.Waveform = .{};
            defer waveform.points.deinit(gpa);
            defer waveform.events.deinit(gpa);
            var last: [3]f64 = undefined;
            const outcome = try windowed.run(technique, gpa, of.context(on), .{
                .lane = fixture.laneOf(.{ .end = 4e-9, .print_step = 1e-9 }),
                .held = std.math.maxInt(u32),
                .held_volts = 0,
                .start = &.{ 0, 0, 0 },
                .crossings = &.{.{ .node = .from(1), .threshold = 0.5 }},
                .lanes = 3,
                .published = .updated,
            }, &waveform, &last);
            try testing.expect(outcome.ran.done);
        }
    }.attempt, .{ &bench, &circuit });
}

test "a window allocates as often wherever its memory lies" {
    // Oracle: the same run on memory that lies elsewhere: its requests counted at the places
    // that 16-byte alignment allows in a cache line. An arena whose nodes lay where the
    // allocator put them padded its line-aligned blocks by the address, and asked for another
    // node at some of the places, for some sizes: so the ladder grows a node at a time.
    // `run.Memory` promises that a second run makes no new request.
    for (1..17) |sections| {
        var circuit = built: {
            var b: core.circuit.Builder = try .init(testing.allocator, .{ .nodes = 17, .name_bytes = 64, .voltage_sources = 1, .waveform_values = 4, .resistors = 16, .capacitors = 16 });
            errdefer b.deinit();
            var before = b.node("in");
            b.voltageWaveform(before, core.circuit.ground, .{ .step = .{ .from = 0, .to = 1, .delay = 1e-9, .rise = 1e-9 } });
            for (0..sections) |section| {
                const node = b.node(&.{'a' + @as(u8, @intCast(section))});
                b.resistor(before, node, 1e3);
                b.capacitor(node, core.circuit.ground, 1e-13);
                before = node;
            }
            break :built try b.finish();
        };
        defer circuit.deinit();
        var bench: Bench = try .init(testing.allocator, testing.io, &circuit);
        defer bench.deinit(testing.allocator);
        const start: [18]f64 = @splat(0);
        var counts: [4]usize = undefined;
        for (&counts, 0..) |*count, shift| {
            var shifted: Shifted = .{ .under = testing.allocator, .shift = shift };
            const gpa = shifted.allocator();
            var waveform: registry.analysis.Waveform = .{};
            defer waveform.points.deinit(gpa);
            defer waveform.events.deinit(gpa);
            var last: [18]f64 = undefined;
            const outcome = try windowed.run(technique, gpa, bench.context(&circuit), .{
                .lane = fixture.laneOf(.{ .end = 2e-9, .print_step = 1e-9 }),
                .held = std.math.maxInt(u32),
                .held_volts = 0,
                .start = start[0..circuit.unknown_count],
                .crossings = &.{},
                .lanes = 3,
                .published = .updated,
            }, &waveform, last[0..circuit.unknown_count]);
            try testing.expect(outcome.ran.done);
            count.* = shifted.count;
        }
        try testing.expectEqualSlices(usize, &@as([4]usize, @splat(counts[0])), &counts);
    }
}
