//! Suite: what a transient holds for the cards of its deck. A netlist in; how many unknowns its row names, and that every answer has the bytes it has where the
//! run holds all of them.
//! Cites: docs/DECISIONS.md KM6, KM10.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");
const run = @import("run");
const asked = @import("asked.zig");

/// An RC behind a source, a coil and a transistor: nodes a, b, c, d, sources v1, v2.
const circuit = "kept\n.model n nmos level=1 vto=0.4 kp=100u\nv1 a 0 sin(0.3 1 1k)\nv2 d 0 1\nr1 a b 1k\nc1 b 0 100n\nl1 b c 1m\nr2 c 0 2k\nm1 d b 0 0 n w=2u l=1u\n";

// ---- private ----

/// The answers of `text` on one worker, and how many unknowns its first transient names. `shown_from` as `Deck` has it.
fn answered(arena: Allocator, text: []const u8, shown_from: u32) !struct { frontend.Simulated, usize } {
    const gpa = testing.allocator;
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", text);
    defer deck.deinit();
    deck.shown_from = shown_from;
    const count = count: {
        var job = try deck.build(gpa, &pool, &notes, &asked.machine, .{});
        defer job.deinit();
        break :count job.session.parameters.tran[0].kept.len;
    };
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    return .{ try deck.simulate(&memory, arena, testing.io, &pool, &notes, &asked.machine, asked.Unpinned{}), count };
}

/// Holds every column of `got` to the bits of the one so called in `want`.
fn expectColumns(want: core.Result, got: core.Result) !void {
    errdefer std.debug.print("{s}\n", .{got.plotname});
    try testing.expectEqualStrings(want.plotname, got.plotname);
    try testing.expectEqual(want.npoints, got.npoints);
    const parts: usize = if (want.is_complex) 2 else 1;
    for (got.varnames, 0..) |name, column| {
        errdefer std.debug.print("{s}\n", .{name});
        const there = try asked.columnOf(want, name);
        for (0..got.npoints * parts) |at| {
            const point, const part = .{ at / parts, at % parts };
            const one = want.data[(point * want.varnames.len + there) * parts + part];
            const other = got.data[(point * got.varnames.len + column) * parts + part];
            try testing.expectEqual(@as(u64, @bitCast(one)), @as(u64, @bitCast(other)));
        }
    }
}

// ---- tests ----

test "a transient holds the nodes and sources that the deck's cards name, and all of them where one is named that is neither" {
    // Oracle: the counts by hand; and for the bytes the same deck with `.save all` beside its cards, whose run holds every unknown.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const every = std.math.maxInt(u32);
    for ([_]struct { []const u8, u32, usize }{
        .{ ".save v(b)\n", every, 1 },
        .{ ".save B V(b) v2#branch\n", every, 2 },
        .{ ".save v(b)\n.four 1k v(a,b) i(v1)\n", every, 3 },
        .{ ".save v(b)\n.fft v(c) np=64\n.probe v(d)\n", every, 3 },
        .{ ".save v(b)\n.meas tran top max v(a)\n.meas tran most max par('v(c)-2*v(a,d)')\n.meas tran t0 when v(b)=v(c) cross=2\n", every, 4 },
        // The table of a Monte Carlo has what is measured, saved or not.
        .{ ".save v(b)\n.meas tran top max v(a)\n.mc 2\n", every, 2 },
        // What is no node and no source, and what is wanted whole.
        .{ ".save v(b) i(l1)\n", every, 0 },
        .{ ".save v(b)\n.meas tran most max @m1[id]\n", every, 0 },
        .{ ".save v(b) v(nobody)\n", every, 0 },
        .{ ".save v(0)\n.four 1k v(b)\n", every, 0 },
        .{ ".save all v(b)\n", every, 0 },
        .{ ".save v(b)\n.trannoise v(b) points=2\n", every, 0 },
        .{ ".four 1k v(b)\n", every, 0 },
        // For a caller who shows nothing else of a circuit of four nodes.
        .{ ".four 1k v(b)\n.meas tran top max v(a)\n", 4, 2 },
        .{ ".four 1k v(b)\n", 5, 0 },
        .{ "", 4, 0 },
    }) |case| {
        errdefer std.debug.print("{s}", .{case[0]});
        for ([_][]const u8{ ".tran 10u 2m 0.4m\n", ".ic v(b)=0.25 v(c)=0.5\n.tran 10u 2m uic\n" }) |card| {
            const told, const count = try answered(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ circuit, card, case[0] }), case[1]);
            try testing.expectEqual(case[2], count);
            const whole, const none = try answered(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ circuit, card, case[0], ".save all\n" }), every);
            try testing.expectEqual(0, none);
            try testing.expectEqual(whole.results.len, told.results.len);
            for (whole.results, told.results) |want, got| try expectColumns(want, got);
            // Beside a `.save` a measurement is of what is saved.
            if (std.mem.startsWith(u8, case[0], ".save")) continue;
            var texts: [2]std.Io.Writer.Allocating = .{ .init(arena.allocator()), .init(arena.allocator()) };
            try whole.printMeasures(&texts[0].writer);
            try told.printMeasures(&texts[1].writer);
            try testing.expectEqualStrings(texts[0].written(), texts[1].written());
        }
    }
}

test "a transient that gives up names the node that moved most, whichever its cards name" {
    // Oracle: the same deck with `.save all`, whose run holds every node: the same words. The load draws the root of the voltage at `a`, which has no charge left
    // at 1 us; `quiet` hangs on nothing that moves. And sixty such loads, each beside a transistor, which are run as one until that gives up.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const load = "r1# s a# 1k\nc1# a# 0 1p\nb1# a# 0 i=sqrt(v(a#))*1m\nr2# rest quiet# 1k\nr3# quiet# 0 1k\nm1# rest a# 0 0 n w=2u l=1u\n";
    var many: std.ArrayList(u8) = .empty;
    for (0..60) |number| try many.appendSlice(arena.allocator(), try std.mem.replaceOwned(u8, arena.allocator(), load, "#", try arena.allocator().print("{d}", .{number})));
    for ([_][]const u8{ try std.mem.replaceOwned(u8, arena.allocator(), load, "#", "7"), many.items }) |loads| {
        var said: [2][]const u8 = undefined;
        for ([_][]const u8{ "", ".save all\n" }, &said) |more, *text| {
            var notes: frontend.Notes = .init(testing.allocator);
            defer notes.deinit();
            const told = try asked.answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "load\n.model n nmos level=1 vto=0.4 kp=100u\nv1 s 0 pwl(0 1 1u 0 3u 0)\nv2 rest 0 5\n", loads, ".tran 10n 3u\n.save v(quiet7)\n", more }));
            try testing.expectEqual(.failed, told.statuses[0]);
            text.* = try arena.allocator().dupe(u8, notes.rows.items[notes.rows.items.len - 1].text);
        }
        try testing.expect(std.mem.find(u8, said[1], "e-6 s. v(a") != null);
        try testing.expectEqualStrings(said[1], said[0]);
    }
}

test "a transient that gives up names the node that has no answer and not one that stands still beside it" {
    // Oracle: by hand: the root of the voltage at `a` has no value left at 52.8 ns, when its source is at zero. `clamped` rests on a diode at 4 V; its volts are solved
    // for to a last bit that flips now and then, 9e-16 V, which is more than `a` has left to move: over the last sixteen steps it was the one named, up to KM10.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try asked.answerWith(arena.allocator(), &notes, "clamp\nvin in 0 pulse(0 6 0 1n 1n 20n 40n)\nr1 in clamped 200\nd1 clamped vdd clamp\nvdd vdd 0 3.3\nc1 clamped 0 5p\n.model clamp d(is=1e-14)\n" ++
        "v2 s 0 pwl(0 1 52.8n 0 240n 0)\nr2 s a 1k\nc2 a 0 {80n*1e-7}\nb1 a 0 i=sqrt(v(a))*1m\n.tran 0.5n 80n\n.save v(s)\n");
    try testing.expectEqual(.failed, told.statuses[0]);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "v(a) still moved most") != null);
}

test "what is measured need not be saved" {
    // Oracle: the same deck without its `.save`, which says the same to the letter, as ngspice 47 measures both; in `.tran`, `.ac` and `.dc`, and in two steps.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "measured\nv1 in 0 dc 1 ac 1 pulse(0 1 0 1n 1n 1u 2u)\nr1 in out {r}\nc1 out 0 100p\nr2 in b 1k\nc2 b 0 200p\nr3 b 0 1k\n.param r=1k\n.step param r list 1k 2k\n.tran 10n 1u\n.ac dec 5 1k 10meg\n.dc v1 0 1 0.25\n" ++
        ".meas tran tb when v(b)=0.25 rise=1\n.meas tran least min i(v1)\n.meas ac low find v(b) at=1k\n.meas dc half when v(b)=0.25\n.meas tran top max v(out)\n";
    var texts: [2]std.Io.Writer.Allocating = .{ .init(testing.allocator), .init(testing.allocator) };
    defer for (&texts) |*text| text.deinit();
    for ([_][]const u8{ "", ".save v(out)\n" }, &texts) |save, *text| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try asked.answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ deck, save, ".end\n" }));
        try told.printMeasures(&text.writer);
        if (save.len > 0) for (told.results) |result| try testing.expectEqual(2, result.varnames.len);
    }
    try testing.expect(std.mem.find(u8, texts[0].written(), "no such vector") == null and std.mem.find(u8, texts[0].written(), "half") != null);
    try testing.expectEqualStrings(texts[0].written(), texts[1].written());
}
