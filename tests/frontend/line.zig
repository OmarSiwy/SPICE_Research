//! Suite: lines without loss, a netlist's T, from the deck to the answer: at rest, over frequency and in time against
//! closed forms, side by side, from given values, and the analyses that cannot have one.
//! Cites: docs/DECISIONS.md T17, NL28; research/lines/README.md.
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

/// Everything the deck `text` asks for, run on one worker; in `arena`. What was said goes into `notes`.
fn answer(arena: Allocator, notes: *frontend.Notes, text: []const u8) !frontend.Simulated {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var deck = try frontend.readText(gpa, testing.io, &pool, notes, "deck", text);
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    return deck.simulate(&memory, arena, testing.io, &pool, notes, &machine, Unpinned{});
}

fn columnOf(result: core.Result, name: []const u8) !usize {
    for (result.varnames, 0..) |column, at| if (std.mem.eql(u8, column, name)) return at;
    return error.NoColumn;
}

// ---- tests ----

test "at rest a line is a wire, and over frequency it turns" {
    // Oracle: by hand. At rest 1 V over 50 and 100 ohms. With the angle a = 2 pi f td the far end is
    // R / ((S + R) cos a + j (Z + S R / Z) sin a) of the source, S and R the resistors at either end.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try answer(arena.allocator(), &notes, "wire\nv1 s 0 1 ac 1\nr1 s a 50\nt1 a 0 b 0 z0=75 td=1n rel=0.9\nr2 b 0 100\n.op\n.ac lin 3 100meg 300meg\n");
    const rest = told.results[0];
    for ([_][]const u8{ "v(a)", "v(b)", "t1#i1", "t1#i2" }, [_]f64{ 1.0 / 1.5, 1.0 / 1.5, 1.0 / 150.0, -1.0 / 150.0 }) |name, due| {
        errdefer std.debug.print("{s}\n", .{name});
        try testing.expectApproxEqRel(due, rest.data[try columnOf(rest, name)], 1e-9);
    }
    const swing = told.results[1];
    const at = 2 * try columnOf(swing, "v(b)");
    for (0..3, [_]f64{ 1e8, 2e8, 3e8 }) |point, hertz| {
        errdefer std.debug.print("{e} Hz\n", .{hertz});
        const angle = 2 * std.math.pi * hertz * 1e-9;
        const re = 150 * @cos(angle);
        const im = (75.0 + 50.0 * 100.0 / 75.0) * @sin(angle);
        const size = re * re + im * im;
        const row = swing.data[point * 2 * swing.varnames.len ..];
        try testing.expectApproxEqAbs(100 * re / size, row[at], 1e-9);
        try testing.expectApproxEqAbs(-100 * im / size, row[at + 1], 1e-9);
    }
    try testing.expectEqual(0, notes.rows.items.len);
}

test "an edge goes back and forth on a line, one step of the staircase a delay" {
    // Oracle: by hand. 1 V behind 10 ohms into 50: 5/6 V set out, double at the open end, and come back with -2/3 of
    // themselves each time. Two lines of 100 ohms side by side, in one call or two, are the one of 50.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{
        "t1 a 0 b 0 z0=50 td=1n",
        "x1 a b half m=2\n.subckt half p q\nt1 p 0 q 0 z0=100 td=1n\n.ends",
        "t1 a 0 b 0 z0=100 td=1n\nt2 a 0 b 0 zo=100 f=250meg",
    }) |line| {
        errdefer std.debug.print("{s}\n", .{line});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try arena.allocator().print("stairs\nv1 s 0 pulse(0 1 0.1n 10p 10p 1 2)\nr1 s a 10\n{s}\nr2 b 0 1e9\n.tran 20p 10n\n", .{line});
        const wave = (try answer(arena.allocator(), &notes, text)).results[0];
        try testing.expectEqual(1, notes.rows.items.len);
        const at = try columnOf(wave, "v(b)");
        var seen: u32 = 0;
        for (0..wave.npoints) |point| {
            const row = wave.data[point * wave.varnames.len ..][0..wave.varnames.len];
            // The edge that arrives last ends 10 ps after an odd number of delays.
            const since = (row[0] - 0.1e-9) / 1e-9 - 1;
            const arrived = @floor(since / 2);
            if (since > -0.02 and since - 2 * arrived < 0.02) continue;
            var due: f64 = 0;
            var part: f64 = 5.0 / 3.0;
            var edge: f64 = 0;
            while (edge <= arrived) : (edge += 1) {
                due += part;
                part *= -2.0 / 3.0;
            }
            try testing.expectApproxEqAbs(due, row[at], 2e-4);
            seen += 1;
        }
        try testing.expect(seen > 100);
    }
}

test "a line whose reference is not ground: both ends on one node, and a cable over a floating shield" {
    // Oracle: by hand between the edges, 0.8, 1.8 and 2.9 ns in; a tenth of the volt drives 30, 50 and 20 ohms at first, so
    // the shared reference is at 1/5. Over frequency the two-ports' equations solved apart from this program (the admittances
    // coth and csch of j w td over z0), which ngspice 47 meets to 1e-15.
    const pulse = "v1 s 0 dc 0 ac 1 pulse(0 1 0.1n 0.2n 0.2n 2n 10n)\n";
    const asked = ".tran 10p 3n 0 10p\n.ac lin 1 220meg 220meg\n";
    for ([_]struct { []const u8, []const u8, [3]f64, [2]f64 }{
        .{ "r1 s a 30\nt1 a r b r z0=50 td=1n rel=0.9\nr2 b r 80\nr3 r 0 20\n", "v(a)", .{ 7.0 / 10.0, 7.0 / 10.0, 9.0 / 130.0 }, .{ 0.6356308586692749, -0.025485545955093038 } },
        .{ "r1 s a 30\nt1 a r b r z0=50 td=1n rel=0.9\nr2 b r 80\nr3 r 0 20\n", "v(b)", .{ 1.0 / 5.0, 53.0 / 65.0, 37.0 / 65.0 }, .{ 0.3582243390937496, -0.5874940980168233 } },
        .{ "r1 s a 30\nt1 a r b r z0=50 td=1n rel=0.9\nr2 b r 80\nr3 r 0 20\n", "v(r)", .{ 1.0 / 5.0, 1.0 / 5.0, -3.0 / 65.0 }, .{ 0.24291276088715003, 0.016990363970062095 } },
        .{ "r1 s a 50\nt1 a x b y z0=50 td=1n rel=0.9\nt2 x 0 y 0 z0=100 td=1.4n rel=0.9\nr2 b y 50\nr3 x 0 5\nr4 y 0 200\n", "v(b)", .{ 0, 71.0 / 132.0, 71.0 / 132.0 }, .{ 0.04482056334946012, -0.5311130835386086 } },
        .{ "r1 s a 50\nt1 a x b y z0=50 td=1n rel=0.9\nt2 x 0 y 0 z0=100 td=1.4n rel=0.9\nr2 b y 50\nr3 x 0 5\nr4 y 0 200\n", "v(y)", .{ 0, 2.0 / 33.0, 2.0 / 33.0 }, .{ -0.04399648680656476, -0.061691454709606575 } },
    }) |case| {
        const cards, const name, const stretches, const swing = case;
        errdefer std.debug.print("{s}{s}\n", .{ cards, name });
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "reference\n", pulse, cards, asked }));
        const wave = told.results[0];
        const at = try columnOf(wave, name);
        for (stretches, [_]f64{ 0.8e-9, 1.8e-9, 2.9e-9 }) |due, moment| {
            const row = for (0..wave.npoints) |point| {
                if (wave.data[point * wave.varnames.len] >= moment) break point;
            } else return error.TooShort;
            try testing.expectApproxEqAbs(due, wave.data[row * wave.varnames.len + at], 1e-9);
        }
        const column = 2 * try columnOf(told.results[1], name);
        for (swing, told.results[1].data[column..][0..2]) |due, got| try testing.expectApproxEqAbs(due, got, 1e-9);
    }
}

test "noise and the parameters of ports through a line whose two ends share a reference that is not ground" {
    // Oracle: the same equations as above solved apart from this program: the three resistors' currents of 4 k T / R at
    // 300.15 K to v(b), and two ports of 50 and 100 ohms. ngspice 47 meets the noise to 2e-7, its constants' digits, the rest to 1e-13.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const heard = try answer(arena.allocator(), &notes, "noise\nv1 s 0 ac 1\nr1 s a 30\nt1 a r b r z0=50 td=1n rel=0.9\nr2 b r 80\nr3 r 0 20\n.noise v(b) v1 lin 1 220meg 220meg\n");
    for ([_][]const u8{ "onoise_spectrum", "inoise_spectrum" }, [_]f64{ 8.27385708749317e-10, 1.2024304092224584e-9 }) |name, due| {
        const step: usize = if (heard.results[0].is_complex) 2 else 1;
        try testing.expectApproxEqRel(due, heard.results[0].data[step * try columnOf(heard.results[0], name)], 1e-6);
    }
    const told = try answer(arena.allocator(), &notes, "ports\nv1 a 0 portnum 1 z0 50\nv2 b 0 portnum 2 z0 100\nt1 a r b r z0=75 td=1n rel=0.9\nr3 r 0 20\n.sp lin 1 220meg 220meg\n");
    for ([_][]const u8{ "s_1_1", "s_2_1", "s_1_2", "s_2_2" }, [_][2]f64{
        .{ 0.1223866924580137, 0.12663281377463392 }, .{ 0.18794702128962687, -0.7971352141866106 },
        .{ 0.18794702128962687, -0.7971352141866106 }, .{ -0.02172710579837145, 0.2351898544361608 },
    }) |name, due| {
        errdefer std.debug.print("{s}\n", .{name});
        const at = 2 * try columnOf(told.results[0], name);
        for (due, told.results[0].data[at..][0..2]) |want, got| try testing.expectApproxEqAbs(want, got, 1e-9);
    }
}

test "a line starts from what its card says under uic, and an analysis without a delay names it" {
    // Oracle: by hand. A line at 1 V along its length, both ends on its own impedance: each end falls to half at once, and to
    // zero when the other's wave is through.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const wave = (try answer(arena.allocator(), &notes, "given\nr1 a 0 50\nt1 a 0 b 0 z0=50 td=1n ic=1,0,1,0 rel=0.9\nr2 b 0 50\n.tran 20p 3n uic\n")).results[0];
    const at = try columnOf(wave, "v(b)");
    for (1..wave.npoints) |point| {
        const row = wave.data[point * wave.varnames.len ..][0..wave.varnames.len];
        if (@abs(row[0] - 1e-9) < 30e-12) continue;
        try testing.expectApproxEqAbs(@as(f64, if (row[0] < 1e-9) 0.5 else 0), row[at], 1e-3);
    }
    _ = try answer(arena.allocator(), &notes, "poles\nv1 a 0 1\nr1 a b 50\nt7 b 0 c 0 z0=50 td=1n rel=0.9\nr2 c 0 50\n.pz a 0 c 0 vol pz\n");
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "lines: t7") != null);
}

test "every analysis the guide names has the line, and the others name it" {
    // Oracle: by hand. 1 V over 50 and 100 ohms: a gain of 2/3, an output resistance of 100 / 3, a slope by r2 of
    // 50 / 150^2; the noise of both resistors at the far end where the line is half a wave, as if it were not there: 4 k T 100 / 3;
    // a matched line of 50 ohms sends all on and nothing back, turned by its angle.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {s}\n", .{ note.line, note.text });
    const deck = "all\nv1 s 0 1 ac 1\nr1 s a 50\nt1 a 0 b 0 z0=75 td=1n rel=0.9\nr2 b 0 100\n";
    const told = try answer(arena.allocator(), &notes, deck ++ ".dc v1 0 3 3\n.tf v(b) v1\n.sens v(b)\n.noise v(b) v1 lin 1 500meg 500meg\n");
    for (told.statuses) |status| try testing.expect(status == .complete);
    const swept = told.results[0];
    try testing.expectApproxEqRel(2, swept.data[swept.varnames.len + try columnOf(swept, "v(b)")], 1e-9);
    const gain = told.results[1];
    try testing.expectApproxEqRel(2.0 / 3.0, gain.data[try columnOf(gain, "transfer_function")], 1e-9);
    const slope = told.results[2];
    try testing.expectApproxEqRel(50.0 / (150.0 * 150.0), slope.data[try columnOf(slope, "r2")], 1e-6);
    const noise = told.results[3];
    try testing.expectApproxEqRel(@sqrt(4 * 1.380649e-23 * 300.15 * 100.0 / 3.0), noise.data[try columnOf(noise, "onoise_spectrum")], 1e-5);
    const ports = (try answer(arena.allocator(), &notes, "ports\nv1 a 0 dc 0 ac 1 portnum 1 z0 50\nt1 a 0 b 0 z0=50 td=1n rel=0.9\nv2 b 0 dc 0 ac 1 portnum 2 z0 50\n.sp lin 1 125meg 125meg\n")).results[0];
    const through = 2 * try columnOf(ports, "s_2_1");
    try testing.expectApproxEqAbs(@sqrt(0.5), ports.data[through], 1e-9);
    try testing.expectApproxEqAbs(-@sqrt(0.5), ports.data[through + 1], 1e-9);
    try testing.expectApproxEqAbs(0, ports.data[2 * try columnOf(ports, "s_1_1")], 1e-9);
    try testing.expectEqual(0, notes.rows.items.len);
    for ([_][]const u8{
        ".hb v(b) 1meg\n",
        ".hb 1meg\n",
        ".pss v(b) 1meg\n",
        ".pss 1meg\n",
        ".hb 1meg\n.hbac lin 1 1k 1k\n",
        ".hb 1meg\n.hbnoise v(b) v1 lin 1 1k 1k\n",
        ".pac 1meg lin 1 1k 1k 2\n",
        ".pnoise v(b) v1 lin 1 1k 1k 1meg 3\n",
        ".tran 0.1n 5n\n.trannoise v(b) time=1n\n",
    }) |card| {
        errdefer std.debug.print("{s}\n", .{card});
        var others: frontend.Notes = .init(testing.allocator);
        defer others.deinit();
        const swing = "swing\nv1 s 0 sin(0 1 1meg) ac 1\nr1 s a 50\nt1 a 0 b 0 z0=75 td=1n rel=0.9\nr2 b 0 100\nc2 b 0 1p\n";
        _ = try answer(arena.allocator(), &others, try std.mem.concat(arena.allocator(), u8, &.{ swing, card }));
        try testing.expect(others.rows.items.len > 0);
        try testing.expect(std.mem.find(u8, others.rows.items[0].text, "lines: t1") != null);
    }
}
