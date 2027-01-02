//! Suite: cards as makers write them, whose values ngspice's set-up corrects, or whose version, release or temperature asks for
//! another law than the engine's text has by itself: a body diode without a size, a VBIC far from 27 degrees, a HICUM's constants,
//! a 1 that holds a law up to its end.
//! Cites: ngspice 47 `inpdomod.c`, `b4v5ld.c`, `vbictemp.c`, `hicumL2temp.cpp`, `vdmosset.c`, `vdmostemp.c`, `bjttemp.c`; docs/DECISIONS.md M26 to M29.
//!
//! Contents: tests, and the helpers only they use.

const std = @import("std");
const testing = std.testing;
const device = @import("device");
const frontend = @import("frontend");
const asks = @import("asked.zig");

/// Solved as ngspice was for its numbers.
const tight = ".options reltol=1e-9 vntol=1e-12 abstol=1e-18 itl1=1000\n";

// ---- tests ----

test "a BSIM4 transistor drawn without areas has a body diode of 1e-14 A where its card is under version 4.6, and none from there on" {
    // Oracle: ngspice 47, 1 mA out of a drain under a gate at -1 V: the diode carries it at 0.655 V, or the channel at 1.388 (`b4v5ld.c:789`, `b4v6ld.c`).
    // SkyWater's and GlobalFoundries' cards say 4.5, and their circuits hand on `ad=0` where the user gives none.
    if (!@hasField(device.Kind, "bsim4va")) return error.SkipZigTest;
    for ([_]struct { []const u8, f64 }{ .{ "4.3", -0.6550993962 }, .{ "4.5", -0.6550993962 }, .{ "4.5.0", -0.6550993962 }, .{ "4.6.5", -1.3879694580 }, .{ "4.8", -1.3879694580 } }) |case| {
        errdefer std.debug.print("version={s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const text = try arena.allocator().print("body\ni1 d 0 1m\nvg g 0 -1\nm1 d g 0 0 n w=10u l=0.18u ad=0 as=0 pd=0 ps=0\n.model n nmos(level=54 version={s})\n" ++ tight ++ ".op\n", .{case[0]});
        try testing.expectApproxEqAbs(case[1], (try asks.at((try asks.answer(arena.allocator(), text)).results[0], "v(d)", 0)).re, 2e-5);
    }
}

test "a VBIC is as cold and as hot as its circuit, and a temperature past what its text takes is named" {
    // Oracle: ngspice 47, whose VBIC has no bounds of its temperature. The release here had those of -100 and 500 degrees: 0.96597 V at -196, 0.1525 at 600.
    if (!@hasField(device.Kind, "vbic13_4t")) return error.SkipZigTest;
    for ([_]struct { f64, []const u8, f64, bool }{
        .{ -196, "", 1.0673276366, false },            .{ -150, "", 1.0211552556, false }, .{ 27, "", 0.8112848337, false }, .{ 600, "", 0.0489589745, false },
        // A bound that the card sets itself stays.
        .{ -196, "tminclip=-100", 0.96597442, false }, .{ -260, "", 0, true },             .{ 1100, "", 0, true },
    }) |case| {
        errdefer std.debug.print("{d} degrees {s}\n", .{ case[0], case[1] });
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try arena.allocator().print("cold\nv1 v 0 5\nr1 v c 1k\nr2 v b 100k\nq1 c b 0 m\n.model m npn(level=4 is=1e-16 {s})\n.temp {d}\n" ++ tight ++ ".op\n", .{ case[1], case[0] });
        const told = try asks.answerWith(arena.allocator(), &notes, text);
        if (case[2] != 0) try testing.expectApproxEqAbs(case[2], (try asks.at(told.results[0], "v(b)", 0)).re, 1e-5);
        const named = for (notes.rows.items) |note| {
            if (std.mem.find(u8, note.text, "between -250 and 1000 degrees") != null) break true;
        } else false;
        try testing.expectEqual(case[3], named);
    }
}

test "a HICUM that counts its release as ngspice does has the constants of ngspice's" {
    // Oracle: ngspice 47 (`const.h`, CODATA 2014, whatever `flcomp` says); by hand 1.8717e-4 A of transfer current. With the constants of the
    // maker's 3.1.0, which alone had them, 5e-4 to 9e-4 more. So does a card that names none.
    if (!@hasField(device.Kind, "hicumL2_va")) return error.SkipZigTest;
    for ([_][]const u8{ "", "flcomp=2.3", "flcomp=2.4" }) |release| {
        errdefer std.debug.print("'{s}'\n", .{release});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const text = try arena.allocator().print("hicum\nvc c 0 2\nvb b 0 0.85\nq1 c b 0 0 h\n.model h npn level=8 tnom=27 {s} c10=1e-30 qp0=2e-14 ibeis=1e-18 mbei=1 ibcis=1e-16 mbci=1 rbi0=50 rbx=20 re=2 rcx=10 cjei0=8f cjci0=5f t0=3p\n" ++ tight ++ ".op\n", .{release});
        const told = try asks.answer(arena.allocator(), text);
        try testing.expectApproxEqRel(-3.2740063018e-3, (try asks.at(told.results[0], "i(vc)", 0)).re, 3e-5);
        try testing.expectApproxEqRel(-1.1653270263e-4, (try asks.at(told.results[0], "i(vb)", 0)).re, 3e-5);
    }
}

test "a card whose value ngspice's set-up corrects is corrected as there, at rest and at 1 MHz" {
    // Oracle: ngspice 47's current of a junction at two voltages: a forward coefficient of 1 and more, a grading of 0 and of 1, no saturation current at all, a roll-off
    // past its end, a p channel's breakdown with its sign. Refused before. A grading of 1 stands at 0.9999 here, 2e-4 of its capacitance.
    const at_once = [_]struct { []const u8, []const u8, []const u8, [2][4]f64 }{
        .{ "diode", "d1 x 0 m pj=2", "d(is=1e-14 cjo=1p cjsw=1p fc=1)", .{ .{ -3, 3.009999991e-12, -1.000000009e-12, -1.109457589e-05 }, .{ 0.6, -1.187196296e-04, -4.589986852e-03, -2.677322653e-05 } } },
        .{ "diode", "d1 x 0 m pj=2", "d(is=1e-14 cjo=1p cjsw=1p fc=3 fcs=1)", .{ .{ 0.3, -1.089875375e-09, -4.212699541e-08, -2.164587455e-05 }, .{ 0.6, -1.187196296e-04, -4.589986852e-03, -2.693776492e-05 } } },
        .{ "diode", "d1 x 0 m pj=2", "d(is=1e-14 cjo=1p cjsw=1p m=1 mjsw=1)", .{ .{ -3, 3.009999991e-12, -1.000000009e-12, -4.712388980e-06 }, .{ 0.3, -1.089875375e-09, -4.212699541e-08, -2.692793703e-05 } } },
        .{ "diode", "d1 x 0 m pj=2", "d(is=1e-14 cjo=1p cjsw=1p m=0)", .{ .{ -3, 3.009999991e-12, -1.000000009e-12, -1.423616854e-05 }, .{ 0.3, -1.089875375e-09, -4.212699541e-08, -2.041921702e-05 } } },
        .{ "gummel_poon", "q1 c x 0 m\nvc c 0 2", "npn(is=1e-16 cje=1p cjc=1p fc=1)", .{ .{ -1, 4.000101000e-12, -2.000000000e-12, -8.444784351e-06 }, .{ 0.8, -2.708299572e-05, -1.047093875e-03, -2.905953527e-02 } } },
        .{ "gummel_poon", "q1 x x 0 m", "npn(is=1e-16 ikf=1m nkf=4)", .{ .{ 0.5, -2.510456719e-08, -9.705176169e-07, 0 }, .{ 0.8, -4.491601008e-04, -3.590266202e-03, 0 } } },
        .{ "mos1", "m1 0 0 0 x m w=10u l=1u ad=10p as=10p pd=20u ps=20u", "nmos(level=1 cj=1m cjsw=1n mj=1 mjsw=1)", .{ .{ -3, 6.020000000e-12, -2.000000000e-12, -7.936655125e-08 }, .{ 0.6, -2.374392591e-04, -9.179973704e-03, -1.130973355e-06 } } },
        .{ "mos1", "m1 0 0 0 x m w=10u l=1u ad=10p as=10p pd=20u ps=20u", "nmos(level=1 cj=1m cjsw=1n fc=1)", .{ .{ 0.3, -2.179750750e-09, -8.425399082e-08, -4.768602368e-07 }, .{ 0.6, -2.374392591e-04, -9.179973704e-03, -7.539822369e-07 } } },
        .{ "mos2", "m1 0 0 0 x m w=10u l=1u ad=10p as=10p pd=20u ps=20u", "nmos(level=2 cj=1m cjsw=1n mj=1 mjsw=1 fc=1)", .{ .{ -3, 6.020000000e-12, -2.000000000e-12, -7.936655125e-08 }, .{ 0.6, -2.374392591e-04, -9.179973704e-03, -1.507964474e-06 } } },
        .{ "mos3", "m1 0 0 0 x m w=10u l=1u ad=10p as=10p pd=20u ps=20u", "nmos(level=3 cj=1m cjsw=1n mj=1 mjsw=1 fc=1)", .{ .{ -3, 6.019999983e-12, -2.000000017e-12, -7.936655125e-08 }, .{ 0.6, -2.374392591e-04, -9.179973704e-03, -1.507964474e-06 } } },
        .{ "mos9", "m1 0 0 0 x m w=10u l=1u ad=10p as=10p pd=20u ps=20u", "nmos(level=9 cj=1m cjsw=1n mj=1 mjsw=1 fc=1)", .{ .{ -3, 6.019999983e-12, -2.000000017e-12, -7.936655125e-08 }, .{ 0.6, -2.374392591e-04, -9.179973704e-03, -1.507964474e-06 } } },
        .{ "jfet", "j1 d x 0 m\nvd d 0 3", "njf(cgs=1p cgd=1p fc=1)", .{ .{ -1, 5.019999764e-12, -2.000000701e-12, -7.252808831e-06 }, .{ 0.5, -2.485622029e-06, -9.610021560e-05, -1.224426969e-05 } } },
        .{ "jfet2", "j1 d x 0 m\nvd d 0 3", "njf(level=2 cgs=1p cgd=1p fc=1)", .{ .{ -1, 5.020000000e-12, -2.000000000e-12, -1.091422964e-05 }, .{ 0.5, -2.485622029e-06, -9.610021560e-05, -1.738270574e-05 } } },
        .{ "vdmos", "m1 x 0 0 m", "vdmos(pchan bv=-12 ibv=1u)", .{ .{ -11.9, 2.094874452e-08, -8.094693867e-07, -1.319853769e-03 }, .{ -12.1, 4.776230395e-05, -1.846605262e-03, -1.307042338e-03 } } },
        .{ "vdmos", "m1 x 0 0 m", "vdmos(pchan is=0 m=1 fc=1)", .{ .{ -12.1, 1.211210000e-11, -1.001000000e-12, -7.195217276e-04 }, .{ 0.6, -6.006011873e-13, -1.001045901e-12, -2.289241181e-02 } } },
        .{ "vdmos", "m1 x 0 0 m", "vdmos(nchan m=0)", .{ .{ 11.5, -1.152150000e-11, -1.001006475e-12, -3.687004217e-03 }, .{ -0.6, 1.187196296e-04, -4.589986852e-03, -1.346763385e-02 } } },
        .{ "vdmos", "m1 x 0 0 m", "vdmos(nchan is=1e-40 m=1 fc=1)", .{ .{ 11.5, -1.151150000e-11, -1.001000000e-12, -7.497427927e-04 }, .{ -0.6, 6.006011873e-13, -1.001045903e-12, -2.289241181e-02 } } },
    };
    inline for (at_once) |case| if (@hasField(device.Kind, case[0])) for (case[3]) |wanted| {
        errdefer std.debug.print("{s} at {d} V\n", .{ case[2], wanted[0] });
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const text = try arena.allocator().print("corrected\nvx x 0 {d} ac 1\n" ++ case[1] ++ "\n.model m " ++ case[2] ++ "\n" ++ tight ++ ".op\n.ac lin 1 1meg 1meg\n", .{wanted[0]});
        const told = try asks.answer(arena.allocator(), text);
        const rest, const swung = .{ try asks.at(told.results[0], "i(vx)", 0), try asks.at(told.results[1], "i(vx)", 0) };
        for ([_]f64{ wanted[1], wanted[2], wanted[3] }, [_]f64{ rest.re, swung.re, swung.im }) |theirs, ours| {
            try testing.expectApproxEqAbs(theirs, ours, 3e-4 * @abs(theirs) + 1e-15);
        }
    };
}

test "a junction whose grading is 1 takes the charge of its logarithm, over a step too" {
    // Oracle: by hand, the charge of c / (1 - v / p) from 0 to -3 V is c p ln(1 + 3 / p): with 1 pF and 1 V a source behind 1 kohm gives 1.3862944e-12 C. ngspice divides by 0 there and ends at 0 s.
    if (!@hasField(device.Kind, "diode")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try asks.answer(arena.allocator(), "graded\nv1 s 0 pulse(0 -3 1n 1n 1n 1u)\nr1 s x 1k\nd1 x 0 m\n.model m d(is=1e-30 cjo=1p vj=1 m=1)\n.options reltol=1e-5\n.tran 10p 30n\n");
    const wave = told.results[0];
    var moved: f64 = 0;
    for (1..wave.npoints) |point| {
        const before, const here = .{ try asks.at(wave, "i(v1)", point - 1), try asks.at(wave, "i(v1)", point) };
        moved += 0.5 * (before.re + here.re) * ((try asks.at(wave, "time", point)).re - (try asks.at(wave, "time", point - 1)).re);
    }
    try testing.expectApproxEqRel(1.3862943611e-12, moved, 1e-3);
}
