//! Suite: spellings that ESpice's reader takes and ngspice 47 has too. A word a deck; the numbers both programs give it, and what is said
//! of a word that neither or only one of them means.
//! Cites: docs/DECISIONS.md NL49; ESpice `docs/learn/subcircuits.md` (names inside a call), `docs/using/reference.md` (options).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const frontend = @import("frontend");
const output = @import("output");
const asked = @import("asked.zig");

// ---- private ----

/// What the cards of `text` measure of its first plot that has any, and into `notes` what was said.
fn measured(arena: Allocator, notes: *frontend.Notes, text: []const u8) ![]const f64 {
    const told = try asked.answerWith(arena, notes, text);
    for (told.measures, told.wholes) |cards, whole| for (cards) |card| {
        const plot: []const u8 = switch (card.analysis) {
            .tran => "Transient Analysis",
            .dc => "DC transfer characteristic",
            .ac => "AC Analysis",
            .noise => "Noise Spectral Density Curves",
            .dcmatch => "DC Mismatch",
            .acmatch => "AC Mismatch",
        };
        if (!std.mem.startsWith(u8, whole.plotname, plot)) break;
        const values = try arena.alloc(f64, cards.len);
        output.measureValues(cards, card.analysis, whole, values);
        return values;
    };
    return error.NothingMeasured;
}

/// Runs each deck and holds what it measures to the numbers beside it, and what was said to the sentences.
fn expectEach(cases: []const struct { []const u8, []const f64, []const []const u8 }) !void {
    for (cases) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
        const values = try measured(arena.allocator(), &notes, case[0]);
        try testing.expectEqual(case[1].len, values.len);
        for (case[1], values) |due, value| try testing.expectApproxEqRel(due, value, 1e-3);
        try testing.expectEqual(case[2].len, notes.rows.items.len);
        for (case[2], notes.rows.items) |due, note| try testing.expect(std.mem.find(u8, note.text, due) != null);
    }
}

/// Holds each deck to be refused with the sentence beside it.
fn expectRefused(cases: []const [2][]const u8) !void {
    for (cases) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, asked.answerWith(arena.allocator(), &notes, case[0]));
        errdefer std.debug.print("said: {s}\n", .{notes.rows.items[0].text});
        try testing.expect(std.mem.find(u8, notes.rows.items[0].text, case[1]) != null);
    }
}

// ---- tests ----

test "a card may have an equals sign behind its name" {
    // Oracle: ESpice and ngspice 47: 1 kohm and 1% a degree, 23 degrees warmer, take 1/1.23 mA.
    try expectEach(&.{
        .{ "t\n.temp=50\nv1 a 0 1\nr1 a 0 1k tc1=0.01\n.tran=1n 10n\n.meas tran y find i(v1) at=5n\n", &.{-1e-3 / 1.23}, &.{} },
        .{ "t\n.option=temp=50\nv1 a 0 1\nr1 a 0 1k tc1=0.01\n.tran 1n 10n\n.meas=tran y find i(v1) at=5n\n", &.{-1e-3 / 1.23}, &.{} },
    });
}

test "a source may say dc and no value, and then its shape" {
    // Oracle: ESpice and ngspice 47, and by hand: the sine's top at a quarter of 10 us; nothing said is 0 V; 6.02 dB is a half.
    try expectEach(&.{
        .{ "t\nv2 c 0 dc sin 0 1 100k 0 0\nr3 c 0 1k\n.tran 0.1u 20u\n.meas tran y find v(c) at=2.5u\n", &.{0.9996}, &.{} },
        .{ "t\ni1 0 a dc pulse(0 1m 0 1n 1n 1u 2u)\nr1 a 0 1k\nv2 b 0 dc\nr2 b a 1meg\n.tran 1n 100n\n.meas tran y find v(a) at=50n\n", &.{1e3 / 1.001 * 1e-3}, &.{} },
        .{ "t\n.param m=3\nv1 a 0 dc m\nr1 a 0 1k\n.tran 1n 10n\n.meas tran y find v(a) at=5n\n", &.{3}, &.{} },
        .{ "t\nv1 a 0 DC ac 1\nr1 a b 1k\nr2 b 0 1k\n.ac dec 1 1 10\n.meas ac y find vdb(b) at=1\n", &.{-6.0206}, &.{} },
    });
}

test "a resistor whose model says no resistance has a milliohm, and that is said" {
    // Oracle: ESpice and ngspice 47, which warns of it: 1 mV over two milliohms, and over three where the first is warm and doubles.
    const said = "has neither a value nor a sheet resistance: 1 milliohm, as in ngspice";
    try expectEach(&.{
        .{ "t\nv1 a 0 1m\nr1 a b rm\nr2 b 0 1m\n.model rm r\n.tran 1n 10n\n.meas tran y find i(v1) at=5n\n", &.{-0.5}, &.{said} },
        .{ "t\nv1 a 0 1m\nr1 a b rm l=1u w=1u\nr2 b 0 1m\n.model rm r tc1=0.01\n.temp 127\n.tran 1n 10n\n.meas tran y find i(v1) at=5n\n", &.{-1.0 / 3.0}, &.{said} },
    });
}

test "a maker's word on a model is left out, and a word where a number belongs is not" {
    // Oracle: ESpice, which drops what it does not know: the same card without the words; ngspice 47 for the power transistor, 0.5 A by kp/2 (4-3)^2.
    const without = "t\nv2 d 0 5\nr1 d a 1k\nd1 a 0 dm\n.model dm d(is=1e-14 n=1.2)\n.tran 10n 1u\n.meas tran y find v(a) at=0.5u\n";
    const with = "t\nv2 d 0 5\nr1 d a 1k\nd1 a 0 dm\n.model dm d(is=1e-14 mfg=Vishay_Siliconix n=1.2 made=\"on semi\" process=bcd-5v)\n.tran 10n 1u\n.meas tran y find v(a) at=0.5u\n";
    try expectEach(&.{
        .{ without, &.{0.8304576}, &.{} },
        .{ with, &.{0.8304576}, &.{"'mfg', 'made', 'process'"} },
    });
    try expectRefused(&.{
        .{ "t\nv2 d 0 5\nr1 d a 1k\nd1 a 0 dm\n.model dm d(is=isat n=1.2)\n.op\n", "no parameter is called 'isat'" },
        .{ "t\nv2 d 0 5\nr1 d a 1k\nd1 a 0 dm\n.model dm d(mfg=foo(1))\n.op\n", "no function is called 'foo'" },
    });
}

test "an element inside a call is called with its letter before the path, as in ngspice" {
    // Oracle: by hand, 1 V over 2 kohm; ESpice and ngspice 47 agree. One call inside another, a coil, a source by gain.
    const body = "t\nv1 a 0 1\nx1 a b outer\nr2 b 0 1k\n.subckt outer in out\nx2 in out div\n.ends\n.subckt div in out\nv2 in m 0\nl2 m n 1p\nr1 n out 1k\n.ends\n.tran 1n 10n\n";
    try expectEach(&.{
        .{ body ++ ".meas tran y find i(v.x1.x2.v2) at=5n\n.meas tran z find i(x1.x2.v2) at=5n\n.meas tran l find i(l.x1.x2.l2) at=5n\n.meas tran p find par('i(v.x1.x2.v2)*2') at=5n\n.meas tran b find v.x1.x2.v2#branch at=5n\n", &.{ 5e-4, 5e-4, 5e-4, 1e-3, 5e-4 }, &.{} },
        .{ body ++ ".save i(v.x1.x2.v2) v.x1.x2.l2#branch\n.meas tran y find i(v.x1.x2.v2) at=5n\n", &.{5e-4}, &.{"'i(v.x1.x2.l2)'"} },
    });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = (try asked.answer(arena.allocator(), body ++ ".save i(v.x1.x2.v2)\n.tf v(b) v1\n.tf i(v.x1.x2.v2) v1\n")).results;
    try testing.expectEqualStrings("i(x1.x2.v2)", told[0].varnames[1]);
    try testing.expectApproxEqRel(5e-4, (try asked.at(told[2], "transfer_function", 0)).re, 1e-9);
}

test "a flattened deck's element of such a name is that one" {
    // Oracle: by hand, 1 V over 2 kohm and the diode's own volts; ngspice 47 and ESpice agree. Without a letter dropped: `v.x1.v2` is the whole name.
    const flat = "t\nv1 a 0 1\nv.x1.v2 a x1.m 0\nr.x1.r1 x1.m b 1k\nr2 b 0 1k\nb1 c 0 v=i(v.x1.v2)*1k+v(x1.m)\nr3 c 0 1k\nd.x1.d1 b 0 dm\n.model dm d is=1e-30\n.tran 1n 1u\n";
    try expectEach(&.{
        .{ flat ++ ".save i(v.x1.v2) v(c)\n.meas tran y find i(v.x1.v2) at=5n\n.meas tran z find v.x1.v2#branch at=5n\n.meas tran w find v(c) at=5n\n.meas tran d find @d.x1.d1[vd] at=5n\n", &.{ 5e-4, 5e-4, 1.5, 0.5 }, &.{} },
    });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = (try asked.answer(arena.allocator(), flat ++ ".save i(v.x1.v2)\n.tf i(v.x1.v2) v1\n.four 1meg i(v.x1.v2)\n")).results;
    try testing.expectEqualStrings("i(v.x1.v2)", told[0].varnames[1]);
}

test "a formula follows what stands inside a call, its own body's and a call's in it" {
    // Oracle: by hand, and ESpice and ngspice 47 agree: 1 V over three resistors of 1 kohm has 2/3 V behind the first; 1 V over two 0.5 mA.
    const divider = ".subckt div in out\nr4 in m 1k\nr1 m out 1k\n.ends\n.subckt meter in out\nv2 in m 0\nr1 m out 1k\n.ends\n.tran 1n 10n\n.meas tran y find v(c) at=5n\n";
    try expectEach(&.{
        .{ "t\nv1 a 0 1\nx1 a b div\nr2 b 0 1k\nb1 c 0 v=v(x1.m)*2\nr3 c 0 1k\n" ++ divider, &.{4.0 / 3.0}, &.{} },
        .{ "t\nv1 a 0 1\nx1 a b div\nr2 b 0 1k\ne1 c 0 value={v(a,x1.m)*3}\nr3 c 0 1k\n" ++ divider, &.{1}, &.{} },
        .{ "t\nv1 a 0 1\nx1 a b meter\nr2 b 0 1k\nb1 c 0 v=i(v.x1.v2)*1k\nr3 c 0 1k\n" ++ divider, &.{0.5}, &.{} },
        .{ "t\nv1 a 0 1\nx1 a b meter\nr2 b 0 1k\nf1 0 c v.x1.v2 2 m=2\nh1 d 0 v.x1.v2 3k\nr3 c 0 1k\nr5 c d 1meg\n" ++ divider, &.{2 - 0.0005}, &.{} },
        // Both of one call and of its neighbour, whose body is the same one; each is followed twice.
        .{ "t\nv1 a 0 1\nx1 a b meter\nx2 a b2 meter\nr2 b 0 1k\nr6 b2 0 3k\nb1 c 0 v=i(v.x1.v2)*1k+i(v.x2.v2)*1k*i(v.x1.v2)/i(v.x1.v2)+v(x2.m)-v(x1.m)\nr3 c 0 1k\n" ++ divider, &.{0.75}, &.{} },
        // A body that looks into a call of its own, called twice itself.
        .{ "t\nv1 a 0 1\nx1 a c outer\nx2 a d outer\nr5 c d 1k\n.subckt outer in o\nx2 in b div\nr2 b 0 1k\nb1 o 0 v=v(x2.m)*3\n.ends\n" ++ divider, &.{2}, &.{} },
        // Two calls deep, and by the name that our results have.
        .{ "t\nv1 a 0 1\nx1 a b deep\nr2 b 0 1k\nb1 c 0 v=i(x1.x9.v2)*1k+v(x1.x9.m)\nr3 c 0 1k\n.subckt deep in out\nx9 in out meter\n.ends\n" ++ divider, &.{1.5}, &.{} },
        // A resistor and a charge by formula.
        .{ "t\nv1 a 0 1\nx1 a b div\nr2 b 0 1k\nr3 a c {1k*v(x1.m)}\nr4 c 0 1k\n" ++ divider, &.{0.6}, &.{} },
    });
    const calls = "t\nv1 a 0 1\nx1 a b div\nr2 b 0 1k\nr3 c 0 1k\n" ++ divider;
    try expectRefused(&.{
        .{ calls ++ "b1 c 0 v=v(x1.nobody)\n", "'x1.nobody', and no call of this body has a node of this name" },
        .{ calls ++ "b1 c 0 v=v(x1.in)\n", "'x1.in', and no call of this body has a node of this name" },
        .{ calls ++ "b1 c 0 v=i(v.x1.v7)\n", "'v.x1.v7'" },
        .{ calls ++ "b1 c 0 v=v(nobody)\n", "'nobody'" },
    });
}

test "an element outside of a call at a node inside it is at that node" {
    // Oracle: by hand, and ngspice 47 says the same: 1 V over three resistors of 1 kohm, the first two inside a call, and what stands at the node between those.
    const divider = ".subckt div in out\nr4 in m 1k\nr1 m out 1k\n.ends\n.subckt deep in out\nx9 in out div\n.ends\n.tran 1n 10n\n.meas tran y find v(x1.m) at=5n\n";
    try expectEach(&.{
        // 1 kohm to ground beside 2: 2/3 kohm behind 1 kohm.
        .{ "t\nv1 a 0 1\nx1 a b div\nr2 b 0 1k\nr7 x1.m 0 1k\n" ++ divider, &.{0.4}, &.{} },
        // Written before the call, and in capitals.
        .{ "t\nv1 a 0 1\nr7 X1.M 0 1k\nx1 a b div\nr2 b 0 1k\n" ++ divider, &.{0.4}, &.{} },
        // Two calls, a wire from one to the other: twice the conductance on both sides.
        .{ "t\nv1 a 0 1\nx1 a b div\nx2 a b div\nr2 b 0 1k\nv7 x1.m x2.m 0\nr8 x2.m 0 1k\n" ++ divider, &.{1.0 / (1 + 0.5 * (1 + 1.0 / 1.5))}, &.{} },
        // A node inside one call is the port of another, which stands before it.
        .{ "t\nv1 a 0 1\nx2 x1.m 0 div\nx1 a b div\nr2 b 0 1k\n" ++ divider, &.{0.5}, &.{} },
        // Followed by a formula as well.
        .{ "t\nv1 a 0 1\nx1 a b div\nr2 b 0 1k\nr7 x1.m 0 1k\nb1 c 0 v=v(x1.m)\nr3 c 0 1k\n.meas tran z find v(c) at=5n\n" ++ divider, &.{ 0.4, 0.4 }, &.{} },
        // In a body that is called twice, and two calls deep from outside, whose own formula follows it.
        .{ "t\nv1 a 0 1\nx1 a c outer\nx2 a d outer\nr5 c d 1k\nr9 x2.x2.m 0 1k\n.subckt outer in o\nx2 in b div\nr2 b 0 1k\nr7 x2.m 0 1k\nb1 o 0 v=v(x2.m)\n.ends\n.tran 1n 10n\n.subckt div in out\nr4 in m 1k\nr1 m out 1k\n.ends\n" ++
            ".meas tran y find v(c) at=5n\n.meas tran z find v(d) at=5n\n.meas tran w find v(x2.x2.m) at=5n\n", &.{ 0.4, 1.0 / 3.5, 1.0 / 3.5 }, &.{} },
        // The port of a body is its caller's node, and a name of that kind a node of its own, as in ngspice.
        .{ "t\nv1 a 0 1\nx1 a b div\nr2 b 0 1k\nr7 x1.out 0 1k\n" ++ divider, &.{2.0 / 3.0}, &.{} },
    });
}

test "a BSIM4 card of version 4.5 is told to have the later noise, where a noise is asked" {
    // Oracle: ngspice 47's C: 4.5 divides the conductances at source and drain by what `tnoimod` adds to them, 4.6 and later multiply (`b4v5noi.c`, `b4v6noi.c`).
    for ([_]struct { []const u8, usize }{
        .{ "4.5 tnoimod=1)\n.noise v(d) vg lin 1 1meg 1meg\n", 1 }, .{ "4.5 tnoimod=1)\n.op\n", 0 },
        .{ "4.5 tnoimod=0)\n.noise v(d) vg lin 1 1meg 1meg\n", 0 }, .{ "4.6 tnoimod=1)\n.noise v(d) vg lin 1 1meg 1meg\n", 0 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        _ = try asked.answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "t\nvd v 0 1.8\nvg g 0 0.9 ac 1\nrl v d 1k\nm1 d g 0 0 n w=10u l=1u\n.model n nmos(level=54 toxe=4n vth0=0.45 version=", case[0] }));
        try testing.expectEqual(case[1], notes.rows.items.len);
        for (notes.rows.items) |note| try testing.expect(std.mem.find(u8, note.text, "'tnoimod'") != null);
    }
}

test "a diode's charge has both of its names" {
    // Oracle: ngspice 47, 0.834103 pC by either.
    try expectEach(&.{.{ "t\nv1 a 0 0.5\nd1 a 0 dm\n.model dm d is=1e-14 tt=100n cjo=1p rs=9\n.dc v1 0 0.5 0.5\n.meas dc y find @d1[qd] at=0.5\n.meas dc z find @d1[charge] at=0.5\n", &.{ 8.341026e-13, 8.341026e-13 }, &.{} }});
}

test "a card on the first line is told to be the title" {
    // Oracle: ESpice reads the first line as the title whatever it says; ngspice 47 reads an '.include' there.
    const rest = "\nv1 a 0 1\nr1 a 0 1k\n.tran 1n 10n\n.meas tran y find v(a) at=5n\n";
    try expectEach(&.{
        .{ ".include \"load.inc\"" ++ rest, &.{1}, &.{"this '.include' is not read"} },
        .{ " .PARAM x=2" ++ rest, &.{1}, &.{"this '.PARAM' is not read"} },
        .{ ".title a divider" ++ rest, &.{1}, &.{} },
        .{ "r1 is a resistor" ++ rest, &.{1}, &.{} },
        .{ ".5 V and more" ++ rest, &.{1}, &.{} },
    });
}

test "a .save inside a subcircuit keeps what it names, and all else" {
    // Oracle: by hand.
    const deck = "t\nv1 a 0 1\nx1 a b s\nr2 b 0 1k\n.subckt s in out\nr1 in m 1k\nr3 m out 1k\n.save v(m)\n.ends\n.tran 1n 10n\n.meas tran x find v(x1.m) at=5n\n";
    try expectEach(&.{.{ deck, &.{2.0 / 3.0}, &.{"every node and current is kept"} }});
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = (try asked.answer(arena.allocator(), deck ++ ".save v(b)\n")).results[0];
    for ([_][]const u8{ "v(a)", "v(b)", "v(x1.m)", "i(v1)" }) |name| _ = try asked.columnOf(told, name);
    try expectRefused(&.{.{ "t\nv1 a 0 1\nx1 a b s\nr2 b 0 1k\n.subckt s in out\nr1 in out 1k\n.save @r1[i]\n.ends\n.op\n", "outside of the subcircuit" }});
}

test "a seed draws the numbers of a deck once, and those of its runs" {
    // Oracle: the run of a Monte Carlo of that seed; ESpice and ngspice 47 draw too, other numbers. Without the word a value is its nominal one.
    const text = "t\nv1 a 0 1\nx1 a s\n.subckt s a\nr1 a 0 {gauss(1k,0.1,1)}\n.ends\n.tran 1n 10n\n.meas tran y find i(v1) at=5n\n";
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const still = (try measured(a, &notes, text))[0];
    try testing.expectApproxEqRel(-1e-3, still, 1e-9);
    const drawn = (try measured(a, &notes, text ++ ".option seed=7\n"))[0];
    try testing.expect(@abs(drawn - still) > 1e-7);
    try testing.expect(drawn != (try measured(a, &notes, text ++ ".option seed=8\n"))[0]);
    try testing.expectEqual((try measured(a, &notes, text ++ ".option seed=1\n"))[0], (try measured(a, &notes, text ++ ".option seed=random\n"))[0]);
    try testing.expectEqual(0, notes.rows.items.len);
    for ([_][]const u8{ ".mc 3 seed=7\n", ".mc 3\n.options seed=7\n", ".options seed=9\n.mc 3 seed=7\n" }) |cards| {
        const runs = (try asked.answerWith(a, &notes, try std.mem.concat(a, u8, &.{ text, cards }))).results;
        const table = runs[runs.len - 1];
        try testing.expectEqualStrings("Monte Carlo", table.plotname);
        try testing.expectEqual(drawn, (try asked.at(table, "y", 0)).re);
    }
}

test "an option that would change the answer and is not built refuses its deck" {
    // Oracle: ngspice 47 reads each, ESpice none. At 0 each is as if it were not there, but for the word without a value.
    const text = "t\nv1 a 0 1 ac 1\nr1 a 0 1k\n.tran 1n 10n\n.meas tran y find i(v1) at=5n\n";
    inline for (.{ "defw=10u", "defl=1u", "defad=1p", "defas=1p", "rseries=1m", "diode_rser=1", "diode_cj0=1p", "ramptime=1n", "badmos3" }) |word| {
        try expectRefused(&.{.{ text ++ ".options reltol=1e-4 " ++ word ++ "\n", "option '" ++ comptime std.mem.sliceTo(word, '=') ++ "' " }});
    }
    try expectEach(&.{
        .{ text ++ ".option rseries=0 defad=0\n", &.{-1e-3}, &.{} },
        // A linear circuit has the same small signal without its operating point.
        .{ text ++ ".option noopac\n", &.{-1e-3}, &.{} },
        .{ text ++ ".option nosuch=1\n", &.{-1e-3}, &.{"option 'nosuch' is not read"} },
    });
}

test "a word that is not read is refused by what to write in its place" {
    // Oracle: by hand.
    const end = "\nr9 a 0 1k\n.tran 1n 10n\n";
    try expectRefused(&.{
        .{ "t\n.include $KIT/x.inc\nv1 a 0 1" ++ end, "no variable of the environment" },
        .{ "t\n.lib \"$KIT/x.lib\" tt\nv1 a 0 1" ++ end, "no variable of the environment" },
        .{ "t\n.include ~/x.inc\nv1 a 0 1" ++ end, "no variable of the environment" },
        .{ "t\n.include nothing.inc\nv1 a 0 1" ++ end, "nothing.inc' cannot be read: FileNotFound" },
        .{ "t\nv1 a 0 pwl( (0 0) (1u 1) )" ++ end, "without brackets of their own" },
        .{ "t\nv1 a 0 pulse(0 5 1u DC=0)" ++ end, "'DC=' inside the brackets of a shape" },
        .{ "t\nv1 a 0 dc 0 portnum 1 z0 50 pwr 1m" ++ end, "'pwr'" },
        .{ "t\nv1 a 0 1\nr1 a 0 4k7" ++ end, "'4k7' is 4k and a 7 to ngspice" },
        .{ "t\n.nodeset all=1.5\nv1 a 0 1" ++ end, "'all' is not read" },
        .{ "t\nv1 a 0 1\nq1 a a 0 m\n.model m npn bf=80 va 50" ++ end, "'va' in a .model is not read: 'name=value'" },
    });
    // A bracket that holds a sum is a number.
    try expectEach(&.{.{ "t\n.param x=1\nv1 a 0 pwl((x-1) (x-1) (x*1n),(x+1) 1u 2)\nr1 a 0 1k\n.tran 1n 10n\n.meas tran y find v(a) at=5n\n", &.{2}, &.{} }});
}
