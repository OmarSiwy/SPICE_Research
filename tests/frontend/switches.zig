//! Suite: switches, a netlist's S and W, from the deck to the answer: where
//! one stands at rest, when it turns in each kind of band, an oscillator made
//! of one against its closed form, and what is refused.
//! Skips where the build has no `ideal_switch` (`-Dmodels=all` has).
//! Cites: ngspice 47 `swload.c`, `cswload.c`; docs/DECISIONS.md NL12, T26.
//!
//! Contents: tests, and `prepare`, by which a session says how many steps a transient takes at a time.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const frontend = @import("frontend");
const run = @import("run");
const asks = @import("asked.zig");

/// The columns of `result` as rows of a point.
const Points = struct {
    result: core.Result,

    fn column(points: Points, name: []const u8) !usize {
        for (points.result.varnames, 0..) |named, at| if (std.mem.eql(u8, named, name)) return at;
        return error.NoColumn;
    }

    fn value(points: Points, point: usize, at: usize) f64 {
        return points.result.data[point * points.result.varnames.len + at];
    }

    /// Whether the switch that pulls `name` from 1 V to ground is closed at the last point up to `time`.
    fn isClosed(points: Points, name: []const u8, time: f64) !bool {
        const at = try points.column(name);
        var point: usize = 0;
        while (point + 1 < points.result.npoints and points.value(point + 1, 0) <= time) point += 1;
        return points.value(point, at) < 0.5;
    }

    /// How many turns lie between the rises of `name` through `level`, and the mean time of one; the first begins where the run does and is not counted.
    fn rises(points: Points, name: []const u8, level: f64) !struct { f64, f64 } {
        const at = try points.column(name);
        var first: f64 = 0;
        var latest: f64 = 0;
        var count: f64 = -1;
        for (1..points.result.npoints) |point| {
            const from, const to = .{ points.value(point - 1, at), points.value(point, at) };
            if (!(from < level and to >= level)) continue;
            latest = points.value(point - 1, 0) + (level - from) / (to - from) * (points.value(point, 0) - points.value(point - 1, 0));
            count += 1;
            if (count == 0) first = latest;
        }
        return .{ count, (latest - first) / count };
    }
};

/// Has every transient go `steps` steps at a time.
const Together = struct {
    steps: u16,

    pub fn prepare(together: Together, session: *run.Session) void {
        session.overrides.window = together.steps;
    }
};

// ---- private ----

/// Everything the deck `text` asks for, where the build has switches; in `arena`.
fn answer(arena: Allocator, text: []const u8) !frontend.Simulated {
    if (!@hasField(device.Kind, "ideal_switch")) return error.SkipZigTest;
    return asks.answer(arena, text);
}

// ---- tests ----

test "at rest a switch stands by its control, and in its band by its flag or closed" {
    // Oracle: `swload.c:43-88` and `cswload.c:65-88`, by hand. Controls 0.1, 0.5 and 0.9 V about a band of 0.5 +- 0.2:
    // open, by the flag, closed. A band of zero or less is closed inside whatever the flag, and a W does not read its flag.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    inline for (.{ "", " ON", " OFF" }) |flag| {
        const answers = try answer(arena.allocator(), "at rest\nv1 s 0 1\nvl l 0 0.1\nvm m 0 0.5\nvh h 0 0.9\nr1 s a 1k\nr2 s b 1k\nr3 s c 1k\nr4 s d 1k\nr5 s e 1k\nr6 s f 1k\n" ++
            "i1 0 x 0.5m\nvx x 0 0\n" ++
            "s1 a 0 l 0 keeps" ++ flag ++ "\ns2 b 0 m 0 keeps" ++ flag ++ "\ns3 c 0 h 0 keeps" ++ flag ++ "\ns4 d 0 m 0 turns" ++ flag ++ "\ns5 e 0 m 0 none" ++ flag ++ "\nw1 f 0 vx amps" ++ flag ++ "\n" ++
            ".model keeps sw(vt=0.5 vh=0.2 ron=1 roff=1meg)\n.model turns sw(vt=0.5 vh=-0.2 ron=1 roff=1meg)\n.model none sw(vt=0.5 ron=1 roff=1meg)\n.model amps csw(it=0.5m ih=0.2m ron=1 roff=1meg)\n.op\n");
        const points: Points = .{ .result = answers.results[0] };
        for ([_]bool{ false, std.mem.eql(u8, flag, " ON"), true, true, true, false }, 'a'..) |closed, letter| {
            const wanted: f64 = if (closed) 1.0 / 1001.0 else 1e6 / 1.001e6;
            try testing.expectApproxEqRel(wanted, points.value(0, try points.column(&.{ 'v', '(', @intCast(letter), ')' })), 1e-9);
        }
    }
}

test "a switch turns where its control passes a level of its band, however long the step" {
    // Oracle: `swload.c`'s four states worked by hand on straight lines: up to 5 V in 1 us, down in 1, up to 2.6 and
    // down in 1 each, up to 5. A band of 2.5 +- 0.5 V that keeps closes at 3 V rising and opens at 2 V falling, and
    // 2.6 V does not reach it. One of zero turns at 2.5 V. One that turns on entry, its control taken the other way
    // round, starts above its band and closed, opens where the control reaches 2 V, closes at 3 V falling, and closes
    // again at 2 V falling where it was entered from there. The W sees the same in milliamperes.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const answers = try answer(arena.allocator(),
        \\turning
        \\v1 s 0 1
        \\vc c 0 pwl(0 0 1u 5 2u 0 3u 2.6 4u 0 5u 5)
        \\r1 s a 1k
        \\r2 s b 1k
        \\r3 s d 1k
        \\r4 s e 1k
        \\rc c x 1k
        \\vx x 0 0
        \\s1 a 0 c 0 keeps
        \\s2 b 0 0 c turned
        \\s3 d 0 c 0 none
        \\w1 e 0 vx amps
        \\.model keeps sw(vt=2.5 vh=0.5 ron=1 roff=1meg)
        \\.model turned sw(vt=-2.5 vh=-0.5 ron=1 roff=1meg)
        \\.model none sw(vt=2.5 ron=1 roff=1meg)
        \\.model amps csw(it=2.5m ih=0.5m ron=1 roff=1meg)
        \\.tran 50n 5u
    );
    const points: Points = .{ .result = answers.results[0] };
    const keeps = [_]f64{ 0.6e-6, 1.6e-6, 4.6e-6 };
    const Case = struct { []const u8, bool, []const f64 };
    for ([_]Case{
        .{ "v(a)", false, &keeps },
        .{ "v(b)", true, &.{ 0.4e-6, 1.4e-6, 2e-6 + 2.0 / 2.6 * 1e-6, 3e-6 + 0.6 / 2.6 * 1e-6, 4.4e-6 } },
        .{ "v(d)", false, &.{ 0.5e-6, 1.5e-6, 2e-6 + 2.5 / 2.6 * 1e-6, 3e-6 + 0.1 / 2.6 * 1e-6, 4.5e-6 } },
        .{ "v(e)", false, &keeps },
    }) |case| {
        const name, var closed, const turns = case;
        errdefer std.debug.print("{s}\n", .{name});
        for (turns) |time| {
            // A step is 50 ns long, and a tenth of that after a turn.
            try testing.expectEqual(closed, try points.isClosed(name, time - 0.1e-9));
            closed = !closed;
            try testing.expectEqual(closed, try points.isClosed(name, time + 6e-9));
        }
        try testing.expectEqual(closed, try points.isClosed(name, 5e-6));
    }
}

test "an oscillator made of a switch keeps the period of its closed form" {
    // Oracle: by hand: 5 V charges 1 nF through 1 kohm from 1.5 to 3.5 V in R C ln(3.5 / 1.5); 10 ohm across it take it
    // back toward 5 * 10 / 1010 V with the time constant of both in parallel. ngspice 47 at its defaults is 8.5% short.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const answers = try answer(arena.allocator(), "relaxation\nv1 in 0 5\nr1 in c 1k\nc1 c 0 1n\ns1 c 0 c 0 sm\n.model sm sw(vt=2.5 vh=1 ron=10)\n.tran 10n 20u uic\n");
    const points: Points = .{ .result = answers.results[0] };
    const low = 5.0 * 10.0 / 1010.0;
    const period = 1e-6 * @log(3.5 / 1.5) + 1e-9 * 1e4 / 1010.0 * @log((3.5 - low) / (1.5 - low));
    const count, const mean = try points.rises("v(c)", 2.5);
    try testing.expectEqual(22, count);
    try testing.expectApproxEqRel(period, mean, 1e-4);
}

test "a switch that empties its capacitor in a hundredth of a step lets go at its level, in the loop and in a window of steps" {
    // Oracle: by hand, as above: from 1.5 to 3.5 V over 100 kohm, and back over the switch toward 5 V by both resistances. At 0.1, 1 and 10 ohm the way back
    // is 1 to 100 ns of a step of 10 us (docs/DECISIONS.md T26; the program before was 37%, 14% and 0.4% long). A window has the loop take a device with a memory,
    // and had not seen that this one has: its level is above every volt the run begins with.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    if (!@hasField(device.Kind, "ideal_switch")) return error.SkipZigTest;
    inline for (.{ 0.1, 1.0, 10.0 }) |on| for ([_]u16{ 1, 4 }) |steps| {
        const text = std.fmt.comptimePrint("fast\nv1 in 0 5\nr1 in c 100k\nc1 c 0 10n\ns1 c 0 c 0 sm\n.model sm sw(vt=2.5 vh=1 ron={d})\n.tran 10u 20m uic\n", .{on});
        const points: Points = .{ .result = (try asks.answerAs(arena.allocator(), &notes, 1, text, Together{ .steps = steps })).results[0] };
        const low = 5.0 * on / (1e5 + on);
        const period = 1e-3 * @log(3.5 / 1.5) + 1e-8 * on * 1e5 / (1e5 + on) * @log((3.5 - low) / (1.5 - low));
        const count, const mean = try points.rises("v(c)", 2.5);
        try testing.expectEqual(22, count);
        try testing.expectApproxEqRel(period, mean, 1e-3);
    };
}

test "a W that is ON starts closed without an operating point, and an S does not" {
    // Oracle: `cswload.c:39-56` and `dctran.c:387-392`: the flag is the state the first step keeps inside the band;
    // `swload.c:99-108`: an S reads the unsolved control, 0 V, which lies under its band.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const answers = try answer(arena.allocator(), "uic\nv1 s 0 1\ni1 0 x 0.5m\nvx x 0 0\nvc c 0 0.5\nr1 s a 1k\nr2 s b 1k\nr3 s d 1k\nw1 a 0 vx amps ON\nw2 b 0 vx amps\ns1 d 0 c 0 volts ON\n" ++
        ".model amps csw(it=0.5m ih=0.2m ron=1 roff=1meg)\n.model volts sw(vt=0.5 vh=0.2 ron=1 roff=1meg)\n.tran 1u 5u uic\n");
    const points: Points = .{ .result = answers.results[0] };
    for ([_][]const u8{ "v(a)", "v(b)", "v(d)" }, [_]bool{ true, false, false }) |name, closed| {
        try testing.expectEqual(closed, try points.isClosed(name, 1e-6));
        try testing.expectEqual(closed, try points.isClosed(name, 5e-6));
    }
}

test "a sweep over a switch that remembers is refused by its name, and one over a switch that does not is answered" {
    // Oracle: DECISIONS NL12: the points of a sweep do not know one another. Without a band 0 to 5 V in halves
    // leave the switch open up to 2 V; at 2.5 V, its level, it is closed as at rest.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = "sweep\nvc c 0 0\nv1 s 0 1\nr1 s a 1k\ns1 a 0 c 0 sm\n.dc vc 0 5 0.5\n.model sm sw(ron=1 vt=2.5";
    const refused = try answer(arena.allocator(), text ++ " vh=0.5)\n");
    try testing.expectEqualStrings("ideal_switch", @tagName(refused.refusal.?.hysteresis));
    const answers = try answer(arena.allocator(), text ++ ")\n");
    try testing.expectEqual(null, answers.refusal);
    const points: Points = .{ .result = answers.results[0] };
    for (0..11) |point| try testing.expectEqual(point >= 5, points.value(point, try points.column("v(a)")) < 0.5);
}

test "a switch with a band in a period, or in a transient's noise, is refused by its name" {
    // Oracle: DECISIONS P9: neither carries a position along; both ended as not complete and gave no reason.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = "period\nv1 lo 0 sin(0 1 1meg)\nv2 a 0 1\ns1 a out lo 0 sm\nr1 out 0 1k\nc1 out 0 1p\n.model sm sw(vt=0.1 vh=0.1 ron=100 roff=100k)\n";
    for ([_][]const u8{ ".pss 1meg 256\n", ".hb 1meg 32\n", ".tran 10n 1u\n.trannoise v(out) points=2\n" }) |cards| {
        const refused = try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ text, cards }));
        try testing.expectEqualStrings("ideal_switch", @tagName(refused.refusal.?.position));
    }
}

test "a converter runs on at tight tolerances, through steps where one last digit on its capacitor is a current" {
    // Oracle: ngspice 47 finishes this run, and comes to 8.3738 V and 2.3274 A with a longest step of 1 ns (8.3724 V with
    // its own; its switch turns at the end of a step). Before SC18 the run stopped at 36 of its 45 us.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const answers = try answer(arena.allocator(), "step-down converter\nvin in 0 12\nvg g 0 pulse(0 5 0 20n 20n 850n 2u)\ns1 in sw g 0 sm\nd1 0 sw df\nl1 sw out 10u\nc1 out e 22u\nr1 e 0 20m\nrl out 0 5\n" ++
        ".model sm sw(vt=2.5 vh=0.5 ron=50m roff=1e8)\n.model df d(is=1e-7 n=1.05 rs=30m cjo=200p tt=0)\n.options reltol=1e-6 vntol=1e-9 abstol=1e-13 trtol=1\n.tran 20n 45u uic\n");
    const points: Points = .{ .result = answers.results[0] };
    const last = points.result.npoints - 1;
    try testing.expectApproxEqRel(45e-6, points.value(last, 0), 1e-9);
    try testing.expectApproxEqRel(8.3738, points.value(last, try points.column("v(out)")), 1e-3);
    try testing.expectApproxEqRel(2.3274, points.value(last, try points.column("i(l1)")), 1e-3);
}

test "a converter that switches itself runs on where rounding moves its capacitor by more than the tolerances asked for" {
    // Oracle: ngspice 47 finishes this run; the values are its own with a longest step of 1 ns. The rounding of 22 uF at steps of 1e-16 s meets 50 milliohm and
    // moves v(e), some 20 mV, by 12 uV, which is 580 times what these tolerances allow that node.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const answers = try answer(arena.allocator(), "ripple\nvin in 0 12\nvr ref 0 5\ns1 in sw ref out sm\nd1 0 sw df\nl1 sw out 10u\nc1 out e 22u\nr1 e 0 50m\nrl out 0 5\n" ++
        ".model sm sw(vt=0 vh=20m ron=50m roff=1e8)\n.model df d(is=1e-7 n=1.05 rs=30m cjo=200p tt=0)\n.options reltol=1e-6 vntol=1e-9 abstol=1e-13 trtol=1\n.tran 20n 20u uic\n");
    const points: Points = .{ .result = answers.results[0] };
    const last = points.result.npoints - 1;
    try testing.expectApproxEqRel(20e-6, points.value(last, 0), 1e-9);
    try testing.expectApproxEqRel(7.5935, points.value(last, try points.column("v(out)")), 1e-3);
    try testing.expectApproxEqRel(8.9334, points.value(last, try points.column("i(l1)")), 1e-3);
}

test "a point where a closed switch stands inside its band is found" {
    // Oracle: by hand, and ngspice 47 to its seven digits. A clamp to 15 V closes when its node is 0.5 V above and opens at 0.1 V. Open, 300 ohm from 18 V bring the node to 18 V: it
    // closes; closed, the node is (18/300 + 15/50) / (1/300 + 1/50 + 1/1meg), 0.43 V above, where a closed switch stays so. No other position has a point.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "clamp\nvp p 0 15\nvi ip 0 18\nr1 ip a 300\nr2 a 0 1meg\ns1 p a a p sm\n.model sm sw(ron=50 roff=1e9 vt=0.3 vh=0.2)\n.op\n");
    try testing.expect(told.statuses[0] == .complete);
    const points: Points = .{ .result = told.results[0] };
    try testing.expectApproxEqRel((18.0 / 300.0 + 15.0 / 50.0) / (1.0 / 300.0 + 1.0 / 50.0 + 1e-6), points.value(0, try points.column("v(a)")), 1e-8);
}

test "no point is told where a switch would turn" {
    // Oracle: by hand (the first is `sprack`'s, and the guide's own relaxation). Open, the resistor leaves 5 V on the switch's control, which closes it at 3.5 V; closed, 10 ohm leave 50 mV, which opens it
    // at 1.5 V: no position has a point. The second has a diode beside it.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{
        "v1 in 0 5\nr1 in c 1k\nc1 c 0 1n\ns1 c 0 c 0 sm\n.model sm sw(vt=2.5 vh=1 ron=10)\n",
        "v1 in 0 5\nr1 in c 1k\nc1 c 0 1n\ns1 c 0 c 0 sm\nd1 c d dm\nr2 d 0 1meg\n.model dm d\n.model sm sw(vt=2.5 vh=1 ron=10)\n",
    }) |cards| {
        const told = try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ "none\n", cards, ".op\n" }));
        try testing.expect(told.statuses[0] != .complete);
    }
}

test "what starts from a point where a closed switch stands inside its band has it closed" {
    // Oracle: by hand. The clamp of the test above stays closed as long as nothing moves, so a run stands at its point. Its small signals see 300 ohm against 50 ohm and a megohm,
    // and the noise there is that of the three conductances, 4 k T over their sum. ngspice 47 has 0.9997 for the .ac, the switch open: in MODEINITSMSIG its `swload.c`
    // takes the state from before the operating point, so that every closed switch is open there, one far above its band as well.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "clamp\nvp p 0 15\nvi ip 0 dc 18 ac 1\nr1 ip a 300\nr2 a 0 1meg\ns1 p a a p sm\n.model sm sw(ron=50 roff=1e9 vt=0.3 vh=0.2)\n" ++
        ".tran 1u 10u\n.ac lin 1 1k 1k\n.tf v(a) vi\n.noise v(a) vi lin 1 1k 1k\n.sens v(a)\n");
    for (told.statuses) |status| try testing.expect(status == .complete);
    const siemens = 1.0 / 300.0 + 1.0 / 50.0 + 1e-6;
    const steps: Points = .{ .result = told.results[0] };
    for (0..steps.result.npoints) |point| try testing.expectApproxEqRel((18.0 / 300.0 + 15.0 / 50.0) / siemens, steps.value(point, try steps.column("v(a)")), 1e-6);
    const gain = 1.0 / 300.0 / siemens;
    const swept = told.results[1];
    const column = for (swept.varnames, 0..) |name, at| {
        if (std.mem.eql(u8, name, "v(a)")) break at;
    } else return error.NoColumn;
    try testing.expectApproxEqRel(gain, swept.data[2 * column], 1e-6);
    try testing.expectApproxEqRel(gain, told.results[2].data[0], 1e-6);
    const density = 4 * 1.38064852e-23 * 300.15 / siemens;
    const total = for (told.results[3].varnames, 0..) |name, at| {
        if (std.mem.eql(u8, name, "onoise_spectrum")) break told.results[3].data[at];
    } else return error.NoColumn;
    try testing.expectApproxEqRel(density, total * total, 1e-4);
    const slope = for (told.results[4].varnames, 0..) |name, at| {
        if (std.mem.eql(u8, name, "vi")) break told.results[4].data[at];
    } else return error.NoColumn;
    try testing.expectApproxEqRel(gain, slope, 1e-6);
}

test "a switch that holds a coil's current between two levels turns at every one of them" {
    // Oracle: the levels, by hand. A W turns at 300 and 400 mA; between them 47 uH lets the current move by at most
    // 12 V / 47 uH, 13 mA in a step of 50 ns, so it never leaves 285 to 415 mA once it is there, and by the slopes of
    // some 9 and 3.4 V over the coil it turns about every 1 us. Where the switch turned unseen by its watch it ran to 1.68 A.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const answers = try answer(arena.allocator(), "current driver\nvin in 0 12\nw1 in sw vs wm\nd1 0 sw df\nl1 sw a 47u\nvs a b 0\nrl b out 1\nd2 out 0 dl\n" ++
        ".model wm csw(it=350m ih=50m ron=1e8 roff=100m)\n.model df d(is=1e-7 n=1.05 rs=30m cjo=200p tt=0)\n.model dl d(is=1e-18 n=2 rs=500m)\n.tran 50n 60u uic\n");
    const points: Points = .{ .result = answers.results[0] };
    const coil = try points.column("i(l1)");
    const node = try points.column("v(sw)");
    var turns: u32 = 0;
    for (1..points.result.npoints) |point| {
        if (points.value(point, 0) < 5e-6) continue;
        const current = points.value(point, coil);
        try testing.expect(current > 0.285 and current < 0.415);
        if ((points.value(point, node) > 6) != (points.value(point - 1, node) > 6)) turns += 1;
    }
    try testing.expect(turns >= 45 and turns <= 65);
}
