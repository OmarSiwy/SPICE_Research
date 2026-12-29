//! Suite: a session beside another of the same circuit with other values (`run.Kept`): the bytes it has alone, by every
//! analysis that reads the pattern another way, with nothing symbolic done; the answer it has from the other's points; many
//! at once on one; and what may not stand on another.
//! Cites: docs/DECISIONS.md KR14.
//!
//! Contents:
//! - `Unpinned.prepare(_: Unpinned, _: *run.Session) void`: leaves every choice to the planner.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");
const probe = @import("probe");
const run = @import("run");
const machine = @import("asked.zig").machine;

/// Two stages of transistors with sizes, a resistor and a capacitor that go by `p` and `q`, and the cards that ask.
const amplifier = "amplifier\n.model n nmos level=54 version=4.8 toxe=4n vth0=0.45 rdsw=150\n.model p pmos level=54 version=4.8 toxe=4n vth0=-0.45 rdsw=300\n" ++
    "vdd d 0 {1.7+0.1*q}\nvin g 0 dc 0.7 ac 1 sin(0.7 0.05 10meg)\nm1 a g 0 0 n w={8u*p} l=0.2u\nr1 d a {8k*q}\nm2 o a d d p w={6u*p} l=0.2u\n" ++
    "r2 o 0 5k\nc1 a o {20f*q}\nc2 o 0 {50f*p}\n";

/// The circuit and session of a deck at `p` and `q`.
const At = struct {
    deck: frontend.Deck,
    notes: *frontend.Notes,
    job: frontend.Job,

    fn init(at: *At, notes: *frontend.Notes, text: []const u8, p: f64, q: f64) !void {
        const gpa = testing.allocator;
        errdefer for (notes.rows.items) |note| std.debug.print("{d}: {s}\n", .{ note.line, note.text });
        const whole = try std.fmt.allocPrint(gpa, "{s}.param p={d} q={d}\n", .{ text, p, q });
        defer gpa.free(whole);
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        at.deck = try frontend.readText(gpa, testing.io, &pool, notes, "deck", whole);
        errdefer at.deck.deinit();
        at.job = try at.deck.build(gpa, &pool, notes, &machine, .{});
    }

    fn deinit(at: *At) void {
        at.job.deinit();
        at.deck.deinit();
    }
};

/// What a run did: its regions of symbolic work, and its transistors evaluated.
const Work = struct { symbolic: u64 = 0, evaluated: u64 = 0 };

const Unpinned = struct {
    pub fn prepare(_: Unpinned, _: *run.Session) void {}
};

// ---- private ----

/// What a run of `session` comes to, and what it did.
fn ran(arena: Allocator, session: run.Session) !struct { run.Report, Work } {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const rows: u32 = @intCast(session.queries.len * run.rows_per_query);
    var ledger: probe.Ledger = try .init(gpa, 1, rows);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, &pool, &ledger, session);
    for (report.statuses) |status| try testing.expectEqual(.complete, status);
    var work: Work = .{};
    for (0..rows) |row| {
        work.symbolic += ledger.totals(.from(row), .symbolic).calls;
        work.evaluated += ledger.totals(.from(row), .evaluate).items;
    }
    return .{ report, work };
}

/// Bit for bit: columns, points and values.
fn expectSame(one: run.Report, other: run.Report) !void {
    for (one.results, other.results) |a, b| {
        errdefer std.debug.print("{s}\n", .{a.plotname});
        try testing.expectEqual(a.npoints, b.npoints);
        try testing.expectEqualSlices(u64, @ptrCast(a.data), @ptrCast(b.data));
    }
}

/// One of several sessions on one kept run, on a thread of its own.
fn repeated(session: run.Session, wanted: run.Report, failure: *?anyerror) void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for (0..4) |_| {
        const report, _ = ran(arena.allocator(), session) catch |err| {
            failure.* = err;
            return;
        };
        expectSame(wanted, report) catch |err| {
            failure.* = err;
        };
    }
}

// ---- tests ----

test "a run beside another has the bytes it has alone, and builds no pattern" {
    // Oracle: the same session with nothing to stand on. `.op` alone is solved on a pattern without charges, `.ac` and
    // `.noise` on the whole one, `.tran` on the one without the sources' nodes.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    for ([_][]const u8{ ".op\n", ".dc vin 0.6 0.8 0.05\n", ".op\n.ac dec 5 1k 10g\n.noise v(o) vin dec 2 1k 1g\n", ".tran 1n 100n\n", ".sens v(o)\n" }) |cards| {
        errdefer std.debug.print("{s}\n", .{cards});
        const text = try std.mem.concat(arena.allocator(), u8, &.{ amplifier, cards });
        var nominal: At = undefined;
        try nominal.init(&notes, text, 1, 1);
        defer nominal.deinit();
        var kept: run.Kept = .{ .gpa = testing.allocator };
        defer kept.deinit();
        const first, const before = try ran(arena.allocator(), nominal.job.session);
        nominal.job.session.keep = &kept;
        const keeping, _ = try ran(arena.allocator(), nominal.job.session);
        try expectSame(first, keeping);
        try testing.expect(kept.serves());
        for ([_][2]f64{ .{ 1, 1 }, .{ 1.3, 1 }, .{ 1, 0.8 }, .{ 0.7, 1.2 } }) |values| {
            var other: At = undefined;
            try other.init(&notes, text, values[0], values[1]);
            defer other.deinit();
            const alone, _ = try ran(arena.allocator(), other.job.session);
            other.job.session.beside = .{ .kept = &kept };
            const beside, const work = try ran(arena.allocator(), other.job.session);
            try expectSame(alone, beside);
            // The start in waves has a region of its own for its graph; the pattern's three are gone.
            try testing.expect(work.symbolic < before.symbolic);
        }
    }
}

test "a run beside another of a thousand unlike transistors reads its own cards" {
    // Oracle: the same session with nothing to stand on. So many cards are held by the first of their model (DECISIONS UC2), and the layout stood on has a table of
    // what they differ in, which is another run's.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    var text: std.Io.Writer.Allocating = .init(arena.allocator());
    try text.writer.writeAll("sizes\n.model n nmos level=54 version=4.8 toxe=4n vth0=0.45\nvdd d 0 1.8\nvin g 0 0.9\n.op\n");
    for (0..1100) |k| try text.writer.print("r{0d} d a{0d} 5k\nm{0d} a{0d} g 0 0 n w={{{1d}n*p}} l=0.2u\n", .{ k, 1000 + k });
    var nominal: At = undefined;
    try nominal.init(&notes, text.written(), 1, 1);
    defer nominal.deinit();
    var kept: run.Kept = .{ .gpa = testing.allocator };
    defer kept.deinit();
    nominal.job.session.keep = &kept;
    const first, _ = try ran(arena.allocator(), nominal.job.session);
    var other: At = undefined;
    try other.init(&notes, text.written(), 1.2, 1);
    defer other.deinit();
    const alone, _ = try ran(arena.allocator(), other.job.session);
    try testing.expect(!std.mem.eql(u8, std.mem.sliceAsBytes(first.results[0].data), std.mem.sliceAsBytes(alone.results[0].data)));
    try testing.expect(kept.holds(other.job.session));
    other.job.session.beside = .{ .kept = &kept };
    const beside, _ = try ran(arena.allocator(), other.job.session);
    try expectSame(alone, beside);
}

test "from the points of another run Newton finds the point of the circuit itself, with fewer evaluations" {
    // Oracle: the circuit's own run at tolerances a million times tighter; the rest is what either run may be off by.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const text = amplifier ++ ".op\n";
    var nominal: At = undefined;
    try nominal.init(&notes, text, 1, 1);
    defer nominal.deinit();
    var kept: run.Kept = .{ .gpa = testing.allocator, .wants_points = true };
    defer kept.deinit();
    nominal.job.session.keep = &kept;
    _ = try ran(arena.allocator(), nominal.job.session);
    for ([_][2]f64{ .{ 1, 1 }, .{ 1.02, 1 }, .{ 0.98, 1.01 }, .{ 1.1, 1 }, .{ 1.1, 1.1 }, .{ 0.9, 1 }, .{ 0.85, 0.9 } }) |values| {
        var other: At = undefined;
        try other.init(&notes, text, values[0], values[1]);
        defer other.deinit();
        _, const usual = try ran(arena.allocator(), other.job.session);
        var session = other.job.session;
        session.beside = .{ .kept = &kept, .starts = kept.points };
        const beside, const evaluated = try ran(arena.allocator(), session);
        session = other.job.session;
        session.accuracy.reltol, session.accuracy.vntol, session.accuracy.abstol = .{ 1e-9, 1e-12, 1e-18 };
        const careful, _ = try ran(arena.allocator(), session);
        for (careful.results[0].data, beside.results[0].data) |wanted, value| try testing.expectApproxEqAbs(wanted, value, 1e-12 + 1e-12 * @abs(wanted));
        if (@abs(values[0] - 1) < 0.05) try testing.expect(2 * evaluated.evaluated < usual.evaluated);
    }
}

test "many sessions at once stand on one kept run" {
    // Oracle: the session alone, bit for bit.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const text = amplifier ++ ".op\n.ac dec 5 1k 10g\n";
    var nominal: At = undefined;
    try nominal.init(&notes, text, 1, 1);
    defer nominal.deinit();
    var kept: run.Kept = .{ .gpa = testing.allocator };
    defer kept.deinit();
    nominal.job.session.keep = &kept;
    _ = try ran(arena.allocator(), nominal.job.session);
    var others: [4]At = undefined;
    var ready: usize = 0;
    defer for (others[0..ready]) |*other| other.deinit();
    var wanted: [4]run.Report = undefined;
    for (&others, &wanted, 1..) |*other, *report, k| {
        try other.init(&notes, text, 1 + 0.1 * @as(f64, @floatFromInt(k)), 1);
        ready += 1;
        report.*, _ = try ran(arena.allocator(), other.job.session);
        other.job.session.beside = .{ .kept = &kept };
    }
    var failures: [4]?anyerror = @splat(null);
    var threads: [4]std.Thread = undefined;
    for (&threads, &others, wanted, &failures) |*thread, *other, report, *failure| thread.* = try .spawn(.{}, repeated, .{ other.job.session, report, failure });
    for (threads) |thread| thread.join();
    for (failures) |failure| if (failure) |err| return err;
}

test "a circuit of another shape does not stand on a kept run" {
    // Oracle: by hand: a series resistance that is zero takes two unknowns out of a transistor, and equal cards are one batch.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const text = "shape\n.model n nmos level=1 vto=0.4 kp=200u rd={10*(p-1)}\n.model m nmos level=1 vto=0.4 kp=200u\nvdd d 0 1.8\n" ++
        "r1 d a 1k\nm1 a d 0 0 n w=1u l=1u\nm2 a d 0 0 m w={1u*q} l=1u\nm3 a d 0 0 m w=2u l=1u\n.op\n";
    var nominal: At = undefined;
    try nominal.init(&notes, text, 2, 1);
    defer nominal.deinit();
    var kept: run.Kept = .{ .gpa = testing.allocator };
    defer kept.deinit();
    nominal.job.session.keep = &kept;
    _ = try ran(arena.allocator(), nominal.job.session);
    for ([_]struct { [2]f64, bool }{ .{ .{ 2, 1 }, true }, .{ .{ 3, 1.5 }, true }, .{ .{ 1, 1 }, false }, .{ .{ 2, 2 }, false } }) |case| {
        var other: At = undefined;
        try other.init(&notes, text, case[0][0], case[0][1]);
        defer other.deinit();
        try testing.expectEqual(case[1], kept.holds(other.job.session));
    }
}

test "a circuit built ahead of a deck's runs lasts as long as they stand on it" {
    // Oracle: the same deck with nothing built ahead, bit for bit; and `run.Memory`, which in a checked build ends the program
    // where a run leaves a piece of it in use. The command built the first circuit there and ended by a signal (28 December 2026).
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var tables: [2]core.Result = undefined;
    for (&tables, [_]bool{ false, true }) |*table, is_ahead| {
        var memory: run.Memory = .init(gpa, testing.io);
        defer memory.deinit();
        var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", amplifier ++ ".param p=1 q=1\n.dc vdd 1 1.8 0.1 vin 0 1 0.1\n.dc vin 0 1 0.02\n");
        defer deck.deinit();
        const passes = try deck.passes(arena.allocator(), &notes);
        try testing.expect(passes.len > 1);
        if (is_ahead) deck.ahead = try deck.build(frontend.aheadIn(&memory, passes), &pool, &notes, &machine, passes[0]);
        const told = try deck.simulate(&memory, arena.allocator(), testing.io, &pool, &notes, &machine, Unpinned{});
        try testing.expectEqual(2, told.results.len);
        table.* = told.results[1];
    }
    try testing.expectEqualSlices(u64, @ptrCast(tables[0].data), @ptrCast(tables[1].data));
}

test "a circuit that can hold two states leaves no point to start at, and one that has a single state does" {
    // Oracle: by hand: two inverters in a loop, a trigger inside its band and one beside it hold two states, or would with
    // another draw; a chain, a ring of three, whose one point swings, an amplifier and a divider have one.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const cards = "states\n.model n nmos level=1 vto=0.4 kp=200u lambda=0.05\n.model p pmos level=1 vto=-0.4 kp=80u lambda=0.05\nvdd v 0 1.2\n" ++
        ".subckt inv a y\nmp y a v v p w=5u l=1u\nmn y a 0 0 n w=2u l=1u\n.ends\n.global v\n";
    const trigger = "vin in 0 {p}\nmp1 pm in v v p w=10u l=1u\nmp2 out in pm v p w=10u l=1u\nmn2 out in nm 0 n w=4u l=1u\nmn1 nm in 0 0 n w=4u l=1u\nmp3 0 out pm v p w=10u l=1u\nmn3 v out nm 0 n w=4u l=1u\n";
    for ([_]struct { []const u8, f64, bool }{
        .{ "x1 a b inv\nx2 b a inv\n", 1, false },
        .{ "x1 a b inv\nx2 b a inv\nr1 a 0 5k\n", 1, false },
        .{ trigger, 0.6, false },
        .{ trigger, 0.3, false },
        .{ "vin in 0 0.5\nx1 in a inv\nx2 a b inv\nx3 b c inv\n", 1, true },
        .{ "x1 a b inv\nx2 b c inv\nx3 c a inv\n", 1, true },
        .{ "vin in 0 0.55\nm1 a in 0 0 n w=5u l=1u\nr1 v a 10k\nr2 a 0 100k\n", 1, true },
        .{ "r1 v a 1k\nr2 a 0 1k\n", 1, true },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var at: At = undefined;
        try at.init(&notes, try std.mem.concat(arena.allocator(), u8, &.{ cards, case[0], ".op\n" }), case[1], 1);
        defer at.deinit();
        var kept: run.Kept = .{ .gpa = testing.allocator, .wants_points = true };
        defer kept.deinit();
        at.job.session.keep = &kept;
        _ = try ran(arena.allocator(), at.job.session);
        try testing.expectEqual(case[2], !std.math.isNan(kept.points[0]));
    }
}
