//! Suite: a deck run with several values, by `.step`, a sweep, `.temp` or a Monte Carlo: each run is, to the bit, the deck
//! of its own that has the value typed into it, whatever card the value stands on.
//! Cites: docs/DECISIONS.md NL30; ngspice 47 `spicelib/analysis/dctrcurv.c` for a sweep over a resistor.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const frontend = @import("frontend");
const asks = @import("asked.zig");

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
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    const plots = try asks.answerBy(arena, &notes, workers, text);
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
        .dcmatch => filter ++ "r2 b 0 {agauss(1k,50,1)*p}\n.dcmatch v(b)\n",
        .dcsens => filter ++ "r2 b 0 {agauss(1k,50,1)*p}\n.dcsens v(a,b)\n",
        .acmatch => filter ++ "r2 b 0 {agauss(1k,50,1)*p}\n.ac dec 1 1meg 10meg\n.acmatch v(b)\n",
        .option => filter ++ "r2 b 0 1k\n.option temp={p*30}\n.op\n",
        .temperature => filter ++ "r2 b 0 1k\n.temp {p*30}\n.op\n",
        .initial => filter ++ ".ic v(b)={p/4}\n.tran 10n 0.5u uic\n",
        .nodeset => filter ++ ".nodeset v(b)={p/4}\n.op\n",
        .save => filter ++ "r2 b 0 {p*1k}\n.save v(b)\n.op\n",
        .probe => filter ++ "r2 b 0 {p*1k}\n.save v(b)\n.probe i(v1)\n.op\n",
        .print => filter ++ "r2 b 0 {p*1k}\n.print op v(b)\n.op\n",
        .measure => filter ++ ".tran 10n 2u\n.meas tran level when v(b)={p/8} rise=1\n.meas tran share find v(b) at={p*0.3u}\n" ++
            ".meas tran most max v(b) from={p*0.2u} to={p*0.9u}\n.meas tran wait trig v(a) val={p/4} rise=1 targ v(b) val={p/8} rise=1\n.meas tran twice param='most*p'\n",
        .step => filter ++ "r2 b 0 {q*1k}\n.param q=1\n.step param q list {p} {p*3}\n.op\n",
        .op => filter ++ "r2 b 0 {p*1k}\n.op\n",
        .dc => filter ++ "r2 b 0 1k\n.dc v1 0 {p} 0.5\n.dc r2 1k {p*2k} 1k\n",
        .ac => filter ++ ".ac dec {p*2} 1k {p*1meg}\n",
        .tran => filter ++ ".tran 10n {p*0.5u}\n",
        .moments => filter ++ ".tran 10n 0.5u\n.op {p*0.1u}\n",
        .noise => filter ++ ".noise v(b) v1 dec {p*2} 1k 1meg\n",
        .tf => filter ++ "r2 b 0 {p*1k}\n.tf v(b) v1\n",
        .sens => filter ++ "r2 b 0 {p*1k}\n.sens v(b)\n",
        .pz => filter ++ "r2 b 0 {p*1k}\n.pz a 0 b 0 vol pol\n",
        .sp => ports ++ ".sp lin {p*2} 1meg {p*2meg}\n",
        .pss => "v1 a 0 sin(0 1 {p*1meg})\nr1 a b 1k\nc1 b 0 0.1n\n.pss {p*1meg} 32\n",
        .hb => "v1 a 0 sin(0 1 {p*1meg})\nr1 a b 1k\nc1 b 0 0.1n\n.hb {p*1meg} 3\n",
        .qpss => "v1 a 0 sin(0 1 {p*1meg})\nv2 c a sin(0 1 1.3meg)\nr1 c b 1k\nc1 b 0 0.1n\n.qpss {p*1meg} 1.3meg 2 1\n",
        .pac => "v1 a 0 ac 1 sin(0 1 {p*1meg})\nr1 a b 1k\nc1 b 0 0.1n\n.pac {p*1meg} dec {p*2} 1k 100k\n",
        .hbac => "v1 a 0 ac 1 sin(0 1 1meg)\nr1 a b 1k\nc1 b 0 0.1n\n.hb 1meg 3\n.hbac dec {p*2} 1k 100k\n",
        .pnoise => "v1 a 0 ac 1 sin(0 1 {p*1meg})\nr1 a b 1k\nc1 b 0 0.1n\n.pnoise v(b) v1 dec {p*2} 1k 100k {p*1meg}\n",
        .hbnoise => "v1 a 0 ac 1 sin(0 1 1meg)\nr1 a b 1k\nc1 b 0 0.1n\n.hb 1meg 3\n.hbnoise v(b) v1 dec {p*2} 1k 100k\n",
        .pxf => "v1 a 0 ac 1 sin(0 1 {p*1meg})\nr1 a b 1k\nc1 b 0 0.1n\n.pxf v(b) {p*1meg} dec {p*2} 1k 100k\n",
        .hbxf => "v1 a 0 ac 1 sin(0 1 1meg)\nr1 a b 1k\nc1 b 0 0.1n\n.hb 1meg 3\n.hbxf v(b) dec {p*2} 1k 100k\n",
        .ptdnoise => "v1 a 0 ac 1 sin(0 1 {p*1meg})\nr1 a b 1k\nc1 b 0 0.1n\n.pss {p*1meg} 32\n.ptdnoise v(b) time={p*0.1u} dec {p*2} 1k 100k\n",
        .trannoise => filter ++ ".tran 10n 1u\n.trannoise v(b) time={p*0.3u}\n",
        .four => filter ++ ".tran 10n 4u\n.four {p*0.5meg} v(b)\n",
        .fft => filter ++ ".tran 10n 4u\n.fft v(b) np=64 start={p*0.5u}\n",
        .scatter => filter ++ "r2 b 0 1k\n.op\n.mc 3 {p*0.02} seed={p}\n",
        .optimize => filter ++ ".param w=opt1({p*500}, 100, 10k)\nr2 b 0 {w}\n.model how opt relin={p*1u}\n" ++
            ".dc v1 0 1 1 sweep optimize=opt1 results=level model=how\n.meas dc level find v(b) at=1 goal={p/8}\n",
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

test "an .if in a subcircuit is each call's to answer" {
    // Oracle: ngspice 47 on the first six; the seventh and eighth by hand. One ampere into each call: its volts are its ohms.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const fingers = ".subckt s a w=1 ng=1 as=0\n.param twice={2*w}\n.if (as<=1e-50)\n.if (floor(floor(ng/2+0.501)*2+0.001) != ng)\nr1 a 0 {twice}\n.else\n.param more=5\nr1 a 0 {twice*more}\n.endif\n.else\nr1 a 0 {as}\n.endif\n.ends\n";
    const outer = ".subckt s a\n.if (2*q>1)\nr1 a 0 {q}\n.else\nr1 a 0 {100+q}\n.endif\n.ends\n";
    for ([_]struct { []const []const u8, []const u8, []const f64 }{
        .{ &.{ "s", "s w=3" }, ".subckt s a w=1\n.if (w>2)\nr1 a 0 1k\n.else\nr1 a 0 2k\n.endif\n.ends\n", &.{ 2000, 1000 } },
        .{ &.{ "s ng=3 w=4", "s ng=2 w=4", "s ng=2 w=4 as=1", "s w=7", "s ng=2 w=9" }, fingers, &.{ 8, 40, 1, 14, 90 } },
        // The name is the caller's where the body has none of its own, whatever the deck calls so.
        .{ &.{ "t", "s" }, ".param q=0.3\n.subckt t a\n.param q=9\nx1 a s\n.ends\n" ++ outer, &.{ 9, 100.3 } },
        .{ &.{ "t q=11", "t", "t q=0.1" }, ".param q=0.3\n.subckt t a q=3\nx1 a s\n.ends\n" ++ outer, &.{ 11, 3, 100.1 } },
        // Two callers alike but for a name neither has: what the inner condition asked, each asks of its own caller.
        .{ &.{ "u q=11", "u q=0.1" }, ".subckt u a q=1\nx1 a t\n.ends\n.subckt t a\nx1 a s\n.ends\n" ++ outer, &.{ 11, 100.1 } },
        .{ &.{ "s k=1", "s k=2", "s k=3" }, ".subckt s a k=1\n.if (k==1)\nr1 a 0 1\n.elseif (k==2)\nr1 a b 1\nr2 b 0 1\n.else\nr1 a 0 7\n.endif\n.ends\n", &.{ 1, 2, 7 } },
        // A model, a parameter and a body of a branch are that branch's; a body in it has conditions of its own.
        .{ &.{ "s k=1", "s k=2", "s k=2 w=5" }, ".subckt s a k=1 w=1\n.if (k==1)\n.model m r(rsh=3)\nr1 a 0 m l=1 w=1\n.else\n.model m r(rsh=4)\n.subckt in p v=1\n.if (v>3)\nr1 p 0 m l=2 w=1\n.else\nr1 p 0 m l=1 w=1\n.endif\n.ends\nx1 a in v={w}\n.endif\n.ends\n", &.{ 3, 4, 8 } },
        .{ &.{ "s", "s big=1" }, ".if (1)\n.subckt s a big=0\n.if (big)\nr1 a 0 50\n.else\nr1 a 0 5\n.endif\n.ends\n.endif\n", &.{ 5, 50 } },
    }) |case| {
        const calls, const body, const ohms = case;
        errdefer std.debug.print("{s}", .{body});
        var deck: std.ArrayList(u8) = .empty;
        try deck.appendSlice(a, "calls\n");
        for (calls, 0..) |call, k| try deck.print(a, "i{d} 0 o{d} 1\nx{d} o{d} {s}\n", .{ k, k, k, k, call });
        try deck.print(a, "{s}.op\n", .{body});
        const told = try answer(a, deck.items, 1);
        const plot = told.plots.results[0];
        for (ohms, 0..) |due, k| {
            const name = try a.print("v(o{d})", .{k});
            const column = for (plot.varnames, 0..) |one, row| {
                if (std.mem.eql(u8, one, name)) break row;
            } else return error.NoColumn;
            try testing.expectApproxEqRel(due, plot.data[column], 1e-9);
        }
    }
    // Under a Monte Carlo several workers read bodies at once, and of a step each value has its branch: the same bytes at any number.
    const drawn = "chance\n.param x=agauss(0,1,1)\ni1 0 a 1\nx1 a s k={x}\nx2 a s k={-x}\n.subckt s n k=0\n.if (k>0)\n.if (k>1)\nr1 n 0 {4+k}\n.else\nr1 n 0 {3+k}\n.endif\n.else\nr1 n 0 1\n.endif\n.ends\n.op\n.save v(a)\n.mc 200\n";
    const one, const three = .{ try answer(a, drawn, 1), try answer(a, drawn, 3) };
    try testing.expectEqualSlices(f64, one.plots.results[0].data, three.plots.results[0].data);
    try expectEachItsOwn("i1 0 d 1\nx1 d s k={p}\nx2 d s k={3-p}\n.subckt s n k=0\n.if (k>1.5)\nr1 n 0 {4+k}\n.else\nr1 n 0 1\n.endif\n.ends\n.op\n", &.{ "1", "2", "3", "1" }, 3);
}

test "an N is what its model is" {
    // Oracle: the M of the same words, to the bit; its nodes are the words before the model's name, and a model that no build has is named.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const deck = "loaded\nvd d 0 1 ac 1\nvg g 0 0.8\n.param k=1u\n?1 d g 0 0 mos w={2*k} l=0.13u mult=2\nx1 d g inner w=1u\n.model mos psp103va type=1\n" ++
        ".subckt inner a b w=9u\n.model mos psp103va type=1 vfbo=-0.9\n?2 a b 0 0 mos w=w l=0.2u\n.ends\n.op\n.ac lin 1 1k 1k\n";
    var plots: [2][]const u64 = undefined;
    for ([_][]const u8{ "m", "n" }, &plots) |letter, *plot| {
        plot.* = @ptrCast((try answer(a, try std.mem.replaceOwned(u8, a, deck, "?", letter), 1)).plots.results[1].data);
    }
    try testing.expectEqualSlices(u64, plots[0], plots[1]);
}

test "a model is known by its module's name, under which ngspice with OSDI has it" {
    // Oracle: ngspice 45 with these files of `models/` through openvaf; of BSIM-CMG the same card as `level=72`, to the bit.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]struct { []const u8, []const u8, []const u8, f64 }{
        .{ "mextram_t", "n1 c b 0 0 t m\nvc c 0 2\nvb b 0 0.75\n.model m bjt505t_va rth=300 cth=1e-9\n", "i(vc)", -3.1830671253e-4 },
        .{ "asmesd", "n1 c b 0 t m\nvc c 0 1\nvb b 0 0.8\n.model m asmesd\n", "i(vb)", -1.0801821726e-7 },
        .{ "asmesd_dio", "n1 a 0 t m\nva a 0 0.7\n.model m asmesd_dio\n", "i(va)", -2.984646974e-10 },
        .{ "r2_cmc", "n1 a 0 m w=1u l=10u\nva a 0 2 ac 1\n.model m r2_cmc rsh=100 tc1=1e-3 p3=0.1 q3=0.2\n.ac lin 1 1k 1k\n", "i(va)", -1.9550300425e-3 },
    }) |case| if (std.meta.stringToEnum(@import("device").Kind, case[0]) != null) {
        errdefer std.debug.print("{s}\n", .{case[1]});
        const told = (try answer(a, try a.print("osdi\n{s}.temp 50\n.option reltol=1e-9 abstol=1e-18 vntol=1e-12\n.op\n", .{case[1]}), 1)).plots.results;
        const plot = told[told.len - 1];
        const column = for (plot.varnames, 0..) |name, at| {
            if (std.mem.eql(u8, name, case[2])) break at;
        } else return error.NoColumn;
        try testing.expectApproxEqRel(case[3], plot.data[column], 1e-5);
    };
    if (!@hasField(@import("device").Kind, "bsimcmg")) return error.SkipZigTest;
    var plots: [2][]const u64 = undefined;
    // Heated: its fifth node, left alone, is a node of its own whatever its letter.
    const heated = " shmod=1 rth0=0.05 cth0=1e-7\n";
    for ([_][]const u8{ "m1 d g 0 0 m nfin=3\n.model m nmos level=72" ++ heated, "n1 d g 0 0 m nfin=3\n.model m bsimcmg_va" ++ heated }, &plots) |cards, *plot| {
        plot.* = @ptrCast((try answer(a, try a.print("fins\nvd d 0 0.7 ac 1\nvg g 0 0.6\n{s}.ac lin 1 1meg 1meg\n", .{cards}), 1)).plots.results[0].data);
    }
    try testing.expectEqualSlices(u64, plots[0], plots[1]);
}

test "an N that leaves its temperature alone heats itself, and a cold one leaves the node it names alone" {
    // Oracle: ngspice 45 with `hicumL2_v320.va` and `bsimcmg.va` through openvaf; of BSIM-CMG an M of the
    // same card too, to the bit.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const hicum = "vd d 0 1.2\nvg g 0 0.85\n.model m hicumL2va c10=2e-32 qp0=2e-14 t0=5e-12 ibeis=1e-19 ";
    const still = ".model c hicumL2va c10=2e-32 qp0=2e-14 t0=5e-12 ibeis=1e-19\n";
    const fins = "vd d 0 1\nvg g 0 0.8\n.model m nmos level=72 ";
    var bits: [2]u64 = undefined;
    for ([_]struct { []const u8, []const u8, []const u8, []const u8, f64, f64 }{
        .{ "hicumL2_va", hicum, "flsh=2 rth=3000 cth=1e-12", "n1 d g 0 0 m\n", -1.8541652656e-4, 0 },
        .{ "hicumL2_va", hicum, "", "n1 d g 0 0 m\n", -1.7910012128e-4, 0 },
        .{ "hicumL2_va", hicum, "flsh=2 rth=3000 cth=1e-12", "n1 d g 0 0 t m\nrt t 0 3k\n", -1.8218000378e-4, 0.352259218074 },
        .{ "hicumL2_va", hicum, "flsh=2 rth=3000", "n1 d g 0 0 t m\nn2 d g 0 0 t c\nrt t 0 3k\n" ++ still, -3.61280125e-4, 0.3522592181 },
        .{ "hicumL2_va", hicum, "", "n1 d g 0 0 t m\nvt t 0 10\n", -1.7910012128e-4, 10 },
        .{ "bsimcmg", fins, "shmod=0", "n1 d g 0 0 t m\nrt t 0 1e9\n", -2.8645885224e-5, 0 },
        .{ "bsimcmg", fins, "shmod=0", "n1 d g 0 0 m\n", -2.8645885224e-5, 0 },
        .{ "bsimcmg", fins, "shmod=1 rth0=0.05", "n1 d g 0 0 t m\nrt t 0 1e5\n", -2.7591099272e-5, 2.37854304067 },
        .{ "bsimcmg", fins, "shmod=1 rth0=0.05", "x1 d g h\n.subckt h d g\nn1 d g 0 0 m\n.ends\n", -1.9444987763e-5, 0 },
        .{ "bsimcmg", fins, "shmod=1 rth0=0.05", "n1 d g 0 0 m\n", -1.9444987763e-5, 0 },
        .{ "bsimcmg", fins, "shmod=1 rth0=0.05", "m1 d g 0 0 m\n", -1.9444987763e-5, 0 },
    }, 0..) |case, nth| if (std.meta.stringToEnum(@import("device").Kind, case[0]) != null) {
        errdefer std.debug.print("{s}{s}\n{s}", .{ case[1], case[2], case[3] });
        const plot = (try answer(a, try a.print("heat\n{s}{s}\n{s}.option reltol=1e-9 abstol=1e-18 vntol=1e-12\n.op\n", .{ case[1], case[2], case[3] }), 1)).plots.results[0];
        for (plot.varnames, plot.data) |name, value| {
            if (std.mem.eql(u8, name, "v(t)")) try testing.expectApproxEqAbs(case[5], value, 1e-6);
            if (!std.mem.eql(u8, name, "i(vd)")) continue;
            try testing.expectApproxEqRel(case[4], value, 1e-6);
            bits[nth % 2] = @bitCast(value);
        }
        if (nth == 10) try testing.expectEqual(bits[1], bits[0]);
    };
}

test "a transistor whose last terminal is its temperature heats itself there, named or left alone" {
    // Oracle: ngspice 45 with these files of `models/` through openvaf.
    const psp = "swigate=1 iginvlw=1e6 rtho=2e4 ctho=1e-13";
    const outputs = [_][]const u8{ "i(vd)", "i(vg)", "v(t)" };
    for ([_]struct { []const u8, []const u8, []const u8, []const u8, [2]f64, [3]f64 }{
        .{ "psp103t", "1", "psp103tva " ++ psp, "w=2u l=0.1u", .{ -1.3377693982e-3, -6.57996316e-10 }, .{ -1.3969302926e-3, -7.3710411929e-10, 4.37300011782 } },
        .{ "psp104t", "1", "psp104tva " ++ psp, "w=2u l=0.1u", .{ -7.0941609548e-4, -7.8605292667e-10 }, .{ -7.1987870787e-4, -8.3936543013e-10, 2.25353447132 } },
        .{ "l_utsoi", "1", "l_utsoi swscale=1 swshe=1 " ++ psp, "w=1u l=0.1u", .{ -6.6408944948e-4, -1.5966873073e-11 }, .{ -6.6760941268e-4, -1.6085472021e-11, 1.42211040243 } },
        .{ "hicumL0", "0.85", "hicumL0va is=1e-17 rbi0=70 rbx=9 re=12 rcx=9 rci0=128 ibes=1e-19 flsh=1 rth=1500 cth=1e-12", "", .{ -1.1799623062e-3, -1.1761146085e-5 }, .{ -1.1494002931e-3, -1.1474597557e-5, 1.35137854275 } },
    }) |case| if (std.meta.stringToEnum(@import("device").Kind, case[0]) != null) {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const letter: u8 = if (std.mem.eql(u8, case[0], "hicumL0")) 'q' else 'm';
        for ([_]struct { u8, []const u8, []const u8 }{ .{ letter, "", "" }, .{ 'n', "", "" }, .{ 'n', "t", "rt t 0 3k\n" } }, [_][]const f64{ &case[4], &case[4], &case[5] }) |node, due| {
            const told = (try answer(a, try a.print("heat\nvd d 0 1.2\nvg g 0 {s}\n.model m {s}\n{c}1 d g 0 0 {s} m {s}\n{s}.option reltol=1e-9 abstol=1e-18 vntol=1e-12\n.op\n", .{ case[1], case[2], node[0], node[1], case[3], node[2] }), 1)).plots.results;
            for (due, outputs[0..due.len]) |value, output| {
                const column = for (told[0].varnames, 0..) |name, at| {
                    if (std.mem.eql(u8, name, output)) break at;
                } else return error.NoColumn;
                try testing.expectApproxEqRel(value, told[0].data[column], 1e-5);
            }
        }
    };
}

test "the shunts of an option load every node, make no noise and are no element of the deck" {
    // Oracle: ngspice 45. Its resistances of `rshunt` are in the matrix alone.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const deck = "shunts\nv1 a 0 1 ac 1\nr1 a b 1g\nc1 b 0 1p\nr2 b c 2g\nc2 c b 3p\n.option rshunt=1e9 cshunt=1p\n";
    const noise = (try answer(a, deck ++ ".noise v(c) v1 lin 1 100 100\n", 1)).plots.results[0];
    try testing.expectApproxEqRel(1.14254281691e-6, noise.data[1], 1e-6);
    for (noise.varnames) |name| try testing.expect(std.mem.find(u8, name, "r3") == null and std.mem.find(u8, name, "vccs") == null);
    const change = (try answer(a, deck ++ ".sens v(c)\n", 1)).plots.results[0];
    try testing.expectEqual(5, change.varnames.len);
    for ([_][]const u8{ "v1", "r1", "r2", "c1", "c2" }, change.varnames) |due, name| try testing.expectEqualStrings(due, name);
    for ([_]f64{ 1.42857142845e-1, -8.1632571433e-11, -4.0816285716e-11 }, change.data[0..3]) |due, value| try testing.expectApproxEqRel(due, value, 2e-6);
}

test "a silent HiSIM2 card of level 68 is worth what ngspice's release makes of it" {
    // Oracle: ngspice 47's own HiSIM2, 2.8.0, in C. The gate's capacitance is the newer release's, up to 0.7% from it.
    if (!@hasField(@import("device").Kind, "hisim2_va")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]struct { []const u8, f64, [4]f64 }{
        .{ "nmos level=68", 1, .{ -4.0184899638e-4, 1.39815103411e-9, -2.6294180023e-5, 4.10940715695e-9 } },
        .{ "pmos level=68", -1, .{ 1.6670722336e-4, -1.6332928071e-9, -2.248095021e-5, 4.17627417546e-9 } },
        .{ "nmos level=68 codep=1", 1, .{ -1.0114751003e-3, 7.88524930162e-10, -2.6503529971e-5, 1.17775057107e-9 } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const told = (try answer(a, try a.print("hisim\nvd s 0 {d}\nrl s d 1k\nvg g 0 dc {d} ac 1\nvb b 0 {d}\n.model m {s}\nm1 d g 0 b m w=2u l=0.1u ad=1p as=1p pd=4u ps=4u\n.temp 50\n" ++
            ".option gmin=1e-9 tnom=40 reltol=1e-9 abstol=1e-18 vntol=1e-12\n.op\n.ac lin 1 1g 1g\n.noise v(d) vg lin 1 1k 1k\n", .{ 1.2 * case[1], 0.8 * case[1], -0.3 * case[1], case[0] }), 1)).plots.results;
        for ([_]usize{ 0, 0, 1, 2 }, [_][]const u8{ "i(vd)", "i(vb)", "i(vg)", "onoise_spectrum" }, case[2], [_]f64{ 1e-6, 1e-6, 1e-2, 1e-5 }) |plot, output, due, within| {
            const column = for (told[plot].varnames, 0..) |name, at| {
                if (std.mem.eql(u8, name, output)) break at;
            } else return error.NoColumn;
            try testing.expectApproxEqRel(due, told[plot].data[if (plot == 1) 2 * column + 1 else column], within);
        }
    }
}

test "a shunt beside what else has its card, and beside coupled coils, is nobody's but its own" {
    // Oracle: by hand: the deck's elements and no other, each once.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Memory past a table's end shows in a build with checks, as this one is, and now and then in a fast one.
    if (@hasField(@import("device").Kind, "hicumL2_va")) {
        const told = (try answer(a, "heat\nv1 a 0 dc .7 ac 1 sin(.7 .1 1meg)\nr1 a b 1k\nr2 b 0 10k\nrl d o 5k\nvdd d 0 1.8\nc2 o 0 1p\nn1 d b 0 0 x\n.model x hicuml2va flsh=2 rth=500\n" ++
            ".options rshunt=1e6\n.pnoise v(o) v1 dec 1 1k 10k 1meg\n.op\n", 1)).plots.results;
        try testing.expect(told.len > 1);
    }
    for ([_][2][]const u8{
        // Four sources of the shunt's own siemens.
        .{ "g1 b 0 a 0 1u\ng2 b 0 a 0 1u\ng3 b 0 a 0 1u\ng4 b 0 a 0 1u\n", "v1,r1,r2,g1,g2,g3,g4" },
        .{ "l3 b e2 3.3n\nl4 e3 0 7.3n\nrl e2 0 50\nrm e3 0 50\nk1 l3 l4 .5\n", "v1,r1,r2,rl,rm,l3,l4" },
    }) |case| for ([_][]const u8{ "", ".option rshunt=1e6\n", ".option rshunt=1e6 cshunt=1f\n" }) |option| {
        errdefer std.debug.print("{s}{s}", .{ case[0], option });
        const deck = try a.print("shunts\nv1 a 0 1 ac 1\nr1 a b 1k\nr2 b 0 1k\n{s}{s}.sens v(b)\n.noise v(b) v1 dec 1 1 1g\n.tran 10n 1u\n", .{ case[0], option });
        const change = (try answer(a, deck, 1)).plots.results[0];
        var due = std.mem.splitScalar(u8, case[1], ',');
        while (due.next()) |name| {
            var count: usize = 0;
            for (change.varnames) |column| count += @intFromBool(std.mem.eql(u8, column, name) or std.mem.startsWith(u8, column, name) and std.mem.findScalar(u8, "_.:", column[name.len]) != null);
            try testing.expectEqual(1, count);
        }
        try testing.expectEqual(std.mem.countScalar(u8, case[1], ',') + 1, change.varnames.len);
    };
}

test "a cold ASM-ESD that names its temperature's node is refused, and one that writes 0 for it runs" {
    // Oracle: ngspice 45 reads that node, cold or not: 60 K on it are 13 times the current.
    if (!@hasField(@import("device").Kind, "asmesd")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "esd\nvd d 0 .7\nvg g 0 .8\nvt t 0 60\n.model m asmesd shmod=0\nn1 d g 0 ? m\n.op\n";
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    try testing.expectError(error.Refused, asks.answerBy(arena.allocator(), &notes, 1, try std.mem.replaceOwned(u8, arena.allocator(), deck, "?", "t")));
    try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, "a card of asmesd without self-heating takes its temperature"));
    const plot = (try answer(arena.allocator(), try std.mem.replaceOwned(u8, arena.allocator(), deck, "?", "0"), 1)).plots.results[0];
    for (plot.varnames, plot.data) |name, value| if (std.mem.eql(u8, name, "i(vd)")) try testing.expectApproxEqRel(-3.6887862e-9, value, 1e-5);
}

test "rshunt and gshunt in one deck are two loads" {
    // Oracle: by hand: 1 mA into 1 kohm, 1 kohm and 2 mS is 250 mV.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ "rshunt=1k gshunt=2m", "gshunt=2m rshunt=1k", "gshunt=9 gshunt=2m rshunt=1k" }) |options| {
        const plot = (try answer(arena.allocator(), try arena.allocator().print("two\ni1 0 a 1m\nr1 a 0 1k\n.option {s}\n.op\n", .{options}), 1)).plots.results[0];
        try testing.expectApproxEqRel(0.25, plot.data[0], 1e-12);
    }
}

test "a mosvar is ngspice's, and of its own type where its card names none" {
    // Oracle: ngspice 45 with the kit's `mosvar.va`, 1.3.0, through openvaf; ours is 1.4.0. `type` is -1 by the model's own default.
    if (!@hasField(@import("device").Kind, "mosvar")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const card = "n1 g bi 0 c w=5u l=0.5u m=2\n.temp 85\n.model c mosvar level=1000 lmin=0.1u lmax=10u wmin=0.1u wmax=100u vfbo=-0.04 nsubo=3.8e23 rshs=700 rend=4e-4\n" ++
        "+uac=0.06 cfrl=1e-9 toxo=2.2n rshg=5 rpv=1e-11 swigate=1 lov=2e-8 iginvlw=1e6 igovw=1e6\n";
    for ([_][4]f64{ .{ -1, 1.846136854e-10, -1.77725794e-7, -7.47268044e-5 }, .{ 1, -1.47040892e-9, -5.59226442e-6, -4.17374611e-4 } }) |due| {
        const told = (try answer(a, try a.print("varactor\nvb g 0 {d} ac 1\n" ++ card ++ ".option reltol=1e-6 abstol=1e-14 vntol=1e-9\n.op\n.ac lin 1 1g 1g\n", .{due[0]}), 1)).plots.results;
        for ([_]core.Result{ told[0], told[1], told[1] }, due[1..], 0..) |plot, amperes, which| {
            const column = for (plot.varnames, 0..) |name, at| {
                if (std.mem.eql(u8, name, "i(vb)")) break at;
            } else return error.NoColumn;
            const value = if (which == 0) plot.data[column] else plot.data[2 * column + which - 1];
            try testing.expectApproxEqRel(amperes, value, 1e-5);
        }
    }
    const noise = (try answer(a, "varactor\nvb b 0 1 ac 1\nr1 b g 1k\n" ++ card ++ ".noise v(g) vb lin 1 10g 10g\n", 1)).plots.results[0];
    try testing.expectApproxEqRel(1.581925541e-9, noise.data[1], 1e-6);
}

test "an r3_cmc is ngspice's, of either type, and an n-body where its card names none" {
    // Oracle: ngspice 45 with the `r3_cmc.va` of IHP's kit, 1.1.2, through openvaf, which is ours. A control of -3 V makes an n-body worse
    // and leaves a p-body as it is. `shrink` is 0 by the file, in per cent: 4 um2 at 1 fF/um2 are 4 fF.
    if (!@hasField(@import("device").Kind, "r3_cmc")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const card = "n1 a c 0 t r w=1u l=10u a1=4p a2=4p p1=8u p2=8u c1=1 c2=1\n.temp 85\n.model r r3_cmc rsh=100 xw=0.02 xl=0.01 rc=20 ca=1e-15 cp=2e-16 tc1=1e-3 tc2=1e-6\n" ++
        "+ecrit=2 dfinf=0.05 dp=2 kfn=1e-12 afn=2 bfn=1 gth0=1e-6 cth0=1e-12 {s}\n.option reltol=1e-6 abstol=1e-14 vntol=1e-9\n";
    for ([_]struct { f64, []const u8, [3]f64 }{
        .{ -3, "", .{ -1.055677514e-3, -5.077371431e-4, -3.447864322e-5 } },
        .{ -3, "type=1", .{ -1.15544066e-3, -5.469274191e-4, -3.442451015e-5 } },
        .{ 0, "", .{ -1.126938932e-3, -5.371220052e-4, -3.443824284e-5 } },
    }) |due| {
        const told = (try answer(a, try a.print("resistor\nva a 0 2 ac 1\nvc c 0 {d}\n" ++ card ++ ".op\n.ac lin 1 1g 1g\n", .{ due[0], due[1] }), 1)).plots.results;
        for ([_]core.Result{ told[0], told[1], told[1] }, due[2], 0..) |plot, amperes, which| {
            const column = for (plot.varnames, 0..) |name, at| {
                if (std.mem.eql(u8, name, "i(va)")) break at;
            } else return error.NoColumn;
            try testing.expectApproxEqRel(amperes, if (which == 0) plot.data[column] else plot.data[2 * column + which - 1], 1e-6);
        }
    }
    const noise = (try answer(a, try a.print("resistor\nva b 0 3 ac 1\nrb b a 1k\nvc c 0 0\n" ++ card ++ ".noise v(a) va dec 1 10 1g\n", .{""}), 1)).plots.results[0];
    for ([_]f64{ 6.8881549331e-8, 4.3014013368e-9 }, [_]usize{ 0, noise.npoints - 1 }) |due, point| try testing.expectApproxEqRel(due, noise.data[point * noise.varnames.len + 1], 1e-6);
}

test "what an .if cannot decide is refused by name, and nothing is said of its .else and .endif" {
    // Oracle: by hand; ngspice 47 stops at the first, "Undefined parameter [temper]".
    for ([_]struct { []const u8, []const u8, u32 }{
        .{ "t\nv1 a 0 1\n.if (temper>50)\nr1 a 0 1k\n.elseif (1)\nr1 a 0 2k\n.else\nr1 a 0 3k\n.endif\n.temp 100\n.op\n", "no temperature stands yet", 3 },
        .{ "t\n.param p=1 q=1\nv1 a 0 1\nr1 a 0 {p*q}\n.op\n.step param q list 1 {p}\n.step param p list 1 2\n", "the values of this .step go by what", 6 },
        .{ "t\n.param p=1\nv1 a 0 1\nr1 a 0 1k\n.op\n.if (p==2)\n.tran 1n 5n\n.endif\n.step param p list 1 2\n", "an analysis or option card in an .if", 7 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, asks.answerWith(arena.allocator(), &notes, case[0]));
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

test "a step says by param which moves, the parameter or the source of its name" {
    // Oracle: by hand: 1k carries the source's current, and `b` stands at a thousand times the parameter. Without the word the source moves, as in ngspice.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ "param ", "" }, [_][2]f64{ .{ 1, 2 }, .{ 1, 1 } }) |word, due| {
        const told = try answer(arena.allocator(), try std.fmt.allocPrint(arena.allocator(), "two of one name\n.param ib=1m\nib 0 a {{ib}}\nr1 a 0 1k\nv2 b 0 {{1000*ib}}\nr2 b 0 1k\n.op\n.step {s}ib list 1m 2m\n", .{word}), 1);
        for (told.plots.results, [_]f64{ 1, 2 }, due) |plot, of_source, of_parameter| {
            try testing.expectApproxEqRel(of_source, plot.data[columnOf(plot, "v(a)").?], 1e-9);
            try testing.expectApproxEqRel(of_parameter, plot.data[columnOf(plot, "v(b)").?], 1e-9);
        }
    }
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
