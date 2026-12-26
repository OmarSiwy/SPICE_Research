//! Suite: operating points of circuits in which some nodes are held by capacitors alone, from the deck to the answer: the level such an island has,
//! and that it moves nothing it does not touch.
//! Cites: docs/DECISIONS.md C13, C18, C19; `research/stranger/transient/islands.py`, which draws 1,500 of them.
//!
//! Contents:
//! - `Unpinned.prepare(_: Unpinned, _: *run.Session) void`: leaves every choice to the planner.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const frontend = @import("frontend");
const plan = @import("plan");
const run = @import("run");

const machine: plan.machine.Machine = .{ .host = .{ .name = "fixture" } };

const Unpinned = struct {
    pub fn prepare(_: Unpinned, _: *run.Session) void {}
};

/// An island of two capacitors between 5 V and ground: 5 V by 1p / (1p + 3p).
const island = "vi i1 0 5\nci1 i1 i2 1p\nci2 i2 0 3p\n";

// ---- private ----

/// The volts of `nodes` at the operating point of `cards`, or null where it has none.
fn rest(comptime nodes: []const []const u8, cards: []const u8) !?[nodes.len]f64 {
    var weak = false;
    return restHeard(nodes, cards, &weak);
}

/// The same, and whether the user hears that the level of a wire of nodes `w` hangs on the last digits of what holds it.
fn restHeard(comptime nodes: []const []const u8, cards: []const u8, weak: *bool) !?[nodes.len]f64 {
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    const text = try std.mem.concat(arena.allocator(), u8, &.{ "islands\n", cards, ".op\n" });
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", text);
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    const told = try deck.simulate(&memory, arena.allocator(), testing.io, &pool, &notes, &machine, Unpinned{});
    weak.* = for (notes.rows.items) |note| {
        if (std.mem.startsWith(u8, note.text, "what holds the wire at w")) break true;
    } else false;
    if (told.statuses[0] != .complete) return null;
    var volts: [nodes.len]f64 = undefined;
    for (&volts, nodes) |*value, node| value.* = for (told.results[0].varnames, told.results[0].data) |name, volt| {
        if (std.mem.eql(u8, name, node)) break volt;
    } else return error.NoColumn;
    return volts;
}

// ---- tests ----

test "beside an island a slow node is told where it ends and not where it began" {
    // Oracle: by hand. At rest no current flows in 10 megohm, so v(c) is the source's 4 V, however long it takes: 10 s here, where the settling's first steps are 10 ns.
    // The island shares nothing with it. `rivals`' deck: 4.3e-7 V were told, complete. 1 milli-ohm beside 10 megohm leaves a microvolt to rounding, island or not.
    inline for (.{ "1", "1m" }) |ohms| {
        errdefer std.debug.print("{s} ohm\n", .{ohms});
        const volts = (try rest(&.{ "v(c)", "v(i2)" }, "vs s 0 4\nrs s c 10meg\nrj c cj " ++ ohms ++ "\ncc cj 0 1u\n" ++ island)).?;
        try testing.expectApproxEqAbs(4, volts[0], 1e-5);
        try testing.expectApproxEqAbs(1.25, volts[1], 1e-9);
    }
}

test "beside an island no point is told that is none" {
    // Oracle: by hand. Over 2 V a source takes 200 nA through 20 megohm, which leaves none of the 4 V; under 2 V it takes nothing, which leaves all of them: no point.
    const gap = "vs s 0 4\nrs s c 20meg\nb1 cj 0 i='v(c)>2?200n:0'\nrj c cj 1\ncc c 0 1p\n";
    try testing.expectEqual(null, try rest(&.{"v(c)"}, gap));
    try testing.expectEqual(null, try rest(&.{"v(c)"}, gap ++ island));
}

test "a wire that only capacitors hold does not choose the state of a latch" {
    // Oracle: the same circuit without the wire. Seed 49 of 400 drawn latches: with the wire, which touches the supply and ground alone, v(a) was told 0.688 V for 1.8.
    const latch = "vdd d 0 1.8\n.model n nmos level=1 vto=0.4 kp=200u lambda=0.05\n.model q pmos level=1 vto=-0.4 kp=80u lambda=0.05\n" ++
        "mna b a 0 0 n w=1.73u l=0.18u\nmpa b a d d q w=0.70u l=0.18u\nmnb a b 0 0 n w=4.76u l=0.18u\nmpb a b d d q w=2.32u l=0.18u\nca a 0 1f\ncb b 0 100f\nri b 0 1meg\n";
    const bare = (try rest(&.{ "v(a)", "v(b)" }, latch)).?;
    try testing.expectApproxEqAbs(1.8, bare[0], 1e-3);
    const beside = (try rest(&.{ "v(a)", "v(b)" }, latch ++ "c1 d f1 0.1f\nc2 f2 0 10f\nrf f1 f2 1\n")).?;
    for (bare, beside) |want, volts| try testing.expectApproxEqAbs(want, volts, 1e-6);
}

test "a current into an island has no point, and two that cancel have one" {
    // Oracle: by hand. What goes into a node that a capacitor alone holds charges it for ever; where as much is taken from it, it keeps the charge it began with.
    try testing.expectEqual(null, try rest(&.{"v(a)"}, "i1 0 a 1m\nc1 a 0 1u\n"));
    try testing.expectEqual(null, try rest(&.{"v(a)"}, "i1 0 a 1m\ni2 a b 2m\nr1 b 0 1k\nc1 a 0 1p\n"));
    try testing.expectEqual(null, try rest(&.{"v(i2)"}, island ++ "ii 0 i2 1n\n"));
    const volts = (try rest(&.{ "v(a)", "v(b)" }, "i1 0 a 1m\ni2 a b 1m\nr1 b 0 1k\nc1 a 0 1p\n")).?;
    try testing.expectApproxEqAbs(0, volts[0], 1e-9);
    try testing.expectApproxEqAbs(1, volts[1], 1e-9);
}

test "beside an island a resistor of micro-ohms leaves a point as it does without one, though the circuit is not linear" {
    // Oracle: by hand, and the same circuit without the island. No current flows in 1 kilohm at rest, so v(c) is the source's 4 V; the diode is closed by
    // 6 V. 100 micro-ohm carry one last digit of 4 V as 9 pA, over `abstol`, so the solve ends where rounding is left (SC18). `rivals`: 33 of 1,500.
    const slow = "vs s 0 4\nrs s c 1k\nrj c cj 100u\ncc cj 0 1u\nvd d 0 10\nd1 c d dd\n.model dd d is=1e-14\n";
    for ([_]?[1]f64{ try rest(&.{"v(c)"}, slow), try rest(&.{"v(c)"}, slow ++ island) }) |volts| try testing.expectApproxEqAbs(4, volts.?[0], 1e-6);
}

test "a source that gives nothing at rest moves no gate that stands by its charge" {
    // Oracle: the same circuit without the source. The input of a charge amplifier: a source of 0 A, or two that cancel, bring a gate no charge.
    const gate = "vdd d 0 1.8\nrd d o 10k\nm1 o g 0 0 n w=2u l=1u\n.model n nmos level=1 vto=0.4 kp=200u\nc1 d g 10f\nc2 g 0 10f\n";
    const alone = (try rest(&.{ "v(g)", "v(o)" }, gate)).?;
    try testing.expectApproxEqAbs(0.9, alone[0], 1e-9);
    inline for (.{ "i1 0 g 0\n", "i1 0 g dc 0 ac 1\n", "i1 0 g pulse(0 1u 1n)\n", "i1 0 g 1n\ni2 g 0 1n\n" }) |source| {
        errdefer std.debug.print("{s}", .{source});
        const volts = (try rest(&.{ "v(g)", "v(o)" }, gate ++ source)).?;
        for (alone, volts) |want, got| try testing.expectApproxEqAbs(want, got, 1e-9);
    }
    // A current that is not nothing charges it for ever.
    try testing.expectEqual(null, try rest(&.{"v(g)"}, gate ++ "i1 0 g 1n\n"));
}

test "a wire of unequal resistors behind one capacitor stands at its volts, whatever is numbered before it" {
    // Oracle: by hand. No current flows in the wire, and nothing but the capacitor holds it: all of it stands at the 5 V behind that. Its last pivot is
    // the rounding of 1 S, 1e-16; `sprack`: one wire of 7,000 was told at 0 V without a word, for the test of its digits drew signs that cancelled there.
    const others = "ra a 0 1k\nrb b 0 1k\nrc c 0 1k\nrd d 0 1k\nre e 0 1k\nrf f 0 1k\nrg g 0 1k\nrh h 0 1k\n";
    for (0..9) |before| {
        errdefer std.debug.print("{d} nodes before it\n", .{before});
        var cards: std.Io.Writer.Allocating = .init(testing.allocator);
        defer cards.deinit();
        try cards.writer.print("v0 f0 0 5\n{s}r9 i11 i10 1k\nr10 i12 i11 1\nc11 i12 f0 1n\n", .{others[0 .. before * "ra a 0 1k\n".len]});
        const volts = (try rest(&.{ "v(i10)", "v(i11)", "v(i12)" }, cards.written())).?;
        for (volts) |volt| try testing.expectApproxEqAbs(5, volt, 1e-6);
    }
}

test "a stage that saturates finds its point behind a capacitor back to its own input" {
    // Oracle: by hand. The input has no charge, so cf (v(o) - v(g)) = ci v(g): v(o) is 1.01 v(g), and the stage's curve falls, so it meets that line once. The root
    // is by bisection here, on the curve as written. `sprack`: from a gain of 3 up no point was found, for the curve's flat ends throw Newton from one to the other.
    const Curve = struct {
        steep: f64,
        fn above(curve: @This(), volts: f64) bool {
            return 1.65 - 1.65 * std.math.tanh(curve.steep * (volts - 1.2)) > 1.01 * volts;
        }
    };
    inline for (.{ "1", "10", "1000", "100k" }, .{ 1, 10, 1000, 1e5 }) |text, steep| {
        errdefer std.debug.print("{s} a volt\n", .{text});
        var low: f64, var high: f64 = .{ 0, 3.3 };
        for (0..60) |_| if ((Curve{ .steep = steep }).above(0.5 * (low + high))) {
            low = 0.5 * (low + high);
        } else {
            high = 0.5 * (low + high);
        };
        const volts = (try rest(&.{ "v(g)", "v(o)" }, "b1 o 0 v=1.65-1.65*tanh(" ++ text ++ "*(v(g)-1.2))\ncf o g 1n\nci g 0 10p\n")).?;
        // Newton ends within `reltol` of the root; the charge it leaves is none to the last digits.
        try testing.expectApproxEqAbs(low, volts[0], 1e-3 * low);
        try testing.expectApproxEqAbs(1.01 * volts[0], volts[1], 1e-9);
    }
    // As a current into a load, its curve an arc tangent of 2e5 a volt: a step of 0.1 mV there leaves 70 uA, and a point that is none. By the same hand: the output
    // is (cf + ci) / cf of the input, and at 1.4836 V the curve is on its lower end, 3.659 - 2.014 (1 - 2 / (pi 140900 0.1626)).
    const loaded = (try rest(&.{ "v(g)", "v(o)" }, "b1 0 o i=(3.659+2.014*(0.636619772367581*atan(-140900*(v(g)-1.321))))/5020\nrl o 0 5020\ncf o g 0.466u\nci g 0 50.7n\n")).?;
    try testing.expectApproxEqAbs(1.645056 / (1 + 50.7 / 466.0), loaded[0], 2e-3);
    try testing.expectApproxEqAbs(1.645056, loaded[1], 2e-3);
    // With a current into its input it has none.
    try testing.expectEqual(null, try rest(&.{"v(g)"}, "b1 o 0 v=1.65-1.65*tanh(10*(v(g)-1.2))\ncf o g 1n\nci g 0 10p\ni1 0 g 1n\n"));
}

test "a wire with a joint of milli-ohms stands at its volts, though what is left of its sums is over the least pivot" {
    // Oracle: by hand. No current flows in the wire, and its charge is none at 5 V 3 pF / (3 pF + 1 pF). Its middle row is 529 S, whose last digit, 1.1e-13, is
    // over `pivtol`: such a pivot was never asked for its digits, and the wire stood at 0 V without a word.
    const wire = "v0 s 0 5\nr1 a b 114\nr2 c b 2.41m\nr3 d c 8.64m\nc1 b s 3p\nc2 a 0 1p\n";
    const volts = (try rest(&.{ "v(a)", "v(d)" }, wire)).?;
    for (volts) |volt| try testing.expectApproxEqAbs(3.75, volt, 1e-6);
    // Beside a transistor, whose gate it is: 3.75 V open it.
    const gated = (try rest(&.{ "v(a)", "v(o)" }, wire ++ "rl s o 10k\nm1 o d 0 0 n w=10u l=1u\n.model n nmos level=1 vto=0.7 kp=100u\n")).?;
    try testing.expectApproxEqAbs(3.75, gated[0], 1e-3);
    try testing.expect(gated[1] < 1);
}

test "a leak under the least pivot holds a wire at its volts, and none is told where rounding holds it" {
    // Oracle: by hand. No current flows, so the wire stands at the 1.8 V behind its leak, whatever that is. `sprack`: from 1e13 ohm up, 1e-13 S, the least pivot, such a wire
    // had its point by the luck of drawn signs and then none. At 1e17 ohm the leak is less than the last digit of the wire's 0.1 S: nobody can tell its level.
    inline for (.{ "9.9e12", "1.01e13", "1.1e13", "1e14" }) |ohms| {
        errdefer std.debug.print("{s} ohm\n", .{ohms});
        const volts = (try rest(&.{ "v(w0)", "v(w1)" }, "va a 0 1.8\nrl w0 a " ++ ohms ++ "\nr1 w1 w0 10\nr2 w2 w1 33\nc1 w0 0 1p\n")).?;
        for (volts) |volt| try testing.expectApproxEqAbs(1.8, volt, 0.03 * 1.8);
    }
    try testing.expectEqual(null, try rest(&.{"v(w0)"}, "va a 0 1.8\nrl w0 a 1e17\nr1 w1 w0 10\nr2 w2 w1 33\nc1 w0 0 1p\n"));
}

test "a level that hangs on the last digits of a leak is told with a word on it, whichever way it was found" {
    // Oracle: by hand. 10 ohm beside a leak of G leave 1e-17 of a siemens to rounding: 1e-5 of 1e-12 S, under `reltol`, and 1e-2 of 1e-15 S. The first two find
    // their point at once, the third by the last solve alone; beside a diode that conducts the second goes the long way.
    const wire = "va a 0 1.8\nr1 w0 w1 10\nc1 w0 0 1p\n";
    for ([_]struct { []const u8, bool }{
        .{ wire ++ "rl w0 a 1e12\n", false },
        .{ "va a 0 1.8\nr1 w0 w1 10m\nc1 w0 0 1p\nrl w0 a 5e12\n", true },
        .{ wire ++ "rl w0 a 1e15\n", true },
        .{ wire ++ "rl w0 a 1e15\nd1 a 0 dd\n.model dd d is=1e-14\n", true },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var heard = false;
        const volts = (try restHeard(&.{"v(w0)"}, case[0], &heard)).?;
        try testing.expectApproxEqAbs(1.8, volts[0], @as(f64, if (case[1]) 0.18 else 0.0018));
        try testing.expectEqual(case[1], heard);
    }
}
