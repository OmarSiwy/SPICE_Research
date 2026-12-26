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
        // One by a formula, and one whose value is a step's.
        .{ "r1 a 0 1k\nc1 a 0 c='1n+0*v(a)' ic=2\n", &.{ .{ "v(a)", 0, 2 }, .{ "v(a)", 5e-7, 2 * e } } },
        .{ "r1 a 0 1k\nc1 a 0 1n ic={p}\n.param p=1\n.step param p list 2 1\n", &.{ .{ "v(a)", 0, 2 }, .{ "v(a)", 5e-7, 2 * e } } },
        .{ "r1 a 0 1k\nr2 b 0 2k\nl1 a 0 1m ic=1m\nl2 b 0 4m\nk1 l1 l2 0.5\n", &.{
            .{ "i(l1)", 0, 1e-3 },               .{ "i(l2)", 0, 0 },                  .{ "v(a)", 5e-7, -5.2948040918e-1 }, .{ "v(b)", 5e-7, -2.0499665132e-1 },
            .{ "v(a)", 2e-6, -1.2438686650e-1 }, .{ "v(b)", 2e-6, -2.2330614712e-1 },
        } },
        .{ "v1 vdd 0 5\nc1 vdd a 1n ic=1\nr1 a 0 1k\nc2 a b 1n ic=2\nr2 b 0 1k\n", &.{
            .{ "v(a)", 5e-7, 2.1924637764 }, .{ "v(b)", 5e-7, -1.4715913223e-1 }, .{ "v(a)", 2e-6, 9.4230456242e-1 }, .{ "v(b)", 2e-6, -5.5857946285e-1 },
        } },
        // The same, its cards the other way round: the chain is found from either end.
        .{ "r2 b 0 1k\nc2 a b 1n ic=2\nr1 a 0 1k\nc1 vdd a 1n ic=1\nv1 vdd 0 5\n", &.{ .{ "v(a)", 5e-7, 2.1924637764 }, .{ "v(b)", 2e-6, -5.5857946285e-1 } } },
        .{ ".ic v(top)=3\nx1 top out cell v0=0.5 m=2\n.subckt cell p q v0=0\nc1 p q 1n ic={v0+0.5}\nl1 q 0 1m ic={v0*1m}\nr1 q 0 1k\n.ends\nr1 top 0 1k\n", &.{
            .{ "v(top)", 0, 3 }, .{ "v(top)", 5e-7, 5.4703855962e-1 }, .{ "v(out)", 5e-7, -3.2067622247e-1 }, .{ "v(out)", 2e-6, -3.8198714523e-2 },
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

test "without uic an ic is read and does nothing" {
    // Oracle: ngspice 47: the operating point, half of 1 V, stands.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const wave = try answer(arena.allocator(), &notes, "still\nv1 a 0 1\nr1 a b 1k\nr2 b 0 1k\nc1 b 0 1n ic=2\n.tran 1n 1u\n");
    for ([_]f64{ 0, 1e-6 }) |time| try testing.expectApproxEqAbs(0.5, try at(wave, "v(b)", time), 1e-9);
}

test "a capacitor that cannot start at its volts is refused by its line" {
    // Oracle: by hand, Kirchhoff's voltages around the loop. ngspice 47 starts the first at 1.5 V, a share of both charges.
    for ([_]struct { []const u8, []const u8, u32 }{
        .{ "c1 a 0 1n ic=2\nc2 a 0 1n ic=1\n", "this capacitor cannot start at 1 V", 4 },
        .{ "c1 a b 1n ic=2\nc2 b 0 1n ic=1\nc3 a 0 1n ic=2.5\n", "this capacitor cannot start at 2 V", 3 },
        .{ ".ic v(a)=1\nc1 a 0 1n ic=2\n", "this capacitor cannot start at 2 V", 4 },
        .{ "d1 a 0 dd ic=0.4\n.model dd d\n", "under 'uic' an 'ic' is", 3 },
        .{ "r2 a 0 1k ic=1\n", "a resistor has no 'ic'", 3 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try std.mem.concat(arena.allocator(), u8, &.{ "torn\nr1 a 0 1k\n", case[0], ".tran 1n 1u uic\n" });
        try testing.expectError(error.Refused, answer(arena.allocator(), &notes, text));
        try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, case[1]));
        try testing.expectEqual(case[2], notes.rows.items[0].line);
    }
}
