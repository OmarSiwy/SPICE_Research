//! Suite: steps of a transient that a shorter one does not make easier: over junctions that store their current by a transit time and have no capacitance
//! beside it, switched on and begun from given volts; and where nothing stores and something has to jump.
//! Cites: ngspice 47 `spicelib/devices/dio/dioload.c`, `bjt/bjtload.c`, `niiter.c`; docs/DECISIONS.md T20 to T22.
//!
//! Contents:
//! - `Together.prepare(together: Together, session: *run.Session) void`: pins how many steps are solved together.
//! - `Lanes.prepare(lanes: Lanes, session: *run.Session) void`: holds a batch of runs against each alone.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const frontend = @import("frontend");
const run = @import("run");
const asks = @import("asked.zig");
const valueAt = asks.valueAt;

/// kT/q at 27 degrees.
const thermal = 0.0258649;

/// Pins a window of so many steps; of one, the loop.
const Together = struct {
    steps: u32,

    /// As `asked.Unpinned.prepare`.
    pub fn prepare(together: Together, session: *run.Session) void {
        session.overrides = .{ .window = together.steps };
    }
};

/// Runs the deck's transient at four print steps, as one batch and each alone, before the deck's own run; `apart` counts the lanes whose bytes are others.
const Lanes = struct {
    apart: *anyerror!u32,

    /// As `asked.Unpinned.prepare`.
    pub fn prepare(lanes: Lanes, session: *run.Session) void {
        lanes.apart.* = count(session.*);
    }

    fn count(session: run.Session) anyerror!u32 {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const memory = arena.allocator();
        var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
        defer pool.deinit(testing.allocator);
        const rows = try memory.alloc(@TypeOf(session.parameters.tran[0]), 4);
        var queries: [4]core.Query = @splat(session.queries[0]);
        for (rows, &queries, 0..) |*row, *query, lane| {
            row.* = session.parameters.tran[0];
            row.print_step *= 1 + 0.37 * @as(f64, @floatFromInt(lane));
            query.params = @intCast(lane);
        }
        var batch = session;
        batch.queries = &queries;
        batch.parameters.tran = rows;
        batch.overrides = .{ .lane_width = .w4 };
        const together = try run.run(testing.allocator, memory, testing.io, &pool, null, batch);
        var apart: u32 = 0;
        for (rows, together.results, together.statuses) |row, result, status| {
            var one = session;
            one.queries = queries[0..1];
            one.parameters.tran = &.{row};
            one.overrides = .{ .lane_width = .w1 };
            const alone = try run.run(testing.allocator, memory, testing.io, &pool, null, one);
            try testing.expectEqual(.complete, status);
            apart += @intFromBool(!std.mem.eql(u8, std.mem.sliceAsBytes(alone.results[0].data), std.mem.sliceAsBytes(result.data)));
        }
        return apart;
    }
};

test "a switch hands its current to a junction that stores it by a transit time alone, and the run goes on" {
    // Oracle: by hand, `tt di/dt + i = I` from the instant the switch opens at 2.5 V of its gate, `v = Vt ln(i / Is)`; of the bipolar by its base's current, `bf tf` its time.
    // Each run stopped there: a limited junction's charge stood at another voltage than its iterate, and a shorter step made that worse.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Case = struct { cards: []const u8, amperes: f64, saturation: f64, transit: f64, ohms: f64 = 0 };
    for ([_]Case{
        .{ .cards = "i1 0 x 0.1\nd1 x 0 dm\n.model dm d is=1e-13 tt=10n\n", .amperes = 0.1, .saturation = 1e-13, .transit = 10e-9 },
        .{ .cards = "i1 0 x 0.1\nd1 x 0 dm\n.model dm d is=1e-13 tt=10n rs=0.1\n", .amperes = 0.1, .saturation = 1e-13, .transit = 10e-9, .ohms = 0.1 },
        .{ .cards = "i1 0 x 1m\nq1 c x 0 qn\nrc cc c 1\nvcc cc 0 5\n.model qn npn is=1e-15 bf=100 tf=0.1n\n", .amperes = 1e-3, .saturation = 1e-17, .transit = 10e-9 },
    }) |case| for ([_]u32{ 1, 4 }) |workers| {
        if (std.mem.find(u8, case.cards, "npn") != null and !@hasField(device.Kind, "gummel_poon")) continue;
        errdefer std.debug.print("{s}", .{case.cards});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try asks.answerBy(arena.allocator(), &notes, workers, try std.mem.concat(arena.allocator(), u8, &.{
            "handed over\ns1 x 0 g 0 sm\nvg g 0 pulse(5 0 1u 10n 10n 10u 20u)\n.model sm sw ron=0.1 roff=100meg vt=2.5 vh=0\n", case.cards, ".tran 20n 2u\n",
        }));
        try testing.expectEqual(.complete, told.statuses[0]);
        for ([_]f64{ 1.02e-6, 1.05e-6, 1.2e-6 }) |time| {
            errdefer std.debug.print("at {e} on {d} workers\n", .{ time, workers });
            const current = case.amperes * (1 - @exp(-(time - 1.005e-6) / case.transit));
            try testing.expectApproxEqAbs(thermal * @log(current / case.saturation) + case.ohms * case.amperes, try valueAt(told.results[0], "v(x)", time), 2e-3);
        }
    };
}

test "under uic a junction given far forward starts without the charge of a current that nobody brought, and one given as it conducts with its own" {
    // Oracle: ngspice 47 at reltol=1e-6 and a fiftieth of the step, where a run of ours at the same meets it in six digits: a capacitor of 10 V over a diode, a bipolar as one, and a coil. It has
    // no charge in either at the start; ours began with 1e24 C and was 1.5 V off, or found no first step. And by hand a junction left alone, whose current is its charge over
    // the transit time: its volts fall by Vt in each, from the first on.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, f64, f64 }{
        .{ "d1 out x dm\n.model dm d is=1e-13 tt=40n rs=0.3\n", 9.39298, 8.20311 },
        .{ "d1 out x dm\n.model dm d is=1e-13 tt=40n\n", 9.39354, 8.19954 },
        .{ "q1 out out x qn\n.model qn npn is=1e-15 bf=100 tf=40n\n", 9.27495, 8.22246 },
    }) |case| {
        if (std.mem.find(u8, case[0], "npn") != null and !@hasField(device.Kind, "gummel_poon")) continue;
        errdefer std.debug.print("{s}", .{case[0]});
        const told = try asks.answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ "far forward\n", case[0], "l1 x 0 1m\nc1 out 0 1u ic=10\n.tran 0.1u 20u uic\n" }));
        try testing.expectEqual(.complete, told.statuses[0]);
        try testing.expectApproxEqAbs(case[1], try valueAt(told.results[0], "v(x)", 0.2e-6), 2e-3);
        try testing.expectApproxEqAbs(case[2], try valueAt(told.results[0], "v(out)", 19.99999e-6), 1e-3);
    }
    const own = try asks.answer(arena.allocator(), "its own\nd1 a 0 dm\nr1 a 0 1t\n.model dm d is=1e-14 tt=40n\n.ic v(a)=0.7\n.tran 0.2n 100n uic\n");
    for ([_]f64{ 1e-9, 40e-9, 90e-9 }) |time| try testing.expectApproxEqAbs(0.7 - thermal * time / 40e-9, try valueAt(own.results[0], "v(a)", time), 1e-4);
}

test "where nothing stores a step takes more iterations before the run gives up" {
    // Oracle: by hand, a trigger of a formula and two resistors: its output jumps where `in = out / 2 - atanh(out / 5) / 100` has its fold, on the way up and on the way down; a step ends there or spans it. And two diodes that take over
    // the currents of coupled coils: ngspice 47 and this program at reltol=1e-6, 18.4539 V. Ten iterations bring a junction down by ten times 26 mV, however short the step.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const level: f64 = @sqrt(1 - 1.0 / 250.0);
    const fold = 2.5 * level - std.math.atanh(level) / 100;
    for ([_]u32{ 1, 4 }) |steps| {
        errdefer std.debug.print("{d} steps at once\n", .{steps});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const turned = try asks.answerAs(arena.allocator(), &notes, 1, "trigger\nvin in 0 pwl(0 -3 1m 3 2m -3)\nb1 out 0 v=5*tanh(100*(v(p)-v(in)))\nra out p 10k\nrb p 0 10k\n.tran 10u 2m\n", Together{ .steps = steps });
        try testing.expectEqual(.complete, turned.statuses[0]);
        for ([_]f64{ (3 + fold) / 6e3, 1e-3 + (3 + fold) / 6e3 }, [_]f64{ 5, -5 }) |edge, before| {
            try testing.expectApproxEqAbs(before, try valueAt(turned.results[0], "v(out)", edge - 1.01e-5), 0.1);
            try testing.expectApproxEqAbs(-before, try valueAt(turned.results[0], "v(out)", edge + 1.01e-5), 0.1);
        }
    }
    const taken = try asks.answer(arena.allocator(), "taken over\nvin in 0 24\nvg g 0 pulse(0 10 70n 1n 1n 460n 700n)\nl1 in x 34u\nl2 0 y 9u\nk1 l1 l2 0.98\ns1 x 0 g 0 sm\ndc x cl dm\nrc cl in 160\ncc cl in 23n\n" ++
        "d1 y out dm\nco out 0 0.46u\nrl out 0 26\n.model sm sw ron=30m roff=1meg vt=5 vh=0.5\n.model dm d is=1e-12 rs=17m\n.tran 3.5n 14u\n");
    try testing.expectEqual(.complete, taken.statuses[0]);
    try testing.expectApproxEqAbs(18.4539, try valueAt(taken.results[0], "v(out)", 13.99999e-6), 2e-2);
}

test "each lane has the bytes of its run alone, whatever steps the others leave" {
    // Oracle: each alone. Four print steps of one deck with all three: a current handed to a junction without a capacitance, one that starts far forward beside a charged capacitor, and a trigger.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    var apart: anyerror!u32 = error.NeverRan;
    _ = try asks.answerAs(arena.allocator(), &notes, 1, "lanes\ni1 0 x 0.1\ns1 x 0 g 0 sm\nvg g 0 pulse(5 0 1u 10n 10n 10u 20u)\nd1 x 0 dm\nc2 y 0 1u ic=10\nd2 y z dm\nl2 z 0 1m\n" ++
        "vin in 0 pwl(0 -3 1.5u 3 3u -3)\nb1 out 0 v=5*tanh(100*(v(p)-v(in)))\nra out p 10k\nrb p 0 10k\n.model sm sw ron=0.1 roff=1meg vt=2.5 vh=0\n.model dm d is=1e-13 tt=40n\n.tran 50n 3u uic\n", Lanes{ .apart = &apart });
    try testing.expectEqual(0, try apart);
}

test "a junction that an .ic puts far forward is named with its volts, and one that does not is not" {
    // Oracle: by hand. 10 V over 1e-13 A are 1e154 A by the diode's law, and 1.7 V over 1e-14 A with 1 ns hold a microcoulomb on a node of 10 fF: each starts with a charge that nobody has. 0.7 V are 6 mA, and with the capacitor's own `ic` the charge is not there (T21).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const far = "forward\nd1 out x dm\n.model dm d is=1e-13 tt=40n rs=0.3\nl1 x 0 1m\n.tran 0.1u 20u uic\n";
    for ([_]struct { []const u8, ?[]const u8 }{
        .{ far ++ "c1 out 0 1u\n.ic v(out)=10\n", "the device at out x begins far forward, with v(out) at 10.0000 V, v(x) at 0.0000 V" },
        .{ "small\nr1 a 0 1k\nc2 a 0 10f\nc1 out 0 5f\nr2 out 0 1k\nd1 a out dm\n.model dm d is=1e-14 tt=1n cjo=1f\n.ic v(a)=1.7 v(out)=0\n.tran 5p 1n uic\n", "the device at a out begins far forward, with v(a) at 1.7000 V, v(out) at 0.0000 V" },
        .{ far ++ "c1 out 0 1u ic=10\n", null },
        .{ far ++ "c1 out 0 1u\n.ic v(out)=0.7\n", null },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        _ = try asks.answerWith(arena.allocator(), &notes, case[0]);
        var said: u32 = 0;
        for (notes.rows.items) |note| said += @intFromBool(std.mem.find(u8, note.text, case[1] orelse "far forward") != null);
        try testing.expectEqual(@intFromBool(case[1] != null), said);
    }
}

test "a junction with a small emission coefficient is not let pass on its way at a few volts" {
    // Oracle: this program and ngspice 47 at reltol=1e-6 and a hundredth of the step, -17.63 V at the ring's least. The junction comes back by 2.6 mV an iteration where Newton's test allows
    // the 3.3 V beside it that much and more: the ring went to -33.9 V, and over a coil driven for a microsecond to -61.5, complete. A card, which takes no coil, is asked in `tests/card_window.zig`.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]asks.Way{ .loop, .window }) |way| {
        errdefer std.debug.print("{t}\n", .{way});
        const told = try asks.answerThis(arena.allocator(), way, &.{"sharp\nvs s 0 pulse(-4.851 4.62 20n 10n 10n 0.1u 9u)\nvout out 0 3.3\nl1 s y 5u\nd1 y out d\n.model d d is=4e-12 rs=7m cjo=112p n=0.1\n.tran 20n 0.4u\n"});
        try testing.expectEqual(.complete, told.statuses[0]);
        const wave = told.results[0];
        const column = try asks.columnOf(wave, "v(y)");
        var least: f64 = 0;
        for (0..wave.npoints) |point| least = @min(least, wave.data[point * wave.varnames.len + column]);
        try testing.expect(least > -18.6 and least < -15);
    }
}

test "a node that nobody gave volts beside a charged capacitor starts where a round at zero volts puts it" {
    // Oracle: by hand. Nothing drives the loop of coil and core, so m follows p, and p falls as 400 exp(-t/1us). From 0 V, 400 under p, the core carries all it can and
    // Newton goes to and fro between its two ends. ngspice 47 has 242.612 V too, whose formulas stand at 0 V in the first round. A node that an `.ic` names keeps its volts.
    const deck = "core\nc1 p 0 1n ic=400\nr1 p 0 1k\nl1 p m 1u\nb1 m p i=0.1*tanh(v(m,p)/50)+1e-4*v(m,p)\nc2 q 0 1n\nr2 q 0 1k\nr3 s 0 1k\n.ic v(q)=2 v(s)=3\n.tran 1n 1u uic\n";
    for ([_]u32{ 1, 4 }) |steps| {
        errdefer std.debug.print("{d} together\n", .{steps});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try asks.answerAs(arena.allocator(), &notes, 1, deck, Together{ .steps = steps });
        try testing.expectEqual(.complete, told.statuses[0]);
        for ([_]f64{ 0, 0.2e-6, 0.5e-6 }) |time| for ([_][]const u8{ "v(m)", "v(p)", "v(q)" }, [_]f64{ 400, 400, 2 }) |node, volts| {
            try testing.expectApproxEqRel(volts * @exp(-time / 1e-6), try valueAt(told.results[0], node, time), 1e-3);
        };
    }
}

test "at a careful user's tolerances a source's current that is all rounding holds neither a point nor a step up" {
    // Oracle: by hand. A diode that is off draws 1 pS a volt and its 10 fA through 10 ohm; and a thyristor of two bipolars that nothing triggers leaves its supply at 5 V. Beside a micro-ohm at 20 V the last digit of the
    // supply's current is 3.6 nA, and beside a milliohm at 5 V 1 pA: Newton never stands still to `abstol`. The first had no point, the second crept by 1e-11 s from 1.3 ms on.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const off = try asks.answer(arena.allocator(), "off\nvdd dd 0 20\nrl dd q 2\nrd q c 1u\nd1 s c dm\nrs s 0 10\n.model dm d is=1e-14 cjo=900p rs=0.1\n.options reltol=1e-6 vntol=1e-9\n.op\n");
    try testing.expectEqual(.complete, off.statuses[0]);
    try testing.expectApproxEqAbs(20, (try asks.at(off.results[0], "v(c)", 0)).re, 1e-7);
    try testing.expectApproxEqAbs(10 * (20e-12 + 1e-14), (try asks.at(off.results[0], "v(s)", 0)).re, 1e-13);
    if (!@hasField(device.Kind, "gummel_poon")) return;
    const still = try asks.answer(arena.allocator(), "crowbar\nvi in 0 pwl(0 0 1m 5)\nr1 in a 10\nra a 1 1m\nqp 6 4 1 pfor\nqn 4 6 5 nfor\nrshort 6 5 1k\nron 5 0 82.5m\n" ++
        ".model pfor pnp(is=5e-15 bf=.95 cje=5p cjc=1p tf=0.3u)\n.model nfor npn(is=1e-12 ise=1e-9 bf=100 rc=.25 cje=100p cjc=100p tf=0.3u)\n.options reltol=1e-6 vntol=1e-9 abstol=1e-14\n.tran 10u 2m 0 1u\n");
    try testing.expectEqual(.complete, still.statuses[0]);
    try testing.expect(still.results[0].npoints < 12_000);
    try testing.expectApproxEqAbs(5, try valueAt(still.results[0], "v(a)", 1.9e-3), 1e-5);
}
