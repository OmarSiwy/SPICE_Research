//! Suite: where a capacitor and a coil start by their own `ic` when a transient has `uic`: alone, in chains, coupled, in a
//! call, beside an `.ic`; and what cannot start so.
//! Cites: ngspice 47 `spicelib/devices/cap/capload.c`, `ind/indload.c`; docs/DECISIONS.md NL32.
//!
//! Contents:
//! - `Unpinned.prepare(_: Unpinned, _: *run.Session) void`: leaves every choice to the planner.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");
const plan = @import("plan");
const run = @import("run");

const machine: plan.machine.Machine = .{ .host = .{ .name = "fixture" } };

const Unpinned = struct {
    pub fn prepare(_: Unpinned, _: *run.Session) void {}
};

// ---- private ----

/// The first plot of the deck `text`, run on one worker; in `arena`.
fn answer(arena: Allocator, notes: *frontend.Notes, text: []const u8) !core.Result {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var deck = try frontend.readText(gpa, testing.io, &pool, notes, "deck", text);
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    const told = try deck.simulate(&memory, arena, testing.io, &pool, notes, &machine, Unpinned{});
    return told.results[0];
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
            try testing.expectApproxEqAbs(due[1], wave.data[for (wave.varnames, 0..) |one, row| {
                if (std.mem.eql(u8, one, due[0])) break row;
            } else return error.NoColumn], 1e-5);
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
