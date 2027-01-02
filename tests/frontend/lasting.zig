//! Suite: a period that solves its equations and that no circuit keeps is told, by `.hb`, `.pss` and what stands on them, with the factor that a
//! push grows by; one that lasts is not.
//! Cites: docs/DECISIONS.md P25.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const frontend = @import("frontend");
const answerWith = @import("asked.zig").answerWith;
const longRing = @import("asked.zig").longRing;

// ---- private ----

/// `count` cells of `C x' = -own x - x^3 - feed v(s)` on 1 nF, each of which tells the line s its share of their sum, as `name`.
fn cells(comptime name: []const u8, comptime count: usize, comptime own: []const u8, comptime feed: []const u8) []const u8 {
    @setEvalBranchQuota(100_000);
    comptime var text: []const u8 = "";
    inline for (0..count) |k| {
        const x = std.fmt.comptimePrint("{s}{d}", .{ name, k });
        text = text ++ "c" ++ x ++ " x" ++ x ++ " 0 1n\nb" ++ x ++ " x" ++ x ++ " 0 i='" ++ own ++ "m*v(x" ++ x ++ ")+1m*v(x" ++ x ++ ")*v(x" ++ x ++ ")*v(x" ++ x ++ ")+" ++ feed ++ "m*v(s)'\nbs" ++ x ++ " 0 s i='" ++ std.fmt.comptimePrint("{d}", .{1.0 / @as(f64, count)}) ++ "m*v(x" ++ x ++ ")'\n";
    }
    return text;
}

test "a period that no circuit keeps is told with what a push of it grows by, and one that lasts is not" {
    // Oracle: by hand. A conductance of -g beside C takes a push by exp(g T / C) in a period: 1 mS, 1 us and 1 nF make it e, 2.718; 2 us 7.389; 100 nF 1.010; and 1 fF
    // exp(1e6), of which the trapezoid of 65 steps shows exp(4 * 65^2 / 1e6), 1.017. The same conductance above zero lasts.
    // One of -1 mS for half of the period and 3 mS for the other takes a push on 1 pF by exp(-1000) and lasts: but at 15 rates a step the trapezoid weighs the
    // half that grows three times the other. Turned about, 1 and -3 mS, on 500 pF, it is exp(2), 7.389, of which a few points of a square wave see over 7.
    // x'' + w^2 (1 + 0.2 sin 2 w t) x = 0 grows by exp(0.2 w t / 4), over a period of the pump exp(0.2 pi / 4) = 1.170, turned over (Mathieu, to first order in 0.2; scipy's
    // integrator says 1.16987). A tank that swings by itself has a value of one, its phase, and no other over it: with 1,024 steps a period that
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
        // Steps of unlike lengths, for a clock beside it.
        .{ "e behind edges\nvp p 0 pulse(0 1 0 1n 1n 300n 1u)\nrp p q 1k\ncq q 0 10p\n" ++ push ++ "g1 x 0 x 0 -1m\nc1 x 0 1n\n.pss 1meg 256\n", 1, &.{ kept, "v(x) grows 2.718 times in a period. Run a '.tran'" } },
        // Two lanes of one batch, one of them two periods of the drive long.
        .{ "e twice\n" ++ push ++ "g1 x 0 x 0 -1m\nc1 x 0 1n\n.pss 1meg 256\n.pss 500k 256\n", 2, &.{ "v(x) grows 2.718 times", "v(x) grows 7.389 times" } },
        // Four nodes that settle hide the one that does not, of which the start holds little: exp(0.368).
        .{ "hidden\n" ++ push ++ "g1 x 0 x 0 0.446m\nc1 x 0 1n\ng2 y 0 y 0 0.439m\nc2 y 0 1n\ng3 z 0 z 0 10m\nc3 z 0 1n\ng4 w 0 w 0 -0.368m\nc4 w 0 1n\ng5 u 0 u 0 0.337m\nc5 u 0 1n\n.hb 1meg 8\n", 1, &.{"v(w) grows 1.445 times"} },
        .{ "slow\n" ++ push ++ "g1 x 0 x 0 -1m\nc1 x 0 100n\n.hb 1meg 8\n", 1, &.{"v(x) grows 1.010 times"} },
        .{ "fast\n" ++ push ++ "g1 x 0 x 0 -1m\nc1 x 0 1f\n.hb 1meg 8\n", 1, &.{"v(x) grows over a million times"} },
        .{ "fast in steps\n" ++ push ++ "g1 x 0 x 0 -1m\nc1 x 0 1f\n.pss 1meg 256\n", 1, &.{"v(x) grows over a million times"} },
        .{ "lasts\n" ++ push ++ "g1 x 0 x 0 1m\nc1 x 0 1n\n.hb 1meg 8\n", 0, &.{} },
        .{ "lasts in steps\n" ++ push ++ "g1 x 0 x 0 1m\nc1 x 0 1n\n.pss 1meg 256\n", 0, &.{} },
        .{ "brought back\n" ++ pumped ++ "b1 x 0 i='v(x)*1m*(1+2*tanh(20*v(lo)))'\n.hb 1meg 8\n", 0, &.{} },
        // Not on 1 pF: 256 steps of a push that grows by exp(500) end 1e42 V from where they begin, and that is no period (P33).
        .{ "brought back in steps\n" ++ pumped ++ "c2 x 0 499p\nb1 x 0 i='v(x)*1m*(1+2*tanh(20*v(lo)))'\n.pss 1meg 256\n", 0, &.{} },
        .{ "let go\n" ++ pumped ++ "c2 x 0 499p\nb1 x 0 i='v(x)*1m*(-1+2*tanh(20*v(lo)))'\n.hb 1meg 8\n", 1, &.{"v(x) grows 7."} },
        .{ "pumped\nvp p 0 sin(0 1 1meg)\n" ++ push ++ "c1 x 0 1n\nc2 j 0 1n\ng2 0 j x 0 3.14159m\nb1 x 0 i='3.14159m*v(j)*(1+0.2*v(p))'\n.hb 1meg 8\n", 1, &.{"grows 1.170"} },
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

test "a long ring is not told that no circuit keeps its period" {
    // Oracle: what a ring is: it turns for ever. A push goes through 50 points of this period at first, which fall beside its 38 edges: it grew there, and
    // through all 150 it does not.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try answerWith(arena.allocator(), &notes, try arena.allocator().print("{s}.pss v(x0) 50.125313meg 150\n", .{try longRing(arena.allocator(), 19)}));
    try testing.expectEqual(.complete, told.statuses[0]);
    for (notes.rows.items) |note| if (std.mem.find(u8, note.text, "no circuit keeps it") != null) return error.Accused;
}

test "equal parts that a circuit is folded into are told to part from each other, and where that was not looked at the word says so" {
    // Oracle: by hand, and the circuit run whole. A line of 1 kohm carries the mean of the cells, so with s = m each cell has C x' = -own x - feed m: alike they go by
    // own + feed, against each other, where m is nothing, by own alone. At -0.5 mS and 2 mS on 1 nF and 1 us that is exp(-1.5) and exp(0.5), 1.649; at 0.5 mS both fall. Two kinds on one
    // line rest against each other in the same way, each by its own: exp(-0.4) and exp(0.25), 1.284.
    // Cells that a resistor of 2 kohm joins to their neighbours, in a ring of 32, are one piece whatever rests: they go by own + (1 - cos(2 pi / 32)) mS and more, 1.617 whole,
    // which nobody has looked at in the folded one.
    const line = "ik 0 s sin(0 1u 1meg)\nrs s 0 1k\n";
    const ring = comptime ring: {
        @setEvalBranchQuota(100_000);
        var text: []const u8 = cells("", 32, "-0.5", "2");
        for (0..32) |k| text = text ++ std.fmt.comptimePrint("rn{d} x{d} x{d} 2k\n", .{ k, k, (k + 1) % 32 });
        break :ring text;
    };
    const apart = "in one of equal parts against the others, grows ";
    const partly = "was not looked at in every way: '.option fold=0'";
    // A deck, what is said of it folded, and what of it whole; nothing for no word.
    const cases = [_]struct { []const u8, []const u8, []const u8 }{
        .{ "held\n" ++ line ++ comptime cells("", 30, "-0.5", "2"), apart ++ "1.649", "grows 1.649" },
        .{ "lasts\n" ++ line ++ comptime cells("", 30, "0.5", "2"), "", "" },
        .{ "two kinds\n" ++ line ++ comptime cells("a", 20, "0.4", "0.3") ++ cells("b", 18, "-0.25", "2"), apart ++ "1.284", "grows 1.284" },
        .{ "neighbours\n" ++ line ++ ring, partly, "grows 1.617" },
    };
    for (cases) |case| for ([_][]const u8{ ".hb 1meg 8\n", ".pss 1meg 128\n" }) |card| for ([_][]const u8{ "", ".option fold=0\n" }, [_][]const u8{ case[1], case[2] }) |option, due| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer std.debug.print("{s}{s}{s}\n", .{ case[0][0..std.mem.findScalar(u8, case[0], '\n').?], card, option });
        errdefer for (notes.rows.items) |note| std.debug.print("  {s}\n", .{note.text});
        const told = try answerWith(arena.allocator(), &notes, try arena.allocator().print("{s}{s}{s}", .{ case[0], option, card }));
        for (told.statuses) |status| try testing.expect(status == .complete);
        try testing.expectEqual(option.len == 0, told.folded != null);
        var said: usize = 0;
        for (notes.rows.items) |note| if (std.mem.find(u8, note.text, "a small push") != null) {
            said += 1;
            try testing.expect(due.len > 0 and std.mem.find(u8, note.text, due) != null);
        };
        try testing.expectEqual(@as(usize, @intFromBool(due.len > 0)), said);
    };
}
