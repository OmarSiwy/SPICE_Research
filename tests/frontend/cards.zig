//! Suite: options and cards of ngspice and ESpice that ask for a thing in their own way, each against a closed form or the card it stands for: the order
//! and the damping of a transient, `.matex`, an `.op` at times, a `.noise` over the `.ac`, poles and zeros of a current, and
//! several small signals in one run.
//! Cites: ngspice 47 `nicomcof.c`, `dctran.c`; docs/DECISIONS.md SC26, NL45, PZ2, SS18.
//!
//! Contents:
//! - `Window.prepare(window: Window, session: *run.Session) void`: pins a window of steps.
//! - `Together.prepare(together: Together, session: *run.Session) void`: holds small signals to one run.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const frontend = @import("frontend");
const output = @import("output");
const run = @import("run");
const asks = @import("asked.zig");
const columnOf = asks.columnOf;

/// `steps` of a transient iterated together.
const Window = struct {
    steps: u32,

    pub fn prepare(window: Window, session: *run.Session) void {
        session.overrides.window = window.steps;
    }
};

/// Holds the `.ac` of a deck to one run of the core that is driven by `sources` at once.
const Together = struct {
    sources: usize,

    pub fn prepare(together: Together, session: *run.Session) void {
        std.debug.assert(session.queries.len == 1 and session.parameters.ac.len == 1);
        std.debug.assert(session.parameters.ac[0].drives.len == together.sources);
    }
};

// ---- private ----

/// What the first `.meas` of the deck's first plot came to.
fn measured(told: *const frontend.Simulated) f64 {
    var values: [1]f64 = undefined;
    output.measureValues(told.measures[0], .tran, told.results[0], &values);
    return values[0];
}

// ---- tests ----

test "maxord, xmu and bdf: every step of a discharge is the one their rule gives" {
    // Oracle: by hand. With i = -v / R and C dv/dt = i a step h from v to w is C (w - v) / h = (1 - s) i(w) + s i(v), so w = v (1 - s k) / (1 + (1 - s) k) with k = h / RC:
    // s = 0 is backward Euler, 1/2 the trapezoid, and ngspice's `xmu` is s. A run opens with backward Euler, and stays there under `maxord=1`, whatever the method.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, f64 }{ .{ "maxord=1", 0 }, .{ "maxord=1 method=gear", 0 }, .{ "method=bdf maxord=1", 0 }, .{ "maxord=2", 0.5 }, .{ "xmu=0.45", 0.45 }, .{ "xmu=0.25 method=trap", 0.25 }, .{ "xmu=0", 0 } }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const text = try arena.allocator().print("rc\nr1 a 0 1k\nc1 a 0 1u ic=1\n.options {s}\n.tran 10u 5m uic\n", .{case[0]});
        const wave = (try asks.answer(arena.allocator(), text)).results[0];
        const column = try columnOf(wave, "v(a)");
        var of_rule: usize = 0;
        for (1..wave.npoints) |point| {
            const before, const here = .{ wave.data[(point - 1) * wave.varnames.len ..][0..wave.varnames.len], wave.data[point * wave.varnames.len ..][0..wave.varnames.len] };
            const k = (here[0] - before[0]) / 1e-3;
            const due = struct {
                fn of(share: f64, step: f64) f64 {
                    return (1 - share * step) / (1 + (1 - share) * step);
                }
            }.of;
            const ratio = here[column] / before[column];
            if (@abs(ratio - due(case[1], k)) < 1e-9) of_rule += 1 else try testing.expectApproxEqAbs(due(0, k), ratio, 1e-9);
        }
        try testing.expect(of_rule * 10 >= (wave.npoints - 1) * 9);
    }
}

test "a tank swings as far, and a source rings, as by ngspice's own steps" {
    // Oracle: ngspice 47 on the same cards, its points and its measurement. Of order one the steps go by second differences of the charges, which feed a last digit
    // back into the next step: from one of 1e-16 at the fifteenth step to the seventh digit at the sixtieth, so there the count is near and not the same.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const tank = "tank\nv1 a 0 pulse(0 1 10n 1n 1n 1 2)\nr1 a n 1k\nr2 n 0 300\nl1 n 0 1u\nc1 n 0 1n\n.tran 10n 1u 0 20n\n.meas tran x pp v(n) from=100n to=300n\n.options ";
    const edge = "edge\nvin in 0 pwl(0 0 1u 1)\nb1 out 0 v=tanh(50*(v(in)-0.5))\nvm out a 0\nc1 a 0 1n\n.tran 10n 1u\n.meas tran x pp i(vm) from=0.7u to=1u\n.options ";
    for ([_]struct { []const u8, f64, usize, f64 }{
        .{ tank ++ "maxord=1", 2.93859e-2, 337, 1e-4 },
        .{ tank ++ "method=gear maxord=1", 2.93859e-2, 337, 1e-4 },
        .{ tank ++ "maxord=2", 4.19513e-2, 73, 1e-5 },
        .{ tank ++ "method=gear maxord=6", 3.79410e-2, 80, 1e-5 },
        .{ tank ++ "method=bdf", 3.79410e-2, 80, 1e-5 },
        .{ tank ++ "xmu=0.45", 3.56358e-2, 73, 1e-5 },
        .{ tank ++ "xmu=0.25", 1.90221e-2, 73, 1e-5 },
        // The ringing starts with what Newton leaves of the edge, a microvolt.
        .{ edge ++ "xmu=0.45", 4.02051e-6, 108, 2e-3 },
        .{ edge ++ "xmu=0.5", 8.02035e-4, 108, 2e-3 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const told = try asks.answer(arena.allocator(), case[0]);
        const points: f64 = @floatFromInt(case[2]);
        try testing.expectApproxEqAbs(points, @as(f64, @floatFromInt(told.results[0].npoints)), if (case[3] == 1e-4) 0.03 * points else 0);
        try testing.expectApproxEqRel(case[1], measured(&told), case[3]);
        // Steps iterated together go by the same rule.
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const together = try asks.answerAs(arena.allocator(), &notes, 2, case[0], Window{ .steps = 4 });
        try testing.expectApproxEqRel(case[1], measured(&together), 10 * case[3]);
    }
}

test "an order or a damping that there is none of is refused" {
    // Oracle: none needed: what is asked for does not exist.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, []const u8 }{
        .{ "maxord=0", "'maxord' is a whole number from 1 to 6" }, .{ "maxord=7", "'maxord' is" }, .{ "maxord=1.5", "'maxord' is" },
        .{ "xmu=0.6", "'xmu' is 0 to 0.5" },                       .{ "xmu=-0.1", "'xmu' is" },
    }) |case| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try arena.allocator().print("rc\nr1 a 0 1k\nc1 a 0 1u ic=1\n.options {s}\n.tran 10u 5m uic\n", .{case[0]});
        try testing.expectError(error.Refused, asks.answerWith(arena.allocator(), &notes, text));
        try testing.expect(std.mem.find(u8, notes.rows.items[0].text, case[1]) != null);
    }
}

test "a .matex is the .tran of its step and end, under ESpice's name, and told" {
    // Oracle: the same deck with `.tran`, every point to the bit; and by hand 1 - exp(-1) at one time constant, where a `.meas` and a `.four` find the wave as a transient's.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "rc\nv1 a 0 pulse(0 1 0 1n 1n 1 2)\nr1 a b 1k\nc1 b 0 1n\n.{s} 10n 4u\n.meas tran x find v(b) at=1u\n.four 1meg v(b)\n";
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const made = try asks.answerWith(arena.allocator(), &notes, try arena.allocator().print(deck, .{"matex"}));
    const due = try asks.answer(arena.allocator(), try arena.allocator().print(deck, .{"tran"}));
    try testing.expectEqualStrings("MATEX Transient Analysis", made.results[0].plotname);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(due.results[0].data), std.mem.sliceAsBytes(made.results[0].data));
    try testing.expectEqual(due.results.len, made.results.len);
    try testing.expectApproxEqRel(1 - @exp(-1.0), measured(&made), 2e-3);
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "'.matex' runs as the '.tran'") != null);
}

test "an .op at times gives the wave there, each step's its own, to the last bit of a .meas" {
    // Oracle: a `.meas find at=` on the same wave, whose rule is ngspice's line between two points; and 1 - exp(-t / RC), by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try asks.answer(arena.allocator(), "rc\nv1 a 0 pulse(0 1 0 1p 1p 1 2)\nr1 a b {ohms}\nc1 b 0 5p\n.param ohms=1k\n.step param ohms list 1k 2k\n.tran 0.1n 20n\n.op 1n 12n\n.meas tran x find v(b) at=1n\n.meas tran y find v(b) at=12n\n");
    try testing.expectEqual(6, told.results.len);
    for ([_][]const u8{ "ohms=1000", "ohms=2000" }, [_]f64{ 5e-9, 10e-9 }, 0..) |step, constant, which| {
        var values: [2]f64 = undefined;
        output.measureValues(told.measures[3 * which], .tran, told.results[3 * which], &values);
        for ([_]f64{ 1e-9, 12e-9 }, [_][]const u8{ "1e-9", "1.2e-8" }, values, 1..) |time, written, value, place| {
            const result = told.results[3 * which + place];
            try testing.expectEqualStrings(try arena.allocator().print("Operating Point ({s}, time={s})", .{ step, written }), result.plotname);
            try testing.expectEqual(1, result.npoints);
            try testing.expectEqual(value, result.data[try columnOf(result, "v(b)")]);
            try testing.expectApproxEqAbs(1 - @exp(-time / constant), value, 1e-3);
            try testing.expectError(error.NoColumn, std.mem.find(u8, result.varnames[0], "time") orelse error.NoColumn);
        }
    }
    // A name that is saved, and an `.op` above its transient; alone it is the point at rest still.
    const saved = try asks.answer(arena.allocator(), "rc\nv1 a 0 1\nr1 a b 1k\nc1 b 0 5p\n.op 1n\n.op\n.save v(b)\n.tran 0.1n 10n\n");
    try testing.expectEqualStrings("Operating Point (time=1e-9)", saved.results[0].plotname);
    try testing.expectEqualStrings("Operating Point", saved.results[1].plotname);
    for (saved.results[0..2]) |result| {
        try testing.expectEqual(1, result.varnames.len);
        try testing.expectApproxEqRel(1, result.data[0], 1e-9);
    }
}

test "a .noise without a sweep goes by the .ac's" {
    // Oracle: the same card with the sweep written out, to the bit, the parts of each element too where a number asks for them.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "rc\nv1 a 0 1 ac 1\nr1 a b 1k\nr2 b 0 3k\nc1 b 0 1n\n.ac dec 2 1k 100k\n.noise v(b) v1 {s}\n";
    for ([_][2][]const u8{ .{ "", "dec 2 1k 100k" }, .{ "1", "dec 2 1k 100k 1" } }) |case| {
        const short = try asks.answer(arena.allocator(), try arena.allocator().print(deck, .{case[0]}));
        const long = try asks.answer(arena.allocator(), try arena.allocator().print(deck, .{case[1]}));
        try testing.expectEqual(long.results.len, short.results.len);
        for (long.results, short.results) |due, made| {
            try testing.expectEqual(due.varnames.len, made.varnames.len);
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(due.data), std.mem.sliceAsBytes(made.data));
        }
    }
}

test "what such a card cannot be is refused with its reason" {
    // Oracle: none needed: there is no transient, no such moment, no sweep.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, []const u8 }{
        .{ ".op 1n", "the deck has no .tran" },
        .{ ".tran 1n 10n\n.op 12n", "1.2000e-8 s is not in it" },
        .{ ".tran 1n 10n 5n uic\n.op 1n", "gives out 5.0000e-9 to 1.0000e-8 s" },
        .{ ".tran 1n 10n\n.op -1n", "is not in it" },
        .{ ".tran 1n 10n\n.op all 1n", "behind an '.op' stand moments" },
        .{ ".noise v(b) v1 1", "goes by the '.ac' of the deck, and there is none" },
        .{ ".noise v(b) v1", "goes by the '.ac' of the deck, and there is none" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, asks.answerWith(arena.allocator(), &notes, try arena.allocator().print("rc\nv1 a 0 1\nr1 a b 1k\nc1 b 0 1p\n{s}\n", .{case[0]})));
        errdefer std.debug.print("{s}\n", .{notes.rows.items[0].text});
        try testing.expect(std.mem.find(u8, notes.rows.items[0].text, case[1]) != null);
    }
}

test "poles and zeros of a current between two nodes, and the poles of a circuit without a source" {
    // Oracle: by hand. An ampere into r1, c1 to r2: V2 / I = s c r1 r2 / (1 + s c (r1 + r2)). Into the same node behind a source of 0 V it goes to ground and moves nothing. Between the
    // ends of c1 alone it sees r1 + r2 beside c1, so v(2) = -r2 / (1 + s c (r1 + r2)), no zero. A net -1 mS beside 1 uF grows by 1,000 a second. Of three sections, each a coil beside
    // its resistor, the poles are -R / L, and the three zeros of the three coils are at 0.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const pass = "pass\nr1 1 0 1k\nr2 2 0 1k\nc1 1 2 1p\n";
    const sections = "sections\niin 1 0 ac\nr1 1 0 1\nl1 1 0 0.05\ngm2 2 0 1 0 1\nr2 2 0 2\nl2 2 0 0.05\ngm3 3 0 2 0 1\nr3 3 0 4\nl3 3 0 0.05\n.pz 1 0 3 0 cur ";
    for ([_]struct { []const u8, []const []const u8, []const f64 }{
        .{ pass ++ ".pz 1 0 2 0 cur pz\n", &.{ "pole(1)", "zero(1)" }, &.{ -5e8, 0 } },
        .{ pass ++ ".pz 0 1 2 0 cur pz\n", &.{ "pole(1)", "zero(1)" }, &.{ -5e8, 0 } },
        .{ pass ++ ".pz 1 2 2 0 cur pz\n", &.{"pole(1)"}, &.{-5e8} },
        .{ pass ++ ".pz 1 0 2 0 cur pol\n", &.{"pole(1)"}, &.{-5e8} },
        .{ pass ++ ".pz 1 0 2 0 cur zer\n", &.{"zero(1)"}, &.{0} },
        .{ pass ++ ".pz\n", &.{"pole(1)"}, &.{-5e8} },
        .{ pass ++ "v1 1 0 0\n.pz 1 0 2 0 cur pz\n", &.{"pole(1)"}, &.{-1e9} },
        .{ "falls\nr1 out 0 1k\ng1 out 0 out 0 -.002\nc1 out 0 1u\n.pz\n", &.{"pole(1)"}, &.{1e3} },
        .{ sections ++ "pz\n", &.{ "pole(1)", "pole(2)", "pole(3)", "zero(1)", "zero(2)", "zero(3)" }, &.{ -80, -40, -20, 0, 0, 0 } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const result = (try asks.answer(arena.allocator(), case[0])).results[0];
        errdefer for (result.varnames, 0..) |name, k| std.debug.print("{s} {e}\n", .{ name, result.data[2 * k] });
        try testing.expectEqual(case[1].len, result.varnames.len);
        var sorted: [6]f64 = undefined;
        for (sorted[0..case[1].len], 0..) |*into, k| into.* = result.data[2 * k];
        const poles = std.mem.findScalar(f64, case[2], 0) orelse case[2].len;
        std.mem.sort(f64, sorted[0..poles], {}, std.sort.asc(f64));
        for (case[1], result.varnames, case[2], sorted[0..case[1].len], 0..) |name, found, due, got, k| {
            try testing.expectEqualStrings(name, found);
            try testing.expectApproxEqAbs(due, got, 1e-9 * @abs(due));
            try testing.expectEqual(0, result.data[2 * k + 1]);
        }
    }
}

test "the roots of one kind are those of both, and its input is a voltage or a current" {
    // Oracle: the card that asks for both, to the bit; refused is what names neither.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ladder = "t\nv1 a 0 1\nr1 a b 1k\nc1 b 0 1u\nc2 a b 3u\nr2 b c 2k\nc3 c 0 10p\nl1 c d 1m\nr4 d 0 50\n.pz a 0 d 0 vol {s}\n";
    const both = (try asks.answer(arena.allocator(), try arena.allocator().print(ladder, .{"pz"}))).results[0];
    const poles = (try asks.answer(arena.allocator(), try arena.allocator().print(ladder, .{"pol"}))).results[0];
    const zeros = (try asks.answer(arena.allocator(), try arena.allocator().print(ladder, .{"zer"}))).results[0];
    try testing.expectEqual(3, poles.varnames.len);
    try testing.expectEqual(1, zeros.varnames.len);
    try testing.expectEqualSlices(f64, both.data[0..6], poles.data);
    try testing.expectEqualSlices(f64, both.data[6..], zeros.data);
    for ([_][2][]const u8{ .{ "1 0 2 0 vel pz", "a voltage or a current" }, .{ "1 1 2 0 cur pz", "both nodes of this input are one" }, .{ "1 0 2 0 vol pz", "no voltage source stands between" } }) |case| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try arena.allocator().print("pass\nr1 1 0 1k\nr2 2 0 1k\nc1 1 2 1p\n.pz {s}\n", .{case[0]});
        try testing.expectError(error.Refused, asks.answerWith(arena.allocator(), &notes, text));
        try testing.expect(std.mem.find(u8, notes.rows.items[0].text, case[1]) != null);
    }
}

test "the small signals of a deck are one run of the core, and its answer the sum of a run each" {
    // Oracle: the sum over the decks that each have one of the sources, every phase turned by hand, within 1e-12 of the largest value; and the deck of one source with a phase
    // against the same without, turned, to the last digits. The circuit has transistors, a current source among the eight and two in antiphase.
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const signals = [_]struct { size: f64, phase: f64 }{ .{ .size = 1, .phase = 30 }, .{ .size = 2, .phase = 0 }, .{ .size = 0.5, .phase = 90 }, .{ .size = 1, .phase = 180 }, .{ .size = 1, .phase = 0 }, .{ .size = 3, .phase = -45 }, .{ .size = 1e-3, .phase = 10 }, .{ .size = 0.1, .phase = 270 } };
    const Deck = struct {
        /// The ladder with the signals `on`, each of `size` at `phase`, or of 1 at 0.
        fn of(memory: Allocator, on: []const usize, plain: bool) ![]const u8 {
            var text: std.Io.Writer.Allocating = .init(memory);
            const w = &text.writer;
            try w.writeAll("eight\n.model n nmos level=1 vto=0.5 kp=1m\nvdd dd 0 2\n");
            for (signals, 0..) |signal, k| {
                const driven = std.mem.findScalar(usize, on, k) != null;
                try w.print("{s}{d} in{d} 0 {s}", .{ if (k == 4) "i" else "v", k, k, if (k == 4) "1u" else "1" });
                if (driven) try w.print(" ac {d} {d}", .{ if (plain) 1 else signal.size, if (plain) 0 else signal.phase });
                try w.print("\nr{d} in{d} g{d} {d}\nc{d} g{d} 0 1p\nm{d} d{d} g{d} 0 0 n w=10u l=1u\nra{d} d{d} dd 1k\nrb{d} d{d} g{d} 50k\n", .{ k, k, k, 1000 + 100 * k, k, k, k, k, k, k, k, k, k, (k + 1) % signals.len });
            }
            try w.writeAll(".ac dec 3 1meg 1g\n");
            return text.written();
        }
    };
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const all = (try asks.answerAs(arena, &notes, 2, try Deck.of(arena, &.{ 0, 1, 2, 3, 4, 5, 6, 7 }, false), Together{ .sources = 8 })).results[0];
    const sum = try arena.alloc(f64, all.data.len);
    @memset(sum, 0);
    const stride = 2 * all.varnames.len;
    for (signals, 0..) |signal, k| {
        const one = (try asks.answerAs(arena, &notes, 1, try Deck.of(arena, &.{k}, true), Together{ .sources = 1 })).results[0];
        const turned = (try asks.answerAs(arena, &notes, 1, try Deck.of(arena, &.{k}, false), Together{ .sources = 1 })).results[0];
        try testing.expectEqual(all.data.len, one.data.len);
        const by: std.math.Complex(f64) = .init(signal.size * @cos(signal.phase * std.math.pi / 180.0), signal.size * @sin(signal.phase * std.math.pi / 180.0));
        for (0..one.data.len / 2) |at| {
            if (2 * at % stride == 0) continue;
            const value = by.mul(.init(one.data[2 * at], one.data[2 * at + 1]));
            sum[2 * at], sum[2 * at + 1] = .{ sum[2 * at] + value.re, sum[2 * at + 1] + value.im };
            try testing.expect(value.sub(.init(turned.data[2 * at], turned.data[2 * at + 1])).magnitude() <= 1e-14 * value.magnitude());
        }
    }
    var largest: f64 = 0;
    var furthest: f64 = 0;
    for (all.data, sum, 0..) |value, due, at| if (at % stride >= 2) {
        largest = @max(largest, @abs(due));
        furthest = @max(furthest, @abs(value - due));
    };
    try testing.expect(largest > 1);
    try testing.expect(furthest <= 1e-12 * largest);
}
