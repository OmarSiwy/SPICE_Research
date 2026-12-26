//! Suite: elements whose value follows the circuit, from the deck to the
//! answer: B sources, E and G by value, resistors and capacitors by formula;
//! every operation and function against ngspice 47, value and slope; the
//! charge a capacitor keeps; what a card cannot hold, refused by name.
//! Skips where the build has no `bsource` (`-Dmodels=all` has).
//! Cites: `fixtures/ngspice_formulas.py`, which makes the numbers;
//! docs/DECISIONS.md NL19.
//!
//! Contents:
//! - `Unpinned.prepare(_: Unpinned, _: *run.Session) void`: leaves every choice to the planner.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const frontend = @import("frontend");
const plan = @import("plan");
const run = @import("run");

const fixture: struct {
    version: []const u8,
    points: []const [2]f64,
    /// Per point the volts, and their slopes by x and by y.
    values: []const struct { text: []const u8, found: []const [3]f64 },
    currents: []const struct { card: []const u8, amperes: []const f64 },
    charges: []const struct { text: []const u8, top: f64, left: f64 },
} = @import("fixtures/ngspice_formulas.zon");
const machine: plan.machine.Machine = .{ .host = .{ .name = "fixture" } };
const rest = ".options reltol=1e-9 abstol=1e-18 vntol=1e-12\n.param gain=2.5\n";

const Unpinned = struct {
    pub fn prepare(_: Unpinned, _: *run.Session) void {}
};

// ---- private ----

/// Everything the deck `text` asks for, run on one worker; in `arena`. A refusal's words go into `said`.
fn answer(arena: Allocator, text: []const u8, said: *std.ArrayList(u8)) !frontend.Simulated {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| said.print(arena, "{t}: {s}\n", .{ note.code, note.text }) catch {};
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", text);
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    return deck.simulate(&memory, arena, testing.io, &pool, &notes, &machine, Unpinned{});
}

/// The one result of `text`, a run that completed.
fn only(arena: Allocator, text: []const u8) !core.Result {
    if (!@hasField(device.Kind, "bsource")) return error.SkipZigTest;
    var said: std.ArrayList(u8) = .empty;
    errdefer std.debug.print("{s}\n", .{said.items});
    const answers = try answer(arena, text, &said);
    try testing.expectEqual(1, answers.results.len);
    try testing.expectEqual(.complete, answers.statuses[0]);
    return answers.results[0];
}

/// All results of `text`, complete runs.
fn answerOf(arena: Allocator, text: []const u8) ![]const core.Result {
    if (!@hasField(device.Kind, "bsource")) return error.SkipZigTest;
    var said: std.ArrayList(u8) = .empty;
    errdefer std.debug.print("{s}\n", .{said.items});
    const answers = try answer(arena, text, &said);
    for (answers.statuses) |status| try testing.expectEqual(.complete, status);
    return answers.results;
}

/// The real part of column `name` at `point`.
fn at(result: core.Result, point: usize, name: []const u8) !f64 {
    const parts: usize = if (result.is_complex) 2 else 1;
    for (result.varnames, 0..) |named, column| if (std.mem.eql(u8, named, name)) return result.data[parts * (point * result.varnames.len + column)];
    return error.NoColumn;
}

/// Every formula at every point: a subcircuit a formula, a call a point, 1 V of small signal at the source `moved`.
fn values(arena: Allocator, moved: u8, analysis: []const u8) !core.Result {
    var text: std.ArrayList(u8) = .empty;
    try text.print(arena, "formulas\n{s}", .{rest});
    for (fixture.points, 0..) |point, p| for (point, "xy") |volts, axis| {
        try text.print(arena, "v{c}{d} {c}{d} 0 {d}{s}\n", .{ axis, p, axis, p, volts, if (axis == moved) " ac 1" else "" });
    };
    for (fixture.values, 0..) |value, k| {
        try text.print(arena, ".subckt f{d} x y o\nb1 o 0 v={s}\nr1 o 0 1k\n.ends\n", .{ k, value.text });
        for (0..fixture.points.len) |p| try text.print(arena, "x{d}_{d} x{d} y{d} o{d}_{d} f{d}\n", .{ k, p, p, p, k, p, k });
    }
    try text.print(arena, "{s}\n.end\n", .{analysis});
    return only(arena, text.items);
}

fn refused(arena: Allocator, card: []const u8, words: []const u8) !void {
    if (!@hasField(device.Kind, "bsource")) return error.SkipZigTest;
    var said: std.ArrayList(u8) = .empty;
    const text = try std.fmt.allocPrint(arena, "refused\nv1 a 0 1\nr9 a b 1k\nr8 b 0 1k\n{s}\n.op\n.end\n", .{card});
    try testing.expectError(error.Refused, answer(arena, text, &said));
    errdefer std.debug.print("{s}\n{s}\n", .{ card, said.items });
    try testing.expect(std.mem.indexOf(u8, said.items, words) != null);
}

/// The operating point's `v(o)` with `card` beside three nodes at 2, 3 and 5 V and three sources whose currents are 2, 3 and 5 A.
fn beside(arena: Allocator, card: []const u8) !f64 {
    const text = "beside\nva a 0 2\nvb b 0 3\nvc c 0 5\nr1 a 0 1k\nr2 b 0 1k\nr3 c 0 1k\ni1 0 p 2\ni2 0 q 3\ni3 0 r 5\nv1 p 0 0\nv2 q 0 0\nv3 r 0 0\n{s}\nro o 0 1\n.op\n";
    return at(try only(arena, try std.fmt.allocPrint(arena, text, .{card})), 0, "v(o)");
}

// ---- tests ----

test "every operation and function has ngspice's value" {
    // Oracle: the fixture, ngspice 47 on the same text.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const result = try values(arena.allocator(), 'x', ".op");
    for (fixture.values, 0..) |value, k| for (value.found, 0..) |found, p| {
        errdefer std.debug.print("{s} at point {d}\n", .{ value.text, p });
        const volts = try at(result, 0, try std.fmt.allocPrint(arena.allocator(), "v(o{d}_{d})", .{ k, p }));
        try testing.expectApproxEqAbs(found[0], volts, 1e-9 * @abs(found[0]) + 1e-12);
    };
}

test "and its small signal is the slope of that value" {
    // Oracle: the fixture, differences of ngspice's values over steps of 0.1 mV. Its own small signal is not the slope
    // of its value where a negative number is raised to a power (DECISIONS M13, NL19).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ("xy", 1..) |axis, part| {
        const result = try values(arena.allocator(), axis, ".ac lin 1 1 1");
        for (fixture.values, 0..) |value, k| for (value.found, 0..) |found, p| {
            errdefer std.debug.print("{s} by {c} at point {d}\n", .{ value.text, axis, p });
            const slope = try at(result, 0, try std.fmt.allocPrint(arena.allocator(), "v(o{d}_{d})", .{ k, p }));
            try testing.expectApproxEqAbs(found[part], slope, 1e-7 * @abs(found[part]) + 1e-10 * @max(1, @abs(found[0])));
        };
    }
}

test "resistors and sources of current by formula draw ngspice's currents" {
    // Oracle: the fixture: temperature coefficients, devices side by side, ends off ground.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for (fixture.currents) |current| for (fixture.points, current.amperes) |point, amperes| {
        errdefer std.debug.print("{s} at {any}\n", .{ current.card, point });
        const text = try std.fmt.allocPrint(arena.allocator(), "current\n{s}vx x 0 {d}\nvy y 0 {d}\n{s}\n.op\n.end\n", .{ rest, point[0], point[1], current.card });
        try testing.expectApproxEqAbs(amperes, try at(try only(arena.allocator(), text), 0, "i(vx)"), 1e-9 * @abs(amperes) + 1e-15);
    };
}

test "temperature on an element by formula: its own is left out, a capacitor's factor multiplies, and both are said" {
    // Oracle: ngspice 47 drops `dtemp` of a resistor by formula (measured, `inpcom.c`): 1.2 kohm at -2 V. For the farads
    // ngspice's manual, equation 3.13, and its plain capacitor: 1.1 pF at 127 degrees with 1e-3; 47 gives 0.909 by formula.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    if (!@hasField(device.Kind, "bsource")) return error.SkipZigTest;
    const a = arena.allocator();
    const warm = try only(a, "warm\n" ++ rest ++ "vx x 0 -2\nr1 x 0 r='1k*(1+0.1*abs(v(x)))' dtemp=20 tc1=2m\n.op\n.end\n");
    try testing.expectApproxEqRel(2.0 / 1200.0, try at(warm, 0, "i(vx)"), 1e-9);
    const omega = 2 * std.math.pi * 1e9;
    for ([_][]const u8{ "1p", "q='1p*v(a)'" }) |farads| {
        const text = try std.fmt.allocPrint(a, "hot\n.temp 127\nr0 s a 1\nv1 s 0 0 ac 1\nc1 a 0 {s} tc1=1m\n.ac lin 1 1g 1g\n.end\n", .{farads});
        const turn = omega * 1.1e-12;
        try testing.expectApproxEqRel(1.0 / (1.0 + turn * turn), try at(try only(a, text), 0, "v(a)"), 1e-7);
    }
    for ([_][2][]const u8{
        .{ "r1 a 0 '1k*(1+v(a))' dtemp=20", "'temp' and 'dtemp' of an element by formula are left out" },
        .{ "c1 a 0 q='1p*v(a)' tc1=1m", "ngspice 47 divides by them" },
        .{ ".model poly r tc1=1m\nr1 a 0 poly r='1k*(1+v(a))'", "coefficients of its .model do not reach" },
        .{ "b1 a 0 i=1m*v(a) tc1=1m\n.options tnom=25", "count from tnom" },
    }) |case| {
        const deck = try std.fmt.allocPrint(a, "said\n.temp 127\nv1 a 0 1\n{s}\n.op\n.end\n", .{case[0]});
        var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
        defer pool.deinit(testing.allocator);
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        var read = try frontend.readText(testing.allocator, testing.io, &pool, &notes, "deck", deck);
        defer read.deinit();
        var memory: run.Memory = .init(testing.allocator, testing.io);
        defer memory.deinit();
        _ = try read.simulate(&memory, a, testing.io, &pool, &notes, &machine, Unpinned{});
        errdefer for (notes.rows.items) |note| std.debug.print("{s}\n", .{note.text});
        try testing.expect(for (notes.rows.items) |note| {
            if (std.mem.find(u8, note.text, case[1]) != null) break true;
        } else false);
    }
}

test "an E by value gives volts in each of its spellings, and a B's current is an answer" {
    // Oracle: by hand, v(x) = 1.5: twice its square is 4.5 V, into 1 kohm.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const result = try only(arena.allocator(), "volts\n" ++ rest ++ "vx x 0 1.5\ne1 a 0 value={2*v(x)*v(x)}\ne2 b 0 vol='2*v(x)^2'\nb3 c 0 v=2*v(x)^2\nra a 0 1k\nrb b 0 1k\nrc c 0 1k\n.op\n.end\n");
    for ([_][]const u8{ "v(a)", "v(b)", "v(c)" }) |name| try testing.expectApproxEqRel(4.5, try at(result, 0, name), 1e-12);
    for ([_][]const u8{ "i(e1)", "i(e2)", "i(b3)" }) |name| try testing.expectApproxEqRel(-4.5e-3, try at(result, 0, name), 1e-9);
}

test "a resistor that follows the circuit says that it makes no noise, and is refused where noise is asked of it" {
    // Oracle: ngspice's rule for such a resistor (`inpcom.c`), whose silence is told (DECISIONS NL9).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    if (!@hasField(device.Kind, "bsource")) return error.SkipZigTest;
    const deck = "noise\nv1 a 0 1 ac 1\nr1 a b 1k\nr2 b 0 '1k*(1+0.1*v(b))'{s}\n.noise v(b) v1 dec 1 1k 10k\n.end\n";
    var said: std.ArrayList(u8) = .empty;
    try testing.expectError(error.Refused, answer(arena.allocator(), try std.fmt.allocPrint(arena.allocator(), deck, .{" noisy=1"}), &said));
    try testing.expect(std.mem.indexOf(u8, said.items, "the noise of a resistor that follows") != null);
    const quiet = try answer(arena.allocator(), try std.fmt.allocPrint(arena.allocator(), deck, .{""}), &said);
    // `r1` alone makes noise: 4 k T / 1k into its own conductance and the slope of `v / (1k (1 + 0.1 v))` at v, where
    // `(1 - v) (1 + 0.1 v) = v`.
    const v = (-1.9 + @sqrt(1.9 * 1.9 + 0.4)) / 0.2;
    const conductance = 1e-3 + 1e-3 / ((1 + 0.1 * v) * (1 + 0.1 * v));
    const wanted = @sqrt(4 * 1.380649e-23 * 300.15 * 1e-3) / conductance;
    try testing.expectApproxEqRel(wanted, try at(quiet.results[0], 0, "onoise_spectrum"), 1e-5);
}

test "a capacitor by formula gives back the charge it took, written as a charge or as farads" {
    // Oracle: the fixture for a charge; for farads by hand, the integral of the text over the voltage: 1p (v + 0.25 v^2)
    // is 3 pC at 2 V and 1p (0.5 v + 0.15 (ln cosh(2 v - 1) - ln cosh 1)) is 1.28133 pC. Nothing is left at the end.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Case = struct { text: []const u8, top: f64 };
    var cases: std.ArrayList(Case) = .empty;
    for (fixture.charges) |charge| try cases.append(arena.allocator(), .{ .text = charge.text, .top = charge.top });
    const step = 0.5 * 2 + 0.15 * (@log(std.math.cosh(@as(f64, 3))) - @log(std.math.cosh(@as(f64, 1))));
    try cases.appendSlice(arena.allocator(), &.{ .{ .text = "c='1p*(1+0.5*v(a))'", .top = 3e-12 }, .{ .text = "'1p*(0.5+0.3*tanh(2*v(a)-1))'", .top = step * 1e-12 }, .{ .text = "c='1p*(0.5+0.3*tanh(1-2*v(0,a)*(-1)))' m=2", .top = 2e-12 * (1 - 0.15 * (@log(std.math.cosh(@as(f64, 3))) - @log(std.math.cosh(@as(f64, 1))))) } });
    for (cases.items) |case| {
        errdefer std.debug.print("{s}\n", .{case.text});
        // The current through `vm` runs into 1 pF: its volts are picocoulombs.
        const text = try std.fmt.allocPrint(arena.allocator(), "charge\n.options reltol=1e-6 abstol=1e-16 vntol=1e-9 chgtol=1e-20\nva s 0 pulse(0 2 10n 50n 50n 40n 1)\nvm s a 0\nvk k 0 1.5\nrk k 0 1k\nc1 a 0 {s}\nf1 0 w vm 1\ncw w 0 1p\nrw w 0 1e11\n.tran 1n 200n\n.end\n", .{case.text});
        const result = try only(arena.allocator(), text);
        var top: f64 = 0;
        for (0..result.npoints) |point| if (result.data[point * result.varnames.len] < 90e-9) {
            top = try at(result, point, "v(w)");
        };
        try testing.expectApproxEqRel(case.top, 1e-12 * top, 1e-5);
        try testing.expectApproxEqAbs(0, 1e-12 * try at(result, result.npoints - 1, "v(w)"), 1e-5 * case.top);
    }
}

test "a formula follows the current of a voltage source" {
    // Oracle: by hand: 2 V over 1 ohm draw 2 A out of the plus of `v1`, which `i(v1)` counts from plus to minus: -2.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const result = try only(arena.allocator(), "current\nv1 a 0 2\nr1 a 0 1\nb1 c 0 v=3*i(v1)+v(a)\nr2 c 0 1k\nb2 d 0 i=i(v1)*i(v1)\nr3 d 0 1\n.op\n");
    try testing.expectApproxEqRel(-4, try at(result, 0, "v(c)"), 1e-9);
    try testing.expectApproxEqRel(-4, try at(result, 0, "v(d)"), 1e-9);
    try testing.expectApproxEqRel(-2, try at(result, 0, "i(v1)"), 1e-9);
    // Each has the current of its own load and no other: 4 V over 1 kohm, out of its first node; an F has none to name.
    for ([_][]const u8{ "h1 y 0 v1 -2", "h1 y 0 poly(1) v1 0 -2", "e1 y 0 poly(1) a 0 0 2", "e1 y 0 a 0 2" }) |card| {
        const loaded = try only(arena.allocator(), try std.fmt.allocPrint(arena.allocator(), "own\nv1 a 0 2\nr1 a 0 1\n{s}\nr2 y 0 1k\n.op\n", .{card}));
        const own = if (card[0] == 'h') "i(h1)" else "i(e1)";
        try testing.expectApproxEqRel(-4e-3, try at(loaded, 0, own), 1e-6);
        try testing.expectEqual(4, loaded.varnames.len);
    }
    // Ohms of 3 less the amperes they draw at 1 V: `i (3 + i) = -1`.
    const ohms = try only(arena.allocator(), "ohms\nv1 a 0 1\nr1 a 0 r='3+i(v1)'\n.op\n" ++ rest);
    try testing.expectApproxEqRel((@sqrt(5.0) - 3) / 2.0, try at(ohms, 0, "i(v1)"), 1e-9);
}

test "the coefficients of a POLY stand in SPICE 2G6's order, on an E, F, G and H, in one card or in several" {
    // Oracle: the products of 2, 3 and 5 written out in that order, which ngspice's `spice2poly` keeps: a, b, c, a^2, ab, ...
    // An F or a G drives its amperes out of its first node: through 1 ohm to ground, minus that many volts.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const products = [_]f64{ 1, 2, 3, 5, 4, 6, 10, 9, 15, 25, 8, 12, 20, 18, 30, 50, 27, 45, 75, 125 };
    for ([_]usize{ 1, 2, 4, 7, 10, 20 }) |count| {
        var want: f64 = 0;
        var coefficients: std.ArrayList(u8) = .empty;
        for (products[0..count], 0..) |product, k| {
            const coefficient = 0.01 * @as(f64, @floatFromInt(k * k % 7 + 1));
            want += coefficient * product;
            try coefficients.print(a, " {d}", .{coefficient});
        }
        for ("eghf", [_]f64{ 1, -1, 1, -1 }) |letter, sign| {
            errdefer std.debug.print("{c} of {d} coefficients\n", .{ letter, count });
            const controls = if (letter == 'e' or letter == 'g') "a 0 (b,0) c,0" else "v1 v2 v3";
            try testing.expectApproxEqRel(sign * want, try beside(a, try std.fmt.allocPrint(a, "{c}9 o 0 poly(3) {s}{s}", .{ letter, controls, coefficients.items })), 1e-9);
        }
    }
    // Side by side, amperes add and volts are one; a pair may be written the other way round, `POLY 1` without brackets.
    try testing.expectApproxEqRel(-3 * 7, try beside(a, "g9 o 0 POLY 1 a 0 1 1 1 m=3"), 1e-9);
    try testing.expectApproxEqRel(7, try beside(a, "e9 o 0 poly(1) (0,a) 1, -1, 1 m=3"), 1e-9);
    // The slope is the polynomial's: of `1 + 2a + 3b + ab/2` by a, `2 + b/2`.
    const small = try only(a, "slope\nva a 0 2 ac 1\nvb b 0 3\ne1 o 0 poly(2) a 0 b 0 1 2 3 0 0.5\nr1 o 0 1\n.ac lin 1 1k 1k\n");
    try testing.expectApproxEqRel(3.5, try at(small, 0, "v(o)"), 1e-9);
}

test "a POLY of many controls and of a high order, and the one that is refused" {
    // Oracle: by hand: 40 volts of 2 V at 0.01 each over 0.5; the powers of 2 up to the twentieth, a millionth each.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ("egfh", [_]f64{ 1, -1, -1, 1 }) |letter, sign| {
        errdefer std.debug.print("{c}\n", .{letter});
        const control = if (letter == 'e' or letter == 'g') " a 0" else " v1";
        var card: std.ArrayList(u8) = .empty;
        try card.print(a, "{c}9 o 0 poly(40)", .{letter});
        for (0..40) |_| try card.appendSlice(a, control);
        try card.appendSlice(a, " 0.5");
        for (0..40) |_| try card.appendSlice(a, " 0.01");
        try testing.expectApproxEqRel(sign * (0.5 + 40 * 0.01 * 2), try beside(a, card.items), 1e-9);
        card.clearRetainingCapacity();
        try card.print(a, "{c}9 o 0 poly(1){s}", .{ letter, control });
        for (0..21) |_| try card.appendSlice(a, " 1u");
        try testing.expectApproxEqRel(sign * 1e-6 * ((1 << 21) - 1), try beside(a, card.items), 1e-9);
    }
    try refused(a, "e1 c 0 poly(2) a 0 1 2\nr1 c 0 1", "without coefficients");
    try refused(a, "e1 c 0 poly(2) a 0\nr1 c 0 1", "wants 2 pairs of nodes");
    try refused(a, "f1 c 0 poly(2) v1\nr1 c 0 1", "wants 2 voltage sources");
    try refused(a, "f1 c 0 poly(1) r9 0 1\nr1 c 0 1", "called 'r9'");
    try refused(a, "e1 c 0 poly(0) 1\nr1 c 0 1", "1 to 64");
    try refused(a, "e1 c 0 poly(1.5) a 0 1\nr1 c 0 1", "1 to 64");
    try refused(a, "e1 c 0 poly(65) a 0 1\nr1 c 0 1", "1 to 64");
    try refused(a, "e1 c 0 poly(1) a 0 1 2 tc1=3\nr1 c 0 1", "stand its numbers and 'm'");
    try refused(a, "e1 c 0 poly(1) a nowhere 1 2\nr1 c 0 1", "'nowhere'");
}

test "a TABLE goes through its pairs, turns each corner on a parabola as ngspice does, and stays level past its ends" {
    // Oracle: by hand from `cm_smooth_corner`: at a corner it misses by a quarter of its width times what the slope changes,
    // a width being a tenth of the shorter line beside it, or a thousandth where four nodes stand before `table`.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rows = " (0,0) (2,2) (6,0) (8,-4)";
    try testing.expectApproxEqRel(2 - 1.5 * 0.2 / 4.0, try beside(a, "e9 o 0 table {v(a)} =" ++ rows), 1e-9);
    try testing.expectApproxEqRel(1.5, try beside(a, "e9 o 0 table {v(b)}" ++ rows), 1e-9);
    try testing.expectApproxEqRel(-4, try beside(a, "e9 o 0 table = {v(b)*v(c)}" ++ rows), 1e-9);
    try testing.expectApproxEqAbs(0, try beside(a, "e9 o 0 table {v(a)-v(c)} ((0,0)(2,2)(6,0)(8,-4))"), 1e-12);
    try testing.expectApproxEqRel(-2 * 1.5, try beside(a, "g9 o 0 table {v(b)} ((0,0)(2,2)(6,0)(8,-4)) m=2"), 1e-9);
    try testing.expectApproxEqRel(2 - 1.5 * 0.002 / 4.0, try beside(a, "e9 o 0 a 0 table=(0,0,2,2,6,0,8,-4)"), 1e-9);
    try testing.expectApproxEqRel(7, try beside(a, "e9 o 0 table {v(a)} (1,7)"), 1e-9);
    try refused(a, "e1 c 0 table {v(a)} (0,0) (1,1) (1,2)\nr1 c 0 1", "from left to right");
    try refused(a, "e1 c 0 table {v(a)} (0,0) (1)\nr1 c 0 1", "pairs of numbers");
    try refused(a, "e1 c 0 table {v(a)}\nr1 c 0 1", "pairs of numbers");
}

test "a TABLE of any length has the corners of one" {
    // Oracle: by hand, as for a short one: 40 pairs of `x^2` with lines of 1, 2 and 3 V in turn. In the middle of a line the mean of
    // its ends, at a corner a quarter of its width times the change of the slope over the pair, a tenth of the shorter line wide.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var xs: [40]f64 = undefined;
    var x: f64 = -40;
    for (&xs, 0..) |*into, k| {
        into.* = x;
        x += @floatFromInt(k % 3 + 1);
    }
    var pairs: std.ArrayList(u8) = .empty;
    for (xs) |at_x| try pairs.print(a, " ({d},{d})", .{ at_x, at_x * at_x });
    var deck: std.ArrayList(u8) = .empty;
    try deck.appendSlice(a, "long table\n");
    for (0..79) |k| {
        const at_x = if (k % 2 == 0) xs[k / 2] else 0.5 * (xs[k / 2] + xs[k / 2 + 1]);
        try deck.print(a, "v{d} i{d} 0 {d}\ne{d} o{d} 0 table {{v(i{d})}} ={s}\nr{d} o{d} 0 1k\n", .{ k, k, at_x, k, k, k, pairs.items, k, k });
    }
    const result = try only(a, try std.mem.concat(a, u8, &.{ deck.items, ".op\n", rest }));
    for (0..79) |k| {
        errdefer std.debug.print("point {d}\n", .{k});
        const n = k / 2;
        const want = if (k % 2 == 1) 0.5 * (xs[n] * xs[n] + xs[n + 1] * xs[n + 1]) else corner: {
            const before = if (n > 0) xs[n] - xs[n - 1] else xs[n + 1] - xs[n];
            const behind = if (n < 39) xs[n + 1] - xs[n] else before;
            const lower = if (n > 0) xs[n] + xs[n - 1] else 0;
            const upper = if (n < 39) xs[n] + xs[n + 1] else 0;
            break :corner xs[n] * xs[n] + 0.1 * @min(before, behind) / 4 * (upper - lower);
        };
        try testing.expectApproxEqAbs(want, try at(result, 0, try std.fmt.allocPrint(a, "v(o{d})", .{k})), 1e-8);
    }
}

test "a current followed is that of its own call, and no result names what the reader put there" {
    // Oracle: by hand: each call squares the amperes of its own load, 1 and 2 A. No name of a result has a byte below a blank.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const body = "calls\n.subckt s in out\nvs in m 0\nr1 m 0 1\nf1 0 out poly(1) vs 0 0 1\nh1 u 0 poly(2) vs vs 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1 0.1\nr2 u 0 1k\nr3 out 0 1\n.ends\nv1 a 0 1 ac 1\nv2 b 0 2\nx1 a c s\nx2 b d s\n";
    const rest_of = try only(a, body ++ ".op\n");
    try testing.expectApproxEqRel(1, try at(rest_of, 0, "v(c)"), 1e-9);
    try testing.expectApproxEqRel(4, try at(rest_of, 0, "v(d)"), 1e-9);
    try testing.expectApproxEqRel(2.1, try at(rest_of, 0, "v(x1.u)"), 1e-9);
    for ([_][]const u8{ ".op\n", ".ac lin 1 1k 1k\n", ".noise v(c) v1 lin 1 1k 1k\n", ".sens v(c)\n", ".tran 1n 10n\n" }) |analysis| {
        var said: std.ArrayList(u8) = .empty;
        errdefer std.debug.print("{s}{s}\n", .{ analysis, said.items });
        const told = try answer(a, try std.mem.concat(a, u8, &.{ body, if (analysis[1] == 't') ".subckt k p q\nl1 p 0 1m\nl2 q 0 1m\nk1 l1 l2 0.5\n.ends\nx3 c d k\n" else "", analysis }), &said);
        for (told.results) |result| for (result.varnames, 0..) |name, column| {
            for (name) |byte| try testing.expect(byte > ' ');
            for (result.varnames[0..column]) |other| try testing.expect(!std.mem.eql(u8, name, other));
        };
    }
}

test "an op-amp in Boyle's form has the gain and the offset that its coefficients say" {
    // Oracle: by hand from them, half the pair alone and the base currents left out: the first stage turns volts at the input
    // into `alpha rc / (re + VT / Ie)` times as many at the collectors, `ga` and `fb` those into volts over 100 ohms, loaded; at
    // rest the input makes good what `gcm` takes of the volts at the emitters. ngspice 45: 184929 and 19.1985 uV, as here.
    if (!@hasField(device.Kind, "gummel_poon")) return error.SkipZigTest; // `-Dmodels=all` has it
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const body =
        \\op-amp
        \\.subckt opamp741 inp inn vcc vee out
        \\c1 11 12 8.661p
        \\c2 6 7 30p
        \\dc out 53 dx
        \\de 54 out dx
        \\dlp 90 91 dx
        \\dln 92 90 dx
        \\dp vee vcc dx
        \\egnd 99 0 poly(2) (vcc,0) (vee,0) 0 .5 .5
        \\fb 7 99 poly(5) vb vc ve vlp vln 0 10.61e6 -10e6 10e6 10e6 -10e6
        \\ga 6 0 11 12 188.5e-6
        \\gcm 0 6 10 99 5.961e-9
        \\iee 10 vee dc 15.16e-6
        \\hlim 90 0 vlim 1k
        \\q1 11 inn 13 qx
        \\q2 12 inp 14 qx
        \\r2 6 9 100e3
        \\rc1 vcc 11 5.305e3
        \\rc2 vcc 12 5.305e3
        \\re1 13 10 1.836e3
        \\re2 14 10 1.836e3
        \\ree 10 99 13.19e6
        \\ro1 8 out 50
        \\ro2 7 99 100
        \\rp vcc vee 18.16e3
        \\vb 9 0 dc 0
        \\vc vcc 53 dc 1
        \\ve 54 vee dc 1
        \\vlim 7 8 dc 0
        \\vlp 91 0 dc 40
        \\vln 0 92 dc 40
        \\.model dx d(is=800e-18 rs=1)
        \\.model qx npn(is=800e-18 bf=93.75)
        \\.ends
        \\vp p 0 15
        \\vn n 0 -15
        \\r1 a m 1k
        \\r2 m o 100k
        \\x1 0 m p n o opamp741
        \\rl o 0 2k
        \\.op
        \\
    ;
    var volts: [3][3]f64 = undefined;
    for (&volts, [_][]const u8{ "-1m", "0", "1m" }) |*found, input| {
        const result = try only(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ body, "vi a 0 ", input, "\n", rest }));
        for (found, [_][]const u8{ "v(m)", "v(o)", "v(x1.10)" }) |*value, name| value.* = try at(result, 0, name);
    }
    const emitters = volts[1][2];
    const each = (15.16e-6 + emitters / 13.19e6) / 2;
    const first = 93.75 / 94.75 * 5.305e3 / (1.836e3 + 0.0258649 / each);
    const load = 2e3 * 100e3 / 102e3;
    const second = 188.5e-6 * 10.61e6 * 100 * load / (150 + load);
    try testing.expectApproxEqRel(-first * second, (volts[2][1] - volts[0][1]) / (volts[2][0] - volts[0][0]), 5e-3);
    try testing.expectApproxEqRel(-5.961e-9 * emitters / (188.5e-6 * first), volts[1][0], 5e-3);
    try testing.expectApproxEqRel(-184929, (volts[2][1] - volts[0][1]) / (volts[2][0] - volts[0][0]), 1e-4);
}

test "PSpice's switch goes from its one resistance to the other by a cubic in the logarithm" {
    // Oracle: PSpice's Reference Guide, by hand: between `voff` and `von` the ohms are `exp(Lm + 3 Lr u / 2 - 2 Lr u^3)`, `Lm` the mean
    // of the two logarithms, `Lr` their difference, `u` the way from the middle over the whole. 1 V stands over the switch, so its
    // current is one over them; `ron` 1, `roff` 1e6 and 0 to 1 V where the card names none.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Case = struct { model: []const u8, control: f64, ohms: f64 };
    for ([_]Case{
        .{ .model = "ron=10 roff=1meg von=2 voff=1", .control = 0, .ohms = 1e6 },
        .{ .model = "ron=10 roff=1meg von=2 voff=1", .control = 1.5, .ohms = @sqrt(1e7) },
        .{ .model = "ron=10 roff=1meg von=2 voff=1", .control = 1.75, .ohms = @sqrt(1e7) * std.math.pow(f64, 1e-5, 1.5 * 0.25 - 2 * 0.25 * 0.25 * 0.25) },
        .{ .model = "ron=10 roff=1meg von=2 voff=1", .control = 9, .ohms = 10 },
        .{ .model = "ron=10 roff=1meg von=1 voff=2", .control = 1.25, .ohms = @sqrt(1e7) * std.math.pow(f64, 1e-5, 1.5 * 0.25 - 2 * 0.25 * 0.25 * 0.25) },
        .{ .model = "ron=10 roff=1meg von=1 voff=2", .control = 3, .ohms = 1e6 },
        .{ .model = "", .control = 0.5, .ohms = 1e3 },
    }) |case| {
        errdefer std.debug.print("{s} at {d} V\n", .{ case.model, case.control });
        const result = try only(a, try std.fmt.allocPrint(a, "switch\nv1 a 0 1\nvc c 0 {d}\ns1 a 0 c 0 sm\n.model sm vswitch({s})\n.op\n" ++ rest, .{ case.control, case.model }));
        try testing.expectApproxEqRel(-1 / case.ohms, try at(result, 0, "i(v1)"), 1e-9);
    }
    try refused(a, "s1 a 0 b 0 sm\n.model sm vswitch(vt=1 vh=0.1)", "'vt' of a model of type s is not built");
    try refused(a, "s1 a 0 b 0 sm\n.model sm vswitch(von=1 voff=1)", "two different volts");
    try refused(a, "s1 a 0 b 0 sm on\n.model sm vswitch(von=1)", "on");
}

test "two cards that end alike are two where their nodes differ" {
    // Oracle: the same deck with the second's end spelt otherwise, by which nothing joins the two; with the order turned round the first
    // is the other. And by hand what `espice` found: a half bridge of two switches of one model.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const models = ".model p{s} vswitch(ron=1 roff=1meg von=0.5 voff=-0.5)\n.model s{s} sw(vt=0.5 vh=0 ron=1 roff=1meg)\n.model c{s} csw(it=-1m ron=1 roff=1meg)\n.model d{s} d(is=1e-14)\n";
    const deck = "alike\nva a 0 1\nvb b 0 2\nvc c 0 -1\nvs s 0 0.3 ac 1\nr0 s 0 1k\nr1 a x 1k\nr2 b y 1k\nr3 x y 9k\nr4 u 0 1k\nr5 w 0 2k\nr6 u w 7k\n.model mm nmos(level=1 vto=0.1)\n" ++
        models ++ models ++ "{s}{s}\n{s}{s}\n{s}\n" ++ rest;
    for ([_][4][]const u8{
        .{ "s1 x 0 c 0", "s2 y 0 0 c", " pt", " pq" },
        .{ "s1 x 0 c 0", "s2 y 0 a 0", " pt", " pq" },
        .{ "s1 x y c x", "s2 y 0 x 0", " pt", " pq" },
        .{ "s1 x 0 x 0", "s2 y 0 c 0", " pt", " pq" },
        .{ "s1 x 0 c 0", "s2 y 0 a 0", " sm", " sn" },
        .{ "s1 x 0 0 c", "s2 0 y c 0", " sm", " sn" },
        .{ "e1 u 0 a 0", "e2 w 0 b x", " table=(0,0, 5,5)", " table=(0,0,  5,5)" },
        .{ "g1 u 0 a 0", "g2 w 0 0 b", " table=(0,0, 5,5)", " table=(0,0,  5,5)" },
        .{ "e1 u 0 a 0", "e2 w 0 b x", " 2", " 2.0" },
        .{ "g1 u 0 a 0", "g2 w 0 0 b", " 1m m=2", " 1m  m=2" },
        .{ "e1 u 0", "e2 w 0", " table {v(a,x)} = (0,0) (5,5)", " table {v(a,x)} =  (0,0) (5,5)" },
        .{ "e1 u 0", "e2 w x", " poly(2) a 0 b x 0 1 2", " poly(2) a 0 b x 0  1 2" },
        .{ "g1 u 0", "g2 0 w", " value={1m*v(a)*v(x)}", " value={1m*v(a)* v(x)}" },
        .{ "f1 u 0", "f2 0 w", " vs 2", " vs 2.0" },
        .{ "h1 u 0", "h2 w x", " poly(1) va 0 2", " poly(1) va 0  2" },
        .{ "h1 u 0", "h2 w x", " va 2", " va 2.0" },
        .{ "b1 u 0", "b2 w x", " v=v(a)+i(vb)", " v=v(a)+ i(vb)" },
        .{ "w1 x 0", "w2 0 y", " vs cm", " vs cn" },
        .{ "d1 x 0", "d2 0 y", " dm", " dn" },
        .{ "m1 x a 0 0", "m2 y b 0 c", " mm w=1u l=1u", " mm w=1u  l=1u" },
        .{ "t1 x 0 u 0", "t2 y 0 w 0", " z0=50 td=1n", " z0=50  td=1n" },
    }) |pair| for ([_][]const u8{ ".op", ".ac lin 1 1k 1k" }) |analysis| for (0..2) |turn| {
        const one, const other = .{ pair[turn], pair[1 - turn] };
        errdefer std.debug.print("{s} and {s}{s}, {s}\n", .{ one, other, pair[2], analysis });
        const joined = try only(a, try std.fmt.allocPrint(a, deck, .{ "t", "m", "m", "m", "q", "n", "n", "n", one, pair[2], other, pair[2], analysis }));
        const apart = try only(a, try std.fmt.allocPrint(a, deck, .{ "t", "m", "m", "m", "q", "n", "n", "n", one, pair[2], other, pair[3], analysis }));
        for (apart.varnames, joined.varnames) |due, name| try testing.expectEqualStrings(due, name);
        for (apart.data, joined.data) |due, found| try testing.expectApproxEqAbs(due, found, 1e-9 * @abs(due) + 1e-12);
    };
    const bridge = try only(a, "bridge\nv1 a 0 1\nvg g x 1\nvk k 0 -1\ns1 a x g x sm\ns2 x 0 k 0 sm\nr1 x 0 1meg\n.model sm vswitch(ron=1 roff=1meg von=0.5 voff=-0.5)\n.op\n");
    try testing.expectApproxEqAbs(1 - 2e-6, try at(bridge, 0, "v(x)"), 1e-8);
}

test "the words of PSpice's formulas" {
    // Oracle: by hand, at 85 degrees; `kT/q` with ngspice's constants. A deck's own parameter of the name goes before the word.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const deck = "words\n.temp 85\nv1 a 0 2\nv2 b 0 3\n{s}b1 c 0 v={s}\nr1 c 0 1k\n.op\n" ++ rest;
    for ([_]struct { []const u8, []const u8, f64 }{
        .{ "", "if(v(a)>v(b), 1, 7)", 7 },                     .{ "", "if(v(a)<=2 & v(b)>=3, 1, 7)", 1 },
        .{ "", "if((v(a)>9 | v(b)>2), 1, 7)", 1 },             .{ "", "if(v(a)>9||v(b)>9&&v(a)>1, 1, 7)", 7 },
        .{ "", "pwrs(-v(a), 3)+stp(v(b))+stp(-v(b))", -7 },     .{ ".param x={pwrs(-2,3)+stp(0)+stp(4)}\n", "x*v(a)", -14 },
        .{ "", "limit(10*v(a), -5, 5)", 5 },                   .{ "", "limit(-10*v(a), 5, -5)", -5 },
        .{ "", "limit(v(a), -v(b), v(b))", 2 },                .{ ".param x={limit(7,1,3)}\n", "x*v(a)", 6 },
        .{ "", "v(a)+1m*(temp-27)", 2 + 0.058 },               .{ "", "v(a)+vt", 2 + 358.15 * 8.6173303e-5 },
        .{ ".param temp=5 vt=0.25\n", "v(a)+temp+vt", 7.25 }, .{ ".param y={if(1>2,3,4)}\n", "y*v(a)", 8 },
    }) |case| {
        errdefer std.debug.print("{s}{s}\n", .{ case[0], case[1] });
        try testing.expectApproxEqRel(case[2], try at(try only(a, try std.fmt.allocPrint(a, deck, .{ case[0], case[1] })), 0, "v(c)"), 1e-9);
    }
}

test "a resistor by an exponential coefficient, and a noise at the absolute zero" {
    // Oracle: ngspice's `restemp.c` by hand: 1.01 to the power of percent times degrees, in the place of tc1 and tc2. At -273.15
    // degrees 4kT is 0: of two equal resistors one is left, half of the power.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "r1 a 0 m 1k\n.model m res(tce=9)", "r1 a 0 1k tce=9 tc1=5", "r1 a 0 m 1k tce=9\n.model m r(tce=3 tc1=1)" }) |card| {
        const result = try only(a, try std.fmt.allocPrint(a, "tce\n.temp 37\nv1 a 0 1\n{s}\n.op\n", .{card}));
        try testing.expectApproxEqRel(-1e-3 / std.math.pow(f64, 1.01, 90), try at(result, 0, "i(v1)"), 1e-9);
    }
    const deck = "cold\nv1 a 0 1 ac 1\nr1 a o 1k\nr2 o 0 q 1k\n.model q res({s})\n.noise v(o) v1 lin 1 1k 1k\n";
    const both = try at((try answerOf(a, try std.fmt.allocPrint(a, deck, .{""})))[0], 0, "onoise_spectrum");
    const one = try at((try answerOf(a, try std.fmt.allocPrint(a, deck, .{"t_abs=-273.15"})))[0], 0, "onoise_spectrum");
    try testing.expectApproxEqRel(both * @sqrt(0.5), one, 1e-6);
    try refused(a, "c1 a 0 1p tce=3", "a resistor's");
}

test "a model that is a kind of another says all that one says, and then its own" {
    // Oracle: the same circuit with the whole card written out: the same numbers, bit for bit.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const deck = "kind\nv1 a 0 0.7\nv2 b 0 3\nd1 a 0 mine\nd2 b a mine\n{s}\n.op\n";
    const whole = try only(a, try std.fmt.allocPrint(a, deck, .{".model mine d(is=2e-15 rs=7 n=1.1)"}));
    for ([_][]const u8{
        ".model base d(is=1e-15 rs=7 n=1.1)\n.model mine ako:base d(is=2e-15)",
        ".model mine ako:base (is=2e-15)\n.model base d(is=1e-15 rs=7 n=1.1)",
        ".model first d(is=5 rs=7)\n.model base ako:first d(is=4 n=1.1)\n.model mine AKO:BASE d is=2e-15",
    }) |cards| {
        errdefer std.debug.print("{s}\n", .{cards});
        try testing.expectEqualSlices(f64, whole.data, (try only(a, try std.fmt.allocPrint(a, deck, .{cards}))).data);
    }
    try refused(a, "d1 a 0 m\n.model m ako:none d(is=1)", "no .model is called 'none'");
    try refused(a, "d1 a 0 m\n.model m ako:n d(is=1)\n.model n ako:m d(is=1)", "a kind of each other");
}

test "a formula follows the current of an E, H, L or B, and of the source it drives itself" {
    // Oracle: by hand: 1 V over 1 ohm behind each; what drives a load has its current from its first node through itself, so minus the
    // load's. `5 + 10 i(e1)` over 10 ohms is 5 V behind 10 ohms, 2.5; the coil's 1 A is at rest what its resistor lets through.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]struct { []const u8, f64 }{
        .{ "e1 x 0 a 0 1\nr1 x 0 1\nb9 o 0 v=3*i(e1)", -3 },                 .{ "e1 x 0 value={v(a)}\nr1 x 0 1\nb9 o 0 v=3*i(e1)", -3 },
        .{ "vs a x 0\nr1 x 0 1\nh1 y 0 vs 2\nr2 y 0 1\nb9 o 0 v=3*i(h1)", -6 }, .{ "vs a x 0\nr1 x 0 1\nh1 y 0 poly(1) vs 0 2\nr2 y 0 1\nb9 o 0 v=3*i(h1)", -6 },
        .{ "l1 a x 1m\nr1 x 0 1\nb9 o 0 v=3*i(l1)", 3 },                     .{ "b1 x 0 v=v(a)\nr1 x 0 1\nb9 o 0 v=3*i(b1)", -3 },
        .{ "b1 0 x i=v(a)\nr1 x 0 1\nb9 o 0 v=3*i(b1)", 3 },                 .{ "e1 o 0 value={5+10*i(e1)}\nr1 o 0 10", 2.5 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const result = try only(a, try std.fmt.allocPrint(a, "currents\nv1 a 0 1\n{s}\nr9 o 0 1meg\n.op\n" ++ rest, .{case[0]}));
        // The megohm beside the ten ohms takes one part in a hundred thousand.
        try testing.expectApproxEqRel(case[1], try at(result, 0, "v(o)"), 1e-5);
    }
}

test "a part of a formula starts where the whole one would have it" {
    // Oracle: by hand: at a node that starts at 0 V instead a root of a part has no slope, and no operating point was found. The sums
    // are 1 at zero volts and 361 at 2 and 3; the first deck is what `espice` found: a part is the square of 0 V, and so all of it is 0, as in ngspice 45 and 47 with 27 for `temp`.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const found = "v={sqrt(abs(if(sqrt(abs(IF(ATAN(if(1 | (v(0,a)>0.523),v(0,a),v(0,a)))<=0.416,v(0,a),(IF(1<=-0.151,1,v(a))+v(0,a))))+0.1)<=-0.12,v(b),max(if((max(v(b),1)>0.51) | (((v(0,a)*V(a))-exp(-v(b)*v(b)))),((v(0,a)*V(a))-exp(-v(b)*v(b))),(if(v(b)>=0.143,(1k*v(b)),temp))),((if((if(v(b)>=0.953,v(0,a),1)>0.199) & (if(v(a)<0.545,v(b),1)>-0.206),if(v(a)<0.545,v(b),1),((v(0,a))**2)))**2)))))}";
    const one = try only(a, "found\nv1 a 0 0\nv2 b 0 1.99\nb2 o 0 " ++ found ++ "\nr2 o 0 1\n.op\n" ++ rest);
    try testing.expectApproxEqAbs(0, try at(one, 0, "v(o)"), 1e-9);
    for ([_][]const u8{ "sqrt({s})", "ln({s})", "1/({s})", "abs({s})**0.5", "log10(abs({s}))" }, [_]f64{ @sqrt(361.0), @log(361.0), 1.0 / 361.0, @sqrt(361.0), @log10(361.0) }) |form, due| {
        var sum: std.ArrayList(u8) = .empty;
        try sum.appendSlice(a, "1");
        for (0..60) |_| try sum.appendSlice(a, "+v(a)*v(b)");
        const text = try std.mem.replaceOwned(u8, a, form, "{s}", sum.items);
        errdefer std.debug.print("{s}\n", .{form});
        const result = try only(a, try std.fmt.allocPrint(a, "root\nv1 a 0 2\nv2 b 0 3\nb1 o 0 v={s}\nr1 o 0 1\n.op\n" ++ rest, .{text}));
        try testing.expectApproxEqRel(due, try at(result, 0, "v(o)"), 1e-9);
    }
}

test "a formula cut at a node has the slopes of the whole one" {
    // Oracle: the same formula where it just fits one card: rest, small signal, noise and sensitivity, column by column. The long one has
    // terms beside it that the circuit does move and that come to under 1e-200.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const formula = "tanh(v(a)*v(b))+exp(-v(a)/3)*sqrt(1+v(b)**2)+v(a)**3/(1+v(b)**2)+i(v2)*v(a)";
    var long: std.ArrayList(u8) = .empty;
    try long.appendSlice(a, formula);
    for (0..40) |k| try long.print(a, "+1e-2{d}*v(a)*v(b)", .{k + 10});
    for ([_][]const u8{ "v=1", "i=1m" }) |gives| for ([_][]const u8{ ".op", ".ac dec 1 1k 1meg", ".noise v(o) v1 dec 1 1k 10k", ".sens v(o)" }) |analysis| {
        const deck = "slopes\nv1 s 0 1.3 ac 1\nr1 s a 1k\nc1 a 0 1n\nv2 t 0 0.7\nr2 t b 2k\nr3 b a 5k\nb1 o 0 {s}*({s})\nr4 o 0 1k\nr5 o b 3k\n{s}\n" ++ rest;
        const whole = (try answerOf(a, try std.fmt.allocPrint(a, deck, .{ gives, formula, analysis })))[0];
        const cut = (try answerOf(a, try std.fmt.allocPrint(a, deck, .{ gives, long.items, analysis })))[0];
        try testing.expectEqual(whole.varnames.len, cut.varnames.len);
        for (whole.varnames, cut.varnames) |one, other| try testing.expectEqualStrings(one, other);
        for (whole.data, cut.data) |one, other| {
            errdefer std.debug.print("{s} {s}\n", .{ gives, analysis });
            try testing.expectApproxEqAbs(one, other, 1e-9 * @abs(one) + 1e-15);
        }
    };
}

test "a formula of any length: what one card has no room for has nodes of its own" {
    // Oracle: by hand: sums of products of 2 and 3 V; forty nodes of a chain of forty equal resistors under 41 V; a bound that is
    // itself long, read twice. Small signal: the slope, 60 v(b) = 180 for each of the 60 products.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var card: std.ArrayList(u8) = .empty;
    try card.appendSlice(a, "long\nv1 a 0 2 ac 1\nv2 b 0 3\nr1 c 0 1\nb1 c 0 v=1");
    for (0..60) |_| try card.appendSlice(a, "+v(a)*v(b)");
    try testing.expectApproxEqRel(361, try at(try only(a, try std.mem.concat(a, u8, &.{ card.items, "\n.op\n", rest })), 0, "v(c)"), 1e-9);
    try testing.expectApproxEqRel(180, try at(try only(a, try std.mem.concat(a, u8, &.{ card.items, "\n.ac lin 1 1k 1k\n", rest })), 0, "v(c)"), 1e-9);
    card.clearRetainingCapacity();
    try card.appendSlice(a, "chain\nv1 n0 0 41\n");
    for (0..41) |k| try card.print(a, "r{d} n{d} {s}{d} 1\n", .{ k, k, if (k == 40) "" else "n", if (k == 40) 0 else k + 1 });
    try card.appendSlice(a, "b1 c 0 i=0");
    for (0..41) |k| try card.print(a, "-v(n{d})", .{k});
    try card.appendSlice(a, "\nrc c 0 1\n.op\n" ++ rest);
    try testing.expectApproxEqRel(41 * 42 / 2, try at(try only(a, card.items), 0, "v(c)"), 1e-9);
    // A table that fills a card, of a long formula that is not 0 where all is: 300 pairs of a line of slope 2, 1 + 16 products of 6.
    card.clearRetainingCapacity();
    try card.appendSlice(a, "both\nv1 a 0 2\nv2 b 0 3\nr1 c 0 1\ne1 c 0 table {1");
    for (0..16) |_| try card.appendSlice(a, "+v(a)*v(b)");
    try card.appendSlice(a, "}");
    for (0..300) |k| try card.print(a, " ({d},{d})", .{ @as(i32, @intCast(k)) - 150, 2 * (@as(i32, @intCast(k)) - 150) });
    try card.appendSlice(a, "\n.op\n" ++ rest);
    try testing.expectApproxEqRel(194, try at(try only(a, card.items), 0, "v(c)"), 1e-9);
    card.clearRetainingCapacity();
    try card.appendSlice(a, "bound\nv1 a 0 2\nv2 b 0 3\nr1 c 0 1\nb1 c 0 v=limit(v(a)*1000, 0");
    for (0..12) |k| try card.print(a, "+{d}*v(a)", .{k});
    try card.appendSlice(a, ", v(b))\n.op\n" ++ rest);
    try testing.expectApproxEqRel(132, try at(try only(a, card.items), 0, "v(c)"), 1e-9);
}

test "what no card of a formula holds is refused by name" {
    // Oracle: `models/bsource.va`, by hand: no time, no whole powers of another voltage.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try refused(a, "b1 c 0 v=i(r9)\nr1 c 0 1", "L or B of this body is called 'r9'");
    try refused(a, "b1 c 0 v=v(nowhere)\nr1 c 0 1", "'nowhere'");
    try refused(a, "b1 c 0 v=v(a)^v(b)\nr1 c 0 1", "a power to what follows");
    try refused(a, "c1 a 0 c='1p*exp(v(a))'", "write the charge itself");
    try refused(a, "c1 a 0 c='1p*v(b)'", "write the charge itself");
    try refused(a, "l1 a c '1m*v(b)'\nr1 c 0 1", "inductance");
    try refused(a, "v2 c 0 dc '2*v(a)'\nr1 c 0 1", "not built here");
    // Request 73: the start does not reach that node, and a latch would rest between its states.
}

test "a root of a node that falls to zero: a source stands there after it, a load ends its run and says where" {
    // Oracle: for the source by hand, the root of what a voltage source sets, zero included. The node is at 0 V from
    // 1 us to 2 us, and the first guess of the step to it below by rounding, where the root is no number. For the load
    // ngspice 47, which stops with "Timestep too small" before its node is empty at 1 us (at 0.9914 us on its grid):
    // from any charge left Newton's tangent leads to below zero.
    if (!@hasField(device.Kind, "bsource")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try only(arena.allocator(), "root\nv1 a 0 pwl(0 1 1u 0 2u 0 3u 1)\nr1 a 0 1k\nb1 b 0 v=sqrt(v(a))\nr2 b 0 1k\n.tran 10n 3u\n");
    const points = root.data.len / root.varnames.len;
    for (0..points) |point| try testing.expectApproxEqAbs(@sqrt(try at(root, point, "v(a)")), try at(root, point, "v(b)"), 1e-6);
    try testing.expectEqual(@as(f64, 3e-6), try at(root, points - 1, "time"));

    var said: std.ArrayList(u8) = .empty;
    const load = try answer(arena.allocator(), "load\nv1 s 0 pwl(0 1 1u 0 3u 0)\nr1 s a 1k\nc1 a 0 1p\nb1 a 0 i=sqrt(v(a))*1m\n.tran 10n 3u\n", &said);
    try testing.expectEqual(1, load.results.len);
    try testing.expect(load.statuses[0] != .complete);
    const drained = load.results[0];
    const last = try at(drained, drained.data.len / drained.varnames.len - 1, "time");
    try testing.expect(last > 0.99e-6 and last <= 1e-6);
}

test "a run of a second that begins with a hundred edges in as many nanoseconds goes to its end" {
    // Oracle: by hand. The cell behind its pass gate holds what the last edges wrote, through a gate that inverts: the
    // input ends low, so the gate stands at 1.8 V, and the cell a threshold of 0.5 V under it. Over a thousand of
    // the steps are under 1,000 of the run's shortest, and none of them creeps.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(arena.allocator(), "burst\nvdd vdd 0 1.8\nvin in 0 pwl(0 0");
    for (0..100) |edge| try text.print(arena.allocator(), "\n+ {d}n {s} {d}.1n {s}", .{ edge + 1, if (edge % 2 == 0) "0" else "1.8", edge + 1, if (edge % 2 == 0) "1.8" else "0" });
    try text.appendSlice(arena.allocator(), ")\nm1 out in 0 0 n w=1u l=0.2u\nm2 out in vdd vdd p w=2u l=0.2u\nm3 cell vdd out 0 n w=1u l=0.2u\nc1 out 0 10f\nc2 cell 0 30f\n" ++
        ".model n nmos level=1 vto=0.5 kp=100u\n.model p pmos level=1 vto=-0.5 kp=40u\n.tran 20m 1\n");
    const held = try only(arena.allocator(), text.items);
    const points = held.data.len / held.varnames.len;
    try testing.expectEqual(@as(f64, 1), try at(held, points - 1, "time"));
    try testing.expectApproxEqAbs(@as(f64, 1.3), try at(held, points - 1, "v(cell)"), 0.01);
    try testing.expect(points > 1100);
}

test "a clock of 10 GHz with a switch that follows it, then held up to a second, goes to its end" {
    // Oracle: by hand. After 700 periods the input stays low, so the switch is open and its node at the supply, within SPICE's
    // reltol: the trapezoid's last ringing does not die where a step is far longer than the node's 2 ps. The first 10,000 steps, after
    // which the clock looks how far the run has come, are of some 4e-12 s, 20 of the run's shortest, and healthy.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(arena.allocator(), "clock\nvdd vdd 0 1.2\nvin in 0 pwl(0 0");
    for (0..700) |k| try text.print(arena.allocator(), "\n+ {d}p 0 {d}p 1.2 {d}p 1.2 {d}p 0", .{ 100 * k + 10, 100 * k + 11, 100 * k + 60, 100 * k + 61 });
    try text.appendSlice(arena.allocator(), ")\nrin in g 100\ncg g 0 5f\nr1 vdd s 1k\nc1 s 0 2f\ns1 s 0 g 0 w\n.model w sw vt=0.6 vh=0.05 ron=100 roff=1g\n.tran 20m 1\n");
    const held = try only(arena.allocator(), text.items);
    const points = held.data.len / held.varnames.len;
    try testing.expectEqual(@as(f64, 1), try at(held, points - 1, "time"));
    try testing.expectApproxEqRel(@as(f64, 1.2), try at(held, points - 1, "v(s)"), 1e-3);
    try testing.expect(points > 10_000);
}

test "a run of attoseconds, at its longest step all the way, goes to its end" {
    // Oracle: by hand, 1 ohm and 1e-21 F follow a sine of 2.5e17 Hz with 1.6e-3 of lag, so the ends are the sine's within that.
    // Its 12,000 steps of 1e-22 s are the longest it may take, though nothing else in the suite is that short.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const scaled = try only(arena.allocator(), "scaled\nv1 a 0 sin(0 1 2.5e17)\nr1 a b 1\nc1 b 0 1e-21\n.tran 1e-22 1.2e-18 0 1e-22\n");
    const points = scaled.data.len / scaled.varnames.len;
    try testing.expectEqual(@as(f64, 1.2e-18), try at(scaled, points - 1, "time"));
    try testing.expectApproxEqAbs(try at(scaled, points - 1, "v(a)"), try at(scaled, points - 1, "v(b)"), 2e-3);
    try testing.expect(points > 12_000);
}

test "a nodeset picks a latch's side even where a formula's source sets the node" {
    // Oracle: by hand, x = tanh(3 x) has 0 and 0.9949 for its solutions, and the latch stays at 0
    // only where nothing pushes it; ngspice 47 has 0.9949015 from a nodeset on both nodes or one,
    // whose volts are its first iterate (`cktic.c`). The hold there moves only the source's current.
    for ([_]struct { []const u8, f64 }{ .{ "", 0 }, .{ ".nodeset v(x)=1 v(y)=-1\n", 0.9949015 }, .{ ".nodeset v(x)=1\n", 0.9949015 }, .{ ".nodeset v(x)=-1 v(y)=1\n", -0.9949015 } }) |case| {
        errdefer std.debug.print("with '{s}'\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const text = try std.mem.concat(arena.allocator(), u8, &.{ "latch\nb1 x 0 v=-tanh(3*v(y))\nb2 y 0 v=-tanh(3*v(x))\nr1 x 0 1k\nr2 y 0 1k\n", case[0], ".op\n.end\n" });
        const result = try only(arena.allocator(), text);
        try testing.expectApproxEqAbs(case[1], try at(result, 0, "v(x)"), 2e-6);
        try testing.expectApproxEqAbs(-case[1], try at(result, 0, "v(y)"), 2e-6);
    }
}
