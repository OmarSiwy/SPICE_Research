//! Suite: a netlist's cards for circuits that repeat, from the deck to the
//! answer: the periodic steady state in time (`.pss`) and by harmonics
//! (`.hb`), small signals and noise about it (`.pac`, `.hbac`, `.pnoise`,
//! `.hbnoise`), the noise of a transient (`.trannoise`), and what is refused
//! by name.
//! Cites: docs/DECISIONS.md P1 to P8 (the solvers, held by `tests/steady.zig`).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const frontend = @import("frontend");
const asks = @import("asked.zig");
const answerWith = asks.answerWith;
const at = asks.at;
const Complex = std.math.Complex(f64);

/// The sidebands on each side that `mixerVolts` works out.
const mixer_reach = 60;

const clipper =
    \\.model d d is=1e-14 cjo=10p
    \\v1 in 0 sin(0.1 1 1k) ac 1
    \\r1 in out 1k
    \\d1 out 0 d
    \\r2 out 0 10k
    \\c1 out 0 20n
    \\
;

// ---- private ----

/// Everything the deck `text` asks for, run on one worker; in `arena`.
fn answer(arena: Allocator, text: []const u8) !frontend.Simulated {
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    const told = try answerWith(arena, &notes, text);
    for (told.statuses, told.results) |status, result| if (status != .complete) {
        std.debug.print("{s}: {t}\n", .{ result.plotname, status });
        return error.NotComplete;
    };
    return told;
}

fn expectNear(want: Complex, got: Complex, tolerance: f64) !void {
    if (want.sub(got).magnitude() <= tolerance) return;
    std.debug.print("{e} {e}j, not {e} {e}j\n", .{ got.re, got.im, want.re, want.im });
    return error.TestExpectedApproxEqAbs;
}

/// A volt behind 1 kilohm, at the node of a conductance `g (1 + m cos wt)`, 1 pF and 1 kilohm into 0.2 pF: in each
/// sideband from -60 to 60. The conductance couples a sideband to its two neighbours by `g m / 2` and nothing else does,
/// so the currents at the node are one tridiagonal system.
fn mixerVolts(g: f64, m: f64, hertz: f64) [2 * mixer_reach + 1]Complex {
    var diagonal: [2 * mixer_reach + 1]Complex = undefined;
    var volts: [2 * mixer_reach + 1]Complex = @splat(.init(0, 0));
    volts[mixer_reach] = .init(1e-3, 0);
    const beside: Complex = .init(g * m / 2, 0);
    for (&diagonal, 0..) |*one, index| {
        const w = 2 * std.math.pi * (hertz + (@as(f64, @floatFromInt(index)) - mixer_reach) * 1e8);
        const behind: Complex = .init(0, w * 0.2e-12);
        one.* = Complex.init(1e-3 + g, w * 1e-12).add(behind.div(.init(1, w * 0.2e-9)));
    }
    for (1..volts.len) |row| {
        const share = beside.div(diagonal[row - 1]);
        diagonal[row] = diagonal[row].sub(share.mul(beside));
        volts[row] = volts[row].sub(share.mul(volts[row - 1]));
    }
    volts[volts.len - 1] = volts[volts.len - 1].div(diagonal[volts.len - 1]);
    for (1..volts.len) |up| {
        const row = volts.len - 1 - up;
        volts[row] = volts[row].sub(beside.mul(volts[row + 1])).div(diagonal[row]);
    }
    return volts;
}

/// The mean of `name` over the period of `length` that begins at `from` in `wave`, and its first harmonic's two parts, by 400 points.
fn meanAndFirst(wave: core.Result, name: []const u8, from: f64, length: f64) ![3]f64 {
    var sums: [3]f64 = @splat(0);
    for (0..400) |point| {
        const share = @as(f64, @floatFromInt(point)) / 400;
        const value = try asks.valueAt(wave, name, from + share * length);
        for (&sums, [_]f64{ 1, 2 * @cos(2 * std.math.pi * share), 2 * @sin(2 * std.math.pi * share) }) |*sum, weight| sum.* += weight * value / 400;
    }
    return sums;
}

// ---- tests ----

test "the steady state in time and by harmonics" {
    // Oracle: by hand, `v = A / sqrt(1 + x^2)` behind by `atan(x)`, `x = w R C`; a sine is `-j A` in the cosine's phase.
    // x is 200 pi: a transient would take some 500 periods to settle. The trapezoid of 256 steps shifts the wave by
    // (2 pi / 256)^2 / 12 of its size, 5e-5.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const x: f64 = 2 * std.math.pi * 1e3 * 100e3 * 1e-6;
    const size = 1.0 / @sqrt(1.0 + x * x);
    const in_time = try answer(arena.allocator(), "slow\nv1 in 0 sin(2 1 1k)\nr1 in out 100k\nc1 out 0 1u\n.pss 1k 256\n");
    try testing.expectEqualStrings("Periodic Steady State", in_time.results[0].plotname);
    try testing.expectEqual(257, in_time.results[0].npoints);
    for ([_]usize{ 0, 37, 128, 200, 256 }) |point| {
        const time = (try at(in_time.results[0], "time", point)).re;
        try testing.expectApproxEqAbs(1e-3 * @as(f64, @floatFromInt(point)) / 256, time, 1e-15);
        try expectNear(.init(2 + size * @sin(2 * std.math.pi * 1e3 * time - std.math.atan(x)), 0), try at(in_time.results[0], "v(out)", point), 1e-4 * size);
    }
    const by_harmonics = try answer(arena.allocator(), "slow\nv1 in 0 sin(2 1 1k)\nr1 in out 100k\nc1 out 0 1u\n.hb 1k 4\n");
    const table = by_harmonics.results[0];
    try testing.expectEqualStrings("Harmonic Balance", table.plotname);
    try testing.expectEqual(5, table.npoints);
    for (0..5) |harmonic| {
        try expectNear(.init(1e3 * @as(f64, @floatFromInt(harmonic)), 0), try at(table, "frequency", harmonic), 1e-9);
        const want: Complex = switch (harmonic) {
            0 => .init(2, 0),
            1 => .init(-x * size * size, -size * size),
            else => .init(0, 0),
        };
        try expectNear(want, try at(table, "v(out)", harmonic), 1e-9);
    }
}

test "a balance that goes round with the march behind the mean is begun again on the mean alone" {
    // Oracle: the same equations in more rounds, where the march arrives: 32 on this switch, that holds a sample on
    // 20 fF. In 20 it does not, and the mean alone does, in 11: before the way back such a deck had lost its answer (P18).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "sampler\n.model n nmos level=54 version=4.8 toxe=1.8e-9 vth0=0.35 u0=300\nvdd in 0 0.4\nvck ck 0 pulse(0 1.2 0 1n 1n 48n 100n)\n" ++
        "m1 in ck x 0 n w=2u l=0.1u\nc1 x 0 20f\ni1 x 0 200n\nr1 x 0 10meg\n.hb 10meg 8\n";
    const few = (try answer(arena.allocator(), deck ++ ".options itl1=20\n")).results[0];
    const more = (try answer(arena.allocator(), deck)).results[0];
    for (0..9) |harmonic| try expectNear(try at(more, "v(x)", harmonic), try at(few, "v(x)", harmonic), 1e-6);
}

test "a period has a source as it is once its delay is over" {
    // Oracle: by hand. A pulse high for half of its period has a mean of a half wherever it begins, and one that begins
    // a quarter later is behind by a quarter: its first harmonic, 2 / pi behind by 90 degrees, turns by -j. A sine
    // a quarter late is -cos. A wave by corners that ends within the period is run once in each.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "late\nv1 a 0 pulse(0 1 0 10u 10u 0.49m 1m)\nv2 b 0 pulse(0 1 0.75m 10u 10u 0.49m 1m)\nv3 c 0 sin(0 1 1k 0.25m)\nv4 d 0 pwl(0 0 0.5m 1 1m 0)\nr1 a 0 1k\nr2 b 0 1k\nr3 c 0 1k\nr4 d 0 1k\n";
    const table = (try answer(arena.allocator(), deck ++ ".hb 1k 48\n")).results[0];
    const early = try at(table, "v(a)", 1);
    const late = try at(table, "v(b)", 1);
    try expectNear(.init(0.5, 0), try at(table, "v(a)", 0), 2e-3);
    try expectNear(.init(0.5, 0), try at(table, "v(b)", 0), 2e-3);
    try expectNear(early.mul(.init(0, 1)), late, 5e-3);
    try expectNear(.init(0, 0), try at(table, "v(c)", 0), 1e-12);
    try expectNear(.init(-1, 0), try at(table, "v(c)", 1), 1e-12);
    try expectNear(.init(0.5, 0), try at(table, "v(d)", 0), 2e-3);
    const wave = (try answer(arena.allocator(), deck ++ ".pss 1k 100\n")).results[0];
    for ([_]f64{ 0, 0.1, 0.4, 0.6, 1 }, [_]f64{ 1, 1, 0, 0, 1 }) |share, high| try testing.expectApproxEqAbs(high, try asks.valueAt(wave, "v(b)", share * 1e-3), 1e-9);
}

test "the harmonics of a clipper are those of the transient it settles to" {
    // Oracle: the transient, another solver: its twentieth period, 1 us steps at reltol 1e-6, summed by `.four`.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "clip\n" ++ clipper ++ ".option reltol=1e-6\n.hb 1k 48\n.tran 1u 20m\n.four 1k v(out)\n");
    const balance = told.results[0];
    const four = told.results[2];
    for (0..8) |harmonic| {
        errdefer std.debug.print("harmonic {d}\n", .{harmonic});
        const bin = try at(balance, "v(out)", harmonic);
        const size = (try at(four, "magnitude", harmonic)).re;
        if (harmonic == 0) try expectNear(.init(size, 0), bin, 2e-5) else try testing.expectApproxEqAbs(size, bin.magnitude(), 2e-5);
    }
}

test "a period beside a node that only capacitors hold" {
    // Oracle: by hand. What is drawn from a clipped sine by 2 fF against 1 fF has two thirds of its volts at every instant, for both began without
    // charge: in every harmonic, the mean among them. The clipper feels the two in series, two thirds of a femtofarad, and a gate without a charge not at all.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "afloat\n.model d d is=1e-14\nvin in 0 sin(0.6 0.3 20meg)\nr1 in o 1k\nd1 o 0 d\n.option reltol=1e-6\n";
    const alone = (try answer(arena.allocator(), deck ++ "c0 o 0 0.66666666666666667f\n.hb 20meg 16\n")).results[0];
    const beside = (try answer(arena.allocator(), deck ++ "c1 o g 2f\nc2 g 0 1f\n.model n nmos level=1 vto=0.3\nm1 in g 0 0 n\n.hb 20meg 16\n")).results[0];
    for (0..17) |harmonic| {
        errdefer std.debug.print("harmonic {d}\n", .{harmonic});
        const clipped = try at(beside, "v(o)", harmonic);
        try expectNear(try at(alone, "v(o)", harmonic), clipped, 1e-6);
        try expectNear(clipped.mul(.init(2.0 / 3.0, 0)), try at(beside, "v(g)", harmonic), 1e-9);
    }
}

test "a period by harmonics of a channel that fills late, whatever points its card leaves out" {
    // Oracle: the same period in time, another solver. PSP has room for nine points along its channel, and a card uses 1, 2, 3, 5 or all.
    if (!@hasField(device.Kind, "psp103_nqs") or !@hasField(device.Kind, "psp104_nqs")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ "pspnqs103va", "pspnqs104va" }) |model| for ([_]u32{ 1, 3, 9 }) |points| {
        errdefer std.debug.print("{s} of {d} points\n", .{ model, points });
        const deck = try arena.allocator().print("late\n.model p {s} type=1 swnqs={d}\nvdd v 0 1.2\nvg g 0 sin(0.6 0.2 100meg)\nrl v d 2k\nn1 d g 0 0 p w=2u l=1u\n", .{ model, points });
        const balance = (try answer(arena.allocator(), try arena.allocator().print("{s}.hb 100meg 8\n", .{deck}))).results[0];
        const orbit = (try answer(arena.allocator(), try arena.allocator().print("{s}.pss 100meg 512\n", .{deck}))).results[0];
        for (0..3) |harmonic| {
            var sum: Complex = .init(0, 0);
            for (0..512) |step| {
                const angle = -2 * std.math.pi * @as(f64, @floatFromInt(harmonic * step)) / 512;
                sum = sum.add(Complex.init(@cos(angle), @sin(angle)).mul(try at(orbit, "v(d)", step)));
            }
            try expectNear(sum.mul(.init(@as(f64, if (harmonic == 0) 1 else 2) / 512, 0)), try at(balance, "v(d)", harmonic), 2e-5);
        }
    };
}

test "a period in time of a transistor whose gate sums its charge along the run, beside one whose does not" {
    // Oracle: the transient, whose path is the same sum: its thirtieth period by 400 steps, its mean and its first harmonic. The stage has
    // long settled then; `.hb`, whose samples are no path, is refused by name.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const mos = "m1 d g 0 0 m w=10u l=1u";
    const Case = struct { kind: []const u8, card: []const u8, element: []const u8, bias: f64, swing: f64, supply: f64, load: []const u8 };
    for ([_]Case{
        .{ .kind = "mos1", .card = "nmos level=1 vto=0.7 kp=100u tox=20n cgso=0.2n cgdo=0.2n", .element = mos, .bias = 1.5, .swing = 1.2, .supply = 5, .load = "20k" },
        .{ .kind = "mos2", .card = "nmos level=2 vto=0.7 kp=100u tox=20n cgso=0.2n cgdo=0.2n", .element = mos, .bias = 1.5, .swing = 1.2, .supply = 5, .load = "20k" },
        .{ .kind = "mos3", .card = "nmos level=3 vto=0.7 kp=100u tox=20n cgso=0.2n cgdo=0.2n", .element = mos, .bias = 1.5, .swing = 1.2, .supply = 5, .load = "20k" },
        .{ .kind = "mos6", .card = "nmos level=6 vto=0.7 kc=5e-5 nc=1 tox=20n cgso=0.2n cgdo=0.2n", .element = mos, .bias = 1.5, .swing = 1.2, .supply = 5, .load = "20k" },
        .{ .kind = "mos9", .card = "nmos level=9 vto=0.7 kp=100u tox=20n cgso=0.2n cgdo=0.2n", .element = mos, .bias = 1.5, .swing = 1.2, .supply = 5, .load = "20k" },
        .{ .kind = "mes", .card = "nmf vto=-1.5 beta=1m cgs=1p cgd=0.5p", .element = "z1 d g 0 m", .bias = -0.8, .swing = 0.6, .supply = 3, .load = "1k" },
        .{ .kind = "mesa", .card = "nmf level=2", .element = "z1 d g 0 m l=1u w=20u", .bias = -0.3, .swing = 0.5, .supply = 3, .load = "1k" },
        .{ .kind = "hfet1", .card = "nhfet level=5", .element = "z1 d g 0 m l=1u w=20u", .bias = 0.3, .swing = 0.4, .supply = 2, .load = "1k" },
        .{ .kind = "hfet2", .card = "nhfet level=6", .element = "z1 d g 0 m l=1u w=20u", .bias = 0.3, .swing = 0.4, .supply = 2, .load = "1k" },
        .{ .kind = "jfet2", .card = "njf level=2 vto=-1.5 beta=1m cgs=1p cgd=0.5p", .element = "j1 d g 0 m", .bias = -0.8, .swing = 0.6, .supply = 3, .load = "1k" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case.kind});
        if (std.meta.stringToEnum(device.Kind, case.kind) == null) continue; // `-Dmodels=all` has it
        const stage = try arena.allocator().print("stage\n.model m {s}\nvdd v 0 {d}\nv1 a 0 sin({d} {d} 10meg)\nr0 a g 5k\n{s}\nr1 v d {s}\nc1 d 0 0.1p\n", .{ case.card, case.supply, case.bias, case.swing, case.element, case.load });
        const orbit = (try answer(arena.allocator(), try arena.allocator().print("{s}.pss 10meg 256\n", .{stage}))).results[0];
        const run = (try answer(arena.allocator(), try arena.allocator().print("{s}.options reltol=1e-5\n.tran 0.25n 3u 2.9u 0.25n\n", .{stage}))).results[0];
        const want = try meanAndFirst(run, "v(d)", 2.9e-6, 1e-7);
        for (want, try meanAndFirst(orbit, "v(d)", 0, 1e-7)) |due, got| try testing.expectApproxEqAbs(due, got, 2e-3 * std.math.hypot(want[1], want[2]));
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answerWith(arena.allocator(), &notes, try arena.allocator().print("{s}.hb 10meg 8\n", .{stage}));
        try testing.expectEqual(.failed, told.statuses[0]);
    }
}

test "few harmonics asked are few printed, not a rough solution" {
    // Oracle: the same rectifier asked for a hundred. Its diode conducts in short pulses, which eight cannot draw.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "pulses\n.model d d is=1e-14\nv1 in 0 sin(0 2 1k)\nd1 in out d\nr1 out 0 10k\nc1 out 0 10u\n.option reltol=1e-6\n.hb 1k ";
    const few = (try answer(arena.allocator(), deck ++ "4\n")).results[0];
    const many = (try answer(arena.allocator(), deck ++ "100\n")).results[0];
    try testing.expectEqual(5, few.npoints);
    for (0..5) |harmonic| try expectNear(try at(many, "v(out)", harmonic), try at(few, "v(out)", harmonic), 1e-6);
}

test "a small signal about a period comes out at its sidebands" {
    // Oracle: harmonic balance with 100 uV at a quarter of the tone put in beside it: with the quarter as the
    // fundamental, its harmonics 1, 5 and 3 are the signal, the sum and the difference, the last turned round. A soft
    // knee, for what 96 harmonics leave out of such a wave is large beside 100 uV if the wave is sharp.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const rest = "\n.model d d is=1e-9 n=2 cjo=10p\nr1 in out 1k\nd1 out 0 d\nr2 out 0 10k\nc1 out 0 20n\n.option reltol=1e-9 vntol=1e-15 abstol=1e-18\n";
    const small = 1e-4;
    const about = try answer(arena.allocator(), "about\nv1 in 0 sin(0.5 0.4 1k) ac 1" ++ rest ++ ".hb 1k 24\n.hbac lin 1 250 250\n");
    try testing.expectEqualStrings("Harmonic Balance AC Analysis", about.results[1].plotname);
    const both = (try answer(arena.allocator(), "beside\nv2 mid 0 sin(0 100u 250 0 0 90)\nv1 in mid sin(0.5 0.4 1k)" ++ rest ++ ".hb 250 96\n")).results[0];
    for ([_][]const u8{ "v(out)_h0", "v(out)_h1", "v(out)_h-1" }, [_]usize{ 1, 5, 3 }) |name, harmonic| {
        errdefer std.debug.print("{s}\n", .{name});
        const bin = try at(both, "v(out)", harmonic);
        const want: Complex = .init(bin.re / small, if (harmonic == 3) -bin.im / small else bin.im / small);
        try testing.expect(want.magnitude() > 0.1);
        try expectNear(want, try at(about.results[1], name, 0), 1e-6);
    }
}

test "a mixer's gains and its noise are those by hand at the options a deck has" {
    // Oracle: by hand, `mixerVolts`. The matrix is its own transpose, so the volts the source makes at the node in each
    // sideband are also what an ampere there makes of the output, and the noise is the sum over them of both resistors'.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][2]f64{ .{ 1e-3, 0.9 }, .{ 1e-2, 0.99 }, .{ 1e-5, 0.5 } }) |conductance| {
        errdefer std.debug.print("g {e}\n", .{conductance[0]});
        const deck = "mixer\nvck ck 0 sin(0 1 100meg 0 0 90)\nvs s 0 0 ac 1\nrs s p 1k\nc1 p 0 1p\nb1 p 0 i={e}*v(p)*(1+{d}*v(ck))\nrq p q 1k\nc2 q 0 0.2p\n{s}";
        for ([_][]const u8{ ".pac 100meg dec 1 1meg 1g\n.pnoise v(p) vs lin 1 1meg 1meg 100meg\n", ".hb 100meg 16\n.hbac dec 1 1meg 1g\n.hbnoise v(p) vs lin 1 1meg 1meg\n" }) |cards| {
            const told = try answer(arena.allocator(), try arena.allocator().print(deck, .{ conductance[0], conductance[1], cards }));
            const gains, const noise = told.results[told.results.len - 2 ..][0..2].*;
            try testing.expectEqual(4, gains.npoints);
            for (0..gains.npoints) |point| {
                const hertz = (try at(gains, "frequency", point)).re;
                const volts = mixerVolts(conductance[0], conductance[1], hertz);
                for ([_][]const u8{ "v(p)_h-3", "v(p)_h-2", "v(p)_h-1", "v(p)_h0", "v(p)_h1", "v(p)_h2", "v(p)_h3" }, mixer_reach - 3..) |name, row| {
                    errdefer std.debug.print("{s} at {e} Hz: {s}", .{ name, hertz, cards });
                    try expectNear(volts[row], try at(gains, name, point), @max(1e-6 * volts[row].magnitude(), 1e-13));
                }
            }
            var density: f64 = 0;
            for (mixerVolts(conductance[0], conductance[1], 1e6), 0..) |volts, index| {
                const ohms = 1e3 * volts.magnitude();
                const w = 2 * std.math.pi * (1e6 + (@as(f64, @floatFromInt(index)) - mixer_reach) * 1e8);
                const behind: Complex = .init(0, w * 0.2e-12);
                const reached = ohms * behind.div(.init(1, w * 0.2e-9)).magnitude();
                density += 4 * 1.380649e-23 * 300.15 * (ohms * ohms / 1e3 + reached * reached * 1e3);
            }
            try testing.expectApproxEqRel(@sqrt(density), (try at(noise, "onoise_spectrum", 0)).re, 1e-6);
        }
    }
}

test "a noise and a small signal take the harmonics their answers need, and are otherwise as they were" {
    // Oracle: by hand. Nothing here has a memory, so at each moment the node is that of a divider: 1 kilohm against the
    // switch, `r(t)` in parallel. The noise is the root of the mean of `4 k T / R r(t)^2` and the sideband the harmonic of
    // `r(t) / R`, both over 400,001 moments. The switch at 400 turns within a thousandth of the period.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const switched = "switch\nvl lo 0 sin(0 1 1meg)\nvs s 0 0 ac 1\nrs s p 1k\nb1 p 0 i=v(p)*1m*(1+tanh({d}*v(lo)))\n";
    for ([_]f64{ 20, 400 }, [_]?[]const u8{ null, "solved with 64 harmonics" }) |sharpness, said| {
        errdefer std.debug.print("tanh({d} v)\n", .{sharpness});
        var square: f64 = 0;
        var first: f64 = 0;
        const moments = 400_001;
        for (0..moments) |moment| {
            const wave = @sin(2 * std.math.pi * @as(f64, @floatFromInt(moment)) / moments);
            const ohms = 1 / (1e-3 + 1e-3 * (1 + std.math.tanh(sharpness * wave)));
            square += ohms * ohms / moments;
            first += ohms / 1e3 * wave / moments;
        }
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const deck = try arena.allocator().print(switched, .{sharpness});
        const told = try answerWith(arena.allocator(), &notes, try arena.allocator().print("{s}.pnoise v(p) vs lin 1 1k 1k 1meg\n.pac 1meg lin 1 1k 1k\n", .{deck}));
        for (told.statuses) |status| try testing.expectEqual(.complete, status);
        try testing.expectApproxEqRel(@sqrt(4 * 1.380649e-23 * 300.15 / 1e3 * square), (try at(told.results[0], "onoise_spectrum", 0)).re, 1e-3);
        try testing.expectApproxEqAbs(@abs(first), (try at(told.results[1], "v(p)_h1", 0)).magnitude(), 1e-3);
        if (said) |words| {
            // The sidebands move by less than a thousandth from 32 to 64, the noise by 1.1.
            try testing.expectEqual(1, notes.rows.items.len);
            try testing.expectEqual(6, notes.rows.items[0].line);
            try testing.expect(std.mem.find(u8, notes.rows.items[0].text, words) != null);
        } else {
            // 32 are enough, and it is what it is where they are typed.
            try testing.expectEqual(0, notes.rows.items.len);
            const typed = try answer(arena.allocator(), try arena.allocator().print("{s}.hb 1meg 32\n.hbnoise v(p) vs lin 1 1k 1k\n", .{deck}));
            try testing.expectEqualSlices(f64, typed.results[1].data, told.results[0].data);
        }
    }
}

test "the harmonics are asked at both ends of a sweep, and of a typed number as of the program's own" {
    // Oracle: the program itself with typed numbers, by `.hbac` at one frequency. The hold's sidebands move by 1e-4 from 16 to 32
    // harmonics at 9 kHz, the middle of its sweep, and at 900 kHz, its end, by 1e-2 and by 3e-3 to 64. The faster one's still
    // move by 6e-3 there from 64 to 100. What is said where more of them find no period is in `accident.py`, for such a solve takes a minute to fail.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const hold = "hold\nvl lo 0 sin(0 1 1meg)\niin 0 in 0 ac 1\nr1 in 0 1k\nb1 in h i='v(in,h)*5m*(1+tanh(60*(v(lo)-0.5)))'\nc1 h 0 20p\nr2 h 0 10meg\n";
    const fast = "fast\nvl lo 0 sin(0 1 1meg)\niin 0 in 0 ac 1\nr1 in 0 1k\nb1 in h i='v(in,h)*5m*(1+tanh(400*(v(lo)-0.5)))'\nc1 h 0 2p\nr2 h 0 10meg\n";
    for ([_][3][]const u8{
        .{ hold, ".hb 1meg 32\n.hbac dec 1 9 900k\n", "with 64 harmonics in place of 32 a sideband of v(h) moves by about" },
        .{ fast, ".hb 1meg 100\n.hbac lin 1 900k 900k\n", "the most there are, a sideband of v(h) may be off by about" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[1]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, case[0..2]));
        for (told.statuses) |status| try testing.expectEqual(.complete, status);
        for (notes.rows.items) |note| {
            if (std.mem.find(u8, note.text, case[2]) != null) break;
        } else return error.NotTold;
    }
}

test "about a period that is not kept its own word is said, and none about more harmonics" {
    // Oracle: the two checks each by itself. The faster hold's period is off by 3.4% of its swing with 16 harmonics, and its sidebands move besides; the
    // slower one's is kept with 16, and its sidebands move. One card must not send its reader to a '.pss' and to more harmonics both.
    const hold = "hold\nvl lo 0 sin(0 1 1meg)\niin 0 in dc 1u ac 1\nr1 in 0 1k\nb1 in h i='v(in,h)*5m*(1+tanh({d}*(v(lo)-0.5)))'\nc1 h 0 2p\nr2 h 0 100k\n.hb 1meg 16\n.hbac lin 1 900k 900k\n";
    for ([_]f64{ 400, 60 }, [_]usize{ 2, 0 }) |sharpness, due| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer for (notes.rows.items) |note| std.debug.print("  {s}\n", .{note.text});
        _ = try answerWith(arena.allocator(), &notes, try arena.allocator().print(hold, .{sharpness}));
        var of_period: usize = 0;
        for (notes.rows.items) |note| of_period += @intFromBool(std.mem.find(u8, note.text, "in time") != null);
        try testing.expectEqual(due, of_period);
        try testing.expectEqual(@max(due, 1), notes.rows.items.len);
    }
}

test "a band of noise between the tried frequencies is told by the source that fills it" {
    // Oracle: the program itself with 100 harmonics: at 31.6 kHz, where a tank passes what the hold folds down, the noise with 32 is 3.3e-2
    // off, and at 1 Hz, 1 kHz and 316 kHz, which are tried, under 1e-3: there a slow noise and a quiet resistor are nearly all of it.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "band\nvl lo 0 sin(0 1 1meg)\niin 0 in 0 ac 1\nr1 in 0 1k\nb1 in h i='v(in,h)*5m*(1+tanh(400*(v(lo)-0.5)))'\nc1 h 0 2p\nr2 h 0 10meg\n" ++
        "g1 0 y h 0 1m\nr3 y 0 1k\nl1 y 0 530.5u\nc3 y 0 53.05n\nr4 s 0 1meg\nc4 s 0 1n\nr5 w 0 1k\ng2 0 o s 0 1\ng3 0 o y 0 1\ng4 0 o w 0 0.25\nr6 o 0 1\n.hb 1meg 32\n";
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try answerWith(arena.allocator(), &notes, deck ++ ".hbnoise v(o) iin dec 2 1 900k\n");
    for (told.statuses) |status| try testing.expectEqual(.complete, status);
    try testing.expectEqual(1, notes.rows.items.len);
    const text = notes.rows.items[0].text;
    try testing.expect(std.mem.startsWith(u8, text, "at 3.162e4 Hz the noise may be off by about "));
    const number = text["at 3.162e4 Hz the noise may be off by about ".len..];
    const by = try std.fmt.parseFloat(f64, number[0..std.mem.findScalar(u8, number, ' ').?]);
    try testing.expect(by > 3.3e-2 / 2.0 and by < 3.3e-2 * 2.0);
}

test "a typed number of harmonics is kept, and said to be too small where more move the answer" {
    // Oracle: the same card with as many as it asks for: the furthest sideband moves from one to the other by what was said of the largest.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "typed\nvl lo 0 sin(0 1 1meg)\nvs s 0 0 ac 1\nrs s p 1k\nb1 p 0 i=v(p)*1m*(1+tanh(400*v(lo)))\n.hb 1meg {d}\n.hbac lin 1 1k 1k\n";
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const few = try answerWith(arena.allocator(), &notes, try arena.allocator().print(deck, .{16}));
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "with 32 harmonics in place of 16") != null);
    const many = try answer(arena.allocator(), try arena.allocator().print(deck, .{32}));
    var furthest: f64 = 0;
    var largest: f64 = 0;
    for ([_][]const u8{ "v(p)_h0", "v(p)_h1", "v(p)_h2", "v(p)_h3" }) |name| {
        furthest = @max(furthest, (try at(few.results[1], name, 0)).sub(try at(many.results[1], name, 0)).magnitude());
        largest = @max(largest, (try at(many.results[1], name, 0)).magnitude());
    }
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, try arena.allocator().print("moves by about {e:.1} of the largest", .{furthest / largest})) != null);
}

test "a resistor's noise through a clocked pair is what a current across it does from every sideband" {
    // Oracle: the other way round. The noise is one transposed solve; here it is summed from forward ones, 4 k T / R times
    // the squared volts at the output from an ampere across the resistor at each sideband: those above by a sweep from
    // the output's own frequency in steps of the clock, those below by one from the clock less it, which come out at
    // minus the output's. Past the fourth they add 4e-4 of the whole. The tail is off for a part of the period: its conductances have no mean that says anything.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const pair = "pair\n.model n nmos level=1 vto=0.4 kp=300u lambda=0.1 cgso=0.3n cgdo=0.3n\nvdd vdd 0 1.5\nvs s1 0 0.75\nrs s1 ip 1k\nvb in 0 0.75\n" ++
        "vc ck 0 sin(0.7 0.5 100meg)\nm1 a ip t 0 n w=5u l=0.2u\nm2 b in t 0 n w=5u l=0.2u\nmt t ck 0 0 n w=4u l=0.2u\nr1 vdd a 3k\nr2 vdd b 5k\nc1 a 0 50f\nc2 b 0 20f\n.hb 100meg 12\n";
    const told = try answer(arena.allocator(), pair ++ "i1 s1 ip ac 1\n.hbac lin 5 1meg 401meg\n.hbac lin 4 99meg 399meg\n.hbnoise v(a) vs lin 1 1meg 1meg\n");
    const above, const below, const noise = .{ told.results[1], told.results[2], told.results[3] };
    var sum: f64 = 0;
    for (0..5) |k| {
        const name = if (k == 0) "v(a)_h0" else try arena.allocator().print("v(a)_h-{d}", .{k});
        const up = (try at(above, name, k)).magnitude();
        const down = if (k == 0) 0 else (try at(below, name, k - 1)).magnitude();
        sum += up * up + down * down;
    }
    try testing.expectApproxEqRel(@sqrt(4 * 1.380649e-23 * 300.15 / 1e3 * sum), (try at(noise, "onoise_rs", 0)).re, 1e-3);
}

test "a small signal about a period that is not solved ends there, and the reader says at which frequency" {
    // Oracle: by hand. The squares of 1e200 volts are past what a double holds, so no residual of theirs has a size: the
    // sweep ends before its first point. The tone and the noise beside it are none of that.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const deck = "past\nv1 a 0 sin(0 1 1k) ac 1e200\nr1 a b 1k\nc1 b 0 1n\n.hb 1k 4\n.hbac lin 2 250 500\n.hbnoise v(b) v1 lin 2 250 500\n";
    const told = try answerWith(arena.allocator(), &notes, deck);
    try testing.expectEqualSlices(@TypeOf(told.statuses[0]), &.{ .complete, .failed, .complete }, told.statuses);
    try testing.expectEqual(0, told.results[1].npoints);
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expectEqual(6, notes.rows.items[0].line);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "at 2.5e2 Hz") != null);
}

test "a ring finds its own period, in time and by harmonics" {
    // Oracle: a transient of the same ring at 1/500 of a period and reltol 1e-6, its tenth to twentieth rise through the
    // middle. The card's guess is a third too high on purpose. The two solvers have no code in common but the devices'.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ring = "ring\n.model n nmos level=1 vto=0.5 kp=200u lambda=0.05\n.model p pmos level=1 vto=-0.5 kp=80u lambda=0.05\nvdd vdd 0 1.8\n" ++
        ".subckt inv in out vdd\nmn out in 0 0 n w=2u l=1u\nmp out in vdd vdd p w=5u l=1u\ncl out 0 100f\n.ends\n" ++
        "x1 a b vdd inv\nx2 b c vdd inv\nx3 c a vdd inv\n.option reltol=1e-6 vntol=1e-9 abstol=1e-15\n";
    const waves = (try answer(arena.allocator(), ring ++ ".ic v(a)=1.8 v(b)=0 v(c)=0.9 v(vdd)=1.8\n.tran 5p 80n uic\n")).results[0];
    var rises: [21]f64 = undefined;
    var found: usize = 0;
    for (1..waves.npoints) |point| {
        const before = (try at(waves, "v(a)", point - 1)).re - 0.9;
        const after = (try at(waves, "v(a)", point)).re - 0.9;
        if (found == rises.len or !(before < 0 and after >= 0)) continue;
        const start = (try at(waves, "time", point - 1)).re;
        rises[found] = start - before / (after - before) * ((try at(waves, "time", point)).re - start);
        found += 1;
    }
    try testing.expectEqual(rises.len, found);
    const period = (rises[20] - rises[10]) / 10;
    const guess = try arena.allocator().print("{e}", .{1.33 / period});
    const in_time = (try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ ring, ".pss v(a) ", guess, " 1000\n" }))).results[0];
    try testing.expectApproxEqRel(period, (try at(in_time, "time", 1000)).re, 5e-5);
    // An `.ic` on one node, a supply that is not named with it, and one that leaves its node where it rests, half the supply here.
    for ([_][]const u8{ "0", "0.9" }) |volts| {
        errdefer std.debug.print("v(a) at {s} V\n", .{volts});
        const held = (try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ ring, ".ic v(a)=", volts, "\n.pss v(a) ", guess, " 1000\n" }))).results[0];
        try testing.expectApproxEqRel(period, (try at(held, "time", 1000)).re, 5e-5);
    }
    const by_harmonics = (try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ ring, ".hb v(a) ", guess, " 24\n" }))).results[0];
    try testing.expectApproxEqRel(1 / period, (try at(by_harmonics, "frequency", 1)).re, 5e-5);
    const said = (try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ ring, ".hb v(a) ", guess, " 24\n.save v(a)\n" }))).results[1];
    try testing.expectEqualStrings("Oscillation Frequency", said.plotname);
    try testing.expectApproxEqRel(period, (try at(said, "period", 0)).re, 5e-5);
    try testing.expectApproxEqRel(1 / period, (try at(said, "frequency", 0)).re, 5e-5);
}

test "a ring has the same period from a guess of a quarter of its frequency as from a near one" {
    // Oracle: the near guess. Eleven stages whose edges take a twentieth of a period: by steps made for the far guess, 16 in a period of the ring, it seemed some per
    // cent longer than it is, and the search that began there ended nowhere.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(arena.allocator(), "ring\n.model n nmos level=54 version=4.8 toxe=1.8e-9 vth0=0.35 u0=0.03 k1=0.5\n.model p pmos level=54 version=4.8 toxe=1.8e-9 vth0=-0.35 u0=0.01 k1=0.5\nvdd v 0 1\n.ic v(x0)=1\n");
    for (0..11) |stage| try text.print(arena.allocator(), "mp{0d} x{1d} x{0d} v v p w=2u l=0.1u\nmn{0d} x{1d} x{0d} 0 0 n w=1u l=0.1u\nc{0d} x{0d} 0 20f\n", .{ stage, (stage + 1) % 11 });
    var periods: [2]f64 = undefined;
    for (&periods, [_][]const u8{ "130meg", "32.675meg" }) |*period, guess| {
        errdefer std.debug.print("a guess of {s}\n", .{guess});
        period.* = (try at((try answer(arena.allocator(), try arena.allocator().print("{s}.pss v(x0) {s} 256\n", .{ text.items, guess }))).results[0], "time", 256)).re;
    }
    try testing.expectApproxEqRel(periods[0], periods[1], 1e-6);
}

test "a ring of nineteen stages has its period by three steps an edge, as by eight" {
    // Oracle: the finer steps, whose search needs no second start. The transient that measures a period takes 64 steps in each, which fall beside the edges of a long ring, 38 in
    // one period: measured by the card's own steps the coarser search arrives too. Three steps an edge are 2% of the period off.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ring = try asks.longRing(arena.allocator(), 19);
    var periods: [2]f64 = undefined;
    for (&periods, [_][]const u8{ "56", "300" }) |*period, steps| {
        errdefer std.debug.print("{s} steps\n", .{steps});
        const orbit = (try answer(arena.allocator(), try arena.allocator().print("{s}.pss v(x0) 50meg {s}\n", .{ ring, steps }))).results[0];
        period.* = (try at(orbit, "time", orbit.npoints - 1)).re;
    }
    try testing.expectApproxEqRel(periods[1], periods[0], 3e-2);
}

test "a tank that takes two hundred periods to grow up has its period" {
    // Oracle: closed form of van der Pol's tank, `i = -g1 v + g3 v^3` over a loss of `1/R`: it swings by `sqrt(4 (g1 - 1/R) / (3 g3))`, 1 V, at `1 / (2 pi sqrt(L C))`, 1 MHz,
    // and grows by `(g1 - 1/R) / 2 C`, a third of itself in ten periods. Pushed by 0.1 V it swings by 0.3 V after the forty that an oscillator is given.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const tank = "tank\nl1 t 0 25.330296u\nc1 t 0 1n\nr1 t 0 10k\nb1 t 0 i='-1.6e-4*v(t)+8e-5*v(t)*v(t)*v(t)'\n";
    const balance = (try answer(arena.allocator(), tank ++ ".hb v(t) 1meg 7\n")).results[0];
    try testing.expectApproxEqRel(@as(f64, 1e6), (try at(balance, "frequency", 1)).re, 1e-4);
    try testing.expectApproxEqRel(@as(f64, 1), (try at(balance, "v(t)", 1)).magnitude(), 1e-3);
    const orbit = (try answer(arena.allocator(), tank ++ ".pss v(t) 1meg 512\n")).results[0];
    try testing.expectApproxEqRel(@as(f64, 1e-6), (try at(orbit, "time", 512)).re, 1e-4);
}

test "about a circuit that does not bend, small signals and noise are those of rest" {
    // Oracle: `.ac` and `.noise` of the same deck. The tone is there and changes nothing.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "straight\nv1 in 0 sin(0 1 1k) ac 2 30\nr1 in out 1k\nr2 out 0 3k\nc1 out 0 1u\n" ++
        ".ac dec 2 10 1k\n.pac 1k dec 2 10 1k 2\n.noise v(out) v1 dec 2 10 1k\n.pnoise v(out) v1 dec 2 10 1k 1k 3\n.save v(out) onoise_spectrum\n");
    const ac, const pac, const noise, const pnoise = .{ told.results[0], told.results[1], told.results[2], told.results[told.results.len - 1] };
    try testing.expectEqualStrings("Periodic AC Analysis", pac.plotname);
    try testing.expectEqualStrings("Periodic Noise Analysis", pnoise.plotname);
    // The frequency and one output at five sidebands.
    try testing.expectEqual(6, pac.varnames.len);
    try testing.expectEqual(5, pac.npoints);
    for (0..5) |point| {
        try expectNear(try at(ac, "frequency", point), try at(pac, "frequency", point), 1e-6);
        try expectNear(try at(ac, "v(out)", point), try at(pac, "v(out)_h0", point), 1e-9);
        try expectNear(.init(0, 0), try at(pac, "v(out)_h1", point), 1e-9);
        const density = (try at(noise, "onoise_spectrum", point)).re;
        try expectNear(.init(density, 0), try at(pnoise, "onoise_spectrum", point), 1e-6 * density);
    }
}

test "the parts of a noise are in its own unit, and each element has its whole" {
    // Oracle: ngspice 47 on this deck, which has them so: a diode's `rs` and `id` and both, two resistors, the output.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const spectrum = (try answer(arena.allocator(), "parts\n.model d d is=1e-14 rs=100\nv1 in 0 0.8 ac 1\nr1 in a 1k\nd1 a out d\nr2 out 0 500\n.option reltol=1e-9 abstol=1e-18 vntol=1e-12\n.noise v(out) v1 lin 1 1k 1k 1\n")).results[0];
    var squares: f64 = 0;
    for ([_][]const u8{ "onoise_d1_rs", "onoise_d1_id" }) |name| squares += (try at(spectrum, name, 0)).squaredMagnitude();
    const diode = (try at(spectrum, "onoise_d1", 0)).re;
    try testing.expectApproxEqRel(@sqrt(squares), diode, 1e-12);
    const whole = std.math.hypot(std.math.hypot(diode, (try at(spectrum, "onoise_r1", 0)).re), (try at(spectrum, "onoise_r2", 0)).re);
    try testing.expectApproxEqRel((try at(spectrum, "onoise_spectrum", 0)).re, whole, 1e-9);
    for ([_][]const u8{ "onoise_d1_rs", "onoise_d1_id", "onoise_d1", "onoise_r1_thermal", "onoise_r1", "onoise_r2" }, [_]f64{ 3.5602201144075604e-10, 3.6320147527603007e-10, 5.085931421804726e-10, 1.1258404533073134e-9, 1.1258404533073134e-9, 2.0828049981626e-9 }) |name, want| {
        errdefer std.debug.print("{s}\n", .{name});
        try testing.expectApproxEqRel(want, (try at(spectrum, name, 0)).re, 2e-6);
    }
}

test "the noises inside a device have the names ngspice gives them, and no name holds what ends one in a file" {
    // Oracle: ngspice 47 on these decks, by name; a kind without numbers here is asked for its names' letters alone. VBIC's `rbp` has
    // another place there, and another noise (DECISIONS M24).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Case = struct { kind: []const u8, card: []const u8, model: []const u8, want: []const u8 = "" };
    for ([_]Case{
        .{
            .kind = "bsim4va",
            .card = "m1 x b 0 0 n w=2u l=0.2u nrd=1 nrs=1",
            .model = "nmos(level=14 version=4.8.2 rgatemod=1 rbodymod=1 igcmod=1 igbmod=1 rsh=5 rbps=20 rbpd=30 rbpb=40 rbsb=60 rbdb=70)",
            .want = "onoise.m1.rd=1.77604508e-11 onoise.m1.rs=3.73967475e-10 onoise.m1.rg=8.15381852e-11 onoise.m1.rbps=2.12689427e-11 onoise.m1.rbpd=2.08392233e-11 onoise.m1.rbpb=6.01576545e-11 onoise.m1.rbsb=3.68388894e-11 onoise.m1.rbdb=3.18324384e-11 onoise.m1.id=4.38193011e-09 onoise.m1.1overf=2.03121482e-06 onoise.m1.igs=3.83046485e-18 onoise.m1.igd=1.08296985e-17 onoise.m1.igb=1.14732389e-18 onoise.m1=2.03121958e-06",
        },
        .{
            .kind = "vbic13_4t",
            .card = "q1 x b 0 0 n",
            .model = "npn(level=4 is=1e-16 ibei=1e-18 iben=1e-16 rcx=8 rci=20 rbx=10 rbi=30 re=1 rbp=12 rs=5 kfn=1e-14 isp=1e-18)",
            .want = "onoise_q1_1overfbe=3.69109116e-09 onoise_q1_1overfbep=2.18280900e-12 onoise_q1_ib=6.60731428e-10 onoise_q1_ibep=3.90738251e-13 onoise_q1_ic=1.09278221e-08 onoise_q1_iccp=7.34162755e-20 onoise_q1_rb=5.91669834e-09 onoise_q1_rbi=1.02480221e-08 onoise_q1_rc=1.35706265e-18 onoise_q1_rci=9.10481643e-19 onoise_q1_re=1.87102430e-09 onoise_q1_rs=2.87889441e-19",
        },
        .{
            .kind = "jfet",
            .card = "j1 x 0 0 n",
            .model = "njf(vto=-2 beta=1m kf=1e-17 rd=5 rs=5)",
            .want = "onoise_j1_id=6.04915325e-10 onoise_j1_1overf=7.79457996e-10 onoise_j1_rd=2.19866617e-10 onoise_j1_rs=2.61692692e-10 onoise_j1=1.04417513e-09",
        },
        .{ .kind = "diode", .card = "d1 x 0 n", .model = "d(is=1e-14 rs=5 kf=1e-14)" },
        .{ .kind = "mos1", .card = "m1 x b 0 0 n w=2u l=1u nrd=1 nrs=1", .model = "nmos(level=1 vto=0.4 kf=1e-26 rsh=20)" },
        .{ .kind = "bsim3", .card = "m1 x b 0 0 n w=2u l=1u nrd=1 nrs=1", .model = "nmos(level=8 version=3.3.0 rsh=20)" },
        .{ .kind = "psp103", .card = "m1 x b 0 0 n w=2u l=1u", .model = "nmos(level=1040)" },
        .{ .kind = "gummel_poon", .card = "q1 x b 0 0 n", .model = "npn(is=1e-15 rb=10 re=1 rc=5)" },
        .{ .kind = "mextram", .card = "q1 x b 0 0 n", .model = "npn(level=6)" },
        .{ .kind = "hicumL2_va", .card = "q1 x b 0 0 n", .model = "npn(level=8 c10=2e-30 qp0=2e-14 t0=5e-12)" },
        .{ .kind = "vdmos", .card = "m1 x b 0 n", .model = "vdmos(nchan vto=0.4 kp=0.1 rd=1 rs=1 rg=5)" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case.kind});
        if (std.meta.stringToEnum(device.Kind, case.kind) == null) continue; // `-Dmodels=all` has it
        const told = try answer(arena.allocator(), try std.fmt.allocPrint(arena.allocator(), "names\nv1 c 0 1.5\nv2 b 0 dc 0.75 ac 1\nr1 c x 1k\n{s}\n.model n {s}\n.noise v(x) v2 dec 1 1k 10k 1\n", .{ case.card, case.model }));
        for (told.results[0].varnames, 0..) |name, column| {
            errdefer std.debug.print("'{s}'\n", .{name});
            try testing.expectEqual(null, std.mem.findAny(u8, name, " \t,=()"));
            for (told.results[0].varnames[0..column]) |other| try testing.expect(!std.mem.eql(u8, name, other));
        }
        var wanted = std.mem.tokenizeScalar(u8, case.want, ' ');
        while (wanted.next()) |pair| {
            errdefer std.debug.print("{s}\n", .{pair});
            const name, const value = std.mem.cutScalar(u8, pair, '=').?;
            try testing.expectApproxEqRel(try std.fmt.parseFloat(f64, value), (try at(told.results[0], name, 0)).re, 1e-4);
        }
    }
}

test "a transient without a step and a noise in time without a bound say why they have no answer" {
    // Oracle: by hand. Noise of every frequency reaches a node that no capacitance holds, so its variance is k T / C with C = 0;
    // and a source that is its own control says `v(a) = v(a)`, which no step solves.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, u32, []const u8 }{
        .{ "bare\nr1 a 0 1k\n.tran 1n 10n\n.trannoise v(a) points=2\n", 4, "5e-9 s" },
        .{ "itself\ne1 a 0 a 0 1\n.tran 1n 10n uic\n", 3, "first step" },
    }) |case| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answerWith(arena.allocator(), &notes, case[0]);
        try testing.expectEqual(.failed, told.statuses[told.statuses.len - 1]);
        for (notes.rows.items) |note| {
            if (note.line == case[1] and std.mem.find(u8, note.text, case[2]) != null) break;
        } else return error.NotNamed;
    }
}

test "the noise of a transient at its moments, and what it leaves out is told" {
    // Oracle: by hand. A resistor charges its capacitor with noise from none: (k T / C) (1 - exp(-2 t / R C)).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "rc\nr1 out 0 1k\nc1 out 0 1p\n.tran 5p 3n\n.trannoise v(out) points=3\n.trannoise v(out) time=0.5n\n");
    for ([_]core.Result{ told.results[1], told.results[1], told.results[1], told.results[2] }, [_]usize{ 0, 1, 2, 0 }, [_]f64{ 1e-9, 2e-9, 3e-9, 0.5e-9 }) |result, point, time| {
        try testing.expectApproxEqRel(time, (try at(result, "time", point)).re, 1e-9);
        const want = @sqrt(1.380649e-23 * 300.15 / 1e-12 * -std.math.expm1(-2 * time / 1e-9));
        try testing.expectApproxEqRel(want, (try at(result, "onoise", point)).re, 1e-3);
    }
    // Three thirds of 20 ns are one rounding more than 20 ns, where the transient has no point.
    try testing.expectEqual(3, (try answer(arena.allocator(), "end\nr1 out 0 1k\nc1 out 0 1p\n.tran 10p 20n\n.trannoise v(out) points=3\n")).results[1].npoints);
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    _ = try answerWith(arena.allocator(), &notes, "told\n.model n nmos level=1 vto=0.5 kp=200u kf=1e-24\nv1 g 0 sin(1 0.1 1meg)\nvd d 0 1\nr1 d o 1k\nm1 o g 0 0 n w=1u l=1u\nc1 o 0 1p\n.pnoise v(o) v1 lin 1 1k 1k 1meg\n");
    for (notes.rows.items) |note| {
        if (std.mem.find(u8, note.text, "flicker") != null or std.mem.find(u8, note.text, "1overf") != null) break;
    } else {
        for (notes.rows.items) |note| std.debug.print("said: {s}\n", .{note.text});
        return error.NotTold;
    }
}

test "a period that its own transient does not keep is told where it was asked for and where it is used, and one it keeps is not" {
    // Oracle: by hand. 1 fF and 1 gigohm take 1 nA to 1 - exp(-1/2) = 0.393 V in the half period that a conductance is off, and 1 mS empties them within
    // a thousandth of the other: a mean of 0.107 V, where eight harmonics have 0.49. The divider beside it is right by any number of them. A pulse of
    // 5 ns in a microsecond stands between 65 samples, and between 130: its mean is 0.004 V and no sample has it. A square wave of half a period
    // is high at 33 samples of 65, 0.508 V for 0.500; the filter behind it, slow by ten periods, keeps its wrong start and cannot tell. A sine of 65 times the tone stands
    // at every sample, a mean of 1 V in a swing of 2. A square wave of twice the tone has no first harmonic, and on 65 samples its 33rd, of 4 / 33 pi, stands in
    // the first's place, 1.9% of the swing: a run on the same 65 would have it too. A conductance that falls in its middle, behind 1.1 kohm, balances at three
    // voltages over a part of its drive and jumps between two of them, in 40 ps on 40 fF: no step of a run finds the way over the jump, which is said; a run whose
    // steps begin at the wave that was found passes it as kept (DECISIONS P24).
    const held = "held\ni1 0 x 1n\nr1 x 0 1g\nc1 x 0 1f\nb1 x 0 i='v(x)*1m*max(0,v(lo))'\nvl lo 0 sin(0 1 1meg) ac 1\n";
    // A deck, how many cards say that the period is not kept, and what is said.
    const cases = [_]struct { []const u8, usize, []const []const u8 }{
        .{ held ++ ".hb 1meg 8\n.hbac lin 1 1k 1k\n", 2, &.{ "v(x) is off by", "ask for a '.pss' of 1024 steps", "this is about a period that is not kept" } },
        .{ "short\nv1 a 0 pulse(0 1 100n 1n 1n 3n 1u)\nr1 a b 1k\nr2 b 0 1k\n.hb 1meg 8\n", 1, &.{"is off by"} },
        .{ "filter\nv1 a 0 pulse(0 1 100n 1n 1n 499n 1u)\nr1 a b 10k\nc1 b 0 1n\n.hb 1meg 8\n", 1, &.{"v(a) is off by"} },
        .{ "aliased\nv1 a 0 sin(0 1 65meg 0 0 90)\nr1 a 0 1k\n.hb 1meg 8\n", 1, &.{ "is off by 50.0%", "'v1' has 65000000 Hz, 65 times the card's" } },
        .{ "above all\nv1 a 0 sin(0 1 256meg 0 0 90)\nr1 a 0 1k\n.hb 1meg 100\n", 0, &.{"Ask for 4096 steps of a '.pss' or more"} },
        .{ "missed\nv1 a 0 pulse(0 1 100n 0.1n 0.1n 0.5n 1u)\nr1 a b 1k\nd1 b 0 dm\n.model dm d is=1e-14\n.hb 1meg 8\n", 0, &.{"'v1' has a pulse of 6.0e-10 s that falls between the 65 points of the period this is solved at: they see 0% of its swing. Ask for 7693 steps of a '.pss' or more"} },
        .{ "missed by steps\nv1 a 0 pulse(0 1 102.5n 0.1n 0.1n 3n 1u)\nr1 a 0 1k\n.pss 1meg 128\n", 0, &.{"between the 128 points"} },
        .{ "a short gap\nv1 a 0 pulse(1 0 101.5n 0.5n 0.5n 3n 1u)\nr1 a 0 1k\n.hb 1meg 32\n", 1, &.{ "falls between the 129 points", "Ask for 81 harmonics or more" } },
        .{ "sawtooth\nv1 a 0 pulse(0 1 3n 998n 1n 0 1u)\nr1 a 0 1k\n.pss 1meg 65\n", 0, &.{} },
        .{ "corners\nv1 a 0 pwl(0 0 101.5n 0 102n 1 105n 1 105.5n 0 1u 0)\nr1 a 0 1k\n.pss 1meg 128\n", 0, &.{"'v1' has corners that fall between the 128 points"} },
        .{ "folded\nv1 a 0 sin(0 1 2meg)\nr1 a 0 1k\nb1 0 x i='1m*tanh(1000*v(a))'\nr2 x 0 1k\nc1 x 0 1p\n.hb 1meg 8\n", 1, &.{"is off by 1."} },
        .{ "two states\nv1 a 0 sin(0.5477 2.307 1.822e5 0 0 338)\nr1 a x 1.115k\nb1 x 0 i='-1m*v(x)+1m*v(x)*v(x)*v(x)'\nc1 x 0 40f\n.hb 1.822e5 32\n", 1, &.{"a step of that run is not solved"} },
        .{ "slow\nv1 a 0 sin(0 1 32meg 0 0 90)\nr1 a 0 1k\n.hb 1meg 8\n", 0, &.{} },
        .{ "linear\nv1 a 0 sin(0 1 1meg)\nr1 a b 10\nl1 b c 1u\nc1 c 0 25.33n\n.hb 1meg 8\n", 0, &.{} },
        .{ "kept\nv1 a 0 sin(1 1 1meg) ac 1\nr1 a b 1k\nc1 b 0 100p\nd1 b 0 dm\n.model dm d is=1e-14\n.hb 1meg 8\n.hbac lin 1 1k 1k\n", 0, &.{} },
    };
    for (cases) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer for (notes.rows.items) |note| std.debug.print("  {s}\n", .{note.text});
        const told = try answerWith(arena.allocator(), &notes, case[0]);
        for (told.statuses) |status| try testing.expect(status == .complete);
        var said: usize = 0;
        for (notes.rows.items) |note| said += @intFromBool(std.mem.find(u8, note.text, "in time") != null);
        try testing.expectEqual(case[1], said);
        for (case[2]) |due| for (notes.rows.items) |note| {
            if (std.mem.find(u8, note.text, due) != null) break;
        } else return error.NotTold;
    }
}

test "each of four oscillator cards of one deck is the one it is alone" {
    // Oracle: the same card in a deck of its own, bit for bit.
    const tank = "tank\nl1 x 0 1u\nc1 x 0 1n\nb1 x 0 i='-4m*v(x)+1m*v(x)*v(x)*v(x)'\n.ic v(x)=0.5\n";
    const cards = [_][]const u8{ ".hb v(x) 5meg 8\n", ".hb v(x) 5meg 16\n", ".hb v(x) 5meg 24\n", ".hb v(x) 5meg 40\n" };
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const together = try answerWith(arena.allocator(), &notes, tank ++ cards[0] ++ cards[1] ++ cards[2] ++ cards[3]);
    var seen: usize = 0;
    for (together.results, together.statuses) |result, status| if (std.mem.eql(u8, result.plotname, "Harmonic Balance")) {
        const alone = try answerWith(arena.allocator(), &notes, switch (seen) {
            inline 0...cards.len - 1 => |card| tank ++ cards[card],
            else => return error.TooMany,
        });
        try testing.expect(status == .complete);
        for (alone.results) |own| if (std.mem.eql(u8, own.plotname, result.plotname)) {
            try testing.expectEqualSlices(f64, own.data, result.data);
            seen += 1;
        };
    };
    try testing.expectEqual(cards.len, seen);
}

test "a balance without an end is told, with how many harmonics to ask for, and what stands on the period says so" {
    // Oracle: by hand: a load that takes 1 mA at the most is driven with 2, and what is left over goes into a femtofarad: 1e5 V and more, where the
    // load has no slope. The lines are counted by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try answerWith(arena.allocator(), &notes, "full\ni1 0 x sin(0 2m 1meg) ac 1\nb1 x 0 i='1m*tanh(v(x))'\nr1 x 0 1g\nc1 x 0 1f\n.hb 1meg 16\n.hbac lin 1 1k 1k\n.hbnoise v(x) i1 lin 1 1k 1k\n");
    for (told.statuses) |status| try testing.expect(status != .complete);
    for ([_][]const u8{ "ask for 32", "'.hb' this stands on", "'.hb' this stands on" }, 6..) |words, line| {
        errdefer std.debug.print("line {d}: {s}\n", .{ line, words });
        for (notes.rows.items) |note| {
            if (note.line == line and std.mem.find(u8, note.text, words) != null) break;
        } else return error.NotTold;
    }
}

test "a balance that goes round has its period by letting the sources in by parts" {
    // Oracle: the period in time, another solver. Four diodes in a ring switch at 10 MHz; the inverter's edges take 2% of its period.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const decks = [_]struct { []const u8, []const u8, []const u8, f64 }{
        .{ "ring\n.model d d is=1e-12 n=1.05 rs=0.2 cjo=20p tt=5n\nvlo l 0 sin(0 1 10meg)\nrs l l1 50\nvrf r 0 sin(0 0.1 20meg)\nrr r r1 50\nd1 l1 a d\nd2 a r1 d\nd3 b l1 d\nd4 r1 b d\nra a 0 200\nrb b 0 200\nca a 0 10p\n", "10meg", "v(a)", 2e-3 },
        .{ "inverter\n.model n nmos level=1 vto=0.4 kp=300u\n.model p pmos level=1 vto=-0.4 kp=120u\nvdd vdd 0 1.8\nv1 a 0 pulse(0 1.8 0 20p 20p 480p 1n)\nmn b a 0 0 n w=2u l=0.2u\nmp b a vdd vdd p w=5u l=0.2u\nc1 b 0 1f\n", "1g", "v(b)", 2e-2 },
    };
    for (decks) |row| {
        const deck, const tone, const node, const tolerance = row;
        errdefer std.debug.print("{s}", .{deck});
        const length = (try answer(arena.allocator(), try arena.allocator().print("{s}.pss {s} 1024\n", .{ deck, tone }))).results[0];
        const balance = (try answer(arena.allocator(), try arena.allocator().print("{s}.hb {s} 16\n", .{ deck, tone }))).results[0];
        const want = try meanAndFirst(length, node, 0, (try at(length, "time", length.npoints - 1)).re);
        try expectNear(.init(want[0], 0), try at(balance, node, 0), tolerance);
        try expectNear(.init(want[1], -want[2]), try at(balance, node, 1), tolerance);
    }
}

test "a converter has its period in time, from a cold start and with edges that Newton takes long over" {
    // Oracle: the settled transients of the same decks (reltol 1e-4 and 1,000 steps a period after 400 periods, 200 after 6,000), and by hand what every period
    // has: no mean volt on a coil. A step of each wants more iterations than a transient's would be given. The buck is sent to 3.6 V behind a supply of 1.8
    // by its first move, and has no step with an end from there; the charge pump finds none before it has run by itself.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const buck = "buck\n.model n nmos level=54 version=4.8 toxe=1.8e-9 vth0=0.35 u0=0.03 k1=0.5\nvin in 0 1.8\nvg g 0 pulse(0 3 0 5n 5n 400n 1u)\nm1 in g sw 0 n w=2000u l=0.2u\nd1 0 sw d\n.model d d is=1e-9 rs=0.05 cjo=10p\nl1 sw out 2u\nc1 out 0 1u\nr1 out 0 5\n.pss 1meg 1024\n";
    const pump = "pump\n.model d d is=1e-12 n=1.05 rs=0.2 cjo=0.1p\nvd v 0 3\nva a 0 pulse(0 3 0 5n 5n 490n 1u)\nvb b 0 pulse(3 0 0 5n 5n 490n 1u)\nd0 v x1 d\nd1 x1 x2 d\nd2 x2 out d\nc1 x1 a 1n\nc2 x2 b 1n\nco out 0 10n\nro out 0 100k\n.pss 1meg 256\n";
    for ([_][]const u8{ buck, pump }, [_]f64{ 0.5235, 7.4207 }, [_]f64{ 1e-3, 1e-3 }) |deck, want, tolerance| {
        errdefer std.debug.print("{s}", .{deck});
        const orbit = (try answer(arena.allocator(), deck)).results[0];
        try testing.expectApproxEqAbs(want, (try meanAndFirst(orbit, "v(out)", 0, 1e-6))[0], tolerance);
        if (deck.ptr == buck.ptr) try testing.expectApproxEqAbs(want, (try meanAndFirst(orbit, "v(sw)", 0, 1e-6))[0], 5e-3);
    }
}

test "a node between two capacitors has a period in time, where they divide the source" {
    // Oracle: by hand: half of the source, and no more at any time, for nothing else ever gave it a charge.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const orbit = (try answer(arena.allocator(), "divider\nv1 a 0 sin(0 1 1meg)\nc1 a x 1p\nc2 x 0 1p\n.pss 1meg 256\n")).results[0];
    for (0..257) |step| try testing.expectApproxEqAbs((try at(orbit, "v(a)", step)).re / 2, (try at(orbit, "v(x)", step)).re, 1e-9);
}

test "a hundred harmonics are solved for, and one more is refused in the card's own number" {
    // Oracle: by hand, 401 samples of a period and four for each harmonic asked for.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const room = "room\nv1 a 0 sin(0 1 1k) ac 1\nr1 a b 1k\nc1 b 0 100n\n";
    const most = try answer(arena.allocator(), room ++ ".hb 1k 100\n");
    try testing.expectEqual(101, most.results[0].npoints);
    for ([_][]const u8{ ".hb 1k 101\n", ".hbac lin 1 1k 1k 1k 101\n" }) |card| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, answerWith(arena.allocator(), &notes, try arena.allocator().print("{s}{s}", .{ room, card })));
        try testing.expectEqualStrings("101 harmonics: 1 to 100", notes.rows.items[0].text);
    }
}

test "two shooting cards of one deck take each its own steps" {
    // Oracle: the counts on the cards, and the same card alone, to the bit.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "steps\nv1 a 0 sin(0 1 1k)\nr1 a b 1k\nc1 b 0 100n\n";
    const both = try answer(arena.allocator(), deck ++ ".pss 1k 50\n.pss 1k 80\n.pss 1k 50\n");
    for (both.results, [_]usize{ 51, 81, 51 }) |result, points| try testing.expectEqual(points, result.npoints);
    const alone = try answer(arena.allocator(), deck ++ ".pss 1k 80\n");
    try testing.expectEqualSlices(f64, alone.results[0].data, both.results[1].data);
}

test "what reaches an output from each node and source, by hand, and which columns a name keeps" {
    // Oracle: by hand. At the corner of 1 kilohm and 1 uF an ampere into the output makes 1000 / (1 + j) volts, one into the input's node nothing,
    // for a source holds it, and a volt more in that source 1 / (1 + j). Nothing bends, so no other sideband hears any.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "rc\nvin in 0 ac 1 sin(0 1 1k)\nr1 in out 1k\nc1 out 0 1u\n";
    const corner = " lin 1 159.1549430918953 159.1549430918953";
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try answerWith(arena.allocator(), &notes, deck ++ ".pxf 1k" ++ corner ++ "\n.hb 1k 2\n.hbxf v(out)" ++ corner ++ "\n.pxf i(vin) 1k" ++ corner ++ "\n");
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "it is v(out)") != null);
    try testing.expectEqualStrings("Periodic Transfer Function Analysis", told.results[0].plotname);
    try testing.expectEqualStrings("Harmonic Balance Transfer Function Analysis", told.results[2].plotname);
    for ([_]core.Result{ told.results[0], told.results[2] }) |result| {
        try expectNear(.init(500, -500), try at(result, "pxf_h0(out)", 0), 1e-8);
        try expectNear(.init(0, 0), try at(result, "pxf_h0(in)", 0), 1e-9);
        try expectNear(.init(0.5, -0.5), try at(result, "pxf_h0(vin#branch)", 0), 1e-11);
        for ([_][]const u8{ "pxf_h-2(out)", "pxf_h-1(out)", "pxf_h1(vin#branch)", "pxf_h2(out)" }) |name| try expectNear(.init(0, 0), try at(result, name, 0), 1e-9);
    }
    // Into the source's own current: an ampere at the output drives 1 / (1 + j) of it back through the source.
    try expectNear(.init(0.5, -0.5), try at(told.results[3], "pxf_h0(out)", 0), 1e-11);
    // An inner node of a subcircuit comes behind them all and is none of the deck's own.
    const called = try answerWith(arena.allocator(), &notes, deck ++ "x1 out 0 s\n.subckt s p q\nr1 p m 1meg\nr2 m q 1meg\n.ends\n.pxf 1k" ++ corner ++ "\n");
    try testing.expectApproxEqRel(500 * @sqrt(2.0), (try at(called.results[0], "pxf_h0(out)", 0)).magnitude(), 1e-3);
    const kept = (try answer(arena.allocator(), deck ++ ".pxf v(out) 1k" ++ corner ++ "\n.save v(out) i(vin)\n")).results[0];
    // The frequency, and seven sidebands from two places.
    try testing.expectEqual(1 + 2 * 7, kept.varnames.len);
    for ([_][]const u8{ "frequency", "pxf_h-3(out)", "pxf_h3(vin#branch)" }) |name| _ = try at(kept, name, 0);
}

test "each transfer of a mixer is what a small signal there alone makes of its output" {
    // Oracle: the other way round, `.hbac` with one source at a time at the frequency the transfer comes from. From below it is the one from the clock less
    // the output's frequency, which comes out at minus that, so its conjugate. The same period, and 1e-9 of the largest: both solves end at 1e-12.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const mixer = "mixer\n.model d d is=1e-14 cjo=2p tt=10p\nvlo lo 0 sin(0.3 0.6 100meg)\nvs s 0 0{s}\nrs s x 1k\nd1 lo x d\nd2 x out d\nrl out 0 2k\ncl out 0 3p\n{s}.hb 100meg 24\n";
    const into = (try answer(arena.allocator(), try arena.allocator().print(mixer ++ ".hbxf v(out) lin 1 7meg 7meg\n", .{ "", "" }))).results[1];
    for ([_][3][]const u8{
        .{ "x", "", "ix 0 x ac 1\n" }, .{ "out", "", "ix 0 out ac 1\n" }, .{ "vs#branch", " ac 1", "" },
    }) |case| {
        const alone = try answer(arena.allocator(), try arena.allocator().print(mixer ++ ".hbac lin 3 7meg 207meg\n.hbac lin 2 93meg 193meg\n", .{ case[1], case[2] }));
        var made: [5]Complex = undefined;
        var largest: f64 = 0;
        for (&made, 0..) |*volts, band| {
            const k = @as(i32, @intCast(band)) - 2;
            const name = try arena.allocator().print("v(out)_h{d}", .{-@as(i32, @intCast(@abs(k)))});
            volts.* = if (k >= 0) try at(alone.results[1], name, @intCast(k)) else (try at(alone.results[2], name, @intCast(-k - 1))).conjugate();
            largest = @max(largest, volts.magnitude());
        }
        for (made, 0..) |volts, band| {
            const name = try arena.allocator().print("pxf_h{d}({s})", .{ @as(i32, @intCast(band)) - 2, case[0] });
            errdefer std.debug.print("{s}\n", .{name});
            // A mixer: no sideband of these is small.
            try testing.expect(volts.magnitude() > 1e-3 * largest);
            try expectNear(volts, try at(into, name, 0), 1e-9 * largest);
        }
    }
}

test "the noise of a pumped diode at a moment is that of its current then" {
    // Oracle: by hand. Shot noise 2 q I through the diode's own V_t / I: 2 q V_t^2 / I(t), at every frequency far below its picofarad's;
    // halfway, where the current changes fastest, that is felt by 2e-4. The moments of a sweep are those of cards of their own, and a period on is the same.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const pumped = "pumped\n.options tnom=25 temp=25\ni1 0 d sin(1m 0.5m 1meg)\nd1 d 0 dm\n.model dm d is=1e-14 cjo=1p\n.pss 1meg 100\n";
    const swept = try answer(arena.allocator(), pumped ++ ".ptdnoise v(d) time=lin 3 250n 750n tdelta=1n dec 1 1k 100k\n");
    const typed = try answer(arena.allocator(), pumped ++ ".ptdnoise v(d) time=250n dec 1 1k 100k\n.ptdnoise v(d) time=0.5u dec 1 1k 100k\n.ptdnoise v(d) time=750n dec 1 1k 100k\n.ptdnoise v(d) time=1.75u lin 1 1k 1k\n");
    try testing.expectEqual(4, swept.results.len);
    try testing.expect(std.mem.startsWith(u8, swept.results[1].plotname, "Periodic Time-Dependent Noise Analysis (time=2.5"));
    const thermal = 1.380649e-23 * 298.15 / 1.602176634e-19;
    for (swept.results[1..], typed.results[1..4], [_]f64{ 1.5e-3, 1e-3, 0.5e-3 }) |one, alone, amperes| {
        try testing.expectEqual(3, one.npoints);
        for (0..3) |point| {
            const density = (try at(one, "ptdnoise_density", point)).re;
            try testing.expectApproxEqRel(2 * 1.602176634e-19 * thermal * thermal / amperes, density, 5e-4);
            try testing.expectApproxEqRel(density, (try at(alone, "ptdnoise_density", point)).re, 1e-9);
        }
    }
    try testing.expectApproxEqRel((try at(typed.results[3], "ptdnoise_density", 0)).re, (try at(typed.results[4], "ptdnoise_density", 0)).re, 1e-9);
}

test "the noise behind a clocked switch is kT/C on its capacitor at every moment" {
    // Oracle: by hand. A conductance with the noise that belongs to it, 4 k T g, leaves k T / C on a capacitor, whatever it does in time: the
    // integral of the density over the frequency, by trapezoids in its logarithm, flat below the first. The switch goes from a millisiemens to 15 pS;
    // as a formula makes no noise, its own is that of 1 kilohm beside it times the root of its share.
    // The trapezoids are 4e-4 off in this sweep, and under 1e-7 in one of four times the points.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "sampler\nvc ck 0 sin(0 1 50meg)\nr1 n 0 1k\nc1 h 0 1p\nb1 h 0 i='1m*exp(9*(v(ck)-1))*v(h)-1m*exp(4.5*(v(ck)-1))*v(n)'\n" ++
        ".pss 50meg 200\n.ptdnoise v(h) time=lin 2 10n 15n dec 20 1meg 1t\n");
    for (told.results[1..]) |one| {
        var sum: f64 = 0;
        var before: [2]f64 = undefined;
        for (0..one.npoints) |point| {
            const hertz, const density = .{ (try at(one, "frequency", point)).re, (try at(one, "ptdnoise_density", point)).re };
            sum += if (point == 0) hertz * density else (hertz * density + before[0] * before[1]) / 2 * @log(hertz / before[0]);
            before = .{ hertz, density };
        }
        errdefer std.debug.print("{s}: {e}\n", .{ one.plotname, sum });
        try testing.expectApproxEqRel(1.380649e-23 * 300.15 / 1e-12, sum, 1e-3);
    }
}

test "a period in time, one by harmonics and what stands on a period are in one deck what each is alone" {
    // Oracle: the same card in a deck of its own, bit for bit, on one worker and on four.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const cards = [_][]const u8{ ".pss 1k 64\n", ".hb 1k 3\n", ".hbac dec 2 10 100\n", ".pnoise v(out) v1 lin 1 100 100 1k\n", ".pss 1k 50\n", ".pac 1k lin 1 100 100\n" };
    for ([_]u32{ 1, 4 }) |workers| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const together = try asks.answerBy(arena.allocator(), &notes, workers, "clipper\n" ++ clipper ++ cards[0] ++ cards[1] ++ cards[2] ++ cards[3] ++ cards[4] ++ cards[5]);
        try testing.expectEqual(cards.len, together.results.len);
        inline for (cards, 0..) |card, at_card| {
            const deck = if (at_card == 2) cards[1] ++ card else card;
            const alone = try answer(arena.allocator(), "clipper\n" ++ clipper ++ deck);
            const own = alone.results[alone.results.len - 1];
            try testing.expectEqual(.complete, together.statuses[at_card]);
            try testing.expectEqualStrings(own.plotname, together.results[at_card].plotname);
            try testing.expectEqualSlices(f64, own.data, together.results[at_card].data);
        }
    }
}

test "what waits for an operating point that is not found says so, whatever it is" {
    // Oracle: by hand. With the clock at zero the node hangs on a conductance of zero, so there is no point; a quarter of
    // a turn on there is one, and everything runs.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "waiting\ni1 0 x 1n\nc1 x 0 1p\nb1 x 0 i='v(x)*1m*max(0,v(lo))'\nvl lo 0 {s} ac 1\n{s}\n";
    for ([_][]const u8{ ".hb 1meg 32", ".pss 1meg", ".tran 1n 10n", ".ac dec 1 1 10", ".pac 1meg lin 1 1k 1k", ".op" }) |card| {
        errdefer std.debug.print("{s}\n", .{card});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answerWith(arena.allocator(), &notes, try arena.allocator().print(deck, .{ "sin(0 1 1meg)", card }));
        try testing.expectEqual(@as(@TypeOf(told.statuses[0]), if (std.mem.eql(u8, card, ".op")) .failed else .cancelled), told.statuses[0]);
        for (notes.rows.items) |note| {
            // The nanoampere has nowhere to go while the node hangs on nothing.
            if (note.line == 6 and std.mem.find(u8, note.text, "no operating point was found") != null and std.mem.find(u8, note.text, "1.00e-9 A at x") != null) {
                // Only a transient can begin without one.
                try testing.expectEqual(std.mem.startsWith(u8, card, ".tran"), std.mem.find(u8, note.text, "uic") != null);
                break;
            }
        } else return error.NotTold;
        _ = try answer(arena.allocator(), try arena.allocator().print(deck, .{ "sin(0 1 1meg 0 0 90)", card }));
    }
}

test "what a circuit that repeats is not asked is refused by name" {
    // Oracle: by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const cases = [_][2][]const u8{
        .{ ".pss 0\n", "frequency" },
        .{ ".pss 1k 2\n", "points" },
        .{ ".hb tones=1k 1.3k nharms=3 3\n", "one tone" },
        .{ ".hb tones=1k nharms=3 subharms=2\n", "subharms" },
        .{ ".hbac dec 3 1 10\n", ".hb" },
        .{ "r2 b 0 1k\nc2 b 0 1n\n.pss v(b) 1k\n", "swing" },
        .{ ".op\n.trannoise v(a)\n", ".tran" },
        .{ "vx b 0 sin(0 1 1.5k)\nr2 b 0 1k\n.hb 1k\n", "vx" },
        .{ ".ptdnoise v(a) time=1u lin 1 1k 1k\n", "'.pss'" },
        .{ ".pss 1k\n.ptdnoise v(a) lin 1 1k 1k\n", "'time=250n'" },
        .{ ".pss 1k\n.ptdnoise v(a) time=-1u lin 1 1k 1k\n", "zero or later" },
        .{ ".pss 1k\n.hb 2k\n.ptdnoise v(a) time=1u lin 1 1k 1k\n", "different tones" },
        .{ "r2 b 0 1k\nc2 b 0 1n\n.hb v(b) 1k\n.ptdnoise v(b) time=1u lin 1 1k 1k\n", "oscillator" },
        .{ "vx b 0 sin(0 1 1k 0 500)\nr2 b 0 1k\n.pss 1k\n", "vx" },
        .{ "vx b 0 exp(0 1 0.1m 0.1m 0.5m 0.1m)\nr2 b 0 1k\n.pss 1k\n", "vx" },
        .{ "ix 0 b pulse(0 1m 0 1u 1u 0.9m 2m)\nr2 b 0 1k\n.pnoise v(b) v1 lin 1 1k 1k 1k\n", "ix" },
        .{ "vx b 0 pwl(0 0 1.5m 1)\nr2 b 0 1k\n.pac 1k lin 1 1k 1k\n", "vx" },
        .{ "vx b 0 sin(0 1 1k)\nr2 b 0 1k\n.hb v(b) 1k\n", "vx" },
        .{ ".tran 1u 1m\n.trannoise v(a) seed=3\n", "seed" },
        .{ "r2 b 0 1k\nc2 b 0 1n\n.hb v(b) 1k\n.hbac dec 3 1 10\n", "oscillator" },
    };
    for (cases) |case| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectError(error.Refused, answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "refused\nv1 a 0 1 ac 1\nr1 a 0 1k\n", case[0] })));
        for (notes.rows.items) |note| {
            if (std.mem.find(u8, note.text, case[1]) != null) break;
        } else {
            for (notes.rows.items) |note| std.debug.print("said: {s}\n", .{note.text});
            return error.NotNamed;
        }
    }
}
