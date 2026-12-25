//! Suite: a netlist's cards for radio circuits, from the deck to the answer:
//! ports and the parameters of any number of them (`.sp`), the spectrum of a
//! transient (`.four`, `.fft`), and what is refused by name.
//! Cites: ngspice 47 `vsrcload.c`, `vsrcacld.c` (a port has its impedance in
//! series in every analysis, without noise), `cktspdum.c` (the columns),
//! `fourier.c` (200 samples of the last period).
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
const Complex = std.math.Complex(f64);

const machine: plan.machine.Machine = .{ .host = .{ .name = "fixture" } };

const Unpinned = struct {
    pub fn prepare(_: Unpinned, _: *run.Session) void {}
};

// ---- private ----

/// Everything the deck `text` asks for, run on one worker; in `arena`.
fn answer(arena: Allocator, text: []const u8) !frontend.Simulated {
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    return answerWith(arena, &notes, text);
}

/// `answer`, and into `notes` what was said on the way.
fn answerWith(arena: Allocator, notes: *frontend.Notes, text: []const u8) !frontend.Simulated {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var deck = try frontend.readText(gpa, testing.io, &pool, notes, "deck", text);
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    return deck.simulate(&memory, arena, testing.io, &pool, notes, &machine, Unpinned{});
}

/// Column `name` of `result` at `point`; a real result has no second part.
fn at(result: core.Result, name: []const u8, point: usize) !Complex {
    for (result.varnames, 0..) |column, row| if (std.mem.eql(u8, column, name)) {
        const value = point * result.varnames.len + row;
        return if (result.is_complex) .init(result.data[2 * value], result.data[2 * value + 1]) else .init(result.data[value], 0);
    };
    std.debug.print("no column '{s}'\n", .{name});
    return error.NoColumn;
}

fn expectNear(want: Complex, got: Complex, tolerance: f64) !void {
    if (want.sub(got).magnitude() <= tolerance) return;
    std.debug.print("{e} {e}j, not {e} {e}j\n", .{ got.re, got.im, want.re, want.im });
    return error.TestExpectedApproxEqAbs;
}

// ---- tests ----

test "the parameters of one port, of two unlike ones and of three" {
    // Oracle: by hand. A load R on Z0 reflects (R - Z0) / (R + Z0), a capacitor (1 - jwCZ0) / (1 + jwCZ0). 25 ohm between
    // ports of 25 and 100: the sum is 150, so 100 / 150 and -50 / 150 come back and 2 sqrt(25 100) / 150 goes through.
    // Three arms of Z0 / 3 match each port and halve the wave to the others.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Case = struct { []const u8, []const u8, Complex };
    const w = 2 * std.math.pi * 1e6 * 1e-9 * 50.0;
    const below = 1 + w * w;
    const cases = [_]Case{
        .{ "v1 a 0 dc 0 portnum 1\nr1 a 0 25\n", "s_1_1", .init(-1.0 / 3.0, 0) },
        .{ "v1 a 0 dc 0 portnum 1 z0 50\nr1 a 0 25\n", "y_1_1", .init(0.04, 0) },
        .{ "v1 a 0 dc 0 portnum 1 z0 50\nr1 a 0 25\n", "z_1_1", .init(25, 0) },
        .{ "v1 a 0 ac 7 portnum 1 z0=50\nc1 a 0 1n\n", "s_1_1", .init((1 - w * w) / below, -2 * w / below) },
        .{ "v1 a 0 portnum 1 z0 25\nr1 a b 25\nv2 b 0 portnum 2 z0 100\n", "s_1_1", .init(2.0 / 3.0, 0) },
        .{ "v1 a 0 portnum 1 z0 25\nr1 a b 25\nv2 b 0 portnum 2 z0 100\n", "s_2_2", .init(-1.0 / 3.0, 0) },
        .{ "v1 a 0 portnum 1 z0 25\nr1 a b 25\nv2 b 0 portnum 2 z0 100\n", "s_2_1", .init(2.0 / 3.0, 0) },
        .{ "v1 a 0 portnum 1 z0 25\nr1 a b 25\nv2 b 0 portnum 2 z0 100\n", "y_2_1", .init(-0.04, 0) },
        // The numbers count, not the order of the cards; a port need not stand on ground.
        .{ "v1 b c portnum 2 z0 100\nr1 a b 25\nr2 c 0 1\nv2 a c portnum 1 z0 25\n", "s_1_1", .init(2.0 / 3.0, 0) },
        .{ "v1 a 0 portnum 1\nv2 b 0 portnum 2\nv3 c 0 portnum 3\nr1 a m {50/3}\nr2 b m {50/3}\nr3 c m {50/3}\n", "s_2_2", .init(0, 0) },
        .{ "v1 a 0 portnum 1\nv2 b 0 portnum 2\nv3 c 0 portnum 3\nr1 a m {50/3}\nr2 b m {50/3}\nr3 c m {50/3}\n", "s_3_1", .init(0.5, 0) },
        // A path from port 1 to port 2 alone: rows are where it comes out, columns where it goes in.
        .{ "v1 a 0 portnum 1\nr1 a 0 50\ne1 x 0 a 0 2\nr2 x b 50\nv2 b 0 portnum 2\n", "s_2_1", .init(1, 0) },
        .{ "v1 a 0 portnum 1\nr1 a 0 50\ne1 x 0 a 0 2\nr2 x b 50\nv2 b 0 portnum 2\n", "s_1_2", .init(0, 0) },
    };
    for (cases) |case| {
        errdefer std.debug.print("{s}{s}\n", .{ case[0], case[1] });
        const text = try std.mem.concat(arena.allocator(), u8, &.{ "ports\n", case[0], ".sp lin 2 1meg 2meg\n" });
        const told = try answer(arena.allocator(), text);
        try testing.expectEqual(1, told.results.len);
        try testing.expectEqualStrings("SP Analysis", told.results[0].plotname);
        try testing.expectEqual(2, told.results[0].npoints);
        try expectNear(case[2], try at(told.results[0], case[1], 0), 1e-12 + 1e-12 * case[2].magnitude());
    }
}

test "a parameter is saved by its bare name" {
    // Oracle: ngspice, whose `.save s_1_1` keeps that and the frequency.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "ports\nv1 a 0 portnum 1\nr1 a 0 25\n.sp lin 1 1k 1k\n.save S_1_1\n");
    try testing.expectEqual(2, told.results[0].varnames.len);
    try expectNear(.init(-1.0 / 3.0, 0), try at(told.results[0], "s_1_1", 0), 1e-12);
}

test "the parameters of ports go to a file other programs read, whole and with the ports' impedances" {
    // Oracle: by hand. 75 ohm at port 1 of 25: S11 = 50/100. 1 V behind it leaves 0.75 there, twice that behind 25 ohm into
    // port 2 of 100: 1.2 V, so S21 = 2 * 1.2 * sqrt(25/100), S22 = -75/125, and nothing comes back. The lines and their order
    // (S11 S21 S12 S22) are the Touchstone 2.0 specification's, with an impedance a port.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    const told = try answer(arena.allocator(), "ports\nv1 a 0 portnum 1 z0 25\nr1 a 0 75\ne1 x 0 a 0 2\nr2 x b 25\nv2 b 0 portnum 2 z0 100\n.op\n.sp lin 1 1meg 1meg\n.save s_1_1\n");
    const path = try std.fs.path.join(arena.allocator(), &.{ ".zig-cache", "tmp", &folder.sub_path, "two.s2p" });
    try told.write(testing.allocator, testing.io, .{ .format = .touchstone, .path = path });
    const text = try folder.dir.readFileAlloc(testing.io, "two.s2p", arena.allocator(), .limited(1 << 16));
    const head = "! ports\n[Version] 2.0\n# Hz S RI R 25\n[Number of Ports] 2\n[Two-Port Data Order] 21_12\n[Number of Frequencies] 1\n[Reference] 25 100\n[Network Data]\n";
    try testing.expectStringStartsWith(text, head);
    var numbers = std.mem.tokenizeAny(u8, text[head.len..], " \n");
    for ([_]f64{ 1e6, 0.5, 0, 1.2, 0, 0, 0, -0.6, 0 }) |due| {
        try testing.expectApproxEqAbs(due, try std.fmt.parseFloat(f64, numbers.next().?), 1e-12 * @max(1, due));
    }
    try testing.expectEqualStrings("[End]", numbers.next().?);
    // CITIfile A.01.01 names them `S[into,from]`.
    try told.write(testing.allocator, testing.io, .{ .format = .citi, .path = path });
    const citi = try folder.dir.readFileAlloc(testing.io, "two.s2p", arena.allocator(), .limited(1 << 16));
    for ([_][]const u8{ "DATA S[1,1] RI", "DATA S[1,2] RI", "DATA S[2,1] RI", "DATA S[2,2] RI" }) |line| try testing.expect(std.mem.find(u8, citi, line) != null);
    // A deck without ports has nothing for such a file.
    const none = try answer(arena.allocator(), "none\nr1 a 0 1\n.op\n");
    try testing.expectError(error.NotSParameterData, none.write(testing.allocator, testing.io, .{ .format = .citi, .path = path }));
}

test "a port has its impedance in series in every analysis, and that makes no noise" {
    // Oracle: by hand. 1 V behind 50 ohm into 50: half of it, and 10 mA. R1's noise sees both in parallel, so the
    // output's density is sqrt(4 k T 50 (1/2)^2) and the input's twice that.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "port\nv1 a 0 dc 1 ac 1 portnum 1 z0 50\nr1 a 0 50\n.op\n.ac lin 1 1k 1k\n.noise v(a) v1 dec 1 1k 10k\n");
    try expectNear(.init(0.5, 0), try at(told.results[0], "v(a)", 0), 1e-9);
    try expectNear(.init(-0.01, 0), try at(told.results[0], "i(v1)", 0), 1e-11);
    try expectNear(.init(1, 0), try at(told.results[0], "v(v1#res)", 0), 1e-9);
    try expectNear(.init(0.5, 0), try at(told.results[1], "v(a)", 0), 1e-9);
    const density = @sqrt(4 * 1.380649e-23 * 300.15 * 12.5);
    try expectNear(.init(density, 0), try at(told.results[2], "onoise_spectrum", 0), 1e-5 * density);
    try expectNear(.init(2 * density, 0), try at(told.results[2], "inoise_spectrum", 0), 2e-5 * density);
}

test "ports that are none and cards that ask too much are refused by name" {
    // Oracle: ngspice 47 `vsrctemp.c:127-160` for the numbers; the rest by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const cases = [_][2][]const u8{
        .{ "v1 a 0 1\nr1 a 0 1\n.sp lin 1 1k 1k\n", "portnum" },
        .{ "v1 a 0 portnum 1\nv2 b 0 portnum 3\nr1 a b 1\n.sp lin 1 1k 1k\n", "port 2" },
        .{ "v1 a 0 portnum 1\nv2 b 0 portnum 1\nr1 a b 1\n.sp lin 1 1k 1k\n", "port 1" },
        .{ "v1 a 0 portnum 1 z0 -5\nr1 a 0 1\n.sp lin 1 1k 1k\n", "z0" },
        .{ "v1 a 0 portnum 1.5\nr1 a 0 1\n.sp lin 1 1k 1k\n", "portnum" },
        .{ "i1 a 0 portnum 1\nr1 a 0 1\n.op\n", "current source" },
        .{ "v1 a 0 portnum 1\nr1 a 0 1\n.sp lin 1 1k 1k 1\n", "noise" },
        .{ "v1 a 0 1\nr1 a 0 1\n.four 1k v(a)\n.op\n", ".tran" },
        .{ "v1 a 0 1\nr1 a 0 1\n.tran 1u 1m\n.four 100 v(a)\n", "longer" },
        .{ "v1 a 0 1\nr1 a 0 1\n.tran 1u 1m\n.four 1k\n", "output" },
        .{ "v1 a 0 1\nr1 a 0 1\n.tran 1u 1m\n.fft v(a) stop=2m\n", "stop" },
        .{ "v1 a 0 1\nr1 a 0 1\n.tran 1u 1m\n.fft v(a) window=boat\n", "boat" },
        .{ "v1 a 0 1\nr1 a 0 1\n.tran 1u 1m\n.fft v(a) colour=1\n", "colour" },
    };
    for (cases) |case| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectError(error.Refused, answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "refused\n", case[0] })));
        for (notes.rows.items) |note| {
            if (std.mem.find(u8, note.text, case[1]) != null) break;
        } else {
            for (notes.rows.items) |note| std.debug.print("said: {s}\n", .{note.text});
            return error.NotNamed;
        }
    }
}

test "the harmonics of the last period, and their distortion" {
    // Oracle: by hand. 0.3 + sin + 0.1 sin of the third, each -40 dB a decade of a chord's error from it: 1 us steps of
    // 1 ms are off by (2 pi / 1000)^2 / 8, 5e-6. The distortion is a tenth, 10 percent. b is half of a.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "four\nv1 x 0 sin(0.3 1 1k)\nv2 a x sin(0 0.1 3k)\nr1 a b 1k\nr2 b 0 1k\n" ++
        ".tran 1u 2.5m\n.four 1k v(a) v(a,b) 4\n.save v(b)\n");
    try testing.expectEqual(4, told.results.len);
    for (told.results[1..3], [_][]const u8{ "Fourier Analysis v(a)", "Fourier Analysis v(a,b)" }, [_]f64{ 1, 0.5 }) |table, name, scale| {
        try testing.expectEqualStrings(name, table.plotname);
        try testing.expectEqual(5, table.npoints);
        for ([_]f64{ 0.3, 1, 0, 0.1, 0 }, 0..) |want, harmonic| {
            try expectNear(.init(scale * want, 0), try at(table, "magnitude", harmonic), 2e-5);
            try expectNear(.init(1e3 * @as(f64, @floatFromInt(harmonic)), 0), try at(table, "frequency", harmonic), 1e-9);
        }
        // The last period begins at 1.5 ms, half a period in: both sines run backwards.
        try expectNear(.init(180, 0), .init(@abs((try at(table, "phase_deg", 1)).re), 0), 0.01);
        try expectNear(.init(0.1, 0), try at(table, "normalized_magnitude", 3), 1e-5);
    }
    const distortion = told.results[3];
    try testing.expectEqualStrings("Total Harmonic Distortion in Percent", distortion.plotname);
    for ([_][]const u8{ "v(a)", "v(a,b)" }) |name| try expectNear(.init(10, 0), try at(distortion, name, 0), 1e-3);
}

test "a spectrum through a window, its largest bin one or its own size" {
    // Oracle: the sum of the transform's definition over the samples of 0.5 sin(2 pi 2k t) at 1 ms + 4 ms k / 256,
    // by a Python of three lines, the zero bin the mean; a sine of whole periods is alone in its bin.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "fft\nv1 a 0 sin(0 0.5 2k)\nr1 a 0 1k\n.tran 1u 6m\n.fft v(a) start=1m stop=5m np=256 ";
    const Case = struct { []const u8, usize, Complex };
    for ([_]Case{
        .{ "window=hann", 7, .init(0.006168612381763651, 0.5029174453108339) },
        .{ "window=kaiser alfa=3", 7, .init(0.007625939499375468, 0.620997272858692) },
        .{ "window=kaiser alfa=3", 0, .init(5.44541290635735e-6, 0) },
        .{ "", 8, .init(0, -1) },
        .{ "format=unorm", 8, .init(0, -0.5) },
        .{ "format=unorm window=hann", 40, .init(0, 0) },
    }) |case| {
        errdefer std.debug.print("{s}, bin {d}\n", .{ case[0], case[1] });
        const told = try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ deck, case[0], "\n" }));
        try testing.expectEqualStrings("FFT Analysis v(a)", told.results[1].plotname);
        try testing.expectEqual(129, told.results[1].npoints);
        try expectNear(.init(250 * @as(f64, @floatFromInt(case[1])), 0), try at(told.results[1], "frequency", case[1]), 1e-9);
        try expectNear(case[2], try at(told.results[1], "v(a)", case[1]), 5e-5);
    }
    // What does not move stands in the zero bin at its own size, through any window, and ten bins off there is none of
    // it: a triangle, the widest of them, leaks into odd bins alone.
    for ([_][]const u8{ "rect", "bart", "hann", "hamm", "black", "harris", "kaiser" }) |window| {
        errdefer std.debug.print("{s}\n", .{window});
        const told = try answer(arena.allocator(), try arena.allocator().print("rest\nv1 a 0 0.3\nr1 a 0 1k\n.tran 10u 1m\n.fft v(a) np=64 format=unorm window={s}\n", .{window}));
        try expectNear(.init(0.3, 0), try at(told.results[1], "v(a)", 0), 1e-9);
        try expectNear(.init(0, 0), try at(told.results[1], "v(a)", 10), 1e-3);
    }
}

test "the figures of a spectrum are those of the converter it measures" {
    // Oracle: their definitions, by hand. 1 V at 1 kHz, 10 mV at its third and 1 mV at 1.5 kHz, all on bins of 100 Hz.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "figures\nv1 a 0 sin(0 1 1k)\nv2 b a sin(0 0.01 3k)\nv3 out b sin(0 0.001 1.5k)\nr1 out 0 1k\n.tran 1u 10m\n.fft v(out) np=1000\n");
    const figures = told.results[2];
    try testing.expectEqualStrings("FFT Figures v(out)", figures.plotname);
    // 1000 points become the next power of two.
    try testing.expectEqual(513, told.results[1].npoints);
    const together = 10 * @log10(1.0 / (1e-4 + 1e-6));
    for ([_][]const u8{ "thd_percent", "snr_db", "sndr_db", "enob_bits", "sfdr_db" }, [_]f64{ 1, 60, together, (together - 1.76) / 6.02, 40 }) |name, want| {
        errdefer std.debug.print("{s}\n", .{name});
        try expectNear(.init(want, 0), try at(figures, name, 0), 1e-3 * want);
    }
}
