//! Suite: the netlist reader (`src/text/`) as its caller meets it. A
//! deck and the core's own dump of one circuit give one circuit, bit for
//! bit; a circuit written with subcircuits, parameters, libraries and
//! branches is the one written flat; answers carry the deck's names; what
//! cannot run is refused by name and line; workers do not show; every
//! failed allocation is handed back; and no damage to a deck reaches an
//! assertion.
//! Cites: docs/FRONTEND.md section 7. The larger checks, whole corpora and
//! ngspice's own answers, are `research/frontend/`.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const description = @import("description");
const exec = @import("exec");
const device = @import("device");
const frontend = @import("frontend");
const output = @import("output");
const model_cards = @import("model_cards");
const run = @import("run");
const asks = @import("asked.zig");
const machine = asks.machine;
const Unpinned = asks.Unpinned;
const answer = asks.answer;
const answerWith = asks.answerWith;
const Circuit = core.circuit.Circuit;

/// A deck read and built on `workers` workers; what was said is printed when the test fails.
const Read = struct {
    pool: exec.Pool,
    notes: frontend.Notes,
    job: frontend.Job,

    fn init(read: *Read, gpa: Allocator, text: []const u8, workers: u32) !void {
        read.pool = try .init(gpa, testing.io, workers);
        errdefer read.pool.deinit(gpa);
        read.notes = .init(gpa);
        errdefer read.notes.deinit();
        errdefer if (tells) for (read.notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
        var deck = try frontend.readText(gpa, testing.io, &read.pool, &read.notes, "tests/fixtures/deck.sp", text);
        defer deck.deinit();
        read.job = try deck.build(gpa, &read.pool, &read.notes, &machine, .{});
    }

    fn deinit(read: *Read, gpa: Allocator) void {
        read.job.deinit();
        read.notes.deinit();
        read.pool.deinit(gpa);
    }
};

/// Whether a deck that is refused says why: off in the tests that refuse many.
var tells = true;

/// A deck of one of everything this build runs, for the tests that damage it.
const everything =
    \\one of everything
    \\.param wide=2 vdd={1+0.5}
    \\.func half(x) {x/2}
    \\.global rail
    \\.option reltol=1e-4 scale=1
    \\.model nch nmos (level=1 vto=0.5
    \\+ kp=1m)
    \\.model pch.1 pmos level=1 vto=-0.5 kp=1m
    \\.model dio d is=1e-14 rs=1
    \\.subckt inv in out w=1 m2=2
    \\mn out in 0 0 nch w={w} l='half(2)'
    \\mp out in rail rail pch.1 w={w*m2} l=1
    \\.ends
    \\vrail rail 0 {vdd}
    \\vin in 0 dc 0 ac 1 pulse(0 1.5 1n 1n 1n 5n 20n)
    \\x1 in mid inv w={wide}
    \\x2 mid out inv
    \\.if (wide > 1)
    \\cload out 0 1p ic=0
    \\.else
    \\cload out 0 zzz
    \\.endif
    \\d1 0 out dio 2
    \\l1 out far 1n
    \\rfar far 0 1k tc1=1m ; load
    \\.nodeset v(mid)=1.5 v(out)=0
    \\.op
    \\.dc vin 0 1.5 0.5
    \\.ac dec 2 1k 1meg
    \\.tran 1n 5n 1n
    \\.dc temp 27 27 1
    \\.step param wide list 2 3
    \\.save v(out) i(vin)
    \\.meas tran t trig v(in) val=0.5 rise=1 targ v(out) val='vdd/2' cross=last
    \\.meas ac g find vdb(out) at=1k
    \\.meas tran p param='t*2'
    \\.end
;

// ---- private ----

/// Every table of two circuits, bit for bit.
fn expectSame(one: *const Circuit, two: *const Circuit) !void {
    try testing.expectEqualStrings(two.name_bytes, one.name_bytes);
    try testing.expectEqualSlices(u32, two.name_starts, one.name_starts);
    try testing.expectEqual(two.unknown_count, one.unknown_count);
    inline for (.{ "voltage_sources", "resistors", "grounded_capacitors", "coupling_capacitors" }) |table| {
        try testing.expectEqualDeep(@field(two, table), @field(one, table));
    }
    try testing.expectEqual(two.batches.len, one.batches.len);
    for (one.batches, two.batches) |here, there| {
        try testing.expectEqual(there.kind, here.kind);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(there.card), std.mem.sliceAsBytes(here.card));
        try testing.expectEqualDeep(there.terminals, here.terminals);
        try testing.expectEqualSlices(f64, there.values, here.values);
        try testing.expectEqualSlices(u32, there.class_of, here.class_of);
    }
}

/// Reads two decks and compares their circuits.
fn expectEqualDecks(one: []const u8, two: []const u8) !void {
    const gpa = testing.allocator;
    var first: Read = undefined;
    try first.init(gpa, one, 1);
    defer first.deinit(gpa);
    var second: Read = undefined;
    try second.init(gpa, two, 1);
    defer second.deinit(gpa);
    try expectSame(&first.job.built.circuit, &second.job.built.circuit);
}

/// Values of a circuit that a double holds and ngspice's arithmetic reads
/// exactly: whole numbers and halves of up to six digits.
fn plain(source: std.Random) f64 {
    return @as(f64, @floatFromInt(1 + source.uintLessThan(u32, 200_000))) / 2;
}

/// One random circuit, as a deck and as the core's dump: each node is named
/// first in the same order in both. No kernel serves its cards, for the reader puts those that one serves into one batch, and a dump does not.
fn writeBoth(arena: Allocator, source: std.Random, deck: *std.ArrayList(u8), dump: *std.ArrayList(u8)) !void {
    const node_count = 2 + source.uintLessThan(u32, 40);
    try deck.appendSlice(arena, "* both\n.model Nch NMOS (level=1 vto=0.5 kp=2 lambda=0.5 rd=1)\n.model PCH pmos level=1 vto=-0.5\n+ kp=1 rd=2\n");
    var elements: std.ArrayList(u8) = .empty;
    const widths = [_]f64{ 1, 2, 4 };
    var used: [2 * widths.len]u32 = @splat(0);
    var order: std.ArrayList(usize) = .empty;
    for (0..node_count - 1) |k| {
        // A chain, so that no node floats and the nodes come in order.
        const ohms = plain(source);
        try deck.print(arena, "R{d} n{d} n{d} {d}\n", .{ k, k, k + 1, ohms });
        try elements.print(arena, "r n{d} n{d} {d}\n", .{ k, k + 1, ohms });
    }
    for (0..source.uintLessThan(u32, 60)) |k| {
        const a = source.uintLessThan(u32, node_count);
        const b = (a + 1 + source.uintLessThan(u32, node_count - 1)) % node_count;
        const value = plain(source);
        switch (source.uintLessThan(u8, 5)) {
            0 => {
                try deck.print(arena, "c{d} n{d} n{d} {d} ; grown\n", .{ k, a, b, value });
                try elements.print(arena, "c n{d} n{d} {d}\n", .{ a, b, value });
            },
            1 => {
                try deck.print(arena, "V{d} N{d} 0\n* between\n+ dc {d}\n", .{ k, a, value });
                try elements.print(arena, "vdc n{d} 0 {d}\n", .{ a, value });
            },
            2 => {
                try deck.print(arena, "l{d} (n{d}, gnd) {d}\n", .{ k, a, value });
                try elements.print(arena, "l n{d} 0 {d}\n", .{ a, value });
            },
            else => {
                const card = source.uintLessThan(usize, used.len);
                if (used[card] == 0) try order.append(arena, card);
                used[card] += 1;
                const name: []const u8 = if (card < widths.len) "nch" else "PCH";
                try deck.print(arena, "m{d} n{d} n{d} 0 0 {s} W = {d} l=2\n", .{ k, a, b, name, widths[card % widths.len] });
                try elements.print(arena, "m {d} n{d} n{d} 0 0\n", .{ card, a, b });
            },
        }
    }
    try deck.appendSlice(arena, ".op\n.end\n");
    for (0..node_count) |k| try dump.print(arena, "node n{d}\n", .{k});
    for (order.items) |card| try dump.print(arena, "card {d} mos1 {d} geometry w={d} l=2 parameters {s}\n", .{
        card, used[card], widths[card % widths.len], @as([]const u8, if (card < widths.len) "type=1 vto=0.5 kp=2 lambda=0.5 rd=1" else "type=-1 vto=-0.5 kp=1 rd=2"),
    });
    try dump.appendSlice(arena, elements.items);
}

/// Column `name` of the last point of `result`.
fn last(result: core.Result, name: []const u8) !f64 {
    for (result.varnames, 0..) |column, at| if (std.mem.eql(u8, column, name)) return result.data[result.data.len - result.varnames.len + at];
    return error.NoColumn;
}

/// Everything a deck says, short of running it: its passes, the circuit of
/// the first few of them, its measurements.
fn buildAll(gpa: Allocator, deck: *frontend.Deck, pool: *exec.Pool, notes: *frontend.Notes) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const passes = try deck.passes(arena.allocator(), notes);
    for (passes[0..@min(passes.len, 4)]) |pass| {
        var job = try deck.build(gpa, pool, notes, &machine, pass);
        job.deinit();
    }
    _ = try deck.measures(arena.allocator(), notes, .{});
}

// ---- tests ----

test "a deck and a dump of one circuit give one circuit" {
    // Oracle: `src/description.zig`, which reads the dump and shares no line with the front end.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var random: std.Random.DefaultPrng = .init(20261223);
    for (0..60) |_| {
        _ = arena.reset(.retain_capacity);
        var deck: std.ArrayList(u8) = .empty;
        var dump: std.ArrayList(u8) = .empty;
        try writeBoth(arena.allocator(), random.random(), &deck, &dump);
        errdefer std.debug.print("{s}\n", .{deck.items});
        var read: Read = undefined;
        try read.init(gpa, deck.items, 1);
        defer read.deinit(gpa);
        var wanted = try description.build(gpa, try description.parse(arena.allocator(), dump.items));
        defer wanted.deinit();
        try expectSame(&read.job.built.circuit, &wanted);
    }
}

test "a card that the model refuses is told by the values that are fatal, alone or together" {
    // Oracle: ngspice 47's own cards of `tests/fixtures/ngspice_fatals.zon`, each a word or a few over one that runs: a value of those few is named,
    // and where two are fatal only together, both.
    const fatals: []const struct { card: []const u8, parameters: []const device.Parameter, refused: ?[]const u8 } = @import("../fixtures/ngspice_fatals.zon");
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var unnamed: u32 = 0;
    for (fatals) |row| if (row.refused != null) {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        // The fixture's few values of an element stand on its card.
        const own = for ([_][]const u8{ "nf=", "sa=" }) |word| {
            if (std.mem.find(u8, row.card, word) != null) break row.card;
        } else "";
        const deck = try arena.allocator().print("fatal\n.model n nmos level=54 version=4.8 toxe=1.8e-9 vth0=0.35 u0=300 {s}\nvd d 0 1\nm1 d d 0 0 n w=1u l=0.1u {s}\n.op\n", .{ if (own.len > 0) "" else row.card, own });
        try testing.expectError(error.Refused, answerWith(arena.allocator(), &notes, deck));
        // The refusal, which a warning about the same card may stand before.
        const said = for (notes.rows.items) |note| {
            if (note.refused) break note.text;
        } else "no refusal";
        var named: usize = 0;
        for (row.parameters) |parameter| named += @intFromBool(std.ascii.findIgnoreCase(said, parameter.name) != null);
        if (named == row.parameters.len or named > 0 and std.mem.find(u8, row.card, "igcmod=1 ") == null and std.mem.find(u8, row.card, "igbmod=1 ") == null) continue;
        std.debug.print("{s}: {s}\n", .{ row.card, said });
        unnamed += 1;
    };
    try testing.expectEqual(0, unnamed);
}

test "an analysis the engine refuses hands its reason to the deck's user" {
    // Oracle: Kirchhoff: two sources across one node leave their currents undetermined, whatever the values.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const answers = try answer(arena.allocator(), "refusal\nv1 a 0 1\nv2 a 0 1\n.op\n");
    try testing.expectEqual(.structurally_singular, std.meta.activeTag(answers.refusal.?));
    try testing.expectEqual(.failed, answers.statuses[0]);
}

test "a transient, an AC and a noise analysis of a level 1 with an oxide are answered, as those of one without" {
    // Oracle: DECISIONS M6: Meyer's gate charge is summed along the path, so none of what a deck can ask is refused.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    inline for (.{ "", " tox=1e-8" }) |oxide| {
        const answers = try answer(arena.allocator(), "oxide\nvd d 0 1\nvg g 0 1 ac 1\nr1 d e 1k\nm1 e g 0 0 n w=1u l=1u\n.model n nmos level=1 vto=0.5" ++ oxide ++ "\n.op\n.tran 1n 10n\n.ac dec 1 1e6 1e7\n.noise v(e) vg dec 1 1e6 1e7\n");
        try testing.expectEqual(null, answers.refusal);
        // A noise analysis answers twice: its densities and its totals.
        try testing.expectEqual(5, answers.statuses.len);
        for (answers.statuses) |status| try testing.expectEqual(.complete, status);
    }
}

test "a circuit of subcircuits, parameters and branches is the circuit written flat" {
    // Oracle: the flat deck, expanded by hand in the order the reader places things:
    // a body's own elements, then its calls.
    try expectEqualDecks(
        \\hierarchy
        \\.param r0=1k
        \\.param twice={2*r0}
        \\.model n nmos level=1 vto=0.5
        \\.subckt half in out r=5
        \\.param later={r/2}
        \\r1 in mid {r}
        \\r2 mid out {later}
        \\m1 mid in 0 0 n w={r*1u} l=1u
        \\.ends half
        \\.subckt pair a b r=7
        \\rm m 0 3
        \\x1 a m half r={r}
        \\x2 m b half r='r+1'
        \\.ends
        \\Vin in 0 1
        \\R0 in out {twice}
        \\.if (r0 > 500 && r0 < 2k)
        \\Rx out 0 1
        \\.elseif (1)
        \\Rx out 0 2
        \\.endif
        \\Xa in out pair
        \\Xb out 0 PAIR r=9 m=2
        \\.op
    ,
        \\flat
        \\.model n nmos level=1 vto=0.5
        \\Vin in 0 1
        \\R0 in out 2k
        \\Rx out 0 1
        \\rm1 xa.m 0 3
        \\ra1 in xa.x1.mid 7
        \\ra2 xa.x1.mid xa.m 3.5
        \\ra3 xa.m xa.x2.mid 8
        \\ra4 xa.x2.mid out 4
        \\rm2 xb.m 0 1.5
        \\rb1 out xb.x1.mid 4.5
        \\rb2 xb.x1.mid xb.m 2.25
        \\rb3 xb.m xb.x2.mid 5
        \\rb4 xb.x2.mid 0 2.5
        \\ma1 xa.x1.mid in 0 0 n w=7u l=1u
        \\ma2 xa.x2.mid xa.m 0 0 n w=8u l=1u
        \\mb1 xb.x1.mid out 0 0 n w=9u l=1u m=2
        \\mb2 xb.x2.mid xb.m 0 0 n w=10u l=1u m=2
        \\.op
    );
}

test "a card means the same however it is laid out" {
    // Oracle: the plain writing of the same cards.
    try expectEqualDecks(
        \\layout
        \\.MODEL N NMOS(LEVEL=1,VTO=0.5)
        \\.PARAM A = 3 , B={ A * 2 }
        \\R1 ( In , OUT ) 1K
        \\+ ; nothing
        \\* between
        \\+
        \\C1 out 0 C=2p $ comment
        \\V1 IN GND
        \\+ DC
        \\+ {"b+1"} // more
        \\Vsense OUT probe
        \\Iidle probe 0
        \\M1 out in 0 0 N W = 1u L= 1u
        \\.control
        \\run
        \\.endc
        \\.OP
        \\.END
    ,
        \\plain
        \\.model n nmos level=1 vto=0.5
        \\r1 in out 1k
        \\c1 out 0 2p
        \\v1 in 0 7
        \\vsense out probe 0
        \\iidle probe 0 0
        \\m1 out in 0 0 n w=1u l=1u
        \\.op
    );
}

test "a transistor's bin is chosen by its whole width, by a finger's where the deck says so, and a doubt is told" {
    // Oracle: ngspice 47's `INPgetModBin`: the width over `nf` under `wnflag` 1, the width alone else. Its answers differ here.
    const bins = "t\n.model n.1 nmos level=54 wmin=0.1u wmax=1u lmin=0.01u lmax=1u vth0=0.3\n.model n.2 nmos level=54 wmin=1u wmax=9u lmin=0.01u lmax=1u vth0=0.6\nv1 a 0 1\n";
    for ([_]struct { []const u8, []const u8, bool }{
        .{ "m1 a a 0 0 n w=2u l=0.1u nf=4\n", "n.2", true },
        .{ "m1 a a 0 0 n w=2u l=0.1u nf=4\n.option wnflag=1\n", "n.1", false },
        .{ "m1 a a 0 0 n w=2u l=0.1u nf=4 wnflag=1\n", "n.1", false },
        .{ "m1 a a 0 0 n w=2u l=0.1u nf=4\n.option wnflag=0\n", "n.2", false },
        .{ "m1 a a 0 0 n w=8u l=0.1u nf=4\n", "n.2", false },
        // On the edge of both: the one that begins there.
        .{ "m1 a a 0 0 n w=1u l=0.1u\n", "n.2", false },
        .{ "m1 a a 0 0 n w=4u l=1u nf=4\n.option wnflag=1\n", "n.2", false },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var buffer: [2][512]u8 = undefined;
        var one: Read = undefined;
        try one.init(testing.allocator, try std.fmt.bufPrint(&buffer[0], "{s}{s}.op\n", .{ bins, case[0] }), 1);
        defer one.deinit(testing.allocator);
        try testing.expectEqual(@intFromBool(case[2]), one.notes.rows.items.len);
        // The same transistor on the bin it is due, by the bin's own name.
        const after = std.mem.findScalar(u8, case[0], '\n').?;
        const plain_card = try std.fmt.bufPrint(&buffer[1], "{s}m1 a a 0 0 {s}{s}\n.op\n", .{ bins, case[1], case[0]["m1 a a 0 0 n".len..after] });
        var two: Read = undefined;
        try two.init(testing.allocator, plain_card, 1);
        defer two.deinit(testing.allocator);
        try expectSame(&one.job.built.circuit, &two.job.built.circuit);
    }
}

test "a minus is of the power behind it, in a source that follows the circuit as in a parameter" {
    // Oracle: ngspice 47's operating points of these sources with 0.4 V at `a`, and the same worked by Python.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, f64 }{
        .{ "b1 o 0 v=2*-v(a)**2", -0.32 },       .{ "b1 o 0 v=2*-v(a)^2", -0.32 },           .{ "b1 o 0 v=1+-v(a)**2", 0.84 },
        .{ "b1 o 0 v=1--v(a)**2", 1.16 },        .{ "b1 o 0 v=1/-v(a)**2", -6.25 },          .{ "b1 o 0 v=2**-v(a)**2", 0.8950250709279725 },
        .{ "b1 o 0 v=--v(a)**2", 0.16 },         .{ "b1 o 0 v=-v(a)**2", -0.16 },            .{ "b1 o 0 v=2*-sqrt(v(a))**2", -0.8 },
        .{ "e1 o 0 vol='2*-v(a)**2*3'", -0.96 }, .{ "g1 0 o cur='2*-v(a)**2**2'", -0.0512 }, .{ "b1 0 o i=2*+v(a)**2", 0.32 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const told = try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ "sign\nv1 a 0 0.4\n", case[0], "\nr1 o 0 1\n.op\n" }));
        try testing.expectApproxEqAbs(case[1], try last(told.results[0], "v(o)"), 1e-9);
    }
}

test "the same warning on the same line of two files is said of both, and counted once each" {
    // Oracle: by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    for ([_][2][]const u8{ .{ "a.inc", ".model n1 r rsh=1 zzq=1\n" }, .{ "b.inc", ".model n1b r rsh=2 zzq=1\n" } }) |file| try folder.dir.writeFile(testing.io, .{ .sub_path = file[0], .data = file[1] });
    const at = try arena.allocator().print(".zig-cache/tmp/{s}", .{folder.sub_path});
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    _ = try answerWith(arena.allocator(), &notes, try arena.allocator().print("two\nv1 a 0 1\nr1 a 0 1k n1\nr2 a 0 1k n1b\n.include {s}/a.inc\n.include {s}/b.inc\n.step v1 1 3 1\n.op\n", .{ at, at }));
    try testing.expectEqual(2, notes.rows.items.len);
    try testing.expectEqual(2, notes.warnings);
    try testing.expect(!std.mem.eql(u8, notes.rows.items[0].path, notes.rows.items[1].path));
}

test "a bin's limits that go by a parameter are of each call, however they are written" {
    // Oracle: the same limits in braces, which ngspice 47 has at 16.5 and 57.0 uA; by hand, a length of 1.5 um is in the second
    // bin where the edge is at 1 um and in the first where it is at 2.
    const deck = "bins\nva a 0 1\nvb b 0 1\nx1 a s k={A}\nx2 b s k={B}\n.subckt s d k=1\nm1 d d 0 0 n w=1u l=1.5u\n" ++
        ".model n.1 nmos level=54 vth0=0.3 lmin=0.1u lmax={E} wmin=0.1u wmax=10u\n.model n.2 nmos level=54 vth0=0.6 lmin={E} lmax=9u wmin=0.1u wmax=10u\n.ends\n.op\n";
    for ([_][2][]const u8{ .{ "1", "2" }, .{ "2", "1" } }) |calls| for ([_][]const u8{ "{1u*k}", "1u*k", "'1u*k'" }) |edge| {
        errdefer std.debug.print("k={s} first, edge {s}\n", .{ calls[0], edge });
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var text: []const u8 = deck;
        for ([_][2][]const u8{ .{ "{A}", calls[0] }, .{ "{B}", calls[1] }, .{ "{E}", edge } }) |put| text = try std.mem.replaceOwned(u8, a, text, put[0], put[1]);
        const told = try answer(a, text);
        for ([_][]const u8{ "i(va)", "i(vb)" }, calls) |name, k| {
            const due: f64 = if (k[0] == '1') -1.65066e-5 else -5.70186e-5;
            try testing.expectApproxEqRel(due, try last(told.results[0], name), 1e-3);
        }
    };
}

test "a node called ground is node 0, and it is said once where ngspice has another" {
    // Oracle: by hand, node 0 in each; ngspice 47 has 0.5 V at `b` in the second and a third in the others, for there it is a node of its own.
    for ([_]struct { []const u8, u32 }{
        .{ "r1 a ground 1k\nr2 ground b 1k\n", 4 },
        .{ "x1 a b s\n.subckt s p ground\nr1 p ground 1k\n.ends\n", 5 },
        .{ ".global ground\nr1 a ground 1k\nr2 GROUND b 1k\n", 4 },
        .{ "x1 a b s\n.subckt s p q\nr1 p ground 1k\nr2 ground q 1k\n.ends\n", 6 },
        .{ "r1 a gnd 1k\nr2 0 b 1k\nrground a b2 1k\n", 0 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "word\nv1 a 0 1\nr3 b 0 1k\n", case[0], ".op\n" }));
        try testing.expectEqual(0, try last(told.results[0], "v(b)"));
        for (told.results[0].varnames) |name| try testing.expect(std.mem.find(u8, name, "ground") == null or name[0] != 'v');
        try testing.expectEqual(@intFromBool(case[1] != 0), notes.rows.items.len);
        if (case[1] != 0) try testing.expectEqual(case[1], notes.rows.items[0].line);
    }
}

test "of a value named twice the last counts" {
    // Oracle: ngspice 47, `print v(b)` on each. Its `G` by a formula multiplies the two, alone of all.
    for ([_]struct { []const u8, f64 }{
        .{ "x1 a b s m=2 m=3", 1.5 },                         .{ "x1 a b s m=3 m=2", 4.0 / 3.0 },
        .{ "g1 0 b a 0 1m m=2 m=3", 6 },                      .{ "g1 0 b a 0 1m m=3 m=2", 4 },
        .{ "f1 0 b v2 1 m=2 m=3", 6 },                        .{ "b1 0 b i=1m*v(a) m=3 m=2", 4 },
        .{ "i1 0 b 1m m=2 m=3", 3 },                          .{ "g1 0 b cur='1m*v(a)' m=2 m=3", 12 },
        .{ "r1 a b 1k m=3 m=2", 4.0 / 3.0 },                  .{ "r1 a b 1k tc1=5m dtemp=50 dtemp=0", 1 },
        .{ "r1 a b 1k tc1=5m dtemp=0 dtemp=50", 2.0 / 2.25 }, .{ "r1 a b r=1k r=3k", 0.5 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const told = try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ "twice\nv1 a 0 2\n.subckt s p q\nr1 p q 1k\n.ends\nr0 a c 1k\nv2 c 0 0\nr9 b 0 1k\n", case[0], "\n.op\n" }));
        try testing.expectApproxEqRel(case[1], try last(told.results[0], "v(b)"), 1e-6);
    }
}

test "both coefficients of a tc may be computed" {
    // Oracle: ngspice 47 on the same deck: 0.4866180 V, with the second in braces and without, behind a comma or a blank.
    for ([_][]const u8{ "2u", "{2u}", "'1u*2'", "{k}", ", 2u", ",2u" }) |second| {
        errdefer std.debug.print("{s}\n", .{second});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const told = try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ "tc\n.param k=2u\nv1 a 0 1\nr1 a b 1k tc=1m ", second, "\nr2 b 0 1k\n.temp 77\n.op\n" }));
        try testing.expectApproxEqAbs(0.4866180, try last(told.results[0], "v(b)"), 1e-7);
    }
}

test "ground is ground in a pair of an output, by each of its names" {
    // Oracle: ngspice 47's `.meas` with `v(0,b)` and `v(a,gnd)` in a `par()`; the spectra are those of the node alone.
    const gpa = testing.allocator;
    for ([_][]const u8{ "0", "gnd", "GND", "ground" }) |ground| {
        errdefer std.debug.print("{s}\n", .{ground});
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var notes: frontend.Notes = .init(gpa);
        defer notes.deinit();
        const text = try std.mem.replaceOwned(u8, arena.allocator(), "pair\nv1 a 0 sin(0 1 1meg)\nr1 a b 1k\nr2 b 0 1k\n.tran 5n 2u\n.meas tran m1 max v(a,GG)\n.meas tran m2 max v(GG,b)\n" ++
            ".meas tran m3 max par('v(a,GG)*2')\n.meas tran m4 max par('v(GG,b)*2')\n.meas tran m5 max par('v(b)-v(GG)')\n.meas tran m6 max v(GG)\n.four 1meg v(b,GG)\n.fft v(GG,b) np=64\n", "GG", ground);
        const told = try answerWith(arena.allocator(), &notes, text);
        try testing.expectEqual(0, notes.rows.items.len);
        // The wave, the harmonics and their figures, the spectrum and its figures.
        try testing.expectEqual(5, told.results.len);
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", text);
        defer deck.deinit();
        const cards = try deck.measures(arena.allocator(), &notes, .{});
        const values = try arena.allocator().alloc(f64, cards.len);
        output.measureValues(cards, .tran, told.results[0], values);
        for ([_]f64{ 1, 0.5, 2, 1, 0.5, 0 }, values, cards) |due, value, card| {
            errdefer std.debug.print("{s}\n", .{card.name});
            try testing.expectApproxEqAbs(due, value, 1e-3);
        }
    }
}

test "a minus in a measurement is of the power behind it, as everywhere, and told where ngspice's is not" {
    // Oracle: ngspice 47's `.meas` on each, but for the three with a note, which are by mathematics: there it says 14, 0.5 and 0.015625.
    const gpa = testing.allocator;
    for ([_]struct { []const u8, f64, usize }{
        .{ "param='-2**2'", -4, 0 },              .{ "param='-top**2'", -4, 0 },
        .{ "param='-2**2*3'", -12, 0 },           .{ "param='1+(-2**2)'", -3, 0 },
        .{ "param='1+(-2)**2'", 5, 0 },           .{ "param='10-2**2'", 6, 0 },
        .{ "param='2**-2'", 0.25, 0 },            .{ "param='-top*2'", -4, 0 },
        .{ "param='10+-2**2'", 6, 1 },            .{ "param='2*-top**2'", -8, 1 },
        .{ "param='2**-2**3'", 0.00390625, 1 },   .{ "max par('-v(a)**2')", 0, 0 },
        .{ "max par('10+-2**2')", 6, 0 },         .{ "find par('2*-v(a)**2') at=4n", -8, 0 },
        .{ "find par('10--2**2') at=4n", 14, 0 }, .{ "find par('2**-2**3') at=4n", 0.00390625, 0 },
        // A `param=` takes the power of the size, as a parameter does, and a `par()` as a source does.
        .{ "param='(-2)**3'", 8, 0 },             .{ "param='(-2)**2'", 4, 0 },
        .{ "param='0**0'", 1, 0 },                .{ "param='(-2)**-1'", 0.5, 0 },
        .{ "param='(top-5)**3'", 27, 0 },         .{ "param='(-2)**3**2'", 64, 0 },
        .{ "param='(1-top)**2*3'", 3, 0 },        .{ "param='(0-top)**3+1'", 9, 0 },
        .{ "param='top**3'", 8, 0 },              .{ "find par('(-v(a))**3') at=4n", -8, 0 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var notes: frontend.Notes = .init(gpa);
        defer notes.deinit();
        const deck_text = try std.mem.concat(arena.allocator(), u8, &.{ "signs\nv1 a 0 pulse(0 2 1n 1n 1n 5n 20n)\nr1 a 0 1\n.tran 0.1n 10n\n.meas tran top max v(a)\n.meas tran y ", case[0], "\n" });
        const told = try answerWith(arena.allocator(), &notes, deck_text);
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", deck_text);
        defer deck.deinit();
        const cards = try deck.measures(arena.allocator(), &notes, .{});
        const values = try arena.allocator().alloc(f64, cards.len);
        output.measureValues(cards, .tran, told.results[0], values);
        try testing.expectApproxEqAbs(case[1], values[1], 1e-6);
        try testing.expectEqual(case[2], notes.rows.items.len);
    }
}

test "powers inside each other in a measurement are refused before they fill the memory" {
    // Oracle: by hand: the base of a power is written down twice, so forty of them would be 2^40 numbers.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
    defer pool.deinit(testing.allocator);
    const opens: [40]u8 = @splat('(');
    const closes: [40][6]u8 = @splat("-1)**2".*);
    const text = "deep\nv1 a 0 1\nr1 a 0 1\n.tran 1n 5n\n.meas tran top max v(a)\n.meas tran y param='" ++ opens ++ "top" ++ std.mem.asBytes(&closes) ++ "'\n";
    var deck = try frontend.readText(testing.allocator, testing.io, &pool, &notes, "deck", text);
    defer deck.deinit();
    try testing.expectError(error.Refused, deck.measures(arena.allocator(), &notes, .{}));
    try testing.expectEqual(6, notes.rows.items[0].line);
}

test "the parameters a model does not know are told in one sentence, once of all models that say the same" {
    // Oracle: by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var many: std.ArrayList(u8) = .empty;
    for (0..23) |k| try many.print(a, " odd{d}=1", .{k});
    for ([_]struct { []const u8, []const []const u8 }{
        .{ ".model n nmos vto=1 swsoa=1 vgs_max=2\n.model p pmos vto=-1 swsoa=1 vgs_max=2\n", &.{"mos1 has no parameters 'swsoa', 'vgs_max': left out"} },
        .{ ".model n nmos vto=1 swsoa=1\n.model p pmos vto=-1 swsoa=1 vtoo=2\n", &.{ "mos1 has no parameter 'swsoa': left out", "mos1 has no parameters 'swsoa', 'vtoo': left out" } },
        .{ try a.print(".model n nmos vto=1{s}\n.model p pmos vto=-1\n", .{many.items}), &.{"'odd19' and 3 more: left out"} },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        _ = try answerWith(a, &notes, try a.print("unknown\nv1 a 0 1\nm1 a a 0 0 n\nm2 0 0 a a p\n{s}.op\n", .{case[0]}));
        try testing.expectEqual(case[1].len, notes.rows.items.len);
        for (case[1], notes.rows.items) |due, note| try testing.expect(std.mem.endsWith(u8, note.text, due));
    }
}

test "of several H each has its one current" {
    // Oracle: by hand, volts over ohms; the names are ngspice's, one an element. Equal ones share a batch.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var deck: std.ArrayList(u8) = .empty;
    try deck.appendSlice(arena.allocator(), "many\nv1 a 0 1\nr0 a 0 1k\n");
    for (1..6) |k| try deck.print(arena.allocator(), "h{d} b{d} 0 {s}\nr{d} b{d} 0 1k\n", .{ k, k, ([_][]const u8{ "v1 1k", "v1 1k", "v1 3k", "poly(1) v1 0 2k", "poly(1) v1 0 2k" })[k - 1], k, k });
    try deck.appendSlice(arena.allocator(), ".op\n");
    const told = (try answer(arena.allocator(), deck.items)).results[0];
    var currents: usize = 0;
    for (told.varnames, told.data) |name, amperes| if (std.mem.startsWith(u8, name, "i(h")) {
        const volts = ([_]f64{ -1, -1, -3, -2, -2 })[currents];
        currents += 1;
        try testing.expectEqualStrings(try arena.allocator().print("i(h{d})", .{currents}), name);
        try testing.expectApproxEqRel(-volts / 1e3, amperes, 1e-9);
    };
    try testing.expectEqual(5, currents);
}

test "what is saved stands in the order it is asked for, each once" {
    // Oracle: by hand, the order of the cards; the values are those of the whole table. h1 and h2 share a batch.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const deck = "saved\nv1 a 0 1\nr0 a 0 1k\nh1 b1 0 v1 1k\nr1 b1 0 1k\nh2 b2 0 v1 1k\nr2 b2 0 3k\nh3 b3 0 v1 3k\nr3 b3 0 1k\nd1 a c1 d\nr4 c1 0 1k\nx1 a s\n" ++
        ".subckt s p\nd1 p q d\nr5 q 0 2k\n.ends\n.model d d\n.op\n";
    const whole = (try answer(a, deck)).results[0];
    const told = (try answer(a, deck ++ ".save i(h2) @d.x1.d1[vd] v(b3)\n.save v(a) i(h2) @d1[vd]\n.save v(b3,b1) i(h1) @x1.d1[vd] @d1[vd] v(nobody)\n")).results[0];
    const due = [_][]const u8{ "i(h2)", "@d.x1.d1[vd]", "v(b3)", "v(a)", "@d1[vd]", "v(b1)", "i(h1)", "@x1.d1[vd]" };
    try testing.expectEqual(due.len, told.varnames.len);
    for (due, told.varnames) |name, column| try testing.expectEqualStrings(name, column);
    for (told.varnames, told.data) |name, value| {
        // A diode's volts are what its anode, at 1 V, has over its cathode.
        const is_inside = name[0] == '@';
        const node = if (!is_inside) name else if (std.mem.eql(u8, name, "@d1[vd]")) "v(c1)" else "v(x1.q)";
        const at = for (whole.varnames, 0..) |other, at| {
            if (std.mem.eql(u8, other, node)) break at;
        } else return error.NoColumn;
        try testing.expectApproxEqAbs(if (is_inside) 1 - whole.data[at] else whole.data[at], value, 1e-12);
    }
}

test "of a wrong output the refusal says what is wrong with it, as it is written" {
    // Oracle: by hand.
    for ([_][2][]const u8{
        .{ ".tf w(b) v1", "'w(b)' is no output: one is" },
        .{ ".tf b v1", "'b' is no output: one is" },
        .{ ".tf v(b v1", "'v(b' lacks its ')'" },
        .{ ".tf v(b,a v1", "'v(b,a' lacks its ')'" },
        .{ ".tf v(b,) v1", "'v(b,)' is no output: one is" },
        .{ ".tf v() v1", "'v()' is no output: one is" },
        .{ ".tf", "an output is missing here: 'v(node)'" },
        .{ ".tran 1n 9n\n.meas tran x max par('abs(v(b)-v(a))')", "'abs(v(b)-v(a))' is no output: one is" },
        .{ ".tf {v(b)} v1", "'{v(b)}' is no output: one is" },
        .{ ".tf v((b)) v1", "'v((b))' is no output: one is" },
        .{ ".tf v(b a) v1", "'v(b a)' is no output: one is" },
        .{ ".op\n.save v()", "a name to save is missing" },
        .{ ".pz nearest=0", "'nearest' is a whole number from one on" },
        .{ ".pz a 0 b 0 vol pz nearest=1.5", "'nearest' is a whole number from one on" },
        .{ ".pz v(b) v1 40", "behind what a '.pz' asks for stands 'nearest=' and a number" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, answerWith(arena.allocator(), &notes, try arena.allocator().print("wrong\nv1 a 0 1\nr1 a b 1k\nr2 b 0 1k\n{s}\n", .{case[0]})));
        try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, case[1]));
    }
}

test "beside a .save a .probe keeps its names too, and a .print whose outputs are not kept is told" {
    // Oracle: the variables of ngspice 47's raw file on these decks; what is said, by hand.
    const deck = "kept\nv1 a 0 sin(0 1 1meg)\nr1 a b 1k\nr3 b 0 1k\nh1 c 0 v1 10\nr2 c 0 1k\n{s}.tran 10n 100n\n";
    for ([_]struct { []const u8, []const []const u8, ?[]const u8 }{
        .{ ".save v(b)\n.probe v(c)\n", &.{ "time", "v(b)", "v(c)" }, null },
        .{ ".probe v(c) i(v1)\n.save v(b)\n", &.{ "time", "v(c)", "i(v1)", "v(b)" }, null },
        .{ ".save v(b)\n.probe tran v(c,b)\n", &.{ "time", "v(b)", "v(c)" }, null },
        .{ ".probe v(c)\n", &.{ "time", "v(a)", "v(b)", "v(c)", "i(v1)", "i(h1)" }, null },
        .{ ".save v(b)\n.probe v(nobody)\n", &.{ "time", "v(b)" }, "nothing called 'v(nobody)' to save" },
        .{ ".save v(b)\n.probe i(r1)\n", &.{ "time", "v(b)" }, "no current is called 'i(r1)' here" },
        .{ ".probe i(r1)\n", &.{ "time", "v(a)", "v(b)", "v(c)", "i(v1)", "i(h1)" }, "no current is called 'i(r1)' here" },
        .{ ".probe v(nobody)\n", &.{ "time", "v(a)", "v(b)", "v(c)", "i(v1)", "i(h1)" }, "nothing called 'v(nobody)' to save" },
        .{ ".probe\n", &.{ "time", "v(a)", "v(b)", "v(c)", "i(v1)", "i(h1)" }, "a .probe that names nothing is not read" },
        .{ ".save v(b)\n.probe tran gain=par('v(b)/v(a)')\n", &.{ "time", "v(b)" }, "'gain=par('v(b)/v(a)')' on a .probe is not read: it names" },
        .{ ".probe tran par('v(a) - v(b)')\n", &.{ "time", "v(a)", "v(b)", "v(c)", "i(v1)", "i(h1)" }, "'par('v(a) - v(b)')' on a .probe is not read: it names" },
        .{ ".save v(b)\n.probe v(x1.*)\n", &.{ "time", "v(b)" }, "nothing called 'v(x1.*)' to save" },
        .{ ".save v(b)\n.probe v(alias(*))\n", &.{ "time", "v(b)" }, "'v(alias(*))' on a .probe is not read: it names" },
        .{ ".save v(b)\n.probe v(a)-v(c)\n", &.{ "time", "v(b)" }, "'v(a)-v(c)' on a .probe is not read: it names" },
        .{ ".save v(b)\n.probe tran v(c),v(a) vm(b)\n", &.{ "time", "v(b)", "v(c)", "v(a)" }, null },
        .{ ".save v(b)\n.probe alli\n", &.{ "time", "v(b)" }, "'alli' on a .probe is not read" },
        .{ ".save v(b)\n.print tran v(b) v(c) v(a)\n", &.{ "time", "v(b)" }, "'v(c)' of this card is not in the file" },
        .{ ".save v(b)\n.plot tran par('2*V(b)+i(v1)')\n", &.{ "time", "v(b)" }, "'i(v1)' of this card is not in the file" },
        .{ ".save v(b)\n.print tran v(b) v(0)\n", &.{ "time", "v(b)" }, null },
        .{ ".save all\n.print tran v(c)\n", &.{ "time", "v(a)", "v(b)", "v(c)", "i(v1)", "i(h1)" }, null },
        .{ ".print tran v(c)\n", &.{ "time", "v(a)", "v(b)", "v(c)", "i(v1)", "i(h1)" }, null },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = (try answerWith(arena.allocator(), &notes, try std.mem.replaceOwned(u8, arena.allocator(), deck, "{s}", case[0]))).results[0];
        try testing.expectEqual(case[1].len, told.varnames.len);
        for (case[1], told.varnames) |due, name| try testing.expectEqualStrings(due, name);
        try testing.expectEqual(@intFromBool(case[2] != null), notes.rows.items.len);
        if (case[2]) |due| try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, due));
    }
}

test "a formula that is infinite at 0 V, where Newton begins, has its answer; one that is infinite where it ends has none" {
    // Oracle: the closed form, by hand: 1/(1 + e^u) is 0.5 at u = 0, 0 and 1 far from it, with a slope of -k/4 at u = 0; 1/cosh is even.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]struct { []const u8, f64, f64, f64 }{
        .{ "v=1/(1+exp(1000*(2-v(g))))", 2, 0.5, 250 },
        .{ "v=1/(1+exp(1000*(2-v(g))))", 3, 1, 0 },
        .{ "v=1/(1+exp(1e6*(2-v(g))))", 1, 0, 0 },
        .{ "v=1/(1+10**(1000*(2-v(g))))", 2, 0.5, 575.6462732485114 },
        .{ "v=1/cosh(1000*(v(g)-2))", 2, 1, 0 },
        .{ "v=1/sinh(1000*(2-v(g))+1)", 2, 0.8509181282393216, 1117.2855274492742 },
        .{ "i=-1e-3/(1+exp(1000*(2-v(g))))", 2, 0.5, 250 },
    }) |case| for ([_][]const u8{ ".op", ".ac lin 1 1 1" }, [_]f64{ case[2], case[3] }) |card, due| {
        errdefer std.debug.print("{s} at {d}, {s}\n", .{ case[0], case[1], card });
        const told = (try answer(a, try a.print("steep\nvg g 0 {d} ac 1\nb1 o 0 {s}\nr1 o 0 1k\n{s}\n", .{ case[1], case[0], card }))).results[0];
        const column = for (told.varnames, 0..) |name, at| {
            if (std.mem.eql(u8, name, "v(o)")) break at;
        } else return error.NoColumn;
        try testing.expectApproxEqAbs(due, told.data[if (told.is_complex) 2 * column else column], 1e-6 + 1e-6 * @abs(due));
    };
    // e^1000 is no double, and ln of it here none: said, and not held at a number as ngspice's 227.96.
    for ([_][]const u8{ "exp(1000*(v(g)-1))", "ln(1+exp(1000*(v(g)-1)))" }) |formula| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer std.debug.print("{s}\n", .{formula});
        const told = answerWith(a, &notes, try a.print("endless\nvg g 0 2\nb1 o 0 v={s}\nr1 o 0 1k\n.op\n", .{formula}));
        if (told) |plots| try testing.expect(plots.statuses[0] != .complete) else |_| {}
    }
}

test "a sum without braces among the coefficients of a poly is told, and nothing else there is" {
    // Oracle: ngspice 45 on `poly(1) (a,0) 1+2 3` at 2 V: 7, of 1 and 3; worked out it is 9. A number, its sign and its unit are plain.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, u32, f64 }{
        .{ "1+2 3", 1, 9 },          .{ "{1+2} 3", 0, 9 },    .{ "1 +3", 0, 7 },
        .{ "-1 -3", 0, -7 },         .{ "1e+0, 3e-0", 0, 7 }, .{ "1V 3Volt", 0, 7 },
        .{ "'1+2' 3*1 4/2", 1, 17 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answerWith(arena.allocator(), &notes, try arena.allocator().print("sum\nva a 0 2\nrl y 0 1k\ne1 y 0 poly(1) (a,0) {s}\n.op\n", .{case[0]}));
        try testing.expectApproxEqRel(case[2], try last(told.results[0], "v(y)"), 1e-9);
        try testing.expectEqual(case[1], notes.warnings);
    }
}

test "a minus between an operator and a power is told where ngspice reads it otherwise, and only there" {
    // Oracle: the value by mathematics, the minus being of the power behind it; ngspice 47 on each deck: another number on those with a
    // line here (5 for the first), the same on the others. Neither kit has such a formula.
    for ([_]struct { []const u8, f64, u32 }{
        .{ ".param x=1+-2**2\nv1 a 0 {x}\n", -3, 3 },
        .{ "v1 a 0 {1+-q**2}\n", -3, 3 },
        .{ "v1 a 0 {2*-2^2}\n", -8, 3 },
        .{ "v1 a 0 {1?-2**2:3}\n", -4, 3 },
        .{ "v1 a 0 {0?1:-q**2}\n", -4, 3 },
        .{ "v1 a 0 {2**-2**3}\n", 0.00390625, 3 },
        .{ "i1 0 a 1\nr2 a 0 r='10+-2**2'\n", 6, 4 },
        .{ ".func f(x)={10+-x**2}\nv1 a 0 {f(2)}\n", 6, 3 },
        .{ "x1 a s w='10+-2**2'\n.subckt s p w=1\nv1 p 0 {w}\n.ends\n", 6, 3 },
        .{ ".if (1+-2**2>0)\nv1 a 0 1\n.else\nv1 a 0 2\n.endif\n", 2, 3 },
        // Said once a deck, of the first.
        .{ ".param x=1+-2**2 y=1+-3**2\nv1 a 0 {x+y}\nv2 b 0 {1--2**2}\nr2 b 0 1\n", -11, 3 },
        .{ "v1 a 0 {-2**2}\n", -4, 0 },
        .{ "v1 a 0 {1+(-2**2)}\n", -3, 0 },
        .{ "v1 a 0 {1+(-2)**2}\n", 5, 0 },
        .{ "v1 a 0 {max(-2**2,2*-3)}\n", -4, 0 },
        .{ "v1 a 0 {2**-1}\n", 0.5, 0 },
        // The sign behind a '?' opens nothing: it is the number's, as behind any operator.
        .{ "v1 a 0 {1?-7\\2:3}\n", 3, 0 },
        .{ "b1 a 0 v=1+-2**2\n", -3, 0 },
        .{ "e1 a 0 vol='1+-q**2'\n", -3, 0 },
        .{ ".func f(x)={10+-x**2}\nv2 b 0 2\nb1 a 0 v=f(v(b))\n", 6, 0 },
        .{ "i1 0 a 1\nr2 a 0 r='10+-2**2+0*v(a)'\n", 6, 0 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const deck = try std.mem.concat(arena.allocator(), u8, &.{ "signs\n.param q=2\n", case[0], ".op\n" });
        const told = try answerWith(arena.allocator(), &notes, deck);
        try testing.expectApproxEqAbs(case[1], try last(told.results[0], "v(a)"), 1e-9);
        try testing.expectEqual(@intFromBool(case[2] != 0), notes.rows.items.len);
        if (case[2] != 0) try testing.expectEqual(case[2], notes.rows.items[0].line);
    }
}

test "a power of a negative number keeps its sign in a formula of the circuit, and loses it in a parameter" {
    // Oracle: ngspice 47's operating points of these decks, one volt at `c`. Its sources and its parameters are two
    // programs; an R belongs to the first where its formula asks for a voltage, if only times zero.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, f64 }{
        .{ "b1 o 0 v='pwr(-2,3)*v(c)'", -8 },                    .{ "b1 o 0 v={pwr(-2,3)}*v(c)", -8 },
        .{ "b1 o 0 v=pwr(-2,3)", -8 },                           .{ "b1 o 0 v=(-2)**3", -8 },
        .{ "b1 o 0 v={(-2)^3}", -8 },                            .{ "b1 o 0 v=(-2)**-3*v(c)", -0.125 },
        .{ "b1 o 0 v=(-2)**2.5*v(c)", 0 },                       .{ "b1 o 0 v=pow(-2,2.5)", 0 },
        .{ "b1 o 0 v=pwr(-2,0.5)*v(c)", -1.4142135623730951 },   .{ "b1 o 0 v=0**0+pow(0,0)+pwr(0,0)", 2 },
        .{ "e1 o 0 value={pwr(-2,3)*v(c)}", -8 },                .{ "g1 0 o cur='pwr(-2,3)'", -8 },
        .{ ".func f(x) {pwr(x,3)}\nb1 o 0 v={f(-2)}*v(c)", -8 }, .{ ".param q=-2\nb1 o 0 v='q**3*v(c)'", -8 },
        .{ ".param x={pwr(-2,3)}\nb1 o 0 v='x*v(c)'", 8 },       .{ ".param x={(-2)**3}\nb1 o 0 v='x*v(c)'", 8 },
        .{ "v2 o 0 {pwr(-2,3)}", 8 },                            .{ "i2 0 o 1\nr3 o p r='20+(0-2)**3+0*v(c)-1'\nr4 p 0 0", 11.0 / 12.0 },
        .{ "i2 0 o 12\nr3 o 0 r='pwr(-2,3)+9+0*v(c)'", 6 },      .{ "i2 0 o 18\nr3 o 0 r='pwr(-2,3)+9'", 17 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const told = try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ "sign\nv1 c 0 1\nr1 c 0 1\n", case[0], "\nr2 o 0 1\n.op\n" }));
        try testing.expectApproxEqAbs(case[1], try last(told.results[0], "v(o)"), 1e-6);
    }
}

test "a size on the edge of bins is of the one that begins there, whatever the order of the cards" {
    // Oracle: ngspice 47 with `ngbehavior=hsa`, bins inside a subcircuit in both orders, 0.4196 mA each time, the second's
    // (`subckt.c`: `l >= lmin && l < lmax`); on the outer edges the only bin there is.
    const short = ".model n.1 nmos level=54 version=4.5 vth0=0.3 lmin=0.5u lmax=1u wmin=1u wmax=5u\n.model n.3 nmos level=54 version=4.5 vth0=0.4 lmin=0.5u lmax=1u wmin=5u wmax=10u\n";
    const long = ".model n.2 nmos level=54 version=4.5 vth0=0.5 lmin=1u lmax=2u wmin=1u wmax=5u\n.model n.4 nmos level=54 version=4.5 vth0=0.6 lmin=1u lmax=2u wmin=5u wmax=10u\n";
    for ([_][2][]const u8{ .{ short, long }, .{ long, short } }) |order| {
        for ([_]struct { []const u8, []const u8 }{ .{ "w=2u l=1u", "n.2" }, .{ "w=5u l=0.7u", "n.3" }, .{ "w=5u l=1u", "n.4" }, .{ "w=1u l=0.5u", "n.1" }, .{ "w=10u l=2u", "n.4" }, .{ "w=10u l=1u", "n.4" } }) |case| {
            errdefer std.debug.print("{s}{s}{s}\n", .{ order[0], order[1], case[0] });
            var decks: [2]Read = undefined;
            for ([_][]const u8{ "n", case[1] }, 0..) |name, at| {
                const text = try testing.allocator.print("t\n{s}{s}v1 a 0 1\nm1 a a 0 0 {s} {s}\n.op\n", .{ order[0], order[1], name, case[0] });
                defer testing.allocator.free(text);
                decks[at].init(testing.allocator, text, 1) catch |failure| {
                    if (at == 1) decks[0].deinit(testing.allocator);
                    return failure;
                };
            }
            defer for (&decks) |*deck| deck.deinit(testing.allocator);
            try expectSame(&decks[0].job.built.circuit, &decks[1].job.built.circuit);
        }
    }
}

test "a resistor and a capacitor given by their size have ngspice's value, and their models no word unheard" {
    // Oracle: ngspice 47's `print @r1[resistance] @r2[resistance] @c1[capacitance] @c2[capacitance]` on this deck: the
    // scale is for the element's own size, not for what its model narrows it by or gives where it has none.
    const deck =
        \\sizes
        \\.option scale=1e-6
        \\.model mr r rsh=100 narrow=0.05u short=0.1u tc1=1m tref=30
        \\.model mc c cj=1m cjsw=1n narrow=0.05u short=0.1u
        \\.model md c cj=1m defw=2u
        \\v1 a 0 1
        \\r1 a b mr l=10 w=1
        \\r2 b 0 mr l=10
        \\c1 b 0 mc l=10 w=5
        \\c2 b 0 md l=1000
        \\.op
    ;
    var read: Read = undefined;
    try read.init(testing.allocator, deck, 1);
    defer read.deinit(testing.allocator);
    const circuit = &read.job.built.circuit;
    for ([_]f64{ 1.088888888889e3, 9.898989898990e1 }, circuit.resistors.siemens) |ohms, siemens| try testing.expectApproxEqRel(ohms, 1 / siemens, 1e-11);
    for ([_]f64{ 7.8705e-14, 2e-12 }, circuit.grounded_capacitors.farads) |wanted, farads| try testing.expectApproxEqRel(wanted, farads, 1e-11);
    try testing.expectEqual(@as(usize, 1), read.notes.rows.items.len);
    try testing.expectEqualStrings("a model of type r has no parameter 'tref': left out", read.notes.rows.items[0].text);
}

// Oracle: ngspice 47 and its head on these two decks. A diode's breakdown voltage is solved to the run's own `reltol` (`diotemp.c`).
test "a model that solves for a value of its own does so to the deck's tolerance" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ "1e-3", "1e-9" }, [_]f64{ 3.167691587702e-10, 3.138260764317e-10 }) |reltol, amperes| {
        const deck = try std.fmt.allocPrint(arena.allocator(), "breakdown\n.model z d is=1e-12 bv=5 ibv=1.97e-10\nv1 a 0 -5.1\nd1 a 0 z\n.options reltol={s} gmin=1e-18 abstol=1e-20\n.op\n", .{reltol});
        const told = try answer(arena.allocator(), deck);
        try testing.expectApproxEqRel(amperes, try last(told.results[0], "i(v1)"), 1e-9);
    }
}

/// The resolvent cubic of level 2's saturation voltage and its closed form as `mos2load.c` has them, its angle by `atan` and `cos`: of a
/// card at its reference temperature with VTO of 0 and PHI of 0.7.
const Quartic = struct {
    coefficients: [4]f64,
    /// Over the bulk, in volts.
    phi: f64,
    /// Grove's and Frohman's voltage, which stays where none of the four factors holds a root.
    unlimited: f64,
    qs: f64,
    qp: f64,

    /// `bound`: how far the two forms may be from each other, in volts.
    const Card = struct { gamma: f64, bulk: f64, vmax: f64, bound: f64 = 1e-12 };

    fn at(card: Card, gate: f64) Quartic {
        const phi = 0.7 - card.bulk;
        const limit = card.vmax * 1e-6 / 0.06;
        const v1 = gate + card.gamma * @sqrt(@as(f64, 0.7)) + phi;
        const a, const b, const c = .{ card.gamma / 0.75, -2 * (v1 + limit), -2 * card.gamma * limit };
        const d = 2 * v1 * (phi + limit) - phi * phi - 4.0 / 3.0 * card.gamma * phi * @sqrt(phi);
        const r = -b * b / 3 + a * c - 4 * d;
        const s = -2 * b * b * b / 27 + b * (a * c - 4 * d) / 3 - d * (a * a - 4 * b) - c * c;
        return .{ .coefficients = .{ a, b, c, d }, .phi = phi, .unlimited = v1 - phi + card.gamma * card.gamma * (1 - @sqrt(1 + 4 * v1 / (card.gamma * card.gamma))) / 2, .qs = s, .qp = s * s / 4 + r * r * r / 27 };
    }

    /// The cosine of the angle.
    fn cosine(self: Quartic) f64 {
        return 0.5 * @abs(self.qs) / @sqrt(self.qs * self.qs / 4 - self.qp);
    }

    fn saturation(self: Quartic) f64 {
        const a, const b, const c, const d = self.coefficients;
        // Without a body effect it is a quadratic in the square, whose least root needs no cubic.
        if (a == 0) return -b / 2 - @sqrt(b * b / 4 - d) - self.phi;
        const angle = if (self.qs != 0) std.math.atan(-2 * @sqrt(-self.qp) / self.qs) else std.math.pi / 2.0;
        const y = b / 3 + 2 * std.math.cbrt(@sqrt(self.qs * self.qs / 4 - self.qp)) * @cos(angle / 3);
        const a3 = @sqrt(@max(a * a / 4 - b + y, 0));
        const b3 = @sqrt(@max(y * y / 4 - d, 0));
        var least: f64 = std.math.inf(f64);
        for ([_]f64{ 1, -1, 1, -1 }, [_]f64{ 1, 1, -1, -1 }) |one, other| {
            const half = (a / 2 + one * a3) / 2;
            const under = half * half - y / 2 - other * b3;
            if (under < 0) continue;
            for ([_]f64{ -half + @sqrt(under), -half - @sqrt(under) }) |x| {
                if (x > 0 and @abs((((x + a) * x + b) * x + c) * x + d) <= 1e-6) least = @min(least, x);
            }
        }
        return if (std.math.isInf(least)) self.unlimited else least * least - self.phi;
    }
};

test "level 2's saturation voltage under VMAX is its closed form's from one end of the angle to the other" {
    // Oracle: `Quartic`, ngspice's formula with the `atan` and the cosine that the model takes by three Newton steps on 4 t^3 - 3 t = c.
    // From 1 uV over the threshold to 100 V, two ordinary cards and the two ends of c: 0, where `qs` changes its sign, in steps of 1 nV,
    // and 1, which no card reaches over its threshold: there `qp` is under 0 at every gamma from 0.01 to 5, 0.1 to 30 V over the bulk and
    // limit from 0.1 mV to 10 kV (a scan of 700,000 points), and under it the voltage is cut at 0.
    // Near 1 two roots of the quartic all but meet, and each form is up to 1.4e-7 V from the true one, taken to sixty digits; elsewhere 1.5e-13.
    // The last two cards have no body effect: there `a3` is the root of a rounding, and ngspice takes the quartic's root at one gate, no limit
    // at the next and NaN at a third (docs/DECISIONS.md M13). The quartic is a quadratic then.
    if (!@hasField(@import("device").Kind, "mos2")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const turning: Quartic.Card = .{ .gamma = 5, .bulk = 0, .vmax = 600 };
    var low: f64 = 9;
    var high: f64 = 12;
    try testing.expect(Quartic.at(turning, low).qs * Quartic.at(turning, high).qs < 0);
    for (0..60) |_| {
        const middle = 0.5 * (low + high);
        if (Quartic.at(turning, low).qs * Quartic.at(turning, middle).qs > 0) low = middle else high = middle;
    }
    var least: f64 = 1;
    var most: f64 = 0;
    var apart: f64 = 0;
    var rootless: u32 = 0;
    errdefer std.debug.print("the cosine from {e} to 1 - {e}, the voltage at most {e} of its bound off, {d} points without a root\n", .{ least, 1 - most, apart, rootless });
    for ([_]Quartic.Card{ .{ .gamma = 0.64, .bulk = 0, .vmax = 5e4 }, .{ .gamma = 1.5, .bulk = -2, .vmax = 2e4 }, turning, .{ .gamma = 0.01, .bulk = -4.3, .vmax = 6, .bound = 3e-7 }, .{ .gamma = 0, .bulk = 0, .vmax = 1.8e6, .bound = 1e-10 }, .{ .gamma = 0, .bulk = 0, .vmax = 5e4 } }) |card| {
        const threshold = card.gamma * (@sqrt(0.7 - card.bulk) - @sqrt(@as(f64, 0.7)));
        for (0..9) |decade| {
            const over = std.math.pow(f64, 10, @as(f64, @floatFromInt(decade)) - 6);
            const fine = decade == 8;
            if (fine and card.gamma != turning.gamma) continue;
            const first, const step = if (fine) .{ low - 2e-8, 1e-9 } else .{ threshold + over, over / 4 };
            const deck = try std.fmt.allocPrint(arena.allocator(), "corner\n.model m nmos level=2 vto=0 gamma={d} phi=0.7 tox=1e-7 u0=600 vmax={d}\nvd d 0 12\nvg g 0 1\nvb b 0 {d}\nm1 d g 0 b m w=1e-5 l=1e-6\n.save v(g) @m1[vdsat]\n.dc vg {d:.17} {d:.17} {d:.17}\n", .{ card.gamma, card.vmax, card.bulk, first, first + 40 * step, step });
            const told = (try answer(arena.allocator(), deck)).results[0];
            const width = told.varnames.len;
            try testing.expect(told.npoints >= 40 and width == 3);
            for (0..told.npoints) |point| {
                const gate = told.data[point * width + 1];
                const here: Quartic = .at(card, gate);
                try testing.expect(card.gamma == 0 or here.qp < 0);
                if (card.gamma > 0) {
                    least = @min(least, here.cosine());
                    most = @max(most, here.cosine());
                    rootless += @intFromBool(here.saturation() == here.unlimited);
                }
                apart = @max(apart, @abs(here.saturation() - told.data[point * width + 2]) / card.bound);
            }
        }
    }
    try testing.expect(least < 1e-8 and most > 1 - 1e-9);
    try testing.expect(apart < 1);
}

test "level 2's saturation voltage without a body effect is what it goes to as GAMMA falls" {
    // Oracle: ngspice 47 at GAMMA of 1e-3, 1e-4 and 1e-5, where its closed form has every digit but eight of sixteen; and that the distance from
    // them to GAMMA 0 falls as GAMMA does, a tenth for a tenth, which a merely smooth choice would not do.
    if (!@hasField(@import("device").Kind, "mos2")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const theirs = [3][3]f64{
        .{ 3.61379273420879e-01, 6.66592789235070e-01, 7.75713064767295e-01 },
        .{ 3.61495139820618e-01, 6.66659278789896e-01, 7.75736752822074e-01 },
        .{ 3.61506729682048e-01, 6.66665928306092e-01, 7.75739121712500e-01 },
    };
    for ([_][]const u8{ "0.5", "2", "6" }, 0..) |gate, at| {
        const deck = try std.mem.concat(arena.allocator(), u8, &.{
            "falling\n.param l=1u\n",
            ".model a nmos level=2 vto=0 nfs=1e10 phi=0.7 u0=600 tox=1e-7 vmax=5e4 gamma=1e-3\n.model b nmos level=2 vto=0 nfs=1e10 phi=0.7 u0=600 tox=1e-7 vmax=5e4 gamma=1e-4\n",
            ".model c nmos level=2 vto=0 nfs=1e10 phi=0.7 u0=600 tox=1e-7 vmax=5e4 gamma=1e-5\n.model n nmos level=2 vto=0 nfs=1e10 phi=0.7 u0=600 tox=1e-7 vmax=5e4\n",
            "vd d 0 12\nvg g 0 ",
            gate,
            "\nm1 d g 0 0 a w=1e-5 l=l\nm2 d g 0 0 b w=1e-5 l=l\nm3 d g 0 0 c w=1e-5 l=l\nm4 d g 0 0 n w=1e-5 l=l\n.save @m1[vdsat] @m2[vdsat] @m3[vdsat] @m4[vdsat]\n.op\n",
        });
        const told = (try answer(arena.allocator(), deck)).results[0];
        const without = try last(told, "@m4[vdsat]");
        var before: f64 = 0;
        for (theirs, [_][]const u8{ "@m1[vdsat]", "@m2[vdsat]", "@m3[vdsat]" }, 0..) |row, name, step| {
            errdefer std.debug.print("gate {s} V, {s}: {e}, ngspice {e}, without {e}\n", .{ gate, name, last(told, name) catch 0, row[at], without });
            try testing.expectApproxEqAbs(row[at], try last(told, name), 2e-8);
            const distance = @abs(row[at] - without);
            if (step > 0) try testing.expectApproxEqRel(0.1, distance / before, 0.02);
            before = distance;
        }
        try testing.expect(before < 3e-6 and before > 0);
    }
}

// Oracle: `mos2load.c` of ngspice 47: the saturation voltage under VMAX is under 0 where the gate is under the threshold and no NFS is given, and nowhere else.
test "a level 2 card whose transistors ngspice lets conduct under their threshold is named, once" {
    if (!@hasField(@import("device").Kind, "mos2")) return error.SkipZigTest;
    const deck =
        \\level 2
        \\.model bare nmos level=2 vto=1 vmax=1e5 gamma=0.5
        \\.model states nmos level=2 vto=1 vmax=1e5 nfs=1e11 gamma=0.5
        \\.model slow nmos level=2 vto=1
        \\v1 a 0 0.6
        \\m1 a a 0 0 bare
        \\m2 a a 0 0 bare w=2e-5
        \\m3 a a 0 0 states
        \\m4 a a 0 0 slow
        \\.op
        \\
    ;
    var read: Read = undefined;
    try read.init(testing.allocator, deck, 1);
    defer read.deinit(testing.allocator);
    try testing.expectEqual(@as(usize, 1), read.notes.rows.items.len);
    try testing.expectEqual(@as(u32, 2), read.notes.rows.items[0].line);
    try testing.expect(std.mem.find(u8, read.notes.rows.items[0].text, "under its threshold") != null);
}

// Oracle: the source of ngspice 47 beside its head (`dioload.c`, `diotemp.c`, `diosetup.c`), where the two draw another current: once a model, and nothing of a
// diode where they agree. And the manual, 7.2.2: `AREAeff = AREA m`, so two side by side carry twice one's current, at level 3 with sides too, where 47 has four times; gmin's 0.6 pA once (`dioload.c:578`).
// Oracle: `Quartic` above: with VMAX and no body effect ngspice's saturation voltage hangs on a rounding, with GAMMA or NSUB it does not.
test "a level 2 card with VMAX and no body effect is named" {
    if (!@hasField(@import("device").Kind, "mos2")) return error.SkipZigTest;
    inline for ([_]struct { []const u8, bool }{ .{ "", true }, .{ "gamma=0 nsub=1e15", true }, .{ "nsub=1e15", false }, .{ "gamma=0.4", false } }) |card| {
        var read: Read = undefined;
        try read.init(testing.allocator, "level 2\n.model m nmos level=2 vmax=1e5 nfs=1e11 " ++ card[0] ++ "\nv1 a 0 2\nm1 a a 0 0 m\n.op\n", 1);
        defer read.deinit(testing.allocator);
        errdefer std.debug.print("card '{s}'\n", .{card[0]});
        try testing.expectEqual(@as(usize, @intFromBool(card[1])), read.notes.rows.items.len);
        if (card[1]) try testing.expect(std.mem.find(u8, read.notes.rows.items[0].text, "no body effect") != null);
    }
}

test "a diode that release 47 of ngspice treats otherwise than its own later source is named" {
    const deck =
        \\diodes
        \\.model plain d is=1e-14 bv=5
        \\.model leaky d is=1e-14 isr=1e-11
        \\.model breaks d is=1e-14 bv=5
        \\.model sides d is=1e-14 level=3 bv=5
        \\v1 a 0 0.6
        \\v2 b 0 0.6
        \\v3 c 0 0.6
        \\d1 a 0 plain
        \\d2 a 0 leaky
        \\d3 a 0 breaks area=2
        \\d4 a 0 breaks area=3
        \\d5 b 0 sides w=1 l=1
        \\d6 c 0 sides w=1 l=1 m=2
        \\.op
        \\
    ;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try answerWith(arena.allocator(), &notes, deck);
    for ([_]struct { u32, []const u8 }{ .{ 3, "(isr)" }, .{ 4, "(ibv)" }, .{ 5, "'m' twice" } }, notes.rows.items) |wanted, note| {
        try testing.expectEqual(wanted[0], note.line);
        try testing.expect(std.mem.find(u8, note.text, wanted[1]) != null);
    }
    try testing.expectApproxEqRel(2 * try last(told.results[0], "i(v2)") + 0.6e-12, try last(told.results[0], "i(v3)"), 1e-9);
}

test "a diode without a saturation current has ngspice's least" {
    // Oracle: ngspice 47 on this deck (`diosetup.c`: whatever is below 1e-28 A is that).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "least\ni1 0 a 1m\nd1 a 0 none\ni2 0 b 1m\nd2 b 0 less area=2\n.model none d is=0\n.model less d is=1e-30\n.op\n");
    try testing.expectApproxEqRel(1.488904446013, try last(told.results[0], "v(a)"), 1e-6);
    try testing.expectApproxEqRel(1.470976251714, try last(told.results[0], "v(b)"), 1e-6);
}

test "a parameter's value is all that stands behind it, and on a card of several what stands before a blank" {
    // Oracle: ngspice 47 on these cards; where it stops with an error, an `x = {..} + ..` alone on its card without a
    // draw in it, the sum. SkyWater's kit writes its process so, `x = {1.0+0} + switch*agauss(..)`, and one threshold the other way.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Case = struct { []const u8, f64, bool };
    for ([_]Case{
        .{ "a={2} b=3", 2, false },
        .{ "a=2 + 5", 7, false },
        .{ "a = {1.0+0} + 1*agauss(3,1,1)", 4, false },
        .{ "a = {2}*4", 8, false },
        .{ "a = '2' - 5", -3, false },
        .{ "b=1 a={2} + 5", 2, true },
        .{ "b=1 a = b * 0*sqrt(4)", 1, true },
        .{ "b=1 a = b*0*sqrt( 4 )", 0, false },
        .{ "a = 2*3 c = {a + 1}", 6, false },
        .{ "b=1 a = 4 * 2\n+ c=3", 4, true },
        .{ "a={f(1)}\n.func f(x) {x} + 2", 3, false },
    }) |case| {
        errdefer std.debug.print(".param {s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answerWith(arena.allocator(), &notes, try arena.allocator().print("values\n.param {s}\nv1 x 0 {{a}}\nr1 x 0 1\n.op\n", .{case[0]}));
        try testing.expectApproxEqAbs(case[1], try last(told.results[0], "v(x)"), 1e-9);
        try testing.expectEqual(@as(usize, @intFromBool(case[2])), notes.rows.items.len);
    }
    // A call's value ends at a blank too, and there ngspice drops the rest without a word.
    // Where one of two calls names a node too many or too few it stops: "Too many parameters for subcircuit type".
    for ([_]struct { []const u8, []const u8 }{
        .{ ".param a = 2 5\nr2 x 0 {a}", "'5'" },             .{ "x1 x 0 load w=4 5", "without its name" },
        .{ "x1 x 0 load w={2}*2", "'*2'" },                   .{ "x1 x 0 load w=2 + 2", "without its name" },
        .{ "x1 x 0 load\nx2 x y 0 load\nr2 y 0 1", "nodes" }, .{ "d1 x 0 dd 2 3\n.model dd d", "without its name" },
        .{ "x1 x 0 load\nx2 x load", "nodes" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, answerWith(arena.allocator(), &notes, try arena.allocator().print("left over\n.subckt load p n w=1\nr1 p n {{w}}\n.ends\nv1 x 0 1\n{s}\n.op\n", .{case[0]})));
        try testing.expect(std.mem.find(u8, notes.rows.items[0].text, case[1]) != null);
    }
}

test "a controlled source that names its gain or itself, and two backslashes at a line's end" {
    // Oracle: the plain writing of the same cards; ngspice 47 reads each of these as that.
    try expectEqualDecks(
        \\forms \\
        \\ of cards
        \\v1 a 0 1.5
        \\e1 b 0 a 0 gain=2
        \\e2 c 0 VCVS a b {1+1}
        \\e3 (d 0) vcvs (a b) gain = 2
        \\g1 b 0 a 0 gain=2m m=3
        \\g2 b 0 vccs a 0 2m
        \\f1 c 0 v1 gain=2
        \\f2 c 0 cccs v1 2
        \\h1 e 0 v1 gain=2k
        \\h2 f 0 ccvs v1 2k
        \\* a comment's own goes nowhere \\
        \\vk k 0 dc \\  
        \\3 \\
        \\ac 1
        \\r1 k 0 {1k + \\
        \\1k}
        \\.param x = 1k + \\
        \\2k
        \\r2 k 0 {x}
        \\.op
    ,
        \\plain
        \\v1 a 0 1.5
        \\e1 b 0 a 0 2
        \\e2 c 0 a b 2
        \\e3 d 0 a b 2
        \\g1 b 0 a 0 2m m=3
        \\g2 b 0 a 0 2m
        \\f1 c 0 v1 2
        \\f2 c 0 v1 2
        \\h1 e 0 v1 2k
        \\h2 f 0 v1 2k
        \\vk k 0 dc 3 ac 1
        \\r1 k 0 2k
        \\r2 k 0 3k
        \\.op
    );
}

test "an element takes ngspice's second names, as its model's card does" {
    // Oracle: ngspice 47 on these decks. `min` puts the odd end of four fingers at the source, and the drain leaks more;
    // the reader knew neither name on an element.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "names\n.model nn nmos level=14 version=4.8.1 geomod=0 rgeomod=0 rsh=10 vth0=0.4 toxe=4n jss=1 jsd=1 jsws=1e-6 jswd=1e-6\n" ++
        "m1 d g 0 0 nn w=8u l=0.15u nf=4 {s}\nvd d 0 0.5\nvg g 0 {s}\n.op\n";
    for ([_]struct { []const u8, []const u8, f64 }{
        .{ "", "0", -5.37253883049e-13 },
        .{ "min=1", "0", -4.53725386697e-12 },
        .{ "delvt0=0.05", "0.9", -4.77260212359e-04 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const told = try answer(arena.allocator(), try arena.allocator().print(deck, .{ case[0], case[1] }));
        try testing.expectApproxEqRel(case[2], try last(told.results[0], "i(vd)"), 1e-5);
    }
}

test "what release 47 of ngspice does otherwise with a bipolar's area is said once a run, however many cards it is of" {
    // Oracle: `bjttemp.c` of ngspice 47 beside its head (c071439): the area counts twice in the base-collector current, but
    // for a card with both currents of its own. Two cards and three transistors it holds of, one line; none of area 1.
    if (!@hasField(device.Kind, "gummel_poon")) return error.SkipZigTest;
    const deck =
        \\bipolars
        \\.model one npn is=1e-16
        \\.model two pnp is=1e-16
        \\.model own npn is=1e-16 ibe=1e-16 ibc=2e-16
        \\v1 c 0 1
        \\v2 b 0 0.6
        \\q0 c b 0 one
        \\q1 c b 0 own area=2
        \\q2 c b 0 one area=2
        \\q3 c b 0 one area=3
        \\q4 c b 0 two area=2
        \\.op
        \\
    ;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    _ = try answerWith(arena.allocator(), &notes, deck);
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expectEqual(2, notes.rows.items[0].line);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "by its area twice") != null);
}

test "a BSIM3 card's version chooses its equations, and what a version has not is left out or refused by name" {
    // Oracle: ngspice 47 on the same decks, `print` with ten digits: release 3.1 does not know `xl` and says so, from 3.2 on it shortens the channel.
    if (!@hasField(device.Kind, "bsim3")) return error.SkipZigTest;
    const body = "t\n.model n nmos level=8 {s} tox=7e-9 vth0=0.5 jsw=0 js=0\nv1 d 0 2\nv2 g 0 2\nm1 d g 0 0 n l=5e-7 w=1e-5\n.op\n";
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, f64, usize }{
        .{ "version=3.1 capmod=2 xl=5e-8", -1.833709617e-3, 1 },
        .{ "version=3.1 alpha0=1e-30", -1.833709617e-3, 1 }, // that the ionised current is the drain's here, and the source's there
        .{ "version=3.2.2 capmod=2 xl=5e-8", -1.703880931e-3, 0 },
        .{ "version=3.3.0 capmod=2 xl=5e-8", -1.703880931e-3, 0 },
        .{ "xl=5e-8", -1.703880931e-3, 0 },
    }) |case| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = (try answerWith(arena.allocator(), &notes, try arena.allocator().print(body, .{case[0]}))).results[0];
        try testing.expectApproxEqRel(case[1], try last(told, "i(v1)"), 1e-6);
        try testing.expectEqual(case[2], notes.rows.items.len);
    }
    for ([_][]const u8{ "version=3.0", "version=3.1 capmod=3", "nqsmod=1", "acm=12", "version=3.3 capmod=4" }) |asked| {
        errdefer std.debug.print("{s}\n", .{asked});
        var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
        defer pool.deinit(testing.allocator);
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        var deck = try frontend.readText(testing.allocator, testing.io, &pool, &notes, "deck", try arena.allocator().print(body, .{asked}));
        defer deck.deinit();
        try testing.expectError(error.Refused, buildAll(testing.allocator, &deck, &pool, &notes));
    }
}

test "a memory cell of SkyWater's own transistors is written and read as in ngspice" {
    // Oracle: ngspice 47 on the same deck with the same cards, `reltol` 1e-4 and steps of 10 ps at most, `wrdata` with ten digits: when the second
    // write turns the cell, how far each read lifts the side at 0, and how far the bit lines sink. BSIM3 3.2, bins, `capmod` 3.
    if (!@hasField(device.Kind, "bsim3")) return error.SkipZigTest;
    const deck = "cell\n" ++ model_cards.sky130_memory ++
        \\vdd vdd 0 1.8
        \\mp1 q qb vdd vdd sky130_special_pfet_latch w=0.14u l=0.15u ad=0.05p as=0.05p pd=0.9u ps=0.9u
        \\mp2 qb q vdd vdd sky130_special_pfet_latch w=0.14u l=0.15u ad=0.05p as=0.05p pd=0.9u ps=0.9u
        \\mn1 q qb 0 0 sky130_special_nfet_latch w=0.21u l=0.15u ad=0.05p as=0.05p pd=0.9u ps=0.9u
        \\mn2 qb q 0 0 sky130_special_nfet_latch w=0.21u l=0.15u ad=0.05p as=0.05p pd=0.9u ps=0.9u
        \\ma1 bl wl q 0 sky130_special_nfet_pass w=0.14u l=0.15u ad=0.05p as=0.05p pd=0.9u ps=0.9u
        \\ma2 br wl qb 0 sky130_special_nfet_pass w=0.14u l=0.15u ad=0.05p as=0.05p pd=0.9u ps=0.9u
        \\cbl bl 0 20f
        \\cbr br 0 20f
        \\vwl wl 0 pwl(0 0 1n 0 1.05n 1.8 2n 1.8 2.05n 0 4n 0 4.05n 1.8 5n 1.8 5.05n 0 7n 0 7.05n 1.8 8n 1.8 8.05n 0 10n 0 10.05n 1.8 11n 1.8 11.05n 0)
        \\vbl dl 0 pwl(0 0 2.2n 0 2.3n 1.8 12n 1.8)
        \\vbr dr 0 pwl(0 1.8 6n 1.8 6.1n 0 8.2n 0 8.3n 1.8 12n 1.8)
        \\rbl dl bl 20k
        \\rbr dr br 20k
        \\.options reltol=1e-4 abstol=1e-15 vntol=1e-8
        \\.tran 1p 12n 0 10p
        \\
    ;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = (try answerWith(arena.allocator(), &notes, deck)).results[0];
    const width = told.varnames.len;
    var columns: [5]usize = undefined;
    for (&columns, [_][]const u8{ "time", "v(q)", "v(qb)", "v(bl)", "v(br)" }) |*column, name| {
        column.* = for (told.varnames, 0..) |candidate, at| {
            if (std.mem.eql(u8, candidate, name)) break at;
        } else return error.NoColumn;
    }
    var turned: f64 = 0;
    var lifted: [2]f64 = @splat(0);
    var sunk: [2]f64 = @splat(1.8);
    for (1..told.data.len / width) |row| {
        const before = told.data[(row - 1) * width ..][0..width];
        const now = told.data[row * width ..][0..width];
        const time = now[columns[0]];
        if (time > 7e-9 and before[columns[1]] < 0.9 and now[columns[1]] >= 0.9)
            turned = before[columns[0]] + (0.9 - before[columns[1]]) / (now[columns[1]] - before[columns[1]]) * (time - before[columns[0]]);
        for (&lifted, &sunk, [_]f64{ 4e-9, 10e-9 }, 1..) |*lift, *sink, start, side| if (time > start and time < start + 1.05e-9) {
            lift.* = @max(lift.*, now[columns[side]]);
            sink.* = @min(sink.*, now[columns[side + 2]]);
        };
    }
    try testing.expectApproxEqAbs(7.0881446585e-9, turned, 1e-13);
    try testing.expectApproxEqAbs(0.2516159331, lifted[0], 1e-6);
    try testing.expectApproxEqAbs(0.2516159645, lifted[1], 1e-6);
    try testing.expectApproxEqAbs(0.9780452298, sunk[0], 1e-5);
    try testing.expectApproxEqAbs(0.9780453486, sunk[1], 1e-5);
}

test "two equal floating-body transistors draw one current, and the reader says once that ngspice's do not" {
    // Oracle: symmetry. `b3soiddtemp.c:744` of ngspice 47 stands inside the working out of a size, which the second of a size goes without;
    // a third, 1e-7 wider, draws the first's again there (docs/DECISIONS.md M13).
    if (!@hasField(device.Kind, "b3soidd")) return error.SkipZigTest;
    const deck =
        \\bodies
        \\.model n nmos level=56
        \\v1 a 0 0.9
        \\v2 b 0 0.9
        \\v3 g 0 0.675
        \\m1 a g 0 0 n l=1e-6 w=1e-5
        \\m2 b g 0 0 n l=1e-6 w=1e-5
        \\.op
        \\
    ;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const drawn = (try answerWith(arena.allocator(), &notes, deck)).results[0];
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "floating body") != null);
    try testing.expectEqual(try last(drawn, "i(v1)"), try last(drawn, "i(v2)"));
}

test "a BSIM4 card under 4.6 has the scattering ngspice's 4.5 gives a card that is silent on it" {
    // Oracle: ngspice 47's drain current of each card, W 10 um and L 0.7 um, at 1.6 and 0.1 V and at 3 and 1.8 V, reltol 1e-9.
    // GlobalFoundries' transistors say 4.5 and no UD: they were 0.05 to 0.6% off near their threshold.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, f64, f64 }{
        .{ "nmos level=54 version=4.5 toxe=15.2n", -5.2320728392e-09, -6.2710711043e-04 },
        .{ "pmos level=54 version=4.5 toxe=15.2n", 1.9369205559e-09, 2.6246132477e-04 },
        .{ "nmos level=54 version=4.5 toxe=15.2n mobmod=1", -5.2320728392e-09, -6.2710711043e-04 },
        .{ "nmos level=54 version=4.5 toxe=15.2n mobmod=2", -6.0253804645e-09, -7.0508705562e-04 },
        .{ "nmos level=54 version=4.5 toxe=15.2n mobmod=2 ud=1e14", -6.0253804645e-09, -7.0508705562e-04 },
        .{ "nmos level=54 version=4.5 toxe=15.2n mobmod=3", -5.2320728392e-09, -6.2710711043e-04 },
        .{ "nmos level=54 version=4.5 toxe=15.2n ud=0", -5.2564942229e-09, -6.2838092198e-04 },
        .{ "nmos level=54 version=4.5 toxe=15.2n ud=5e13", -5.2442551878e-09, -6.2774339531e-04 },
        .{ "nmos level=54 version=4.3 toxe=15.2n", -5.2320728392e-09, -6.2710711043e-04 },
        .{ "nmos level=54 version=4.6.5 toxe=15.2n", -5.2564942229e-09, -6.2838092198e-04 },
        .{ "nmos level=54 toxe=15.2n", -5.2564942229e-09, -6.2838092198e-04 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const sign: []const u8 = if (case[0][0] == 'p') "-" else "";
        const text = try arena.allocator().print("t\nvg g 0 {s}1.6\nvd d 0 {s}0.1\nm1 d g 0 0 n w=10u l=0.7u\nvh h 0 {s}3\nve e 0 {s}1.8\nm2 e h 0 0 n w=10u l=0.7u\n.model n {s}\n.option reltol=1e-9 abstol=1e-18 vntol=1e-12\n.op\n", .{ sign, sign, sign, sign, case[0] });
        const told = try answer(arena.allocator(), text);
        try testing.expectApproxEqRel(case[1], try last(told.results[0], "i(vd)"), 2e-6);
        try testing.expectApproxEqRel(case[2], try last(told.results[0], "i(ve)"), 2e-6);
    }
}

test "a BSIM4 card under 4.8 is told once what its version takes otherwise, and those of two kits, which say nothing of the kind, are not" {
    // Oracle: ngspice 47 against itself, the same card at `version=4.8` and at its own (docs/DECISIONS.md M14): IGCMOD 1 moves the gate's
    // current at 4.6 and not at 4.7; EPSROX at 4.5; a kit writes both at the value that moves nothing.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const body = "t\n.model n nmos level=54 {s}\nv1 d 0 1\nv2 g 0 0.8\nm1 d g 0 0 n l=1e-7 w=1e-6\nm2 d g 0 0 n l=1e-7 w=2e-6\n.op\n";
    for ([_]struct { []const u8, ?[]const u8 }{
        .{ "version=4.6 igcmod=1 pigcd=1", "'igcmod'" },
        .{ "version=4.7 igcmod=1 pigcd=1", null },
        .{ "igcmod=1 pigcd=1", null },
        .{ "igcmod=1", "'pigcd'" },
        .{ "version=4.5 epsrox=3.7", "'epsrox'" },
        .{ "version=4.5 epsrox=3.9 igcmod=0 mobmod=0 toxe=2e-9 toxp=2e-9", null },
        .{ "version=4.7 toxp=2e-9", "'toxp'" },
        .{ "version=4.6.5 mobmod=2 tvoffcv=-1e-3", "'tvoffcv'" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        _ = try answerWith(arena.allocator(), &notes, try arena.allocator().print(body, .{case[0]}));
        errdefer for (notes.rows.items) |note| std.debug.print("{s}\n", .{note.text});
        try testing.expectEqual(@intFromBool(case[1] != null), notes.rows.items.len);
        if (case[1]) |name| try testing.expect(std.mem.find(u8, notes.rows.items[0].text, name) != null);
    }
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    for (model_cards.kits) |kit| {
        const deck = try arena.allocator().print("t\n{s}\nv1 d 0 1\nv2 g 0 0.8\nm1 d g 0 0 {s} l=0.7u w=5u\nm2 0 g d d {s} l=0.7u w=5u\n.op\n", .{ kit[0], kit[1], kit[2] });
        _ = try answerWith(arena.allocator(), &notes, deck);
    }
    try testing.expectEqual(0, notes.rows.items.len);
}

test "the gate inside a BSIM4 that leaks stands at its terminal, whatever kind of resistance lies before it" {
    // Oracle: ngspice 47 by `numdgt=14`, tight options. Without `pigcd` the equations have a second rest for the first four, the inner gate near 0.3 V, where
    // 0.2 to 2.3 mA run from gate to drain, and so for the last two (docs/DECISIONS.md ST17). Of those one has a resistance outside that is 3,000 times the
    // inner one, and the other a gate that tunnels to its body at 0 V by a thousandth of what ties it to its terminal.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { card: []const u8, size: []const u8 = "w=1u l=0.5u", volts: [3]f64, drain: f64, gate: f64 }{
        .{ .card = "nmos vth0=0.35 toxe=1.2n rgatemod=2 rshg=0.4", .volts = .{ 1, 0.93, 0 }, .drain = -1.9764239768653e-04, .gate = -2.3503208016959e-09 },
        .{ .card = "nmos vth0=0.35 toxe=1.3n rgatemod=3 rshg=0.4", .volts = .{ 1, 0.93, 0 }, .drain = -1.8881320672375e-04, .gate = -6.4468519411776e-10 },
        .{ .card = "nmos vth0=0.35 toxe=1.2n rgatemod=1 rshg=400", .volts = .{ 1, 0.93, 0 }, .drain = -1.9764228407372e-04, .gate = -2.3503181163440e-09 },
        .{ .card = "nmos vth0=0.35 toxe=1.2n rgatemod=3 rshg=0.4 rdsmod=1 rbodymod=1", .volts = .{ 1, 0.8, 0 }, .drain = -1.3028480650580e-04, .gate = -1.0109952874870e-09 },
        .{ .card = "pmos vth0=-0.28 toxe=0.95n rgatemod=3 rshg=855", .size = "w=19u l=0.1u", .volts = .{ -1.2, -1.2, 0 }, .drain = 1.44129174957208e-02, .gate = 1.32938923830542e-07 },
        .{ .card = "pmos vth0=-0.23 toxe=1.5n rgatemod=3 rshg=28 igbmod=1 ndep=9.86e17", .size = "w=10u l=0.7u nf=4", .volts = .{ -1.28, -1.8, 0.49 }, .drain = 1.04397672432727e-03, .gate = 1.31915695644358e-04 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case.card});
        const text = try arena.allocator().print("t\nvd d 0 {d}\nvg g 0 {d}\nvb b 0 {d}\nm1 d g 0 b n {s}\n.model n {s} level=54 version=4.8 igcmod=1\n.options reltol=1e-9 abstol=1e-18 vntol=1e-12\n.op\n", .{ case.volts[0], case.volts[1], case.volts[2], case.size, case.card });
        const told = try answer(arena.allocator(), text);
        try testing.expectApproxEqRel(case.drain, try last(told.results[0], "i(vd)"), 1e-9);
        try testing.expectApproxEqRel(case.gate, try last(told.results[0], "i(vg)"), 1e-6);
    }
}

test "a transistor's dtemp warms it, and the reader says once that ngspice leaves a BSIM4 cold" {
    // Oracle: ngspice's manual, 1.4: "M2 d g s b MOSN dtemp=20 will set the temperature of device M2 at a delta of 20 degrees above
    // the overall temperature"; so it draws what every one draws with `.temp 47`. ngspice 47 stores it and reads it nowhere (`b4par.c`).
    const body =
        \\transistors
        \\.model n nmos level=14 version=4.8
        \\v1 d 0 1
        \\v2 g 0 0.8
        \\v3 e 0 1
        \\m1 d g 0 0 n l=1e-7 w=1e-6{s}
        \\m2 e g 0 0 n l=1e-7 w=1e-6{s}
        \\{s}
        \\.op
        \\
    ;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const warmed = try answerWith(arena.allocator(), &notes, try arena.allocator().print(body, .{ " dtemp=20", " dtemp=20", "" }));
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "'dtemp' of a BSIM4") != null);
    const warm = try answerWith(arena.allocator(), &notes, try arena.allocator().print(body, .{ "", "", ".temp 47" }));
    const cold = try answerWith(arena.allocator(), &notes, try arena.allocator().print(body, .{ "", "", "" }));
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expectApproxEqRel(try last(warm.results[0], "i(v1)"), try last(warmed.results[0], "i(v1)"), 1e-9);
    try testing.expect(@abs(try last(cold.results[0], "i(v1)") / try last(warm.results[0], "i(v1)") - 1) > 1e-2);
}

test "the values of a call name each other as ngspice has it" {
    // Oracle: ngspice 47's `print -1/i(v1)` of each deck, the sizes worked back by hand from 1000 w + 100 l + a.
    const Case = struct { []const u8, []const u8, f64 };
    for ([_]Case{
        // Its own name before the caller's, in whatever order the card and the body have them; a default counts.
        .{ "a=7 w=5 l=3", "x1 1 s a='w/l' w=8 l=2", 8204 },
        .{ "a=7 w=5 l=3", "x1 1 s w=8 a='w/l'", 8302.0 + 2.0 / 3.0 },
        .{ "a=7 w=5 l=3\n.param w=50", "x1 1 s a='w*2' l=1", 50200 },
        // What is computed comes in the body's order, and one after it is the caller's: here 50.
        .{ "w=5 l=3 a=7", "x1 1 s w=8 l='w*2' a='l+1'", 9617 },
        .{ "w=5 a=7 l=3", "x1 1 s w=8 l='w*2' a='l+1'", 9651 },
        // So is a default that is computed, wherever it stands.
        .{ "w=5 l='w*2' a=7", "x1 1 s w=8 a='l+1'", 9651 },
        .{ "w=5 l='w*2' a=7", "x1 1 s w=8", 9607 },
        // Its own name means the caller's while it is worked out.
        .{ "w=5 l=3 a=7", "x1 1 s l='l*2'", 15007 },
        .{ "w=5 l=3 a=7", "x1 1 s w='l' l='w'", 50000 + 5000 + 7 },
    }) |case| {
        errdefer std.debug.print("{s} | {s}\n", .{ case[0], case[1] });
        var buffer: [256]u8 = undefined;
        var read: Read = undefined;
        try read.init(testing.allocator, try std.fmt.bufPrint(&buffer, "t\n.param l=50\nv1 1 0 1\n.subckt s p {s}\nr1 p 0 {{1000*w+100*l+a}}\n.ends\n{s}\n.op\n", .{ case[0], case[1] }), 1);
        defer read.deinit(testing.allocator);
        try testing.expectApproxEqRel(case[2], 1 / read.job.built.circuit.resistors.siemens[0], 1e-12);
    }
}

test "a voltage in products with a zero is no voltage" {
    // Oracle: the same deck with the zero written out, or the number it leaves: the same circuit, bit for bit.
    const deck = "t\n.param r0=2 k1=0 k2=0 one=1\n.func f(x) {{k1*x}}\nv1 a 0 1\n{s}\nr9 b 0 1\n.op\n";
    for ([_][2][]const u8{
        // GlobalFoundries' own form: every resistor of its 180 nm kit.
        .{ "r1 a b r='r0*(100+k1*abs(v(a,b))/r0+k2*abs(v(a,b))*abs(v(a,b))/r0/r0)'", "r1 a b r='r0*(100+0+0)'" },
        .{ "r1 a b '7+0*tanh(v(a)-one)'", "r1 a b 7" },
        .{ "r1 a b {7-(v(a)>one)*k1}", "r1 a b 7" },
        .{ "r1 a b {7+k1/v(a)+f(v(a,b)*v(b))}", "r1 a b 7" },
        .{ "r1 a b r='k1 > 1 ? v(a) : 7'", "r1 a b 7" },
        .{ "r1 a b {7+{k1*{i(v1)}}}", "r1 a b 7" },
        .{ "c1 a b c='1p*(1+k1*v(a,b))'\nr1 a b 7", "c1 a b 1p\nr1 a b 7" },
        // What is below zero in a parameter is ngspice's arithmetic of parameters, voltage or not.
        .{ ".param p='(0-2)**2'\nr1 a b {p+k1*v(a)}", "r1 a b 4" },
    }) |pair| {
        errdefer std.debug.print("{s}\n", .{pair[0]});
        var buffers: [2][512]u8 = undefined;
        try expectEqualDecks(try std.fmt.bufPrint(&buffers[0], deck, .{pair[0]}), try std.fmt.bufPrint(&buffers[1], deck, .{pair[1]}));
    }
}

test "a transistor at rest has the slopes it has a picoampere away" {
    // Oracle: a curve has no corner at zero drain volts, so the impedance there is that beside it, on either side; for BSIM1
    // to 3 also ngspice 47's of these decks. At rest the drain stands at zero but for rounding, where a tie or a clamp
    // in a model may hand on another branch's slope. BSIM2 near its threshold goes by the root of the drain's volts, so it is
    // 1.4e-5 off a picoampere on, in ngspice too.
    var wrong: u32 = 0;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, []const u8, ?f64 }{
        .{ "mos1", "nmos level=1 vto=-1 kp=100u", null },
        .{ "mos2", "nmos level=2 vto=-1 kp=100u tox=20n", null },
        .{ "mos3", "nmos level=3 vto=-1 kp=100u tox=20n", null },
        .{ "bsim1", "nmos level=4 vfb=-1.5 phi=0.7 k1=0.5 muz=600 mus=650 tox=0.02 vdd=5 n0=200", 2989.654 },
        .{ "bsim1", "pmos level=4 vfb=-1.527 phi=0.622 k1=0.344 k2=0.0037 muz=567.8 mus=692 tox=0.0459 vdd=5 u0=0.0154 u1=0.0716 n0=200", 3269.855 },
        // With a weak inversion ngspice's written-out conductance is not its current's slope there, "to prevent blow up at Vds=0" (`b1eval.c`).
        .{ "bsim1", "nmos level=4 vfb=-1.5 phi=0.7 k1=0.5 muz=600 mus=650 tox=0.02 vdd=5 n0=1.4", null },
        .{ "bsim2", "nmos level=5 vfb=-2 phi=0.7 k1=0.5 mu0=600 tox=0.02 vdd=5 vgg=5 vbb=-5", 2670.76 },
        .{ "bsim2", "nmos level=5 vfb=-1.094 phi=0.849 k1=0.513 k2=0.0205 mu0=679.2 tox=0.0184 vdd=5 vgg=5 vbb=-5 n0=1.621 u10=0.0365", 9168.0864 },
        .{ "bsim3", "nmos level=8 version=3.3 vth0=-1 tox=10n rdsw=500", 2441.188 },
        .{ "bsim3", "nmos level=8 version=3.3 vth0=-1 tox=10n rdsw=2000", null },
        .{ "bsim3", "nmos level=8 version=3.3.0 vth0=-0.173 tox=4.906n u0=235 k1=0.455 a0=0.72 pclm=1.4", 3592.963 },
        .{ "bsim4va", "nmos level=54 version=4.8 vth0=-1 toxe=5n u0=0.04 rdsw=300", null },
    }) |model| {
        const is_built = inline for (@typeInfo(device.Kind).@"enum".field_names) |name| {
            if (std.mem.eql(u8, name, model[0])) break true;
        } else false;
        if (!is_built) continue;
        var ohms: [3]f64 = undefined;
        for (&ohms, [_][]const u8{ "0", "1p", "-1p" }) |*one, current| {
            const deck = "rest\ni1 0 d dc {s} ac 1\nrd d 0 10k\nrg g 0 2k\nrs s 0 3k\nrb b 0 4k\nm1 d g s b n w=20u l=1u\n.model n {s}\n.ac lin 1 1 1\n";
            const table = (try answer(arena.allocator(), try arena.allocator().print(deck, .{ current, model[1] }))).results[0];
            const column = for (table.varnames, 0..) |name, at| {
                if (std.mem.eql(u8, name, "v(d)")) break at;
            } else return error.NoColumn;
            one.* = table.data[2 * column];
        }
        const beside = (ohms[1] + ohms[2]) / 2;
        if (std.math.approxEqRel(f64, beside, ohms[0], 2e-5) and std.math.approxEqRel(f64, model[2] orelse ohms[0], ohms[0], 3e-6)) continue;
        std.debug.print("{s}: {d} ohms at rest, {d} beside it, ngspice {?d}\n", .{ model[1], ohms[0], beside, model[2] });
        wrong += 1;
    }
    try testing.expectEqual(0, wrong);
}

test "a resistor told to be quiet makes no noise and carries the same current" {
    // Oracle: by hand. 1 k above and two of 2 k below: at the output half the power is the first's and a quarter each
    // of the others', so the density without both of them is sqrt(1/2) of the whole and without one sqrt(3/4).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "t\nv1 in 0 1 ac 1\nr1 in out 1k\nr2 out 0 2k {s}\nr3 out 0 2k {s}\n.noise v(out) v1 dec 1 1 10\n.op\n";
    var seen: [3]f64 = undefined;
    for (&seen, [_][2][]const u8{ .{ "", "noisy=1" }, .{ "noisy=0", "noisy=0" }, .{ "noise=0", "" } }) |*density, words| {
        var buffer: [256]u8 = undefined;
        const told = try answer(arena.allocator(), try std.fmt.bufPrint(&buffer, deck, .{ words[0], words[1] }));
        density.* = try last(told.results[0], "onoise_spectrum");
        try testing.expectApproxEqRel(0.5, try last(told.results[told.results.len - 1], "v(out)"), 1e-9);
    }
    try testing.expectApproxEqRel(@sqrt(0.5), seen[1] / seen[0], 1e-9);
    try testing.expectApproxEqRel(@sqrt(0.75), seen[2] / seen[0], 1e-9);
}

test "a sensitivity beside a noise says which resistors it leaves out" {
    // Oracle: the rows of the table: `.sens` alone has R1, and beside the `.noise` it has none for the quiet one nor for
    // the one with 1/f noise, and names the first of them by its line.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ "r1 a b 1k noisy=0", "r1 a b rp w=2u l=10u", "r1 a b 1k" }, [_]bool{ false, false, true }) |line, has_row| {
        errdefer std.debug.print("{s}\n", .{line});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answerWith(arena.allocator(), &notes, try arena.allocator().print("both\n.model rp r rsh=300 kf=3.6e-23 af=1.684\n{s}\nv1 a 0 dc 1 ac 1\nr2 b 0 1k\n.sens v(b)\n.noise v(b) v1 lin 1 1k 1k\n", .{line}));
        const found = for (told.results[0].varnames) |name| {
            if (std.mem.eql(u8, name, "r1")) break true;
        } else false;
        try testing.expectEqual(has_row, found);
        const said = for (notes.rows.items) |note| {
            if (note.line == 3 and std.mem.find(u8, note.text, "'.sens' has no row") != null) break true;
        } else false;
        try testing.expectEqual(!has_row, said);
    }
}

test "an output between two nodes is one, whatever is asked of it" {
    // Oracle: ngspice 47 for the bridge, whose `k` is an older one, 3e-7 smaller; about a tone that reaches nothing that bends the noise is
    // that at rest; and after ten of its time constants the variance of a run is `k T e' inverse(C) e`, by equipartition.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const bridge = "bridge\nv1 a 0 1 ac 1\nr1 a b 1k\nr2 b 0 1k\nr3 a c 3k\nr4 c 0 1k\nc1 b 0 1n\nc2 c 0 3n\nc3 b c 0.2n\n";
    const told = try answer(arena.allocator(), bridge ++ ".tf v(b,c) v1\n.pz a 0 b c vol pz\n.noise v(b,c) v1 lin 1 100k 100k\n.sens v(b,c)\n");
    try testing.expectApproxEqRel(@as(f64, 0.25), try last(told.results[0], "transfer_function"), 1e-9);
    try testing.expectApproxEqRel(@as(f64, 1250), try last(told.results[0], "output_impedance_at_v(b,c)"), 1e-9);
    for ([_]f64{ -1690031.6534942088, -415231.50440052804, -249999.99999999994 }, 0..) |root, at| {
        try testing.expectApproxEqRel(root, told.results[1].data[2 * at], 1e-9);
    }
    const spectrum = for (told.results) |result| {
        if (std.mem.find(u8, result.plotname, "Noise Spectral") != null) break try last(result, "onoise_spectrum");
    } else unreachable;
    try testing.expectApproxEqRel(@as(f64, 3.207035773309837e-9), spectrum, 1e-6);
    try testing.expectApproxEqRel(@as(f64, -2.4999975e-4), try last(told.results[told.results.len - 1], "r1"), 2e-6);
    try testing.expectApproxEqRel(@as(f64, -1.8749981e-4), try last(told.results[told.results.len - 1], "r4"), 2e-6);
    const about = try answer(arena.allocator(), bridge ++ "v2 d 0 sin(0 1 1meg)\nr5 d 0 1k\n.pnoise v(b,c) v1 lin 1 100k 100k 1meg\n");
    try testing.expectApproxEqRel(spectrum, try last(about.results[about.results.len - 1], "onoise_spectrum"), 1e-3);
    const run_to = try answer(arena.allocator(), bridge ++ ".tran 0.1u 30u\n.trannoise v(b,c) time=30u\n");
    const to_one, const to_other, const across = [_]f64{ 1.2e-9, 3.2e-9, 0.2e-9 };
    const variance = 1.380649e-23 * 300.15 * (to_one + to_other - 2 * across) / (to_one * to_other - across * across);
    try testing.expectApproxEqRel(@sqrt(variance), try last(run_to.results[run_to.results.len - 1], "onoise"), 1e-3);
}

test "a sensitivity names the elements whose cards it leaves out" {
    // Oracle: what stands in the deck: a diode, a switch and sources and resistors by formula have no column; what has one is not named, nor are
    // the reader's own elements behind a current source, a switch and a coupling.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, ?[]const u8 }{
        .{ "d1 b 0 dd\n.model dd d is=1e-14\n", " d1" },
        .{ "x1 b 0 pair\n.subckt pair p q\nd1 p q dd\nd2 q p dd\n.ends\n.model dd d is=1e-14\n", " x1.d1, x1.d2" },
        .{ "b1 b 0 i='v(b)*v(b)*1u'\nr3 b 0 r='1k*(1+v(b)*v(b))'\ns1 b 0 a 0 sm\n.model sm sw vt=5 ron=1 roff=1meg\n", " r3, s1, b1" },
        .{ "i1 0 b 1m\ne1 c 0 b 0 2\nl1 c d 1m\nr5 d g 1k\nl2 g 0 1m\nk1 l1 l2 0.5\ng1 b 0 a 0 1m\nh1 h 0 v1 2\nf1 b 0 v1 2\nr4 h 0 1k\nc1 b 0 1n\n", null },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        _ = try answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "left out\nv1 a 0 1\nr1 a b 1k\nr2 b 0 1k\n", case[0], ".sens v(b)\n" }));
        errdefer for (notes.rows.items) |note| std.debug.print("{s}\n", .{note.text});
        try testing.expectEqual(@intFromBool(case[1] != null), notes.rows.items.len);
        if (case[1]) |named| try testing.expectEqualStrings(try arena.allocator().print("the sensitivity to what the card of{s} says is not given: none of a transistor, a diode, a switch or a formula is built", .{named}), notes.rows.items[0].text);
    }
}

test "a transfer and a sensitivity beside a node that only capacitors hold, and of its own level" {
    // Oracle: by hand. The divider of r1 and r2 is as without the wire: 0.5, 500 ohm, 2 kohm, and by its resistors
    // -/+ v r / (r1 + r2)^2. A wire between c1 and c2 keeps its charge, so a slow change moves it by c1 / (c1 + c2) = 3/4;
    // it takes no current that lasts, so its resistance has no bound; and by its capacitors it goes with
    // v c2 / (c1 + c2)^2 and -v c1 / (c1 + c2)^2. A wire with a resistor inside is one wire, of 250 fF to b and 750 fF to ground.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const divider = "afloat\nv1 a 0 1\nr1 a b 1k\nr2 b 0 1k\n";
    const wire = "c1 b m 3p\nc2 m 0 1p\n";
    const beside = try answer(arena.allocator(), divider ++ wire ++ ".tf v(b) v1\n.sens v(b)\n");
    for ([_]f64{ 0.5, 500, 2e3 }, 0..) |want, column| try testing.expectApproxEqRel(want, beside.results[0].data[column], 1e-9);
    for ([_][]const u8{ "v1", "r1", "r2" }, [_]f64{ 0.5, -2.5e-4, 2.5e-4 }) |name, want| try testing.expectApproxEqRel(want, try last(beside.results[1], name), 1e-6);
    for ([_][]const u8{ "c1", "c2" }) |name| try testing.expectEqual(@as(f64, 0), try last(beside.results[1], name));

    const own = try answer(arena.allocator(), divider ++ wire ++ ".tf v(m) v1\n.sens v(m)\n");
    try testing.expectApproxEqRel(@as(f64, 0.375), own.results[0].data[0], 1e-9);
    try testing.expectEqual(std.math.inf(f64), own.results[0].data[1]);
    try testing.expectApproxEqRel(@as(f64, 2e3), own.results[0].data[2], 1e-9);
    for ([_][]const u8{ "v1", "c1", "c2" }, [_]f64{ 0.375, 0.5 * 1e-12 / 16e-24, -0.5 * 3e-12 / 16e-24 }) |name, want| try testing.expectApproxEqRel(want, try last(own.results[1], name), 1e-6);

    const inside = try answer(arena.allocator(), divider ++ "c1 b m 250f\nr3 m n 10\nc2 n 0 750f\n.tf v(n) v1\n.tf v(m,n) v1\n");
    try testing.expectApproxEqRel(@as(f64, 0.125), inside.results[0].data[0], 1e-9);
    try testing.expectApproxEqAbs(@as(f64, 0), inside.results[1].data[0], 1e-12);
    try testing.expectApproxEqRel(@as(f64, 10), inside.results[1].data[1], 1e-9);
}

test "a transfer that has no answer has no number either" {
    // Oracle: by hand. A source of current into a node that only a capacitor holds has no point at rest, whatever
    // stands beside it: no gain, and nothing in the file that a script could take for one.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try answerWith(arena.allocator(), &notes, "none\nv1 a 0 1\nr1 a 0 1k\ni1 0 m 0\nc1 m 0 1p\n.tf v(a) i1\n");
    try testing.expectEqual(.failed, told.statuses[0]);
    try testing.expectEqual(0, told.results[0].npoints);
}

test "an all-pass lattice has its zero in the right half, whichever node comes first" {
    // Oracle: by hand, `v(b,c) = (1 - s) / (1 + s)` in units of 1 / RC, of which each arm alone has no such zero; and at rest each
    // resistor's noise stands on its own node, `sqrt(8 k T R)` for the difference.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const low = "r1 a b 1k\nc1 b 0 1n\n";
    const high = "c2 a c 1n\nr2 c 0 1k\n";
    for ([_][]const u8{ low ++ high, high ++ low }) |arms| for ([_][]const u8{ "b,c", "c,b" }) |across| {
        const told = try answer(arena.allocator(), try arena.allocator().print("lattice\nv1 a 0 ac 1\n{s}.pz v({s}) v1\n.noise v({s}) v1 lin 1 1 1\n", .{ arms, across, across }));
        try testing.expectEqual(4, told.results[0].varnames.len);
        for ([_]f64{ -1e6, -1e6, -1e6, 1e6 }, 0..) |root, at| try testing.expectApproxEqRel(root, told.results[0].data[2 * at], 1e-6);
        try testing.expectApproxEqRel(@sqrt(8 * 1.380649e-23 * 300.15 * 1e3), try last(told.results[1], "onoise_spectrum"), 1e-6);
    };
}

test "a five-transistor amplifier and one of two ports are ngspice's at the options a deck has" {
    // Oracle: ngspice 47 on these decks at reltol=1e-9, abstol=1e-17 and vntol=1e-12; its `.sens` takes a difference, which
    // leaves 1e-6. Ours run at the options a user gets, which no other test of these four on a circuit that bends does.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const models = ".model n nmos level=54 version=4.8 vth0=0.35 toxe=2.5n u0=0.03\n.model p pmos level=54 version=4.8 vth0=-0.35 toxe=2.5n u0=0.01\n";
    const amplifier = "amplifier\n" ++ models ++ "vdd vdd 0 1.2\nvcm cm 0 0.7\nvin ip cm dc 1m ac 1\nvim im cm 0\nvb nb 0 0.5\nm1 x ip t 0 n w=10u l=0.2u\n" ++
        "m2 o im t 0 n w=10u l=0.2u\nm3 x x vdd vdd p w=20u l=0.2u\nm4 o x vdd vdd p w=20u l=0.2u\nm5 t nb 0 0 n w=10u l=0.4u\nr1 o f 10k\nr2 f 0 90k\n" ++
        ".tf v(o,x) vin\n.sens v(o,x)\n.noise v(o,x) vin dec 1 1k 1g\n";
    const told = try answer(arena.allocator(), amplifier);
    try testing.expectApproxEqRel(13.56631713, try last(told.results[0], "transfer_function"), 1e-6);
    try testing.expectApproxEqRel(77643.44425, try last(told.results[0], "output_impedance_at_v(o,x)"), 1e-6);
    for ([_][]const u8{ "vdd", "vin", "vb", "r1", "r2" }, [_]f64{ 0.4721084644, 13.56631713, 2.950431923, 1.6077408e-6, 1.6077408e-6 }) |name, size| {
        errdefer std.debug.print("{s}\n", .{name});
        try testing.expectApproxEqRel(size, @abs(try last(told.results[1], name)), 2e-6);
    }
    const noise = told.results[2];
    const densities = [_]f64{ 2.7575967645e-6, 8.8273995168e-7, 3.1099577664e-7, 1.6868185243e-7, 1.4357816017e-7, 5.8998832513e-8, 5.9377411447e-9 };
    try testing.expectEqual(densities.len, noise.npoints);
    for (densities, 0..) |density, point| {
        try testing.expectEqualStrings("onoise_spectrum", noise.varnames[1]);
        try testing.expectApproxEqRel(density, noise.data[point * noise.varnames.len + 1], 1e-6);
    }
    const ports = try answer(arena.allocator(), "ports\n" ++ models ++ "v1 a 0 dc 0.8 ac 1 portnum 1 z0 50\nv2 b 0 dc 1 portnum 2 z0 50\nm1 b a 0 0 n w=20u l=0.2u\nc1 a b 20f\n.sp lin 1 1g 1g\n");
    const table = ports.results[0];
    for ([_][]const u8{ "s_1_1", "s_1_2", "s_2_1", "s_2_2" }, [_][2]f64{ .{ 0.996015976, -0.0804557029 }, .{ 0.0017351186, 0.0289793425 }, .{ -0.679198522, 0.0774777384 }, .{ 0.963480155, -0.048197842 } }) |name, parts| {
        const column = for (table.varnames, 0..) |varname, at| {
            if (std.mem.eql(u8, varname, name)) break at;
        } else return error.NoColumn;
        for (parts, 0..) |part, which| try testing.expectApproxEqAbs(part, table.data[2 * column + which], 1e-6);
    }
}

test "zeros where there are none are an answer, and written as one beside the others" {
    // Oracle: by hand: an RC has a pole at -1e6 and no zero, two resistors have neither.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    const path = try arena.allocator().print(".zig-cache/tmp/{s}/none.raw", .{folder.sub_path});
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try answerWith(arena.allocator(), &notes, "none\nv1 a 0 ac 1\nr1 a b 1k\nc1 b 0 1n\n.pz a 0 b 0 vol zer\n.pz a 0 b 0 vol pol\n.ac lin 1 1k 1k\n");
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "no zeros") != null);
    try testing.expectEqualStrings("Pole-Zero Analysis", told.results[0].plotname);
    try testing.expectEqual(0, told.results[0].npoints);
    try testing.expectApproxEqRel(@as(f64, -1e6), told.results[1].data[0], 1e-9);
    try told.write(testing.allocator, testing.io, .{ .format = .binary, .path = path });
    const written = try folder.dir.readFileAlloc(testing.io, "none.raw", arena.allocator(), .unlimited);
    try testing.expect(std.mem.find(u8, written, "AC Analysis") != null);
    _ = try answerWith(arena.allocator(), &notes, "still\nv1 a 0 1\nr1 a b 1k\nr2 b 0 1k\n.pz v(b) v1\n");
    try testing.expect(std.mem.find(u8, notes.rows.items[1].text, "no poles and no zeros") != null);
}

test "a resistor of its own temperature has the noise of that, and the same sensitivity" {
    // Oracle: by hand, `4 k T / R` each into all of them side by side; ngspice 47 has the same parts within its older k.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "warm\nv1 a 0 1 ac 1\nr1 a b 1k\nr2 b 0 5k dtemp=30\nr3 b 0 10k temp=127 tc1=1m\nx1 b 0 half m=2\n.subckt half p q\nr4 p q 8k dtemp=-100\n.ends\n";
    const told = try answer(arena.allocator(), deck ++ ".noise v(b) v1 lin 1 1k 1k 1\n.sens v(b)\n");
    const ohms = [_]f64{ 1e3, 5e3, 1.1e4, 4e3 };
    var siemens: f64 = 0;
    for (ohms) |one| siemens += 1 / one;
    var whole: f64 = 0;
    for (ohms, [_]f64{ 27, 57, 127, -73 }, [_][]const u8{ "onoise_r1", "onoise_r2", "onoise_r3", "onoise_x1.r4" }) |one, celsius, name| {
        const power = 4 * 1.380649e-23 * (celsius + 273.15) / one / (siemens * siemens);
        try testing.expectApproxEqRel(@sqrt(power), try last(told.results[0], name), 1e-6);
        whole += power;
    }
    try testing.expectApproxEqRel(@sqrt(whole), try last(told.results[0], "onoise_spectrum"), 1e-6);
    const alone = try answer(arena.allocator(), deck ++ ".sens v(b)\n");
    for ([_][]const u8{ "r1", "r2", "r3", "x1.r4" }) |name| try testing.expectApproxEqRel(try last(alone.results[0], name), try last(told.results[1], name), 1e-9);
}

test "a noise holds the part of an element where the deck names it, of all where its card ends in a number, and else the whole" {
    // Oracle: ngspice 47 (`noisean.c`; its manual, 11.3.4) writes the parts where the card gives points a summary, none for 0,
    // and `.save all` is all of what it writes. By hand: each resistor of a divider sends 4 k T / R through both side by side.
    // What stays has the bits it has beside all parts.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "parts\nv1 a 0 dc 1 ac 1\nr1 a b 1k\nr2 b 0 3k\nc1 b 0 1p\n.noise v(b) v1 lin 3 1k 3k";
    const whole = [_][]const u8{ "frequency", "onoise_spectrum", "inoise_spectrum", "onoise_integral", "inoise_integral" };
    const all = (try answer(arena.allocator(), deck ++ " 1\n")).results[0];
    for ([_]struct { []const u8, []const []const u8 }{
        .{ " 1\n", &(whole ++ .{ "onoise_r1_thermal", "onoise_r2_thermal", "onoise_r1", "onoise_r2" }) },
        .{ "\n", &whole },
        .{ " 0\n", &whole },
        .{ "\n.save all\n", &whole },
        .{ "\n.save v(b)\n", &whole },
        .{ "\n.save onoise_r1\n", &.{ "frequency", "onoise_r1" } },
        .{ "\n.probe v(onoise_r2)\n", &(whole ++ .{"onoise_r2"}) },
        .{ "\n.print noise onoise_spectrum ONOISE_r2\n", &(whole ++ .{"onoise_r2"}) },
        .{ "\n.meas noise own find onoise_r1_thermal at=2k\n.meas noise sum find onoise_total\n", &(whole ++ .{"onoise_r1_thermal"}) },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const told = try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ deck, case[0] }));
        const spectrum = told.results[0];
        try testing.expectEqual(case[1].len, spectrum.varnames.len);
        for (case[1], spectrum.varnames, 0..) |due, got, column| {
            try testing.expectEqualStrings(due, got);
            const same = for (all.varnames, 0..) |name, at| {
                if (std.mem.eql(u8, name, due)) break at;
            } else unreachable;
            for (0..3) |point| try testing.expectEqual(all.data[point * all.varnames.len + same], spectrum.data[point * spectrum.varnames.len + column]);
        }
        try testing.expectEqualStrings("Integrated Noise", told.results[1].plotname);
    }
    for ([_]f64{ 1e3, 3e3 }, [_][]const u8{ "onoise_r1", "onoise_r2_thermal" }) |ohms, name| try testing.expectApproxEqRel(@sqrt(4 * 1.380649e-23 * 300.15 / ohms) * 750, try last(all, name), 1e-6);
}

test "the parts of an integrated noise have their totals, which add up to the whole" {
    // Oracle: by hand. A divider of 1k and 3k with a quiet input: each resistor sends `4 k T / R` through the 750 ohm of both, flat over 99 kHz, the input's are
    // those by 4/3. The first has `kf I^af / f` besides, whose integral is a logarithm. Then a capacitor, and the squares of the parts add up
    // to the whole's. Last ngspice 47 at 1,000 points a decade on a diode's stage.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "parts\nv1 a 0 dc 4 ac 1\nr1 a b rm 1k\nr2 b 0 3k\n.model rm r kf=1e-12 af=2\n.noise v(b) v1 dec 3 1k 100k 1\n";
    const told = (try answer(arena.allocator(), deck)).results[1];
    try testing.expectEqualStrings("Integrated Noise", told.plotname);
    try testing.expectEqualStrings("onoise_total", told.varnames[0]);
    try testing.expectEqualStrings("inoise_total", told.varnames[1]);
    const white = 4 * 1.380649e-23 * 300.15 * 750 * 750 * 99e3;
    const flicker = 1e-12 * 1e-6 * 750 * 750 * @log(100.0);
    for ([_][]const u8{ "r1_thermal", "r1_1overf", "r1", "r2" }, [_]f64{ white / 1e3, flicker, white / 1e3 + flicker, white / 3e3 }) |name, square| {
        errdefer std.debug.print("{s}\n", .{name});
        for ([_][]const u8{ "onoise_total_", "inoise_total_" }, [_]f64{ 1, 4.0 / 3.0 }) |side, times| try testing.expectApproxEqRel(@sqrt(square) * times, try last(told, try std.mem.concat(arena.allocator(), u8, &.{ side, name })), 1e-5);
    }
    const filtered = (try answer(arena.allocator(), "parts\nv1 a 0 dc 4 ac 1\nr1 a b rm 1k\nr2 b c 3k\nc1 b 0 1n\nc2 c 0 1n\n.model rm r kf=1e-12 af=2\n.noise v(c) v1 dec 3 1k 100meg 1\n")).results[1];
    for ([_][]const u8{ "onoise_total", "inoise_total" }) |side| {
        var sum: f64 = 0;
        for ([_][]const u8{ "_r1", "_r2" }) |name| {
            const part = try last(filtered, try std.mem.concat(arena.allocator(), u8, &.{ side, name }));
            sum += part * part;
        }
        try testing.expectApproxEqRel(try last(filtered, side), @sqrt(sum), 1e-12);
    }
    // An output that hears nothing of the source, and a part that the output does not hear.
    const deaf = (try answer(arena.allocator(), "deaf\nv1 a 0 dc 0 ac 1\nr1 a 0 1k\nr2 b 0 1k\n.noise v(b) v1 dec 3 1k 100k 1\n")).results[1];
    for ([_][]const u8{ "onoise_total_r1", "onoise_total_r2", "inoise_total", "inoise_total_r2" }, [_]f64{ 0, try last(deaf, "onoise_total"), std.math.inf(f64), std.math.inf(f64) }) |name, value| try testing.expectEqual(value, try last(deaf, name));
    const stage = (try answer(arena.allocator(), "stage\nvin in 0 dc 1 ac 1\nr1 in out 1k\nr2 out 0 3k\nc1 out 0 1n\nd1 out 0 dmod\n.model dmod d is=1e-14 rs=10\n.noise v(out) vin dec 1000 1k 100k 1\n")).results[1];
    for ([_][]const u8{ "onoise_total_d1_rs", "onoise_total_d1_id", "onoise_total_d1", "onoise_total_r1", "onoise_total_r2", "inoise_total_d1", "inoise_total_r1_thermal" }, [_]f64{ 1.064539e-7, 2.832274e-7, 3.025726e-7, 1.613543e-7, 9.315795e-8, 2.402196e-6, 1.28103e-6 }) |name, value| {
        errdefer std.debug.print("{s}\n", .{name});
        try testing.expectApproxEqRel(value, try last(stage, name), 1e-5);
    }
}

test "the total of one part of a noise is given where a card names it" {
    // Oracle: the same deck that asks for every part; ngspice 47's names, which for a part of a BSIM3 or BSIM4 have points.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "one\nv1 a 0 dc 4 ac 1\nr1 a b 1k\nr2 b 0 3k\n.noise v(b) v1 dec 3 1k 100k";
    const all = (try answer(arena.allocator(), deck ++ " 1\n")).results[1];
    for ([_]struct { []const u8, []const []const u8 }{
        .{ "\n", &.{ "onoise_total", "inoise_total" } },
        .{ "\n.print noise inoise_total_r2\n", &.{ "onoise_total", "inoise_total", "onoise_total_r2", "inoise_total_r2" } },
        .{ "\n.save onoise_r1\n", &.{ "onoise_total", "inoise_total", "onoise_total_r1", "inoise_total_r1" } },
        .{ "\n.save onoise_total_r1_thermal inoise_total\n", &.{ "onoise_total", "onoise_total_r1_thermal", "inoise_total" } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const told = (try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ deck, case[0] }))).results[1];
        try testing.expectEqual(case[1].len, told.varnames.len);
        for (case[1]) |name| try testing.expectEqual(try last(all, name), try last(told, name));
    }
}

test "a resistor has the 1/f noise of its model, by its current, its size and how many of it there are" {
    // Oracle: by hand, ngspice 47's `resnoise.c` and `ressetup.c`: m kf |I/m|^af / (L^lf W^wf f^ef), L and W without
    // twice `short` and `narrow`, and an area of 1 where the element names no size; beside it 4 k T / R. Both go through
    // R1 beside R2.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const card = ".model rp r rsh=300 kf=3.6e-23 af=1.684 lf=0.9 wf=1.1 ef=1.2 narrow=0.05u short=0.1u tc1=1m r=5k\n";
    for ([_]struct { line: []const u8, length: f64, width: f64, several: f64, sized: bool, celsius: f64 }{
        .{ .line = "r1 a b rp w=2u l=10u", .length = 9.8e-6, .width = 1.9e-6, .several = 1, .sized = true, .celsius = 27 },
        .{ .line = "r1 a b rp w=2u l=10u m=3\n.temp 127", .length = 9.8e-6, .width = 1.9e-6, .several = 3, .sized = true, .celsius = 127 },
        .{ .line = "r1 a b rp l=20u", .length = 19.8e-6, .width = 9.9e-6, .several = 1, .sized = true, .celsius = 27 },
        .{ .line = "r1 a b rp", .length = 9.8e-6, .width = 9.9e-6, .several = 1, .sized = false, .celsius = 27 },
        .{ .line = "x1 a b two m=2\n.subckt two p q\nr1 p q rp w=2u l=10u m=3\n.ends", .length = 9.8e-6, .width = 1.9e-6, .several = 6, .sized = true, .celsius = 27 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case.line});
        const told = try answer(arena.allocator(), try arena.allocator().print("poly\n{s}v1 a 0 dc 1 ac 1\nr2 b 0 1k\n{s}\n.noise v(b) v1 dec 1 1 1meg\n", .{ card, case.line }));
        const density = told.results[0];
        const first = 300 * case.length / case.width * (1 + 1e-3 * (case.celsius - 27)) / case.several;
        const beside = 1 / (1 / first + 1e-3);
        const current = 1 / (first + 1e3);
        const area = if (case.sized) std.math.pow(f64, case.length, 0.9) * std.math.pow(f64, case.width, 1.1) else 1;
        const kelvin = 273.15 + case.celsius;
        try testing.expectEqual(7, density.npoints);
        const column = for (density.varnames, 0..) |name, at| {
            if (std.mem.eql(u8, name, "onoise_spectrum")) break at;
        } else return error.NoColumn;
        for (0..density.npoints) |point| {
            const hertz = std.math.pow(f64, 10, @floatFromInt(point));
            const flicker = case.several * 3.6e-23 * std.math.pow(f64, current / case.several, 1.684) / (area * std.math.pow(f64, hertz, 1.2));
            const whole = beside * @sqrt(4 * 1.380649e-23 * kelvin * (1 / first + 1e-3) + flicker);
            const got = density.data[point * density.varnames.len + column];
            try testing.expectApproxEqRel(whole, got, 1e-6);
        }
    }
}

test "noise is made at the circuit's temperature, whichever analysis asks for it" {
    // Oracle: by hand, 4 k T R with R by its coefficients, a U line's resistors in a row, k T / C; and for the transistor
    // ngspice 47's `onoise_spectrum` of the same deck, 1/f noise at 1 kHz and white at 1 MHz.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const boltzmann = 1.380649e-23;
    for ([_]f64{ -40, 27, 125 }, [_][2]f64{ .{ 5.8845312e-8, 1.3902407e-8 }, .{ 5.5508208e-8, 1.5846702e-8 }, .{ 5.3556336e-8, 1.8643661e-8 } }) |celsius, amplifier| {
        errdefer std.debug.print("at {d} degrees\n", .{celsius});
        const kelvin = celsius + 273.15;
        const above = celsius - 27;
        const Case = struct { []const u8, []const u8, f64, f64 };
        for ([_]Case{
            .{ "v1 a 0 ac 1\nr1 a b 1k tc1=1m tc2=2u\n.noise v(b) v1 lin 1 1k 1k", "onoise_spectrum", @sqrt(4 * boltzmann * kelvin * 1e3 * (1 + 1e-3 * above + 2e-6 * above * above)), 1e-9 },
            .{ "v1 a 0 ac 1\nr1 a b 1k dtemp=20\n.noise v(b) v1 lin 1 1k 1k", "onoise_spectrum", @sqrt(4 * boltzmann * (kelvin + 20) * 1e3), 1e-9 },
            .{ "v1 a 0 ac 1\nr1 a b 1k temp=60\n.noise v(b) v1 lin 1 1k 1k", "onoise_spectrum", @sqrt(4 * boltzmann * 333.15 * 1e3), 1e-9 },
            .{ "v1 a 0 ac 1\nu1 a b 0 um l=1m n=3\n.model um urc rperl=1meg cperl=1p\n.noise v(b) v1 lin 1 1 1", "onoise_spectrum", @sqrt(4 * boltzmann * kelvin * 1e3), 1e-6 },
            .{ "v1 a 0 sin(0 1 1meg) ac 1\nr1 a b 1k\n.hb 1meg 4\n.hbnoise v(b) v1 lin 1 1k 1k", "onoise_spectrum", @sqrt(4 * boltzmann * kelvin * 1e3), 1e-9 },
            .{ "v1 a 0 pulse(0 1 0 1n 1n 1 2)\nr1 a b 1k\nc1 b 0 1p\n.tran 10p 20n\n.trannoise v(b) time=20n", "onoise", @sqrt(boltzmann * kelvin / 1e-12), 1e-3 },
        }) |case| {
            errdefer std.debug.print("{s}\n", .{case[0]});
            const told = try answer(arena.allocator(), try arena.allocator().print("warm\n{s}\n.temp {d}\n", .{ case[0], celsius }));
            const found = for (told.results) |result| {
                if (last(result, case[1])) |value| break value else |_| {}
            } else return error.NoNoise;
            try testing.expectApproxEqRel(case[2], found, case[3]);
        }
        const deck = "warm\nvd vdd 0 1.8\nvg g 0 dc 0.8 ac 1\nm1 d g 0 0 nm w=10u l=1u\nrd vdd d 5k tc1=1m\n.model nm nmos level=1 vto=0.5 kp=200u lambda=0.05 tox=10n kf=1e-26 af=1\n.temp {d}\n.noise v(d) vg lin 1 {s} {s}\n";
        for ([_][]const u8{ "1k", "1meg" }, amplifier) |hertz, due| {
            const told = try answer(arena.allocator(), try arena.allocator().print(deck, .{ celsius, hertz, hertz }));
            try testing.expectApproxEqRel(due, try last(told.results[0], "onoise_spectrum"), 2e-5);
        }
    }
}

test "a library gives its section, and files are found beside the one that names them" {
    // Oracle: the cards written in place.
    try expectEqualDecks("files\n.lib 'frontend/corners.lib' fast\n.include \"frontend/load.inc\"\nr1 in out {speed}\nv1 in 0 1\n.op\n", "flat\nr9 out 0 5\nr1 in out 2\nv1 in 0 1\n.op\n");
}

test "answers carry the deck's names, and options reach the core" {
    // Oracle: by hand: 2 V over 1 k and an arm of 5 k, whose coil is a wire at rest.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck =
        \\names
        \\.options reltol=1e-6 itl1=77 method=gear klu
        \\VDD top 0 2
        \\r1 top out 1k
        \\x1 out arm
        \\.subckt arm a
        \\r2 a inner 4k
        \\Lx inner end 1n
        \\r3 end 0 1k
        \\.ends
        \\.op
        \\.tf v(out) VDD
        \\.sens v(out)
    ;
    const told = try answer(arena.allocator(), deck);
    try testing.expectApproxEqRel(@as(f64, 10.0 / 6.0), try last(told.results[0], "v(out)"), 1e-9);
    try testing.expectApproxEqRel(@as(f64, 2.0 / 6.0), try last(told.results[0], "v(x1.end)"), 1e-9);
    try testing.expectApproxEqRel(@as(f64, -2.0 / 6.0e3), try last(told.results[0], "i(vdd)"), 1e-9);
    try testing.expectApproxEqRel(@as(f64, 2.0 / 6.0e3), try last(told.results[0], "i(x1.lx)"), 1e-9);
    try testing.expectApproxEqRel(@as(f64, 5.0 / 6.0), try last(told.results[1], "transfer_function"), 1e-9);
    try testing.expectApproxEqRel(@as(f64, 6e3), try last(told.results[1], "vdd#input_impedance"), 1e-9);
    // d/dr1 of 2 * 5k / (r1 + 5k).
    try testing.expectApproxEqRel(@as(f64, -2.0 * 5e3 / 36e6), try last(told.results[2], "r1"), 1e-6);
    try testing.expectApproxEqRel(@as(f64, 2.0 * 1e3 / 36e6), try last(told.results[2], "x1.r3"), 1e-6);
    try testing.expectEqualStrings("names", told.title);
    var read: Read = undefined;
    try read.init(testing.allocator, deck, 1);
    defer read.deinit(testing.allocator);
    try testing.expectEqual(@as(f64, 1e-6), read.job.session.accuracy.reltol);
    try testing.expectEqual(@as(u16, 77), read.job.session.accuracy.itl1);
}

test "steps, sweeps of anything and sweeps inside sweeps are one plot each" {
    // Oracle: the divider v1 r2 / (r1 + r2), by hand, r1 growing by a thousandth a degree.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(),
        \\sweeps
        \\.param r=1k
        \\v1 a 0 1
        \\v2 z 0 0
        \\r1 a b 1k tc1=1m
        \\r2 b z {r}
        \\.step param r list 1k 3k
        \\.dc temp 27 127 100
        \\.dc v1 0 2 1 v2 0 4 4
        \\.dc r1 1k 3k 2k
        \\.save v(b)
    );
    const Plot = struct { []const u8, []const u8, []const f64 };
    const wanted = [_]Plot{
        .{ "DC transfer characteristic (r=1000)", "temp-sweep", &.{ 27, 0.5, 127, 1.0 / 2.1 } },
        .{ "DC transfer characteristic (r=1000)", "v(v-sweep)", &.{ 0, 0, 1, 0.5, 2, 1, 0, 2, 1, 2.5, 2, 3 } },
        .{ "DC transfer characteristic (r=1000)", "res-sweep", &.{ 1e3, 0.5, 3e3, 0.25 } },
        .{ "DC transfer characteristic (r=3000)", "temp-sweep", &.{ 27, 0.75, 127, 3.0 / 4.1 } },
        .{ "DC transfer characteristic (r=3000)", "v(v-sweep)", &.{ 0, 0, 1, 0.75, 2, 1.5, 0, 1, 1, 1.75, 2, 2.5 } },
        .{ "DC transfer characteristic (r=3000)", "res-sweep", &.{ 1e3, 0.75, 3e3, 0.5 } },
    };
    try testing.expectEqual(wanted.len, told.results.len);
    for (wanted, told.results) |plot, result| {
        try testing.expectEqualStrings(plot[0], result.plotname);
        try testing.expectEqualStrings(plot[1], result.varnames[0]);
        try testing.expectEqual(@as(usize, 2), result.varnames.len);
        for (plot[2], result.data) |value, found| try testing.expectApproxEqAbs(value, found, 1e-9);
    }
}

test "a source that rests elsewhere than it starts has each analysis at its own value" {
    // Oracle: ngspice's: `.op` stands at the DC value, a transient starts where the pulse does.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "apart\nv1 a 0 dc 3 pulse(1 2 1n 1n 1n 1u)\nr1 a 0 1k\n.tran 1n 10n 5n\n.op\n");
    try testing.expectEqualStrings("Transient Analysis", told.results[0].plotname);
    try testing.expectEqual(@as(f64, 2), try last(told.results[0], "v(a)"));
    // Nothing is printed before the third number.
    try testing.expect(told.results[0].data[0] >= 5e-9);
    try testing.expectEqual(@as(f64, 3), try last(told.results[1], "v(a)"));
}

test "a longest step beyond the run is told once, for HSPICE means something else by it" {
    // Oracle: HSPICE's `.tran 0.1n 10n 1n 40n` goes on to 40 ns in steps of 1 ns; ngspice 47 and this reader start to print at 1 ns and end at 10.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, usize }{ .{ ".tran 0.1n 10n 1n 40n\n", 1 }, .{ ".tran 0.1n 10n 1n 40n\n.step param ohms 1k 3k 1k\n", 1 }, .{ ".tran 0.1n 10n 0 10n\n", 0 }, .{ ".tran 0.1n 10n\n.options delmax=40n\n", 0 } }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "stretches\n.param ohms=1k\nv1 a 0 1\nr1 a b {ohms}\nc1 b 0 1p\n", case[0] }));
        try testing.expectApproxEqRel(10e-9, told.results[0].data[told.results[0].data.len - told.results[0].varnames.len], 1e-12);
        try testing.expectEqual(case[1], notes.rows.items.len);
        if (case[1] > 0) try testing.expectStringStartsWith(notes.rows.items[0].text, "the longest step is longer than the run and bounds nothing");
    }
}

test "two transients with uic, and a word behind one, come to an end" {
    // Oracle: by hand. A loop that skipped the word it had no more use for ran for ever.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "twice\nv1 a 0 1\nr1 a b 1k\nc1 b 0 1p\n.tran 10p 1n uic\n.tran 10p 2n uic\n";
    try testing.expectEqual(2, (try answer(arena.allocator(), deck)).results.len);
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    try testing.expectError(error.Refused, answerWith(arena.allocator(), &notes, "word\nv1 a 0 1\nr1 a 0 1k\n.tran 10p 1n uic zz9\n"));
}

test "an .ic without uic holds its nodes while a transient's start is solved, and no other analysis hears of it" {
    // Oracle: closed form and ngspice 47 (`cktload.c`, MODETRANOP): a node let go from 1 V falls as exp(-t / R C); one that
    // rests on a source at the volts of the card changes nothing, alone or in a chain; an .ic says more than a .nodeset;
    // the .op beside it is the circuit's own. A latch written to either state stays there.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "let go\nv1 in 0 0\nv2 up in 2\nr1 in out 1k\nc1 out 0 1p\nr2 up x 1k\nr3 x 0 1k\n.nodeset v(out)=0.3\n.op\n.option reltol=1e-6\n.tran 2p 1n 0 2p\n";
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    for ([_][]const u8{ ".ic v(out)=1\n", ".ic v(in)=0 v(up)=2\n.ic v(out)=0.5 v(out)=1\n" }) |card| {
        errdefer std.debug.print("{s}\n", .{card});
        const told = try answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ deck, card }));
        try testing.expectApproxEqAbs(0, try last(told.results[0], "v(out)"), 1e-9);
        const fall = told.results[1];
        const at = for (fall.varnames, 0..) |name, column| {
            if (std.mem.eql(u8, name, "v(out)")) break column;
        } else return error.NoColumn;
        try testing.expectApproxEqAbs(1, fall.data[at], 1e-6);
        for (0..fall.npoints) |point| {
            const row = fall.data[point * fall.varnames.len ..][0..fall.varnames.len];
            try testing.expectApproxEqAbs(@exp(-row[0] / 1e-9), row[at], 1e-5);
        }
    }
    try testing.expectEqual(2, notes.rows.items.len);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "as in ngspice") != null);
    // Refused with both voltages: another than a source's, alone or in a chain, through a coil, or a controlled one's.
    for ([_][3][]const u8{
        .{ "v1 a 0 1.8\nr1 a 0 1k\n.ic v(a)=1.2\n", "v(a) at 1.2000 V", "at 1.8000 V" },
        .{ "v1 a 0 1\nv2 b a 2\nr1 b 0 1k\n.ic v(b)=2\n", "v(b) at 2.0000 V", "at 3.0000 V" },
        .{ "v1 a 0 1\nr1 a b 1k\nl1 b 0 1u\n.ic v(b)=0.5\n", "v(b) at 0.5000 V", "at 0.0000 V" },
        .{ "v1 a 0 1\nr1 a 0 1k\ne1 b 0 a 0 2\nr2 b 0 1k\n.ic v(b)=2\n", "v(b) at 2.0000 V", "a controlled source" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var refused: frontend.Notes = .init(testing.allocator);
        defer refused.deinit();
        try testing.expectError(error.Refused, answerWith(arena.allocator(), &refused, try std.mem.concat(arena.allocator(), u8, &.{ "clash\n", case[0], ".tran 1n 1u\n" })));
        for (case[1..]) |words| try testing.expect(std.mem.find(u8, refused.rows.items[0].text, words) != null);
    }
    const latch = "latch\nvdd vdd 0 1.8\nm1 q qb 0 0 n w=2u l=1u\nm2 qb q 0 0 n w=2u l=1u\nr1 vdd q 20k\nr2 vdd qb 20k\nc1 q 0 1f\nc2 qb 0 1f\n.model n nmos level=1 vto=0.5 kp=1m\n.tran 1p 1n\n";
    const low = (try answer(arena.allocator(), latch ++ ".ic v(q)=0.1 v(qb)=1.7\n")).results[0];
    const high = (try answer(arena.allocator(), latch ++ ".ic v(q)=1.7 v(qb)=0.1\n")).results[0];
    try testing.expectApproxEqRel(3.4409051035e-2, try last(low, "v(q)"), 1e-4);
    try testing.expectApproxEqRel(1.7999999638, try last(low, "v(qb)"), 1e-6);
    try testing.expectApproxEqRel(try last(low, "v(qb)"), try last(high, "v(q)"), 1e-9);
}

test "a coil that no resistance limits at rest is named with the source it shorts" {
    // Oracle: by hand, the loop put into each deck. Without an operating point the same circuits run, i = v t / L.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, []const u8 }{
        .{ "v1 a 0 1\nl1 a 0 1u\n", "l1 lies straight across v1" },
        .{ "v1 a 0 1\nl1 a 0 1u\nl2 b 0 1u\nr2 b 0 1\nk1 l1 l2 0.5\n", "l1 closes a loop" },
        .{ "v1 a 0 1\nl1 a b 1u\nv2 b 0 2\n", "l1 closes a loop of coils and sources alone, whose volts do not cancel" },
        .{ "v1 a 0 1\nr1 a b 1\nl1 b 0 1u\n", "" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        _ = try answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "loop\n", case[0], ".op\n" }));
        try testing.expectEqual(@as(usize, @intFromBool(case[1].len > 0)), notes.rows.items.len);
        if (case[1].len > 0) try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, case[1]));
    }
    const told = try answer(arena.allocator(), "loop\nv1 a 0 1\nl1 a 0 1u\n.tran 1n 10n uic\n");
    try testing.expectApproxEqRel(1e-2, try last(told.results[0], "i(l1)"), 1e-9);
}

test "under uic every node starts at zero, and a source's first step goes through a capacitor" {
    // Oracle: by hand, and ngspice 47 on the same decks within 1e-6. A high pass answers a step of 1 V with exp(-t / R C);
    // two equal capacitors halve it; an .ic holds what it names; a sine that starts at 1 V is a step of 1 V as well.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Case = struct { []const u8, f64 };
    for ([_]Case{
        .{ "v1 in 0 1\nc1 in out 1p\nr1 out 0 1k\n.tran 1p 1n uic\n", @exp(-1.0) },
        .{ "v1 0 in -1\nc1 in out 1p\nr1 out 0 1k\n.tran 1p 1n uic\n", @exp(-1.0) },
        .{ "v1 in 0 sin(1 0.5 1)\nc1 in out 1p\nr1 out 0 1k\n.tran 1p 1n uic\n", @exp(-1.0) },
        .{ "v1 in 0 1\nc1 in out 1p\nc2 out 0 1p\nr1 out 0 1g\n.tran 1p 1n uic\n", 0.5 },
        .{ "v1 in 0 1\nc1 in out 1p\nr1 out 0 1k\n.ic v(in)=1\n.tran 1p 1n uic\n", 0 },
        .{ "v1 in 0 1\nr1 in out 1k\nc1 out 0 1p\n.ic v(out)=0.4\n.tran 1p 1n uic\n", 1 - 0.6 * @exp(-1.0) },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const told = try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ "uic\n", case[0] }));
        try testing.expectEqual(.complete, told.statuses[0]);
        try testing.expectApproxEqAbs(case[1], try last(told.results[0], "v(out)"), 1e-3);
        // The source is at its value at time zero: nothing is seen to rise there.
        try testing.expectApproxEqRel(1, (try asks.at(told.results[0], "v(in)", 0)).re, 1e-14);
    }
}

test "under uic the row at time zero is the circuit just after it, however fast that is" {
    // Oracle: by hand. What a capacitor holds and a coil carries does not jump at time zero, a source's volts are there, and the rest follows from both:
    // also where a time constant, 1 ps in the second, is a tenth of the run's first step. A source that jumps onto capacitors in a row divides over
    // them, and what remains then flows through the resistor: `C1 v / R (C1 + C2)`, and no impulse. What the line through two steps of 1 fs leaves
    // out is `3 (1 fs / 1 ps)^2` of the swing.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, []const []const u8, []const f64 }{
        .{ "v1 a 0 2\nr1 a b 100\nc1 b 0 1p ic=0\n", &.{ "v(a)", "v(b)", "i(v1)" }, &.{ 2, 0, -0.02 } },
        .{ "v1 a 0 2\nr1 a b 1\nc1 b 0 1p\n", &.{ "v(a)", "v(b)", "i(v1)" }, &.{ 2, 0, -2 } },
        .{ "v1 a 0 2\nr1 a b 10\nc1 b 0 1p ic=1\n", &.{ "v(b)", "i(v1)" }, &.{ 1, -0.1 } },
        .{ "v1 a 0 2\nr1 a b 1k\nr2 b c 1k\nc1 c 0 1p\n.ic v(c)=0.5\n", &.{ "v(b)", "v(c)", "i(v1)" }, &.{ 1.25, 0.5, -0.75e-3 } },
        .{ "v1 a 0 2\nr1 a b 10\nl1 b 0 1n ic=0.1\n", &.{ "v(b)", "i(l1)" }, &.{ 1, 0.1 } },
        .{ "v1 a 0 1\nc1 a b 1p\nc2 b 0 1p\nr1 b 0 1k\n", &.{ "v(b)", "i(v1)" }, &.{ 0.5, -0.25e-3 } },
        .{ "v1 a 0 pulse(0 1 0 1n 1n 5n 20n)\nr1 a b 1k\nc1 b 0 1p\n", &.{ "v(a)", "v(b)" }, &.{ 0, 0 } },
        .{ "i1 0 a 1m\nr1 a 0 1k\nc1 a 0 1p ic=0.25\nd1 a b dd\nr2 b 0 1k\n.model dd d is=1e-14\n", &.{"v(a)"}, &.{0.25} },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const text = try std.mem.concat(arena.allocator(), u8, &.{ "uic\n", case[0], ".tran 10n 1u uic\n" });
        const told = (try answer(arena.allocator(), text)).results[0];
        try testing.expectEqual(0, told.data[0]);
        for (case[1], case[2]) |name, value| try testing.expectApproxEqAbs(value, (try asks.at(told, name, 0)).re, @max(1e-5 * @abs(value), 1e-5));
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const many = (try asks.answerBy(arena.allocator(), &notes, 4, text)).results[0];
        try testing.expectEqualSlices(f64, told.data[0..told.varnames.len], many.data[0..told.varnames.len]);
    }
    // One of two transients, beside an analysis at rest, and of a few columns.
    const told = try answer(arena.allocator(), "uic\nv1 a 0 2 ac 1\nr1 a b 100\nc1 b 0 1p\n.tran 10n 1u\n.ac lin 1 1k 1k\n.tran 10n 2u uic\n.save i(v1) v(b)\n");
    try testing.expectApproxEqRel(2, (try asks.at(told.results[0], "v(b)", 0)).re, 1e-6);
    try testing.expectApproxEqRel(-0.02, (try asks.at(told.results[2], "i(v1)", 0)).re, 1e-5);
}

test "under uic a junction that the given volts put far forward does not hold the run at its start" {
    // Oracle: by hand, 50 fF run down through a megohm, once the supply has risen under the diode, and through the diode itself,
    // `C dv/dt = -Is exp(v / Vt)`; and ngspice 47's mean of the last four periods of two rings at the same options. The drains of the second have junctions
    // as drawn, and take more than the ten iterations of a step to come down.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // From 1.45 V the diode's first step is found without a new beginning, at 2e-22 s, and the next one drowns in rounding.
    const spent = 0.0258649 * @log(50e-15 * 0.0258649 / (1e-14 * 10e-9));
    for ([_]struct { []const u8, f64 }{
        .{ "vdd vdd 0 2.5\nd1 a vdd dd\nr1 a 0 1meg\n.ic v(a)=2.5\n", 2.5 * @exp(-0.2) },
        .{ "d1 a 0 dd\nr1 a 0 1t\n.ic v(a)=2.5\n", spent },
        .{ "d1 a 0 dd\nr1 a 0 1t\n.ic v(a)=1.45\n", spent },
    }) |alone| {
        errdefer std.debug.print("{s}\n", .{alone[0]});
        const told = try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ "forward\n", alone[0], "ca a 0 50f\n.model dd d is=1e-14\n.tran 20p 10n uic\n" }));
        try testing.expectEqual(.complete, told.statuses[0]);
        try testing.expectApproxEqAbs(alone[1], try last(told.results[0], "v(a)"), 1e-3);
    }
    for ([_]struct { []const u8, []const u8, f64 }{
        .{
            "l=0.5u",     ".model n1 nmos level=1 vto=0.6 kp=100u lambda=0.02 tox=10n cgso=0.3n cgdo=0.3n\n.model p1 pmos level=1 vto=-0.6 kp=40u lambda=0.02 tox=10n cgso=0.3n cgdo=0.3n\n",
            8.083877e-10,
        },
        .{ "l=0.5u ad=2p as=2p pd=6u ps=6u", ".model n1 nmos level=14 version=4.8.2 vth0=0.45 toxe=5n u0=0.04\n.model p1 pmos level=14 version=4.8.2 vth0=-0.45 toxe=5n u0=0.012\n", 1.225179e-9 },
    }) |ring| {
        var text: std.Io.Writer.Allocating = .init(arena.allocator());
        try text.writer.writeAll("ring\nvdd vdd 0 2.5\n.ic v(a)=2.5\n.options reltol=1e-5\n.tran 4p 8n uic\n");
        for ([_][2][]const u8{ .{ "b", "a" }, .{ "c", "b" }, .{ "a", "c" } }, 0..) |ends, stage| {
            try text.writer.print("mp{d} {s} {s} vdd vdd p1 w=4u {s}\nmn{d} {s} {s} 0 0 n1 w=2u {s}\nc{d} {s} 0 20f\n", .{ stage, ends[0], ends[1], ring[0], stage, ends[0], ends[1], ring[0], stage, ends[0] });
        }
        try text.writer.writeAll(ring[1]);
        const told = try answer(arena.allocator(), text.written());
        try testing.expectEqual(.complete, told.statuses[0]);
        const wave = told.results[0];
        const width = wave.varnames.len;
        const column = for (wave.varnames, 0..) |name, at| {
            if (std.mem.eql(u8, name, "v(a)")) break at;
        } else unreachable;
        // The last five times it rose through half the supply.
        var rises: [5]f64 = @splat(0);
        for (1..wave.npoints) |point| {
            const before, const here = .{ wave.data[(point - 1) * width ..][0..width], wave.data[point * width ..][0..width] };
            if (before[column] >= 1.25 or here[column] < 1.25) continue;
            @memmove(rises[0..4], rises[1..5]);
            rises[4] = before[0] + (here[0] - before[0]) * (1.25 - before[column]) / (here[column] - before[column]);
        }
        try testing.expectApproxEqRel(ring[2], (rises[4] - rises[0]) / 4, 1e-3);
    }
}

test "under uic a memory cell ends in the state its .ic gives, however long the print step" {
    // Oracle: by hand a cell at rest stands at its supplies, and a run in steps of 10 ps, by ngspice 47 and by this program, says at which. Over a first step that is long against the
    // cell's own time every state is a solution: from 1 us on ngspice ends the second cell at 0 V for 1.8, and so did this one; the first, whose supply
    // is not named, stopped, or ended between its states when it began anew from volts of its models. The third is given 0.1 V from its balance.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const old = ".model nch nmos level=1 vto=0.45 kp=200u lambda=0.05 gamma=0.4 phi=0.8 tox=4n cgso=0.3n cgdo=0.3n cj=1m cjsw=0.2n\n.model pch pmos level=1 vto=-0.45 kp=80u lambda=0.05 gamma=0.4 phi=0.8 tox=4n cgso=0.3n cgdo=0.3n cj=1m cjsw=0.2n\n";
    const new = ".model nch nmos level=14 version=4.8.2 toxe=2n vth0=0.4\n.model pch pmos level=14 version=4.8.2 toxe=2n vth0=-0.4\n";
    const equal = "mp1 a b vdd vdd pch w=1u l=0.18u\nmn1 a b 0 0 nch w=2u l=0.18u\nmp2 b a vdd vdd pch w=1u l=0.18u\nmn2 b a 0 0 nch w=2u l=0.18u\nca a 0 1f\ncb b 0 1f\n";
    const unequal = "mp1 a b vdd vdd pch w=1u l=0.18u\nmn1 a b 0 0 nch w=6u l=0.18u\nmp2 b a vdd vdd pch w=3u l=0.18u\nmn2 b a 0 0 nch w=0.5u l=0.18u\nca a 0 1f\ncb b 0 20f\n";
    for ([_][4][]const u8{
        .{ old, equal, "v(a)=1.8 v(b)=0", "v(a)=0 v(b)=1.8" },
        .{ new, unequal, "v(a)=1.8 v(b)=0", "v(a)=0 v(b)=1.8" },
        .{ old, equal, "v(a)=0.95 v(b)=0.85", "v(a)=0.85 v(b)=0.95" },
    }) |cell| for ([_][]const u8{ "100p 5n", "100n 5u", "1u 50u", "100u 5m", "1 50" }) |span| for (cell[2..4], [_]f64{ 1.8, 0 }) |given, asked| {
        const text = try std.mem.concat(arena.allocator(), u8, &.{ "cell\nvdd vdd 0 1.8\n", cell[0], cell[1], ".ic ", given, "\n.tran ", span, " uic\n" });
        errdefer std.debug.print("{s}\n", .{text});
        const told = try answer(arena.allocator(), text);
        try testing.expectEqual(.complete, told.statuses[0]);
        try testing.expectApproxEqAbs(asked, try last(told.results[0], "v(a)"), 1e-2);
    };
}

test "under uic a run that finds its first step by a shorter one is not begun anew" {
    // Oracle: ngspice 47's last point. The first length fails here and a shorter one stands; begun cold at that failure instead, no length does. The smallest
    // form of a drawn deck, the one of 809 that such a rule cost.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "shorter\ns2 b a a 0 sw\nd3 a 0 dd\n.model dd d is=1e-14 cjo=1p tt=1n rs=3\n.model sw sw vt=0.3 vh=0.2 ron=20 roff=10meg\n.ic v(a)=1.348\n.tran 30p 6n uic\n");
    try testing.expectEqual(.complete, told.statuses[0]);
    try testing.expectApproxEqAbs(1.192799, try last(told.results[0], "v(a)"), 1e-3);
}

test "under uic nothing moves where every terminal of a device with nodes of its own is given one voltage" {
    // Oracle: no current without a voltage but a substrate's leak, a nanovolt here, and ngspice 47, which takes a device's volts from its outer nodes there
    // (`MOS1getic`). One alone keeps its nodes in the matrix, three alike are closed over them where their kernel has a block.
    // `research/models/given_start.py` asks every kind of the library, beside ngspice.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Case = struct { []const u8, []const u8, []const u8 };
    for ([_]Case{
        .{ "diode", "d! a! g! n", "d(is=1e-14 rs=100 cjo=1p)" },
        .{ "mos1", "m! a! g! s! s! n w=10u l=1u nrd=1 nrs=1", "nmos(level=1 vto=0.5 kp=100u tox=1e-8 rsh=70 cgdo=3e-10 cgso=3e-10)" },
        .{ "bsim4va", "m! a! g! s! s! n w=10u l=1u nrd=1 nrs=1", "nmos(level=14 version=4.8.2 toxe=3n rsh=70)" },
        .{ "gummel_poon", "q! a! g! s! n", "npn(is=1e-16 bf=100 rb=100 rc=50 re=1 cje=1p cjc=1p)" },
        .{ "jfet", "j! a! g! s! n", "njf(beta=1m vto=-2 rd=50 rs=50 cgs=1p cgd=1p)" },
        .{ "hfet2", "z! a! g! s! n l=1u w=10u", "nhfet(level=6 rd=60 rs=60)" },
    }) |case| for ([_][]const u8{ "1", "123" }) |copies| {
        errdefer std.debug.print("{s}, {d} alike\n", .{ case[0], copies.len });
        if (std.meta.stringToEnum(device.Kind, case[0]) == null) continue; // `-Dmodels=all` has it
        var deck: std.ArrayList(u8) = .empty;
        try deck.print(arena.allocator(), "given\nv1 sup 0 2\n.ic v(sup)=2\n.model n {s}\n.tran 1p 100p uic\n", .{case[2]});
        for (copies) |copy| for ([_][]const u8{ case[1], "\nr! sup a! 1k\nc! g! 0 5f\ncs! s! 0 5f\n.ic v(a!)=2 v(g!)=2 v(s!)=2\n" }) |lines| {
            try deck.appendSlice(arena.allocator(), try std.mem.replaceOwned(u8, arena.allocator(), lines, "!", &.{copy}));
        };
        const told = try answer(arena.allocator(), deck.items);
        try testing.expectEqual(.complete, told.statuses[0]);
        const result = told.results[0];
        for (result.varnames, 0..) |name, column| if (name[0] == 'v') {
            var row = column;
            while (row < result.data.len) : (row += result.varnames.len) try testing.expectApproxEqAbs(2, result.data[row], 1e-6);
        };
    };
}

test "under uic a resistance inside a device starts as one drawn outside whose inner end is given the outer volts" {
    // Oracle: ngspice 47's start, `MOS1getic` and its like: a device has the volts of its outer nodes, without a drop.
    // Drawn outside, with the inner ends given those volts, nothing is left for a rule to say. The devices conduct:
    // at one voltage everywhere a node put anywhere on the way would pass.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Case = struct { kind: []const u8, card: []const u8, inside: []const u8, within: []const u8, outside: []const u8 };
    for ([_]Case{
        .{ .kind = "diode", .card = "d(is=1e-14 cjo=1p tt=1n", .inside = "d1 g 0 n\n", .within = " rs=100", .outside = "rs g x 100\nd1 x 0 n\n.ic v(x)=0.9\n" },
        .{ .kind = "mos1", .card = "nmos(level=1 vto=0.5 kp=100u tox=1e-8 cgdo=3e-10 cgso=3e-10", .inside = "m1 d g 0 0 n w=10u l=1u\n", .within = " rd=70 rs=50", .outside = "rd d x 70\nrs y 0 50\nm1 x g y 0 n w=10u l=1u\n.ic v(x)=2 v(y)=0\n" },
        // Its channel conducts more at zero volts than either resistance.
        .{ .kind = "jfet", .card = "njf(beta=10m vto=-2 cgs=1p cgd=1p", .inside = "j1 d g 0 n\n", .within = " rd=50 rs=50", .outside = "rd d x 50\nrs y 0 50\nj1 x g y n\n.ic v(x)=2 v(y)=0\n" },
        .{ .kind = "gummel_poon", .card = "npn(is=1e-16 bf=100 cje=1p cjc=1p tf=10p", .inside = "q1 d g 0 n\n", .within = " rb=100 rc=50 re=1", .outside = "rc d x 50\nrb g y 100\nre z 0 1\nq1 x y z n\n.ic v(x)=2 v(y)=0.9 v(z)=0\n" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case.kind});
        if (std.meta.stringToEnum(device.Kind, case.kind) == null) continue; // `-Dmodels=all` has it
        const text = "conducts\nv1 sup 0 2\nr1 sup d 1k\nr2 sup g 10k\ncg g 0 1p\n.ic v(sup)=2 v(d)=2 v(g)=0.9\n.options reltol=1e-6\n.tran 1p 100p uic\n.model n {s}{s})\n{s}";
        const inside = try answer(arena.allocator(), try std.fmt.allocPrint(arena.allocator(), text, .{ case.card, case.within, case.inside }));
        const outside = try answer(arena.allocator(), try std.fmt.allocPrint(arena.allocator(), text, .{ case.card, "", case.outside }));
        try testing.expectEqual(.complete, inside.statuses[0]);
        for ([_][]const u8{ "v(d)", "v(g)" }) |name| try testing.expectApproxEqAbs(try last(outside.results[0], name), try last(inside.results[0], name), 1e-5);
    }
}

test "under uic a bipolar's excess phase and the traps and the heat of a level 2 JFET start at rest" {
    // Oracle: ngspice 47 on the same decks, the bipolars in steps of 0.02 and 0.1 ps, for its phase is a backward Euler step
    // and 2.2 mV off at the 1 ps the core takes here: `bjtload.c` has the forward current in both of its past values at the
    // first step (`cexbc`), `psmodel.c` the voltages and the power (`h = 0`). Empty at the start they are 6 mV, 0.61 V and 20 mV off after 100 ps.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const bipolar = "npn(is=1e-16 bf=100 rb=100 rc=50 re=1 cje=1p cjc=1p ";
    const Case = struct { kind: []const u8, card: []const u8, more: []const u8, element: []const u8, volts: []const u8, after: [2]f64 };
    for ([_]Case{
        .{ .kind = "gummel_poon", .card = bipolar, .more = "tf=10p ptf=30", .element = "q1", .volts = "0.85", .after = .{ 1.768399, 1.505268 } },
        .{ .kind = "gummel_poon", .card = bipolar, .more = "tf=100p ptf=30", .element = "q1", .volts = "0.85", .after = .{ 1.762476, 0.425495 } },
        .{ .kind = "jfet2", .card = "njf(level=2 beta=1m vto=-2 rd=50 rs=50 cgs=1p cgd=1p ", .more = "lfgam=0.05 hfgam=0.1 hfeta=0.05 taug=1n delta=0.1 taud=1n", .element = "j1", .volts = "0.3", .after = .{ 1.951536, 1.509135 } },
    }) |case| for ([_][]const u8{ "10p", "100p" }, case.after) |end, want| {
        errdefer std.debug.print("{s} {s}, {s}\n", .{ case.kind, case.more, end });
        if (std.meta.stringToEnum(device.Kind, case.kind) == null) continue; // `-Dmodels=all` has it
        const text = try std.fmt.allocPrint(arena.allocator(), "phase\nv1 sup 0 2\nr1 sup d 1k\ncg g 0 1p\n{s} d g 0 n\n.model n {s}{s})\n.ic v(sup)=2 v(d)=2 v(g)={s}\n.tran 1p {s} uic\n", .{ case.element, case.card, case.more, case.volts, end });
        try testing.expectApproxEqAbs(want, try last((try answer(arena.allocator(), text)).results[0], "v(d)"), 1e-3);
    };
}

test "a quantity of a small signal has its part in a formula, of a difference and on each side of a when" {
    // Oracle: by hand. At x = 2 pi f R C = 1 the capacitor has 0.5-0.5j of the source's 1, and the resistor 0.5+0.5j; and x / sqrt(1+x^2) is 1 / (1+x^2)
    // where x^2 is the golden ratio less one. `.print ac vdb(a,b)` of ngspice 47 says the same; its `.meas` reads no pair.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    const text = "parts\nv1 a 0 ac 1\nr1 a b 1k\nc1 b 0 1n\n.ac dec 1000 100k 200k\n";
    const quarter = std.math.pi / 4.0;
    const cases = [_]struct { []const u8, f64 }{
        .{ "vdb(b)", -3.0103 },                   .{ "vdb(a,b)", -3.0103 },      .{ "vm(a,b)", @sqrt(0.5) },
        .{ "vp(a,b)", quarter },                  .{ "vp(0,b)", 3 * quarter },   .{ "vi(a,b)", 0.5 },
        .{ "v(a,b)", 0.5 },                       .{ "par('vdb(b)')", -3.0103 }, .{ "par('vm(b)*2+vi(b)')", @sqrt(2.0) - 0.5 },
        .{ "par('vp(a,b)-vp(b)')", 2 * quarter }, .{ "par('v(b)+vr(a)')", 1.5 },
    };
    var deck_text: std.ArrayList(u8) = .empty;
    try deck_text.appendSlice(arena.allocator(), text);
    for (cases, 0..) |case, k| try deck_text.appendSlice(arena.allocator(), try std.fmt.allocPrint(arena.allocator(), ".meas ac y{d} find {s} at=159154.9431\n", .{ k, case[0] }));
    try deck_text.appendSlice(arena.allocator(), ".meas ac equal when vm(a,b)=vr(b)\n");
    const told = try answerWith(arena.allocator(), &notes, deck_text.items);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", deck_text.items);
    defer deck.deinit();
    const cards = try deck.measures(arena.allocator(), &notes, .{});
    const values = try arena.allocator().alloc(f64, cards.len);
    output.measureValues(cards, .ac, told.results[0], values);
    for (cases, values[0..cases.len]) |case, value| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectApproxEqAbs(case[1], value, 1e-4);
    }
    try testing.expectApproxEqRel(159154.9431 * @sqrt(@sqrt(1.25) - 0.5), values[cases.len], 1e-4);
}

test "measurements are read as ngspice reads them" {
    // Oracle: a ramp of 1 V in 1 s from 1 s on, by hand; what each prints is the output layer's, tested there.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck",
        \\ramp
        \\.param half=0.5
        \\v1 a 0 pwl(0 0 1 0 2 1 3 1)
        \\v2 b 0 0.25
        \\r1 a 0 1
        \\r2 b 0 1
        \\.tran 0.01 3 0 0.01
        \\.meas tran t50 when v(a)={half} rise=1
        \\.meas tran both when v(a)=v(b) cross=last
        \\.meas tran delay trig v(a) val=0.25 rise=1 targ v(a) val='half+0.25' rise=1
        \\.meas tran at find v(a) at=1.75
        \\.meas tran least min v(a,b)
        \\.meas tran whole integ v(a) from=1 to=2
        \\.meas tran twice param='2*(t50+delay)^2/half'
        \\.meas tran more max par('v(a)*2-v(b)')
        \\.meas tran near find v(a) at='t50+0.1'
        \\.meas tran again when v(a)='delay/2' rise=1
    );
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    const told = try deck.simulate(&memory, arena.allocator(), testing.io, &pool, &notes, &machine, Unpinned{});
    const cards = try deck.measures(arena.allocator(), &notes, .{});
    const values = try arena.allocator().alloc(f64, cards.len);
    output.measureValues(cards, .tran, told.results[0], values);
    for ([_]f64{ 1.5, 1.25, 0.5, 0.75, -0.25, 0.5, 16, 1.75, 0.6, 1.25 }, values, cards) |wanted, value, card| {
        errdefer std.debug.print("{s}\n", .{card.name});
        try testing.expectApproxEqAbs(wanted, value, 1e-3);
    }
}

test "a noise is measured at a frequency and over its band" {
    // Oracle: by hand. The noise of 1 kilohm at 27 degrees is the root of 4 k T R, 4.0713722 nV a root hertz, at every
    // frequency, and over a band of B hertz that times the root of B. Behind a divider by two the input's is twice the output's,
    // whose resistance is 500 ohm. Over all frequencies a capacitor of 1 pF has the root of k T / C, 64.374 uV, whatever R is.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const root = @sqrt(4 * 1.380649e-23 * 300.15 * 1e3);
    const Case = struct { deck: []const u8, wanted: []const f64, within: f64 };
    for ([_]Case{
        .{ .deck = "one\nv1 a 0 dc 0 ac 1\nr1 a b 1k\n.noise v(b) v1 dec 5 1k 100k\n.meas noise low find onoise_spectrum at=1k\n.meas noise mid find onoise_spectrum at=33k\n.meas noise part find onoise_total at=10k\n" ++
            ".meas noise all find onoise_total\n.meas noise same max ONOISE_TOTAL\n.meas noise own find onoise_r1 at=2k\n", .wanted = &.{ root, root, root * @sqrt(9e3), root * @sqrt(99e3), root * @sqrt(99e3), root }, .within = 1e-6 },
        .{ .deck = "half\nv1 a 0 dc 0 ac 1\nr1 a b 1k\nr2 b 0 1k\n.noise v(b) v1 lin 1 10k 10k\n.meas noise out find onoise_spectrum at=10k\n.meas noise in find inoise_spectrum at=10k\n.meas noise twice param='2*out'\n", .wanted = &.{ root * @sqrt(0.5), root * @sqrt(2.0), root * @sqrt(2.0) }, .within = 1e-6 },
        .{ .deck = "band\nv1 a 0 dc 0 ac 1\nr1 a b 1k\nc1 b 0 1p\n.noise v(b) v1 dec 200 1 1t\n.meas noise all find onoise_total\n.meas noise low find onoise_spectrum at=1\n.meas noise corner when onoise_spectrum='low*0.70710678'\n.meas noise there when onoise_spectrum=2.8788949n\n", .wanted = &.{ @sqrt(1.380649e-23 * 300.15 / 1e-12), root, 1.0 / (2.0 * std.math.pi * 1e-9), 1.0 / (2.0 * std.math.pi * 1e-9) }, .within = 1e-3 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case.deck});
        const told = try asks.answer(arena.allocator(), case.deck);
        const values = try arena.allocator().alloc(f64, case.wanted.len);
        output.measureValues(told.measures[0], .noise, told.results[0], values);
        for (case.wanted, values) |wanted, value| try testing.expectApproxEqRel(wanted, value, case.within);
        // The total is the plot's own.
        if (told.results.len > 1) for (told.measures[0], values) |card, value| if (std.mem.eql(u8, card.name, "all")) try testing.expectApproxEqRel((try asks.at(told.results[1], "onoise_total", 0)).re, value, 1e-12);
    }
    // One frequency has no band; nothing is silent about it, nor about a name no noise has, or a deck without a noise.
    var said: std.Io.Writer.Allocating = .init(arena.allocator());
    const single = try asks.answer(arena.allocator(), "one\nv1 a 0 dc 0 ac 1\nr1 a b 1k\n.noise v(b) v1 lin 1 1k 1k\n.meas noise all find inoise_total\n.meas noise wrong find v(b) at=1k\n");
    try single.printMeasures(&said.writer);
    try testing.expectEqualStrings("\n  Measurements for Noise Analysis\n\n\nError: measure  all : out of interval\n\nError: measure  wrong : no such vector\n", said.written());
    for ([_][]const u8{ ".op\n.meas noise low find onoise_spectrum at=1k\n", ".noise v(b) v1 dec 5 1k 100k\n.meas noise low find onoise_spectrum\n", ".noise v(b) v1 dec 5 1k 100k\n.meas noise low find gain at=1k\n" }, [_][]const u8{ "nothing to measure: the deck has no .noise", "where: 'at=' or 'when'", "what follows is 'at=' or 'when'" }) |cards, word| {
        var notes: frontend.Notes = .init(gpa);
        defer notes.deinit();
        _ = asks.answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "one\nv1 a 0 dc 0 ac 1\nr1 a b 1k\n", cards })) catch |err| try testing.expectEqual(error.Refused, err);
        try testing.expectEqualStrings(word, notes.rows.items[0].text);
    }
    // A Monte Carlo has it as a column, and lets go of the plots that were measured.
    const scattered = try asks.answer(arena.allocator(), "many\nv1 a 0 dc 0 ac 1\nr1 a b {agauss(1k,10,1)}\n.noise v(b) v1 dec 5 1k 100k\n.meas noise all find onoise_total\n.mc 5\n");
    try testing.expectEqual(1, scattered.results.len);
    try testing.expectApproxEqRel(root * @sqrt(99e3), (try asks.at(scattered.results[0], "all", 0)).re, 0.05);
}

test "a node no DC current reaches stands where its charge puts it, and the deck's user is told its name" {
    // Oracle: between capacitors, and between two current sources of one size that a capacitor
    // starts at 0 V, by hand (ngspice 47 agrees to 3e-6 V). The gate of the inverter, whose own
    // charge counts: ngspice 47's transient from zero with both supplies ramped to 1.2 V in 1 ns,
    // at 200 ns and reltol 1e-6 by either method: v(g) 0.59070106, v(out) 0.0575035. (Its own
    // operating point has 0.59045: it starts from where its source stepping gave up.)
    const gate =
        \\gate
        \\.model n nmos(level=54 toxe=1.8e-9 toxp=1.5e-9 toxm=1.8e-9 vth0=0.3 k1=0.5 k2=-0.1 vsat=1.5e5 u0=300 ua=1e-9 ub=1e-18 uc=-4.6e-11 rdsw=200 nfactor=1.5 voff=-0.1 cdsc=0 cdscd=0)
        \\.model p pmos(level=54 toxe=1.8e-9 toxp=1.5e-9 toxm=1.8e-9 vth0=-0.35 k1=0.5 k2=-0.1 vsat=1.2e5 u0=100 rdsw=400)
        \\v0 vdd 0 1.2
        \\v1 in 0 1.2
        \\c1 in g 2f
        \\c2 g 0 1f
        \\m0 out g vdd vdd p w=8e-07 l=1e-07 ad=2e-13 as=2e-13 pd=2.1e-06 ps=2.1e-06
        \\m1 out g 0 0 n w=4e-07 l=1e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06
        \\cl out 0 1f
        \\
    ;
    const sources = "sources\ni1 0 a 1m\ni2 a b 1m\nr1 b 0 1k\n";
    const divider = "divider\nv1 in 0 1\nr1 in 0 1k\nc1 in x 1p\nc2 x 0 1p\n";
    const Case = struct { deck: []const u8, node: []const u8, volts: []const struct { []const u8, f64 }, line: u32 };
    for ([_]Case{
        .{ .deck = gate ++ ".op\n", .node = " g:", .volts = &.{ .{ "v(g)", 0.59070106 }, .{ "v(out)", 0.0575035 } }, .line = 11 },
        // What Newton leaves of each step at such a tolerance is 4e-6 V here, unless the next makes it up.
        .{ .deck = gate ++ ".options reltol=0.03\n.op\n", .node = " g:", .volts = &.{ .{ "v(g)", 0.59070106 }, .{ "v(out)", 0.0575035 } }, .line = 12 },
        .{ .deck = divider ++ ".op\n", .node = " x:", .volts = &.{.{ "v(x)", 0.5 }}, .line = 6 },
        .{ .deck = divider ++ ".tran 1p 2n\n", .node = " x:", .volts = &.{.{ "v(x)", 0.5 }}, .line = 6 },
        .{ .deck = divider ++ ".dc v1 0 2 0.5\n", .node = " x:", .volts = &.{.{ "v(x)", 1 }}, .line = 6 },
        .{ .deck = sources ++ "c1 a 0 1p\n.op\n", .node = " a:", .volts = &.{ .{ "v(a)", 0 }, .{ "v(b)", 1 } }, .line = 6 },
        .{ .deck = sources ++ ".op\n", .node = " a:", .volts = &.{}, .line = 5 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case.deck});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const answers = try answerWith(arena.allocator(), &notes, case.deck);
        try testing.expectEqual(case.volts.len != 0, answers.statuses[0] == .complete);
        for (case.volts) |want| try testing.expectApproxEqAbs(want[1], try last(answers.results[0], want[0]), 1e-6);
        try testing.expectEqual(1, notes.rows.items.len);
        try testing.expectEqual(case.line, notes.rows.items[0].line);
        try testing.expectEqual(frontend.Code.unsettled, notes.rows.items[0].code);
        try testing.expect(std.mem.find(u8, notes.rows.items[0].text, case.node) != null);
    }
}

test "the output resistance of a current is that of the loop it flows in" {
    // Oracle: by hand. The ammeter stands behind 3 k and, with the input at rest, 1 k beside 2 k: 3666.67 Ohm.
    // The input sees 1 k and 2 k beside 3 k. ngspice 47 prints 1e20 for every current's.
    const deck =
        \\ammeter
        \\vin in 0 1
        \\r1 in out 1k
        \\r2 out 0 2k
        \\r3 out a 3k
        \\vm a 0 0
        \\.tf i(vm) vin
        \\
    ;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const answers = try answer(arena.allocator(), deck);
    for (answers.results[0].data, [3]f64{ 1200.0 / 2200.0 / 3000.0, 3000 + 2000.0 / 3.0, 2200 }) |got, wanted| try testing.expectApproxEqRel(wanted, got, 1e-9);
}

test "a nodeset picks the state a latch is swept in, as it picks its operating point's" {
    // Oracle: ngspice 47 on this deck, `.dc` and `.op`: the first point has the nodesets and every
    // later one starts from the point before (`dctrcurv.c`). 201 points are three pieces. The gain
    // is ngspice's `.ac` at 1 Hz; the pole is -1 / R C by hand, R the gain over the megohm's current.
    const latch =
        \\latch
        \\.model n nmos level=1 vto=0.5 kp=100u
        \\.model p pmos level=1 vto=-0.5 kp=40u
        \\vdd vdd 0 1.8
        \\vin in 0 0
        \\mp1 q qb vdd vdd p w=2u l=1u
        \\mn1 q qb 0 0 n w=1u l=1u
        \\mp2 qb q vdd vdd p w=2u l=1u
        \\mn2 qb q 0 0 n w=1u l=1u
        \\rl q in 1meg
        \\cq q 0 1p
        \\
    ;
    for ([_]struct { []const u8, f64, f64 }{ .{ ".nodeset v(q)=1.8 v(qb)=0\n", 1.782744, 1.786598 }, .{ ".nodeset v(q)=0 v(qb)=1.8\n", 1.381679e-8, 3.057016e-3 } }) |case| for ([_][]const u8{ ".dc vin 0 0.4 0.002\n", ".op\n" }, 0..) |analysis, k| {
        errdefer std.debug.print("{s}{s}\n", .{ case[0], analysis });
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const result = (try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ latch, case[0], analysis }))).results[0];
        const column = for (result.varnames, 0..) |name, at| (if (std.mem.eql(u8, name, "v(q)")) break at) else return error.NoColumn;
        try testing.expectApproxEqAbs(case[1], result.data[column], 2e-6);
        try testing.expectApproxEqAbs(if (k == 0) case[2] else case[1], try last(result, "v(q)"), 4e-6);
    };
    for ([_]struct { []const u8, f64 }{ .{ ".nodeset v(q)=1.8 v(qb)=0\n", 9.650694e-3 }, .{ ".nodeset v(q)=0 v(qb)=1.8\n", 7.633588e-3 } }) |case| for ([_][]const u8{ ".tf v(q) vin\n", ".sens v(q)\n", ".pz in 0 q 0 vol pz\n" }, 0..) |analysis, k| {
        errdefer std.debug.print("{s}{s}\n", .{ case[0], analysis });
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const found = (try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ latch, case[0], analysis }))).results[0].data;
        const want = if (k == 2) -1 / (case[1] * 1e6 * 1e-12) else case[1];
        try testing.expectApproxEqRel(want, found[if (k == 1) 1 else 0], 1e-6);
    };
}

test "an edge of a tenth of a nanosecond is walked over in runs of twenty and of fifty seconds, with the pulse in the wave" {
    // Oracle: by hand, 50 ohm and 1 pF, 0.05 ns, follow a pulse that stands at 1 V for 0.4 ns within exp(-8) of it, and end at its
    // low, 0 V. In the longer run the edge is ten of the shortest steps, and corners that near are one. ngspice 47 steps over
    // the pulse in both and has 0 V all the way. 20 mA through the 50 ohm make the same pulse of a current source.
    for ([_]struct { []const u8, []const u8, usize }{
        .{ "v1 s 0 pulse(0 1 1n 0.1n 0.1n 0.4n 1e6)\nr1 s a 50\nc1 a 0 1p\n.tran 0.4 20\n", "", 0 },
        .{ "v1 s 0 pulse(0 1 1n 0.1n 0.1n 0.4n 1e6)\nr1 s a 50\nc1 a 0 1p\n.tran 1 50\n", "e-9 s, where v1 has an edge", 1 },
        .{ "i1 0 a pulse(0 20m 1n 0.1n 0.1n 0.4n 1e6)\nr1 a 0 50\nc1 a 0 1p\n.tran 1 50\n", "e-9 s, where i1 has an edge", 1 },
    }) |case| {
        const cards, const words, const said = case;
        errdefer std.debug.print("{s}\n", .{cards});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const answers = try answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "edge\n", cards }));
        try testing.expectEqual(.complete, answers.statuses[0]);
        const wave = answers.results[0];
        const volts = for (wave.varnames, 0..) |name, column| (if (std.mem.eql(u8, name, "v(a)")) break column) else return error.NoColumn;
        var peak: f64 = 0;
        for (0..wave.npoints) |point| peak = @max(peak, wave.data[point * wave.varnames.len + volts]);
        try testing.expectApproxEqAbs(@as(f64, 1), peak, 1e-2);
        try testing.expectApproxEqAbs(@as(f64, 0), try last(wave, "v(a)"), 1e-3);
        // Twice what a run of 10 s takes, 118.
        try testing.expect(wave.npoints <= 236);
        // What the longer runs could not resolve they say once, by the source's name; the shorter has nothing to say.
        try testing.expectEqual(said, notes.rows.items.len);
        for (notes.rows.items) |note| for ([_][]const u8{ "at 1.0", words, "a smaller longest step" }) |part| try testing.expect(std.mem.find(u8, note.text, part) != null);
    }
}

test "what a long run walked over is told with how often, and that the rest may be wrong" {
    // Oracle: by hand. Ten packets of charge, each a hundred ps wide with edges of ten, 0.1 s apart, in a run whose shortest step is
    // 10 ps: 1 V in all on 1 pF, and it stands at the first. Four bits into a coil and 20 pF, 0 V at the end, take it twice on ngspice's steps. The
    // load draws the root of its own node and stops the run at 1.9 ns, when the edge at 1 ns has been walked over: no switch is there.
    var packets: std.ArrayList(u8) = .empty;
    defer packets.deinit(testing.allocator);
    try packets.appendSlice(testing.allocator, "packets\ni1 0 b pwl(0 0");
    for (0..10) |k| {
        const at = 0.1 * @as(f64, @floatFromInt(k)) + 1e-9;
        try packets.print(testing.allocator, " {e} 0 {e} 1m {e} 1m {e} 0", .{ at, at + 1e-11, at + 1e-10, at + 1.1e-10 });
    }
    try packets.appendSlice(testing.allocator, ")\nc1 b 0 1p\nr1 b 0 1e18\n.tran 1 50\n");
    const load = "load\nv1 s 0 pulse(0 1 1n 0.1n 0.1n 0.4n 1e6)\nr1 s a 50\nc1 a 0 1p\nb1 a 0 i=sqrt(v(a))*1m\n.tran 1 50\n";
    const all = [_][]const u8{ "at 1.0", "may be wrong", "a smaller longest step" };
    for ([_]struct { []const u8, []const []const u8, ?[]const u8, f64 }{
        .{ packets.items, &.{ "where i1 has an edge", "shortest step, 1e-11 s" }, null, 1 },
        .{ "bits\nv1 s 0 pwl(0 0 1n 0 2n 1 10n 1 11n 0 20n 0 21n 1 30n 1 31n 0)\nr1 s a 50\nl1 a c 50n\nc1 c 0 20p\nr2 c b 1m\nr3 b 0 1k\n.tran 6 300\n.options trtol=7\n", &.{ "where v1 has an edge", "shortest step, 6e-11 s", "So it was 2 times" }, null, 0 },
        .{ load, &.{ "where v1 has an edge", "shortest step, 1e-11 s" }, "v(a) still moved most. A shorter run or a smaller longest step", 0 },
    }) |case| {
        const deck, const words, const stopped, const volts = case;
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const answers = try answerWith(arena.allocator(), &notes, deck);
        errdefer for (notes.rows.items) |note| std.debug.print("{d}: {s}\n", .{ note.line, note.text });
        try testing.expectEqual(stopped == null, answers.statuses[0] == .complete);
        if (stopped == null) try testing.expectApproxEqAbs(volts, try last(answers.results[0], "v(b)"), 1e-3);
        try testing.expectEqual(@as(usize, if (stopped == null) 1 else 2), notes.rows.items.len);
        if (stopped) |part| try testing.expect(std.mem.find(u8, notes.rows.items[0].text, part) != null);
        for ([_][]const []const u8{ &all, words }) |parts| for (parts) |part| try testing.expect(std.mem.find(u8, notes.rows.items[notes.rows.items.len - 1].text, part) != null);
    }
}

test "a packet of charge counts whole in a long run, however narrow" {
    // Oracle: by hand. A current that brings 1 pC onto 1 pF leaves 1 V there, whatever its width, its edges and its time. The run's
    // shortest step is 10 ps, and the widths go from one of them to a hundred (docs/DECISIONS.md SC23).
    for ([_]f64{ 1e-9, 3.0000001, 25, 49.99 }) |start| for ([_]f64{ 1, 2, 3, 5, 8, 12, 20, 30, 50, 100 }) |width| for ([_]f64{ 0.01, 0.1, 0.5, 1 }) |share| {
        const wide = width * 1e-11;
        const edge = share * wide;
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        // Up in an edge, down in one, as much charge as the width at full height: with a share of 1 a triangle.
        const top = if (share < 1) try std.fmt.allocPrint(arena.allocator(), " {e} {e}", .{ start + edge, 1e-12 / wide }) else "";
        const deck = try std.fmt.allocPrint(arena.allocator(), "packet\ni1 0 b pwl(0 0 {e} 0{s} {e} {e} {e} 0)\nc1 b 0 1p\nr1 b 0 1e18\n.tran 1 50\n", .{ start, top, start + wide, 1e-12 / wide, start + wide + edge });
        errdefer std.debug.print("start {e}, {d} shortest steps wide, edges {d} of that\n", .{ start, width, share });
        const answers = try answerWith(arena.allocator(), &notes, deck);
        const volts = try last(answers.results[0], "v(b)");
        errdefer std.debug.print("{d} V\n", .{volts});
        try testing.expectApproxEqAbs(@as(f64, 1), volts, 0.02);
        // Nothing is said of one whose corners are twenty shortest steps apart, for which the clock does nothing special.
        if (share * width >= 20) try testing.expectEqual(0, notes.rows.items.len);
    };
}

test "a steep pulse that comes again after long rests brings each time what it brought the first, and one at time zero no more" {
    // Oracle: by hand. A coil of 1.06669665 nH under a hundred pulses of 1 V, each 10.66696656 ps in all, has 1 A after them, for 1 V s is
    // 1 / L amperes; a last digit of the time on the edge, held for the rest of milliseconds before it, made 3.17 (docs/DECISIONS.md
    // SC24). A packet of 1 pC with edges of three tenths of its width that begins at time 0 leaves 1 V on 1 pF, as one that begins later.
    for ([_]struct { []const u8, []const u8, f64 }{
        .{ "coil\nv1 s 0 pulse(0 1 0.0030000000000000001 3.20009e-12 3.20009e-12 7.46687656e-12 0.01)\nl1 s 0 1.06669665e-09 ic=0\nr1 s 0 1e9\n.tran 0.005 1 uic\n", "i(l1)", 1 },
        .{ "zero\ni1 0 b pwl(0 0 7.0755890306104409e-12 0.0423992969 2.3585296768701471e-11 0.0423992969 3.066088579931191e-11 0)\nc1 b 0 1p\nr1 b 0 1e18\n.tran 0.2 10\n", "v(b)", 1 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        try testing.expectApproxEqAbs(case[2], try last((try answer(arena.allocator(), case[0])).results[0], case[1]), 0.01);
    }
}

test "times that are no numbers beside each other are refused by the card, or by the line that asks for them" {
    // Oracle: by hand, the table of docs/DECISIONS.md SC21; the test of `policy.isSteppable` holds the runs that would take too long here.
    for ([_]struct { []const u8, []const u8 }{
        .{ ".tran 1n 1e-300\n", "steps of 2e-302 s" },
        .{ ".tran 1e-300 1u\n", "steps of 1e-300 s" },
        .{ ".tran 1n 1u 0 1e-300\n", "steps of 1e-300 s" },
        .{ "t9 a 0 b 0 z0=50 td=1e-300\nr9 b 0 50\n.tran 1n 1u\n", "t9 has a delay of 1e-300 s" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const deck = try std.mem.concat(arena.allocator(), u8, &.{ "times\nv1 a 0 sin(0 1 1meg)\nr1 a 0 1k\n", case[0] });
        if (answerWith(arena.allocator(), &notes, deck)) |_| return error.NotRefused else |_| {}
        const said = notes.rows.items[notes.rows.items.len - 1].text;
        errdefer std.debug.print("{s}\n", .{said});
        try testing.expect(std.mem.find(u8, said, case[1]) != null);
    }
    // An ordinary run goes on.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ordinary = try answer(arena.allocator(), "ordinary\nv1 a 0 sin(0 1 1)\nr1 a 0 1k\n.tran 1m 1 0 1m\n");
    try testing.expectEqual(.complete, ordinary.statuses[0]);
}

test "a transient that gives up says when, how little its last steps brought, and which node moved most" {
    // Oracle: by hand. The switch closes at 0.5 V, which the source passes at 5 ns, and its closing pulls `b` under where it opens;
    // `quiet` hangs on nothing that moves. The load draws the root of its own node, which has no charge left at 1 us, and there
    // the ramp of `s` moves more than `a`, but a source gives it. ngspice 47 says "Timestep too small" and its time. No switch is
    // spoken of where the deck has none; beside one that rests, `s1`, it may be the cause.
    const Case = struct { []const u8, u32, []const []const u8 };
    for ([_]Case{
        .{ "switch\nv1 a 0 pwl(0 0 10n 1)\nr1 a b {rr}\ns1 b 0 b 0 sw\n.model sw sw vt=0.3 vh=0.2 ron=20 roff=10meg\nv2 quiet 0 5\nr2 quiet 0 1k\n.param rr=1\n.tran 0.1n 20n\n.step param rr list 380\n", 9, &.{ "time step too small at 5.0", "e-9 s in the run with rr=380, for the last 10,000 steps together advanced only ", "e-17 s. s1 turns there without rest" } },
        // A run of 1 ms goes some six shortest steps a point there, over the limit on creeping: the switch's own row ends it (SC22).
        .{ "slower\nv1 a 0 pwl(0 0 0.5m 1)\nr1 a b 380\n.subckt gate n\nsx n 0 n 0 sw\n.ends\nx1 b gate\n.model sw sw vt=0.3 vh=0.2 ron=20 roff=10meg\n.tran 5u 1m\n", 9, &.{ "time step too small at 2.5", "e-4 s", "sx", " turns there without rest" } },
        .{ "load\nv1 s 0 pwl(0 1 1u 0 3u 0)\nr1 s a 1k\nc1 a 0 1p\nb1 a 0 i=sqrt(v(a))*1m\n.tran 10n 3u\n", 6, &.{ "time step too small at 1.0", "e-6 s. v(a) still moved most: a current or a charge may jump there", "cshunt" } },
        .{ "beside\nv1 s 0 pwl(0 1 1u 0 3u 0)\nr1 s a 1k\nc1 a 0 1p\nb1 a 0 i=sqrt(v(a))*1m\ns1 s 0 far 0 sw\nv2 far 0 0\n.model sw sw vt=0.3 vh=0.2 ron=1k roff=10meg\n.tran 10n 3u\n", 9, &.{"v(a) still moved most: there may be a switch that undoes itself"} },
    }) |case| {
        const deck, const line, const parts = case;
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const answers = try answerWith(arena.allocator(), &notes, deck);
        try testing.expect(answers.statuses[0] != .complete);
        // No state is steady past 5 ns, so the switch's run ends there and does not go on for ever (docs/DECISIONS.md SC19).
        try testing.expect(answers.results[0].npoints < 200_000);
        errdefer for (notes.rows.items) |note| std.debug.print("{d}: {s}\n", .{ note.line, note.text });
        try testing.expectEqual(1, notes.rows.items.len);
        try testing.expectEqual(line, notes.rows.items[0].line);
        for (parts) |part| try testing.expect(std.mem.find(u8, notes.rows.items[0].text, part) != null);
    }
}

test "a ring that a long run resolves with twenty steps a period dies by its own resistance, not by the steps" {
    // Oracle: by hand. A tank of 1 GHz with R C = 1.592 ns, struck for half a nanosecond: from then on its height falls as
    // exp(-t / 2 R C), whatever struck it, so between two whole nanoseconds 3 ns apart by exp(-3 / 3.183) = 0.390. In a run of
    // 50 s at reltol 1e-6 every step is one the error refuses at the shortest length (docs/DECISIONS.md SC20).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const found = (try answer(arena.allocator(), "tank\ni1 0 a pulse(0 1m 1n 0.1n 0.1n 0.4n 1e6)\nl1 a 0 1.59155n\nc1 a 0 15.9155p\nr1 a 0 100\n.options reltol=1e-6\n.tran 1 50\n")).results[0];
    const columns = found.varnames.len;
    const volts = for (found.varnames, 0..) |name, column| (if (std.mem.eql(u8, name, "v(a)")) break column) else return error.NoColumn;
    var heights: [2]f64 = @splat(0);
    for (0..found.npoints) |point| for (&heights, [_]f64{ 2e-9, 5e-9 }) |*height, from| {
        const time = found.data[point * columns];
        if (time >= from and time < from + 1e-9) height.* = @max(height.*, @abs(found.data[point * columns + volts]));
    };
    try testing.expect(heights[0] > 1e-3);
    try testing.expectApproxEqRel(@as(f64, 0.390), heights[1] / heights[0], 0.05);
}

test "an edge far shorter than a step starts where the deck says, whatever the length of the run" {
    // Oracle: by hand, a source that jumps through a resistor onto a capacitor, `rc` its time constant: nothing before
    // the jump, 1 - exp(-t / rc) after it. The edge is 1 ps in a run of 1 s, then one rounding of its time long.
    // ngspice 47 is up to 12 mV from it on the first deck's steps, and lands on the jump too.
    for ([_]struct { []const u8, f64, f64 }{
        .{ "edge\nv1 a 0 pulse(0 1 0.5 1p 1p 2 10)\nr1 a b 1k\nc1 b 0 20u\n.tran 20m 1\n", 0.5, 20e-3 },
        .{ "jump\nv1 a 0 pwl(0 0 1e-9 0 1.0000000000000002e-9 1 3n 1)\nr1 a b 1k\nc1 b 0 1p\n.tran 0.02n 3n\n", 1e-9, 1e-9 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const found = (try answer(arena.allocator(), case[0])).results[0];
        const columns = found.varnames.len;
        const volts = for (found.varnames, 0..) |name, column| (if (std.mem.eql(u8, name, "v(b)")) break column) else return error.NoColumn;
        var landed = false;
        for (0..found.data.len / columns) |point| {
            const time = found.data[point * columns];
            landed = landed or time == case[1];
            const after = time - case[1];
            const wanted: f64 = if (after <= 0) 0 else 1 - @exp(-after / case[2]);
            try testing.expectApproxEqAbs(wanted, found.data[point * columns + volts], if (after <= 0) @as(f64, 1e-9) else 0.015);
        }
        try testing.expect(landed);
    }
}

test "a transfer function from a current source has the impedance it sees, and an output its own name" {
    // Oracle: by hand. The source sees 500 ohm behind it and 1k + 3k before it, whatever its number, which only the gain has;
    // the current into 2k beside 1k takes a third of what 1k + 1k || 2k lets through a volt, and flows in a loop of 2k + 1k || 1k.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const driven = (try answer(arena.allocator(), "driven\ni1 c a 1m m=2\nr3 c 0 500\nr1 a b 1k\nr2 b 0 3k\n.tf v(b) i1\n")).results[0];
    try testing.expectApproxEqRel(@as(f64, 6e3), try last(driven, "transfer_function"), 1e-9);
    try testing.expectApproxEqRel(@as(f64, 4.5e3), try last(driven, "i1#input_impedance"), 1e-9);
    const felt = (try answer(arena.allocator(), "felt\nv1 a 0 1\nr1 a b 1k\nr2 b 0 1k\nv2 b c 0\nr3 c 0 2k\n.tf i(v2) v1\n")).results[0];
    try testing.expectApproxEqRel(@as(f64, 2e-4), try last(felt, "transfer_function"), 1e-9);
    try testing.expectApproxEqRel(@as(f64, 2.5e3), try last(felt, "output_impedance_at_i(v2)"), 1e-9);
}

test "every kind of card behind a point that is not found says so, and none crashes" {
    // Oracle: by hand. The one conductance at x is zero where the clock rests, and a nanoampere flows in: it has no point.
    const deck = "none\ni1 0 x 1n\nc1 x 0 1p\nb1 x 0 i='v(x)*1m*max(0,v(lo))'\nr1 lo 0 1k\nr2 lo y 1k\nc2 y 0 1p\nvl lo 0 ";
    const moves = "sin(0 1 1meg) ac 1\n";
    const port = "dc 0 ac 1 portnum 1 z0 50\n";
    const cards = [_][]const u8{
        moves ++ ".op\n",                                    moves ++ ".dc i1 1n 2n 1n\n",
        moves ++ ".tran 10n 1u\n",                           moves ++ ".ac dec 1 1k 10k\n",
        moves ++ ".noise v(x) vl dec 1 1k 10k\n",            moves ++ ".tf v(x) vl\n",
        moves ++ ".sens v(x)\n",                             moves ++ ".sens v(x,y)\n",
        moves ++ ".sens v(x)\n.step r1 1k 2k 1k\n",          moves ++ ".pz lo 0 x 0 vol pz\n",
        moves ++ ".pz lo 0 x 0 vol pol\n",                   port ++ ".sp dec 1 1k 10k\n",
        moves ++ ".tran 10n 1u\n.trannoise v(x) points=3\n", moves ++ ".tran 10n 1u\n.four 1meg v(x)\n",
        moves ++ ".tran 10n 1u\n.fft v(x) np=64\n",          moves ++ ".tran 10n 1u\n.measure tran m max v(x)\n",
        moves ++ ".pss 1meg\n",                              moves ++ ".hb 1meg 8\n",
        moves ++ ".pac 1meg dec 1 1k 10k\n",                 moves ++ ".pnoise v(x) vl dec 1 1k 10k 1meg\n",
        moves ++ ".hb 1meg 8\n.hbac dec 1 1k 10k\n",         moves ++ ".hb 1meg 8\n.hbnoise v(x) vl dec 1 1k 10k\n",
        moves ++ ".op\n.mc 3 0.05\n",                        moves ++ ".op\n.sens v(x)\n.tf v(x) vl\n",
    };
    for (cards) |card| {
        errdefer std.debug.print("{s}\n", .{card});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const text = try std.mem.concat(arena.allocator(), u8, &.{ deck, card });
        const told = try answer(arena.allocator(), text);
        try testing.expect(told.statuses.len > 0);
        for (told.statuses) |status| try testing.expect(status != .complete);
    }
}

test "a point stands where a source's current is only the rounding of what cancels in it" {
    // Oracle: the same circuit with an abstol above that rounding; ngspice 47 finds it too. Some 1e5 A go from `h` through a divider back to `r`,
    // which `eref` holds with what little is left: one last digit of them is more than abstol.
    const deck = "mine\nvi ip 0 0.458\neref r 0 z 0 1\nrz z 0 1k\ng1 r a ip in 119m\nra a r 1k\ng2 r b a r 33u\nrb b r 1000meg\ne3 h r b r 1000k\nr9 h m 1\nr10 m r 10u\ngo 0 o m r 10m\nro o 0 1k\nd1 o 0 d\nd2 b r d\nd3 in e d\nre e 0 100k\nra2 a r 1meg\n.model d d is=1e-15\nrf o in 10k\nrg in 0 10k\n";
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const loose = try answer(arena.allocator(), deck ++ ".options abstol=1e-9\n.op\n");
    const told = try answer(arena.allocator(), deck ++ ".op\n");
    try testing.expect(loose.statuses[0] == .complete and told.statuses[0] == .complete);
    for (loose.results[0].varnames, loose.results[0].data, told.results[0].data) |name, want, value| {
        if (name[0] == 'v') try testing.expectApproxEqAbs(want, value, 1e-6 + 1e-6 * @abs(want));
    }
}

test "beside a small resistor no point is told that is none" {
    // Oracle: by hand. A current of 1 uA atan(100 (v - 2)) is zero at 2 V alone, whatever stands in series; and 2 V behind 10 megohm meet a source that takes 200 nA above 1 V
    // and nothing below in no point. Two volts over a micro-ohm are 2 MA, beside which neither circuit has a current worth a last digit.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    inline for (.{ "1", "1m", "100u", "10u", "1u", "1n" }) |ohms| {
        errdefer std.debug.print("{s} ohm\n", .{ohms});
        const one = try answer(arena.allocator(), "one\nb1 c 0 i='1u*atan(100*(v(c)-2))'\nrz b c " ++ ohms ++ "\nr1 b 0 1g\n.op\n");
        if (one.statuses[0] == .complete) for (one.results[0].varnames, one.results[0].data) |name, value| {
            if (name[0] == 'v') try testing.expectApproxEqAbs(2, value, 1e-3);
        };
        const none = try answer(arena.allocator(), "none\nv1 s 0 2\nr1 s b 10meg\nrz b c " ++ ohms ++ "\nb1 c 0 i='v(c)>1?200n:0'\n.op\n");
        try testing.expect(none.statuses[0] != .complete);
    }
}

test "a step across a jump takes no point that is none beside a small resistor" {
    // Oracle: by hand. The current is zero where v(c) is 1 V, and 3 V once the ramp has passed 0.503 V; 1 pF over a gigohm is long done in 10 ms. So v(c) is
    // between the two at every point, whatever stands in series. The jump is in the formula: Newton does not follow it in one step.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    inline for (.{ "1m", "100u", "10u" }) |ohms| {
        errdefer std.debug.print("{s} ohm\n", .{ohms});
        const told = try answer(arena.allocator(), "jump\nvr ra 0 pwl(0 0 1 1)\nb1 c 0 i='1u*atan(100*(v(c)-(v(ra)>0.503?3:1)))'\nrz b c " ++ ohms ++ "\nr1 b 0 1g\nc1 b 0 1p\n.tran 10m 1\n");
        try testing.expect(told.statuses[0] == .complete);
        const result = told.results[0];
        const width = result.varnames.len;
        const column = for (result.varnames, 0..) |name, at_name| {
            if (std.mem.eql(u8, name, "v(c)")) break at_name;
        } else return error.NoColumn;
        for (0..result.npoints) |point| try testing.expectApproxEqAbs(2, result.data[point * width + column], 1.01);
    }
}

test "a step across a jump takes no point that is none behind a series capacitor" {
    // Oracle: by hand. Nothing but a gigaohm holds the pair, so v(c) is where the current is zero, 1 V and then 3 V, whatever it takes to get there. No step can follow
    // the jump: to stop at it is right, and ngspice 47 does. The large terms are the capacitor's own here, 1 uF over a nanosecond.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "series\nvr ra 0 pwl(0 0 100n 1)\nb1 c 0 i='1u*atan(100*(v(c)-(v(ra)>0.503?3:1)))'\ncz b c 1u\nr1 b 0 1g\n.nodeset v(c)=1 v(b)=0\n.tran 1n 100n\n");
    const result = told.results[0];
    const width = result.varnames.len;
    const column = for (result.varnames, 0..) |name, at_name| {
        if (std.mem.eql(u8, name, "v(c)")) break at_name;
    } else return error.NoColumn;
    try testing.expect(result.npoints > 50);
    for (0..result.npoints) |point| try testing.expectApproxEqAbs(2, result.data[point * width + column], 1.01);
}

test "a step across a jump of a charge takes no point that is none beside a small resistor" {
    // Oracle: by hand. The charge starts at zero, and in 100 ns a gigohm takes 1e-16 C of its nano-coulombs: so it stays where its formula is zero, at 1 V, and
    // then 3 V or the run stops at the jump.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "charge\nvr ra 0 pwl(0 0 100n 1)\nc1 c 0 q='1n*atan(100*(v(c)-(v(ra)>0.503?3:1)))'\nrz b c 10u\nr1 b 0 1g\n.ic v(c)=1 v(b)=1\n.tran 1n 100n uic\n");
    const result = told.results[0];
    const width = result.varnames.len;
    const column = for (result.varnames, 0..) |name, at_name| {
        if (std.mem.eql(u8, name, "v(c)")) break at_name;
    } else return error.NoColumn;
    try testing.expect(result.npoints > 50);
    for (0..result.npoints) |point| try testing.expectApproxEqAbs(2, result.data[point * width + column], 1.01);
}

test "a circuit at rest runs to its end where a limiter takes the difference of two volts that are almost one" {
    // Oracle: by hand: no source moves, so every node stays at its operating point, within what the truncation test lets a step be off. The limiter's node has one
    // resistor and stands at microvolts: what is lost of `v(p)-v(q)` is a last digit of a tenth of a volt, and no share of the current it makes.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "limiter\nvs s mid 0.087\ne1 mid 0 z 0 1\nrz z 0 1k\nr14 mid 0 1t\nr1 s p 10\nr3 o q 10k\nr4 q mid 10k\nb1 mid x i='min(max(100u*(v(p)-v(q)),-1m),1m)'\nr5 x mid 1meg\ng0 mid c x mid 1m\nr15 c mid 1meg\nc3 c mid 10n\ng1 mid u c mid 87\nr6 u mid 1\nc1 u w 16u\nr7 w u 10k\nr8 w mid 10k\ng3 mid y w mid 10\nr9 y mid 1\nc2 v mid 20f\nr10 y v 10k\ng4 mid t v mid 10\nr11 t mid 1\nr12 t o 400k\nr13 o mid 2k\n.tran 5n 1u\n");
    try testing.expect(told.statuses[0] == .complete);
    const result = told.results[0];
    const width = result.varnames.len;
    for (result.varnames, 0..) |name, column| if (std.mem.startsWith(u8, name, "v(")) for (0..result.npoints) |point| {
        const first = result.data[column];
        try testing.expectApproxEqAbs(first, result.data[point * width + column], 1e-3 * @abs(first) + 1e-6);
    };
}

test "a sensitivity is by what the card says, and a gain has one" {
    // Oracle: ngspice 47's operating points of this deck with one number moved to either side by a thousandth, over the
    // move, which leaves a millionth. Its own
    // `.sens` agrees but for r3, where it counts the temperature twice, and g1, which it has 5e5 times too large.
    const deck =
        \\gains
        \\v1 a 0 1
        \\i1 0 c 1m m=3
        \\r1 a 0 1k
        \\e1 b 0 a 0 2
        \\r2 b c 1k m=2 tc1=0.01
        \\g1 0 c a 0 1m m=2
        \\r3 c 0 1k temp=77 tc1=0.001
        \\f1 0 c v1 0.5
        \\h1 d 0 v1 100
        \\r4 d c 3k
        \\x1 c 0 half m=2
        \\.subckt half p q
        \\r5 p q 9k
        \\g5 p q p q 0
        \\.ends
        \\.sens v(c)
    ;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const result = (try answer(arena.allocator(), deck)).results[0];
    for ([_]struct { []const u8, f64 }{
        .{ "i1", 855.2036 },        .{ "r2", 2.3579374e-4 },   .{ "r3", 6.5526949e-4 },     .{ "r4", 7.961541e-5 },        .{ "x1.r5", 1.6988478e-5 },
        .{ "e1_gain", 0.57013575 }, .{ "g1_gain", 570.13575 }, .{ "f1_gain", -0.28506787 }, .{ "h1_gain", -9.5022624e-5 }, .{ "x1.g5_gain", -1376.0652 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectApproxEqRel(case[1], try last(result, case[0]), 3e-6);
    }
    // What the reader made of its own, i1's gain, is no one's.
    try testing.expectEqual(@as(usize, 12), result.varnames.len);
}

test "a node whose conductance is nothing at rest keeps its charge, and the deck's user is told its name" {
    // Oracle: by hand. The clock is at 0 V at rest, so the source is no conductance at any volts of `x`: two capacitors divide
    // 1 V there, 1 pF and 3 pF, or nothing charges the one. The clock then empties `x` into ground, or fills it from 1 V.
    // ngspice 47 has the same volts by its transient op, 1.9e-6 V off where it divides. A quarter of a turn on, the conductance is there.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, f64, []const u8, bool }{
        .{ "c2 vdd x 3p\nb1 x 0 i='v(x)*1m*max(0,v(lo))'\n", 0.75, "sin(0 1 1meg)", true },
        .{ "b1 x 0 i='v(x)*1m*max(0,v(lo))'\n", 0, "sin(0 1 1meg)", true },
        .{ "b1 vdd x i='v(vdd,x)*1m*max(0,v(lo))'\n", 0, "sin(0 1 1meg)", true },
        .{ "g1 0 y x 0 1\nr2 y 0 1k\nb1 x 0 i='v(x)*1m*max(0,v(lo))'\n", 0, "sin(0 1 1meg)", true },
        // A source of gain one: from held nodes it holds `y`, which is not named; from `x` it has `y` stray with it.
        .{ "e1 y vdd lo 0 1\nb1 x 0 i='v(x)*1m*max(0,v(lo))'\n", 0, "sin(0 1 1meg)", true },
        .{ "e1 y vdd x 0 1\nr2 y 0 1k\nb1 x 0 i='v(x)*1m*max(0,v(lo))'\n", 0, "sin(0 1 1meg)", true },
        .{ "b1 vdd x i='v(vdd,x)*1m*max(0,v(lo))'\n", 1, "sin(0 1 1meg 0 0 90)", false },
    }) |case| for ([_][]const u8{ ".op", ".dc vdd 1 1 1", ".tran 1n 2u" }) |card| {
        errdefer std.debug.print("{s}{s} {s}\n", .{ case[0], case[2], card });
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const answers = try answerWith(arena.allocator(), &notes, try std.fmt.allocPrint(arena.allocator(), "hangs\nvdd vdd 0 1\nvl lo 0 {s}\n{s}c1 x 0 1p\n{s}\n", .{ case[2], case[0], card }));
        try testing.expectEqual(.complete, answers.statuses[0]);
        const result = answers.results[0];
        const column = for (result.varnames, 0..) |name, at| (if (std.mem.eql(u8, name, "v(x)")) break at) else unreachable;
        try testing.expectApproxEqAbs(case[1], result.data[column], 1e-6);
        const said = for (notes.rows.items) |note| (if (std.mem.find(u8, note.text, "no DC current reaches x:") != null) break true) else false;
        try testing.expectEqual(case[3], said);
    };
}

test "beside a node that strays none is named that a source of gain one sets from held ones" {
    // Oracle: by hand. `e` from `x` to `a` by `b` says v(x) = v(a) + v(b) where its gain is one: x and a may move together, and so may x and b, and with
    // a and b on resistors neither can. Where the other end of it strays, or what it reads does and nothing loads x, x strays with that one.
    const deck = "strays\nv1 a 0 0.1\nr1 a 0 1k\nr2 b 0 1k\ni2 0 b 1u\nc9 q a 1p\nc8 q 0 3p\n";
    comptime var chain: []const u8 = "e0 n0 a b 0 1\n";
    comptime {
        for (1..40) |k| chain = std.fmt.comptimePrint("e{d} n{d} n{d} b 0 1\n", .{ k, k, k - 1 }) ++ chain;
    }
    for ([_][2][]const u8{
        .{ "", " q" },
        .{ "e1 x a b 0 1\n", " q" },
        .{ "e1 x a b 0 1.000001\n", " q" },
        .{ "e1 x a b 0 1\nv2 y x 10u\ne2 z y b 0 1\n", " q" },
        .{ chain, " q" },
        .{ "e1 x a b q 1\n", " q" },
        .{ "e1 x a q 0 1\nr3 x 0 1k\n", " q" },
        .{ "e1 x a q 0 1\n", " q x" },
        .{ "e1 x y b 0 1\nc1 y 0 1p\n", " q x y" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try std.mem.concat(arena.allocator(), u8, &.{ deck, case[0], ".op\n" });
        const told = try answerWith(arena.allocator(), &notes, text);
        try testing.expect(told.statuses[0] == .complete);
        const due = try std.fmt.allocPrint(arena.allocator(), "no DC current reaches{s}:", .{case[1]});
        try testing.expect(for (notes.rows.items) |note| {
            if (std.mem.startsWith(u8, note.text, due)) break true;
        } else false);
    }
}

test "a node no DC current reaches is held while the rest climbs, where everything from zero does not settle" {
    // Oracle: by hand, two equal capacitors between 1.8 V and ground hold the wire between them at
    // 0.9 V; the diode's node is the one of the same deck without them, within SPICE's reltol for
    // either solve. Two iterations a time step are enough for the wire, and not for a diode's own
    // charge where its source jumps through a capacitor, however short the step.
    const diode = "stray wire\nv1 in 0 1.8\nr1 in d 1k\nc3 in d 1p\nd1 d 0 dm\n.model dm d is=1e-14 n=1 cjo=1p\n.options itl4=2\n.op\n";
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const without = try answer(arena.allocator(), diode);
    const with = try answer(arena.allocator(), diode ++ "c1 in w 1p\nc2 w 0 1p\n");
    try testing.expectEqual(.complete, with.statuses[0]);
    try testing.expectApproxEqAbs(0.9, try last(with.results[0], "v(w)"), 1e-6);
    try testing.expectApproxEqAbs(try last(without.results[0], "v(d)"), try last(with.results[0], "v(d)"), 2 * 0.66e-3);
}

test "a floating gate whose charge is summed along the path stands where slowly raised sources put it" {
    // Oracle: ngspice 47's transients of this deck with both sources raised from zero: v(g) 1.144672,
    // 1.144671, 1.144670 and 1.144669 for a rise of 1 ps, 1 ns, 100 ns and 10 us, v(out) 0.015691.
    // Sources that jump give 1.1658 there, one leap of the sum, and its operating point 1.1577.
    const deck =
        \\gate
        \\.model n nmos level=1 vto=0.5 kp=100u tox=1e-8 lambda=0.02 nsub=1e16
        \\.model p pmos level=1 vto=-0.5 kp=40u tox=1e-8 lambda=0.02 nsub=1e16
        \\vdd vdd 0 1.8
        \\vin in 0 1.8
        \\c1 in g 40f
        \\c2 g 0 20f
        \\mp out g vdd vdd p w=10u l=1u
        \\mn out g 0 0 n w=5u l=1u
        \\cl out 0 1p
        \\.op
        \\
    ;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const answers = try answer(arena.allocator(), deck);
    try testing.expectEqual(.complete, answers.statuses[0]);
    try testing.expectApproxEqAbs(1.14467, try last(answers.results[0], "v(g)"), 2e-4);
    try testing.expectApproxEqAbs(0.015691, try last(answers.results[0], "v(out)"), 1e-4);
}

test "an operating point whose latches stand between their states says how many and names them; a ring's does not" {
    // Oracle: by hand: two equal inverters in a loop rest at one voltage, where each has a gain over
    // one, so any push grows; ngspice 47 leaves them there too, by `.op` and through 20 ns, and says
    // nothing. Three in a loop swing instead, and their point is the only one. A nodeset chooses.
    // The first node is the one the deck names first: a transistor's drain, `r0`.
    const models = "cells\n.model n nmos level=1 vto=0.5 kp=100u tox=1e-8\n.model p pmos level=1 vto=-0.5 kp=40u tox=1e-8\nvdd vdd 0 1.8\n";
    const Case = struct { loops: []const []const []const u8, more: []const u8 = "", says: ?[]const u8 };
    const three: []const []const []const u8 = &.{ &.{ "q0", "r0" }, &.{ "q1", "r1" }, &.{ "q2", "r2" } };
    for ([_]Case{
        .{ .loops = three, .says = "cells of this operating point balanced between two states: 3 (first: r0)" },
        .{ .loops = three, .more = ".nodeset v(q0)=1.8 v(r0)=0 v(q2)=0 v(r2)=1.8\n", .says = "cells of this operating point balanced between two states: 1 (first: r1)" },
        .{ .loops = three, .more = ".nodeset v(q0)=1.8 v(r0)=0 v(q1)=1.8 v(r1)=0 v(q2)=0 v(r2)=1.8\n", .says = null },
        .{ .loops = &.{&.{ "a", "b", "c" }}, .says = null },
        // The ring has no such state.
        .{ .loops = &.{&.{ "a", "b", "c" }}, .more = ".nodeset v(b)=1.8\n", .says = "a .nodeset gave way, at b first" },
    }) |case| for ([_][]const u8{ ".op\n", ".dc vdd 1.8 1.7 -0.05\n", ".tran 10p 1n\n" }) |analysis| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var deck: std.ArrayList(u8) = .empty;
        try deck.appendSlice(arena.allocator(), models);
        for (case.loops, 0..) |loop, l| for (loop, 0..) |in, k| {
            const out = loop[(k + 1) % loop.len];
            try deck.print(arena.allocator(), "mp{d}{d} {s} {s} vdd vdd p w=2u l=1u\nmn{d}{d} {s} {s} 0 0 n w=1u l=1u\nc{d}{d} {s} 0 10f\n", .{ l, k, out, in, l, k, out, in, l, k, out });
        };
        try deck.print(arena.allocator(), "{s}{s}", .{ case.more, analysis });
        errdefer std.debug.print("{s}\n", .{deck.items});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const answers = try answerWith(arena.allocator(), &notes, deck.items);
        try testing.expectEqual(.complete, answers.statuses[0]);
        errdefer for (notes.rows.items) |note| std.debug.print("said: {s}\n", .{note.text});
        try testing.expectEqual(@as(usize, if (case.says == null) 0 else 1), notes.rows.items.len);
        if (case.says) |words| try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, words));
    };
}

test "a port that only a formula reads is a port, wherever it stands on the card" {
    // Oracle: by hand, `gain (v(p) - v(n))` of volts that sources give, by each element that follows a formula; ngspice 47
    // has the first at -20. The ports read are the last, the middle and the first ones, one is not used at all, and two
    // calls cross their nodes.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const sources = "ports\nv1 a 0 1\nv2 b 0 3\n";
    for ([_]struct { []const u8, []const u8, f64 }{
        .{ "r0 o 0 1k\nx1 o a b s\n.subckt s o p n\nb1 o 0 v=10*(v(p)-v(n))\n.ends\n", "v(o)", -20 },
        .{ "r0 o 0 1k\nx1 a b o s\n.subckt s p n o\nb1 o 0 v=10*(v(p)-v(n))\n.ends\n", "v(o)", -20 },
        .{ "r0 o 0 1k\nx1 a o b s\n.subckt s p o n\ne1 o 0 vol='10*(v(p)-v(n))'\n.ends\n", "v(o)", -20 },
        .{ "r0 o 0 1k\nx1 o a b s\n.subckt s o p n\ng1 0 o cur='1m*(v(p)-v(n))'\n.ends\n", "v(o)", -2 },
        .{ "r0 a o 1k\nx1 o b a s\n.subckt s o p n\nr1 o 0 r='1k*v(p)'\n.ends\n", "v(o)", 0.75 },
        .{ "r0 o 0 1k\nx1 o a b a s\n.subckt s o p n idle\nb1 o 0 v=10*(v(p)-v(n))\n.ends\n", "v(o)", -20 },
        .{ "r0 o 0 1k\nr9 q 0 1k\nx1 o a b s\nx2 q b a s\n.subckt s o p n\nb1 o 0 v=10*(v(p)-v(n))\n.ends\n", "v(q)", 20 },
        .{ "x1 a s\n.subckt s a\nb1 n 0 v=v(a)\nr1 n 0 1k\n.ends\n", "v(x1.n)", 1 },
        .{ "r0 o 0 1k\nx1 o a b t\n.subckt t o p n\nx2 o n p s\n.ends\n.subckt s o p n\nb1 o 0 v=10*(v(p)-v(n))\n.ends\n", "v(o)", 20 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const told = try answer(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ sources, case[0], ".op\n" }));
        try testing.expectEqual(.complete, told.statuses[0]);
        try testing.expectApproxEqAbs(case[2], try last(told.results[0], case[1]), 1e-6);
    }
}

test "what cannot run is refused by name and line" {
    // Oracle: by hand, the line and the kind of fault put into each deck.
    tells = false;
    defer tells = true;
    const Case = struct { []const u8, frontend.Code, u32 };
    for ([_]Case{
        .{ "t\nr1 a 0 1\nb1 b 0 v=i(r1)\n.op\n", .unknown, 3 },
        .{ "t\nv1 a 0 1\nr1 a b 1\nr2 b 0 1\n.tf v(b,b) v1\n", .value, 5 },
        .{ "t\nv1 a 0 1\nr1 a b 1\nr2 b 0 1\n.tf w(b) v1\n", .form, 5 },
        .{ "t\nv1 a 0 1\nr1 a b 1\nr2 b 0 1\n.tf v b v1\n", .form, 5 },
        .{ "t\nv1 a 0 1\nr1 a b 1\nr2 b 0 1\n.tf v() v1\n", .form, 5 },
        .{ "t\nv1 a 0 1\nr1 a b 1\nr2 b 0 1\n.tf v(b v1\n", .form, 5 },
        .{ "t\nv1 a 0 1\nr1 a b 1\nr2 b 0 1\n.tf i(v1,b) v1\n", .form, 5 },
        .{ "t\nv1 a 0 1\nr1 a b 1\nr2 b 0 1\n.tf v(b,nobody) v1\n", .unknown, 5 },
        .{ "t\nv1 a 0 1\nr1 a b 1\nr2 b 0 1\n.tf v(b,) v1\n", .form, 5 },
        .{ "t\nv1 a 0 1\nr1 a b 1\nr2 b 0 1\n.tran 1n 9n\n.meas tran x max v(b,)\n", .form, 6 },
        .{ "t\nv1 a 0 1\nr1 a b 1\nr2 b 0 1\n.tf i(nobody) v1\n", .unknown, 5 },
        .{ "t\nv1 a 0 1\nn1 a a 0 n w=1u l=1u\n.model n psp103va type=1\n.op\n", .unsupported, 3 },
        .{ "t\nv1 a 0 1\nn1 a a 0 0 none w=1u l=1u\n.op\n", .unknown, 3 },
        .{ "t\nv1 a 0 1\nm1 a a 0 0 h w=1u l=1u\n.model h nmos level=54 pmos=1\n.op\n", .unsupported, 4 },
        .{ "t\nv1 a 0 1\nm1 a a 0 0 n l=1u w=1u\nm2 a a 0 n l=1u w=1u\n.model n nmos level=1\n.op\n", .unsupported, 4 },
        .{ "t\nv1 a 0 1\nv2 b 0 {1+i(v1)}\n.op\n", .unsupported, 3 },
        .{ "t\n.tran 1p 5n\n.end\n", .form, 1 },
        .{ "v1 a 0 1\n.op\n", .form, 1 },
        .{ "t\nr1 0 0 1k\nx1 a s\n.subckt s p\n.ends\n.dc temp 0 10 10\n", .form, 1 },
        .{ "t\nv1 a 0 1\nr1 a 0 -5\n.op\n", .unsupported, 3 },
        .{ "t\nv1 a 0 1\nr1 a 0 {x}\n.op\n", .unknown, 3 },
        .{ "t\nv1 a 0 1\nm1 a a 0 0 none\n.op\n", .unknown, 3 },
        .{ "t\nv1 a 0 1\nx1 a none\n.op\n", .unknown, 3 },
        .{ "t\nv1 a 0 1\nx1 a b s\n.subckt s p\nr1 p 0 1\n.ends\n.op\n", .form, 3 },
        .{ "t\nv1 a 0 1\n.model n nmos level=57\nm1 a a 0 0 n\n.op\n", .unsupported, 3 },
        .{ "t\nv1 a 0 1\n.model n nmos level=1 kp=-1 kp={y}\nm1 a a 0 0 n\n.op\n", .unknown, 3 },
        .{ "t\nv1 a 0 1\nm1 a a 0 0 n ww=1\n.model n nmos level=1\n.op\n", .value, 3 },
        .{ "t\nv1 a 0 1\nr1 a 0 1\n", .form, 1 },
        .{ "t\nv1 a 0 1\n.dc v2 0 1 1\n", .unknown, 3 },
        .{ "t\nv1 a 0 1\n.dc v1 0 1 0\n", .value, 3 },
        .{ "t\nv1 a 0 1\n.ac dec 0 1 10\n", .value, 3 },
        .{ "t\nv1 a 0 1\n.tran 0 1\n", .value, 3 },
        .{ "t\nv1 a a 1\n.op\n", .value, 2 },
        .{ "t\n.subckt s p\nx1 p s\n.ends\nx1 a s\nv1 a 0 1\n.op\n", .structure, 3 },
        .{ "t\nv1 a 0 1\n.option reltol=-1\n.op\n", .value, 3 },
        .{ "t\nv1 a 0 1\nd1 a 0 d temp=-300\n.model d d\n.op\n", .value, 3 },
        .{ "t\nv1 a 0 1\n.temp -300\n.op\n", .value, 1 },
        .{ "t\nv1 a 0 1\n.op 1n\n", .form, 3 },
        .{ "t\nv1 a 0 1\nr1 a 0 10 %3\n.op\n", .expression, 3 },
        .{ "t\nv1 a 0 1 ac 1\n.ac dec 1 1 10 sweep x 1 2 1\n", .unsupported, 3 },
        .{ "t\nv1 a 0 1\nd1 a 0 d\n.model d d rsw=1\n.op\n", .unsupported, 4 },
        .{ "t\nv1 a 0 1\nm1 a a 0 0 n l=1u w=1u\n.model n nmos level=14 ketac=1\n.op\n", .unsupported, 4 },
        .{ "t\nv1 a 0 1\nm1 a a 0 0 n l=1u w=1u\n.model n nmos level=14 mult_i=1.2\n.op\n", .unsupported, 4 },
        .{ "t\nv1 a 0 1\nr1 a 0 r='1+0**v(a)'\n.op\n", .unsupported, 3 },
        .{ "t\nv1 a 0 1\n.param x='v(a)'\nr1 a 0 {x}\n.op\n", .unsupported, 3 },
        .{ "t\nv1 a 0 1\nr1 a 0 {1+0*v(a}\n.op\n", .expression, 3 },
        .{ "t\nv1 a 0 1\nc1 a 0 mc l=1u w=1u\n.model mc c thick=1n\n.op\n", .unsupported, 4 },
        .{ "t\nv1 a 0 1\nr1 a 0 {\"1\n.op\n", .expression, 3 },
        // A channel whose charge comes late, on the card or on the element, which has the last word.
        .{ "t\nv1 a 0 1\nm1 a a 0 0 n l=1u w=1u\n.model n nmos level=54 trnqsmod=1\n.op\n", .unsupported, 3 },
        .{ "t\nv1 a 0 1\nm1 a a 0 0 n l=1u w=1u ACNQSMOD=1\n.model n nmos level=54\n.op\n", .unsupported, 3 },
        // A value that is no number, wherever it stands.
        .{ "t\nv1 a 0 {sqrt(-4)}\nr1 a 0 1\n.op\n", .value, 2 },
        .{ "t\nv1 a 0 1e400\nr1 a 0 1\n.op\n", .value, 2 },
        .{ "t\nv1 a 0 1\n.param x={ln(-1)}\nr1 a 0 {x>2?1k:3k}\n.op\n", .value, 3 },
        // `uic` wherever it stands, for ngspice 47 starts from these; a diode's is not built.
        .{ "t\nv1 a 0 1\nr1 a b 1k\nd1 b 0 d ic=0.4\n.model d d\n.tran 5p 1n uic\n", .unsupported, 4 },
        .{ "t\nv1 a 0 1\nr1 a b 1k\nd1 b 0 d ic=0.4\n.model d d\n.tran 5p 1n 0 uic\n", .unsupported, 4 },
        .{ "t\nv1 a 0 1\nr1 a b 1k\nd1 b 0 d ic=0.4\n.model d d\n.tran 5p 1n, {0} '5p' UIC\n", .unsupported, 4 },
        .{ "t\nv1 a 0 1\nr1 a b 1k\nd1 b 0 d ic=0.4\n.model d d\n.tran 5p 1n 0 5p uic\n", .unsupported, 4 },
        // A word behind a value that is passed over.
        .{ "t\nv1 a 0 1\nm1 a a 0 0 n\n.model n nmos level=14 version=4.5 zz9 vth0=0.4\n.op\n", .unsupported, 4 },
        .{ "t\nv1 a 0 1\nm1 a a 0 0 n ic=0.1, 2 zz9 l=1u\n.model n nmos level=1\n.op\n", .form, 3 },
        .{ "t\nv1 a 0 1\nx1 a s foo=1 zz9\n.subckt s p\nr1 p 0 1\n.ends\n.op\n", .ignored, 3 },
        // Nothing whose value a sensitivity is by: before any point is solved, and beside another card too.
        .{ "t\nd1 a 0 d\n.model d d\n.sens v(a)\n", .form, 4 },
        .{ "t\nb1 a 0 v=1\n.op\n.sens v(a)\n", .form, 4 },
        .{ "t\ns1 a 0 a 0 s\n.model s sw vt=1\n.sens v(a)\n.step temp 0 50 50\n", .form, 4 },
        // One name twice in a body, which ngspice 47 stops at too.
        .{ "t\nv1 a 0 1\nr1 a b 1k\nR1 b 0 1k\n.op\n", .structure, 4 },
        .{ "t\nv1 a 0 1\nx1 a s\n.subckt s p\nc_a_name_of_some_length p 0 1p\nr1 p 0 1\nC_a_name_of_some_Length p 0 1p\n.ends\n.op\n", .structure, 7 },
    } ++ if (@hasField(device.Kind, "psp103_nqs")) [0]Case{} else [_]Case{
        .{ "t\nv1 a 0 1\nn1 a a 0 0 n w=1u l=1u\n.model n pspnqs103va type=1\n.op\n", .unsupported, 4 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
        defer pool.deinit(testing.allocator);
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        var deck = frontend.readText(testing.allocator, testing.io, &pool, &notes, "deck", case[0]) catch |err| switch (err) {
            error.Refused => null,
            else => return err,
        };
        if (deck) |*known| {
            defer known.deinit();
            try testing.expectError(error.Refused, buildAll(testing.allocator, known, &pool, &notes));
        }
        errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
        try testing.expectEqual(case[1], notes.rows.items[0].code);
        try testing.expectEqual(case[2], notes.rows.items[0].line);
    }
}

test "a pole-zero card gives what its form asks for" {
    // Oracle: by hand. r1 into c1 beside r2 has one pole, -(1/r1 + 1/r2)/(c1 + c2)
    // with c2 over r1, which makes a zero at -1/(r1 c2).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "t\nv1 a 0 1\nr1 a b 1k\nr2 b 0 1k\nc1 b 0 1u\nc2 a b 3u\n.pz\n.pz v(b) v1\n.pz a 0 b 0 vol pol\n.pz a 0 b 0 vol zer\n";
    const told = try answer(arena.allocator(), deck);
    const wanted = [_][]const []const u8{ &.{"pole(1)"}, &.{ "pole(1)", "zero(1)" }, &.{"pole(1)"}, &.{"zero(1)"} };
    try testing.expectEqual(wanted.len, told.results.len);
    for (told.results, wanted) |result, columns| {
        try testing.expectEqual(columns.len, result.varnames.len);
        for (columns, result.varnames) |name, found| try testing.expectEqualStrings(name, found);
        for (columns, 0..) |name, k| try testing.expectApproxEqRel(@as(f64, if (name[0] == 'p') -500 else -1e3 / 3.0), result.data[2 * k], 1e-9);
    }
}

test "a pole-zero finds the source between its two nodes whichever way round, and whatever follows its current" {
    // Oracle: by hand. 1k into 1 nF has its pole at -1e6, and what a source's current drives beside it moves nothing. A port stands behind its
    // impedance: the volts of its nodes are not its own, and ngspice 47, which drives the nodes, has the pole without the 50 ohms.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const load = "r1 a b 1k\nc1 b 0 1n\nr2 z 0 1k\n";
    for ([_][]const u8{ "r3 z 0 1k\n", "h1 z 0 v1 10\n", "f1 z 0 v1 2\nh1 y 0 v1 3\nr3 y 0 1k\n", "b1 z 0 v=i(v1)*3\n", "w1 z 0 v1 on\n.model on csw it=1 ron=1 roff=1meg\n" }) |beside| {
        for ([_][]const u8{ "a 0", "0 a" }) |ends| {
            errdefer std.debug.print("{s}{s}\n", .{ beside, ends });
            const told = try answer(arena.allocator(), try arena.allocator().print("t\nv1 a 0 1\n{s}{s}.pz {s} b 0 vol pz\n", .{ load, beside, ends }));
            try testing.expectEqual(1, told.results[0].varnames.len);
            try testing.expectApproxEqRel(-1e6, told.results[0].data[0], 1e-9);
        }
    }
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    try testing.expectError(error.Refused, answerWith(arena.allocator(), &notes, "t\nv1 a 0 1 portnum 1 z0 50\n" ++ load ++ ".pz a 0 b 0 vol pz\n"));
    try testing.expectStringStartsWith(notes.rows.items[0].text, "the source between the input's nodes is a port and stands behind its 50 ohms");
}

test "a pole-zero of two ways through capacitors has its zero at no frequency and the one they make between them" {
    // Oracle: by hand. 10 nF and 1 nF, each behind 1k, into 10k: the currents into a node at 0 V sum to nothing at 0 and at `-(c1 + c2) / (2 r c1 c2)`.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "two paths\nv1 a 0 1\nr1 a b 1k\nc1 b c 10n\nr2 a d 1k\nc2 d c 1n\nr3 c 0 10k\n.pz a 0 c 0 vol zer\n");
    try testing.expectEqual(2, told.results[0].varnames.len);
    try testing.expectApproxEqRel(-5.5e5, told.results[0].data[0], 1e-9);
    try testing.expectEqualSlices(f64, &.{ 0, 0 }, told.results[0].data[2..4]);
}

test "poles fifteen decades apart are all given, and the plot names one that rounding may have made" {
    // Oracle: by hand. Two sections of 1k with 1 uF and 10 fF have the roots of 1e-14 s^2 + (1e-3 + 2e-11) s + 1,
    // and no zero. A farad between two nodes of 1 ohm and 1 fF from one of them, of which a sum with the farad
    // keeps three bits, have -0.5 and one at -2e15 or so.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "t\nv1 a 0 1\nr1 a b 1k\nc1 b 0 1u\nr2 b c 1k\nc2 c 0 10f\n.pz a 0 c 0 vol pz\n");
    try testing.expectEqualStrings("Pole-Zero Analysis", told.results[0].plotname);
    try testing.expectEqual(2, told.results[0].varnames.len);
    for ([_]f64{ -1.00000002e11, -1e3 }, 0..) |pole, k| try testing.expectApproxEqRel(pole, told.results[0].data[2 * k], 1e-7);
    // The one of them nearest to zero, asked for in each of the three ways a `.pz` is written.
    for ([_][2][]const u8{ .{ "a 0 c 0 vol pol", "the 1 poles nearest 0 rad/s" }, .{ "v(c) v1", "the 1 poles and 0 zeros nearest" }, .{ "", "the 1 poles nearest" } }) |case| {
        const near = try answer(arena.allocator(), try arena.allocator().print("t\nv1 a 0 1\nr1 a b 1k\nc1 b 0 1u\nr2 b c 1k\nc2 c 0 10f\n.pz {s} nearest=1\n", .{case[0]}));
        try testing.expectStringStartsWith(near.results[0].plotname["Pole-Zero Analysis (".len..], case[1]);
        try testing.expectEqual(1, near.results[0].varnames.len);
        try testing.expectApproxEqRel(-1e3, near.results[0].data[0], 1e-7);
    }
    const doubt = try answer(arena.allocator(), "t\nv1 a 0 1\nr1 a b 1\nr2 c 0 1\nc1 b c 1\nc2 c 0 1f\n.pz a 0 c 0 vol pol\n");
    try testing.expectEqualStrings("Pole-Zero Analysis (in doubt, for rounding may have made them: pole(1))", doubt.results[0].plotname);
    for ([_]f64{ -2e15, -0.5 }, 0..) |pole, k| try testing.expectApproxEqRel(pole, doubt.results[0].data[2 * k], 0.2);
}

test "what a pole-zero says against its own answer is a warning at its card, and of the zeros only where they are asked for" {
    // Oracle: by hand. Stages of 100 ohm and 1 pF that pass a tenth each, in a ring that is as good as open, have one pole as often as there
    // are stages, at -1e10. Of 149 the dense path gives a ring that rounding made, of 250 the search finds hardly any, and both are counted.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    // Seen from the source the zeros are the poles once more, and only the third card asks for them.
    for ([_]struct { u32, []const u8, []const u8, usize }{
        .{ 149, ".pz\n", "149 poles are given and counted, but the determinant has some elsewhere between ", 1 },
        .{ 250, ".pz\n", " are given and 250 are counted: they differ between ", 1 },
        .{ 149, ".pz v(in) v1\n", "149 poles are given and counted, but the determinant has some elsewhere between ", 2 },
    }) |case| {
        const stages, const card, const expected, const count = case;
        var text: std.ArrayList(u8) = .empty;
        try text.appendSlice(arena.allocator(), "ring\nv1 in 0 1\nr0 in n0 100\nr1 n0 0 1e30\nc1 n0 0 1p\ng1 n0 0 n1 0 1e-63\n");
        for (1..stages) |k| try text.print(arena.allocator(), "r{d} n{d} 0 100\nc{d} n{d} 0 1p\ng{d} n{d} 0 n{d} 0 1m\n", .{ k + 1, k, k + 1, k, k + 1, k, (k + 1) % stages });
        try text.appendSlice(arena.allocator(), card);
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        _ = try answerWith(arena.allocator(), &notes, text.items);
        errdefer for (notes.rows.items) |note| std.debug.print("{d}: {s}\n", .{ note.line, note.text });
        try testing.expect(std.mem.find(u8, notes.rows.items[0].text, expected) != null);
        try testing.expectEqual(6 + 3 * (stages - 1) + 1, notes.rows.items[0].line);
        try testing.expectEqual(count, notes.rows.items.len);
    }
}

test "several temperatures are several runs" {
    // Oracle: by hand, r1 is 1k (1 + 1e-3 (T - 27)) over 1k.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "t\nv1 a 0 1\nr1 a b 1k tc1=1m\nr2 b 0 1k\n.temp -73 27 127\n.op\n");
    const plots = [_][]const u8{ "Operating Point (temp=-73)", "Operating Point (temp=27)", "Operating Point (temp=127)" };
    try testing.expectEqual(plots.len, told.results.len);
    for (told.results, plots, [_]f64{ 1.0 / 1.9, 0.5, 1.0 / 2.1 }) |result, plot, expected| {
        try testing.expectEqualStrings(plot, result.plotname);
        try testing.expectApproxEqAbs(expected, try last(result, "v(b)"), 1e-9);
    }
}

test "a resistance that a temperature takes away takes its node with it, at that point of the sweep alone" {
    // Oracle: the same transistor alone at each temperature, bit for bit: with its resistance at 27 degrees, and at 127,
    // where 100 ohm of -1% a kelvin are none, on a card that never had one.
    if (!@hasField(device.Kind, "gummel_poon")) return error.SkipZigTest; // `-Dmodels=all` has it
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "t\nvc c 0 0.3\nib 0 b 100u\nq1 c b 0 n\n.model n npn bf=100 {s}\n{s}\n.op\n";
    const resistive = "rc=100 trc1=-0.01";
    var buffer: [256]u8 = undefined;
    const swept = try answer(arena.allocator(), try std.fmt.bufPrint(&buffer, deck, .{ resistive, ".step temp list 27 127 27" }));
    try testing.expectEqual(3, swept.results.len);
    for (swept.results, [_][2][]const u8{ .{ resistive, ".temp 27" }, .{ "", ".temp 127" }, .{ resistive, ".temp 27" } }) |found, words| {
        const alone = try answer(arena.allocator(), try std.fmt.bufPrint(&buffer, deck, .{ words[0], words[1] }));
        try testing.expectEqualSlices(f64, alone.results[0].data, found.data);
    }
    // The resistance is seen: it takes a good part of the 0.3 V.
    const without = try answer(arena.allocator(), try std.fmt.bufPrint(&buffer, deck, .{ "", ".temp 27" }));
    try testing.expect(!std.mem.eql(f64, without.results[0].data, swept.results[0].data));
}

test "a VBIC transistor stays as cold as ngspice's with four nodes, whatever its thermal resistance, and the reader says so" {
    // Oracle: ngspice 47 on the same decks, `print` with ten digits. It ties the fifth node, the transistor's temperature, to ground where it is not
    // named (`inp2q.c`); with one named the first draws 2.7324 mA at `rth=300`. A fifth node is refused here.
    if (!@hasField(device.Kind, "vbic13_4t")) return error.SkipZigTest;
    const body =
        \\heat
        \\.model warm npn level=4 is=1e-16 ibei=1e-18 ibci=1e-17 rcx=8 rbx=10 re=1 rs=10 {s}
        \\va a 0 3
        \\vb b 0 0.8
        \\vc c 0 3
        \\q1 a b 0 0 {s}warm
        \\q2 c b 0 warm area=2
        \\.op
        \\
    ;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ "rth=300 selft=1", "rth=300", "rth=300 selft=0", "" }) |heat| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = (try answerWith(arena.allocator(), &notes, try arena.allocator().print(body, .{ heat, "" }))).results[0];
        try testing.expectApproxEqRel(-2.438791222e-03, try last(told, "i(va)"), 1e-6);
        try testing.expectApproxEqRel(-4.877582435e-03, try last(told, "i(vc)"), 1e-6);
        try testing.expectEqual(@intFromBool(heat.len != 0), notes.rows.items.len);
        if (heat.len != 0) try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "names a fifth") != null);
    }
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
    defer pool.deinit(testing.allocator);
    var five = try frontend.readText(testing.allocator, testing.io, &pool, &notes, "deck", try arena.allocator().print(body, .{ "rth=300", "t " }));
    defer five.deinit();
    try testing.expectError(error.Refused, buildAll(testing.allocator, &five, &pool, &notes));
}

test "every level whose card may say tnom hears the option where it does not" {
    // Oracle: the same card with the option's number on it: a model measured at 50 degrees, at 100. Not there: level 68, whose silence is 27 in ngspice's
    // C; 5 and 6 of a HEMT and 2 to 4 of a MESFET, whose cards ngspice reads no `tnom` of; what has a reference of another name, `tr` of PSP103 and
    // JUNCAP200, `tref` of MEXTRAM. HICUM and BSIM-CMG had 27.
    const mos = "vd d 0 2\nvg g 0 1.5\nvb b 0 -0.3\nm1 d g 0 b q l=1u w=10u\n";
    const soi = "vd d 0 1\nvg g 0 1.5\nm1 d g 0 0 q l=1u w=10u\n";
    const bipolar = "vd d 0 3\nvb b 0 0.7\nq1 d b 0 0 q\n";
    const junction = "vd d 0 0.6\nd1 d 0 q\n";
    var heard: usize = 0;
    for ([_]struct { []const u8, []const u8, []const u8 }{
        .{ "mos1", mos, "nmos level=1 vto=0.7 kp=1e-4" },             .{ "mos2", mos, "nmos level=2 vto=0.7 kp=1e-4" },
        .{ "mos3", mos, "nmos level=3 vto=0.7 kp=1e-4" },             .{ "mos6", mos, "nmos level=6 vto=0.7 kc=5e-5 nc=1.2 kv=0.9 nv=0.6" },
        .{ "bsim3", mos, "nmos level=8 version=3.3.0 vth0=0.5" },     .{ "bsim3", mos, "nmos level=49 version=3.2.4 vth0=0.5" },
        .{ "mos9", mos, "nmos level=9 vto=0.7 kp=1e-4" },             .{ "bsim4va", mos, "nmos level=14 vth0=0.5" },
        .{ "bsim4va", mos, "nmos level=54 vth0=0.5 version=4.5" },    .{ "b3soifd", soi, "nmos level=55 vth0=0.5" },
        .{ "b3soidd", soi, "nmos level=56 vth0=0.5" },                .{ "bsimcmg", "vd d 0 1\nvg g 0 0.8\nm1 d g 0 0 q l=30n nfin=10\n", "nmos level=72" },
        .{ "vdmos", "vd d 0 2\nvg g 0 1.5\nm1 d g 0 q\n", "vdmos nchan vto=0.7 kp=1" }, .{ "gummel_poon", bipolar, "npn bf=100 is=1e-16" },
        .{ "vbic13_4t", bipolar, "npn level=4" },                     .{ "hicumL2_va", bipolar, "npn level=8 flcomp=2.4" },
        .{ "diode", junction, "d is=1e-14" },                         .{ "diode", junction, "d level=3 is=1e-14" },
        .{ "jfet", "vd d 0 3\nvg g 0 0.6\nvx g y 0\nj1 y y 0 q\n", "njf is=1e-14" },
        .{ "jfet2", "vd d 0 3\nvg g 0 0.6\nj1 d g 0 q\n", "njf level=2 is=1e-14" },
        .{ "resistor", "vd d 0 1\nr1 d 0 q 1k\n", "r tc1=1e-3" },
    }) |case| {
        const known = for (@typeInfo(device.Kind).@"enum".field_names) |name| {
            if (std.mem.eql(u8, name, case[0])) break true;
        } else false;
        if (!known) continue; // `-Dmodels=all` has it
        errdefer std.debug.print("{s}\n", .{case[2]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var currents: [4]f64 = undefined;
        for (&currents, [_][2][]const u8{ .{ "", "" }, .{ ".options tnom=50\n", "" }, .{ "", " tnom=50" }, .{ ".options tnom=10\n", " tnom=50" } }) |*current, words| {
            const told = try answer(arena.allocator(), try arena.allocator().print("t\n{s}.model q {s}{s}\n.temp 100\n{s}.op\n", .{ case[1], case[2], words[1], words[0] }));
            current.* = try last(told.results[0], if (std.mem.eql(u8, case[0], "jfet")) "i(vx)" else if (std.mem.eql(u8, case[0], "jfet2")) "i(vg)" else "i(vd)");
        }
        try testing.expect(@abs(currents[0] / currents[2] - 1) > 1e-4);
        try testing.expectApproxEqRel(currents[2], currents[1], 1e-12);
        try testing.expectApproxEqRel(currents[2], currents[3], 1e-12);
        heard += 1;
    }
    try testing.expect(heard >= 5);
}

test "a HICUM transistor names its three nodes or four, and its temperature is its own" {
    // Oracle: VACASK with openvaf-r's build of the same HICUM/L2 3.2.0, the temperature's node at ground: the gain of a
    // stage with 1 kohm. ngspice 47 has release 2.4.0. With self-heating the gain is another.
    if (!@hasField(device.Kind, "hicumL2_va")) return error.SkipZigTest; // `-Dmodels=all` has it
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "t\n.model qm npn level=8 c10=2e-30 qp0=2e-14 {s}\nvdd vdd 0 3\nv1 g 0 dc 0.8 ac 1\nrd vdd d 1k\nq1 d g 0 {s}qm\n.ac lin 1 1k 1k\n.end\n";
    var gains: [3]f64 = undefined;
    for (&gains, [_][2][]const u8{ .{ "", "0 " }, .{ "", "" }, .{ "flsh=1 rth=1e4", "0 " } }) |*gain, words| {
        var buffer: [256]u8 = undefined;
        const told = try answer(arena.allocator(), try std.fmt.bufPrint(&buffer, deck, .{ words[0], words[1] }));
        const column = for (told.results[0].varnames, 0..) |name, at| {
            if (std.mem.eql(u8, name, "v(d)")) break at;
        } else unreachable;
        gain.* = told.results[0].data[2 * column];
    }
    for (gains[0..2]) |gain| try testing.expectApproxEqRel(-104.4039732869551, gain, 1e-6);
    try testing.expect(@abs(gains[2] / gains[0] - 1) > 1e-3);
}

test "a HICUM card of level 8 has its delay unless it names a release of 2.3 or later" {
    // Oracle: ngspice 47 (`hicum2setup.c:477`) on the same stage, a step of 0.2 V at its base, `reltol=1e-5 trtol=1`: the collector 3 and 10 ps on.
    // Its release is 2.4.0 and ours 3.2.0, which are 0.12 mV apart here; the delay is worth 96 and 87.
    if (!@hasField(device.Kind, "hicumL2_va")) return error.SkipZigTest; // `-Dmodels=all` has it
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const late = [2]f64{ 2.91662, 2.39061 };
    const prompt = [2]f64{ 2.82053, 2.30315 };
    for ([_]struct { []const u8, [2]f64 }{ .{ "", late }, .{ "flnqs=0", late }, .{ "flcomp=2.1 flnqs=0", late }, .{ "flcomp=2.3", prompt }, .{ "flcomp=2.3 flnqs=1", late } }) |card| {
        for ([_][]const u8{ "3p", "10p" }, card[1]) |end, wanted| {
            const deck = try std.mem.concat(arena.allocator(), u8, &.{ "delay\n.model qm npn level=8 c10=2e-30 qp0=2e-14 t0=5e-12 alit=0.33 ", card[0], "\nvdd vdd 0 3\nv1 g 0 pulse(0.7 0.9 1p 1p 1p 1n 2n)\nrg g b 50\nrd vdd d 200\nq1 d b 0 0 qm\n.options reltol=1e-5 trtol=1\n.tran 0.05p ", end, " 0 0.05p\n" });
            const told = try answer(arena.allocator(), deck);
            errdefer std.debug.print("card '{s}' after {s}\n", .{ card[0], end });
            try testing.expectApproxEqAbs(wanted, try last(told.results[0], "v(d)"), 3e-4);
        }
    }
}

test "a HICUM card that names no release has its HJEI, and the reader says what release to write" {
    // Oracle: ngspice 47's collector current; its 2.4.0 and our 3.2.0 are 1e-3 apart on this card, HJEI is worth 43% and 60.
    if (!@hasField(device.Kind, "hicumL2_va")) return error.SkipZigTest; // `-Dmodels=all` has it
    for ([_]struct { []const u8, f64, usize }{ .{ "hjei=2", 6.0999631e-6, 1 }, .{ "hjei=0.5", 1.7129434e-5, 1 }, .{ "", 1.0689088e-5, 1 }, .{ "hjei=2 flcomp=2.4", 6.0999631e-6, 0 } }) |card| {
        errdefer std.debug.print("{s}\n", .{card[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const deck = try std.mem.concat(arena.allocator(), u8, &.{ "release\nvg g 0 0.85\nvd d 0 1\nq1 d g 0 0 x\n.model x npn level=8 c10=1e-32 qp0=5e-14 cjei0=1e-13 cjci0=5e-14 t0=5p rci0=50 rbi0=50 re=5 rcx=10 rbx=10 ibeis=1e-20 ", card[0], "\n.op\n" });
        const told = try answerWith(arena.allocator(), &notes, deck);
        try testing.expectApproxEqRel(-card[1], try last(told.results[0], "i(vd)"), 2e-3);
        try testing.expectEqual(card[2], notes.rows.items.len);
    }
}

test "a number without a name is an area right behind the model alone, and else of the list before it or refused" {
    // Oracle: ngspice 47 on each card, `print i(v1)`; what it refuses is refused here. Of a MESFET of level 1 it forgets an area
    // without its name (`inp2z.c`), and is told of; a diode's it cannot read, for its name is then looked for in the number.
    const q = "v1 a 0 3\nv2 b 0 0.7\n.model qm npn is=1e-16 bf=100\n";
    const j = "v1 a 0 3\nv2 g 0 0\n.model jm njf vto=-2 beta=1e-4\n";
    const z = "v1 a 0 3\nv2 g 0 0\n.model zm nmf level=1 vto=-2 beta=1e-3 alpha=2\n";
    const d = "v1 a 0 0.6\n.model dm d is=1e-14\n";
    const m = "v1 a 0 3\nv2 g 0 2\n.model n nmos level=1 vto=0.7 kp=1e-4\n";
    for ([_]struct { []const u8, ?f64, bool }{
        .{ q ++ "q1 a b 0 qm 2", -1.13407e-4, false },                       .{ q ++ "q1 a b 0 0 qm 2 off", -1.13407e-4, false },
        .{ q ++ "q1 a b 0 qm ic=0.7 2", -5.67035e-5, false },                .{ q ++ "q1 a b 0 qm ic=0.7 0", -5.67035e-5, false },
        .{ q ++ "q1 a b 0 0 qm ic=0.7, 2", -5.67035e-5, false },             .{ q ++ "q1 a b 0 qm ic={0.7} '1+1' area=3", -1.70110e-4, false },
        .{ q ++ "q1 a b 0 qm 2 ic=0.7 0", -1.13407e-4, false },              .{ q ++ "q1 a b 0 qm ic=0.7 2 3", null, false },
        .{ q ++ "q1 a b 0 qm off 2", null, false },                          .{ q ++ "q1 a b 0 qm temp=50 2", null, false },
        .{ q ++ "q1 a b 0 qm m=2 3", null, false },                          .{ q ++ "q1 a b 0 qm 2 3", null, false },
        .{ q ++ "q1 a b 0 qm (2)", null, false },                            .{ q ++ "q1 a b 0 qm, 2", null, false },
        .{ j ++ "j1 a g 0 jm 2 off", -8e-4, false },                         .{ j ++ "j1 a g 0 jm ic=1 2", -4e-4, false },
        .{ j ++ "j1 a g 0 jm ic=1 0", -4e-4, false },                        .{ j ++ "j1 a g 0 jm off 2", null, false },
        .{ j ++ "j1 a g 0 jm ic=1 2 3", null, false },                       .{ z ++ "z1 a g 0 zm ic=1 2", -2.5e-3, false },
        .{ z ++ "z1 a g 0 zm ic=1 0 area=2", -5e-3, false },                 .{ z ++ "z1 a g 0 zm 2", -5e-3, true },
        .{ d ++ "d1 a 0 dm 2", -2.37439e-4, false },                         .{ d ++ "d1 a 0 dm ic=0.5", -1.18720e-4, false },
        .{ d ++ "d1 a 0 dm ic=0.5 2", null, false },                         .{ d ++ "d1 a 0 dm off 2", null, false },
        .{ m ++ "m1 a g 0 0 n w=10u l=1u ic=1 0 0", -8.45e-4, false },       .{ m ++ "m1 a g 0 0 n ic=1 0 0 w=10u l=1u", -8.45e-4, false },
        .{ m ++ "m1 a g 0 0 n w=10u l=1u off ic=1 0 m=2", -1.69e-3, false }, .{ m ++ "m1 a g 0 0 n w=10u l=1u ic=1 0 0 5", null, false },
        .{ m ++ "m1 a g 0 0 n 2 w=10u l=1u", null, false },
    }) |case| {
        // A build without the model of a card has nothing to say of it; `-Dmodels=all` has them.
        if (std.mem.find(u8, case[0], "\nq1") != null and !@hasField(device.Kind, "gummel_poon")) continue;
        if (std.mem.find(u8, case[0], "\nj1") != null and !@hasField(device.Kind, "jfet")) continue;
        if (std.mem.find(u8, case[0], "\nz1") != null and !@hasField(device.Kind, "mes")) continue;
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "bare\n", case[0], "\n.op\n" }));
        const due = case[1] orelse {
            try testing.expectError(error.Refused, told);
            continue;
        };
        try testing.expectApproxEqRel(due, try last((try told).results[0], "i(v1)"), 1e-4);
        const is_told = for (notes.rows.items) |note| {
            if (std.mem.find(u8, note.text, "forgets the area of a MESFET") != null) break true;
        } else false;
        try testing.expectEqual(case[2], is_told);
    }
}

test "a device runs at the circuit's temperature, at one of its own, or so much warmer" {
    // Oracle: ngspice 47 on the same deck, `print` with nine digits. BSIM4 is
    // held to 1e-3, for its version is another; the others to 1e-5.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck =
        \\v1 vdd 0 1.0
        \\r1 vdd d 10k
        \\d1 d 0 dio
        \\r2 vdd e 10k
        \\d2 e 0 dio temp=27
        \\r3 vdd f 10k
        \\d3 f 0 dio dtemp=-30
        \\r4 vdd g 20k
        \\m1 g vdd 0 0 old l=1u w=2u
        \\r5 vdd h 5k
        \\m2 h vdd 0 0 new l=100n w=1u
        \\.model dio d is=1e-14 n=1.05 xti=3 eg=1.11 rs=2
        \\.model old nmos level=1 vto=0.4 kp=100u lambda=0.02 phi=0.7 gamma=0.4
        \\.model new nmos level=14 version=4.8.3 vth0=0.4 u0=0.04 toxe=2e-9 ute=-1.5 kt1=-0.11
        \\.option reltol=1e-6
        \\.op
        \\
    ;
    inline for (.{
        .{ ".temp 85", [5]f64{ 0.4933925837, 0.6005009055, 0.5490078818, 0.405596614, 0.2257733294 } },
        .{ ".option temp=85 tnom=40", [5]f64{ 0.5485559071, 0.6465368319, 0.5994516523, 0.3988521362, 0.2157870998 } },
    }) |case| {
        const told = try answer(arena.allocator(), "t\n" ++ case[0] ++ "\n" ++ deck);
        for ([_][]const u8{ "v(d)", "v(e)", "v(f)", "v(g)", "v(h)" }, case[1]) |name, expected| {
            const relative: f64 = if (name[2] == 'h') 1e-3 else 1e-5;
            errdefer std.debug.print("{s} {s}: {d}\n", .{ case[0], name, last(told.results[0], name) catch 0 });
            try testing.expectApproxEqRel(expected, try last(told.results[0], name), relative);
        }
    }
}

test "what a card says of noise counts where the deck asks for one" {
    // Oracle: ngspice 47 `b4set.c`: TNOIMOD 1 makes two nodes inside a transistor where the deck has a `.noise`, else
    // none, whichever analyses stand beside it; IDOVVDS is read in `b4noi.c` alone. The engine's model has LINTNOI.
    const deck = "t\nv1 d 0 1 ac 1\nm1 d d 0 0 n l=1u w=1u\n.model n nmos level=14 {s}\n.op\n.ac dec 1 1 10\n{s}";
    const noise = ".noise v(d) v1 dec 1 1 10\n";
    for ([_]struct { []const u8, []const u8, u32 }{
        .{ "tnoimod=0 lintnoi=1n", noise, 0 },
        .{ "tnoimod=1", noise, 2 },
        .{ "tnoimod=1 lintnoi=1n idovvds=1n", "", 0 },
    }) |case| {
        errdefer std.debug.print("{s} {s}\n", .{ case[0], case[1] });
        var buffer: [256]u8 = undefined;
        var read: Read = undefined;
        try read.init(testing.allocator, try std.fmt.bufPrint(&buffer, deck, .{ case[0], case[1] }), 1);
        defer read.deinit(testing.allocator);
        // The node `d` and the current of `v1` are the circuit's own.
        try testing.expectEqual(2 + case[2], read.job.built.circuit.unknown_count);
    }
}

/// Two BSIM4 transistors: a conducting n of three side by side inside a call, its ends' resistances nodes of their own,
/// and a p of two fingers whose drain stands above its source.
const inner =
    \\inside
    \\.option reltol=1e-9 abstol=1e-16 vntol=1e-13
    \\.model n nmos level=54 version=4.8.2 toxe=2n vth0=0.4 u0=0.045 rdsw=150 rdsmod=1
    \\.model p pmos level=54 version=4.8.2 toxe=2n vth0=-0.4 u0=0.015 rdsw=150
    \\vd d 0 1
    \\vg g 0 0.9
    \\vs s 0 1.2
    \\vlow low 0 0.9
    \\x1 d g cell
    \\.subckt cell d g
    \\m1 d g 0 0 n w=2u l=0.1u m=3
    \\.ends
    \\m2 s 0 low s p w=4u l=0.1u nf=2
    \\
;

test "a value inside a transistor is ngspice's, and is there where it is asked for" {
    // Oracle: ngspice 47's `print @m.x1.m1[id] @m2[id]` and so on, on this deck.
    const Row = struct { []const u8, f64, f64 };
    const wanted = [_]Row{
        .{ "id", 1.605353138998e-3, 6.257801318933e-4 },
        .{ "gm", 5.798192100121e-3, 1.013640980528e-3 },
        .{ "gds", 6.386571627608e-4, 1.301865022816e-3 },
        .{ "gmbs", 2.663211408475e-4, 6.619006593189e-5 },
        .{ "vth", 5.309297942024e-1, 5.349708216923e-1 },
        .{ "vdsat", 2.417428087392e-1, 5.276094434098e-1 },
        .{ "cgg", 7.255099360979e-15, 5.341758217216e-15 },
        .{ "cgso", 1.002295670269e-14, 6.681971135126e-15 },
        .{ "cgdo", 1.002295670269e-14, 6.681971135126e-15 },
    };
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const cards = ".op\n.dc vg 0.8 0.9 0.1\n.tran 1n 2n\n.ac dec 1 1 10\n";
    inline for (wanted) |row| {
        const named = "@m.x1.m1[" ++ row[0] ++ "]";
        const other = "@M2[" ++ row[0] ++ "]";
        const told = try answer(arena.allocator(), inner ++ "vac a 0 0 ac 1\n.save all " ++ named ++ "\n.print dc " ++ other ++ "\n" ++ cards);
        // The points of all three are the same at their end; the small signal has none of its own.
        for (told.results[0..3]) |result| {
            errdefer std.debug.print("{s} {s}\n", .{ result.plotname, row[0] });
            try testing.expectApproxEqRel(row[1], try last(result, named), 2e-6);
            try testing.expectApproxEqRel(row[2], try last(result, "@m2[" ++ row[0] ++ "]"), 2e-6);
            try testing.expectEqual(@as(f64, 1), try last(result, "v(d)"));
        }
        try testing.expectError(error.NoColumn, last(told.results[3], named));
    }
    // Alone, it is all there is beside the scale.
    const told = try answer(arena.allocator(), inner ++ ".save @x1.m1[gm]\n.dc vg 0.8 0.9 0.1\n");
    try testing.expectEqual(@as(usize, 2), told.results[0].varnames.len);
    try testing.expectApproxEqRel(wanted[1][1], try last(told.results[0], "@x1.m1[gm]"), 2e-6);
}

test "a measurement names a value inside a transistor, saved or not" {
    // Oracle: ngspice 47's numbers of the test above, and their quotient.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", inner ++
        \\.dc vg 0.8 0.9 0.1
        \\.save v(d)
        \\.meas dc current find @M.x1.m1[ID] at=0.9
        \\.meas dc efficiency find par('@m.x1.m1[gm]/@m.x1.m1[id]') at=0.9
        \\.meas dc whole param='current*efficiency'
    );
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    const told = try deck.simulate(&memory, arena.allocator(), testing.io, &pool, &notes, &machine, Unpinned{});
    const cards = try deck.measures(arena.allocator(), &notes, .{});
    var values: [3]f64 = undefined;
    output.measureValues(cards, .dc, told.results[0], &values);
    for ([_]f64{ 1.605353138998e-3, 5.798192100121e-3 / 1.605353138998e-3, 5.798192100121e-3 }, values) |wanted, value| try testing.expectApproxEqRel(wanted, value, 2e-6);
    try testing.expectEqual(@as(usize, 0), notes.rows.items.len);
}

test "the slopes inside a transistor are those of its current" {
    // Oracle: the difference of `id` itself over two steps of 10 uV; the velocity limit `vtl` is where ngspice's `gm` is not it.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "slopes\n.option reltol=1e-9 abstol=1e-16 vntol=1e-13\nvd d 0 {s}\nvg g 0 0.8\nvs s 0 {s}\nvb b 0 0\n" ++
        ".model n nmos level=54 version=4.8.2 toxe=2n vth0=0.4 u0=0.045 rdsw=150 vtl=1e5\nm1 d g s b n w=2u l=0.1u\n" ++
        ".save @m1[id] @m1[{s}]\n.dc {s}\n";
    const Case = struct { []const u8, []const u8, []const u8, []const u8, f64 };
    for ([_]Case{
        .{ "1", "0", "gm", "vg 0.79999 0.80001 10u", 1 },
        .{ "1", "0", "gds", "vd 0.99999 1.00001 10u", 1 },
        .{ "1", "0", "gmbs", "vb -10u 10u 10u", 1 },
        // Drain below source: the end called drain is where the channel starts, and `id` stays positive.
        .{ "0", "0.3", "gds", "vs 0.29999 0.30001 10u", 1 },
        .{ "0", "0.3", "gm", "vg 0.79999 0.80001 10u", 1 },
    }) |case| {
        var buffer: [512]u8 = undefined;
        errdefer std.debug.print("{s} {s}\n", .{ case[2], case[3] });
        const told = try answer(arena.allocator(), try std.fmt.bufPrint(&buffer, deck, .{ case[0], case[1], case[2], case[3] }));
        const data = told.results[0].data;
        try testing.expectEqual(@as(usize, 9), data.len);
        try testing.expectApproxEqRel((data[7] - data[1]) / (data[6] - data[0]), data[5], 1e-5);
    }
}

test "a value nobody can give is named, with those the model has" {
    // Oracle: the names `models/bsim4va.va` declares, and the elements of the deck.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", inner ++ ".save v(d) @m2[ft] @m9[id] @vd[dc] @m2[gm\n.op\n");
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    const told = try deck.simulate(&memory, arena.allocator(), testing.io, &pool, &notes, &machine, Unpinned{});
    try testing.expectEqual(@as(usize, 1), told.results[0].varnames.len);
    const none = " is not given: it is no transistor or diode of an '.op', '.dc' or '.tran'";
    for ([_][]const u8{
        "'@m2[ft]' is not given: its model names vth vdsat id gm gds gmbs cgso cgdo cgg",
        "'@m9[id]'" ++ none,
        "'@vd[dc]'" ++ none,
        "nothing called 'v(@m2[gm)' to save",
    }, notes.rows.items) |wanted, note| try testing.expectEqualStrings(wanted, note.text);
    try testing.expectEqual(@as(usize, 4), notes.rows.items.len);
}

test "the workers do not show in the circuit" {
    // Oracle: one worker's circuit.
    const gpa = testing.allocator;
    var one: Read = undefined;
    try one.init(gpa, everything, 1);
    defer one.deinit(gpa);
    try testing.expectEqual(@as(usize, 4), one.job.session.queries.len);
    for ([_]u32{ 2, 4 }) |workers| {
        var several: Read = undefined;
        try several.init(gpa, everything, workers);
        defer several.deinit(gpa);
        try expectSame(&several.job.built.circuit, &one.job.built.circuit);
    }
}

test "every allocation that fails is an error, and nothing is left behind" {
    // Oracle: std's allocator that fails each allocation in turn and counts what is left.
    const Reader = struct {
        fn read(gpa: Allocator, pool: *exec.Pool) !void {
            var notes: frontend.Notes = .init(gpa);
            defer notes.deinit();
            var deck = try frontend.readText(gpa, testing.io, pool, &notes, "deck", everything);
            defer deck.deinit();
            try buildAll(gpa, &deck, pool, &notes);
        }
    };
    var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
    defer pool.deinit(testing.allocator);
    // Once ahead: an arena pads a piece by where it lies, and the first run's lie elsewhere than those of all runs behind it, by a node more.
    var ahead: testing.FailingAllocator = .init(testing.allocator, .{ .resize_fail_index = 0 });
    try Reader.read(ahead.allocator(), &pool);
    try testing.checkAllAllocationFailures(testing.allocator, Reader.read, .{&pool});
}

test "a damaged deck is read or refused, never more" {
    // Oracle: the assertions of the reader and of the core, which are on in this build.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var random: std.Random.DefaultPrng = .init(20261223);
    const source = random.random();
    const alphabet = "0 1=(){}'+-*/.,;$\n\t\"ex<>&|?:!^%\\\x00\xffmvrsn";
    var accepted: u32 = 0;
    for (0..1500) |round| {
        var text: [everything.len + 64]u8 = undefined;
        @memcpy(text[0..everything.len], everything);
        var length = everything.len;
        for (0..1 + round % 3) |_| {
            const at = source.uintLessThan(usize, length);
            switch (source.uintLessThan(u8, 4)) {
                0 => text[at] = alphabet[source.uintLessThan(usize, alphabet.len)],
                1 => { // a stretch is lost
                    const lost = @min(length - at, source.uintLessThan(usize, 12));
                    std.mem.copyForwards(u8, text[at .. length - lost], text[at + lost .. length]);
                    length -= lost;
                },
                2 => { // a stretch is written over another
                    const from = source.uintLessThan(usize, length);
                    const count = @min(length - @max(at, from), 16);
                    std.mem.copyForwards(u8, text[at..][0..count], everything[from..][0..count]);
                },
                else => std.mem.swap(u8, &text[at], &text[source.uintLessThan(usize, length)]),
            }
        }
        errdefer std.debug.print("{s}\n", .{text[0..length]});
        var notes: frontend.Notes = .init(gpa);
        defer notes.deinit();
        var deck = frontend.readText(gpa, testing.io, &pool, &notes, "deck", text[0..length]) catch |err| switch (err) {
            error.Refused => continue,
            else => return err,
        };
        defer deck.deinit();
        buildAll(gpa, &deck, &pool, &notes) catch |err| switch (err) {
            error.Refused => continue,
            else => return err,
        };
        accepted += 1;
    }
    // Most damage is a fault; some is a new name or a lost comment, and those run the whole way.
    try testing.expect(accepted > 40);
}

test "a floating gate behind its own resistance rests where one without it does, and is told" {
    // Oracle: ngspice 47 by its transient op in steps of 1 ps, 0.557332 V without the resistance; a resistance no current flows in moves nothing.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ "0", "1", "2" }) |mode| {
        errdefer std.debug.print("rgatemod {s}\n", .{mode});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const deck = try arena.allocator().print("float\n.option reltol=1e-6\n.model n nmos level=54 version=4.8 toxe=1.8e-9 vth0=0.3 u0=300 rshg=5 rgatemod={s}\nv1 a 0 1.2\nc1 a g 10f\nc2 g 0 10f\nrd a d 10k\nm1 d g 0 0 n w=1u l=0.1u\n.op\n", .{mode});
        const told = try answerWith(arena.allocator(), &notes, deck);
        try testing.expect(told.statuses[0] == .complete);
        try testing.expectApproxEqAbs(@as(f64, 0.557332), try last(told.results[0], "v(g)"), 5e-6);
        for (notes.rows.items) |note| {
            if (std.mem.find(u8, note.text, "no DC current reaches g") != null) break;
        } else return error.NotTold;
    }
}
