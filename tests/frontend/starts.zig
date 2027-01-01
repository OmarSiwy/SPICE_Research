//! Suite: where a capacitor and a coil start by their own `ic` when a transient has `uic`: alone, in chains, coupled, in a
//! call, beside an `.ic`; and what cannot start so. An `.ic` beside nodes that capacitors alone hold. And oscillators that nobody pushes.
//! Cites: ngspice 47 `spicelib/devices/cap/capload.c`, `ind/indload.c`; docs/DECISIONS.md NL32, T19, C24.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const frontend = @import("frontend");
const asks = @import("asked.zig");

// ---- private ----

/// The first plot of the deck `text`, run on one worker; in `arena`.
fn answer(arena: Allocator, notes: *frontend.Notes, text: []const u8) !core.Result {
    return (try asks.answerWith(arena, notes, text)).results[0];
}

/// `name` at `time`, on the straight line between the points around it.
fn at(wave: core.Result, name: []const u8, time: f64) !f64 {
    const width = wave.varnames.len;
    const column = for (wave.varnames, 0..) |one, row| {
        if (std.mem.eql(u8, one, name)) break row;
    } else return error.NoColumn;
    for (1..wave.npoints) |point| {
        const before, const here = .{ wave.data[(point - 1) * width ..][0..width], wave.data[point * width ..][0..width] };
        if (here[0] >= time) return before[column] + (here[column] - before[column]) * (time - before[0]) / (here[0] - before[0]);
    }
    return error.TooShort;
}

// ---- tests ----

test "an .ic holds its node beside nodes that capacitors alone hold, and they start without charge" {
    // Oracle: by hand. Two capacitors of 10n and 1n in a row divide what is held, 3 V or 1.2 V, by 11, or by 2 two alike; through a resistor and a coil between them as well.
    // Let go, v(a) goes from 3 V to its divider's 4.5 V by 500 ohm and 1n + 10n / 11. The transistor on such a gate takes kp w / 2 l (0.6 - 0.4)^2 = 8 uA. What is held on the
    // way between two capacitors is no island. ngspice 47 runs the first and drops the .ic: 4.5 V from the start.
    const Due = struct { []const u8, f64, f64 };
    const divider = "vcc vcc 0 9\nr2 vcc a 1k\nr3 a 0 1k\nc9 a 0 1n\n";
    const late = 4.5 - 1.5 * @exp(-1e-6 / (500 * (1e-9 + 1e-8 / 11.0)));
    for ([_]struct { []const u8, []const Due }{
        .{ divider ++ "c1 a t 10n\nc2 t 0 1n\n.ic v(a)=3\n", &.{ .{ "v(a)", 0, 3 }, .{ "v(t)", 0, 30.0 / 11.0 }, .{ "v(a)", 1e-6, late }, .{ "v(t)", 1e-6, late * 10 / 11.0 } } },
        .{ divider ++ "c1 a t 10n\nl1 t u 1n\nr1 u w 1m\nc2 w 0 1n\n.ic v(a)=3\n", &.{ .{ "v(t)", 0, 30.0 / 11.0 }, .{ "v(w)", 0, 30.0 / 11.0 } } },
        .{ divider ++ "c1 a t 10n\nc2 t 0 1n\n.ic v(t)=1\n", &.{ .{ "v(a)", 0, 4.5 }, .{ "v(t)", 0, 1 }, .{ "v(t)", 1e-6, 1 } } },
        .{ "vdd d 0 1.8\nrd d o 10k\nm1 o g 0 0 n w=2u l=1u\n.model n nmos level=1 vto=0.4 kp=200u\nra d a 1k\nca a 0 1n\nc1 a g 10f\nc2 g 0 10f\n.ic v(a)=1.2\n", &.{ .{ "v(a)", 0, 1.2 }, .{ "v(g)", 0, 0.6 }, .{ "v(o)", 0, 1.72 } } },
        .{ "vdd d 0 1.8\nr1 d q 20k\nr2 d p 20k\nm1 q p 0 0 n w=20u l=1u\nm2 p q 0 0 n w=20u l=1u\n.model n nmos level=1 vto=0.5 kp=100u\nc1 d g 10f\nc2 g 0 10f\n.ic v(q)=0 v(p)=1.8\n", &.{ .{ "v(q)", 0, 0 }, .{ "v(p)", 0, 1.8 }, .{ "v(g)", 0, 0.9 }, .{ "v(p)", 1e-6, 1.8 } } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const wave = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "held\n", case[0], ".tran 1n 2u 0 2n\n" }));
        for (case[1]) |due| try testing.expectApproxEqAbs(due[2], if (due[1] == 0) (try asks.at(wave, due[0], 0)).re else try at(wave, due[0], due[1]), 1e-4);
    }
}

test "a capacitor starts at its volts and a coil at its current" {
    // Oracle: the closed form exp(-t / tau) where there is one resistor and one that stores; else ngspice 47 with steps of
    // 1 ns and reltol=1e-6, which is within 6e-4 of the closed forms at 1 ns, its first step being by backward Euler.
    const Due = struct { []const u8, f64, f64 };
    const e = @exp(-0.5);
    for ([_]struct { []const u8, []const Due }{
        .{ "r1 a 0 1k\nc1 a 0 1n ic=2\n", &.{ .{ "v(a)", 0, 2 }, .{ "v(a)", 5e-7, 2 * e } } },
        .{ "r1 a 0 1k\nc1 0 a 1n ic=2\n", &.{ .{ "v(a)", 0, -2 }, .{ "v(a)", 5e-7, -2 * e } } },
        .{ "r1 a 0 1k\nr2 b 0 1k\nc1 a b 1n ic=2\n", &.{ .{ "v(a)", 1e-6, e }, .{ "v(b)", 1e-6, -e } } },
        .{ "r1 a 0 1k\nl1 a 0 1m ic=1m\n", &.{ .{ "i(l1)", 0, 1e-3 }, .{ "v(a)", 5e-7, -e } } },
        // One whose value is a step's.
        .{ "r1 a 0 1k\nc1 a 0 1n ic={p}\n.param p=1\n.step param p list 2 1\n", &.{ .{ "v(a)", 0, 2 }, .{ "v(a)", 5e-7, 2 * e } } },
        .{ "r1 a 0 1k\nr2 b 0 2k\nl1 a 0 1m ic=1m\nl2 b 0 4m\nk1 l1 l2 0.5\n", &.{
            .{ "i(l1)", 0, 1e-3 },               .{ "i(l2)", 0, 0 },                  .{ "v(a)", 5e-7, -5.2948040918e-1 }, .{ "v(b)", 5e-7, -2.0499665132e-1 },
            .{ "v(a)", 2e-6, -1.2438686650e-1 }, .{ "v(b)", 2e-6, -2.2330614712e-1 },
        } },
        // Both coils told, coupled loosely and so tightly that their currents are sensed by another source.
        .{ "r1 a 0 1k\nr2 b 0 2k\nl1 a 0 1m ic=1m\nl2 b 0 4m ic=-0.2m\nk1 l1 l2 0.5\n", &.{ .{ "v(a)", 5e-7, -4.88481e-1 }, .{ "v(b)", 5e-7, 8.87942e-2 }, .{ "i(l1)", 1e-7, 8.64097e-4 }, .{ "i(l2)", 1e-7, -1.57127e-4 } } },
        .{ "r1 a 0 1k\nr2 b 0 2k\nl1 a 0 1m ic=1m\nl2 b 0 4m ic=-0.2m\nk1 l1 l2 0.9\n", &.{ .{ "v(a)", 5e-7, -1.74580e-1 }, .{ "v(b)", 5e-7, -3.05368e-1 }, .{ "i(l1)", 1e-7, 5.62145e-4 }, .{ "i(l2)", 1e-7, 1.35437e-6 } } },
        .{ "r1 a 0 1k\nr2 b 0 2k\nl1 a 0 1m ic=1m\nl2 b 0 4m ic=-0.2m\nk1 l1 l2 1\n", &.{ .{ "v(a)", 5e-7, -1.69296e-1 }, .{ "v(b)", 5e-7, -3.38593e-1 }, .{ "i(l1)", 1e-7, 1.93443e-4 }, .{ "i(l2)", 1e-7, 1.93443e-4 } } },
        .{ "v1 vdd 0 5\nc1 vdd a 1n ic=1\nr1 a 0 1k\nc2 a b 1n ic=2\nr2 b 0 1k\n", &.{
            .{ "v(a)", 5e-7, 2.1924637764 }, .{ "v(b)", 5e-7, -1.4715913223e-1 }, .{ "v(a)", 2e-6, 9.4230456242e-1 }, .{ "v(b)", 2e-6, -5.5857946285e-1 },
        } },
        // The same, its cards the other way round: the chain is found from either end.
        .{ "r2 b 0 1k\nc2 a b 1n ic=2\nr1 a 0 1k\nc1 vdd a 1n ic=1\nv1 vdd 0 5\n", &.{ .{ "v(a)", 5e-7, 2.1924637764 }, .{ "v(b)", 2e-6, -5.5857946285e-1 } } },
        .{ ".ic v(top)=3\nx1 top out cell v0=0.5 m=2\n.subckt cell p q v0=0\nc1 p q 1n ic={v0+0.5}\nl1 q 0 1m ic={v0*1m}\nr1 q 0 1k\n.ends\nr1 top 0 1k\n", &.{
            .{ "v(top)", 5e-7, 5.4703855962e-1 }, .{ "v(out)", 5e-7, -3.2067622247e-1 }, .{ "v(out)", 2e-6, -3.8198714523e-2 },
        } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer for (notes.rows.items) |note| std.debug.print("{d}: {s}\n", .{ note.line, note.text });
        const wave = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "starts\n", case[0], ".option reltol=1e-5\n.tran 1n 2.1u 0 1n uic\n" }));
        for (case[1]) |due| {
            errdefer std.debug.print("{s} at {e}\n", .{ due[0], due[1] });
            const scale: f64 = if (due[0][0] == 'i') 1e-3 else 1;
            try testing.expectApproxEqAbs(due[2], try at(wave, due[0], due[1]), 1e-3 * scale);
        }
    }
}

test "the first instant is ngspice's whatever the capacitors say: silent, against each other, or turned round" {
    // Oracle: ngspice 47's first point of a run with steps of 1 ns. It keeps a charge a capacitor, `C ic`, 0 V for one that says
    // nothing, or the volts an `.ic` gives its nodes, and the first step shares them out. The first six are the stranger's.
    const loads = "ra a 0 100k\nrb b 0 100k\n";
    for ([_]struct { []const []const u8, []const []const u8, []const f64 }{
        .{ &.{ "v1 a 0 5\ncc a b 1n ic=5\ncp b 0 1n\n", "v1 a 0 5\ncc b a 1n ic=-5\ncp 0 b 1n\n", "cp b 0 1n\ncc a b 1n ic=5\nv1 a 0 5\n" }, &.{"v(b)"}, &.{0} },
        .{ &.{ "vdd s 0 5\ncc s a 1n ic=2\ncp a 0 1n\n", "vdd s 0 5\ncc a s 1n ic=-2\ncp a 0 1n\n", "cp 0 a 1n ic=0\ncc a s 1n ic=-2\nvdd s 0 5\n" }, &.{"v(a)"}, &.{1.5} },
        .{ &.{ "c1 a b 1n ic=2\nc2 b 0 1n\n", "c1 b a 1n ic=-2\nc2 b 0 1n\n", "c2 0 b 1n\nc1 b a 1n ic=-2\n" }, &.{ "v(a)", "v(b)" }, &.{ 2, 0 } },
        .{ &.{ "c1 a m 1n ic=1\nc2 m 0 1n\n", "c1 m a 1n ic=-1\nc2 m 0 1n\n" }, &.{"v(a)"}, &.{1} },
        .{ &.{ "cb a b 100n ic=5\ncs b 0 1n\n", "cb b a 100n ic=-5\ncs b 0 1n\n" }, &.{ "v(a)", "v(b)" }, &.{ 5, 0 } },
        .{ &.{ "vdd s 0 5\ncf a b 10p ic=-1\nc2 a 0 30p\nc3 b s 5p\n", "c3 s b 5p\nc2 0 a 30p\ncf b a 10p ic=1\nvdd s 0 5\n" }, &.{ "v(a)", "v(b)" }, &.{ 0.4, 2.6 } },
        // Side by side, a loop that does not close, and an `.ic` that says otherwise or speaks for the silent one.
        .{ &.{ "c1 a 0 1n ic=2\nc2 a 0 1n\n", "c2 0 a 1n\nc1 0 a 1n ic=-2\n" }, &.{"v(a)"}, &.{1} },
        .{ &.{ "c1 a 0 1n ic=2\nc2 a 0 3n ic=1\n", "c1 a 0 1n ic=2\nc2 0 a 1n ic=-1 m=3\n" }, &.{"v(a)"}, &.{1.25} },
        .{ &.{ "c1 a b 1n ic=2\nc2 b 0 1n ic=1\nc3 a 0 1n ic=2.5\n", "c3 0 a 1n ic=-2.5\nc1 b a 1n ic=-2\nc2 b 0 1n ic=1\n" }, &.{ "v(a)", "v(b)" }, &.{ 2.66666667, 0.83333333 } },
        .{ &.{".ic v(a)=1\nc1 a 0 1n ic=2\n"}, &.{"v(a)"}, &.{2} },
        .{ &.{".ic v(a)=1\nc1 a 0 1n ic=2\nc2 a 0 1n\n"}, &.{"v(a)"}, &.{1.5} },
        .{ &.{".ic v(a)=1 v(b)=3\nc1 a 0 1n ic=2\nc2 a b 1n\n"}, &.{ "v(a)", "v(b)" }, &.{ 2, 4 } },
    }) |case| for (case[0]) |cards| {
        errdefer std.debug.print("{s}\n", .{cards});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const wave = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "first\n", cards, loads, ".tran 1n 20n uic\n" }));
        for (case[1], case[2]) |name, due| try testing.expectApproxEqAbs(due, try at(wave, name, 0), 2e-5);
        try testing.expectEqual(0, notes.rows.items.len);
    };
}

test "without uic an ic is read and does nothing" {
    // Oracle: ngspice 47: the operating point, half of 1 V, stands.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const wave = try answer(arena.allocator(), &notes, "still\nv1 a 0 1\nr1 a b 1k\nr2 b 0 1k\nc1 b 0 1n ic=2\n.tran 1n 1u\n");
    for ([_]f64{ 0, 1e-6 }) |time| try testing.expectApproxEqAbs(0.5, try at(wave, "v(b)", time), 1e-9);
}

test "the balance of charge holds from an attofarad to a farad and along a thousand capacitors, or is refused" {
    // Oracle: by hand. Beside 1 F at 1 V two of 1 aF, the first told 2 V, share its strain: -0.5 V between them. In a ring of equal
    // capacitors with one told 2 V each takes an equal part of them. A chain of sizes at random over nine decades does not converge.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    const far = try answer(arena.allocator(), &notes, "far\nc1 a 0 1 ic=1\nc2 a b 1e-18 ic=2\nc3 b 0 1e-18\nr1 a 0 1g\n.tran 1n 20n uic\n");
    try testing.expectApproxEqAbs(1, try at(far, "v(a)", 0), 1e-6);
    try testing.expectApproxEqAbs(-0.5, try at(far, "v(b)", 0), 1e-3);
    const count = 1000;
    var ring: std.ArrayList(u8) = .empty;
    var wild: std.ArrayList(u8) = .empty;
    try ring.print(arena.allocator(), "ring\nc0 n1 0 1n\nr1 n1 0 1g\nc{d} n{d} 0 1n ic=2\n", .{ count, count });
    try wild.print(arena.allocator(), "wild\nc0 n1 0 1f\nr1 n1 0 1g\n", .{});
    var numbers: std.Random.DefaultPrng = .init(1);
    for (1..count) |k| {
        try ring.print(arena.allocator(), "c{d} n{d} n{d} 1n\n", .{ k, k + 1, k });
        try wild.print(arena.allocator(), "c{d} n{d} n{d} {e} ic={d}\n", .{ k, k + 1, k, std.math.pow(f64, 10, -9 - 9 * numbers.random().float(f64)), @intFromBool(k % 7 == 1) });
    }
    const wave = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ ring.items, ".save v(n1) v(n500) v(n1000)\n.tran 1n 20n uic\n" }));
    for ([_][]const u8{ "v(n1)", "v(n500)", "v(n1000)" }, [_]f64{ 1, 500, 1000 }) |name, k| try testing.expectApproxEqAbs(k * 2 / (count + 1), try at(wave, name, 0), 1e-5);
    try testing.expectEqual(0, notes.rows.items.len);
    try testing.expectError(error.Refused, answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ wild.items, ".tran 1n 20n uic\n" })));
    try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, "no volts were found that give the nodes the charge"));
}

test "an ic that counts for nothing is told, and one that cannot be is refused" {
    // Oracle: ngspice 47: without `uic` it starts from the operating point, without a word, and a capacitor by a formula from 0 V.
    for ([_]struct { []const u8, ?[]const u8, u32 }{
        .{ "c1 a 0 1n ic=2\nl1 a c 1u ic=1m\nr3 c 0 1\n.tran 1n 1u\n", "an element's 'ic' counts in a .tran with 'uic' alone", 3 },
        .{ "d1 a 0 dd ic=0.4\n.model dd d\n.tran 1n 1u\n", "an element's 'ic' counts in a .tran with 'uic' alone", 3 },
        .{ "t1 a 0 c 0 z0=50 td=1n ic=1,0,1,0\nr3 c 0 50\n.tran 1n 20n\n", "an element's 'ic' counts in a .tran with 'uic' alone", 3 },
        .{ "c1 a 0 1n ic=2\n.op\n", null, 0 },
        .{ "c1 a 0 c='1n+1p*v(a)' ic=2\n.tran 1n 1u uic\n", "the 'ic' of an element whose value is a formula", 3 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        _ = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "idle\nr1 a 0 1k\n", case[0] }));
        try testing.expectEqual(@intFromBool(case[1] != null), notes.rows.items.len);
        if (case[1]) |said| {
            try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, said));
            try testing.expectEqual(case[2], notes.rows.items[0].line);
        }
    }
    for ([_]struct { []const u8, []const u8 }{ .{ "d1 a 0 dd ic=0.4\n.model dd d\n", "under 'uic' an 'ic' is" }, .{ "r2 a 0 1k ic=1\n", "a resistor has no 'ic'" } }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "torn\nr1 a 0 1k\n", case[0], ".tran 1n 1u uic\n" })));
        try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, case[1]));
        try testing.expectEqual(3, notes.rows.items[0].line);
    }
}

test "the start cards of a subcircuit are of each of its calls, with that call's values" {
    // Oracle: ngspice 47 on these decks, its first instant (3.000014e-01 where 0.3 is written); of the latch by hand: the side named.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const body = "r1 in m 1k\nc1 m 0 1n\n";
    const Due = struct { []const u8, f64 };
    for ([_]struct { []const u8, []const Due, usize }{
        .{ "v1 a 0 1\nx1 a s\nx2 a s\n.subckt s in\n" ++ body ++ ".ic v(m)=0.3\n.ends\n.tran 10n 20n uic\n", &.{ .{ "v(x1.m)", 0.3 }, .{ "v(x2.m)", 0.3 } }, 0 },
        .{ "v1 a 0 1\nx1 a s\nx2 a s\n.subckt s in\n" ++ body ++ ".ic v(m)=0.3\n.ends\n.tran 10n 20n\n", &.{ .{ "v(x1.m)", 0.3 }, .{ "v(x2.m)", 0.3 } }, 0 },
        .{ "v1 a 0 1\nx1 a s k=0.2\nx2 a s k=0.4\n.subckt s in k=1\n" ++ body ++ ".ic v(m)={k}\n.ends\n.tran 10n 20n uic\n", &.{ .{ "v(x1.m)", 0.2 }, .{ "v(x2.m)", 0.4 } }, 0 },
        .{ "v1 a 0 1\nr0 a q 1k\nx1 q s\n.subckt s in\n" ++ body ++ "c2 in 0 1n\n.ic v(in)=0.25, v(m)=0.1\n.ends\n.tran 10n 20n uic\n", &.{ .{ "v(q)", 0.25 }, .{ "v(x1.m)", 0.1 } }, 0 },
        .{ "v1 a 0 1\nx1 a t\n.subckt t p\nx2 p s\n.ends\n.subckt s in\n" ++ body ++ ".ic v(m)=0.3 v(0)=5\n.ends\n.tran 10n 20n uic\n", &.{.{ "v(x1.x2.m)", 0.3 }}, 0 },
        // In a branch that the call chooses.
        .{ "v1 a 0 1\nx1 a s k=1\nx2 a s k=2\n.subckt s in k=0\n" ++ body ++ ".if (k>1)\n.ic v(m)=0.6\n.else\n.ic v(m)={0.2*k}\n.endif\n.ends\n.tran 10n 20n uic\n", &.{ .{ "v(x1.m)", 0.2 }, .{ "v(x2.m)", 0.6 } }, 0 },
        // One outside, later in the deck, goes before that of the call; told, for in ngspice an earlier one would not.
        .{ "v1 a 0 1\nx1 a s\nx2 a s\n.subckt s in\n" ++ body ++ ".ic v(m)=0.3\n.ends\n.ic v(x1.m)=0.7\n.tran 10n 20n uic\n", &.{ .{ "v(x1.m)", 0.7 }, .{ "v(x2.m)", 0.3 } }, 1 },
        // The same of a body in a body: the outer one's, before its calls or behind them.
        .{ "v1 a 0 1\nx1 a t\n.subckt t p\n.ic v(q)=0.6\nx2 p q s\n.ends\n.subckt s in m\n" ++ body ++ ".ic v(m)=0.3\n.ends\n.tran 10n 20n uic\n", &.{.{ "v(x1.q)", 0.6 }}, 1 },
        .{ "v1 a 0 1\nx1 a t\n.subckt t p\nx2 p q s\n.ic v(q)=0.6\n.ends\n.subckt s in m\n" ++ body ++ ".ic v(m)=0.3\n.ends\n.tran 10n 20n uic\n", &.{.{ "v(x1.q)", 0.6 }}, 1 },
        .{ "v1 p 0 2\nx1 p s\n.subckt s p\nr1 p a 1k\nr2 p b 1k\ns1 a 0 b 0 m\ns2 b 0 a 0 m\n.model m sw(vt=1 ron=1)\n.nodeset v(a)=2 v(b)=0\n.ends\n.tran 10n 20n\n", &.{ .{ "v(x1.a)", 2 }, .{ "v(x1.b)", 2.0 / 1001.0 } }, 0 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const wave = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "inner\n", case[0] }));
        for (case[1]) |due| {
            errdefer std.debug.print("{s}\n", .{due[0]});
            try testing.expectApproxEqAbs(due[1], wave.data[
                for (wave.varnames, 0..) |one, row| {
                    if (std.mem.eql(u8, one, due[0])) break row;
                } else return error.NoColumn
            ], 1e-5);
        }
        try testing.expectEqual(case[2], notes.warnings);
    }
    for ([_]struct { []const u8, []const u8 }{
        .{ ".ic v(q)=1", "no element of this subcircuit is at a node called 'q'" },
        .{ ".nodeset m=1", "this card is 'v(node)=value ...'" },
        .{ ".save v(m)", "'.save' inside a subcircuit" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "inner\nv1 a 0 1\nc9 q 0 1n\nx1 a s\n.subckt s in\n", body, case[0], "\n.ends\n.tran 10n 20n uic\n" })));
        const said = for (notes.rows.items) |note| {
            if (std.mem.indexOf(u8, note.text, case[1]) != null) break true;
        } else false;
        try testing.expect(said);
    }
}

test "the channel of a PSP with nine points inside follows its gate late, in time and in a small signal, and a period has the same delay" {
    // Oracle: ngspice 47 with the same two files through OSDI (VerA's `--emit-osdi`), at `reltol=1e-7`: a transistor of 10 um by 5 um whose gate rises in 50 ps, the
    // drain's current while the channel fills; without the delay it is -0.656 and -0.362 mA from 1.1 ns on. And at 10 GHz, where without it the current's
    // imaginary part is 25 and 12 times as large. Of the period: the settled transient. VerA's own models have no delay in time, and no build has them.
    if (!@hasField(@import("device").Kind, "psp103_nqs")) return;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Case = struct { []const u8, [4]f64, [2]f64 };
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    for ([_]Case{
        .{ "pspnqs103va", .{ 3.88608e-4, 3.61926e-5, -6.24197e-4, -6.55527e-4 }, .{ 1.021988034132e-4, 4.267108842713e-4 } },
        .{ "pspnqs104va", .{ 6.93287e-4, 7.23649e-6, -1.852651e-4, -3.549402e-4 }, .{ 2.166057824119e-5, 9.26684233916e-4 } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const card = try arena.allocator().print("late\n.model n {s} type=1 swnqs=9\nn1 d g 0 0 n w=10u l=5u\n", .{case[0]});
        const stepped = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ card, "vg g 0 pulse(0.2 1.5 1n 50p 50p 8n 20n)\nvd d 0 1\n.options reltol=1e-6\n.tran 10p 2.1n\n" }));
        for ([_]f64{ 1.05e-9, 1.2e-9, 1.5e-9, 2e-9 }, case[1]) |moment, want| try testing.expectApproxEqAbs(want, try at(stepped, "i(vd)", moment), 5e-7);
        const small = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ card, "vg g 0 dc 1 ac 1\nvd d 0 1\n.ac lin 1 10g 10g\n" }));
        const current = try asks.at(small, "i(vd)", 0);
        for ([_]f64{ current.re, current.im }, case[2]) |got, want| try testing.expectApproxEqAbs(want, got, 1e-9);
        const swung = try std.mem.concat(arena.allocator(), u8, &.{ card, "vg g 0 sin(0.8 0.6 500meg)\nvs s 0 1\nrd s d 1k\n.options reltol=1e-6\n" });
        const settled = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ swung, ".tran 5p 40n 37n 5p\n" }));
        const period = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ swung, ".pss 500meg 400\n" }));
        for ([_]f64{ 0.3e-9, 0.9e-9, 1.6e-9 }) |moment| try testing.expectApproxEqAbs(try at(settled, "v(d)", 38e-9 + moment), try at(period, "v(d)", moment), 2e-3);
    }
}

/// An n and a p card of level 1, and the supply `v`.
const square_law = ".model n nmos level=1 vto=0.5 kp=200u lambda=0.05 tox=4n cgso=0.3n cgdo=0.3n\n.model p pmos level=1 vto=-0.5 kp=80u lambda=0.05 tox=4n cgso=0.3n cgdo=0.3n\nvdd v 0 1.8\n";

/// `stages` inverters alike in a ring, each with 10 fF behind it.
fn ringOf(arena: Allocator, stages: usize) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    for (0..stages) |k| try text.writer.print("mp{0d} n{1d} n{0d} v v p w=2u l=0.18u\nmn{0d} n{1d} n{0d} 0 0 n w=1u l=0.18u\nc{0d} n{1d} 0 10f\n", .{ k, (k + 1) % stages });
    return text.written();
}

test "an oscillator that nobody pushes leaves its balance point, on one step at a time and on several" {
    // Oracle: ngspice 44.2 with reltol=1e-4, which starts each of them: the period between the first and the last rise through the middle in the last 40%.
    // Each stood still before T19: Newton finds the point where all currents balance to the last bit, and no step then moves anything.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const pair = "l1 v n0 2n\nl2 v n1 2n\nr1 v n0 2k\nr2 v n1 2k\nc1 n0 0 1p\nc2 n1 0 1p\nm1 n0 n1 t 0 n w=40u l=0.18u\nm2 n1 n0 t 0 n w=40u l=0.18u\nit t 0 3m\n";
    for ([_]struct { []const u8, []const u8, f64, f64 }{
        .{ try ringOf(arena.allocator(), 3), ".tran 2p 10n\n", 2.13874e-10, 1.7979 },
        .{ try ringOf(arena.allocator(), 5), ".tran 2p 16n\n", 3.71459e-10, 1.9052 },
        .{ pair, ".tran 2p 24n\n", 3.06978e-10, 5.0261 },
    }) |case| for ([_]u32{ 1, 4 }) |workers| {
        errdefer std.debug.print("{s}{s}", .{ case[0], case[1] });
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try std.mem.concat(arena.allocator(), u8, &.{ "unpushed\n", square_law, case[0], case[1], ".option reltol=1e-4\n.print tran v(n0)\n.end\n" });
        const wave = (try asks.answerBy(arena.allocator(), &notes, workers, text)).results[0];
        const column, const width = .{ try asks.columnOf(wave, "v(n0)"), wave.varnames.len };
        const late = wave.data[wave.npoints * 3 / 5 * width ..];
        var least = std.math.inf(f64);
        var most = -std.math.inf(f64);
        var at_row = column;
        while (at_row < late.len) : (at_row += width) least, most = .{ @min(least, late[at_row]), @max(most, late[at_row]) };
        try testing.expectApproxEqRel(case[3], most - least, 1e-2);
        const middle = (least + most) / 2;
        var rises: u32 = 0;
        var first: f64 = 0;
        var last: f64 = 0;
        at_row = width;
        while (at_row < late.len) : (at_row += width) {
            const before, const here = .{ late[at_row - width ..][0..width], late[at_row..][0..width] };
            if (before[column] >= middle or here[column] < middle) continue;
            last = before[0] + (here[0] - before[0]) * (middle - before[column]) / (here[column] - before[column]);
            if (rises == 0) first = last;
            rises += 1;
        }
        try testing.expect(rises > 10);
        try testing.expectApproxEqRel(case[2], (last - first) / @as(f64, @floatFromInt(rises - 1)), 1e-3);
    };
}

test "a source that holds a node with a large capacitor feels nothing of the start" {
    // Oracle: Kirchhoff. Nothing moves in this circuit, so each source's current is its first one, but for the last bit of 1.6 uC in a first step of 1e-14 s, 20 nA; a trace on 1 uF would be some 10 uA.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const wave = try answer(arena.allocator(), &notes, "held\n" ++ square_law ++ "mp o i v v p w=2u l=0.18u\nmn o i 0 0 n w=1u l=0.18u\nvi i 0 0.8\ncv v 0 1u\nci i 0 1u\ne1 q 0 i 0 2\nce q 0 1u\nrq q 0 1k\n" ++
        ".tran 1p 100p\n.print tran i(vdd) i(vi) i(e1)\n.end\n");
    const width = wave.varnames.len;
    for ([_][]const u8{ "i(vdd)", "i(vi)", "i(e1)" }) |name| {
        errdefer std.debug.print("{s}\n", .{name});
        const column = try asks.columnOf(wave, name);
        for (1..wave.npoints) |point| try testing.expectApproxEqAbs(wave.data[column], wave.data[point * width + column], 1e-7);
    }
}

test "a formula at exactly no volts, where its root ends, is asked nowhere else" {
    // Oracle: by hand. Everything rests at 0 V but the ring, which starts, and no node that a formula reads leaves its place: a root of a negative number is none, and the run would end there.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try asks.answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{
        "roots\n",                                                                                                                                                                  square_law, try ringOf(arena.allocator(), 3),
        "ra a 0 50\nca a 0 1p\nba a 0 i=sqrt(v(a))*1m\nrb b 0 50\ncb b 0 1p\nrc c 0 50\ncc c 0 1p\nbb b 0 i=sqrt(v(b)-v(c))*1m\n.tran 2p 10n\n.print tran v(a) v(b) v(n0)\n.end\n",
    }));
    try testing.expectEqual(.complete, told.statuses[0]);
    const wave = told.results[0];
    const width = wave.varnames.len;
    for ([_][]const u8{ "v(a)", "v(b)" }) |name| for (0..wave.npoints) |point| try testing.expectEqual(0, wave.data[point * width + try asks.columnOf(wave, name)]);
    const swings = try asks.columnOf(wave, "v(n0)");
    try testing.expect(@abs(wave.data[(wave.npoints - 1) * width + swings] - wave.data[swings]) > 0.1);
}
