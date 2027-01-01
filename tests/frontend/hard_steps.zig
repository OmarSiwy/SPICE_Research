//! Suite: steps of a transient that a shorter one does not make easier: over junctions that store their current by a transit time and have no capacitance
//! beside it, switched on and begun from given volts.
//! Cites: ngspice 47 `spicelib/devices/dio/dioload.c`, `bjt/bjtload.c`; docs/DECISIONS.md T20 and T21.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const device = @import("device");
const frontend = @import("frontend");
const asks = @import("asked.zig");
const valueAt = asks.valueAt;

/// kT/q at 27 degrees.
const thermal = 0.0258649;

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
