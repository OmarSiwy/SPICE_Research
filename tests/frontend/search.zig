//! Suite: searches, `sweep optimize=` on an analysis card: that the values found are the right ones, by every form of the
//! cards; that a goal holds on one side; that a point without an answer ends nothing; what is refused; and that the bytes
//! hang on no number of workers. A source whose value is a formula of the parameters makes a deck of any function.
//! Cites: docs/DECISIONS.md NL42; the 20 decks of the conformance suite's `netlist/optimize`, which `research/frontend/corpus.py` judges.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const frontend = @import("frontend");
const asks = @import("asked.zig");
const Code = frontend.Code;

const Fit = @typeInfo(@FieldType(frontend.Simulated, "fits")).pointer.child;

// ---- private ----

/// The searches of the deck `text`, in `arena`; nothing may be said.
fn fitsOf(arena: Allocator, text: []const u8) ![]const Fit {
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    const told = try asks.answerBy(arena, &notes, 3, text);
    for (told.statuses) |status| try testing.expectEqual(.complete, status);
    try testing.expectEqual(0, notes.rows.items.len);
    return told.fits;
}

/// The deck of a divider of 5 V whose lower resistor is `range`, searched by `cards`.
fn divider(comptime range: []const u8, comptime cards: []const u8) []const u8 {
    return "divider\n.param rx=" ++ range ++ "\nv1 in 0 5\nr1 in out 1k\nr2 out 0 {rx}\n" ++ cards;
}

// ---- tests ----

test "each form of the cards finds the value worked out by hand" {
    // Oracle: 5 rx / (1k + rx) = v at rx = 1k v / (5 - v), and R C ln 2 is the time to half. A sum of squares of two wishes
    // for one v, 2 and more than 3 V, is least at 30/13 V. On a grid of 25 the nearest to 1631.58 is 1625.
    const Case = struct { deck: []const u8, value: f64, within: f64, stop: @FieldType(Fit, "stop") };
    const plain = ".model how opt\n.dc v1 0 5 1 sweep optimize=opt1 results=vout model=how\n";
    for ([_]Case{
        .{ .deck = divider("opt1(1k, 100, 10k)", plain ++ ".meas dc vout find v(out) at=5 goal=2\n"), .value = 2e3 / 3.0, .within = 1e-6, .stop = .met },
        .{ .deck = divider("'optrange(1k, 100, 10k)'", plain ++ ".meas dc vout find v(out) at=5 goal={4/2}\n"), .value = 2e3 / 3.0, .within = 1e-6, .stop = .met },
        .{ .deck = divider("opt1(1k, 100, 10k)", ".dc v1 0 5 1 sweep results=vout optimize=OPT1\n.meas dc v5 find v(out) at=5\n.meas dc half param='v5/2' goal=1\n.meas dc vout param='v5' goal=2\n"), .value = 2e3 / 3.0, .within = 1e-6, .stop = .met },
        .{ .deck = divider("opt1(1k, 100, 10k, 5)", plain ++ ".meas dc vout find v(out) at=5 goal=2 weight=3 minval=1\n"), .value = 2e3 / 3.0, .within = 1e-6, .stop = .met },
        .{ .deck = divider("opt1(1k, 100, 10k, 0, 25)", plain ++ ".meas dc vout find v(out) at=5 goal=3.1\n"), .value = 1625, .within = 0, .stop = .settled },
        .{ .deck = divider("opt1(1k, 100, 10k)", plain ++ ".meas dc vout find v(out) at=5 goal=4.9\n"), .value = 1e4, .within = 0, .stop = .limit },
        .{ .deck = divider("opt1(1k, 100, 10k)", plain ++ ".meas dc vout find v(out) at=5 goal<0.01\n"), .value = 100, .within = 0, .stop = .limit },
        .{ .deck = divider("opt1(1k, 100, 10k)", ".model how opt relin=1e-7 relout=1e-12\n.dc v1 0 5 1 sweep optimize=opt1 results=a,b,c model=how\n.meas dc a find v(out) at=5 goal=2\n.meas dc b find v(out) at=5 goal < 3\n.meas dc c find v(out) at=5 goal > 3\n"), .value = 6e3 / 7.0, .within = 1e-6, .stop = .settled },
        .{ .deck = divider("opt1(5k, 100, 10k)", ".model how opt method=bisection relin=1e-8\n.dc v1 0 5 1 sweep optimize=opt1 result=vout model=how\n.meas dc vout find v(out) at=5 goal=2\n"), .value = 2e3 / 3.0, .within = 2e-7, .stop = .settled },
        .{ .deck = divider("opt1(5k, 100, 10k)", ".model how opt method=bisection relin=1e-8\n.dc v1 0 5 1 sweep optimize=opt1 result=vout model=how\n.meas dc vout find v(out) at=5 goal<2\n"), .value = 2e3 / 3.0, .within = 2e-7, .stop = .settled },
        .{ .deck = divider("opt1(5k, 100, 10k)", ".model how opt level=3 relin=1e-8\n.dc v1 0 5 0.1 sweep optimize=opt1 results=there model=how\n.meas dc there when v(out)=2 goal=5\n"), .value = 2e3 / 3.0, .within = 2e-7, .stop = .settled },
        .{ .deck = "delay\n.param rx=opt1(3k, 100, 10k)\nv1 in 0 pwl(0 0 1p 1)\nr1 in out {rx}\nc1 out 0 1n\n.option reltol=1e-5\n.tran 5n 5u sweep optimize=opt1 results=late model=how\n.model how opt relin=1e-5\n.meas tran late when v(out)=0.5 rise=1 goal=1u\n", .value = 1e3 / @log(2.0), .within = 1e-4, .stop = .met },
        // The points of a sweep that are passes of their own: r1 warms, and at 127 degrees it is 1.1 k.
        .{ .deck = "warm\n.param rx=opt1(1k, 100, 10k)\nv1 in 0 5\nr1 in out 1k tc1=1m\nr2 out 0 {rx}\n.dc temp 27 127 50 sweep optimize=opt1 results=hot model=how\n.model how opt\n.meas dc hot find v(out) at=127 goal=2\n", .value = 2200.0 / 3.0, .within = 1e-6, .stop = .met },
    }) |case| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        errdefer std.debug.print("{s}\n", .{case.deck});
        const fits = try fitsOf(arena.allocator(), case.deck);
        try testing.expectEqual(1, fits.len);
        try testing.expectEqual(case.stop, fits[0].stop);
        try testing.expectApproxEqAbs(case.value, fits[0].at[0], case.within * case.value);
    }
}

test "a search follows a curved valley, keeps a condition and leaves a lesser one" {
    // Oracle: by hand. Rosenbrock's function is zero at (1, 1) alone, from his own start. The nearest to (2, 2) inside the
    // unit circle, whose breach is a square with weight 20, solves (t - 2) + 3200 (2 t^2 - 1) t = 0 on the diagonal.
    // (x^2 - 1)^2 + 0.3 (1 - x) + 1 has a hollow at x = -0.96 and a deeper one at the root of 4 x^3 - 4 x = 0.3 above 1.
    // (10 (y - x^2))^2 + (x - 2)^2 + (y + 1)^2, goals that cannot all be met around a bent floor, is least where
    // x - 2 = 200 x (y - x^2) and y + 1 = -100 (y - x^2). `most` is of the generations, a third over what it takes: without
    // the bends of the goals that floor takes 20 and ends 0.03 off.
    const Case = struct { deck: []const u8, at: []const f64, within: f64, most: u32 };
    for ([_]Case{
        .{ .deck = "valley\n.param x=opt1(-1.2, -3, 3) y=opt1(1, -3, 3)\nv1 a 0 {10*(y-x*x)}\nv2 b 0 {1-x}\nr1 a b 1k\n.model how opt itropt=60 relin=1e-9 relout=1e-9\n.dc v1 0 1 1\n.op\n" ++
            "v3 c 0 0\nr3 c 0 1k\n.dc v3 0 0 1 sweep optimize=opt1 results=one,two model=how\n.meas dc one max v(a) goal=0 minval=1\n.meas dc two max v(b) goal=0 minval=1\n", .at = &.{ 1, 1 }, .within = 1e-3, .most = 11 },
        .{ .deck = "circle\n.param x=opt1(0.3, 0.01, 5) y=opt1(0.9, 0.01, 5)\nv1 a 0 {x}\nv2 b 0 {y}\nv3 c 0 {x*x+y*y}\nr1 a b 1k\nr2 c 0 1k\n.model how opt itropt=60\nv4 d 0 0\nr4 d 0 1k\n" ++
            ".dc v4 0 0 1 sweep optimize=opt1 results=x1,y1,s model=how\n.meas dc x1 max v(a) goal=2\n.meas dc y1 max v(b) goal=2\n.meas dc s max v(c) goal<1 weight=20\n", .at = &.{ 0.7073086777277104, 0.7073086777277104 }, .within = 1e-4, .most = 21 },
        .{ .deck = "floor\n.param x=opt1(-1.2, -4, 5) y=opt1(3, -4, 5)\nv1 a 0 {y-x*x}\nv2 b 0 {x}\nv3 c 0 {y}\nr1 a b 1k\nr2 b c 1k\nv4 d 0 0\nr4 d 0 1k\n.model how opt itropt=100\n" ++
            ".dc v4 0 0 1 sweep optimize=opt1 results=s,x1,y1 model=how\n.meas dc s max v(a) goal=0 minval=1 weight=10\n.meas dc x1 max v(b) goal=2 weight=2\n.meas dc y1 max v(c) goal=-1\n", .at = &.{ 0.556551, 0.296781 }, .within = 1e-3, .most = 13 },
        .{ .deck = "hollows\n.param x=opt1(-0.96, -2, 2)\nv1 a 0 {(x*x-1)^2+0.3*(1-x)+1}\nr1 a 0 1k\nv4 d 0 0\nr4 d 0 1k\n.model how opt itropt=60\n" ++
            ".dc v4 0 0 1 sweep optimize=opt1 results=f model=how\n.meas dc f max v(a) goal=0 minval=1\n", .at = &.{1.0355}, .within = 1e-3, .most = 20 },
    }) |case| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        errdefer std.debug.print("{s}\n", .{case.deck});
        const fits = try fitsOf(arena.allocator(), case.deck);
        errdefer std.debug.print("{any} after {d} generations\n", .{ fits[0].at, fits[0].generations });
        for (case.at, fits[0].at) |due, found| try testing.expectApproxEqAbs(due, found, case.within);
        try testing.expect(fits[0].generations <= case.most);
    }
}

test "a point without an answer is a bad one and not the end" {
    // Oracle: by hand. Under 500 ohm this deck has a division by zero, and under 1.5 k its output never comes to 3 V: the
    // guess is among them, and 5 rx / (1k + rx) = 3 at rx = 1.5 k, met at 5 V of the sweep. Where no point has an answer
    // the guess stays, and so where both ends of a section pass.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const holes = "holes\n.param rx=opt1(200, 100, 10k)\nv1 in 0 5\nr1 in out 1k\nr2 out 0 {rx/(rx>500)}\n.dc v1 0 5 0.1 sweep optimize=opt1 results=there model=how\n.meas dc there when v(out)=3 goal=4\n";
    const found = try fitsOf(a, holes ++ ".model how opt relin=1e-6\n");
    // 3 V at 4 V in: rx / (1k + rx) = 3/4.
    try testing.expectApproxEqRel(3e3, found[0].at[0], 1e-6);
    try testing.expectEqual(.met, found[0].stop);
    const edge = try fitsOf(a, holes ++ ".model how opt method=passfail relin=1e-8\n");
    try testing.expectApproxEqRel(1.5e3, edge[0].at[0], 1e-6);
    for ([_]struct { []const u8, @FieldType(Fit, "stop") }{
        .{ divider("opt1(1k, 100, 10k)", ".model how opt\n.dc v1 0 5 1 sweep optimize=opt1 results=never model=how\n.meas dc never when v(out)=7 goal=2\n"), .nowhere },
        .{ divider("opt1(1k, 100, 10k)", ".model how opt level=2\n.dc v1 0 5 1 sweep optimize=opt1 results=vout model=how\n.meas dc vout find v(out) at=5 goal=7\n"), .no_change },
    }) |case| {
        const fits = try fitsOf(a, case[0]);
        try testing.expectEqual(case[1], fits[0].stop);
        try testing.expectEqual(1e3, fits[0].at[0]);
    }
}

test "a noise is searched for beside a small signal" {
    // Oracle: 4 k T R at 27 degrees. Two resistors of a divider that halves and gives 10 nV: 4 k T R / 2 = (10 nV)^2, so R is
    // 12065.585 ohm.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "noise\n.param ra=opt1(1k, 100, 1meg) rb=opt1(3k, 100, 1meg)\nv1 a 0 dc 0 ac 1\nr1 a b {ra}\nr2 b 0 {rb}\nv2 c 0 0\nr3 c d 1k\n" ++
        ".ac dec 2 1k 100k sweep optimize=opt1 results=half,floor model=how\n.noise v(b) v1 lin 1 10k 10k\n.model how opt relin=1e-7\n" ++
        ".meas ac half find vm(b) at=10k goal=0.5\n.meas noise floor find onoise_spectrum at=10k goal=10n\n.meas noise same max onoise_spectrum\n";
    const fits = try fitsOf(arena.allocator(), deck);
    for (fits[0].at) |ohms| try testing.expectApproxEqRel(12065.5847, ohms, 1e-6);
}

test "a slope whose crossing leaves the frequencies that its point was read at is run whole" {
    // Oracle: by hand. |v(out)| of an RC of 1 nF is a half at f = sqrt(3) / (2 pi R C), so f = 1 MHz has R = 275.6644 ohms, and at 100 kHz it is
    // 1 / sqrt(1 + 3 / 100) there. The point beside is a thousandth away, 50 ohms, by which the crossing moves one to several of the 20 points a decade, and
    // 5 k, by which it moves a decade and more. A straight line between two of the points is 0.1% off, and a slope
    // over 5 k ends 0.3% off; one read across the gap, or none, 3.5% (docs/DECISIONS.md KR18).
    const deck = "corner\nv1 in 0 ac 1\nr1 in out {{rx}}\nc1 out 0 1n\n.param rx=opt1(1k, 100, 10k{s})\n.model how opt relin=1e-7 relout=1e-12\n" ++
        ".ac dec 20 1k 100meg sweep optimize=opt1 results=corner,low model=how\n.meas ac corner when vm(out)=0.5 fall=1 goal=1meg\n.meas ac low find vm(out) at=100k goal={d}\n";
    for ([_][]const u8{ "", ", 50", ", 5k" }) |step| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        errdefer std.debug.print("step '{s}'\n", .{step});
        const fits = try fitsOf(arena.allocator(), try std.fmt.allocPrint(arena.allocator(), deck, .{ step, @as(f64, 1.0 / @sqrt(1.03)) }));
        try testing.expectApproxEqRel(@as(f64, @sqrt(3.0) / (2 * std.math.pi * 1e6 * 1e-9)), fits[0].at[0], 5e-3);
    }
}

test "every analysis of the deck runs at the values found, a step's at its own, a Monte Carlo's runs about them" {
    // Oracle: by hand: 2 V at rx = 2 rt / 3, so -5 V / (rt + rx) through the source.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "steps\n.param rx=opt1(1k, 100, 10k) rt=1k\nv1 in 0 5\nr1 in out {rt}\nr2 out 0 {agauss(rx, 1, 1)}\n.model how opt relin=1e-9 relout=1e-12\n.step param rt list 1k 2k\n" ++
        ".dc v1 0 5 1 sweep optimize=opt1 results=vout model=how\n.op\n.meas dc vout find v(out) at=5 goal=2\n";
    const told = try asks.answer(arena.allocator(), deck);
    try testing.expectEqual(4, told.results.len);
    try testing.expectEqualStrings("Operating Point (optimize=opt1, rt=2000)", told.results[3].plotname);
    for ([_]usize{ 1, 3 }, [_]f64{ -3e-3, -1.5e-3 }) |plot, amperes| try testing.expectApproxEqRel(amperes, (try asks.at(told.results[plot], "i(v1)", 0)).re, 1e-7);
    // A run strays by 1 ohm of some 667, and all are about the value found: 2 V within 5 errors of the mean of 400.
    const scattered = try asks.answer(arena.allocator(), deck ++ ".mc 400\n");
    try testing.expectApproxEqAbs(2, frontend.Spread.of(scattered.results[0], try asks.columnOf(scattered.results[0], "v(out)")).mean, 5 * 1.8e-3 / 20.0);
}

test "a search gives the same bytes on any workers, its words with them" {
    // Oracle: one worker.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const deck = "same\n.param r=opt1(1k, 100, 10k) c=opt1(1n, 0.1n, 10n) l=2u\nv1 in 0 pulse(0 1 0 1n 1n 5u 10u) ac 1\nr1 in m {r}\nl1 m out {l}\nc1 out 0 {c}\nd1 out 0 dd\n.model dd d is=1e-14 cjo=1p\n" ++
        ".model how opt itropt=5\n.step param l list 2u 9u\n.tran 10n 0.5u sweep optimize=opt1 results=late,high,f3 model=how\n.ac dec 10 1k 100meg\n" ++
        ".meas tran late when v(out)=0.5 rise=1 goal=100n\n.meas tran high max v(out) goal < 0.7\n.meas ac f3 when vm(out)=0.7 fall=1 goal > 5meg\n";
    var first: ?[]const u8 = null;
    for ([_]u32{ 1, 3, 16 }) |workers| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try asks.answerBy(a, &notes, workers, deck);
        try testing.expectEqual(2, told.fits.len);
        var said: std.Io.Writer.Allocating = .init(a);
        try told.printFits(&said.writer);
        try told.printMeasures(&said.writer);
        try notes.write(&said.writer);
        for (told.results) |result| try said.writer.writeAll(std.mem.sliceAsBytes(result.data));
        for (told.fits) |fit| try said.writer.writeAll(std.mem.sliceAsBytes(fit.at));
        if (first) |due| try testing.expectEqualStrings(due, said.written()) else first = said.written();
    }
}

test "what a search cannot be is refused with its reason, and what it does not read is told" {
    // Oracle: by hand, a fault a deck.
    const good = ".model how opt\n.dc v1 0 5 1 sweep optimize=opt1 results=vout model=how\n.meas dc vout find v(out) at=5 goal=2\n";
    const Case = struct { []const u8, Code };
    for ([_]Case{
        .{ divider("opt1(1k, 100)", good), .form },
        .{ divider("opt1(1k, 100, 10k, 0, 5, 6)", good), .form },
        .{ divider("opt1(50, 100, 10k)", good), .value },
        .{ divider("opt1(100, 100, 100)", good), .value },
        .{ divider("opt1(1k, 900, 1100, 0, 1000)", good), .value },
        .{ divider("{2*opt1(1k, 100, 10k)}", good), .unknown },
        .{ divider("{opt1(1k, 100, 10k)*2}", good), .unsupported },
        .{ divider("opt2(1k, 100, 10k)", good), .unknown },
        .{ divider("1k", good), .unknown },
        .{ divider("opt1(1k, 100, 10k)", ".dc v1 0 5 1 sweep optimize=opt1 results=vout model=how\n.meas dc vout find v(out) at=5 goal=2\n"), .unknown },
        .{ divider("opt1(1k, 100, 10k)", ".model how d is=1e-14\n.dc v1 0 5 1 sweep optimize=opt1 results=vout model=how\n.meas dc vout find v(out) at=5 goal=2\n"), .value },
        .{ divider("opt1(1k, 100, 10k)", ".model how opt method=newton\n.dc v1 0 5 1 sweep optimize=opt1 results=vout model=how\n.meas dc vout find v(out) at=5 goal=2\n"), .unsupported },
        .{ divider("opt1(1k, 100, 10k)", ".model how opt relin=0\n.dc v1 0 5 1 sweep optimize=opt1 results=vout model=how\n.meas dc vout find v(out) at=5 goal=2\n"), .value },
        .{ divider("opt1(1k, 100, 10k)", ".model how opt\n.dc v1 0 5 1 sweep optimize=opt1 results=vout model=how\n.meas dc vout find v(out) at=5\n"), .unknown },
        .{ divider("opt1(1k, 100, 10k)", ".model how opt\n.dc v1 0 5 1 sweep optimize=opt1 model=how\n.meas dc vout find v(out) at=5 goal=2\n"), .form },
        .{ divider("opt1(1k, 100, 10k)", ".model how opt\n.dc v1 0 5 1 sweep optimize=opt1 results=vout model=how zz9\n.meas dc vout find v(out) at=5 goal=2\n"), .form },
        .{ divider("opt1(1k, 100, 10k)", good ++ ".step param rx list 1k 2k\n"), .form },
        .{ divider("opt1(1k, 100, 10k)", good ++ ".dc v1 0 1 1 sweep optimize=opt1 results=vout model=how\n"), .unsupported },
        .{ divider("opt1(1k, 100, 10k) ry=opt1(1k, 100, 10k)", ".model how opt method=bisection\n.dc v1 0 5 1 sweep optimize=opt1 results=vout model=how\n.meas dc vout find v(out) at=5 goal=2\n"), .unsupported },
        .{ divider("opt1(1k, 100, 10k)", good ++ "x1 out cell\n.subckt cell a\n.param w=opt1(1k, 100, 10k)\nr1 a 0 {w}\n.ends\n"), .unsupported },
        .{ divider("opt1(1k, 100, 10k)", ".op\n.dc v1 0 5 1 sweep data=table\n"), .unknown },
    }) |case| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectError(error.Refused, asks.answerWith(arena.allocator(), &notes, case[0]));
        errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
        try testing.expectEqual(case[1], notes.rows.items[0].code);
    }
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try asks.answerWith(arena.allocator(), &notes, divider("opt1(1k, 100, 10k)", ".model how opt parmin=1e-7\n.dc v1 0 5 1 sweep optimize=opt1 results=vout model=how\n.meas dc vout find v(out) at=5 goal=2\n"));
    try testing.expectEqual(.met, told.fits[0].stop);
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, "'parmin' of a search is not read"));
}

test "without a search such a parameter is its guess" {
    // Oracle: 5 V over 1 k and 1 k.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try asks.answer(arena.allocator(), divider("opt1(1k, 100, 10k)", ".op\n"));
    try testing.expectEqual(0, told.fits.len);
    try testing.expectApproxEqRel(2.5, (try asks.at(told.results[0], "v(out)", 0)).re, 1e-9);
}
