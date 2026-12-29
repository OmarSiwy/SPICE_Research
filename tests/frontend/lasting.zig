//! Suite: a period that solves its equations and that no circuit keeps is told, by `.hb`, `.pss` and what stands on them, with the factor that a
//! push grows by; one that lasts is not.
//! Cites: docs/DECISIONS.md P25.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const frontend = @import("frontend");
const answerWith = @import("asked.zig").answerWith;

test "a period that no circuit keeps is told with what a push of it grows by, and one that lasts is not" {
    // Oracle: by hand. A conductance of -g beside C takes a push by exp(g T / C) in a period: 1 mS, 1 us and 1 nF make it e, 2.718; 2 us 7.389; 100 nF 1.010; and 1 fF
    // exp(1e6), of which the trapezoid of 65 steps shows exp(4 * 65^2 / 1e6), 1.017. The same conductance above zero lasts.
    // One of -1 mS for half of the period and 3 mS for the other takes a push on 1 pF by exp(-1000) and lasts: but at 15 rates a step the trapezoid weighs the
    // half that grows three times the other. Turned about, 1 and -3 mS, on 500 pF, it is exp(2), 7.389.
    // x'' + w^2 (1 + 0.2 sin 2 w t) x = 0 grows by exp(0.2 w t / 4), over a period of the pump exp(0.2 pi / 4) = 1.170, turned over (Mathieu, to first order in 0.2, the next
    // is its square over 32). A tank that swings by itself has a value of one, its phase, and no other over it: with 1,024 steps a period that
    // is off by a thousandth would grow fivefold.
    // Eight stages in a row, each of which hears the one before alone, have the values of the stages, exp(-0.01): what comes through a gain of 100 a stage is no growth.
    const push = "ik 0 x sin(0 1n 1meg)\n";
    const row = push ++ "r0 x 0 1k\nc0 x 0 100n\n" ++ comptime stages: {
        var text: []const u8 = "";
        for (0..8) |k| text = text ++ std.fmt.comptimePrint("g{d} 0 n{d} {s} 0 100m\nr{d} n{d} 0 1k\nc{d} n{d} 0 100n\n", .{ k + 1, k + 1, if (k == 0) "x" else std.fmt.comptimePrint("n{d}", .{k}), k + 1, k + 1, k + 1, k + 1 });
        break :stages text;
    };
    const pumped = "vl lo 0 sin(0 1 1meg)\n" ++ push ++ "c1 x 0 1p\n";
    const swing = "tank\nl1 x 0 25.33u\nc1 x 0 1n\nr1 x 0 10k\nb1 x 0 i='-7e-4*v(x)+8e-4*v(x)*v(x)*v(x)'\n.ic v(x)=0.5\n";
    const kept = "no circuit keeps it";
    // A deck, how many cards are told of such a period, and what is said.
    const cases = [_]struct { []const u8, usize, []const []const u8 }{
        .{ "e\n" ++ push ++ "g1 x 0 x 0 -1m\nc1 x 0 1n\n.hb 1meg 8\n", 1, &.{ kept, "a small push of v(x) grows 2.718 times in a period. Run a '.tran'" } },
        .{ "e in steps\n" ++ push ++ "g1 x 0 x 0 -1m\nc1 x 0 1n\n.pss 1meg 256\n", 1, &.{ kept, "v(x) grows 2.718 times in a period. Run a '.tran'" } },
        // Two lanes of one batch, one of them two periods of the drive long.
        .{ "e twice\n" ++ push ++ "g1 x 0 x 0 -1m\nc1 x 0 1n\n.pss 1meg 256\n.pss 500k 256\n", 2, &.{ "v(x) grows 2.718 times", "v(x) grows 7.389 times" } },
        .{ "slow\n" ++ push ++ "g1 x 0 x 0 -1m\nc1 x 0 100n\n.hb 1meg 8\n", 1, &.{"v(x) grows 1.010 times"} },
        .{ "fast\n" ++ push ++ "g1 x 0 x 0 -1m\nc1 x 0 1f\n.hb 1meg 8\n", 1, &.{"v(x) grows over a million times"} },
        .{ "fast in steps\n" ++ push ++ "g1 x 0 x 0 -1m\nc1 x 0 1f\n.pss 1meg 256\n", 1, &.{"v(x) grows over a million times"} },
        .{ "lasts\n" ++ push ++ "g1 x 0 x 0 1m\nc1 x 0 1n\n.hb 1meg 8\n", 0, &.{} },
        .{ "lasts in steps\n" ++ push ++ "g1 x 0 x 0 1m\nc1 x 0 1n\n.pss 1meg 256\n", 0, &.{} },
        .{ "brought back\n" ++ pumped ++ "b1 x 0 i='v(x)*1m*(1+2*tanh(20*v(lo)))'\n.hb 1meg 8\n", 0, &.{} },
        .{ "brought back in steps\n" ++ pumped ++ "b1 x 0 i='v(x)*1m*(1+2*tanh(20*v(lo)))'\n.pss 1meg 256\n", 0, &.{} },
        .{ "let go\n" ++ pumped ++ "c2 x 0 499p\nb1 x 0 i='v(x)*1m*(-1+2*tanh(20*v(lo)))'\n.hb 1meg 8\n", 1, &.{"v(x) grows 7.389 times"} },
        .{ "pumped\nvp p 0 sin(0 1 1meg)\n" ++ push ++ "c1 x 0 1n\nc2 j 0 1n\ng2 0 j x 0 3.14159m\nb1 x 0 i='3.14159m*v(j)*(1+0.2*v(p))'\n.hb 1meg 8\n", 1, &.{"grows 1.17"} },
        .{ "pumped in steps\nvp p 0 sin(0 1 1meg)\n" ++ push ++ "c1 x 0 1n\nc2 j 0 1n\ng2 0 j x 0 3.14159m\nb1 x 0 i='3.14159m*v(j)*(1+0.2*v(p))'\n.pss 1meg 256\n", 1, &.{ "grows 1.17", "turned over each time. What lasts may be two periods long: ask for half the tone" } },
        .{ "in a row\n" ++ row ++ ".hb 1meg 8\n", 0, &.{} },
        .{ swing ++ ".pss v(x) 1meg 1024\n", 0, &.{} },
        .{ swing ++ ".hb v(x) 1meg 8\n", 0, &.{} },
        .{ "used\nvs s 0 sin(0 1n 1meg) ac 1\nr1 s x 1k\nb1 x 0 i='-2m*v(x)+1m*v(x)*v(x)*v(x)'\nc1 x 0 1n\n.hb 1meg 8\n.hbac lin 1 1k 1k\n", 1, &.{ "grows 2.718 times", "this is about a period that solves the equations and that no circuit keeps: a small push of v(x) grows 2.718 times in a period" } },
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
        for (notes.rows.items) |note| said += @intFromBool(std.mem.find(u8, note.text, kept) != null);
        try testing.expectEqual(case[1], said);
        for (case[2]) |due| for (notes.rows.items) |note| {
            if (std.mem.find(u8, note.text, due) != null) break;
        } else return error.NotTold;
    }
}
