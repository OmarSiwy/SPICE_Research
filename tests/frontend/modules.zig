//! Suite: a module of Verilog-A that the deck brings (`.hdl`), from its source to the answer: what it computes, by closed
//! forms, in each analysis and on several workers; whose its names are; what is refused, and who is said to refuse; and
//! what is kept between two uses. VerA, which a first use needs, is the build's own (`build.zig`).
//! Cites: Verilog-AMS LRM 2023, 4.5.4, 4.6.1, 9.10, 9.14, 9.15; docs/DECISIONS.md NL47, ML26.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");
const run = @import("run");
const asks = @import("asked.zig");
const answerWith = asks.answerWith;
const answerBy = asks.answerBy;
const columnOf = asks.columnOf;

extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;

/// A folder with sources of modules, and the deck beside them.
const Bench = struct {
    folder: std.testing.TmpDir,
    arena: std.heap.ArenaAllocator,
    path: []const u8,

    fn init() !Bench {
        var bench: Bench = .{ .folder = testing.tmpDir(.{}), .arena = .init(testing.allocator), .path = "" };
        bench.path = try bench.folder.dir.realPathFileAlloc(testing.io, ".", bench.arena.allocator());
        return bench;
    }

    fn deinit(bench: *Bench) void {
        bench.arena.deinit();
        bench.folder.cleanup();
    }

    /// Writes module `name` of the ports `ports`, its `declared` and its `analog` block, as `<name>.va`; the card that brings it.
    fn module(bench: *Bench, name: []const u8, ports: []const u8, declared: []const u8, analog: []const u8) ![]const u8 {
        const arena = bench.arena.allocator();
        const text = try arena.print("`include \"disciplines.vams\"\nmodule {s}({s});\n  inout {1s}; electrical {1s};\n  {2s}\n  analog begin\n    {3s}\n  end\nendmodule\n", .{ name, ports, declared, analog });
        const file = try arena.print("{s}.va", .{name});
        try bench.folder.dir.writeFile(testing.io, .{ .sub_path = file, .data = text });
        return arena.print(".hdl \"{s}/{s}\"\n", .{ bench.path, file });
    }

    /// Asserts that `deck` is refused, and that what is said of it has every one of `words`.
    fn refused(bench: *Bench, deck: []const u8, words: []const []const u8) !void {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, answerWith(bench.arena.allocator(), &notes, deck));
        for (words) |word| {
            for (notes.rows.items) |note| {
                if (std.mem.find(u8, note.text, word) != null) break;
            } else {
                for (notes.rows.items) |note| std.debug.print("{d}: {s}\n", .{ note.line, note.text });
                std.debug.print("nothing says '{s}'\n", .{word});
                return error.Unsaid;
            }
        }
    }
};

// ---- private ----

/// The value of `name` in the only row of `result`.
fn only(result: core.Result, name: []const u8) !f64 {
    try testing.expectEqual(@as(usize, 1), result.npoints);
    return result.data[try columnOf(result, name)];
}

// ---- tests ----

test "a module of the deck's own is an element by its name, by a .model, in a body and over a .step" {
    // Oracle: Ohm's law, by hand.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const card = try bench.module("va_res", "p, n", "parameter real r = 1k from (0:inf);", "I(p, n) <+ V(p, n) / r;");
    const divider = "v1 in 0 1\nr1 in out 1k\n";
    for ([_]struct { []const u8, []const f64 }{
        .{ "n1 out 0 va_res\n", &.{0.5} },
        .{ "n1 out 0 VA_RES R=3k\n", &.{0.75} },
        .{ "n1 out 0 va_res m=2\n", &.{1.0 / 3.0} },
        .{ "n1 out 0 mine\n.model mine va_res(r=3k)\n", &.{0.75} },
        // A word that makers write on a card is left out and told, by the module's own name.
        .{ "n1 out 0 mine\n.model mine va_res(r=3k mfg=Acme)\n", &.{0.75} },
        // A card of the module's own name is the one that holds, wherever it stands: ngspice's decks are written so.
        .{ ".model va_res va_res r=3k\nn1 out 0 va_res\n", &.{0.75} },
        .{ "x1 out half w=500\n.subckt half a w=1k\nn1 a 0 twice\n.model twice va_res r={2*w}\n.ends\n", &.{0.5} },
        .{ "x1 out 0 cell m=3\n.subckt cell a b\nn1 a b va_res r=3k\n.ends\n", &.{0.5} },
        .{ ".param w=1k\n.step param w list 500 1k 2k\nn1 out 0 twice\nn2 out 0 twice\n.model twice va_res r={2*w}\n", &.{ 1.0 / 3.0, 0.5, 2.0 / 3.0 } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        for ([_][]const u8{ card, try arena.print(".include '{s}/va_res.va'\n", .{bench.path}) }) |way| {
            const told = try asks.answer(arena, try arena.print("bench\n{s}{s}{s}.op\n.end\n", .{ way, divider, case[0] }));
            try testing.expectEqual(case[1].len, told.results.len);
            for (told.results, case[1]) |result, due| try testing.expectApproxEqRel(due, try only(result, "v(out)"), 1e-9);
        }
    }
}

test "a module's names are its own, whatever a model of the build is called and a card of ngspice's has" {
    // Oracle: Ohm's law, by hand. A resistor called `diode` is a resistor. The parameters have the names that a card of ngspice's own models has
    // another meaning for, or another spelling, each of them a power of ten of the conductance.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const same = try bench.module("diode", "a, c", "", "I(a, c) <+ V(a, c) / 1k;");
    const told = try asks.answer(arena, try arena.print("bench\n{s}v1 in 0 1\nr1 in x 1k\nn1 x 0 diode\nr2 in y 1k\nd2 y 0 built\n.model built d is=1e-14\n.op\n", .{same}));
    try testing.expectApproxEqRel(0.5, try only(told.results[0], "v(x)"), 1e-9);
    try testing.expect(try only(told.results[0], "v(y)") > 0.55);

    const names = [_][]const u8{ "type", "level", "version", "vt0", "m", "ic", "temp", "l", "nf" };
    var declared: std.ArrayList(u8) = .empty;
    var sum: std.ArrayList(u8) = .empty;
    var given: std.ArrayList(u8) = .empty;
    for (names, 1..) |name, digit| {
        try declared.print(arena, "parameter real {s} = 0; ", .{name});
        try sum.print(arena, " + {s} * 1e{d}", .{ name, names.len - digit });
        try given.print(arena, " {s}={d}", .{ name, digit });
    }
    const all = try bench.module("named", "a, c", declared.items, try arena.print("I(a, c) <+ 0.0{s};", .{sum.items}));
    for ([_][]const u8{ "named", "mine\n.model mine named" }) |way| {
        const element = try arena.print("n1 0 x {s}{s}", .{ way, given.items });
        const asked = try asks.answer(arena, try arena.print("bench\n{s}.option scale=1u\nr1 x 0 1\n{s}\n.op\n", .{ all, element }));
        try testing.expectApproxEqRel(123456789.0, try only(asked.results[0], "v(x)"), 1e-9);
    }
}

test "a module has as many ports as it says, and those left out at the end float, each a node of its own" {
    // Oracle: Ohm's law, by hand: three dividers by two; a chain of 39 equal resistors and a fortieth to ground, whose node k stands at 1 - k/40.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const six = try bench.module("six", "a, b, c, d, e, f", "parameter real r = 1k;", "I(a, b) <+ V(a, b) / r; I(c, d) <+ V(c, d) / r; I(e, f) <+ V(e, f) / r;");
    const three = try asks.answer(arena, try arena.print("bench\n{s}.global gnd2\nv1 in 0 1\nv2 gnd2 0 0\nr1 in x 1k\nr2 in y 1k\nr3 in z 1k\nx1 x y z cell\n.subckt cell p q s\nn1 p 0 q gnd2 s 0 six\n.ends\nr9 x far 1k\n.op\n", .{six}));
    for ([_][]const u8{ "v(x)", "v(y)", "v(z)", "v(far)" }) |name| try testing.expectApproxEqRel(0.5, try only(three.results[0], name), 1e-9);

    var ports: std.ArrayList(u8) = .empty;
    var nodes: std.ArrayList(u8) = .empty;
    var analog: std.ArrayList(u8) = .empty;
    for (0..40) |k| {
        try ports.print(arena, "{s}p{d}", .{ if (k == 0) "" else ", ", k });
        try nodes.print(arena, " a{d}", .{k});
        if (k > 0) try analog.print(arena, "I(p{d}, p{d}) <+ V(p{0d}, p{1d}) / 1k; ", .{ k - 1, k });
    }
    const wide = try bench.module("bus", ports.items, "", analog.items);
    const chain = try asks.answer(arena, try arena.print("bench\n{s}v1 a0 0 1\nn1{s} bus\nr1 a39 0 1k\n.op\n", .{ wide, nodes.items }));
    for (0..40) |k| try testing.expectApproxEqRel(1 - @as(f64, @floatFromInt(k)) / 40, try only(chain.results[0], try arena.print("v(a{d})", .{k})), 1e-9);

    // Two left out hang at the volts of `p` behind their resistors, carry nothing and appear in no answer.
    const loose = try bench.module("loose", "p, n, s, t", "", "I(p, n) <+ V(p, n) / 1k; I(s, p) <+ V(s, p) / 1k + 1n * ddt(V(s, p)); I(t, s) <+ V(t, s) / 1k;");
    for ([_]struct { []const u8, usize }{ .{ "n1 b 0 loose", 3 }, .{ "n1 b 0 c loose", 4 }, .{ "n1 b 0 c d loose", 5 } }) |case| {
        const told = try asks.answer(arena, try arena.print("bench\n{s}v1 a 0 1\nr1 a b 1k\n{s}\n.op\n.tran 10n 100n\n", .{ loose, case[0] }));
        try testing.expectApproxEqRel(0.5, try only(told.results[0], "v(b)"), 1e-9);
        try testing.expectEqual(case[1], told.results[0].varnames.len);
        for (told.statuses) |status| try testing.expectEqual(.complete, status);
    }
    try bench.refused(try arena.print("bench\n{s}n1 a b c d e loose\nr1 a 0 1\n.op\n", .{loose}), &.{"module loose has 4 nodes and this element names 5"});
}

test "a module is told the time, the temperature and the tolerances of the deck" {
    // Oracle: LRM 9.10 ($abstime, in seconds), 9.14 ($temperature, in kelvin) and 9.15 ($simparam), by hand; 1 ohm turns amperes into volts.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const clock = try bench.module("va_clock", "p, n", "", "V(p, n) <+ $abstime;");
    const own = try bench.module("va_asks", "p, n", "parameter real which = 0;",
        \\I(n, p) <+ which == 0 ? $temperature : which == 1 ? $simparam("gmin") * 1e9 : which == 2 ? $simparam("reltol") :
        \\  which == 3 ? $simparam("abstol") * 1e9 : which == 4 ? $simparam("vntol") : which == 5 ? $simparam("tnom") : $simparam("nobody", 7);
    );
    for ([_][]const u8{ "", ".param k=1\n.step param k list 1 2 3\n" }) |steps| {
        const told = try asks.answer(arena, try arena.print("bench\n{s}{s}n1 a 0 va_clock\nr1 a b 1k\nc1 b 0 1n\n.tran 10n 1u\n", .{ clock, steps }));
        for (told.results) |wave| for (0..wave.npoints) |point| {
            const row = wave.data[point * wave.varnames.len ..][0..wave.varnames.len];
            try testing.expectApproxEqAbs(row[0], row[try columnOf(wave, "v(a)")], 1e-15);
        };
    }
    for ([_]f64{ 273.15 + 50, 1e-2, 2e-3, 1e-1, 2e-4, 30, 7 }, 0..) |due, which| {
        const told = try asks.answer(arena, try arena.print("bench\n{s}.option reltol=2e-3 abstol=1e-10 vntol=2e-4 gmin=1e-11 tnom=30\nn1 a 0 va_asks which={d}\nr1 a 0 1\n.temp 50\n.op\n", .{ own, which }));
        try testing.expectApproxEqRel(due, try only(told.results[0], "v(a)"), 1e-9);
    }
    const warm = try asks.answer(arena, try arena.print("bench\n{s}n1 a 0 va_asks dtemp=10\nn2 b 0 va_asks temp=100\nr1 a 0 1\nr2 b 0 1\n.op\n", .{own}));
    try testing.expectApproxEqRel(310.15, try only(warm.results[0], "v(a)"), 1e-9);
    try testing.expectApproxEqRel(373.15, try only(warm.results[0], "v(b)"), 1e-9);
}

test "an integral of a module begins at its ic where a transient is given its start" {
    // Oracle: closed form (LRM 4.5.4): the integral of 1 V from `ic` on is `ic + t`, of a voltage of 2 V that `ic` follows too, and behind a resistor whose capacitor
    // begins empty the same. With an operating point it begins there and nothing changes.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const linear = try bench.module("sums", "i, o", "parameter real ic = 0.5;", "V(o) <+ idt(V(i), ic);");
    const other = try bench.module("phase", "i, o, c", "", "V(o) <+ sin(idt(V(i), V(c)));");
    for ([_][]const u8{ "", " uic" }) |how| {
        const told = try asks.answer(arena, try arena.print("bench\n{s}{s}.param x=0.5\n.step param x list 0.5 2 -1\nv1 in 0 1\nn1 in out sums ic={{x}}\nr1 out a 1k\nc1 a 0 1u\nv2 0 c -2\nn2 in turned c phase\nr2 turned 0 1k\n.tran 0.01 1{s}\n", .{ linear, other, how }));
        for (told.results, [_]f64{ 0.5, 2, -1 }) |wave, from| for (0..wave.npoints) |point| {
            const row = wave.data[point * wave.varnames.len ..][0..wave.varnames.len];
            try testing.expectApproxEqAbs(from + row[0], row[try columnOf(wave, "v(out)")], 1e-9);
            // Its sine within what Newton leaves.
            try testing.expectApproxEqAbs(@sin(2 + row[0]), row[try columnOf(wave, "v(turned)")], 1e-6);
        };
    }
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    // Lanes side by side and one alone have the same bytes.
    const deck = try arena.print("bench\n{s}.param x=0.5\n.step param x list 0.5 2 -1 7\nv1 in 0 1\nn1 in out sums ic={{x}}\nr1 out 0 1k\n.tran 0.1 1 uic\n", .{linear});
    const one, const several = .{ try answerBy(arena, &notes, 1, deck), try answerBy(arena, &notes, 4, deck) };
    for (one.results, several.results) |a, b| try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(a.data), std.mem.sliceAsBytes(b.data));
}

test "an integral stands at its ic while its reset holds and counts on from there, and sees the end of it a step late at the most" {
    // Oracle: LRM 4.5.4, by hand: of 1 V from 0.25 on it is 0.65 after 0.4 s, 0.25 under the reset, and 0.25 and the time since the reset ended behind it. The device keeps
    // what the last accepted point with the reset on left, so that what is too much is never under nothing nor over what one step gains.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const card = try bench.module("rst", "i, o, r", "", "V(o) <+ idt(V(i), 0.25, V(r) > 0.5);");
    const head = try arena.print("bench\n{s}v1 i 0 1 ac 1\nn1 i o r rst\nr1 o 0 1k\n", .{card});
    const corners = "vr r 0 pwl(0 0 0.5 0 0.501 1 0.7 1 0.701 0)\n";
    // Diodes with a charge behind a coil, which the reset switches: their steps are refused about both turns.
    const beside = "e1 x 0 r 0 20\nr2 x a 1k\nd1 a 0 dd\nl1 a g 1m\nd2 g 0 dd\nc2 g 0 10n\n.model dd d(is=1e-14 tt=1u cjo=1n)\n";
    for ([_]f64{ 1e-3, 1e-2, 1e-1 }) |step| for ([_][]const u8{ "", " uic" }) |how| for ([_][]const u8{ "", beside }) |others| {
        errdefer std.debug.print("steps of {d} s{s}, {d} letters beside\n", .{ step, how, others.len });
        const text = try arena.print("{s}{s}{s}.tran {d} 1{s}\n", .{ head, corners, others, step, how });
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
        defer pool.deinit(testing.allocator);
        var deck = try frontend.readText(testing.allocator, testing.io, &pool, &notes, "deck", text);
        defer deck.deinit();
        var job = try deck.build(testing.allocator, &pool, &notes, &asks.machine, (try deck.passes(arena, &notes))[0]);
        defer job.deinit();
        const report = try run.run(testing.allocator, arena, testing.io, &pool, null, job.session);
        try testing.expect(others.len == 0 or report.steps[0].rejected > 10);
        try testing.expectApproxEqAbs(0.65, try asks.valueAt(report.results[0], "v(o)", 0.4), 1e-9);
        try testing.expectApproxEqAbs(0.25, try asks.valueAt(report.results[0], "v(o)", 0.6), 1e-9);
        // The edge, of a millisecond, is taken in steps of some tenths of it.
        const late = try asks.valueAt(report.results[0], "v(o)", 0.9) - 0.4495;
        try testing.expect(late > -1e-9 and late < 0.5e-3);
    };
    // Where no corner is near, 1 V over its half from 1/12 to 5/12 of its second.
    for ([_]f64{ 1e-3, 1e-2, 3e-2 }) |step| {
        const wave = (try asks.answer(arena, try arena.print("{s}vr r 0 sin(0 1 1)\n.tran {d} 1 0 {1d}\n", .{ head, step }))).results[0];
        try testing.expectApproxEqAbs(0.25, try asks.valueAt(wave, "v(o)", 0.3), 1e-9);
        const late = try asks.valueAt(wave, "v(o)", 0.9) - (0.25 + 0.9 - 5.0 / 12.0);
        try testing.expect(late > -1e-9 and late < step);
    }
    for ([_][]const u8{ "0", "1" }, [_]f64{ -1.0 / (2.0 * std.math.pi), 0 }) |reset, gain| {
        const told = try asks.answer(arena, try arena.print("{s}vr r 0 {s}\n.op\n.ac lin 1 1 1\n", .{ head, reset }));
        try testing.expectApproxEqAbs(0.25, try only(told.results[0], "v(o)"), 1e-12);
        const phasor = told.results[1].data[2 * try columnOf(told.results[1], "v(o)") ..][0..2];
        try testing.expectApproxEqAbs(0, phasor[0], 1e-12);
        try testing.expectApproxEqAbs(gain, phasor[1], 1e-9);
    }
    // Its state is no charge: what it was under the reset its volts hang on.
    const swept = try asks.answer(arena, try arena.print("{s}vr r 0 0\n.dc vr 0 1 0.5\n", .{head}));
    try testing.expectEqual(.hysteresis, std.meta.activeTag(swept.refusal orelse return error.NotRefused));
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const deck = try arena.print("{s}{s}.param w=1\n.step param w list 1 2 3 4 5\nn2 j p r rst\nr3 p 0 1k\nv3 j 0 {{w}}\n.tran 10m 1\n", .{ head, corners });
    const one = try answerBy(arena, &notes, 1, deck);
    for (one.results, 1..) |wave, slope| try testing.expectApproxEqAbs(0.25 + 0.4 * @as(f64, @floatFromInt(slope)), try asks.valueAt(wave, "v(p)", 0.4), 1e-9);
    for ([_]u32{ 4, 16 }) |workers| for (one.results, (try answerBy(arena, &notes, workers, deck)).results) |a, b| try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(a.data), std.mem.sliceAsBytes(b.data));
    // One that resets itself is at its ic, which ends the reset, and over the bound, which begins it: there is no such point.
    const own = try bench.module("resets_itself", "i, o", "", "V(o) <+ idt(V(i), 0.25, V(o) > 0.5);");
    const ends = try answerWith(arena, &notes, try arena.print("bench\n{s}v1 i 0 1\nn1 i o resets_itself\nr1 o 0 1k\n.tran 10m 1\n", .{own}));
    try testing.expect(ends.statuses[0] == .failed);
    try testing.expect(std.mem.startsWith(u8, notes.rows.items[notes.rows.items.len - 1].text, "time step too small at 2.5"));
}

test "a module has the same answers at one worker and at several, in every analysis" {
    // Oracle: closed forms for the small signal (1 / (1 + j w R C)) and the noise (4 k T R behind a divider that halves it); and the run on one worker for
    // every byte of the others.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const res = try bench.module("loud", "p, n", "parameter real r = 1k; parameter real c = 1n;", "I(p, n) <+ V(p, n) / r + c * ddt(V(p, n)) + white_noise(4 * 1.380649e-23 * $temperature / r, \"thermal\");");
    const bent = try bench.module("bent", "p, n", "parameter real is = 1e-14;", "I(p, n) <+ is * (limexp(V(p, n) / 0.02585) - 1);");
    const body = "v1 in 0 dc 0 ac 1 sin(0 2 1meg)\nr1 in a 1k\nn1 a 0 loud r={rr}\nn2 in b loud c=0\nn3 b 0 bent\nc3 b 0 10p\n.param rr=1k\n";
    for ([_][]const u8{
        ".step param rr list 500 1k 2k 4k 8k\n.tran 10n 3u\n",
        ".param dr=agauss(0,100,3)\nn4 a 0 loud r={1k+dr} c=0\n.op\n.mc 9\n",
        ".ac dec 5 1k 100meg\n",
        ".noise v(a) v1 dec 5 1k 10k\n",
        ".hb 1meg nharms=15\n",
        ".dc v1 -1 1 0.1\n",
    }, 0..) |cards, which| {
        errdefer std.debug.print("{s}\n", .{cards});
        const deck = try arena.print("bench\n{s}{s}{s}{s}", .{ res, bent, body, cards });
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer for (notes.rows.items) |note| std.debug.print("{d}: {s}\n", .{ note.line, note.text });
        const one = try answerBy(arena, &notes, 1, deck);
        for (one.statuses) |status| try testing.expectEqual(.complete, status);
        for ([_]u32{ 4, 16 }) |workers| {
            const several = try answerBy(arena, &notes, workers, deck);
            try testing.expectEqual(one.results.len, several.results.len);
            for (one.results, several.results) |a, b| try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(a.data), std.mem.sliceAsBytes(b.data));
        }
        const first = one.results[0];
        if (which == 2) for (0..first.npoints) |point| {
            const at = first.data[2 * point * first.varnames.len ..];
            // 1k into 1k beside 1n: a half, and the corner at twice 1 / (R C).
            const turn = std.math.Complex(f64).init(2, 2 * std.math.pi * at[0] * 1e-6).reciprocal();
            const place = 2 * try columnOf(first, "v(a)");
            try testing.expectApproxEqAbs(turn.re, at[place], 1e-9);
            try testing.expectApproxEqAbs(turn.im, at[place + 1], 1e-9);
        };
        // Two resistors of 1k side by side, at 27 degrees: 4 k T 500 ohms, where the 1n is none yet.
        if (which == 3) try testing.expectApproxEqRel(@sqrt(4 * 1.380649e-23 * 300.15 * 500.0), first.data[try columnOf(first, "onoise_spectrum")], 1e-4);
    }
}

test "what a device of a module would leave out or be told wrongly is refused by name, and who refuses it is said" {
    // Oracle: the decks, by hand: each asks for something that VerA's device does not do, or not in this analysis.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const rest = "v1 a 0 1\nr1 a b 1k\n";
    const cases = [_]struct { []const u8, []const u8, []const u8, []const u8, []const []const u8 }{
        .{ "resets_time", "", "V(p, n) <+ idtmod(1.0, 0, 1);", ".op", &.{ "VerA refuses it", "resets_time.va:6:", "VA0908", "`idtmod`" } },
        .{ "knots", "", "I(p, n) <+ V(p, n) / 1k + noise_table('{1, 1e-18, 1k, 2e-18}, \"t\");", ".noise v(b) v1 dec 1 1 1k", &.{ "this program refuses it", "the noise 't' of module knots", "a table over frequency" } },
        .{ "unfiled", "", "I(p, n) <+ V(p, n) / 1k + noise_table(\"nowhere.tbl\", \"f\");", ".noise v(b) v1 dec 1 1 1k", &.{ "this program refuses it", "the noise 'f' of module unfiled", "a table over frequency" } },
        .{ "first", "", "I(p, n) <+ V(p, n); end endmodule module other(p, n); inout p, n; electrical p, n; analog begin I(p, n) <+ V(p, n);", ".op", &.{ "VerA refuses it", "give each a file of its own" } },
        .{ "broken", "", "I(p, n) <+ V(p, n) /;", ".op", &.{ "VerA refuses it", "broken.va:6:", "error[" } },
        .{ "tied", "", "V(p, n) <+ 0;", ".op", &.{ "this program builds none", "module tied joins its nodes 1 and 2 by a wire" } },
        .{ "sunk", "parameter real r = 0;", "if (r == 0) V(p) <+ 0; else I(p) <+ V(p) / r; I(n) <+ V(n);", ".op", &.{ "this program builds no wire", "module sunk holds its node 1 at ground" } },
    };
    for (cases) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const card = try bench.module(case[0], "p, n", case[1], case[2]);
        const deck = try arena.print("bench\n{s}{s}n1 b 0 {s}\n{s}\n", .{ card, rest, case[0], case[3] });
        try bench.refused(deck, case[4]);
    }
    // Without a noise in the deck the same module misses none.
    const noisy = try bench.module("noisy", "p, n", "", "I(p, n) <+ V(p, n) / 1k; if (analysis(\"noise\")) I(p, n) <+ white_noise(4e-18, \"shot\");");
    const heard = try asks.answer(arena, try arena.print("bench\n{s}{s}n1 b 0 noisy\n.noise v(b) v1 lin 1 1k 1k 1\n", .{ noisy, rest }));
    try testing.expectApproxEqRel(2e-9 * 500, try only(heard.results[0], "onoise_n1_shot"), 1e-9);
    const quiet = try asks.answer(arena, try arena.print("bench\n.hdl \"{s}/knots.va\"\n{s}n1 b 0 knots\n.op\n", .{ bench.path, rest }));
    try testing.expectApproxEqRel(0.5, try only(quiet.results[0], "v(b)"), 1e-9);
    try bench.refused(try arena.print("bench\n.hdl \"{s}/nothing.va\"\n.op\n", .{bench.path}), &.{ "VerA refuses it", "nothing.va" });
    try bench.refused(try arena.print("bench\n.hdl \"{s}/knots.va\" r=3\n.op\n", .{bench.path}), &.{"what stands from here on this card is not read"});
    _ = try bench.module("loads", "p, n", "", "a; b; c; d; e; f; g; h; i; j; k; l; I(p, n) <+ V(p, n);");
    try bench.refused(try arena.print("bench\n.hdl \"{s}/loads.va\"\n.op\n", .{bench.path}), &.{ "loads.va:6:", " more" });
    try bench.refused("bench\n.include gate.v\n.op\n", &.{ "this program refuses it", "Verilog design" });
    try bench.refused("bench\n.osdi_include \"x.osdi\"\nv1 b 0 1\n.op\n", &.{"'.osdi_include' is no card this reader knows: bring the source"});
    try bench.refused("bench\nn1 b 0 nobody r=5\nv1 b 0 1\n.op\n", &.{"no word of this element is a .model, nor a module"});
    const ports = try bench.module("asked", "p, n", "", "I(p) <+ $port_connected(n) ? V(p) : 2 * V(p); I(n) <+ V(n);");
    try bench.refused(try arena.print("bench\n{s}{s}n1 b asked\n.op\n", .{ ports, rest }), &.{ "this program refuses it", "$port_connected" });
    const pair = try bench.module("pair", "p, n", "parameter real r = 1k from (0:inf);", "I(p, n) <+ V(p, n) / r;");
    try bench.refused(try arena.print("bench\n{s}{s}n1 b 0 a pair\n.op\n", .{ pair, rest }), &.{"module pair has 2 nodes and this element names 3"});
    try bench.refused(try arena.print("bench\n{s}{s}n1 b 0 a c d e f pair\n.op\n", .{ pair, rest }), &.{"module pair has 2 nodes and this element names 7"});
    try bench.refused(try arena.print("bench\n{s}{s}n1 b 0 pair rr=1\n.op\n", .{ pair, rest }), &.{"'rr' is no parameter of module pair"});
    try bench.refused(try arena.print("bench\n{s}{s}n1 b 0 pair r=-1\n.op\n", .{ pair, rest }), &.{ "module pair refuses this element's card", "r=-1" });
    try bench.refused(try arena.print("bench\n{s}{s}n1 b 0 pair 5\n.op\n", .{ pair, rest }), &.{"a value without a name behind 'module pair'"});
}

test "an analysis that cannot have a module is refused by what the module's record says, and the others have it" {
    // Oracle: Ohm's law, and by hand: what waits for a moment of time or asks for it has no place where nobody watches or time does not go on; a latch stands where the
    // points before left it, and a charge that is summed along a path is none in a sweep of resting points, where no current flows through it.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const Tag = std.meta.Tag(@typeInfo(@FieldType(@typeInfo(@typeInfo(@TypeOf(asks.answer)).@"fn".return_type.?).error_union.payload, "refusal")).optional.child);
    for ([_]struct { []const u8, []const u8, []const u8, []const u8, ?Tag }{
        .{ "edged", "real seen;", "@(cross(V(p, n) - 0.25, 1)) seen = seen + 1; I(p, n) <+ V(p, n) * (1m + seen);", ".tran 1n 10n", .events },
        .{ "edged", "real seen;", "@(cross(V(p, n) - 0.25, 1)) seen = seen + 1; I(p, n) <+ V(p, n) * (1m + seen);", ".op", null },
        .{ "late", "", "I(p, n) <+ absdelay(V(p, n), 1n) / 1k;", ".ac dec 1 1k 1k", .events },
        .{ "late", "", "I(p, n) <+ absdelay(V(p, n), 1n) / 1k;", ".op", null },
        .{ "corner", "", "@(timer(1n)) ; I(p, n) <+ V(p, n) / 1k;", ".tran 1n 10n", .events },
        .{ "sampled", "", "I(p, n) <+ V(p, n) / 2k + zi_nd(V(p, n), '{1.0}, '{1.0}, 1n) / 2k;", ".ac dec 1 1k 1k", .samples },
        .{ "clock", "", "V(p, n) <+ sin(6.283185307179586e6 * $abstime);", ".pss 1meg", .module },
        .{ "latch", "real high;", "if (V(p, n) > 2) high = 1; I(p, n) <+ V(p, n) * (1m + high);", ".dc v1 0 1 0.5", .hysteresis },
        .{ "latch", "real high;", "if (V(p, n) > 2) high = 1; I(p, n) <+ V(p, n) * (1m + high);", ".pss 1meg", .position },
        .{ "summed", "", "I(p, n) <+ V(p, n) / 1k + 1p * (1 + V(p, n)) * ddt(V(p, n));", ".hb 1meg", .charge },
        .{ "summed", "", "I(p, n) <+ V(p, n) / 1k + 1p * (1 + V(p, n)) * ddt(V(p, n));", ".dc v1 0 1 0.5", null },
    }) |case| {
        errdefer std.debug.print("{s} {s}\n", .{ case[0], case[3] });
        const card = try bench.module(case[0], "p, n", case[1], case[2]);
        const told = try asks.answer(arena, try arena.print("bench\n{s}v1 a 0 1 ac 1\nr1 a b 1k\nn1 b 0 {s}\n{s}\n", .{ card, case[0], case[3] }));
        if (case[4]) |due| {
            try testing.expectEqual(due, std.meta.activeTag(told.refusal orelse return error.NotRefused));
            continue;
        }
        try testing.expectEqual(null, told.refusal);
        const row = told.results[0].data[(told.results[0].npoints - 1) * told.results[0].varnames.len ..];
        try testing.expectApproxEqRel(0.5, row[try columnOf(told.results[0], "v(b)")], 1e-9);
    }
}

test "a module is told which analysis it is in" {
    // Oracle: LRM table 4-22, by hand: 1 kohm at rest, 3 where a transient begins and goes on, and another beside the one in a small signal and at the point it rests on.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const card = try bench.module("which", "p, n", "", "I(p, n) <+ V(p, n) / (analysis(\"tran\") ? 3k : 1k) + (analysis(\"ac\", \"noise\") ? 1 : 0) * V(p, n) / 1k;");
    for ([_]struct { []const u8, f64 }{ .{ ".op", 0.5 }, .{ ".dc v1 1 1 1", 0.5 }, .{ ".tran 1n 10n", 0.75 }, .{ ".ac dec 1 1k 1k", 1.0 / 3.0 } }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        // Each before others, which begin at the same volts of the sources.
        const wave = (try asks.answer(arena, try arena.print("bench\n{s}v1 a 0 1 ac 1\nr1 a b 1k\nn1 b 0 which\n{s}\n.op\n.tran 1n 2n\n.ac dec 1 1k 2k\n", .{ card, case[0] }))).results[0];
        const parts: usize = if (wave.is_complex) 2 else 1;
        for (0..wave.npoints) |point| try testing.expectApproxEqRel(case[1], wave.data[parts * (point * wave.varnames.len + try columnOf(wave, "v(b)"))], 1e-9);
    }
    // And what it names of itself is what it was there.
    const named = try bench.module("names", "p, n", "(* desc = \"g\", units = \"S\" *) real g;", "g = (analysis(\"tran\") ? 2m : 1m) + (analysis(\"static\") ? 1m : 0); I(p, n) <+ V(p, n) * g;");
    const wave = (try asks.answer(arena, try arena.print("bench\n{s}v1 b 0 1\nn1 b 0 names\n.tran 1n 10n\n.save i(v1) @n1[g]\n", .{named}))).results[0];
    for (0..wave.npoints) |point| {
        const row = wave.data[point * wave.varnames.len ..][0..wave.varnames.len];
        try testing.expectApproxEqRel(@as(f64, if (row[0] == 0) 3e-3 else 2e-3), row[try columnOf(wave, "@n1[g]")], 1e-12);
        try testing.expectApproxEqRel(-row[try columnOf(wave, "@n1[g]")], row[try columnOf(wave, "i(v1)")], 1e-9);
    }
}

test "a point that a module rejects is none, in a deck and beside a point that it takes" {
    // Oracle: Ohm's law: 1 kohm behind 1 kohm stands at half of the source, and the module takes 2 V.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const own = try bench.module("rejects", "p, n", "", "// $discontinuity(-1)\n    if (V(p, n) > 2) $discontinuity ( -1 ); I(p, n) <+ V(p, n) / 1k;");
    const within = try bench.module("within", "p, n", "analog function real half; input v; real v; begin if (v > 2) $discontinuity(1 - 2); half = v / 2; end endfunction", "I(p, n) <+ half(V(p, n)) / 500;");
    for ([_][2][]const u8{ .{ own, "rejects" }, .{ within, "within" } }) |case| for ([_]f64{ 3, 5 }) |volts| {
        errdefer std.debug.print("{s} {d}\n", .{ case[1], volts });
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answerWith(arena, &notes, try arena.print("bench\n{s}v1 a 0 {d}\nr1 a b 1k\nn1 b 0 {s}\n.op\n", .{ case[0], volts, case[1] }));
        try testing.expectEqual(volts < 4, told.statuses[0] == .complete);
        if (volts < 4) try testing.expectApproxEqRel(volts / 2, try only(told.results[0], "v(b)"), 1e-9) else try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "no operating point was found") != null);
        // And no sample of a period is one.
        const period = try answerWith(arena, &notes, try arena.print("bench\n{s}v1 a 0 sin(0 {d} 1meg)\nr1 a b 1k\nn1 b 0 {s}\n.hb 1meg nharms=7\n", .{ case[0], volts, case[1] }));
        try testing.expectEqual(volts < 4, period.statuses[0] == .complete);
    };
}

test "a module keeps a transient off a card, and its own values have the time of their point" {
    // Oracle: the deck, which asks for a card; LRM 9.10, by hand.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const card = try bench.module("told", "p, n", "(* desc = \"t\", units = \"s\" *) real at; (* desc = \"g\", units = \"S\" *) real g;", "at = 2 * $abstime; g = 1m; I(p, n) <+ V(p, n) * g;");
    const body = "v1 a 0 1\nr1 a b 1k\nc1 b 0 1n\nn1 b 0 told\n.tran 10n 1u\n";
    const asked = try asks.answer(arena, try arena.print("bench\n.option evaluate=cuda\n{s}{s}", .{ card, body }));
    try testing.expectEqual(.module, std.meta.activeTag((asked.refusal orelse return error.NotRefused).off_card));
    const wave = (try asks.answer(arena, try arena.print("bench\n{s}{s}.save v(b) @n1[at] @n1[g]\n", .{ card, body }))).results[0];
    for (0..wave.npoints) |point| {
        const row = wave.data[point * wave.varnames.len ..][0..wave.varnames.len];
        try testing.expectEqual(2 * row[0], row[try columnOf(wave, "@n1[at]")]);
        try testing.expectApproxEqRel(1e-3, row[try columnOf(wave, "@n1[g]")], 1e-12);
    }
    // One that remembers has none: a point by itself does not say what it was.
    const keeps = try bench.module("keeps", "p, n", "real high; (* desc = \"g\", units = \"S\" *) real g;", "if (V(p, n) > 0.5) high = 1; g = 1m + high * 1m; I(p, n) <+ V(p, n) * g;");
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = (try answerWith(arena, &notes, try arena.print("bench\n{s}v1 b 0 pwl(0 0 1u 1 2u 0)\nn1 b 0 keeps\n.tran 10n 2u\n.save v(b) i(v1) @n1[g]\n", .{keeps}))).results[0];
    try testing.expectEqual(@as(usize, 3), told.varnames.len);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "remembers something of the points before") != null);
    // And it does remember: 1 mS on the way up to a half, 2 mS from there on.
    for (0..told.npoints) |point| {
        const row = told.data[point * 3 ..][0..3];
        if (@abs(row[0] - 0.5e-6) < 1e-8) continue;
        try testing.expectApproxEqAbs(@as(f64, if (row[0] < 0.5e-6) -1e-3 else -2e-3) * row[1], row[2], 1e-12);
    }
}

test "a call of a task that nobody has defined does nothing and is said, and a function's value is refused" {
    // Oracle: LRM 2.8.3 and 12.32: an application defines such a name, and there is none here. Ohm's law for what is left.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const card = try bench.module("noted", "p, n", "", "I(p, n) <+ V(p, n) / 1k; $my_note(V(p, n)); $my_other;");
    // Of the second use as of the first.
    for (0..2) |_| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answerWith(arena, &notes, try arena.print("bench\n{s}v1 a 0 1\nr1 a b 1k\nn1 b 0 noted\n.op\n", .{card}));
        try testing.expectApproxEqRel(0.5, try only(told.results[0], "v(b)"), 1e-9);
        try testing.expectEqual(@as(usize, 1), notes.rows.items.len);
        for ([_][]const u8{ "the call does nothing", "`$my_note`", "`$my_other`", "VA0636" }) |word| try testing.expect(std.mem.find(u8, notes.rows.items[0].text, word) != null);
    }
    const value = try bench.module("valued", "p, n", "", "I(p, n) <+ V(p, n) * $my_gain(1); $my_note(1);");
    try bench.refused(try arena.print("bench\n{s}v1 b 0 1\nn1 b 0 valued\n.op\n", .{value}), &.{ "VerA refuses it", "`$my_gain`" });
}

test "a discontinuity without a rejection is said and runs, and so does one in a limiter that the device has not" {
    // Oracle: Ohm's law at 1 V. LRM 9.17.1: 0 and more are an order of the derivative that jumps. 9.17.3: a limiter that moves nothing rejects nothing.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const limiter = "analog function real half; input v, was; real v, was; begin half = v; if (v > was + 0.1) begin half = was + 0.1; $discontinuity(-1); end end endfunction";
    for ([_]struct { []const u8, []const u8, []const u8, usize }{
        .{ "jumps", "", "I(p, n) <+ V(p, n) / 1k; if (V(p, n) > 2) $discontinuity(0); $discontinuity;", 1 },
        .{ "limits", limiter, "I(p, n) <+ $limit(V(p, n), half) / 1k;", 0 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answerWith(arena, &notes, try arena.print("bench\n{s}v1 a 0 2\nr1 a b 1k\nn1 b 0 {s}\n.op\n", .{ try bench.module(case[0], "p, n", case[1], case[2]), case[0] }));
        try testing.expectApproxEqRel(1, try only(told.results[0], "v(b)"), 1e-9);
        try testing.expectEqual(case[3], notes.rows.items.len);
        if (case[3] > 0) try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "'$discontinuity' of module jumps makes no step smaller") != null);
    }
}

test "a module that stops a run is named with its element" {
    // Oracle: the modules: one calls $fatal above 0.5 V, where the divider has it, the other divides by zero at every voltage.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const card = try bench.module("fuse", "p, n", "", "I(p, n) <+ V(p, n) / 1k; if (V(p, n) > 0.5) $fatal(0, \"blown\");");
    for ([_][]const u8{ "v1 a 0 2\n.op", "v1 a 0 pwl(0 0 1u 2)\n.tran 10n 1u" }) |cards| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answerWith(arena, &notes, try arena.print("bench\n{s}r1 a b 1k\nx1 b cell\n.subckt cell p\nnfuse p 0 fuse\n.ends\n{s}\n", .{ card, cards }));
        try testing.expect(told.statuses[0] != .complete);
        for (notes.rows.items) |note| {
            if (std.mem.find(u8, note.text, "the model of x1.nfuse, module fuse, calls '$fatal'") != null) break;
        } else {
            for (notes.rows.items) |note| std.debug.print("{d}: {s}\n", .{ note.line, note.text });
            return error.Unnamed;
        }
    }
    const none = try bench.module("none", "p, n", "parameter real r = 1k;", "I(p, n) <+ V(p, n) / r;");
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try answerWith(arena, &notes, try arena.print("bench\n{s}v1 a 0 2\nr1 a b 1k\nn1 b 0 none\nn2 b 0 none r=0\n.op\n", .{none}));
    try testing.expect(told.statuses[0] != .complete);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "the model of n2, module none, calls '$fatal' or has no value") != null);
}

test "a compiled module is used again until its source changes, and is opened only where nobody else may write it" {
    // Oracle: the source's own resistance at each use; the files in the cache folder, counted; and its permissions, set here.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    const before = std.mem.span(std.c.getenv("XDG_CACHE_HOME") orelse return error.NoCacheFolder);
    const kept = try arena.print("{s}", .{before});
    const own = try arena.printSentinel("{s}/own", .{bench.path}, 0);
    _ = setenv("XDG_CACHE_HOME", own, 1);
    defer _ = setenv("XDG_CACHE_HOME", (arena.printSentinel("{s}", .{kept}, 0) catch unreachable).ptr, 1);

    const compiled = struct {
        fn compiled(io: std.Io, folder: std.Io.Dir) !usize {
            var cache = try folder.openDir(io, "own/circuit-spice/hdl", .{ .iterate = true });
            defer cache.close(io);
            var found: usize = 0;
            var entries = cache.iterate();
            while (try entries.next(io)) |entry| {
                found += @intFromBool(std.mem.endsWith(u8, entry.name, ".so"));
                // Nothing of the making is left.
                try testing.expect(entry.kind == .file);
            }
            return found;
        }
    }.compiled;
    for ([_]struct { []const u8, f64, usize }{
        .{ "I(p, n) <+ V(p, n) / 1k;", 0.5, 1 }, .{ "I(p, n) <+ V(p, n) / 1k;", 0.5, 1 }, .{ "I(p, n) <+ V(p, n) / 3k;", 0.75, 2 }, .{ "I(p, n) <+ V(p, n) / 1k;", 0.5, 2 },
    }) |use| {
        const card = try bench.module("changing", "p, n", "", use[0]);
        const told = try asks.answer(arena, try arena.print("bench\n{s}v1 a 0 1\nr1 a b 1k\nn1 b 0 changing\n.op\n", .{card}));
        try testing.expectApproxEqRel(use[1], try only(told.results[0], "v(b)"), 1e-9);
        try testing.expectEqual(use[2], try compiled(testing.io, bench.folder.dir));
    }
    const deck = try arena.print("bench\n.hdl \"{s}/changing.va\"\nv1 a 0 1\nr1 a b 1k\nn1 b 0 changing\n.op\n", .{bench.path});
    var cache = try bench.folder.dir.openDir(testing.io, "own/circuit-spice/hdl", .{ .iterate = true });
    defer cache.close(testing.io);
    var entries = cache.iterate();
    while (try entries.next(testing.io)) |entry| if (std.mem.endsWith(u8, entry.name, ".so")) try cache.setFilePermissions(testing.io, entry.name, .fromMode(0o722), .{});
    try bench.refused(deck, &.{"is not yours alone to write"});
    try cache.setPermissions(testing.io, .fromMode(0o777));
    try bench.refused(deck, &.{"has to be yours and closed to everybody else"});
}

test "eight first uses at once all end, and a compiler that is not there or too old is named with how to get it" {
    // Oracle: the source's own resistance in every one of them; the message, read by hand.
    var bench: Bench = try .init();
    defer bench.deinit();
    const arena = bench.arena.allocator();
    // No run before had this one: its comment is the time.
    const now: std.Io.Timestamp = .now(testing.io, .real);
    const card = try bench.module("at_once", "p, n", try arena.print("parameter real r = 1k; parameter real unused = {d};", .{now.nanoseconds}), "I(p, n) <+ V(p, n) / r;");
    const Use = struct {
        deck: []const u8,
        answers: [8]f64 = @splat(0),

        fn one(use: *@This(), nth: u32, worker: u32) void {
            _ = worker;
            var own: std.heap.ArenaAllocator = .init(testing.allocator);
            defer own.deinit();
            const told = asks.answer(own.allocator(), use.deck) catch return;
            use.answers[nth] = only(told.results[0], "v(b)") catch return;
        }
    };
    var use: Use = .{ .deck = try arena.print("bench\n{s}v1 a 0 1\nr1 a b 1k\nn1 b 0 at_once\n.op\n", .{card}) };
    var pool: exec.Pool = try .init(testing.allocator, testing.io, use.answers.len);
    defer pool.deinit(testing.allocator);
    pool.run(use.answers.len, &use, Use.one);
    for (use.answers) |value| try testing.expectApproxEqRel(0.5, value, 1e-9);

    const before = try arena.printSentinel("{s}", .{std.mem.span(std.c.getenv("VERA") orelse return error.NoProgram)}, 0);
    defer _ = setenv("VERA", before, 1);
    _ = setenv("VERA", "/nowhere/program", 1);
    try bench.refused(use.deck, &.{ "VERA=/nowhere/program names no program", "github.com/Scouren/VerA", "flake.nix" });
    // What a release up to 0.30.3 answers; one whose device has another version of the interface; and what VerA says of a full disk, and its linker's end there.
    for ([_][3][]const u8{
        .{ "echo 'vera: unknown option `--shared` (see --help)' >&2; exit 2", "is too old for this program", "flake.nix" },
        .{ "for word; do case $last in --depfile | -o) echo vera_v14_at_once__layout > \"$word\";; esac; last=$word; done", "writes no device of version 15 of the interface to models", "flake.nix" },
        .{ "echo 'vera: cannot write `x`' >&2; exit 2", "cannot write `x`; make room", "XDG_CACHE_HOME" },
        .{ "echo 'error[VA0903]: code generation failed: `ld.lld` failed with status 135:' >&2; exit 1", "status 135:; make room", "TMPDIR" },
    }) |case| {
        try bench.folder.dir.writeFile(testing.io, .{ .sub_path = "other", .data = try arena.print("#!/bin/sh\n{s}\n", .{case[0]}) });
        try bench.folder.dir.setFilePermissions(testing.io, "other", .fromMode(0o755), .{});
        _ = setenv("VERA", try arena.printSentinel("{s}/other", .{bench.path}, 0), 1);
        try bench.refused(use.deck, case[1..]);
    }
    const kept = try arena.printSentinel("{s}", .{std.mem.span(std.c.getenv("XDG_CACHE_HOME") orelse return error.NoCacheFolder)}, 0);
    defer _ = setenv("XDG_CACHE_HOME", kept, 1);
    _ = setenv("XDG_CACHE_HOME", "/dev/null", 1);
    try bench.refused(use.deck, &.{ "'/dev/null/circuit-spice/hdl', cannot be made", "name other folders by XDG_CACHE_HOME" });
}
