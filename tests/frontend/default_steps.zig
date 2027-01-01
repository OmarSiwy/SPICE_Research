//! Suite: the steps that a deck gets which asks for nothing (docs/DECISIONS.md SC28): circuits whose answer is known by hand and that
//! ngspice's steps miss by more than one per cent, and that a deck which names `trtol` has ngspice's.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const exec = @import("exec");
const core = @import("core");
const frontend = @import("frontend");
const asked = @import("asked.zig");

/// A rectifier as everybody types it first: half the mains, a diode of SPICE's defaults, no longest step.
const rectifier = "rectifier\nvin in 0 sin(0 10 60)\nd1 in out dmod\nrl out 0 1k\nc1 out 0 47u\n.model dmod d\n.tran 1m 100m\n";

// ---- private ----

/// The most and the least of `column` from `from` seconds on.
fn rangeOf(wave: core.Result, column: []const u8, from: f64) ![2]f64 {
    const at = try asked.columnOf(wave, column);
    var range: [2]f64 = .{ std.math.inf(f64), -std.math.inf(f64) };
    for (0..wave.npoints) |point| {
        const row = wave.data[point * wave.varnames.len ..][0..wave.varnames.len];
        if (row[0] >= from) range = .{ @min(range[0], row[at]), @max(range[1], row[at]) };
    }
    return range;
}

/// The mean time between two rises of `column` through `level` from `from` seconds on.
fn periodOf(wave: core.Result, column: []const u8, level: f64, from: f64) !f64 {
    const at = try asked.columnOf(wave, column);
    const width = wave.varnames.len;
    var first: f64 = 0;
    var last: f64 = 0;
    var rises: f64 = -1;
    for (1..wave.npoints) |point| {
        const before = wave.data[(point - 1) * width ..][0..width];
        const here = wave.data[point * width ..][0..width];
        if (before[0] < from or before[at] >= level or here[at] < level) continue;
        last = before[0] + (here[0] - before[0]) * (level - before[at]) / (here[at] - before[at]);
        if (rises < 0) first = last;
        rises += 1;
    }
    try testing.expect(rises >= 5);
    return (last - first) / rises;
}

// ---- tests ----

test "a rectifier stands no higher than its source, at the steps a deck gets" {
    // Oracle: by hand. No node of one source, a diode, a resistor and a capacitor passes the source's 10 V, and the peak is under it by what the diode
    // takes at the load's 9.3 mA, 0.713 V: 9.287 V. ngspice's steps leave the node at 10.35 V (ngspice 47 itself at 10.18): the step that ends the charging is one of 1 ms in which the
    // current falls from 100 mA to nothing. Ours stay under 9.7.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ours = try rangeOf((try asked.answer(arena.allocator(), rectifier)).results[0], "v(out)", 0);
    try testing.expectApproxEqAbs(9.287, ours[1], 0.4);
    const theirs = try rangeOf((try asked.answer(arena.allocator(), rectifier ++ ".options trtol=7\n")).results[0], "v(out)", 0);
    try testing.expect(theirs[1] > 10);
}

test "a comparator by formula and an RC turn as often as they should, at the steps a deck gets" {
    // Oracle: the closed form. The comparator's own level goes by three equal resistors between 5/3 and 10/3 V, and 100 us of RC go from one to the other and back in
    // 2 RC ln 2 = 138.63 us; the 5 ohm behind the formula are a thousandth of what they drive. No level of a formula is watched, so the turn comes where a step's first
    // iterate has the sides cross. Behind a turn the 0.5 ns at `q` are far under a step, and `p` goes to and fro by millivolts from point to point: a line through two of them
    // foretells thrice that, so that on ngspice's steps the turns come early and the period is 1.9% short; a parabola sevenfold, which was 8%.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "turns\nb1 q 0 v=v(p)>v(n) ? 5 : 0\nrq q out 5\ncq out 0 100p\nrp1 vcc p 10k\nrp2 p 0 10k\nrpf out p 10k\nvcc vcc 0 5\nrt out n 10k\nct n 0 10n\n.tran 1u 2m\n";
    const want = 2 * 1e-4 * @log(2.0);
    for ([_]struct { []const u8, f64, f64 }{ .{ "", 0, 0.01 }, .{ ".options trtol=7\n", 0.015, 1 } }) |case| {
        const text = try std.mem.concat(arena.allocator(), u8, &.{ deck, case[0] });
        const off = @abs(try periodOf((try asked.answer(arena.allocator(), text)).results[0], "v(n)", 2.5, 1e-3) / want - 1);
        errdefer std.debug.print("{s} {d}\n", .{ case[0], off });
        try testing.expect(off >= case[1] and off < case[2]);
    }
}

test "a node between two junctions keeps its charge, period after period" {
    // Oracle: by hand. No current reaches `a`, which two shut junctions alone join to the rest, so what they store there is what it was: 2 (1 - sqrt(1 - v)) pC each
    // by the card, at the volts across it. The point before Newton's last update leaves that update's charge out at every step, up to `reltol` of 95 V: over these
    // fifty periods half a per cent of what goes to and fro, over a thousand 9.5, and 21 in ngspice 47. The point after it errs by the square.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "between junctions\nvs s 0 sin(50 45 1meg)\nd1 a s dj\nd2 0 a dj\n.model dj d(is=1e-30 cjo=1p vj=1 m=0.5)\n.ic v(a)=20 v(s)=50\n.tran 20n 50u uic\n.options gmin=1e-19";
    for ([_]struct { []const u8, f64, f64 }{ .{ "\n", 0, 1e-8 }, .{ " trtol=7\n", 1e-3, 1 } }) |case| {
        const wave = (try asked.answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ deck, case[0] }))).results[0];
        const columns = [2]usize{ try asked.columnOf(wave, "v(a)"), try asked.columnOf(wave, "v(s)") };
        var charge: [2]f64 = undefined;
        for (&charge, [_]usize{ 0, wave.npoints - 1 }) |*at, point| {
            const a, const s = .{ wave.data[point * wave.varnames.len + columns[0]], wave.data[point * wave.varnames.len + columns[1]] };
            at.* = 2 * (1 - @sqrt(1 - (a - s))) - 2 * (1 - @sqrt(1 + a));
        }
        // What goes to and fro is 12 pC, as the source's 95 V leave `a` some 46 and 1 V.
        const lost = @abs(charge[1] - charge[0]) / 12;
        errdefer std.debug.print("{s} {e}\n", .{ case[0], lost });
        try testing.expect(lost >= case[1] and lost < case[2]);
    }
}

test "a deck that names trtol gets ngspice's steps, and one that does not ours" {
    // Oracle: the rule (docs/DECISIONS.md SC28): `trtol` is the factor of ngspice's own test, so who names it means that test, whatever he gives.
    var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
    defer pool.deinit(testing.allocator);
    for ([_][]const u8{ "", ".options reltol=1e-4 chgtol=1e-15 method=gear\n", ".options trtol=7\n", ".options reltol=1e-4 trtol=1\n" }, 0..) |options, k| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try std.mem.concat(arena.allocator(), u8, &.{ rectifier, options });
        var deck = try frontend.readText(testing.allocator, testing.io, &pool, &notes, "deck", text);
        defer deck.deinit();
        var job = try deck.build(testing.allocator, &pool, &notes, &asked.machine, .{});
        defer job.deinit();
        const wanted: @TypeOf(job.session.parameters.tran[0].grid) = if (k < 2) .own else .ngspice;
        try testing.expectEqual(wanted, job.session.parameters.tran[0].grid);
    }
}
