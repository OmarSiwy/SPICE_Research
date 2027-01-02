//! Suite: Monte Carlo and mismatch, from the deck to the table: what is
//! drawn once a run and what once a device, by which spread, that a run is
//! the same whoever computes it and whenever, and what is told.
//! Cites: ngspice 47 `frontend/numparam/xpressn.c` (`agauss`, `gauss`,
//! `aunif`, `unif`, `limit`); research/frontend/monte-carlo.md.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const frontend = @import("frontend");
const asks = @import("asked.zig");
const answerWith = asks.answerBy;

// ---- private ----

/// The one table of the deck `text`.
fn tableOf(arena: Allocator, text: []const u8) !core.Result {
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    const told = try answerWith(arena, &notes, 1, text);
    try testing.expectEqual(1, told.results.len);
    try testing.expectEqualStrings("Monte Carlo", told.results[0].plotname);
    return told.results[0];
}

/// Column `name` of `table`, a value a run; in `arena`.
fn column(arena: Allocator, table: core.Result, name: []const u8) ![]f64 {
    for (table.varnames, 0..) |varname, at| if (std.mem.eql(u8, varname, name)) {
        const values = try arena.alloc(f64, table.npoints);
        for (values, 0..) |*value, row| value.* = table.data[row * table.varnames.len + at];
        return values;
    };
    std.debug.print("no column '{s}'\n", .{name});
    return error.NoColumn;
}

/// Mean and sigma of `values`, held to `mean` and `sigma` within five errors of a sample: one test in two million fails by chance.
fn expectSpread(values: []const f64, mean: f64, sigma: f64) !void {
    const count: f64 = @floatFromInt(values.len);
    var sum: f64 = 0;
    for (values) |value| sum += value;
    var squares: f64 = 0;
    for (values) |value| squares += (value - sum / count) * (value - sum / count);
    errdefer std.debug.print("mean {e}, sigma {e}, not {e} and {e}\n", .{ sum / count, @sqrt(squares / (count - 1)), mean, sigma });
    try testing.expect(@abs(sum / count - mean) <= 5 * sigma / @sqrt(count));
    try testing.expect(@abs(@sqrt(squares / (count - 1)) - sigma) <= 5 * sigma / @sqrt(2 * count));
}

// ---- tests ----

test "each function draws with ngspice's spread" {
    // Oracle: ngspice's formulas, by hand: agauss(m, a, s) has the sigma a / s, gauss(m, r, s) m r / s, aunif(m, a) is
    // even in m +- a, whose sigma is a / sqrt(3), unif(m, r) the same with m r, and limit(m, a) is m + a or m - a.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "spreads\n.param g=agauss(2,0.3,3) h=gauss(2,0.3,3) u=aunif(2,0.3) w=unif(2,0.1) l=limit(2,0.3)\n" ++
        "v1 a 0 {g}\nv2 b 0 {h}\nv3 c 0 {u}\nv4 d 0 {w}\nv5 e 0 {l}\nr1 a b 1\nr2 c d 1\nr3 e 0 1\n.op\n.mc 2000\n";
    const table = try tableOf(arena.allocator(), deck);
    try testing.expectEqual(2000, table.npoints);
    const third = 1.0 / @sqrt(3.0);
    for ([_][]const u8{ "v(a)", "v(b)", "v(c)", "v(d)", "v(e)" }, [_]f64{ 0.1, 0.2, 0.3 * third, 0.2 * third, 0.3 }) |name, sigma| {
        errdefer std.debug.print("{s}\n", .{name});
        try expectSpread(try column(arena.allocator(), table, name), 2, sigma);
    }
    for (try column(arena.allocator(), table, "v(e)")) |value| try testing.expect(value == 1.7 or value == 2.3);
    for (try column(arena.allocator(), table, "v(c)")) |value| try testing.expect(@abs(value - 2) <= 0.3);
    for (try column(arena.allocator(), table, "run"), 0..) |value, due| try testing.expectEqual(@as(f64, @floatFromInt(due)), value);
}

test "a parameter of the deck is drawn once a run, one of a subcircuit once a call" {
    // Oracle: by hand. Two cells of 1 mA through 1 k: what the deck draws moves both alike, so their difference is still;
    // what each cell draws moves them apart, by sqrt(2) of one's spread; an m= is one device drawn once.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "cells\n.param chip=agauss(0,10,1)\n.subckt cell a w=1\n.param own=agauss(0,50,1)\ni1 0 a 1m\nr1 a 0 '1k+chip+own/sqrt(w)'\n.ends\n" ++
        "x1 a cell\nx2 b cell\nx3 c cell w=4\nx4 d cell w=4\n.op\n.mc 2000\n";
    const table = try tableOf(arena.allocator(), deck);
    var cells: [4][]f64 = undefined;
    for (&cells, [_][]const u8{ "v(a)", "v(b)", "v(c)", "v(d)" }) |*cell, name| cell.* = try column(arena.allocator(), table, name);
    try expectSpread(cells[0], 1, @sqrt(0.05 * 0.05 + 0.01 * 0.01));
    const apart = try arena.allocator().alloc(f64, cells[0].len);
    for (apart, cells[0], cells[1]) |*into, one, two| into.* = one - two;
    try expectSpread(apart, 0, 0.05 * @sqrt(2.0));
    for (apart, cells[2], cells[3]) |*into, one, two| into.* = one - two;
    try expectSpread(apart, 0, 0.025 * @sqrt(2.0));
    const together = try tableOf(arena.allocator(), "chip\n.param chip=agauss(0,10,1)\n.subckt cell a\ni1 0 a 1m\nr1 a 0 '1k+chip'\n.ends\nx1 a cell\nx2 b cell\n.op\n.mc 50\n");
    for (try column(arena.allocator(), together, "v(a)"), try column(arena.allocator(), together, "v(b)")) |one, two| try testing.expectEqual(one, two);
}

test "a run is itself: on any workers, alone, and beside other cards" {
    // Oracle: the same deck. A draw hangs on the seed, the run and the names of what it is for, and on nothing else.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "same\n.subckt cell a\ni1 0 a 1m\nr1 a 0 {agauss(1k,50,1)}\nr2 a 0 {agauss(1k,50,1)}\n.ends\nx1 a cell\nx2 b cell\n.op\n";
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const text = struct {
        fn of(gpa: Allocator, before: []const u8, card: []const u8) ![]const u8 {
            return std.mem.concat(gpa, u8, &.{ before, card });
        }
    }.of;
    const one = (try answerWith(arena.allocator(), &notes, 1, try text(arena.allocator(), deck, ".mc 40\n"))).results[0];
    const eight = (try answerWith(arena.allocator(), &notes, 8, try text(arena.allocator(), deck, ".mc 40\n"))).results[0];
    try testing.expectEqualSlices(f64, one.data, eight.data);
    const alone = (try answerWith(arena.allocator(), &notes, 1, try text(arena.allocator(), deck, ".mc 1 first=16\n"))).results[0];
    try testing.expectEqualSlices(f64, one.data[16 * one.varnames.len ..][0..one.varnames.len], alone.data);
    const other = (try answerWith(arena.allocator(), &notes, 1, try text(arena.allocator(), deck, ".mc 40 seed=2\n"))).results[0];
    try testing.expect(!std.mem.eql(f64, one.data, other.data));
    const beside = (try answerWith(arena.allocator(), &notes, 1, "same\nr9 z 0 5\nv9 z 0 {agauss(1,1,1)}\n.subckt cell a\ni1 0 a 1m\nr1 a 0 {agauss(1k,50,1)}\nr2 a 0 {agauss(1k,50,1)}\n.ends\nx0 y cell\nx1 a cell\nx2 b cell\n.op\n.mc 40\n")).results[0];
    try testing.expectEqualSlices(f64, try column(arena.allocator(), one, "v(b)"), try column(arena.allocator(), beside, "v(b)"));
    // Runs of transistors start at a point that is worked out before them, and it is the same whichever of them the deck asks for
    // (`limit` draws one end of a range, so that two undrawn circuits would be far apart).
    const bent = "a follower\n.model n nmos level=54 version=4.8 toxe=4n vth0=0.45 rdsw=150\n.model p pmos level=54 version=4.8 toxe=4n vth0=-0.45 rdsw=300\n" ++
        ".subckt t d g s b w=1\nmn d g s b n w={w*1u} l=0.5u delvto={agauss(0,3m,1)}\n.ends\n.subckt u d g s b w=1\nmp d g s b p w={w*1u} l=0.5u delvto={agauss(0,3m,1)}\n.ends\n" ++
        "vdd v 0 1.8\nvin i 0 {limit(0.7,50m)}\niref b 0 {limit(10u,3u)}\nx8 b b v v u w=10\nx5 s b v v u w=20\nx7 o b v v u w=80\nx1 c o s v u w=40\nx2 e i s v u w=40\nx3 c c 0 0 t w=10\nx4 e c 0 0 t w=10\nx6 o e 0 0 t w=40\n.op\n";
    const all = (try answerWith(arena.allocator(), &notes, 1, try text(arena.allocator(), bent, ".mc 90\n"))).results[0];
    const last = (try answerWith(arena.allocator(), &notes, 3, try text(arena.allocator(), bent, ".mc 41 first=30\n"))).results[0];
    try testing.expectEqualSlices(u64, @ptrCast(all.data[30 * all.varnames.len ..][0 .. 41 * all.varnames.len]), @ptrCast(last.data));
    // Two resistors of one text in one cell are two draws.
    const cell = try column(arena.allocator(), one, "v(a)");
    var differ = false;
    for (cell) |value| differ = differ or @abs(value - cell[0]) > 1e-6;
    try testing.expect(differ);
}

test "runs side by side come to the same bytes at any number, a table, waves, steps and what is said" {
    // Oracle: one worker, one run after the other. Bit for bit, names and notes with them.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const cell = "side\n.param r=1k\n.subckt cell a\nr1 a b {agauss(r,50,1)}\nc1 b 0 {agauss(1n,30p,1)}\n.ends\nv1 a 0 pulse(0 1 0 1p 1p 1 2) ac 1\nx1 a cell\nx2 a cell\nd1 a 0 dd\n.model dd d is=1e-14 cjo={agauss(1p,100f,1)}\n";
    for ([_][]const u8{
        ".op\n.tran 20n 2u\n.meas tran half when v(x1.b)=0.5 rise=1\n.mc 37\n",
        ".tran 100n 1u\n.mc 19\n",
        ".op\n.mc 11 seed=5\n.step param r list 1k 2k 3k\n.save v(x2.b) @d1[id] v(nobody)\n",
        ".dc temp 0 50 25\n.step param r 1k 7k 1k\n",
        ".ac dec 3 1k 1meg\n.mc 1\n",
    }) |cards| {
        errdefer std.debug.print("{s}\n", .{cards});
        const text = try std.mem.concat(arena.allocator(), u8, &.{ cell, cards });
        var said: frontend.Notes = .init(testing.allocator);
        defer said.deinit();
        const alone = try answerWith(arena.allocator(), &said, 1, text);
        for ([_]u32{ 4, 16 }) |workers| {
            var notes: frontend.Notes = .init(testing.allocator);
            defer notes.deinit();
            const beside = try answerWith(arena.allocator(), &notes, workers, text);
            try testing.expectEqual(alone.results.len, beside.results.len);
            for (alone.results, beside.results) |one, other| {
                try testing.expectEqualStrings(one.plotname, other.plotname);
                try testing.expectEqual(one.varnames.len, other.varnames.len);
                for (one.varnames, other.varnames) |name, same| try testing.expectEqualStrings(name, same);
                try testing.expectEqualSlices(u64, @ptrCast(one.data), @ptrCast(other.data));
            }
            try testing.expectEqualDeep(said.rows.items, notes.rows.items);
            try testing.expectEqual(said.warnings, notes.warnings);
        }
    }
    // The first run that is refused ends them all, with what was said before it.
    var first: ?[]const u8 = null;
    for ([_]u32{ 1, 4, 16 }) |workers| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, answerWith(arena.allocator(), &notes, workers, "below\nv1 a 0 1\nr1 a 0 {agauss(10,6,1)}\n.op\n.mc 200\n"));
        try testing.expectEqual(1, notes.rows.items.len);
        const told = try arena.allocator().dupe(u8, notes.rows.items[0].text);
        if (first) |known| try testing.expectEqualStrings(known, told) else first = told;
    }
}

test "measurements are gathered, a row a run, and a sweep of all elements by one sigma" {
    // Oracle: by hand. The time to half of a step through R and C is R C ln 2, and so is its spread by R's; ESpice's
    // `.mc runs sigma` moves each element by that share of itself: a source of 1 V by 0.05 V.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const delays = try tableOf(arena.allocator(), "delay\nv1 a 0 pulse(0 1 0 1p 1p 1 2)\nr1 a b {agauss(1k,30,1)}\nc1 b 0 1n\n.option reltol=1e-5\n.tran 10n 3u\n" ++
        ".meas tran half when v(b)=0.5 rise=1\n.meas tran late param='half*2'\n.mc 200\n");
    try testing.expectEqual(3, delays.varnames.len);
    const half = try column(arena.allocator(), delays, "half");
    try expectSpread(half, 1e-6 * @log(2.0), 0.03e-6 * @log(2.0));
    for (half, try column(arena.allocator(), delays, "late")) |one, two| try testing.expectApproxEqRel(2 * one, two, 1e-12);
    const sources = try tableOf(arena.allocator(), "all\nv1 out 0 1\nr1 out 0 1k\n.mc 2000 0.05\n");
    try expectSpread(try column(arena.allocator(), sources, "v(out)"), 1, 0.05);
    const still = try tableOf(arena.allocator(), "all\nv1 in 0 10\nr1 in out 1000\nr2 out 0 3000\n.mc 9 0\n");
    for (try column(arena.allocator(), still, "v(out)")) |value| try testing.expectEqual(7.5, value);
}

test "a deck in which nothing is drawn is told so, and without the card nothing is" {
    // Oracle: by hand; ngspice's nominal value, the first argument, is what a deck without the card has.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const deck = "switch\n.param mc_switch=0 r=agauss(1k,100,1)\nv1 a 0 1\nr1 a b 1k\nr2 b 0 {1k+mc_switch*agauss(0,100,1)}\n.op\n";
    _ = try answerWith(arena.allocator(), &notes, 1, deck ++ ".mc 20\n");
    for (notes.rows.items) |note| {
        if (std.mem.find(u8, note.text, "drawn") != null) break;
    } else return error.NotTold;
    const nominal = try answerWith(arena.allocator(), &notes, 1, deck);
    try testing.expectEqualStrings("Operating Point", nominal.results[0].plotname);
    for ([_][]const u8{ ".mc\n", ".mc 0\n", ".mc 10 colour=1\n", ".mc 1.5\n" }) |card| {
        errdefer std.debug.print("{s}", .{card});
        try testing.expectError(error.Refused, answerWith(arena.allocator(), &notes, 1, try std.mem.concat(arena.allocator(), u8, &.{ deck, card })));
    }
}

test "a row of a .variation is a draw for every device, every element or one for its model" {
    // Oracle: by hand. A diode-connected level-1 transistor at a fixed current stands at vto + sqrt(2 I L / (KP W)), so its sigma is that of its
    // vto: 5 mV um over the root of its area, 5 and 2.5 mV here. 1 mA through 1 k that strays by 2% strays by 20 mV, a source by its own 3 mV. What
    // the model draws once moves both transistors of a pair alike, and their difference not at all.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const circuit = ".param avt=5m\n.model nch nmos level=1 vto=0.5 kp=100u\ni1 0 a 10u\ni2 0 b 10u\nm1 a a 0 0 nch w=1u l=1u\nm2 b b 0 0 nch w=4u l=1u\n" ++
        "i3 0 c 1m\nr1 c 0 1k\nv1 d 0 1\nr2 d 0 1k\n.op\n.mc 2000\n";
    const table = try tableOf(arena.allocator(), "pair\n" ++ circuit ++ ".variation\n.local_variation\nnmos nch vto='avt*1u/sqrt(w*l)'\n.element_variation\nr r=2 %\nv dc=3m\n.end_element_variation\n.end_local_variation\n.end_variation\n");
    const g1 = 0.5 + @sqrt(0.2);
    const g2 = 0.5 + @sqrt(0.05);
    for ([_][]const u8{ "v(a)", "v(b)", "v(c)", "v(d)" }, [_]f64{ g1, g2, 1, 1 }, [_]f64{ 5e-3, 2.5e-3, 20e-3, 3e-3 }) |name, mean, sigma| {
        errdefer std.debug.print("{s}\n", .{name});
        try expectSpread(try column(arena.allocator(), table, name), mean, sigma);
    }
    const shared = try tableOf(arena.allocator(), "pair\n" ++ circuit ++ ".variation\n.global_variation\nnmos nch vto=1% kp=2%\n.end_global_variation\n.end_variation\n");
    const one, const two = .{ try column(arena.allocator(), shared, "v(a)"), try column(arena.allocator(), shared, "v(b)") };
    try expectSpread(one, g1, @sqrt(5e-3 * 5e-3 + 0.01 * 0.01 * 0.2));
    for (one, two) |a, b| {
        // v = vto + root / sqrt(kp): two transistors give both numbers, and the second of a pair none of its own.
        const root = (a - b) / (@sqrt(0.2) - @sqrt(0.05));
        try testing.expectApproxEqAbs(a - root * @sqrt(0.2), b - root * @sqrt(0.05), 1e-9);
    }
}

test "what a .variation says and cannot do is told" {
    // Oracle: each row written wrong, with the words of its refusal.
    const wrong = [_][2][]const u8{
        .{ ".local_variation\nnmos nch gamma=1%\n", "gives it no value" },
        .{ ".local_variation\nnmos nch vto='avt/sqrt(q)'\n", "q" },
        .{ ".element_variation\nr tc1=1%\n", "its 'r'" },
        .{ ".frobnicate\n", ".frobnicate" },
        .{ ".local_variation\nnmos nch vto\n", "name=sigma" },
    };
    for (wrong) |row| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const text = try std.mem.concat(arena.allocator(), u8, &.{ "t\n.param avt=5m\n.model nch nmos level=1 vto=0.5\ni1 0 a 10u\nm1 a a 0 0 nch w=1u l=1u\nr1 a 0 1meg\n.op\n.mc 2\n.variation\n", row[0], ".end_variation\n" });
        try testing.expectError(error.Refused, answerWith(arena.allocator(), &notes, 1, text));
        for (notes.rows.items) |note| {
            if (std.mem.find(u8, note.text, row[1]) != null) break;
        } else {
            for (notes.rows.items) |note| std.debug.print("{s}\n", .{note.text});
            return error.NotTold;
        }
    }
}

test "a run of a .variation is the one that reads its deck whole" {
    // Oracle: run 7 alone, `first=7`, whose first job is built from the text (docs/DECISIONS.md KR16), against the same among ten; and no `.variation` a deck's .op without .mc.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const circuit = "pair\n.model dm d is=1e-14\nv1 a 0 2\nr1 a b {r}\n.param r=agauss(1k,20,1)\nd1 b c dm\nr2 c 0 100\n.op\n.variation\n.local_variation\nd dm is=10%\n.element_variation\nr r=1%\n.end_variation\n";
    const all = try tableOf(arena.allocator(), circuit ++ ".mc 10\n");
    const one = try tableOf(arena.allocator(), circuit ++ ".mc 1 first=7\n");
    try testing.expectEqualSlices(f64, all.data[7 * all.varnames.len ..][0..all.varnames.len], one.data);
}

test "a number of three values has a normal one's mean and sigma, and is a run's whoever computes it" {
    // Oracle: by hand. 0 and root 3 to either side by 2/3, 1/6 and 1/6: the variance is 3 / 3, and the fourth moment 9 / 3, a normal number's.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "three\nv1 a 0 {agauss(2,0.3,3)}\nr1 a 0 1\n.subckt t a\nm1 a a 0 0 n w=4u l=0.2u delvto={agauss(0,6m,1)}\n.ends\n.model n nmos level=54 version=4.8 toxe=4n vth0=0.45\n" ++
        "i1 0 b 20u\ni2 0 c 20u\nx1 b t\nx2 c t\n.op\n.mc 3000 levels=3\n";
    const table = try tableOf(arena.allocator(), deck);
    const values = try column(arena.allocator(), table, "v(a)");
    try expectSpread(values, 2, 0.1);
    var fourth: f64 = 0;
    for (values) |value| {
        const z = (value - 2) / 0.1;
        try testing.expect(@abs(z) < 1e-9 or @abs(@abs(z) - @sqrt(3.0)) < 1e-9);
        fourth += z * z * z * z / 3000.0;
    }
    try testing.expectApproxEqRel(3, fourth, 0.15);
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const beside = (try answerWith(arena.allocator(), &notes, 8, deck)).results[0];
    try testing.expectEqualSlices(u64, @ptrCast(table.data), @ptrCast(beside.data));
    try testing.expectError(error.Refused, answerWith(arena.allocator(), &notes, 1, "three\nr1 a 0 1\n.mc 10 levels=5\n"));
}
