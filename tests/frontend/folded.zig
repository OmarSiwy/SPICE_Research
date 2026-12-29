//! Suite: a circuit with equal parts run with each of them once, from the deck to the answer: every node, current and value inside a device as the whole
//! circuit gives them, at the same points in time; and what may not be one is not.
//! Cites: docs/DECISIONS.md FO1; `research/repeats`.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");
const run = @import("run");
const asked = @import("asked.zig");

const models = ".model n nmos level=54 toxe=2.2n vth0=0.32 k1=0.35 k2=-0.0186 u0=0.028 vsat=1.1e5\n.model p pmos level=54 toxe=2.3n vth0=-0.33 k1=0.36 k2=-0.0186 u0=0.0095 vsat=0.9e5\nvdd v 0 1.2\n";

/// A pulse, a coil and the load of a source `vb`; and the tile that stands beside them sixty times, each with a source of 0.3 V.
const common = "vin in 0 pulse(0 1.2 1n 0.1n 0.1n 3n 10n)\nrb b 0 1k\nlx v k 1u\nrk k 0 1k\nck k 0 1p\n";
const tile = "m# d# in 0 0 n w=2u l=0.2u\nr# v d# 10k\nvs# s# 0 0.3\nrs# s# d# 1meg\nc# d# 0 2f\n";

// ---- private ----

/// `count` times `cell`, each `#` in it the number of the copy.
fn copies(arena: Allocator, comptime cell: []const u8, count: usize) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    for (0..count) |number| {
        var pieces = std.mem.splitScalar(u8, cell, '#');
        try text.appendSlice(arena, pieces.first());
        while (pieces.next()) |piece| try text.print(arena, "{d}{s}", .{ number, piece });
    }
    return text.items;
}

fn answersOf(arena: Allocator, parts: []const []const u8) !frontend.Simulated {
    return asked.answer(arena, try std.mem.concat(arena, u8, parts));
}

/// Runs `cards` whole and as they come, and holds every number of every plot of one against the other: volts within `volts`, and what is no node's within
/// `share` of its column's largest. The points must be the same. Returns how many elements were run, null for all.
fn same(arena: Allocator, cards: []const u8, volts: f64, share: f64) !?u32 {
    const whole = try answersOf(arena, &.{ "whole\n.option fold=0\n", cards });
    const told = try answersOf(arena, &.{ "folded\n", cards });
    try testing.expectEqual(null, whole.folded);
    try testing.expectEqual(whole.results.len, told.results.len);
    for (whole.results, told.results, whole.statuses, told.statuses) |want, got, ended, status| {
        errdefer std.debug.print("{s}\n", .{want.plotname});
        try testing.expectEqual(ended, status);
        try testing.expectEqual(want.npoints, got.npoints);
        try testing.expectEqual(want.varnames.len, got.varnames.len);
        const stride = want.data.len / want.npoints;
        const parts = stride / want.varnames.len;
        for (want.varnames, got.varnames, 0..) |name, other, column| {
            errdefer std.debug.print("{s}\n", .{name});
            try testing.expectEqualStrings(name, other);
            var most: f64 = 0;
            for (0..want.npoints) |point| most = @max(most, @abs(want.data[point * stride + parts * column]));
            const allowed = if (std.mem.startsWith(u8, name, "v(")) volts else share * most + 1e-12;
            for (0..want.npoints) |point| for (0..parts) |part| {
                const at = point * stride + parts * column + part;
                try testing.expectApproxEqAbs(want.data[at], got.data[at], allowed);
            };
        }
    }
    return if (told.folded) |sizes| sizes.small else null;
}

/// The transient of `text` for a caller without a reader: every unknown in turn, folded where `folds`; with `backwards` its row names them all, the last first.
/// Of a run that was folded also how many elements were left.
fn waveOf(arena: Allocator, text: []const u8, folds: bool, shows_currents: bool, backwards: bool) !struct { core.Result, ?u32 } {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", text);
    defer deck.deinit();
    var job = try deck.build(gpa, &pool, &notes, &asked.machine, .{});
    defer job.deinit();
    const names = try arena.alloc(core.UnknownId, job.built.circuit.unknown_count);
    for (names, 1..) |*name, back| name.* = .from(names.len - back);
    var row = job.session.parameters.tran[0];
    row.kept = if (backwards) names else &.{};
    job.session.parameters.tran = &.{row};
    job.session.folds, job.session.shows_currents = .{ folds, shows_currents };
    const report = try run.run(gpa, arena, testing.io, &pool, null, job.session);
    try testing.expectEqual(.complete, report.statuses[0]);
    var result = report.results[0];
    result.varnames = try arena.dupe([]const u8, result.varnames);
    for (@constCast(result.varnames)) |*name| name.* = try arena.dupe(u8, name.*);
    return .{ result, if (report.folded) |sizes| sizes.small else null };
}

// ---- tests ----

test "an array of equal cells gives every cell's volts, source's current and device's inside as the whole does" {
    // Oracle: the same deck with every element run. Each cell has one of most kinds: a transistor with a resistance in its gate, one that sums its charge along the way, a diode, a
    // capacitor between two nodes, a source of its own whose current is asked for, a controlled source and one by formula.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const cell = "m# d# g# s# 0 n w=2u l=0.2u\nrg# in g# 50\nrd# v d# 10k\nrs# s# 0 100\ncm# d# g# 5f\nmo# c# d# e# 0 o w=5u l=1u\nrc# v c# 20k\nre# e# 0 5k\nd1# e# k# dd\n" ++
        "rk# k# 0 100k\nck# k# 0 20f\nvs# a# 0 0.3\nrv# a# k# 1meg\ne# f# 0 d# 0 2\nrf# f# h# 1k\ncf# h# 0 1p\nb# h# 0 i=1u*v(k#)\n";
    const deck = try std.mem.concat(arena.allocator(), u8, &.{ models, ".model o nmos level=1 vto=0.4 kp=100u tox=5n cgso=0.2n cgdo=0.2n\n.model dd d is=1e-14 cjo=10f\n", "vin in 0 pulse(0 1.2 1n 0.1n 0.1n 3n 10n)\n", try copies(arena.allocator(), cell, 16), ".tran 0.05n 8n\n.save all @m3[id] @m11[gm]\n" });
    const small = try same(arena.allocator(), deck, 1e-6, 1e-4);
    // The supply, the input, a cell's seventeen but for its diode, and all sixteen of those.
    try testing.expectEqual(2 + 16 + 16, small);
}

test "the halves of a latch stay two, and so do the turns of a loop that no one device closes" {
    // Oracle: by hand, how many elements are left. The two inverters of a latch are alike, as are its nodes, and as one they are an inverter tied to itself, which stands at 0.57 V for ever: so four
    // transistors and two capacitors, not two and one. Of six inverters in a ring every third would be one: three, which swing, for six, which hold: so eighteen elements, not nine. And cells that are
    // written through one side each: the same deck with every element run.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const latch = "mna# a# b# 0 0 n w=0.4u l=0.1u\nmpa# a# b# v v p w=0.8u l=0.1u\nmnb# b# a# 0 0 n w=0.4u l=0.1u\nmpb# b# a# v v p w=0.8u l=0.1u\nca# a# 0 1f\ncb# b# 0 1f\n";
    const latches = try answersOf(arena.allocator(), &.{ "latches\n", models, try copies(arena.allocator(), latch, 20), ".tran 0.01n 0.1n uic\n" });
    try testing.expectEqual(6 + 1, latches.folded.?.small);
    const ring = "m1# b# a# 0 0 n w=1u l=0.1u\nm2# c# b# 0 0 n w=2u l=0.1u\nm3# d# c# 0 0 n w=3u l=0.1u\nm4# e# d# 0 0 n w=1u l=0.1u\nm5# f# e# 0 0 n w=2u l=0.1u\nm6# a# f# 0 0 n w=3u l=0.1u\n" ++
        "r1# v a# 10k\nr2# v b# 10k\nr3# v c# 10k\nr4# v d# 10k\nr5# v e# 10k\nr6# v f# 10k\nc1# a# 0 1f\nc2# b# 0 1f\nc3# c# 0 1f\nc4# d# 0 1f\nc5# e# 0 1f\nc6# f# 0 1f\n";
    const rings = try answersOf(arena.allocator(), &.{ "rings\n", models, try copies(arena.allocator(), ring, 10), ".tran 0.01n 0.1n uic\n" });
    try testing.expectEqual(18 + 1, rings.folded.?.small);

    const cell = latch ++ "ma# l wl a# 0 n w=0.6u l=0.1u\nmb# r wl b# 0 n w=0.6u l=0.1u\n.ic v(a#)=0 v(b#)=1.2\n";
    const cells = try std.mem.concat(arena.allocator(), u8, &.{ models, "vwl wl 0 pulse(0 1.2 1n 0.1n 0.1n 1n 9n)\nvl l 0 1.2\nvr r 0 0\n", try copies(arena.allocator(), cell, 20), ".tran 0.05n 4n\n" });
    try testing.expectEqual(8 + 4, try same(arena.allocator(), cells, 1e-5, 1e-3));
}

test "what is asked of one of many keeps it apart, and what no copy can answer runs whole" {
    // Oracle: the same deck with every element run; for the count of those that were run, by hand: the copies of a stage and of a load are one each unless a source that carries the small signal, a node held or begun
    // elsewhere, or an output is among them.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const stage = "vg# g# 0 0.6\nm# d# g# 0 0 n w=2u l=0.2u\nr# v d# 10k\nc# d# 0 1f\nrs# d# sum 100k\n";
    const deck = try std.mem.concat(arena.allocator(), u8, &.{ models, "rsum sum 0 1k\ncsum sum 0 1p\n", try copies(arena.allocator(), stage, 60) });
    // The supply, the load's two and a stage's five; one stage more where one is asked for by itself.
    inline for (.{
        .{ ".tran 0.1n 5n\n", 8 },
        .{ ".op\n.dc vg3 0 1.2 0.1\n", 13 },
        .{ ".dc vdd 0 1.2 0.1\n", 8 },
        .{ ".tf v(d5) vg3\n", 18 },
        .{ ".tf v(sum) vg3\n", 13 },
        .{ ".nodeset v(d9)=0.1\n.tran 0.1n 5n\n", 13 },
        .{ ".ic v(d9)=0.1 v(d7)=0.1\n.tran 0.1n 5n uic\n", 13 },
        .{ ".op\n", null },
        .{ ".tran 0.1n 5n\n.sens v(d3)\n", null },
        .{ ".noise v(sum) vdd dec 2 1k 1meg\n", 8 },
        .{ ".noise v(d3,sum) vg3 dec 2 1k 1meg\n", 13 },
        .{ ".noise v(sum) vdd dec 2 1k 1meg 1\n", 8 },
        .{ ".noise v(d3) vdd dec 2 1k 1meg 1\n", 13 },
    }) |case| {
        errdefer std.debug.print("{s}", .{case[0]});
        const small = try same(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ deck, case[0] }), 1e-6, 1e-4);
        try testing.expectEqual(@as(?u32, case[1]), small);
    }
    const driven = try std.mem.replaceOwned(u8, arena.allocator(), deck, "vg3 g3 0 0.6\n", "vg3 g3 0 dc 0.6 ac 1\n");
    try testing.expectEqual(13, try same(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ driven, ".ac dec 3 1k 1g\n" }), 1e-6, 1e-4));
}

test "a diode leaks as often as it stands there" {
    // Oracle: the same deck with every element run. ngspice's diode has its `gmin` once whatever its `m` is, and ours too: as one of `m=60` the photodiodes of these pixels drew a sixtieth of 1e-12 S each, and
    // 5 fF stood at 0.776 V after a millisecond for 0.674. So they stay sixty, side by side.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const pixel = "mr# v r f# 0 n w=0.4u l=0.1u\nd# 0 f# dd\ncf# f# 0 5f\nms# v f# c# 0 n w=1u l=0.1u\nrl# c# 0 100k\n";
    const deck = try std.mem.concat(arena.allocator(), u8, &.{ models, ".model dd d is=1e-18\nvr r 0 pulse(1.2 0 2n 1n 1n 1 2)\n", try copies(arena.allocator(), pixel, 60), ".tran 10u 1m\n" });
    try testing.expectEqual(2 + 4 + 60, try same(arena.allocator(), deck, 1e-6, 1e-4));
}

test "a circuit of unlike parts is the circuit it was, to the bit, and a current nobody can know is not told" {
    // Oracle: the same deck with every element run: bytes. Of thirty sources of one volt each with another load the currents are thirty; saved by name they are all there, and the volts alone let the sources be one.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const unlike = try std.mem.concat(arena.allocator(), u8, &.{ models, "vin in 0 pulse(0 1.2 1n 0.1n 0.1n 1n 9n)\n", try copies(arena.allocator(), "m# d# in 0 0 n w=1.#u l=0.1u\nr# v d# 1#k\nc# d# 0 1#f\n", 60), ".tran 0.05n 3n\n" });
    try testing.expectEqual(null, try same(arena.allocator(), unlike, 0, 0));

    const lines = try std.mem.concat(arena.allocator(), u8, &.{ models, "vin in 0 pulse(0 1.2 1n 0.1n 0.1n 1n 9n)\n", try copies(arena.allocator(), "vw# w# 0 1\nrw# w# 0 1#k\nma# da# in w# 0 n w=1u l=0.1u\nra# v da# 10k\nmb# db# in 0 0 n w=1u l=0.1u\nrb# v db# 10k\n", 30), ".tran 0.05n 3n\n" });
    // The two outputs of a row are alike in none of the thirty but for their source.
    inline for (.{ .{ ".save v(da3) v(db4)\n", true }, .{ ".save v(da3) i(vw4)\n", false }, .{ "", false } }) |case| {
        errdefer std.debug.print("{s}", .{case[0]});
        const small = try same(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ lines, case[0] }), 1e-6, 1e-4);
        try testing.expectEqual(case[1], small != null and small.? < 40);
    }
}

test "a circuit large enough to replay gives the points it would replay to, though what is run is small" {
    // Oracle: the same deck with every element run: 600 transistors, from 500 on they keep their lines, and a run publishes the point after Newton's last update. The four that are left are evaluated at every
    // iteration, and with the point before it, which a small circuit gives by itself, they lie further off (`pll_1k`: 14.2 mV rms from a careful run for 7.2).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const pair = "mn1# a# in 0 0 n w=1u l=0.1u\nmp1# a# in v v p w=2u l=0.1u\nmn2# b# a# 0 0 n w=1u l=0.1u\nmp2# b# a# v v p w=2u l=0.1u\nca# a# 0 4f\ncb# b# 0 9f\n";
    const deck = try std.mem.concat(arena.allocator(), u8, &.{ models, "vin in 0 pulse(0 1.2 0.2n 0.05n 0.05n 0.4n 1n)\n", try copies(arena.allocator(), pair, 150), ".tran 0.02n 1.5n\n.save v(a3) v(b149)\n" });
    try testing.expectEqual(6 + 2, try same(arena.allocator(), deck, 1e-5, 0));
}

test "the runs of a deck fold each by itself, beside others that do not" {
    // Oracle: the same deck with every element run. By `.step` a width that spreads over the cells: the run without a spread folds and the other does not, whichever goes first and leaves its pattern to the
    // next (DECISIONS KR14). Of a Monte Carlo of the common load every run folds, though what they start from is the whole circuit's.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const cell = "m# d# in 0 0 n w={1u*(1+spread*#)} l=0.1u\nr# v d# 10k\nc# d# 0 5f\nrs# d# sum 100k\n";
    const deck = try std.mem.concat(arena.allocator(), u8, &.{ models, ".param spread=0 load=1k\nvin in 0 dc 0.5 pulse(0 1.2 0.2n 0.05n 0.05n 0.4n 1n)\nrsum sum 0 {load}\n", try copies(arena.allocator(), cell, 60), ".save v(sum) v(d7)\n" });
    inline for (.{ ".step param spread list 0 0.01\n.tran 0.02n 1n\n", ".step param spread list 0.01 0\n.tran 0.02n 1n\n.dc vin 0 1.2 0.2\n", ".step param load list 1k 2k 3k\n.dc vin 0 1.2 0.2\n" }) |cards| {
        errdefer std.debug.print("{s}", .{cards});
        try testing.expectEqual(7, try same(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ deck, cards }), 1e-6, 1e-4));
    }
    const drawn = try std.mem.replaceOwned(u8, arena.allocator(), deck, "{load}", "{agauss(1k,50,1)}");
    try testing.expectEqual(7, try same(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ drawn, ".op\n.tran 0.02n 1n\n.mc 5\n" }), 1e-6, 1e-4));
}

test "a Monte Carlo folds run by run where nothing tells its cells apart, and each run is the same alone and among others" {
    // Oracle: the same deck with every element run; and the run asked for alone, on another number of workers, to the bit. One draw a run for the cells' width, the model's threshold and the load: sixty equal
    // cells in each. They are made of the values that the draws reach (KR16) and could stand on the undrawn circuit, which is whole: a run that folds leaves that.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const cell = "m# d# in 0 0 n w={wide} l=0.1u\nr# v d# 10k\nc# d# 0 5f\nrs# d# sum 100k\n";
    const deck = try std.mem.concat(arena.allocator(), u8, &.{ "* drawn\n.model n nmos level=54 toxe=2.2n vth0={agauss(0.32,20m,1)} k1=0.35 u0=0.028\n.param wide=agauss(1u,50n,1)\nvdd v 0 1.2\nvin in 0 pulse(0.5 1.2 0.2n 0.05n 0.05n 0.4n 1n)\n", "rsum sum 0 {agauss(1k,50,1)}\n", try copies(arena.allocator(), cell, 60), ".save v(sum) v(d7)\n.tran 0.02n 1n\n" });
    try testing.expectEqual(7, try same(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ deck, ".mc 5\n" }), 1e-6, 1e-4));

    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const many = try asked.answerBy(arena.allocator(), &notes, 4, try std.mem.concat(arena.allocator(), u8, &.{ deck, ".mc 5\n" }));
    const alone = try asked.answerBy(arena.allocator(), &notes, 1, try std.mem.concat(arena.allocator(), u8, &.{ deck, ".mc 1 first=3\n" }));
    try testing.expectEqual(7, alone.folded.?.small);
    try testing.expectEqualSlices(f64, alone.results[0].data, many.results[3].data);
    try testing.expect(!std.mem.eql(f64, many.results[3].data, many.results[2].data));
}

test "the circuit that the runs of a Monte Carlo spread about is never folded, for they start at its point" {
    // Oracle: the same deck with every element run, to the bit. The draw is of a resistor in steps of 10 ohm: undrawn, sixty equal cells, which would fold; in a run hardly two are alike, so it runs whole, and
    // its first point is Newton's from the undrawn circuit's (KR15). From nothing it ends in other bits.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    inline for (.{ "m# d# in 0 0 n w=1u l=0.1u\nr# v d# {10k+10*int(agauss(0,1,1)*100)}\n", "m# d# in 0 0 n w={agauss(1u,50n,1)} l=0.1u\nr# v d# 10k\n" }) |drawn| {
        errdefer std.debug.print("{s}", .{drawn});
        const cells = try copies(arena.allocator(), drawn ++ "c# d# 0 5f\nrs# d# sum 100k\n", 60);
        try testing.expectEqual(null, try same(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ models, "vin in 0 dc 0.5\nrsum sum 0 1k\n", cells, ".op\n.dc vin 0.4 0.6 0.1\n.mc 4\n" }), 0, 0));
    }
}

test "where a card is asked for the circuit runs whole" {
    // Oracle: by hand, the unknowns that are planned for, without the nodes that sources hold: the output of each of sixty cells, or of one. A folded run has not been held against the processor's on a card.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    const text = try std.mem.concat(arena.allocator(), u8, &.{ "* card\n", models, "vin in 0 pulse(0 1.2 0.2n 0.05n 0.05n 0.4n 1n)\n", try copies(arena.allocator(), "m# d# in 0 0 n w=1u l=0.1u\nr# v d# 10k\nc# d# 0 5f\n", 60), ".save v(d3)\n.tran 0.02n 1n\n" });
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", text);
    defer deck.deinit();
    var job = try deck.build(gpa, &pool, &notes, &asked.machine, (try deck.passes(arena.allocator(), &notes))[0]);
    defer job.deinit();
    for ([_]exec.Backend{ .cpu, .cuda }, [_]u32{ 1, 60 }) |backend, nodes| {
        job.session.overrides = .{ .linear = .held_factor, .evaluate = backend };
        const seen = try run.preview(gpa, arena.allocator(), testing.io, job.session);
        try testing.expectEqual(nodes, seen.rows[seen.rows.len - 1].features.unknowns);
    }
}

test "a period folds, and the small signals and the noise about it, each source's share too" {
    // Oracle: the same deck with every element run. Fifty equal switches from one input into one load. Three of them have resistors between them, whose two ends are one: they
    // are no elements and nothing of their noise is heard. Left are the three sources, the load's two, and a cell's two twice.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const cell = "m# rf lo d# 0 n w=5u l=0.1u\nro# d# out 2k\n";
    const deck = try std.mem.concat(arena.allocator(), u8, &.{ models, "vlo lo 0 sin(0.6 0.6 100meg)\nvrf rf 0 dc 0.5 ac 1\n", try copies(arena.allocator(), cell, 50), "rx d0 d1 3k\nry d1 d2 3k\nrz d2 d0 3k\nrl out 0 500\ncl out 0 2p\n" });
    inline for (.{ ".hb 100meg 3\n.hbac lin 1 1meg 1meg\n.hbnoise v(out) vrf lin 1 1meg 1meg\n", ".pss 100meg 32\n" }) |cards| {
        errdefer std.debug.print("{s}", .{cards});
        try testing.expectEqual(3 + 2 + 2 + 2, try same(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ deck, cards }), 1e-7, 1e-6));
    }
}

test "of equal rings the one that a card names is apart, and the stages of all others stay three" {
    // Oracle: by hand, how many elements are left, and the same deck with every element run. Nine rings of three equal inverters hang on one supply. `.hb v(a0)` pushes the first aside and says by it when a
    // period begins: its nine elements and the supply's three. The others' stages are alike, and as one they are an inverter tied to itself, which never swings: nine more, not three (`symmetry.zig`, `markLoops`).
    // With an `.ic` that starts all rings alike nothing but the card tells the first from them.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ring = "mna# b# a# 0 0 n w=1u l=0.1u\nmpa# b# a# vv vv p w=2u l=0.1u\ncb# b# 0 10f\nmnb# c# b# 0 0 n w=1u l=0.1u\nmpb# c# b# vv vv p w=2u l=0.1u\ncc# c# 0 10f\n" ++
        "mnc# a# c# 0 0 n w=1u l=0.1u\nmpc# a# c# vv vv p w=2u l=0.1u\nca# a# 0 10f\n";
    const deck = try std.mem.concat(arena.allocator(), u8, &.{ models, "rs v vv 5\ncs vv 0 1p\n", try copies(arena.allocator(), ring, 9) });
    for ([_][]const u8{ "", try copies(arena.allocator(), ".ic v(a#)=0.9 v(b#)=0.2 v(c#)=0.6\n", 9) }) |begun| {
        errdefer std.debug.print("{s}\n", .{begun});
        try testing.expectEqual(3 + 9 + 9, try same(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ deck, begun, ".hb v(a0) 1.6g 5\n" }), 1e-5, 1e-4));
    }
}

test "a transient that names its columns folds as one that names none, and has the whole circuit's" {
    // Oracle: the same deck with every element run. By hand what is left: the supply, `vb`, the six of `common` and a tile's five. `vb` has the volts of the tiles'
    // sources where a current is named, which keeps it apart by its load; where none is it would be one with them, and the run then ends an iteration elsewhere.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = try std.mem.concat(arena.allocator(), u8, &.{ models, common, try copies(arena.allocator(), tile, 60), ".tran 0.05n 12n\n" });
    inline for (.{
        .{ "0.4", ".save v(d7) v(d8)\n" }, // two nodes that were one
        .{ "0.3", ".save i(vs3) i(vs4)\n" }, // two of sixty sources that were one
        .{ "0.3", ".save i(vs3) i(vb) i(vdd) i(vin) v(b)\n" }, // beside those that stayed as they were
        .{ "0.3", ".save i(lx) v(d3)\n" }, // a coil's current, for which the reader has every column
        .{ "0.3", ".save v(d3)\n.four 0.1g v(d7,s8) v(d9,0) i(vs5)\n" }, // a difference, and ground
        .{ "0.4", ".save v(0) v(d3)\n" },
        .{ "0.3", "" }, // every column, as before
    }) |case| {
        errdefer std.debug.print("{s}", .{case[1]});
        try testing.expectEqual(1 + 1 + 5 + 5, try same(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ deck, "vb b 0 " ++ case[0] ++ "\n" ++ case[1] }), 1e-6, 1e-4));
    }
}

test "every unknown of a folded circuit by its name, twice where two are one, is the whole circuit's" {
    // Oracle: the same circuit with every element run, a coil in it; and that a row which names every unknown has the bytes of one that names none. Where the session
    // does not ask for currents nobody knows how much of one that stands for several each of them carries: the sixty of the tiles, not the supply, the input and `vb`.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = try std.mem.concat(arena.allocator(), u8, &.{ "every\n", models, common, "vb b 0 0.4\n", try copies(arena.allocator(), tile, 60), ".tran 0.05n 12n\n" });
    const whole, const none = try waveOf(arena.allocator(), text, false, true, false);
    try testing.expectEqual(null, none);
    for ([_]bool{ true, false }) |shows_currents| {
        const every, _ = try waveOf(arena.allocator(), text, true, shows_currents, false);
        const named, const small = try waveOf(arena.allocator(), text, true, shows_currents, true);
        try testing.expectEqual(1 + 1 + 5 + 5, small);
        try testing.expectEqual(whole.npoints, named.npoints);
        const stride = whole.varnames.len;
        var unknown: u32 = 0;
        for (whole.varnames, 0..) |name, column| {
            errdefer std.debug.print("{s}\n", .{name});
            const back = if (column == 0) 0 else stride - column;
            try testing.expectEqualStrings(name, named.varnames[back]);
            var most: f64 = 0;
            for (0..whole.npoints) |point| most = @max(most, @abs(whole.data[point * stride + column]));
            const allowed = if (std.mem.startsWith(u8, name, "i(")) 1e-4 * most + 1e-12 else 1e-6;
            const is_known = !std.math.isNan(named.data[back]);
            unknown += @intFromBool(!is_known);
            for (0..whole.npoints) |point| {
                const got = named.data[point * stride + back];
                try testing.expectEqual(@as(u64, @bitCast(every.data[point * stride + column])), @as(u64, @bitCast(got)));
                if (is_known) try testing.expectApproxEqAbs(whole.data[point * stride + column], got, allowed) else try testing.expect(std.mem.startsWith(u8, name, "i(v") and std.math.isNan(got));
            }
        }
        try testing.expectEqual(@as(u32, if (shows_currents) 0 else 60), unknown);
    }
}
