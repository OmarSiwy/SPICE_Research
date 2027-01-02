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

/// `rest`, and in `noted` whether a note to the user has `words`.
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

test "resistors of no ohm join their nodes, and the divider they lie in keeps its level" {
    // Oracle: by hand. 1 kohm beside two times 5 k in the middle of a divider of 3 V, and a node that nothing else is at. Each of no ohm is 1e12 siemens, as in ngspice, whose last digit is as much as all that holds
    // the four nodes: 3% off here until a wire had a row of its own (C27's), and up to 50 million volts in a longer one, complete.
    const found = (try rest(&.{ "v(b)", "v(c)", "v(s)", "v(t)" }, "v1 a 0 3\nr1 a b 15k\nr2 b c 1k\nr3 c 0 15k\nr4 b p 5k\nr5 c q 5k\nr6 p s 0\nr7 q s 0\nr8 t s 0\n")).?;
    const half = 1.5 * (1e4 / 11.0) / (30e3 + 1e4 / 11.0);
    for (found, [_]f64{ 1.5 + half, 1.5 - half, 1.5, 1.5 }) |volts, due| try testing.expectApproxEqAbs(due, volts, 1e-6);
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

test "how long the settling takes does not change the charge of a gate behind a wire" {
    // Oracle: the same stage without the slow node, which nothing joins to it, and ngspice 45 as above: 0.592527 V. The longer a step, the more charge the rounding of a wire's
    // current is: 1 V in 1 milli-ohm is 1e-13 A, and 10 ms of that are a femtocoulomb, all the gate has. 0.5129 V were told, with the output at 1.1928 V, complete.
    const stage = ".model n nmos level=54 toxe=1.8n toxm=1.8n toxp=1.5n k1=0.5 k2=-0.1 u0=300 vth0=0.3 vsat=1.5e5\n.model p pmos level=54 toxe=1.8n toxm=1.8n toxp=1.5n k1=0.5 k2=-0.1 u0=100 vth0=-0.35 vsat=1.2e5\n" ++
        "v1 vdd 0 1.2\nc1 w vdd 1f\nm1 y g 0 0 n w=0.4u l=0.1u ad=0.2p as=0.2p pd=2.1u ps=2.1u\nm2 y g vdd vdd p w=0.8u l=0.1u ad=0.2p as=0.2p pd=2.1u ps=2.1u\nrw w g ";
    inline for (.{ "1m", "10", "100" }) |ohms| inline for (.{ "\n", "\nrs vdd c 100k\ncs c 0 1n\n", "\nrs vdd c 10meg\ncs c 0 1u\n" }) |slow| {
        errdefer std.debug.print("{s} ohm{s}", .{ ohms, slow });
        const volts = (try rest(&.{ "v(g)", "v(y)" }, stage ++ ohms ++ slow)).?;
        try testing.expectApproxEqAbs(0.5925269, volts[0], 1e-7);
        try testing.expectApproxEqAbs(0.0708830, volts[1], 1e-6);
    };
}

test "a layout's wires are left out of the way to its rest and never out of its answer" {
    // Oracle: for the gate the stage above, 0.592527 V, for no current flows in its wire. For the latch the circuit's own settling from zero volts (main f287cdca), which the wires lead to a
    // state: 0 and 1.2 V with 100 pF behind 50 ohm at one side and 900 at the other. Without its wires it is alike on both sides and stands at 0.569 V between its states, and so
    // that start is refused.
    const wire = "rw1 w w1 50\nrw2 w1 w2 50\nrw3 w2 w3 50\nrw4 w3 w4 50\nrw5 w4 w5 50\nrw6 w5 w6 50\nrw7 w6 g 50\n";
    const stage = ".model n nmos level=54 toxe=1.8n toxm=1.8n toxp=1.5n k1=0.5 k2=-0.1 u0=300 vth0=0.3 vsat=1.5e5\n.model p pmos level=54 toxe=1.8n toxm=1.8n toxp=1.5n k1=0.5 k2=-0.1 u0=100 vth0=-0.35 vsat=1.2e5\n" ++
        "v1 vdd 0 1.2\nc1 w vdd 1f\nm1 y g 0 0 n w=0.4u l=0.1u ad=0.2p as=0.2p pd=2.1u ps=2.1u\nm2 y g vdd vdd p w=0.8u l=0.1u ad=0.2p as=0.2p pd=2.1u ps=2.1u\n" ++ wire;
    const latch = "m3 a b1 0 0 n w=0.4u l=0.1u\nm4 a b1 vdd vdd p w=0.8u l=0.1u\nm5 b a1 0 0 n w=0.4u l=0.1u\nm6 b a1 vdd vdd p w=0.8u l=0.1u\nra a a1 50\nrb b b1 900\nca a1 0 100p\ncb b1 0 100p\n";
    const alone = (try rest(&.{ "v(w)", "v(g)", "v(y)" }, stage)).?;
    for ([_]f64{ 0.5925269, 0.5925269, 0.0708830 }, alone) |want, got| try testing.expectApproxEqAbs(want, got, 1e-6);
    const beside = (try rest(&.{ "v(g)", "v(a)", "v(b)" }, stage ++ latch)).?;
    for ([_]f64{ 0.5925269, 0, 1.2 }, beside) |want, got| try testing.expectApproxEqAbs(want, got, 1e-5);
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

test "a gate's wire that rounding alone holds is no point: it stands by its charge" {
    // Oracle: ngspice 47, the supply raised over 100 us from zero volts: 1.199796 V, 44 pF to 1.2 V against the oxide's 9 fC. Of 1.001 S - 1 S - 1 mS 1e-16 S are left, which traded rows
    // with the transistor's 5e-9 S and made two pivots of 1e-8; on milli-ohms 1e-13 S are left, and that passed for a pivot, in the row of 339 ohm too. All were told at 0 V, complete and without a word.
    // With 1024 ohm nothing is left, and that was right.
    inline for (.{ .{ "1", "1000", "w1" }, .{ "3m", "7m", "w1" }, .{ "339", "2.8m", "w0" }, .{ "1", "1024", "w1" } }) |ohms| {
        errdefer std.debug.print("{s} and {s} ohm\n", .{ ohms[0], ohms[1] });
        const cards = "vdd s 0 1.2\nr1 a s 1\nr2 g 0 1\nr3 d s 1\nm1 d " ++ ohms[2] ++ " g 0 n w=1u l=1u\nrw1 w1 w0 " ++ ohms[0] ++ "\nrw2 w2 w1 " ++ ohms[1] ++ "\nc1 w2 a 4.4e-11\n.model n nmos(level=54 version=4.8)\n";
        const volts = (try rest(&.{"v(w1)"}, cards)).?;
        try testing.expectApproxEqAbs(1.199796, volts[0], 1e-5);
    }
}

test "no resistor that touches nothing chooses the level of a floating gate, or the state of what it drives" {
    // Oracle: a slow rise of the supply from zero volts. By hand for the gate on nothing: its transistor stays shut, so its oxide keeps it at the bulk's 5 V; `espice`: 4.0889 V with
    // one resistor to an unused node. For the loop ngspice 47 over 100 ns and 1 us: 2.5, 0.191558 and 5.0 V; 4.9747 and 0.0006 V were told with one such resistor. Whether anything feels
    // the gate was asked at two drawn points: shut at one, and at the other a junction 4 V forward drowned the gate's slope.
    const gate = ".model x pmos(level=1 vto=-0.6 tox=4n nsub=1e17)\nvdd vdd 0 5\n{s}m0 d g vdd vdd x w=1u l=2u\nr0 d 0 100k\n";
    const loop = ".model x pmos(level=1 vto=-0.9 kp=60u)\n.model y nmos(level=1 vto=0.9 kp=100u)\nvdd vdd 0 5\n{s}m0 d g vdd vdd x w=20u l=1u\nr0 d 0 100k\n" ++
        "ca g vdd 3f\ncb g 0 3f\nm1 e d 0 0 y w=20u l=1u\nr1 vdd e 1meg\nm2 d e 0 0 y w=20u l=1u\n";
    inline for (.{ "", "rq q 0 1k\n", "rq q 0 1k\nrp p 0 1k\n" }) |idle| {
        errdefer std.debug.print("{s}", .{idle});
        const alone = (try rest(&.{"v(g)"}, std.fmt.comptimePrint(gate, .{idle}))).?;
        try testing.expectApproxEqAbs(5, alone[0], 1e-6);
        const driven = (try rest(&.{ "v(g)", "v(d)", "v(e)" }, std.fmt.comptimePrint(loop, .{idle}))).?;
        for ([_]f64{ 2.5, 0.191558, 5 }, driven) |want, got| try testing.expectApproxEqAbs(want, got, 1e-5);
    }
}

test "a floating gate's charge is summed as finely as a slow rise in time does" {
    // Oracle: ngspice 47 in a transient whose supply rises from zero over 10 ns to 10 us: 1.90225 to 1.90232 V at the gate of the level 1, 4.646285 to 4.646288 V at that of the level 3
    // and 1.99462 to 1.99475 V at that of the level 9. In sixteen steps, each one trapezoid of the charge, they were 1.8569, 4.6245 and 1.9731 V.
    const one = ".model x nmos(level=1 vto=0.9 tox=10n kp=100u gamma=0.5 phi=0.8)\nvdd vdd 0 3.3\nm0 d g 0 0 x w=5u l=0.5u\nr0 d vdd 100k\nca g vdd 10f\n";
    const three = ".model x pmos(level=3 vto=-0.3 tox=4n nsub=1e17 gamma=0.5 phi=0.8)\nvdd vdd 0 5\nm0 d g vdd vdd x w=5u l=0.5u\nr0 d 0 1k\nca g 0 1f\n";
    const nine = ".model x nmos(level=9 vto=0.6 tox=4n nsub=1e17 cgso=0.3n cgdo=0.3n)\nvdd vdd 0 5\nm0 d g 0 0 x w=1u l=2u\nr0 d vdd 100k\nca g vdd 10f\n";
    inline for (.{ "mos1", "mos3", "mos9" }, .{ one, three, nine }, .{ 1.90227, 4.646286, 1.99468 }) |model, cards, want| {
        if (!@hasField(@import("device").Kind, model)) continue;
        errdefer std.debug.print("{s}\n", .{model});
        const volts = (try rest(&.{"v(g)"}, cards)).?;
        try testing.expectApproxEqAbs(want, volts[0], 5e-4);
    }
}

test "a level that the order of the sources can change is told as that, and none other" {
    // Oracle: the kind of the charge and of the circuit. With an oxide a transistor of level 1 sums its charge along the way (DECISIONS M6), without one it has none; one source has no order.
    const gate = ".model x pmos(level=1 vto=-0.6{s})\nvdd vdd 0 5\nvin in 0 {s}\nm0 d g vdd vdd x w=1u l=2u\nr0 d 0 100k\nca g in 3f\n";
    inline for (.{ .{ " tox=4n", "2", true }, .{ "", "2", false }, .{ " tox=4n", "0", false } }) |case| {
        errdefer std.debug.print("{s} {s}\n", .{ case[0], case[1] });
        var noted: bool = undefined;
        _ = (try restNoting(&.{"v(g)"}, std.fmt.comptimePrint(gate, .{ case[0], case[1] }), "(at g that can depend on the order in which the sources come on)", &noted)).?;
        try testing.expectEqual(case[2], noted);
    }
}

test "a gate that is let go from a rounded point leaves the state beside it" {
    // Oracle: the same latch alone, with the same `.nodeset`, either way round. Settled from zero volts for the gate's sake, the whole circuit forgot it.
    const latch = "vl p 0 1.8\n.model x nmos level=1 vto=0.4 kp=200u\n.model y pmos level=1 vto=-0.4 kp=80u\n" ++
        "m2 b a 0 0 x w=2u l=0.2u\nm3 b a p p y w=2u l=0.2u\nm4 a b 0 0 x w=2u l=0.2u\nm5 a b p p y w=2u l=0.2u\n";
    const gate = "vdd s 0 1.2\nr1 t s 1\nr2 g 0 1\nr3 d s 1\nm1 d w1 g 0 n w=1u l=1u\nrw1 w1 w0 1\nrw2 w2 w1 1000\nc1 w2 t 4.4e-11\n.model n nmos(level=54 version=4.8)\n";
    inline for (.{ ".nodeset v(a)=1.8 v(b)=0\n", ".nodeset v(a)=0 v(b)=1.8\n" }) |state| {
        errdefer std.debug.print("{s}", .{state});
        const alone = (try rest(&.{ "v(a)", "v(b)" }, latch ++ state)).?;
        const beside = (try rest(&.{ "v(a)", "v(b)", "v(w1)" }, latch ++ gate ++ state)).?;
        try testing.expect(@abs(alone[0] - alone[1]) > 1.7);
        for (alone, beside[0..2]) |want, got| try testing.expectApproxEqAbs(want, got, 1e-6);
        try testing.expectApproxEqAbs(1.199796, beside[2], 1e-3);
    }
}
