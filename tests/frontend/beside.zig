//! Suite: a session beside another of the same circuit with other values (`run.Kept`): the bytes it has alone, by every
//! analysis that reads the pattern another way, with nothing symbolic done; the answer it has from the other's points; many
//! at once on one; what may not stand on another; and what of a deck goes side by side, corners and the points of a sweep.
//! Cites: docs/DECISIONS.md KR14 and KR19.
//!
//! Contents:
//! - `Unpinned.prepare(_: Unpinned, _: *run.Session) void`: leaves every choice to the planner.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");
const output = @import("output");
const plan = @import("plan");
const probe = @import("probe");
const run = @import("run");
const asked = @import("asked.zig");
const machine = asked.machine;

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

/// As the command has it: a thread is the most that a run gets, and the others are for runs beside it.
const Crowd = struct {
    alone: u32 = 1,

    pub fn prepare(_: Crowd, _: *run.Session) void {}
};

/// Every run waits here for `count` of them, or ten seconds: whoever runs one after the other meets nobody. With `only`, that one to come waits alone.
const Meeting = struct {
    alone: u32 = 1,
    count: u32,
    came: *std.atomic.Value(u32),
    missed: *std.atomic.Value(bool),
    only: ?u32 = null,

    pub fn prepare(meeting: Meeting, _: *run.Session) void {
        const before = meeting.came.fetchAdd(1, .monotonic);
        if (meeting.only) |only| if (before != only) return;
        const began: std.Io.Timestamp = .now(testing.io, .awake);
        while (meeting.came.load(.monotonic) < meeting.count) {
            if (began.untilNow(testing.io, .awake).nanoseconds > 10 * std.time.ns_per_s) return meeting.missed.store(true, .monotonic);
            std.Thread.yield() catch {};
        }
    }
};

/// What the command does with a deck: the first circuit built ahead, then all of it with `threads` threads.
fn simulated(arena: Allocator, notes: *frontend.Notes, text: []const u8, threads: u32, setup: anytype) !frontend.Simulated {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, threads);
    defer pool.deinit(gpa);
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    var deck = try frontend.readText(gpa, testing.io, &pool, notes, "deck", text);
    defer deck.deinit();
    const passes = try deck.passes(arena, notes);
    deck.ahead = try deck.build(frontend.aheadIn(&memory, passes), &pool, notes, &machine, passes[0]);
    return deck.simulate(&memory, arena, testing.io, &pool, notes, &machine, setup);
}

test "corners begin at once where there is a worker for each, with the bytes that each has alone" {
    // Oracle: the deck with one temperature typed, bit for bit; and a meeting that only runs beside each other can hold. Before KR19 the first
    // ran alone and the other two waited for it.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const asks = amplifier ++ ".param p=1 q=1\n.tran 1n 200n\n.step temp list ";
    var came: std.atomic.Value(u32) = .init(0);
    var missed: std.atomic.Value(bool) = .init(false);
    const met = try simulated(arena.allocator(), &notes, asks ++ "-40 27 125\n", 3, Meeting{ .count = 3, .came = &came, .missed = &missed });
    try testing.expect(!missed.load(.monotonic));
    for ([_]u32{ 1, 2, 8 }) |threads| {
        const all = try simulated(arena.allocator(), &notes, asks ++ "-40 27 125\n", threads, Crowd{});
        try testing.expectEqual(3, all.results.len);
        for (all.results, met.results) |one, other| try testing.expectEqualSlices(u64, @ptrCast(one.data), @ptrCast(other.data));
    }
    inline for (.{ "-40", "27", "125" }, 0..) |degrees, at| {
        const alone = try simulated(arena.allocator(), &notes, asks ++ degrees ++ "\n", 1, Crowd{});
        try testing.expectEqualSlices(u64, @ptrCast(alone.results[0].data), @ptrCast(met.results[at].data));
    }
}

test "a run that takes long keeps none waiting that another worker could take" {
    // Oracle: of six corners on two workers the third to come waits until all six have. Dealt out before, in equal parts, one of them lay behind it.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    var came: std.atomic.Value(u32) = .init(0);
    var missed: std.atomic.Value(bool) = .init(false);
    const text = amplifier ++ ".param p=1 q=1\n.op\n.step temp list -40 0 27 50 85 125\n";
    const told = try simulated(arena.allocator(), &notes, text, 2, Meeting{ .count = 6, .came = &came, .missed = &missed, .only = 2 });
    try testing.expectEqual(6, told.results.len);
    try testing.expect(!missed.load(.monotonic));
}

test "of runs that begin at once the first that is refused is told, and none behind it" {
    // Oracle: the order of the deck: two of its temperatures lie under absolute zero, and one worker comes to the first of them alone.
    for ([_]u32{ 1, 4 }) |threads| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, simulated(arena.allocator(), &notes, amplifier ++ ".param p=1 q=1\n.op\n.step temp list 27 -300 -400 85\n", threads, Crowd{}));
        try testing.expectEqual(1, notes.rows.items.len);
        try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "-300 degrees") != null);
    }
}

test "a sweep that takes a pass a point is whole and in order, and measured whole, whatever its points were beside" {
    // Oracle: by hand. A divider of r1 = 1k (1 + 5m (T - 27)) over r2 = 1k gives 1 / (2 + 5m (T - 27)): 0.4 at 127 degrees, where T passes none of
    // the points, 0.75 apart from -40 up. A second sweep, of r2, follows in the same deck, and an operating point goes before both.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const text = "divider\nv1 a 0 1\nr1 a b 1k tc1=5m\nr2 b 0 1k\n.op\n.dc temp -40 150 0.75\n.dc r2 1k 3k 100\n.meas dc warm when v(b)=0.4\n";
    var first: ?frontend.Simulated = null;
    for ([_]u32{ 1, 2, 8 }) |threads| {
        const told = try simulated(arena.allocator(), &notes, text, threads, Crowd{});
        try testing.expectEqual(3, told.results.len);
        const warm, const wide = .{ told.results[1], told.results[2] };
        try testing.expectEqual(254, warm.npoints);
        try testing.expectEqual(21, wide.npoints);
        for ([_]core.Result{ warm, wide }, 0..) |table, which| {
            const width = table.varnames.len;
            const b = for (table.varnames, 0..) |name, at| {
                if (std.mem.eql(u8, name, "v(b)")) break at;
            } else return error.NoSuchColumn;
            for (0..table.npoints) |point| {
                const at: f64 = if (which == 0) -40 + 0.75 * @as(f64, @floatFromInt(point)) else 1e3 + 100 * @as(f64, @floatFromInt(point));
                try testing.expectApproxEqAbs(at, table.data[width * point], 1e-9 * @abs(at));
                try testing.expectApproxEqRel(if (which == 0) 1 / (2 + 5e-3 * (at - 27)) else at / (at + 1e3), table.data[width * point + b], 1e-9);
            }
        }
        var measured: [1]f64 = undefined;
        output.measureValues(told.measures[1], .dc, warm, &measured);
        try testing.expectApproxEqAbs(127, measured[0], 1e-2);
        if (first) |one| for (one.results, told.results) |a, c| try testing.expectEqualSlices(u64, @ptrCast(a.data), @ptrCast(c.data));
        first = first orelse told;
    }
}

test "runs of a deck side by side on a card have the bytes that each has one at a time" {
    // Oracle: the same deck on one worker, whose runs follow one another. On five the first goes alone, for only a run says what it takes of the card's memory,
    // and the four behind it at once.
    if (!exec.capability(.cuda).available()) return;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = try cardDeck(arena.allocator(), ".option evaluate=cuda\n", ".step param load list 1f 2f 3f 4f 5f\n.tran 0.01n 1n\n");
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const want = try asked.answerBy(arena.allocator(), &notes, 1, text);
    const got = try asked.answerBy(arena.allocator(), &notes, 5, text);
    try testing.expectEqual(5, want.results.len);
    for (want.results, got.results, want.statuses, got.statuses) |one, beside, ended, status| {
        try testing.expectEqual(.complete, ended);
        try testing.expectEqual(ended, status);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(one.data), std.mem.sliceAsBytes(beside.data));
    }
}

/// A chain of twenty inverters whose transistors have a kernel on a card, its loads by `load`, between `head` and `cards`.
fn cardDeck(arena: Allocator, head: []const u8, cards: []const u8) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.print(arena, "card\n{s}.model n nmos level=54 toxe=2.2n vth0=0.32 k1=0.35 u0=0.028\n.model p pmos level=54 toxe=2.3n vth0=-0.33 k1=0.36 u0=0.0095\n" ++
        ".param load=1f\nvdd v 0 1.2\nvin o0 0 pulse(0 1.2 0.1n 0.05n 0.05n 0.4n 1n)\n", .{head});
    for (1..21) |stage| try text.print(arena, "mn{0d} o{0d} o{1d} 0 0 n w=1u l=0.1u ad=1e-13 as=1e-13 pd=1.3u ps=1.3u\nmp{0d} o{0d} o{1d} v v p w=2u l=0.1u ad=2e-13 as=2e-13 pd=2.1u ps=2.1u\nc{0d} o{0d} 0 {{load*{0d}}}\n", .{ stage, stage - 1 });
    try text.appendSlice(arena, cards);
    return text.items;
}

/// A card that no computer here has, as `tools/spice.zig` asks for one that it chose by itself.
const Absent = struct {
    pub fn prepare(_: Absent, session: *run.Session) void {
        session.overrides = .{ .evaluate = .hip, .linear = .held_factor };
        session.otherwise = .{};
    }
};

test "a card that is not to be had is told in one line where the program chose it, and ends the run where the deck did" {
    // Oracle: the deck without a card, bit for bit, and docs/frontend/7-analyses.md: a warning with its reason, and by name a refusal.
    if (comptime !@import("../fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    if (exec.capability(.hip).available()) return;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const text = try cardDeck(arena.allocator(), "", ".tran 0.01n 1n\n");
    const want = try asked.answerBy(arena.allocator(), &notes, 1, text);
    const before = notes.rows.items.len;
    const got = try asked.answerAs(arena.allocator(), &notes, 1, text, Absent{});
    try testing.expectEqual(before + 1, notes.rows.items.len);
    try testing.expectEqualStrings("the processor ran this: no graphics card opens", notes.rows.items[before].text);
    try testing.expectEqual(.complete, got.statuses[0]);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(want.results[0].data), std.mem.sliceAsBytes(got.results[0].data));
    const named = try asked.answerBy(arena.allocator(), &notes, 1, try cardDeck(arena.allocator(), ".option evaluate=hip\n", ".tran 0.01n 1n\n"));
    try testing.expectEqual(plan.Field.evaluate, named.refusal.?.pin.field);
    try testing.expectEqual(0, named.results[0].npoints);
}
