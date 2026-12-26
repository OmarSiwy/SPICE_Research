//! Suite: a deck run with several values, by `.step`, a sweep, `.temp` or a Monte Carlo: each run is, to the bit, the deck
//! of its own that has the value typed into it, whatever card the value stands on.
//! Cites: docs/DECISIONS.md NL30; ngspice 47 `spicelib/analysis/dctrcurv.c` for a sweep over a resistor.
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

/// The kinds of card that ask for something, `outline.Control.Kind`.
const Kind = kind: {
    const Outline = @typeInfo(@FieldType(frontend.Deck, "outline")).pointer.child;
    break :kind @FieldType(@typeInfo(@FieldType(@FieldType(Outline, "controls"), "items")).pointer.child, "kind");
};

/// What a deck says: its plots, and what it measured of them as it is printed.
const Told = struct { plots: frontend.Simulated, measured: []const u8, notes: []const []const u8 };

// ---- private ----

/// Everything the deck `text` asks for, on `workers`; in `arena`.
fn answer(arena: Allocator, text: []const u8, workers: u32) !Told {
    const gpa = testing.allocator;
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "tests/frontend/deck", text);
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    const plots = try deck.simulate(&memory, arena, testing.io, &pool, &notes, &machine, Unpinned{});
    var printed: std.Io.Writer.Allocating = .init(arena);
    try plots.printMeasures(&printed.writer);
    const said = try arena.alloc([]const u8, notes.rows.items.len);
    for (said, notes.rows.items) |*into, note| into.* = try arena.dupe(u8, note.text);
    return .{ .plots = plots, .measured = printed.written(), .notes = said };
}

/// A deck whose card of `kind` stands on `{p}`. A new kind of card has to say here what moves it.
fn deckOf(kind: Kind) []const u8 {
    const filter = "v1 a 0 dc 1 ac 1 sin(0 1 1meg)\nr1 a b 1k tc1=1m\nc1 b 0 0.1n\n";
    const ports = "v1 a 0 portnum 1 z0 {p*25}\nr1 a b 30\nv2 b 0 portnum 2\n";
    return switch (kind) {
        .option => filter ++ "r2 b 0 1k\n.option temp={p*30}\n.op\n",
        .temperature => filter ++ "r2 b 0 1k\n.temp {p*30}\n.op\n",
        .initial => filter ++ ".ic v(b)={p/4}\n.tran 10n 0.5u uic\n",
        .nodeset => filter ++ ".nodeset v(b)={p/4}\n.op\n",
        .save => filter ++ "r2 b 0 {p*1k}\n.save v(b)\n.op\n",
        .print => filter ++ "r2 b 0 {p*1k}\n.print op v(b)\n.op\n",
        .measure => filter ++ ".tran 10n 2u\n.meas tran level when v(b)={p/8} rise=1\n.meas tran share find v(b) at={p*0.3u}\n" ++
            ".meas tran most max v(b) from={p*0.2u} to={p*0.9u}\n.meas tran wait trig v(a) val={p/4} rise=1 targ v(b) val={p/8} rise=1\n.meas tran twice param='most*p'\n",
        .step => filter ++ "r2 b 0 {q*1k}\n.param q=1\n.step param q list {p} {p*3}\n.op\n",
        .op => filter ++ "r2 b 0 {p*1k}\n.op\n",
        .dc => filter ++ "r2 b 0 1k\n.dc v1 0 {p} 0.5\n.dc r2 1k {p*2k} 1k\n",
        .ac => filter ++ ".ac dec {p*2} 1k {p*1meg}\n",
        .tran => filter ++ ".tran 10n {p*0.5u}\n",
        .noise => filter ++ ".noise v(b) v1 dec {p*2} 1k 1meg\n",
        .tf => filter ++ "r2 b 0 {p*1k}\n.tf v(b) v1\n",
        .sens => filter ++ "r2 b 0 {p*1k}\n.sens v(b)\n",
        .pz => filter ++ "r2 b 0 {p*1k}\n.pz a 0 b 0 vol pol\n",
        .sp => ports ++ ".sp lin {p*2} 1meg {p*2meg}\n",
        .pss => "v1 a 0 sin(0 1 {p*1meg})\nr1 a b 1k\nc1 b 0 0.1n\n.pss {p*1meg} 32\n",
        .hb => "v1 a 0 sin(0 1 {p*1meg})\nr1 a b 1k\nc1 b 0 0.1n\n.hb {p*1meg} 3\n",
        .pac => "v1 a 0 ac 1 sin(0 1 {p*1meg})\nr1 a b 1k\nc1 b 0 0.1n\n.pac {p*1meg} dec {p*2} 1k 100k\n",
        .hbac => "v1 a 0 ac 1 sin(0 1 1meg)\nr1 a b 1k\nc1 b 0 0.1n\n.hb 1meg 3\n.hbac dec {p*2} 1k 100k\n",
        .pnoise => "v1 a 0 ac 1 sin(0 1 {p*1meg})\nr1 a b 1k\nc1 b 0 0.1n\n.pnoise v(b) v1 dec {p*2} 1k 100k {p*1meg}\n",
        .hbnoise => "v1 a 0 ac 1 sin(0 1 1meg)\nr1 a b 1k\nc1 b 0 0.1n\n.hb 1meg 3\n.hbnoise v(b) v1 dec {p*2} 1k 100k\n",
        .trannoise => filter ++ ".tran 10n 1u\n.trannoise v(b) time={p*0.3u}\n",
        .four => filter ++ ".tran 10n 4u\n.four {p*0.5meg} v(b)\n",
        .fft => filter ++ ".tran 10n 4u\n.fft v(b) np=64 start={p*0.5u}\n",
        .scatter => filter ++ "r2 b 0 1k\n.op\n.mc 3 {p*0.02} seed={p}\n",
    };
}

/// Holds the plots of `whole` from `from` on against those of `alone`: their columns, their points and their bits.
fn expectSame(whole: []const core.Result, alone: []const core.Result) !void {
    for (whole, alone) |one, other| {
        errdefer std.debug.print("{s} for {s}\n", .{ one.plotname, other.plotname });
        try testing.expect(std.mem.startsWith(u8, one.plotname, other.plotname[0 .. std.mem.findScalar(u8, other.plotname, '(') orelse other.plotname.len]));
        try testing.expectEqual(other.varnames.len, one.varnames.len);
        for (other.varnames, one.varnames) |due, name| try testing.expectEqualStrings(due, name);
        try testing.expectEqualSlices(u64, @ptrCast(other.data), @ptrCast(one.data));
    }
}

/// `text` without the lines that name a step.
fn unnamed(arena: Allocator, text: []const u8) ![]const u8 {
    var kept: std.ArrayList(u8) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| if (line.len > 0 and line[0] != '(') try kept.print(arena, "{s}\n", .{line});
    return kept.items;
}

/// Runs `body` with `.step param p list` of `values` and with each of them typed in, and holds them together.
fn expectEachItsOwn(body: []const u8, values: []const []const u8, workers: u32) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    errdefer std.debug.print("{s}\n", .{body});
    const listed = try std.mem.join(a, " ", values);
    const whole = try answer(a, try a.print("steps\n.param p={s}\n.step param p list {s}\n{s}", .{ values[0], listed, body }), workers);
    var from: usize = 0;
    var measured: std.ArrayList(u8) = .empty;
    for (values) |value| {
        errdefer std.debug.print("p={s}\n", .{value});
        const alone = try answer(a, try a.print("alone\n.param p={s}\n{s}", .{ value, body }), 1);
        const count = alone.plots.results.len;
        try testing.expect(from + count <= whole.plots.results.len);
        try expectSame(whole.plots.results[from..][0..count], alone.plots.results);
        for (alone.plots.statuses, whole.plots.statuses[from..][0..count]) |due, status| {
            try testing.expectEqual(due, status);
            try testing.expectEqual(.complete, status);
        }
        try measured.appendSlice(a, try unnamed(a, alone.measured));
        from += count;
    }
    try testing.expectEqual(whole.plots.results.len, from);
    try testing.expectEqualStrings(measured.items, try unnamed(a, whole.measured));
}

fn columnOf(result: core.Result, name: []const u8) ?usize {
    for (result.varnames, 0..) |column, at| if (std.mem.eql(u8, column, name)) return at;
    return null;
}

// ---- tests ----

test "a stepped value on any card is the value typed there" {
    // Oracle: the same deck with the value typed into it, run by itself, to the bit.
    @setEvalBranchQuota(10_000);
    inline for (comptime std.enums.values(Kind)) |kind| {
        errdefer std.debug.print("a .{t} card\n", .{kind});
        // The deck's own value is the first one: what is worked out once is right there and nowhere else.
        try expectEachItsOwn(comptime deckOf(kind), &.{ "1", "2", "3" }, 1);
    }
    try expectEachItsOwn(comptime deckOf(.measure), &.{ "1", "2", "3", "1.5", "2.5" }, 3);
}

test "a stepped value on a line's card or on its model is the value typed there" {
    // Oracle: the same deck with the value typed into it, run by itself, to the bit.
    const around = "v1 s 0 dc 1 ac 1 pulse(0 1 1n 0.1n 0.1n 5n 20n)\nr1 s a 50\nr2 b 0 100\n.tran 50p 12n\n.ac lin 3 10meg 300meg\n.meas tran most max v(b)\n";
    for ([_][]const u8{
        around ++ "t1 a 0 b 0 z0={p*50} td={p*1n}\n",
        around ++ "t1 a 0 b 0 z0=50 f=1g nl={p*0.3}\n",
        around ++ "o1 a 0 b 0 m\n.model m ltra r={p*10} l=250n g=0 c={p*100p} len={p*0.2}\n",
        around ++ "y1 a 0 b 0 m len={p*0.2}\n.model m txl r=10 l={p*250n} g=0 c=100p length=1\n",
        around ++ "x1 a b two part={p*0.2}\n.subckt two l r part=1\no1 l 0 m 0 m\no2 m 0 r 0 m\n.model m ltra r=10 l=250n g=0 c=100p len={part}\n.ends\n",
    }) |body| for ([_]u32{ 1, 3 }) |workers| try expectEachItsOwn(body, &.{ "1", "2", "3", "1.5" }, workers);
}

test "an .if turns with the value of its step, wherever it stands" {
    // Oracle: the deck of its own; and by hand 2 V over 1k and 1k or 3k.
    const main = "v1 in 0 2\nr1 in d 1k\n";
    for ([_][]const u8{
        main ++ ".if (p==2)\nr2 d 0 1k\n.else\nr2 d 0 3k\n.endif\n.op\n",
        main ++ ".if (p==1)\nr2 d 0 1k\n.elseif (p==2)\nr2 d x 1k\nr3 x 0 1k\n.else\nr2 d 0 9k\n.endif\n.op\n.tran 1n 5n\n",
        main ++ ".if (p>1)\n.param ohms=5k\n.else\n.param ohms=7k\n.endif\nr2 d 0 {ohms}\n.op\n",
        // Another body with a name of its own beside the one that is asked.
        main ++ "x1 d half w=2\n.subckt half n w=1\nx2 n quarter\n.ends\n.subckt quarter n\n.if (p>1)\nr2 n 0 1k\n.else\nr2 n 0 3k\n.endif\n.ends\n.op\n",
        main ++ "x1 d half\n.subckt half n\n.if (p>1)\nr2 n 0 1k\n.else\nr2 n m 3k\nr3 m 0 1k\n.endif\n.ends\n.op\n",
        main ++ ".if (p>1)\n.model dd d is=1f\n.subckt load n\nd1 n 0 dd\n.ends\n.else\n.subckt load n\nr2 n 0 3k\n.ends\n.endif\nx1 d load\n.op\n.meas tran t max v(d)\n.tran 1n 5n\n",
        main ++ ".if (p>1)\n.if (p>2)\nr2 d 0 1k\n.else\nr2 d 0 2k\n.endif\n.else\nr2 d 0 3k\n.endif\n.op\n",
    }) |body| for ([_]u32{ 1, 3 }) |workers| try expectEachItsOwn(body, &.{ "1", "2", "3", "2" }, workers);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // A sweep over the parameter is a pass a point.
    const swept = try answer(arena.allocator(), "sweep\n.param p=1\n" ++ main ++ ".if (p==2)\nr2 d 0 1k\n.else\nr2 d 0 3k\n.endif\n.dc p 1 3 1\n.save v(d)\n", 1);
    for ([_]f64{ 1.5, 1, 1.5 }, 0..) |due, point| try testing.expectApproxEqAbs(due, swept.plots.results[0].data[2 * point + 1], 1e-9);
}

test "an .if on a drawn number turns run by run" {
    // Oracle: by hand, 1.5 V where the number is above zero and 1 V else; run k alone is the k-th of many; a normal number is
    // above zero in half of 200 runs, within five of its sigmas of 7.07.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "chance\n.param x=agauss(0,1,1)\nv1 in 0 2\nr1 in d 1k\n.if (x>0)\nr2 d 0 3k\n.else\nr2 d 0 1k\n.endif\n.op\n.save v(d)\n";
    const many = try answer(arena.allocator(), deck ++ ".mc 200\n", 3);
    try testing.expectEqual(0, many.notes.len);
    const table = many.plots.results[0];
    try testing.expectEqual(200, table.npoints);
    var above: usize = 0;
    for (0..200) |k| {
        const volts = table.data[k * table.varnames.len + 1];
        above += @intFromBool(@abs(volts - 1.5) < 1e-9);
        try testing.expect(@abs(volts - 1.5) < 1e-9 or @abs(volts - 1) < 1e-9);
    }
    try testing.expect(above > 65 and above < 135);
    for ([_]usize{ 0, 7, 199 }) |k| {
        const alone = try answer(arena.allocator(), try arena.allocator().print("{s}.mc 1 first={d}\n", .{ deck, k }), 1);
        try testing.expectEqual(table.data[k * table.varnames.len + 1], alone.plots.results[0].data[1]);
    }
}

test "what an .if cannot decide is refused by name, and nothing is said of its .else and .endif" {
    // Oracle: by hand; ngspice 47 stops at the first, "Undefined parameter [temper]".
    for ([_]struct { []const u8, []const u8, u32 }{
        .{ "t\nv1 a 0 1\n.if (temper>50)\nr1 a 0 1k\n.elseif (1)\nr1 a 0 2k\n.else\nr1 a 0 3k\n.endif\n.temp 100\n.op\n", "no temperature stands yet", 3 },
        .{ "t\nv1 a 0 1\nx1 a s\n.subckt s n w=1\n.if (w>2)\nr1 n 0 1k\n.else\nr1 n 0 2k\n.endif\n.ends\n.op\n", "'w' differs from call to call", 5 },
        .{ "t\n.param q=0.3\nx1 o t\n.subckt t a\n.param q=9\nx1 a s\n.ends\n.subckt s a\ni1 0 a 1\n.if (q>1)\nr1 a 0 {q}\n.else\nr1 a 0 {100+q}\n.endif\n.ends\n.op\n", "this .if goes by 'q', which the subcircuit 't' has as well", 10 },
        .{ "t\n.param q=0.3\n.subckt s a\n.if (2*q>1)\nr1 a 0 {q}\n.else\nr1 a 0 {100+q}\n.endif\n.ends\nx1 o t q=11\ni1 0 o 1\n.subckt t a q=3\nx1 a s\n.ends\n.op\n", "this .if goes by 'q', which the subcircuit 't' has as well", 4 },
        .{ "t\n.param p=1 q=1\nv1 a 0 1\nr1 a 0 {p*q}\n.op\n.step param q list 1 {p}\n.step param p list 1 2\n", "the values of this .step go by what", 6 },
        .{ "t\n.param p=1\nv1 a 0 1\nr1 a 0 1k\n.op\n.if (p==2)\n.tran 1n 5n\n.endif\n.step param p list 1 2\n", "an analysis or option card in an .if", 7 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
        defer pool.deinit(testing.allocator);
        var memory: run.Memory = .init(testing.allocator, testing.io);
        defer memory.deinit();
        if (frontend.readText(testing.allocator, testing.io, &pool, &notes, "deck", case[0])) |read| {
            var deck = read;
            defer deck.deinit();
            try testing.expectError(error.Refused, deck.simulate(&memory, arena.allocator(), testing.io, &pool, &notes, &machine, Unpinned{}));
        } else |failure| try testing.expectEqual(error.Refused, failure);
        try testing.expectEqual(1, notes.rows.items.len);
        try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, case[1]));
        try testing.expectEqual(case[2], notes.rows.items[0].line);
    }
}

test "an element that a sweep or a step moves keeps what else its card says" {
    // Oracle: the value typed on the card, by itself, to the bit; ngspice 47's `.dc r2` gives 0.33333 for the first.
    for ([_][3][]const u8{
        .{ "v1 a 0 1\nr1 a b 1k\nr2 b 0 ", "5k", " m=2\n.op\n" },
        .{ "v1 a 0 1\nr1 a b 1k\nr2 b 0 ", "5k", " tc1=2m tc2=1u dtemp=40\n.op\n" },
        .{ "v1 a 0 1\nr1 a b 1k\nr2 b 0 ", "5k", " scale=3 m=2\n.op\n" },
        .{ "v1 a 0 ac 1\nr1 a b 1k\nc2 b 0 ", "5n", " m=2 tc1=1m\n.option temp=60\n.ac lin 1 100k 100k\n" },
        .{ "v1 a 0 ac 1\nr1 a b 1k\nl2 b 0 ", "5m", " m=3\n.ac lin 1 100k 100k\n" },
    }) |case| {
        const before, const own, const behind = case;
        errdefer std.debug.print("{s}{s}{s}\n", .{ before, own, behind });
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const name = before[std.mem.findScalarLast(u8, before, '\n').? + 1 ..][0..2];
        const unit = own[own.len - 1 ..];
        const stepped = try answer(a, try a.print("t\n{s}{s}{s}.step {s} list 1{s} 2{s}\n", .{ before, own, behind, name, unit, unit }), 1);
        for ([_][]const u8{ "1", "2" }, stepped.plots.results) |value, plot| {
            const alone = try answer(a, try a.print("t\n{s}{s}{s}{s}", .{ before, value, unit, behind }), 1);
            try testing.expectEqualSlices(u64, @ptrCast(alone.plots.results[0].data), @ptrCast(plot.data));
        }
    }
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const swept = try answer(arena.allocator(), "t\nv1 a 0 1\nr1 a b 1k\nr2 b 0 7k m=2\n.dc r2 1k 2k 1k\n.save v(b)\n", 1);
    for ([_]f64{ 1.0 / 3.0, 0.5 }, 0..) |due, point| try testing.expectApproxEqAbs(due, swept.plots.results[0].data[2 * point + 1], 1e-9);
}

test "every run of a swept temperature makes its noise at its own" {
    // Oracle: a deck of its own per temperature, to the bit, on one worker and on sixteen; for the drawn resistors and the
    // orbit by hand: 4 k T R, R as `.op` has it, and 4 k T R / (1 + (w R C)^2).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    const celsius = [_]f64{ -40, 27, 125 };
    const amplifier = "warm\nvd vdd 0 1.8\nvg g 0 dc 0.8 ac 1\nm1 d g 0 0 nm w=10u l=1u\nrd vdd d 5k tc1=1m dtemp=10\nr2 d 0 50k\n.model nm nmos level=1 vto=0.5 kp=200u lambda=0.05 tox=10n kf=1e-26 af=1\n";
    const ask = ".noise v(d) vg dec 3 1k 1meg\n";
    var alone: [3]core.Result = undefined;
    for (&alone, celsius) |*one, degrees| one.* = (try answer(memory, try memory.print("{s}{s}.temp {d}\n", .{ amplifier, ask, degrees }), 1)).plots.results[0];
    try testing.expect(!std.mem.eql(f64, alone[0].data, alone[1].data));
    for ([_][]const u8{ ".step temp list -40 27 125\n", ".temp -40 27 125\n", ".step temp list -40 27 125\n.step param q list 1\n.param q=1\n" }) |sweep| for ([_]u32{ 1, 16 }) |workers| {
        errdefer std.debug.print("{s} on {d} workers\n", .{ sweep, workers });
        const told = try answer(memory, try memory.print("{s}{s}{s}", .{ amplifier, ask, sweep }), workers);
        var next: usize = 0;
        for (told.plots.results) |result| {
            if (result.varnames.len != alone[0].varnames.len) continue;
            try testing.expectEqualSlices(f64, alone[next].data, result.data);
            next += 1;
        }
        try testing.expectEqual(3, next);
    };
    // A sweep of the temperature beside a noise leaves the noise where the deck stands.
    const beside = try answer(memory, amplifier ++ ask ++ ".dc temp -40 125 82.5\n", 1);
    const at_27 = for (beside.plots.results) |result| {
        if (result.varnames.len == alone[1].varnames.len and std.mem.eql(f64, result.data, alone[1].data)) break true;
    } else false;
    try testing.expect(at_27);
    const boltzmann = 1.380649e-23;
    for ([_]u32{ 1, 16 }) |workers| {
        const drawn = "drawn\nv1 a 0 ac 1\nr1 a b {agauss(1k,100,1)}\n";
        const noisy = try answer(memory, drawn ++ ".noise v(b) v1 lin 1 1k 1k\n.temp 125\n.mc 20\n", workers);
        const ohms = try answer(memory, "drawn\nv1 a 0 0\nr1 a b {agauss(1k,100,1)}\ni1 0 b 1\n.op\n.temp 125\n.mc 20\n", workers);
        var runs: usize = 0;
        for (noisy.plots.results) |result| {
            const column = columnOf(result, "onoise_spectrum") orelse continue;
            // The operating points of the runs are one table, a row a run.
            const resting = ohms.plots.results[0];
            const ohm = resting.data[runs * resting.varnames.len + columnOf(resting, "v(b)").?];
            try testing.expectApproxEqRel(@sqrt(4 * boltzmann * 398.15 * ohm), result.data[column], 1e-9);
            runs += 1;
        }
        try testing.expectEqual(20, runs);
    }
    for (celsius) |degrees| {
        const told = try answer(memory, try memory.print("orbit\nv1 a 0 sin(0 1 1meg) ac 1\nr1 a b 1k tc1=1m\nc1 b 0 100p\n.pnoise v(b) v1 lin 1 1meg 1meg 1meg\n.temp {d}\n", .{degrees}), 1);
        const ohm = 1e3 * (1 + 1e-3 * (degrees - 27));
        const corner = 2 * std.math.pi * 1e6 * ohm * 1e-10;
        const found = for (told.plots.results) |result| {
            if (columnOf(result, "onoise_spectrum")) |column| break result.data[column];
        } else return error.NoNoise;
        try testing.expectApproxEqRel(@sqrt(4 * boltzmann * (degrees + 273.15) * ohm / (1 + corner * corner)), found, 1e-3);
    }
}
