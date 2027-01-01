//! Suite: a period with edges: `.pss` takes the steps that a transient
//! would, holds them, says by itself how far it may be off, and what stands on it
//! is right: switches without a band, converters, small signals and noise.
//! Cites: docs/DECISIONS.md P36.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const frontend = @import("frontend");
const asks = @import("asked.zig");
const at = asks.at;

/// A nanofarad that a switch of 1 kilohm charges from 1 V for a quarter of each microsecond, and 4 kilohm empty. The switch has no band and turns in the middle of its
/// edges of 1 ns.
const sampler = "sampler\nva a 0 1 ac 1\nvg g 0 pulse(0 1 0 1n 1n 249n 1u)\ns1 a x g 0 sm\nr1 x 0 4k\nc1 x 0 1n\n.model sm sw(vt=0.5 ron=1k roff=1e15)\n";

/// Its period by hand: closed the capacitor goes toward 0.8 V with 0.8 us, open toward nothing with 4 us. The volts at its end, the largest, and the mean.
const sampled: struct { low: f64, high: f64, mean: f64 } = blk: {
    const on, const off = .{ @exp(-0.25 / 0.8), @exp(-0.75 / 4.0) };
    const high = 0.8 * (1 - on) / (1 - on * off);
    const low = high * off;
    break :blk .{ .low = low, .high = high, .mean = 0.8 * 0.25 + (low - 0.8) * 0.8 * (1 - on) + high * 4.0 * (1 - off) };
};

/// Three volts pumped up by two clocks.
const pump = "pump\n.model d d is=1e-12 n=1.05 rs=0.2 cjo=0.1p\nvd v 0 3 ac 1\nva a 0 pulse(0 3 0 5n 5n 490n 1u)\nvb b 0 pulse(3 0 0 5n 5n 490n 1u)\nd0 v x1 d\nd1 x1 x2 d\nd2 x2 out d\nc1 x1 a 1n\nc2 x2 b 1n\nco out 0 10n\nro out 0 100k\n";

// ---- private ----

/// Everything the deck `text` asks for on `workers` workers; in `arena`. Fails where something has no answer.
fn answer(arena: Allocator, notes: *frontend.Notes, workers: u32, text: []const u8) !frontend.Simulated {
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    const told = try asks.answerBy(arena, notes, workers, text);
    if (told.refusal) |why| {
        std.debug.print("refused: {t}\n", .{why});
        return error.Refused;
    }
    for (told.statuses, told.results) |status, result| if (status != .complete) {
        std.debug.print("{s}: {t}\n", .{ result.plotname, status });
        return error.NotComplete;
    };
    return told;
}

/// The mean, the least and the largest of `name` over the whole of `wave`, by the lines between its points.
fn meanOf(wave: core.Result, name: []const u8) ![3]f64 {
    const width, const column = .{ wave.varnames.len, try asks.columnOf(wave, name) };
    var sum: f64 = 0;
    var ends = [2]f64{ wave.data[column], wave.data[column] };
    for (1..wave.npoints) |point| {
        const before, const here = .{ wave.data[(point - 1) * width ..][0..width], wave.data[point * width ..][0..width] };
        sum += (here[0] - before[0]) * (before[column] + here[column]) / 2;
        ends = .{ @min(ends[0], here[column]), @max(ends[1], here[column]) };
    }
    return .{ sum / (wave.data[(wave.npoints - 1) * width] - wave.data[0]), ends[0], ends[1] };
}

// ---- tests ----

test "a converter's period is right at any number of steps, whatever part of one its edges fall in" {
    // Oracle: by hand. A coil has no mean volt, so the mean behind it is the pulse's own: 5 V for 400 ns and the halves of two edges of 2 ns, 2.01 V of a microsecond. The
    // ripple is 74 mV, and equal steps were 1 to 15% of that off, by where the edges fell between them. The capacitor's charge comes back each period,
    // so the coil's mean current is the load's.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]u32{ 100, 250, 256, 300 }) |steps| {
        errdefer std.debug.print("{d} steps\n", .{steps});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const wave = (try answer(arena.allocator(), &notes, 1, try arena.allocator().print("step-down\nvg sw 0 pulse(0 5 0 2n 2n 400n 1u)\nl1 sw out 2u\nc1 out 0 1u\nr1 out 0 5\n.pss 1meg {d}\n", .{steps}))).results[0];
        const volts = try meanOf(wave, "v(out)");
        const ripple = 5 * 0.402 * 0.598 * 1e-12 / (8 * 2e-6 * 1e-6);
        try testing.expectApproxEqAbs(2.01, volts[0], 2e-3 * ripple);
        try testing.expectApproxEqRel(ripple, volts[2] - volts[1], 3e-2);
        try testing.expectApproxEqAbs(2.01 / 5.0, (try meanOf(wave, "i(l1)"))[0], 1e-4);
        try testing.expectEqual(0, notes.rows.items.len);
        // The ends of the card's equal steps are among the points.
        for (0..steps + 1) |step| {
            const time = 1e-6 * @as(f64, @floatFromInt(step)) / @as(f64, @floatFromInt(steps));
            for (0..wave.npoints) |point| {
                if (@abs((try at(wave, "time", point)).re - time) <= 1e-21) break;
            } else return error.NoPoint;
        }
    }
}

test "a switch without a band has its period, one with a band is refused by its name, and harmonics have neither" {
    // Oracle: by hand, `sampled`. Between two positions of a switch that remembers, the points of a period do not say which it has (DECISIONS P9).
    if (!@hasField(device.Kind, "ideal_switch")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const wave = (try answer(arena.allocator(), &notes, 1, sampler ++ ".pss 1meg 256\n")).results[0];
    const volts = try meanOf(wave, "v(x)");
    for ([_]f64{ sampled.mean, sampled.low, sampled.high }, volts) |want, got| try testing.expectApproxEqAbs(want, got, 1e-3 * sampled.high);
    for ([_][]const u8{ ".model sm sw(vt=0.5 vh=0.1)\n.pss 1meg 256\n", ".model sm sw(vt=0.5)\n.hb 1meg 8\n" }) |cards| {
        const refused = try asks.answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "period\nv1 g 0 sin(0 1 1meg)\nv2 a 0 1\ns1 a x g 0 sm\nr1 x 0 1k\n", cards }));
        try testing.expectEqualStrings("ideal_switch", @tagName(refused.refusal.?.position));
    }
}

test "small signals and noise about a period with edges" {
    // Oracle: by hand. The circuit is linear in its supply, so a volt more of it that stays adds `sampled.mean`, and that is what a slow one gives. A conductance with the noise that
    // belongs to it leaves k T / C on a capacitor whatever it does in time: at any moment the integral of the density over the frequency, by trapezoids in its logarithm.
    // The second capacitor is small: one that remembered the period before would hear the clock's harmonics as peaks that no such sum sees.
    if (!@hasField(device.Kind, "ideal_switch")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try answer(arena.allocator(), &notes, 1, sampler ++ ".pac 1meg lin 1 1 1\n.pxf v(x) 1meg lin 1 1 1\n");
    try testing.expectApproxEqAbs(sampled.mean, (try at(told.results[0], "v(x)_h0", 0)).re, 3e-3 * sampled.mean);
    try testing.expectApproxEqAbs(sampled.mean, (try at(told.results[1], "pxf_h0(va#branch)", 0)).re, 3e-3 * sampled.mean);
    const noise = (try answer(arena.allocator(), &notes, 1, "forgets\nva a 0 1\nvg g 0 pulse(0 1 0 1n 1n 499n 1u)\ns1 a x g 0 sm\nr1 x 0 4k\nc1 x 0 20p\n.model sm sw(vt=0.5 ron=1k roff=1e15)\n.pss 1meg 256\n.ptdnoise v(x) time=800n dec 10 10k 3g\n")).results[1];
    var sum: f64 = 0;
    var before: [2]f64 = undefined;
    for (0..noise.npoints) |point| {
        const hertz, const density = .{ (try at(noise, "frequency", point)).re, (try at(noise, "ptdnoise_density", point)).re };
        sum += if (point == 0) hertz * density else (hertz * density + before[0] * before[1]) / 2 * @log(hertz / before[0]);
        before = .{ hertz, density };
    }
    errdefer std.debug.print("{e}\n", .{sum});
    try testing.expectApproxEqRel(1.380649e-23 * 300.15 / 20e-12, sum, 2e-2);
}

test "the noise of a transient behind a switch without a band" {
    // Oracle: by hand. What conductances of their own noise put on a capacitor from none is (k T / C) (1 - exp(-2 q)), `q` the integral of their sum over C: in 2.6 us the switch
    // is closed for three quarters of a microsecond, at 0.8 us, and open for 1.85, at 4 us.
    if (!@hasField(device.Kind, "ideal_switch")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try answer(arena.allocator(), &notes, 1, sampler ++ ".tran 2n 3u\n.trannoise v(x) time=2.6u\n");
    const want = @sqrt(1.380649e-23 * 300.15 / 1e-9 * (1.0 - @exp(-2.0 * (0.75 / 0.8 + 1.85 / 4.0))));
    try testing.expectApproxEqRel(want, (try at(told.results[1], "onoise", 0)).re, 2e-3);
}

test "a period whose steps do not hold it says so, by no less than it is off" {
    // Oracle: a transient ten times as careful as the defaults, 2,000 periods long: a mean of 7.420502 V and a ripple of 3.95 mV behind three diodes. A charge that a step loses
    // at the clock's edges is lost in every one of the thousand periods that the output remembers.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const wave = (try answer(arena.allocator(), &notes, 1, pump ++ ".pss 1meg 128\n")).results[0];
    const off = @abs((try meanOf(wave, "v(out)"))[0] - 7.420502) / 3.95e-3;
    try testing.expect(off > 3e-3);
    const said = for (notes.rows.items) |note| {
        if (std.mem.find(u8, note.text, "steps half as long")) |_| break note.text;
    } else return error.NotTold;
    errdefer std.debug.print("{e} off, and said: {s}\n", .{ off, said });
    try testing.expect(std.mem.find(u8, said, "v(out)") != null);
    const from = std.mem.find(u8, said, "moves by ").? + "moves by ".len;
    const told = try std.fmt.parseFloat(f64, said[from..std.mem.findPos(u8, said, from, "%").?]);
    try testing.expect(off <= told / 100);
}

test "a sine in steps that are too long for it gets its own, and one in as many as it needs keeps them equal" {
    // Oracle: by hand, `v = A / sqrt(1 + x^2)`, `x = w R C = 1`. ngspice's test lets a step of a sine be 0.71 of a radian and a tenth, 8 of them a turn. Of a sine of three
    // turns in the card's period 16 steps are 5.3 a turn and do not stand, 32 do.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const deck = "slow\nv1 a 0 sin(0 1 3k)\nr1 a b 1k\nc1 b 0 53.051648n\n.pss 1k ";
    const short = (try answer(arena.allocator(), &notes, 1, deck ++ "16\n")).results[0];
    try testing.expect(short.npoints > 17);
    const volts = try meanOf(short, "v(b)");
    try testing.expectApproxEqAbs(@sqrt(0.5), volts[2], 1e-2);
    try testing.expectEqual(33, (try answer(arena.allocator(), &notes, 1, deck ++ "32\n")).results[0].npoints);
}

test "a period with edges has the same bytes on one worker, four and sixteen" {
    // Oracle: the run on one worker. What stands on the period reads it.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const deck = pump ++ ".pss 1meg 128\n.pac 1meg lin 1 1k 1k\n.pnoise v(out) vd lin 1 1k 1k 1meg\n";
    const alone = try answer(arena.allocator(), &notes, 1, deck);
    for ([_]u32{ 4, 16 }) |workers| {
        const together = try answer(arena.allocator(), &notes, workers, deck);
        for (alone.results, together.results) |one, other| try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(one.data), std.mem.sliceAsBytes(other.data));
    }
}
