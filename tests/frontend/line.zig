//! Suite: lines without loss, a netlist's T, from the deck to the answer: at rest, over frequency and in time against
//! closed forms, side by side, from given values, and the analyses that cannot have one.
//! Cites: docs/DECISIONS.md T17, NL28; research/lines/README.md.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");
const output = @import("output");
const asks = @import("asked.zig");
const answer = asks.answerWith;
const columnOf = asks.columnOf;

// ---- tests ----

test "at rest a line is a wire, and over frequency it turns" {
    // Oracle: by hand. At rest 1 V over 50 and 100 ohms. With the angle a = 2 pi f td the far end is
    // R / ((S + R) cos a + j (Z + S R / Z) sin a) of the source, S and R the resistors at either end.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try answer(arena.allocator(), &notes, "wire\nv1 s 0 1 ac 1\nr1 s a 50\nt1 a 0 b 0 z0=75 td=1n\nr2 b 0 100\n.op\n.ac lin 3 100meg 300meg\n");
    const rest = told.results[0];
    for ([_][]const u8{ "v(a)", "v(b)", "v(t1#i1)", "v(t1#i2)" }, [_]f64{ 1.0 / 1.5, 1.0 / 1.5, 1.0 / 150.0, -1.0 / 150.0 }) |name, due| {
        errdefer std.debug.print("{s}\n", .{name});
        try testing.expectApproxEqRel(due, rest.data[try columnOf(rest, name)], 1e-9);
    }
    const swing = told.results[1];
    const at = 2 * try columnOf(swing, "v(b)");
    for (0..3, [_]f64{ 1e8, 2e8, 3e8 }) |point, hertz| {
        errdefer std.debug.print("{e} Hz\n", .{hertz});
        const angle = 2 * std.math.pi * hertz * 1e-9;
        const re = 150 * @cos(angle);
        const im = (75.0 + 50.0 * 100.0 / 75.0) * @sin(angle);
        const size = re * re + im * im;
        const row = swing.data[point * 2 * swing.varnames.len ..];
        try testing.expectApproxEqAbs(100 * re / size, row[at], 1e-9);
        try testing.expectApproxEqAbs(-100 * im / size, row[at + 1], 1e-9);
    }
    try testing.expectEqual(0, notes.rows.items.len);
}

test "an edge goes back and forth on a line, one step of the staircase a delay" {
    // Oracle: by hand. 1 V behind 10 ohms into 50: 5/6 V set out, double at the open end, and come back with -2/3 of
    // themselves each time. Two lines of 100 ohms side by side, in one call or two, are the one of 50.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{
        "t1 a 0 b 0 z0=50 td=1n",
        "x1 a b half m=2\n.subckt half p q\nt1 p 0 q 0 z0=100 td=1n\n.ends",
        "t1 a 0 b 0 z0=100 td=1n\nt2 a 0 b 0 zo=100 f=250meg",
    }) |line| {
        errdefer std.debug.print("{s}\n", .{line});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try arena.allocator().print("stairs\nv1 s 0 pulse(0 1 0.1n 10p 10p 1 2)\nr1 s a 10\n{s}\nr2 b 0 1e9\n.tran 20p 10n\n", .{line});
        const wave = (try answer(arena.allocator(), &notes, text)).results[0];
        try testing.expectEqual(0, notes.rows.items.len);
        const at = try columnOf(wave, "v(b)");
        var seen: u32 = 0;
        for (0..wave.npoints) |point| {
            const row = wave.data[point * wave.varnames.len ..][0..wave.varnames.len];
            // The edge that arrives last ends 10 ps after an odd number of delays.
            const since = (row[0] - 0.1e-9) / 1e-9 - 1;
            const arrived = @floor(since / 2);
            if (since > -0.02 and since - 2 * arrived < 0.02) continue;
            var due: f64 = 0;
            var part: f64 = 5.0 / 3.0;
            var edge: f64 = 0;
            while (edge <= arrived) : (edge += 1) {
                due += part;
                part *= -2.0 / 3.0;
            }
            try testing.expectApproxEqAbs(due, row[at], 2e-4);
            seen += 1;
        }
        try testing.expect(seen > 100);
    }
}

test "a line whose reference is not ground: both ends on one node, and a cable over a floating shield" {
    // Oracle: by hand between the edges, 0.8, 1.8 and 2.9 ns in; a tenth of the volt drives 30, 50 and 20 ohms at first, so
    // the shared reference is at 1/5. Over frequency the two-ports' equations solved apart from this program (the admittances
    // coth and csch of j w td over z0), which ngspice 47 meets to 1e-15.
    const pulse = "v1 s 0 dc 0 ac 1 pulse(0 1 0.1n 0.2n 0.2n 2n 10n)\n";
    const asked = ".tran 10p 3n 0 10p\n.ac lin 1 220meg 220meg\n";
    for ([_]struct { []const u8, []const u8, [3]f64, [2]f64 }{
        .{ "r1 s a 30\nt1 a r b r z0=50 td=1n\nr2 b r 80\nr3 r 0 20\n", "v(a)", .{ 7.0 / 10.0, 7.0 / 10.0, 9.0 / 130.0 }, .{ 0.6356308586692749, -0.025485545955093038 } },
        .{ "r1 s a 30\nt1 a r b r z0=50 td=1n\nr2 b r 80\nr3 r 0 20\n", "v(b)", .{ 1.0 / 5.0, 53.0 / 65.0, 37.0 / 65.0 }, .{ 0.3582243390937496, -0.5874940980168233 } },
        .{ "r1 s a 30\nt1 a r b r z0=50 td=1n\nr2 b r 80\nr3 r 0 20\n", "v(r)", .{ 1.0 / 5.0, 1.0 / 5.0, -3.0 / 65.0 }, .{ 0.24291276088715003, 0.016990363970062095 } },
        .{ "r1 s a 50\nt1 a x b y z0=50 td=1n\nt2 x 0 y 0 z0=100 td=1.4n\nr2 b y 50\nr3 x 0 5\nr4 y 0 200\n", "v(b)", .{ 0, 71.0 / 132.0, 71.0 / 132.0 }, .{ 0.04482056334946012, -0.5311130835386086 } },
        .{ "r1 s a 50\nt1 a x b y z0=50 td=1n\nt2 x 0 y 0 z0=100 td=1.4n\nr2 b y 50\nr3 x 0 5\nr4 y 0 200\n", "v(y)", .{ 0, 2.0 / 33.0, 2.0 / 33.0 }, .{ -0.04399648680656476, -0.061691454709606575 } },
    }) |case| {
        const cards, const name, const stretches, const swing = case;
        errdefer std.debug.print("{s}{s}\n", .{ cards, name });
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "reference\n", pulse, cards, asked }));
        const wave = told.results[0];
        const at = try columnOf(wave, name);
        for (stretches, [_]f64{ 0.8e-9, 1.8e-9, 2.9e-9 }) |due, moment| {
            const row = for (0..wave.npoints) |point| {
                if (wave.data[point * wave.varnames.len] >= moment) break point;
            } else return error.TooShort;
            try testing.expectApproxEqAbs(due, wave.data[row * wave.varnames.len + at], 1e-9);
        }
        const column = 2 * try columnOf(told.results[1], name);
        for (swing, told.results[1].data[column..][0..2]) |due, got| try testing.expectApproxEqAbs(due, got, 1e-9);
    }
}

test "noise and the parameters of ports through a line whose two ends share a reference that is not ground" {
    // Oracle: the same equations as above solved apart from this program: the three resistors' currents of 4 k T / R at
    // 300.15 K to v(b), and two ports of 50 and 100 ohms. ngspice 47 meets the noise to 2e-7, its constants' digits, the rest to 1e-13.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const heard = try answer(arena.allocator(), &notes, "noise\nv1 s 0 ac 1\nr1 s a 30\nt1 a r b r z0=50 td=1n\nr2 b r 80\nr3 r 0 20\n.noise v(b) v1 lin 1 220meg 220meg\n");
    for ([_][]const u8{ "onoise_spectrum", "inoise_spectrum" }, [_]f64{ 8.27385708749317e-10, 1.2024304092224584e-9 }) |name, due| {
        const step: usize = if (heard.results[0].is_complex) 2 else 1;
        try testing.expectApproxEqRel(due, heard.results[0].data[step * try columnOf(heard.results[0], name)], 1e-6);
    }
    const told = try answer(arena.allocator(), &notes, "ports\nv1 a 0 portnum 1 z0 50\nv2 b 0 portnum 2 z0 100\nt1 a r b r z0=75 td=1n\nr3 r 0 20\n.sp lin 1 220meg 220meg\n");
    for ([_][]const u8{ "s_1_1", "s_2_1", "s_1_2", "s_2_2" }, [_][2]f64{
        .{ 0.1223866924580137, 0.12663281377463392 }, .{ 0.18794702128962687, -0.7971352141866106 },
        .{ 0.18794702128962687, -0.7971352141866106 }, .{ -0.02172710579837145, 0.2351898544361608 },
    }) |name, due| {
        errdefer std.debug.print("{s}\n", .{name});
        const at = 2 * try columnOf(told.results[0], name);
        for (due, told.results[0].data[at..][0..2]) |want, got| try testing.expectApproxEqAbs(want, got, 1e-9);
    }
}

test "an O and a Y are the line their model says, and without loss a T" {
    // Oracle: by hand. The line has 50 ohms and 10 ns, 40 ohms along it: at rest 1 V over 50, 40 and 100. At 37 MHz its two-port
    // of telegraph lines, `cosh`, `sinh` of `sqrt((r + jwl) jwc) len`, worked apart from this program. Without `r` the bits of a T of
    // the same two roots.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const circuit = "line\nv1 s 0 1 ac 1 pulse(0 1 1n 1n 1n 20n 100n)\nr1 s a 50\nr2 b 0 100\n";
    for ([_]struct { []const u8, []const u8, usize }{
        .{ "o1 a 0 b 0 m\n.model m ltra r=20 l=250n g=0 c=100p len=2\n", "v(o1#i1)", 0 },
        .{ "O1 a 0 b 0 M\n.model m LTRA(r=20 l=250n c=100p len=2 rel=1 abs=1 steplimit quadinterp compactrel=1e-3 truncdontcut)\n", "v(o1#i1)", 1 },
        .{ "y1 a 0 b 0 m\n.model m txl r=20 l=250n g=0 c=100p length=2\n", "y1#branch1", 0 },
        .{ "y1 a 0 b 0 m len=2\n.model m txl r=20 l=250n c=100p length=7\n", "y1#branch1", 0 },
        .{ "y1 a 0 b 0 m length=5\n.model m txl r=20 l=250n c=100p length=2\n", "y1#branch1", 1 },
        .{ ".param half=1\nx1 a b lossy\n.subckt lossy p q\no1 p 0 q 0 m\n.model m ltra r={20*half} l=250n c=100p len={2*half}\n.ends\n", "v(x1.o1#i1)", 0 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ circuit, case[0], ".op\n.ac lin 1 37meg 37meg\n" }));
        try testing.expectApproxEqAbs(100.0 / 190.0, told.results[0].data[try columnOf(told.results[0], "v(b)")], 1e-9);
        try testing.expectApproxEqAbs(1.0 / 190.0, told.results[0].data[try columnOf(told.results[0], case[1])], 1e-11);
        const at = 2 * try columnOf(told.results[1], "v(b)");
        for ([_]f64{ -0.3275777753224444, -0.30722542746075043 }, told.results[1].data[at..][0..2]) |due, got| try testing.expectApproxEqAbs(due, got, 1e-9);
        try testing.expectEqual(case[2], notes.rows.items.len);
    }
    var waves: [3][]const f64 = undefined;
    for (&waves, [_][]const u8{ "t1 a 0 b 0 z0={sqrt(250n/100p)} td={2*sqrt(250n*100p)}\n", "o1 a 0 b 0 m\n.model m ltra l=250n c=100p len=2\n", "y1 a 0 b 0 m\n.model m txl r=0 l=250n c=100p length=2\n" }) |*wave, cards| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ circuit, cards, ".tran 0.1n 100n\n.save v(b)\n" }));
        wave.* = told.results[0].data;
    }
    for (waves[1..]) |wave| try testing.expectEqualSlices(u64, @ptrCast(waves[0]), @ptrCast(wave));
}

test "a line with loss starts from what its card says, and a state it cannot rest in is told" {
    // Oracle: 10 mA rest in the line, 1 V at one end and 0.6 at the other; then 50 and 100 ohms take over, which is a step of -1.5 V
    // behind the one and of 0.4 V behind the other. Both by a Fourier series over the telegraph equations, worked apart.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const body = "o1 a 0 b 0 m ic={s}\n.model m ltra r=20 l=250n g=0 c=100p len=2\nr1 a 0 50\nr2 b 0 100\n.tran 20p 20n uic\n";
    for ([_]struct { []const u8, usize }{ .{ "1,0.01,0.6,-0.01", 0 }, .{ "1,0.02,0.4,-0.01", 1 }, .{ "1,0.01", 1 } }) |case| {
        errdefer std.debug.print("ic={s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try std.mem.replaceOwned(u8, arena.allocator(), "start\n" ++ body, "{s}", case[0]);
        const wave = (try answer(arena.allocator(), &notes, text)).results[0];
        try testing.expectEqual(case[1], notes.rows.items.len);
        if (case[1] > 0) continue;
        for ([_]struct { f64, f64, f64 }{ .{ 1e-9, 0.2353, 0.7368 }, .{ 9e-9, 0.1361, 0.7611 }, .{ 12e-9, 0.1977, 0.0799 }, .{ 19e-9, 0.1449, 0.0455 } }) |due| {
            const row = for (0..wave.npoints) |point| {
                if (wave.data[point * wave.varnames.len] >= due[0]) break wave.data[point * wave.varnames.len ..];
            } else return error.TooShort;
            try testing.expectApproxEqAbs(due[1], row[try columnOf(wave, "v(a)")], 3e-4);
            try testing.expectApproxEqAbs(due[2], row[try columnOf(wave, "v(b)")], 3e-4);
        }
    }
}

test "a line with loss that the core has not is refused by what is wrong with it" {
    // Oracle: by hand; ngspice 47 refuses `g` beside `l` and `c`, `r` and `l` alone, and a length on an O (`ltraset.c`, `ltra.c`).
    for ([_][2][]const u8{
        .{ "o1 a 0 b 0 m\n.model m ltra r=1 l=250n c=100p g=1m len=2\n", "a line that leaks" },
        .{ "o1 a 0 b 0 m\n.model m ltra r=1 c=100p len=2\n", "a line of 'r' and 'c' alone" },
        .{ "o1 a 0 b 0 m\n.model m ltra r=1 l=250n len=2\n", "a line needs its 'l' and its 'c'" },
        .{ "o1 a 0 b 0 m\n.model m ltra l=250n c=100p\n", "a line needs its 'l' and its 'c'" },
        .{ "o1 a 0 b 0 m\n.model m ltra r=-1 l=250n c=100p len=2\n", "a line needs its 'l' and its 'c'" },
        .{ "o1 a 0 b 0 m len=2\n.model m ltra l=250n c=100p\n", "the length of an O" },
        .{ "o1 a 0 b 0 m z0=50\n.model m ltra l=250n c=100p len=2\n", "'z0' of an O is not read" },
        .{ "y1 a 0 b 0 m ic=1\n.model m txl l=250n c=100p length=2\n", "'ic' of an Y is not read" },
        .{ "o1 a 0 b 0 m\n.model m txl l=250n c=100p length=2\n", "this model is another element's" },
        .{ "o1 a 0 b 0 m\n.model m ltra l=250n c=100p len=2 loose\n", "'loose' in a .model is not read" },
        .{ "p1 a 0 b 0 m\n.model m cpl l=1\n", "the engine has no 'P' element" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "line\nv1 a 0 1\nr2 b 0 100\n", case[0], ".op\n" })));
        try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, case[1]));
    }
}

test "a line's current is measured by each name ngspice has for it" {
    // Oracle: ngspice 47's `.meas` on the same deck. The step of 0.1 ns is the longest in both; the values are on plateaus.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    const deck_text =
        \\measured
        \\v1 s 0 pulse(0 1 1n 1n 1n 20n 100n)
        \\r1 s a 50
        \\t1 a 0 b 0 z0=50 td=2n
        \\r2 b 0 100
        \\y1 s 0 c_12# 0 m
        \\r3 c_12# 0 50
        \\.model m txl r=0 l=250n g=0 c=100p length=1
        \\.tran 0.1n 30n
        \\.meas tran p1 max v(t1#i1)
        \\.meas tran p2 min t1#i2
        \\.meas tran p3 min v1#branch
        \\.meas tran p4 min i(v1)
        \\.meas tran p5 max y1#branch1
        \\.meas tran p6 max c_12#
        \\.meas tran p7 max v(c_12#)
    ;
    const told = try answer(arena.allocator(), &notes, deck_text);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", deck_text);
    defer deck.deinit();
    const cards = try deck.measures(arena.allocator(), &notes, .{});
    const values = try arena.allocator().alloc(f64, cards.len);
    output.measureValues(cards, .tran, told.results[0], values);
    for ([_]f64{ 1.0e-2, -6.66667e-3, -3.0e-2, -3.0e-2, 2.0e-2, 1.0, 1.0 }, values, cards) |wanted, value, card| {
        errdefer std.debug.print("{s}\n", .{card.name});
        try testing.expectApproxEqRel(wanted, value, 1e-5);
    }
}

test "a line so short that a run would take ten million steps over it is named before" {
    // Oracle: by hand, 2 us over half of 0.1 ps are 4e7 steps, and over half of 1 ps 4e6.
    for ([_]struct { []const u8, usize }{ .{ "0.1p", 1 }, .{ "1p", 0 } }) |case| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
        defer pool.deinit(testing.allocator);
        const text = try testing.allocator.print("short\nv1 a 0 1\nt1 a 0 b 0 z0=50 td={s}\nr2 b 0 100\n.tran 1n 2u\n", .{case[0]});
        defer testing.allocator.free(text);
        var deck = try frontend.readText(testing.allocator, testing.io, &pool, &notes, "deck", text);
        defer deck.deinit();
        var job = try deck.build(testing.allocator, &pool, &notes, &asks.machine, .{});
        defer job.deinit();
        try testing.expectEqual(case[1], notes.rows.items.len);
        if (case[1] > 0) try testing.expectEqual(3, notes.rows.items[0].line);
    }
}

test "a line starts from what its card says under uic, and an analysis without a delay names it" {
    // Oracle: by hand. A line at 1 V along its length, both ends on its own impedance: each end falls to half at once, and to
    // zero when the other's wave is through.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const wave = (try answer(arena.allocator(), &notes, "given\nr1 a 0 50\nt1 a 0 b 0 z0=50 td=1n ic=1 0, 1 {0}\nr2 b 0 50\n.tran 20p 3n uic\n")).results[0];
    const at = try columnOf(wave, "v(b)");
    for (1..wave.npoints) |point| {
        const row = wave.data[point * wave.varnames.len ..][0..wave.varnames.len];
        if (@abs(row[0] - 1e-9) < 30e-12) continue;
        try testing.expectApproxEqAbs(@as(f64, if (row[0] < 1e-9) 0.5 else 0), row[at], 1e-3);
    }
    _ = try answer(arena.allocator(), &notes, "poles\nv1 a 0 1\nr1 a b 50\nt7 b 0 c 0 z0=50 td=1n\nr2 c 0 50\n.pz a 0 c 0 vol pz\n");
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "lines: t7") != null);
}

test "every analysis the guide names has the line, and the others name it" {
    // Oracle: by hand. 1 V over 50 and 100 ohms: a gain of 2/3, an output resistance of 100 / 3, a slope by r2 of
    // 50 / 150^2; the noise of both resistors at the far end where the line is half a wave, as if it were not there: 4 k T 100 / 3;
    // a matched line of 50 ohms sends all on and nothing back, turned by its angle.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {s}\n", .{ note.line, note.text });
    const deck = "all\nv1 s 0 1 ac 1\nr1 s a 50\nt1 a 0 b 0 z0=75 td=1n\nr2 b 0 100\n";
    const told = try answer(arena.allocator(), &notes, deck ++ ".dc v1 0 3 3\n.tf v(b) v1\n.sens v(b)\n.noise v(b) v1 lin 1 500meg 500meg\n");
    for (told.statuses) |status| try testing.expect(status == .complete);
    const swept = told.results[0];
    try testing.expectApproxEqRel(2, swept.data[swept.varnames.len + try columnOf(swept, "v(b)")], 1e-9);
    const gain = told.results[1];
    try testing.expectApproxEqRel(2.0 / 3.0, gain.data[try columnOf(gain, "transfer_function")], 1e-9);
    const slope = told.results[2];
    try testing.expectApproxEqRel(50.0 / (150.0 * 150.0), slope.data[try columnOf(slope, "r2")], 1e-6);
    const noise = told.results[3];
    try testing.expectApproxEqRel(@sqrt(4 * 1.380649e-23 * 300.15 * 100.0 / 3.0), noise.data[try columnOf(noise, "onoise_spectrum")], 1e-5);
    const ports = (try answer(arena.allocator(), &notes, "ports\nv1 a 0 dc 0 ac 1 portnum 1 z0 50\nt1 a 0 b 0 z0=50 td=1n\nv2 b 0 dc 0 ac 1 portnum 2 z0 50\n.sp lin 1 125meg 125meg\n")).results[0];
    const through = 2 * try columnOf(ports, "s_2_1");
    try testing.expectApproxEqAbs(@sqrt(0.5), ports.data[through], 1e-9);
    try testing.expectApproxEqAbs(-@sqrt(0.5), ports.data[through + 1], 1e-9);
    try testing.expectApproxEqAbs(0, ports.data[2 * try columnOf(ports, "s_1_1")], 1e-9);
    try testing.expectEqual(0, notes.rows.items.len);
    for ([_][]const u8{
        ".hb v(b) 1meg\n",
        ".hb 1meg\n",
        ".pss v(b) 1meg\n",
        ".pss 1meg\n",
        ".hb 1meg\n.hbac lin 1 1k 1k\n",
        ".hb 1meg\n.hbnoise v(b) v1 lin 1 1k 1k\n",
        ".pac 1meg lin 1 1k 1k 2\n",
        ".pnoise v(b) v1 lin 1 1k 1k 1meg 3\n",
        ".tran 0.1n 5n\n.trannoise v(b) time=1n\n",
    }) |card| {
        errdefer std.debug.print("{s}\n", .{card});
        var others: frontend.Notes = .init(testing.allocator);
        defer others.deinit();
        // An oscillator has no source that moves.
        const source = if (std.mem.startsWith(u8, card, ".hb v") or std.mem.startsWith(u8, card, ".pss v")) "1" else "sin(0 1 1meg) ac 1";
        _ = try answer(arena.allocator(), &others, try std.mem.concat(arena.allocator(), u8, &.{ "swing\nv1 s 0 ", source, "\nr1 s a 50\nt1 a 0 b 0 z0=75 td=1n\nr2 b 0 100\nc2 b 0 1p\n", card }));
        try testing.expect(others.rows.items.len > 0);
        try testing.expect(std.mem.find(u8, others.rows.items[0].text, "lines: t1") != null);
    }
}

test "a packet of picoseconds comes out of a line whole in a run of seconds" {
    // Oracle: by hand. A matched line hands on half of a source's volts, whose area is then 50 V ps: 1 mS of it onto 50 fF is 1 V. The first was lost, for no two points of a line's record lay nearer than ten of the run's shortest steps; the other
    // two gave 688 and 16,588 V, called complete: taking the delay off the time of the step that ends where the packet arrives left one rounding past its foot, microvolts of its edge that stood for the 11 ms before.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][2][]const u8{
        .{ "3.9421823608931716 0 3.942182360894269 9.11132069 3.9421823609041469 9.11132069 3.9421823609052442 0", "t1 x 0 y 0 z0=50 td=0.5\n.tran 0.2 10 uic\n" },
        .{ "1.9871107056122606 0 1.9871107056349193 1.32398883 1.9871107056877899 1.32398883 1.9871107057104487 0", "t1 x 0 y 0 z0=50 td=0.1\n.tran 0.05 10 uic\n" },
        .{ "0.10795930058619235 0 0.10795930058643395 41.3901791 0.10795930058860838 41.3901791 0.10795930058884998 0", "t1 x 0 y 0 z0=50 td=0.03\n.tran 0.005 1 uic\n" },
    }) |packet| {
        errdefer std.debug.print("{s}\n", .{packet[0]});
        const told = try asks.answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ "packet\nv1 s 0 pwl(0 0 ", packet[0], ")\nrs s x 50\nrl y 0 50\ng1 0 b y 0 1m\nc1 b 0 50f\nr1 b 0 1e18\n.ic v(b)=0\n", packet[1] }));
        try testing.expectEqual(.complete, told.statuses[0]);
        const wave = told.results[0];
        try testing.expectApproxEqAbs(1, wave.data[wave.data.len - wave.varnames.len + try columnOf(wave, "v(b)")], 0.01);
    }
}
