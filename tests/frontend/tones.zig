//! Suite: circuits driven by several tones, from the deck to the answer: `.hb tones=` and `.qpss`, each product against what is worked out by hand or
//! against another way to the same answer; what is told of a product that the phases still move, and what is refused by name.
//! Cites: docs/DECISIONS.md P36; HSPICE's `.hb` as ESpice reads it.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");
const run = @import("run");
const asks = @import("asked.zig");
const answer = asks.answer;
const at = asks.at;
const Complex = std.math.Complex(f64);

/// A receiver's front in little: a pair of transistors that amplifies `v(in)`, and one that switches it by `v(lo)` onto a load.
const mixer =
    "mixer\n.model n nmos level=1 vto=0.5 kp=200u lambda=0.05 cbd=5f cbs=5f cgso=1n cgdo=1n\nvdd v 0 1.8\nvb in b 0.9\nrd v d 5k\ncd d 0 20f\n" ++
    "m1 d in 0 0 n w=5u l=1u\nm2 d lo x 0 n w=10u l=1u\nrx x 0 20k\ncx x 0 100f\nvlo lo 0 sin(1.6 0.8 1g)\nvrf b 0 sin(0 {a} {f})\n";

// ---- private ----

/// The row of `result` at `hertz`.
fn rowOf(result: core.Result, hertz: f64) !usize {
    const width = result.varnames.len * @as(usize, if (result.is_complex) 2 else 1);
    for (0..result.npoints) |point| if (@abs(result.data[point * width] - hertz) <= 1e-9 * @max(1, @abs(hertz))) return point;
    std.debug.print("no row at {d} Hz\n", .{hertz});
    return error.NoRow;
}

fn expectNear(want: Complex, got: Complex, tolerance: f64) !void {
    if (want.sub(got).magnitude() <= tolerance) return;
    std.debug.print("{e} {e}j, not {e} {e}j\n", .{ got.re, got.im, want.re, want.im });
    return error.TestExpectedApproxEqAbs;
}

// ---- tests ----

test "a cube under two tones, and under three of which two products fall on one line, is what a table of sines says" {
    // Oracle: by hand. `(sin a + sin b / 2)^3` has 3/4 + 3/8 at the first tone, 3/32 + 3/4 at the second, a quarter of each cube at three times them, 3/8 at
    // `2a + b` and `2a - b`, 3/16 at `a + 2b` and `2b - a`, none of an even order; a phasor of `A sin` is `-jA`, and `sin a sin a sin b` has the minus sign at the sum.
    // Of three tones 1, 1.3 and 1.7 kHz the line at 2 kHz is `f3 + f2 - f1` alone, 6/4 of 1 1/2 1/4.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const two = (try answer(arena.allocator(), "cube\nv1 a 0 sin(0 1 1k)\nv2 b 0 sin(0 .5 1.3k)\nbout out 0 v=(v(a)+v(b))^3\nr1 out 0 1k\n.hb tones=1k 1.3k nharms=3 3 intmodmax=3\n")).results[0];
    try testing.expectEqualStrings("Harmonic Balance", two.plotname);
    // 0, both tones thrice, 2a +- b, a +- 2b, a +- b.
    try testing.expectEqual(13, two.npoints);
    for ([_][2]f64{ .{ 0, 0 }, .{ 300, 0 }, .{ 700, -0.375 }, .{ 1000, -1.125 }, .{ 1300, -0.84375 }, .{ 1600, -0.1875 }, .{ 2000, 0 }, .{ 2300, 0 }, .{ 2600, 0 }, .{ 3000, 0.25 }, .{ 3300, 0.375 }, .{ 3600, 0.1875 }, .{ 3900, 0.03125 } }) |line| {
        errdefer std.debug.print("{d} Hz\n", .{line[0]});
        try expectNear(.init(0, line[1]), try at(two, "v(out)", try rowOf(two, line[0])), 1e-12);
    }
    const three = (try answer(arena.allocator(), "cube\nv1 a 0 sin(0 1 1k)\nv2 b a sin(0 .5 1.3k)\nv3 c b sin(0 .25 1.7k)\nbout out 0 v=v(c)^3\nr1 out 0 1k\n.hb tones=1k 1.3k 1.7k nharms=3 3 3 intmodmax=3\n")).results[0];
    try expectNear(.init(0, -1.5 / 8.0), try at(three, "v(out)", try rowOf(three, 2000)), 1e-12);
    try expectNear(.init(0, -(0.75 + 1.5 * 0.25 + 1.5 * 0.0625)), try at(three, "v(out)", try rowOf(three, 1000)), 1e-12);
}

test "a .qpss gives the amplitudes of both signs, and a wave that is no sine is its harmonics" {
    // Oracle: by hand. `(sin a + sin b / 2)^2` has 5/8, 1/4 at `2a`, 1/16 at `2b` and 1/4 at the sum and the difference, on either side. A square wave from 0 to 1 V has `1 / (pi k)`
    // at each odd harmonic `k` of either side, its edges of a millionth of the period aside; an RC of one radian at its tone passes `1 / |1 + jk|` of that.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const square = (try answer(arena.allocator(), "square\nv1 a 0 sin(0 1 1000)\nv2 b 0 sin(0 .5 1414.213562373095)\nbout out 0 v=(v(a)+v(b))^2\nr1 out 0 1k\n.qpss 1000 1414.213562373095 2 2\n")).results[0];
    try testing.expectEqualStrings("Quasi-Periodic Steady State", square.plotname);
    try testing.expectEqual(25, square.npoints);
    for ([_][2]f64{ .{ 0, 0.625 }, .{ 2000, 0.25 }, .{ -2000, 0.25 }, .{ 2828.42712474619, 0.0625 }, .{ 414.213562373095, 0.25 }, .{ -2414.213562373095, 0.25 }, .{ 1000, 0 } }) |line| {
        try testing.expectApproxEqAbs(line[1], (try at(square, "v(out)", try rowOf(square, line[0]))).re, 1e-12);
    }
    // The first tone turns the fastest, as in ESpice.
    try testing.expectApproxEqAbs(-4828.42712474619, square.data[0], 1e-8);
    try testing.expectApproxEqAbs(-3828.42712474619, square.data[square.varnames.len], 1e-8);
    const pulsed = (try answer(arena.allocator(), "pulse\nv1 a 0 pulse(0 1 0 1p 1p 0.5u 1u)\nv2 b a sin(0 1 1.3meg)\nr1 b out 1k\nc1 out 0 159.15494309189535p\n.qpss 1meg 1.3meg 5 1\n")).results[0];
    for ([_]f64{ 1, 3, 5 }) |k| {
        try testing.expectApproxEqAbs(1 / (std.math.pi * k * @sqrt(1 + k * k)), (try at(pulsed, "v(out)", try rowOf(pulsed, k * 1e6))).re, 2e-5);
    }
    try testing.expectApproxEqAbs(0.5, (try at(pulsed, "v(out)", try rowOf(pulsed, 0))).re, 1e-4);
}

test "two tones in a diode have the lines of a settled transient, and those of one balance at the tone they share" {
    // Oracle: ngspice 45, `tran 2u 40m 25m 2u` at reltol=1e-7 and `fourier 100 v(2)` over the last 10 ms, the third order at 700 Hz and 1.6 kHz
    // (Scouren/Conformance-Suite, hb/two_tone_diode); and `.hb 100` of the program itself, whose samples are others.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const circuit = "diode\nv1 1 3 sin(0.5 0.02 1k)\nv2 3 0 sin(0 0.02 1.3k)\nr1 1 2 1k\nd1 2 0 dm\n.model dm d(is=1e-12)\n";
    const several = (try answer(arena.allocator(), circuit ++ ".hb tones=1k 1.3k nharms=7 7 intmodmax=7\n")).results[0];
    const shared = (try answer(arena.allocator(), circuit ++ ".hb 100 50\n")).results[0];
    for ([_][2]f64{ .{ 0, 0.454837 }, .{ 300, 0.000669116 }, .{ 700, 4.15122e-5 }, .{ 1000, 0.00747721 }, .{ 1300, 0.00747715 }, .{ 1600, 4.15111e-5 }, .{ 2300, 0.00066907 } }) |line| {
        errdefer std.debug.print("{d} Hz\n", .{line[0]});
        const got = try at(several, "v(2)", try rowOf(several, line[0]));
        try testing.expectApproxEqRel(line[1], got.magnitude(), 1e-4);
        try expectNear(try at(shared, "v(2)", try rowOf(shared, line[0])), got, 1e-4 * line[1]);
    }
}

test "a switched mixer has the products of a balance at the tone its two share, in any order of the tones, and one thread's bytes on three and sixteen" {
    // Oracle: `.hb` at 250 MHz, whose harmonics are all products of 1 and 1.25 GHz; and the bytes of one worker.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const given = ".param a=20m f=1.25g\n.save v(d) v(x)\n";
    const one = (try answer(arena.allocator(), mixer ++ given ++ ".hb tones=1g 1.25g nharms=24 4 intmodmax=28\n")).results[0];
    const turned = (try answer(arena.allocator(), mixer ++ given ++ ".hb tones=1.25g 1g nharms=4 24 intmodmax=28\n")).results[0];
    const shared = (try answer(arena.allocator(), mixer ++ given ++ ".hb 250meg 90\n")).results[0];
    for ([_]f64{ 0, 250e6, 500e6, 750e6, 1e9, 1.25e9, 1.5e9, 2e9, 2.25e9 }) |hertz| for ([_][]const u8{ "v(d)", "v(x)" }) |node| {
        errdefer std.debug.print("{s} at {d} Hz\n", .{ node, hertz });
        const want = try at(shared, node, try rowOf(shared, hertz));
        try expectNear(want, try at(one, node, try rowOf(one, hertz)), 1e-3 * want.magnitude() + 5e-6);
        try expectNear(want, try at(turned, node, try rowOf(turned, hertz)), 1e-3 * want.magnitude() + 5e-6);
    };
    for ([_]u32{ 3, 16 }) |workers| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const many = (try asks.answerBy(arena.allocator(), &notes, workers, mixer ++ given ++ ".hb tones=1g 1.25g nharms=24 4 intmodmax=28\n")).results[0];
        try testing.expectEqualSlices(u64, @ptrCast(one.data), @ptrCast(many.data));
    }
}

test "a box evaluates five phases of a weak tone of three harmonics, none in its first round, and has one factor for products near each other" {
    // Oracle: by hand. `2 16 + 1` phases of the first tone and `3 + 2` of the second a round, and five rounds are enough, of which the first stands on the slopes of the first tone alone.
    // The 116 products lie within 30 MHz of the 20 multiples of 1 GHz that they reach, 0 to 19, those at 0 a few MHz apart; from 10 GHz on two and more multiples share a factor.
    const text = mixer ++ ".param a=5m f=1.01g\n.save v(d)\n.hb tones=1g 1.01g nharms=16 3\n";
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
    defer pool.deinit(testing.allocator);
    var deck = try frontend.readText(testing.allocator, testing.io, &pool, &notes, "deck", text);
    defer deck.deinit();
    var job = try deck.build(testing.allocator, &pool, &notes, &asks.machine, .{});
    defer job.deinit();
    const steps = (try run.run(testing.allocator, arena.allocator(), testing.io, &pool, null, job.session)).steps[0];
    try testing.expectEqual(4 * 33 * 5, steps.evaluations);
    try testing.expect(steps.factors <= 20);
}

test "one tone written as several is the one, and a tone in parts or left to a small signal gives the rest" {
    // Oracle: the card's other spelling, to the bit; and by hand the cube of a sine of half the tone.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const circuit = "one\nv1 a 0 sin(0 1 1k)\nr1 a b 1k\nd1 b 0 d\n.model d d(is=1e-14)\n";
    const plain = (try answer(arena.allocator(), circuit ++ ".hb 1k 6\n")).results[0];
    for ([_][]const u8{ ".hb tones=1k nharms=6\n", ".hb nharms=6 tones=1k\n", ".hb tones=1k intmodmax=6\n", ".hb tones=1k 1.1k nharms=6 2 ss_tone=2\n" }) |card| {
        errdefer std.debug.print("{s}", .{card});
        const other = (try answer(arena.allocator(), try arena.allocator().print("{s}{s}", .{ circuit, card }))).results[0];
        try testing.expectEqualSlices(u64, @ptrCast(plain.data), @ptrCast(other.data));
    }
    const parted = (try answer(arena.allocator(), "parts\nv1 a 0 sin(0 1 500)\nbout out 0 v=v(a)^3\nr1 out 0 1k\n.hb tones=1k nharms=2 subharms=2\n")).results[0];
    try testing.expectEqual(5, parted.npoints);
    try expectNear(.init(0, -0.75), try at(parted, "v(out)", 1), 1e-9);
    try expectNear(.init(0, 0.25), try at(parted, "v(out)", 3), 1e-9);
    // Two steps of the lowest tone's half are one order: 500 + 1300 stands, 1500 + 1300 does not.
    const both = (try answer(arena.allocator(), "parts\nv1 a 0 sin(0 1 500)\nv2 b 0 sin(0 .5 1.3k)\nbout out 0 v=(v(a)+v(b))^2\nr1 out 0 1k\n.hb tones=1.3k 1k nharms=2 2 intmodmax=2 subharms=2\n")).results[0];
    try expectNear(.init(0.5, 0), try at(both, "v(out)", try rowOf(both, 800)), 1e-12);
    try testing.expectEqual(11, both.npoints);
}

test "a product that the phases still move is told by its frequency and the harmonics to take, and what is held is not" {
    // Oracle: that a diode under 0.3 V of a second tone has far more harmonics of it than two, and under 20 mV of it no more than eight that matter.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const circuit = "hard\nv1 1 3 sin(0.5 0.05 1k)\nv2 3 0 sin(0 {a} 1.3k)\nr1 1 2 1k\nd1 2 0 dm\n.model dm d(is=1e-12)\n.save v(2)\n";
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    _ = try asks.answerWith(arena.allocator(), &notes, circuit ++ ".param a=0.3\n.hb tones=1k 1.3k nharms=8 2\n");
    try testing.expectEqual(2, notes.rows.items.len);
    try testing.expect(std.mem.find(u8, notes.rows.items[1].text, "dB of the largest of their output are not all settled to 1%") != null);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "of v(2) is held to") != null);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "by 8 and 2 harmonics of the tones: take 16 and 4 where it matters") != null);
    var quiet: frontend.Notes = .init(testing.allocator);
    defer quiet.deinit();
    errdefer for (quiet.rows.items) |note| std.debug.print("{s}\n", .{note.text});
    _ = try asks.answerWith(arena.allocator(), &quiet, circuit ++ ".param a=0.02\n.hb tones=1k 1.3k nharms=10 8\n");
    try testing.expectEqual(0, quiet.rows.items.len);
    // Oracle: that a pulse of a fiftieth of the period has little in its first five harmonics.
    var narrow: frontend.Notes = .init(testing.allocator);
    defer narrow.deinit();
    _ = try asks.answerWith(arena.allocator(), &narrow, "narrow\nv1 a 0 pulse(0 1 0.03u 1n 1n 20n 1u)\nv2 b a sin(0 1 1.3meg)\nr1 b 0 1k\n.qpss 1meg 1.3meg 5 1\n");
    try testing.expectEqual(1, narrow.rows.items.len);
    try testing.expect(std.mem.startsWith(u8, narrow.rows.items[0].text, "'v1' has a pulse of"));
}

test "the third order of a weakly driven amplifier falls by three for each of the drive from 60 dB under the tones to 120, and what is told to be unsettled is under it" {
    // Oracle: by hand. At a tenth of the drive the product at `2 f1 - f2` is a hundredth as large beside the tone, but for the fifth order, which is as far under the third as that
    // is under the tone: what is off a step of 20 dB falls by ten with each.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const circuit = "amplifier\n.model n nmos level=1 vto=0.5 kp=200u lambda=0.05 cbd=5f cbs=5f cgso=1n cgdo=1n\nvdd v 0 1.8\nv1 g b sin(0.9 {a} 1g)\nv2 b 0 sin(0 {a} 1.01g)\nrd v d 2k\ncd d 0 20f\nm1 d g s 0 n w=5u l=1u\nrs s 0 500\n.save v(d)\n";
    var last: f64 = 0;
    for ([_]f64{ 50e-3, 5e-3 * @sqrt(10.0), 5e-3, 0.5e-3 * @sqrt(10.0) }, 0..) |drive, step| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer for (notes.rows.items) |note| std.debug.print("{s}\n", .{note.text});
        const result = (try asks.answerWith(arena.allocator(), &notes, try arena.allocator().print("{s}.param a={e}\n.hb tones=1g 1.01g nharms=5 5\n", .{ circuit, drive }))).results[0];
        const size = 20 * @log10((try at(result, "v(d)", try rowOf(result, 0.99e9))).magnitude() / (try at(result, "v(d)", try rowOf(result, 1e9))).magnitude());
        errdefer std.debug.print("{d} dB at {d} V\n", .{ size, drive });
        const before = "products under ";
        for (notes.rows.items) |note| {
            try testing.expect(std.mem.startsWith(u8, note.text, before));
            try testing.expect(try std.fmt.parseFloat(f64, note.text[before.len..std.mem.find(u8, note.text, " dB").?]) < size);
        }
        try testing.expectApproxEqAbs(-62 - 20 * @as(f64, @floatFromInt(step)), size, 0.5);
        if (step > 0) try testing.expectApproxEqAbs(-20, size - last, 0.5 * std.math.pow(f64, 0.1, @floatFromInt(step)));
        last = size;
    }
}

test "a multiplier under two tones turns a small signal into each tone's side bands, and folds a resistor's noise by them" {
    // Oracle: by hand. The gain is `cos w1 t + cos w2 t`: a half into the side bands of one harmonic of one tone, none elsewhere; an ampere into the node behind 1 kohm is 1,000 V there and half of that in
    // those bands. The noise of 1 kohm and 1 uF, `S(f) = 4kTR / (1 + (2 pi f RC)^2)`, comes from either side of either tone: a quarter of the sum of the four (Scouren/Conformance-Suite, hbnoise/multitone_multiplier).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const pumped = "multiplier\nvlo1 lo1 0 sin(0 1 1k 0 0 90)\nvlo2 lo2 0 sin(0 1 1.3k 0 0 90)\nbout out 0 v=v(rf)*(v(lo1)+v(lo2))\nr1 out 0 1k\nvin in 0 ac 1\nr2 in rf 1k\n";
    const about = (try answer(arena.allocator(), pumped ++ ".hb tones=1k 1.3k nharms=2 1\n.hbac lin 2 100 200\n")).results[1];
    try testing.expectEqualStrings("Harmonic Balance AC Analysis", about.plotname);
    for (0..2) |point| {
        try testing.expectApproxEqAbs(@as(f64, @floatFromInt(100 * (point + 1))), (try at(about, "frequency", point)).re, 1e-9);
        for ([_]struct { []const u8, f64 }{ .{ "v(out)_h[1,0]", 0.5 }, .{ "v(out)_h[-1,0]", 0.5 }, .{ "v(out)_h[0,1]", 0.5 }, .{ "v(out)_h[0,-1]", 0.5 }, .{ "v(out)_h[0,0]", 0 }, .{ "v(out)_h[2,0]", 0 }, .{ "v(out)_h[1,-1]", 0 }, .{ "v(rf)_h[0,0]", 1 } }) |line| {
            errdefer std.debug.print("{s}\n", .{line[0]});
            try expectNear(.init(line[1], 0), try at(about, line[0], point), 1e-9);
        }
    }
    const from = (try answer(arena.allocator(), pumped ++ ".hb tones=1k 1.3k nharms=2 1\n.hbxf v(out) lin 1 100 100\n")).results[1];
    try expectNear(.init(500, 0), try at(from, "pxf_h[1,0](rf)", 0), 1e-6);
    try expectNear(.init(0.5, 0), try at(from, "pxf_h[0,-1](vin#branch)", 0), 1e-9);
    try expectNear(.init(0, 0), try at(from, "pxf_h[0,0](rf)", 0), 1e-6);
    const noise = (try answer(arena.allocator(), pumped ++ "c1 rf 0 1u\n.hb tones=1k 1.3k nharms=1 1\n.hbnoise v(out) vin dec 3 10 100\n")).results[1];
    try testing.expectEqualStrings("Harmonic Balance Noise Analysis", noise.plotname);
    for ([_]f64{ 3.2722039585283256e-19, 3.2750800537532886e-19, 3.28846716252365e-19, 3.3514208403177653e-19 }, 0..) |density, point| {
        try testing.expectApproxEqRel(@sqrt(density), (try at(noise, "onoise_spectrum", point)).re, 1e-4);
    }
}

test "1/f noise comes up to the output from both sides of each tone, and what would come from zero is left out and told" {
    // Oracle: by hand. `kf I / f` of a diode's current into its `Vt / I`, and as in the multiplier above a quarter of it from each of `|f +- 1 kHz|` and `|f +- 1.3 kHz|`. At 1 kHz one of
    // the four lies at zero. Shot noise is a millionth of it there.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const deck = "falling\nvlo1 lo1 0 sin(0 1 1k 0 0 90)\nvlo2 lo2 0 sin(0 1 1.3k 0 0 90)\nbout out 0 v=v(rf)*(v(lo1)+v(lo2))\nr1 out 0 1k\nib 0 rf dc 1m\nd1 rf 0 falls\n.model falls d(is=1e-14 kf=1e-10)\n" ++
        ".hb tones=1k 1.3k nharms=2 1\n.hbnoise v(out) vlo1 lin 2 100 1000\n";
    const noise = (try asks.answerWith(arena.allocator(), &notes, deck)).results[1];
    const slope = 1.380649e-23 * 300.15 / 1.602176634e-19 / 1e-3;
    for ([_]f64{ 1.0 / 900.0 + 1.0 / 1100.0 + 1.0 / 1200.0 + 1.0 / 1400.0, 1.0 / 2000.0 + 1.0 / 300.0 + 1.0 / 2300.0 }, 0..) |sides, point| {
        try testing.expectApproxEqRel(@sqrt(1e-13 * sides / 4) * slope, (try at(noise, "onoise_spectrum", point)).re, 1e-4);
    }
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, "at 1000 Hz, a product of the tones, noise that falls as 1/f has no number"));
}

test "small signals and noise about two tones are those about the one they share" {
    // Oracle: `.hbac`, `.hbxf` and `.hbnoise` about 250 MHz of the same mixer under 1 and 1.25 GHz, whose side bands `k` are all `4 k1 + 5 k2`.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const given = ".param a=20m f=1.25g\n.save v(d) v(x)\n";
    const signal = "rs d s 10k\nvs s 0 0.9 ac 1\n";
    const one = (try answer(arena.allocator(), mixer ++ signal ++ given ++ ".hb tones=1g 1.25g nharms=24 4 intmodmax=3\n.hbac lin 1 30meg 30meg\n.hbnoise v(d) vs lin 1 30meg 30meg\n"));
    const shared = (try answer(arena.allocator(), mixer ++ signal ++ given ++ ".hb 250meg 90\n.hbac lin 1 30meg 30meg\n.hbnoise v(d) vs lin 1 30meg 30meg\n"));
    for ([_]struct { []const u8, []const u8 }{ .{ "v(d)_h[0,0]", "v(d)_h0" }, .{ "v(d)_h[1,0]", "v(d)_h4" }, .{ "v(d)_h[0,1]", "v(d)_h5" }, .{ "v(x)_h[-1,1]", "v(x)_h1" }, .{ "v(x)_h[0,0]", "v(x)_h0" } }) |names| {
        errdefer std.debug.print("{s}\n", .{names[0]});
        const want = try at(shared.results[1], names[1], 0);
        try expectNear(want, try at(one.results[1], names[0], 0), 1e-3 * (try at(shared.results[1], "v(d)_h0", 0)).magnitude());
    }
    try testing.expectApproxEqRel((try at(shared.results[2], "onoise_spectrum", 0)).re, (try at(one.results[2], "onoise_spectrum", 0)).re, 1e-3);
}

test "what such a card cannot mean is refused by what is wrong with it" {
    // Oracle: the sentence each has to have.
    const circuit = "refused\nv1 a 0 sin(0 1 1k)\nv2 b a sin(0 1 1.3k)\nr1 b 0 1k\n";
    for ([_][2][]const u8{
        .{ ".hb tones=1k 1.3k\n", "how many harmonics each tone has is missing" },
        .{ ".hb tones=1k 1.3k nharms=3\n", "one for each tone" },
        .{ ".hb tones=1k 1k nharms=3 3\n", "two tones of 1000 Hz are one" },
        .{ ".hb tones=1k 1.4k nharms=3 3\n", "'v2' moves with none of these tones" },
        .{ ".hb tones=1k 1.3k nharms=3 3 ss_tone=3\n", "it names one by its place" },
        .{ ".hb tones=1k 1.3k nharms=3 3 tres=1u\n", "'tres' on this card is not read" },
        .{ ".hb tones=1k -1.3k nharms=3 3\n", "above zero" },
        .{ ".option evaluate=cuda\n.qpss 1k 1.3k 2 2\n", "on the processor alone" },
        .{ ".qpss 1k\n", "two frequencies are missing" },
        .{ ".qpss 1k 1.3k 3 3 3\n", "what stands from here on this card is not read" },
    }) |row| {
        errdefer std.debug.print("{s}", .{row[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, asks.answerWith(arena.allocator(), &notes, try arena.allocator().print("{s}{s}", .{ circuit, row[0] })));
        errdefer for (notes.rows.items) |note| std.debug.print("{s}\n", .{note.text});
        try testing.expect(std.mem.find(u8, notes.rows.items[0].text, row[1]) != null);
    }
}
