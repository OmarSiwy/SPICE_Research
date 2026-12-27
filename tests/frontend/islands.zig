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
    var noted: bool = undefined;
    return restNoting(nodes, cards, "", &noted);
}

/// The same, and into `noted` whether a note to the user holds `words`.
fn restNoting(comptime nodes: []const []const u8, cards: []const u8, words: []const u8, noted: *bool) !?[nodes.len]f64 {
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
    noted.* = for (notes.rows.items) |note| (if (std.mem.find(u8, note.text, words) != null) break true) else false;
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
        // Within `reltol` of the root, and the charge none within that.
        try testing.expectApproxEqRel(low, volts[0], 1e-3);
        try testing.expectApproxEqRel(1.01 * volts[0], volts[1], 1e-3);
    }
    // As a current into a load, its curve an arc tangent of 2e5 a volt: a step of 0.1 mV there leaves 70 uA, and a point that is none. By the same hand: the output
    // is (cf + ci) / cf of the input, and at 1.4836 V the curve is on its lower end, 3.659 - 2.014 (1 - 2 / (pi 140900 0.1626)).
    const loaded = (try rest(&.{ "v(g)", "v(o)" }, "b1 0 o i=(3.659+2.014*(0.636619772367581*atan(-140900*(v(g)-1.321))))/5020\nrl o 0 5020\ncf o g 0.466u\nci g 0 50.7n\n")).?;
    try testing.expectApproxEqAbs(1.645056 / (1 + 50.7 / 466.0), loaded[0], 2e-3);
    try testing.expectApproxEqAbs(1.645056, loaded[1], 2e-3);
    // With a current into its input it has none.
    try testing.expectEqual(null, try rest(&.{"v(g)"}, "b1 o 0 v=1.65-1.65*tanh(10*(v(g)-1.2))\ncf o g 1n\nci g 0 10p\ni1 0 g 1n\n"));
}

test "two stages that saturate in a row come to their levels, though the first is steep and the second rises" {
    // Oracle: by bisection of each stage's own balance, from the first on (`research/stranger/transient/saturating.py`, draws 3677 and 3810). The first is 180,000 a volt: each step must leave what
    // is still between the last level too low and the last too high, and halve it where a step does not. The second moves with it, and what was too high for it is not any more.
    const steep = (try rest(&.{ "v(g0)", "v(g1)" }, "vs0 s0 0 4\nb0 o0 0 v=3.223+3.8*(0.636619772367581*atan(-74800*(v(g0)-(-0.06065))))\ncf0 o0 g0 2.7n\nci0 g0 0 1.27f\ncs0 s0 g0 46.6f\n" ++
        "b1 o1 0 v=2.357+10.95*tanh(0.04053*(v(g1)-0.1009))\ncf1 o1 g1 56.6p\nci1 g1 0 177p\ncs1 o0 g1 41.1f\n")).?;
    try testing.expectApproxEqAbs(-0.0605883, steep[0], 1e-6);
    try testing.expectApproxEqAbs(0.6275946, steep[1], 1e-6);
    // Its sum grows with the first step: that says nothing but the way.
    const rising = (try rest(&.{ "v(g0)", "v(g1)" }, "vs0 s0 0 -0.879\nb0 0 o0 i=(0.004858+15.59*(2/(1+exp(min(600,-2*(-2.77*(v(g0)-0.7594)))))-1))/89300\nrl0 o0 0 89300\ncf0 o0 g0 34.8f\nci0 g0 0 432p\n" ++
        "cs0 s0 g0 76.7p\nb1 o1 0 v=3.014+1.02*(0.636619772367581*atan(2.521*(v(g1)-2.198)))\ncf1 o1 g1 0.504u\nci1 g1 0 2.23n\ncs1 o0 g1 19.3f\n")).?;
    try testing.expectApproxEqAbs(-0.1314719, rising[0], 1e-6);
    try testing.expectApproxEqRel(3.8652236, rising[1], 1e-5);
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

test "a leak holds a wire at its volts, however little it is beside the wire's own resistors" {
    // Oracle: by hand. No current flows, so the wire stands at the 1.8 V behind its leak, whatever that is: what its own resistors pass is no part of the sum.
    // `sprack`: from 1e13 ohm up, 1e-13 S, the least pivot, it had its point by luck or none; `rivals`: 1.34e12 ohm and 0.1 milli-ohm, -1.6e10 V told.
    inline for (.{ "9.9e12", "1.01e13", "1e15", "1e17" }) |ohms| inline for (.{ "10", "5m", "1u" }) |wire| {
        errdefer std.debug.print("{s} ohm and {s}\n", .{ ohms, wire });
        const volts = (try rest(&.{ "v(w0)", "v(w2)" }, "va a 0 1.8\nrl w0 a " ++ ohms ++ "\nr1 w1 w0 " ++ wire ++ "\nr2 w2 w1 33\nc1 w0 0 1p\n")).?;
        for (volts) |volt| try testing.expectApproxEqAbs(1.8, volt, 1e-3 * 1.8);
    };
}

test "a gate on a wire stands where its capacitors have it, however small its resistors are, and its transistor with it" {
    // Oracle: by hand. A capacitor without charge has no volts across it, and the transistor has no oxide: the gate stands at the supply. The drain is
    // 1.2 V less 1 kilohm of a saturated transistor's current. `sprack`: 1.144 V were told for 5 and 50 milli-ohm on 1 fF, and 9.66 V with 5 milli-ohm on 100 fF.
    const stage = "vs s 0 1.2\nrd s d 1k\nm1 d w4 0 0 n w=5u l=1u\n.model n nmos level=1 vto=0.7 kp=100u lambda=0.02\n";
    inline for (.{ "r1 w1 w0 0.05\nr2 w2 w1 1k\nr3 w3 w2 4.7k\nr4 w4 w1 0.5\nc0 w3 s 1f\n", "r1 w1 w0 22k\nr2 w2 w1 22k\nr3 w3 w2 5m\nr4 w4 w3 22k\nc0 w1 s 100f\n" }) |wire| {
        const volts = (try rest(&.{ "v(w0)", "v(w4)", "v(d)" }, stage ++ wire)).?;
        for (volts[0..2]) |volt| try testing.expectApproxEqAbs(1.2, volt, 2e-4);
        try testing.expectApproxEqAbs(1.2 - 1e3 * 0.5 * 5e-4 * 0.5 * 0.5 * (1 + 0.02 * volts[2]), volts[2], 1e-3);
    }
}

test "a shut transistor and its gmin hold a wire of milli-ohms at the volts behind them" {
    // Oracle: by hand. Nothing flows, so the wire stands at the 0.3 V of the transistor's other three terminals. `rivals`: -0.70 V told, complete; the junction to the
    // bulk is then open by a volt.
    const volts = (try rest(&.{ "v(w)", "v(x)" }, "vs s 0 0.3\nr1 n1 s 25\nm1 w n1 n1 n1 ml w=1u l=1u\nr2 w x 3m\nc1 w 0 30f\nc2 x 0 32f\n.model ml nmos level=1 vto=1 kp=1u is=1e-40\n.options gmin=1e-15\n")).?;
    for (volts) |volt| try testing.expectApproxEqAbs(0.3, volt, 1e-4);
}

test "a wire that acts back on itself through what it drives comes to its level" {
    // Oracle: by hand. The stage's output is 1.8 V less 80 volts for each volt of its gate over 0.5 V, and a tenth of it comes back by charge: 1 aF from the output and
    // 9 aF from ground leave g = 0.1 o, so g = 0.1 (1.8 + 40) / (1 + 8). A step by the wire's own capacitance alone comes back eightfold, and the rounds run away.
    inline for (.{ "1m", "10u" }) |ohms| {
        errdefer std.debug.print("{s} ohm\n", .{ohms});
        const volts = (try rest(&.{ "v(g)", "v(h)", "v(o)" }, "b1 o 0 v=1.8-80*(v(h)-0.5)\nr1 g h " ++ ohms ++ "\nc1 o g 1e-18\nc2 g 0 9e-18\n")).?;
        for (volts[0..2]) |volt| try testing.expectApproxEqAbs(4.18 / 9.0, volt, 1e-6);
        try testing.expectApproxEqAbs(41.8 / 9.0, volts[2], 1e-4);
    }
}

test "a wire's resistors drawn together move no level" {
    // Oracle: the same circuit with the wire as one node. A stage between two shut transistors has its gate on a wire, and a little of its output comes back by charge, as in
    // `digital_pll`, whose net behind such a wire stood 0.11 V off without a word. Main had the output 0.25 mV off at 1 ohm, no point at a milli-ohm, and none at these tolerances.
    // Once more with the resistances of the gates and of the bulk, whose inner nodes are of the wire too: 8 uV off at 33 ohm and no point at 1, while such a card's state passed for a charge.
    inline for (.{ "", " rgatemod=1 rshg=0.1", " rgatemod=1 rshg=0.1 rbodymod=1" }) |inner| {
        const stage = "va a 0 1.2\nmt x a a a pch w=1u l=100n\nmp x g o a pch w=1u l=100n\nmn y g o 0 nch w=650n l=100n\nmb y 0 0 0 nch w=650n l=100n\n" ++
            "c1 g 0 0.3f\nc4 o g 0.18f\nc5 o 0 3f\n.model nch nmos(level=54 toxe=1.8n vth0=0.3 k1=0.5" ++ inner ++ ")\n.model pch pmos(level=54 toxe=1.8n vth0=-0.35 k1=0.5" ++ inner ++ ")\n" ++
            ".options reltol=1e-7 vntol=1e-9 abstol=1e-15\n";
        const nodes: []const []const u8 = &.{ "v(g)", "v(o)", "v(x)", "v(y)" };
        const drawn = (try rest(nodes, stage ++ "c2 g 0 0.4f\nc3 g a 0.2f\n")).?;
        inline for (.{ "33", "1", "1m", "1u" }) |ohms| {
            errdefer std.debug.print("{s} ohm{s}\n", .{ ohms, inner });
            const volts = (try rest(nodes, stage ++ "c2 w 0 0.4f\nc3 w a 0.2f\nr1 w g " ++ ohms ++ "\n")).?;
            for (drawn, volts) |want, got| try testing.expectApproxEqAbs(want, got, 1e-6);
        }
    }
}

test "beside a wire that is weighed a gate whose charge is summed along its path stays where the slow rise put it" {
    // Oracle: the same circuit without the wire. The charge of a transistor of level 1 to 3 with an oxide hangs on how its volts came on (C14), and is no function of where
    // they are: weighed as one it moved a gate of `pc_frame` by 96 mV. The wire beside it has its own level, by hand the 1.8 V behind its leak.
    const gate = "vd d 0 1.8\nrd d o 10k\nm1 o g 0 0 n w=5u l=1u\n.model n nmos level=1 vto=0.5 kp=100u tox=20n cgso=1e-10 cgdo=1e-10\nc1 d g 5f\nc2 g 0 5f\n";
    const alone = (try rest(&.{ "v(g)", "v(o)" }, gate)).?;
    const beside = (try rest(&.{ "v(g)", "v(o)", "v(w0)" }, gate ++ "rl w0 d 1e12\nrw w0 w1 100u\ncw w1 0 1p\n")).?;
    for (alone, beside[0..2]) |want, got| try testing.expectApproxEqAbs(want, got, 1e-9);
    try testing.expectApproxEqAbs(1.8, beside[2], 1e-3);
}

test "a wire whose level hangs on the path of a gate's charge is told by its name, and no other is" {
    // Oracle: the kind of the charge. One that a transistor sums along its path (DECISIONS M6) is no function of the volts, so no balance at the end checks the level; without an oxide the
    // transistor has none, and the capacitors leave half of the supply.
    inline for (.{ .{ " tox=20n", true }, .{ "", false } }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var noted: bool = undefined;
        const cards = "vd d 0 1.8\nrd d o 10k\nm1 o h 0 0 n w=5u l=1u\n.model n nmos level=1 vto=0.5 kp=100u" ++ case[0] ++ "\nc1 d g 5f\nc2 g 0 5f\nrw g h 10m\n";
        const volts = (try restNoting(&.{"v(g)"}, cards, "the level of the operating point at h could not be checked", &noted)).?;
        try testing.expectEqual(case[1], noted);
        if (!case[1]) try testing.expectApproxEqAbs(0.9, volts[0], 1e-6);
    }
}

test "a gate behind its own resistance keeps the charge it began with, through every step to its rest" {
    // Oracle: ngspice 45's own BSIM4 in a transient whose supply rises over 1 us, from zero volts: the gate at 0.592527 V, the output at 0.070882 to 0.070883. Of 10 milli-ohm
    // squares each step lost what Newton had left at the inner gate: 0.5955 and 0.0481 V. Beside a loop that comes to no rest from zero volts the settling starts
    // around the held gate, and the inner one was given its charge of that point: 0.1669 V. All were told as complete.
    const cards = ".model n nmos level=54 toxe=1.8n toxm=1.8n toxp=1.5n k1=0.5 k2=-0.1 u0=300 vth0=0.3 vsat=1.5e5 rgatemod=1 rshg={sheet}\n" ++
        ".model p pmos level=54 toxe=1.8n toxm=1.8n toxp=1.5n k1=0.5 k2=-0.1 u0=100 vth0=-0.35 vsat=1.2e5 rgatemod=1 rshg={sheet}\n.param sheet=";
    const stage = "\nv1 vdd 0 1.2\nc1 g vdd 1f\nm1 y g 0 0 n w=0.4u l=0.1u ad=0.2p as=0.2p pd=2.1u ps=2.1u\nm2 y g vdd vdd p w=0.8u l=0.1u ad=0.2p as=0.2p pd=2.1u ps=2.1u\n";
    const loop = "b9 o 0 v=1.65-1.65*tanh(100*(v(x)-1.2))\nr9 o x 1k\nr8 x 0 9k\n";
    inline for (.{ "0.01" ++ stage, "10" ++ stage ++ ".options reltol=1e-6\n", "10" ++ stage ++ loop }, 0..) |rest_of, at| {
        errdefer std.debug.print("deck {d}\n", .{at});
        const volts = (try rest(&.{ "v(g)", "v(y)" }, cards ++ rest_of)).?;
        try testing.expectApproxEqAbs(0.592527, volts[0], 5e-6);
        try testing.expectApproxEqAbs(0.070883, volts[1], 1e-6);
    }
}

test "a varactor on a gate that floats holds its level whatever the tolerances are" {
    // Oracle: ngspice 45 with `mosvar.va` through openvaf, the supply raised over 1 us from zero volts: 0.304231 V. `espice`: 0.3021 to 0.3660 V by reltol, gmin or a
    // resistor elsewhere, while the varactor passed for a device that sums a charge along its path; beside a transistor that is one, 0.3044 to 0.3086 until each step kept its charge.
    if (!@hasField(@import("device").Kind, "mosvar")) return error.SkipZigTest;
    const cards = ".model cv mosvar(level=1000 lmin=0.1u lmax=10u wmin=0.1u wmax=100u vfbo=-0.04 nsubo=3.8e23 rshs=700 rend=4e-4 uac=0.06 cfrl=1e-9 toxo=7n rshg=0)\n" ++
        "v1 vdd 0 1.2\nn1 g b 0 cv w=5u l=0.5u\nr1 b 0 1k\nm1 y0 g0 vdd vdd p w=0.8u l=0.1u ad=0.2p as=0.2p pd=2.1u ps=2.1u\nm2 y1 g vdd vdd p w=0.8u l=0.1u ad=0.2p as=0.2p pd=2.1u ps=2.1u\n" ++
        ".model p pmos level=54 toxe=1.8n toxm=1.8n toxp=1.5n k1=0.5 k2=-0.1 u0=100 vth0=-0.35 vsat=1.2e5 rdsw=400";
    inline for (.{ "\n", " rgatemod=1 rshg=10\n" }) |gate| inline for (.{ "", ".options reltol=1e-6\n", ".options gmin=1e-15\n" }) |options| {
        errdefer std.debug.print("{s}{s}", .{ gate, options });
        const volts = (try rest(&.{"v(g)"}, cards ++ gate ++ options)).?;
        try testing.expectApproxEqAbs(0.304231, volts[0], 5e-6);
    };
}

test "a gate whose model gives the sum of two conductances as one number stands by its charge" {
    // Oracle: a rise of both sources over milliseconds from zero volts, `espice`: 1.137 V. The inner gate of BSIM-CMG has 1000 S and 17 mS in one number, and the 2e-14 S that were left of
    // their sum over the gate's three nodes passed for a leak that holds it at 0 V, complete and without a word.
    if (!@hasField(@import("device").Kind, "bsimcmg")) return error.SkipZigTest;
    const volts = (try rest(&.{"v(g0)"}, ".model x nmos(level=72 nqsmod=1 rgatemod=1)\nvdd vdd 0 1.2\nvin in 0 1.2\nm0 d g0 0 0 x l=20n nfin=3\nrd d vdd 10k\nca g0 in 2f\n")).?;
    try testing.expectApproxEqAbs(1.137, volts[0], 1e-3);
}

test "a gate behind two resistances of its device stands by its charge in any order of the lines" {
    // Oracle: slow rises from zero volts, `espice`: 0.5846 V for the pair, 0.6003 V for the one behind `rgatemod=3`. Both were told at 0 V, the first in half of the orders of its lines.
    const pair = [_][]const u8{ "mn dn g0 0 0 xn w=0.8u l=0.1u\n", "rn dn vdd 100k\n", "mp dp g0 vdd vdd xp w=0.8u l=0.1u\n", "rp dp 0 100k\n" };
    const card = "(level=54 toxe=1.8n toxp=1.5n toxm=1.8n k1=0.5 k2=-0.1 rgatemod=";
    inline for (.{ .{ 0, 1, 2, 3 }, .{ 3, 2, 1, 0 }, .{ 1, 0, 3, 2 }, .{ 2, 3, 0, 1 }, .{ 0, 2, 1, 3 } }) |order| {
        const volts = (try rest(&.{"v(g0)"}, ".model xn nmos" ++ card ++ "2 rshg=0.1 vth0=0.3)\n.model xp pmos" ++ card ++ "2 rshg=0.1 vth0=-0.3)\nvdd vdd 0 1.2\n" ++ pair[order[0]] ++ pair[order[1]] ++ pair[order[2]] ++ pair[order[3]])).?;
        try testing.expectApproxEqAbs(0.5846, volts[0], 1e-4);
    }
    const third = (try rest(&.{"v(g0)"}, ".model x nmos" ++ card ++ "3 rshg=1 vth0=0.3)\nvdd vdd 0 1.2\nvin in 0 1.2\nca g0 in 2f\nrd d vdd 100k\nm0 d g0 0 0 x w=0.8u l=0.1u\n")).?;
    try testing.expectApproxEqAbs(0.6003, third[0], 1e-4);
}

test "a gate that leaks is at the volts of its source, and not where only its step is small" {
    // Oracle: by hand. The one current of the p gate is what tunnels to its source, the supply, and that is none where they are at one volt. `espice`: 147,838 V told for 1.2 in one order of the
    // lines, for the current grows as its slope does and a step far out is small beside such a volt.
    const cards = ".model p pmos(level=54 toxe=1.8n toxp=1.5n toxm=1.8n k1=0.5 k2=-0.1 vth0=-0.3 rgatemod=2 rshg=10k igcmod=1 igbmod=1)\n.model n nmos(level=54 toxe=1.8n toxp=1.5n toxm=1.8n k1=0.5 k2=-0.1 vth0=0.3 rgatemod=2 rshg=1 capmod=0)\n" ++
        ".model q pmos(level=54 toxe=1.8n toxp=1.5n toxm=1.8n k1=0.5 k2=-0.1 vth0=-0.3 rgatemod=2 rshg=0.01 rbodymod=1)\nvdd vdd 0 1.2\nvin in 0 0\n";
    const lines = [_][]const u8{ "m0 d0 g0 vdd vdd p w=0.8u l=0.1u\nr0 d0 0 100k\n", "r1 d1 vdd 10k\nm1 d1 g0 0 0 n w=0.8u l=0.1u\n", "r2 d2 0 1k\nm2 d2 g0 vdd vdd q w=0.8u l=0.1u\n", "cb g0 0 20f\nca g0 in 2f\n" };
    inline for (.{ .{ 0, 1, 2, 3 }, .{ 3, 2, 1, 0 }, .{ 3, 0, 1, 2 } }) |order| {
        if (try rest(&.{"v(g0)"}, cards ++ lines[order[0]] ++ lines[order[1]] ++ lines[order[2]] ++ lines[order[3]])) |volts| try testing.expectApproxEqAbs(1.2, volts[0], 1e-3) else return error.NoPoint;
    }
}
