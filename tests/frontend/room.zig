//! Suite: whether what a deck asks for has room. A netlist in; what is said before it runs out.
//! Cites: docs/DECISIONS.md KM11.
//!
//! Contents: tests only, and `prepare`, as `simulate` asks for it.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");
const output = @import("output");
const registry = @import("registry");
const run = @import("run");
const asked = @import("asked.zig");
const machine = asked.machine;

const circuit = "room\n.param t=1u\nv1 a 0 1 ac 1\nv2 c 0 1\nr1 a b 1k\nr2 b c 1k\nc1 b 0 1n\n";

/// A system that has nothing to spare the first time it is asked for more than `longest` bytes in one piece, which is for the points of a run that is long enough.
const Short = struct {
    longest: usize,
    has_refused: bool = false,

    fn allocator(short: *Short) Allocator {
        return .{ .ptr = short, .vtable = &.{ .alloc = alloc, .resize = Allocator.noResize, .remap = Allocator.noRemap, .free = free } };
    }

    fn alloc(context: *anyopaque, len: usize, alignment: std.mem.Alignment, address: usize) ?[*]u8 {
        const short: *Short = @ptrCast(@alignCast(context));
        if (len <= short.longest or short.has_refused) return testing.allocator.rawAlloc(len, alignment, address);
        short.has_refused = true;
        return null;
    }

    fn free(_: *anyopaque, bytes: []u8, alignment: std.mem.Alignment, address: usize) void {
        testing.allocator.rawFree(bytes, alignment, address);
    }
};

/// Has every run put its points on a disk.
const Spooled = struct {
    spool: *core.Spool,

    pub fn prepare(setup: Spooled, session: *run.Session) void {
        session.spool = setup.spool;
    }
};

/// Runs so many steps at once; null leaves it to the planner.
const Pinned = struct {
    window: ?u32,

    pub fn prepare(setup: Pinned, session: *run.Session) void {
        session.overrides.window = setup.window;
    }
};

// ---- private ----

/// What is said of `circuit` with `cards`: a refusal, a warning or nothing, in `notes`.
fn checked(notes: *frontend.Notes, cards: []const u8) !void {
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var deck = try frontend.readText(gpa, testing.io, &pool, notes, "deck", try arena.allocator().print("{s}{s}", .{ circuit, cards }));
    defer deck.deinit();
    const passes = try deck.passes(arena.allocator(), notes);
    deck.ahead = try deck.build(gpa, &pool, notes, &machine, passes[0]);
    var spool: core.Spool = .init(gpa, testing.io, null, 1);
    defer spool.deinit();
    return frontend.checkRoom(&deck, gpa, &pool, notes, &machine, passes, &spool);
}

/// A file of `answers` in `format`, as it is written. In `arena`.
fn fileOf(arena: Allocator, folder: std.testing.TmpDir, answers: *const frontend.Simulated, format: output.Format) ![]const u8 {
    try answers.write(testing.allocator, testing.io, .{ .format = format, .path = try arena.print(".zig-cache/tmp/{s}/answers", .{folder.sub_path}) });
    return folder.dir.readFileAlloc(testing.io, "answers", arena, .unlimited);
}

// ---- tests ----

test "what surely has no room is refused before it runs, whatever asks for it" {
    // Oracle: by hand, each over 10 TB, which no machine that runs this has free, on its disk or in memory.
    for ([_][2][]const u8{
        .{ ".tran 1f 1", "1000000000 million points of 6 columns, " },
        .{ ".ac lin 100meg 1 1g\n.step param t 1 1000 1", "100 million points of 6 columns in each of 1000 runs, " },
        .{ ".dc v1 0 1 10n\n.step param t 1 10000 1", "100 million points of 6 columns in each of 10000 runs, " },
        .{ ".noise v(b) v1 lin 100meg 1 1g\n.mc 10000", "100 million points of 5 columns in each of 10000 runs, " },
        .{ ".dc v1 0 1 10n v2 0 1 100u", "points of 6 columns, " },
        .{ ".tran 1p 1\n.mc 10", "1000000 million points of 6 columns in each of 10 runs, " },
    }) |row| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer for (notes.rows.items) |note| std.debug.print("{s}: {s}\n", .{ row[0], note.text });
        try testing.expectError(error.Refused, checked(&notes, row[0]));
        const note = notes.rows.items[notes.rows.items.len - 1];
        try testing.expectEqual(frontend.Code.value, note.code);
        try testing.expectEqual(8, note.line);
        try testing.expect(std.mem.startsWith(u8, note.text, "no room: at least "));
        try testing.expect(std.mem.find(u8, note.text, row[1]) != null);
    }
}

test "a box of several tones that no memory holds is refused before it runs, with its size" {
    // Oracle: by hand, 401 to the fourth and one, halved, at each of 5 unknowns, two numbers each and more than one of them: over 10 TB.
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    try testing.expectError(error.Refused, checked(&notes, ".hb tones=1k 1.3k 1.7k 1.9k nharms=200 200 200 200"));
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, "no room: 12928480801 products of 4 tones at each of 5 unknowns take some "));
}

test "what fits is run, and what may not is a warning alone" {
    // Oracle: by hand. The first asks for half a megabyte. In the second the first of 50,001 runs alone is long, 0.24 GB, and the others 48 KB each; the waves of the
    // third are measured and let go, run by run.
    for ([_]struct { []const u8, usize }{
        .{ ".tran 1n 10u", 0 },
        .{ ".step param t 0 50000 1\n.tran 1n {t < 1 ? 5m : 1u}", 1 },
        .{ ".tran 1n 100u\n.mc 100000\n.meas tran top max v(b)", 0 },
    }) |row| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer for (notes.rows.items) |note| std.debug.print("{s}: {s}\n", .{ row[0], note.text });
        try checked(&notes, row[0]);
        try testing.expectEqual(row[1], notes.rows.items.len);
        try testing.expectEqual(0, notes.refusals);
        // Written before the run, it is not written again behind it.
        for ([_]usize{ row[1], 0 }) |lines| {
            var said: std.Io.Writer.Allocating = .init(testing.allocator);
            defer said.deinit();
            try notes.write(&said.writer);
            try testing.expectEqual(lines, std.mem.countScalar(u8, said.written(), '\n'));
        }
    }
}

test "a transient that has no room left ends by itself, its points kept and its time told, and so does a window of steps" {
    // Oracle: the same deck with room, whose first points these are, bit for bit; and by hand: 10,000 points of 66 numbers are 5.3 MB, and the list of them
    // that grows past 4 is refused.
    const gpa = testing.allocator;
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try text.writer.writeAll(circuit);
    for (0..60) |which| try text.writer.print("rx{d} b x{d} 1k\ncx{d} x{d} 0 1p\n", .{ which, which, which, which });
    try text.writer.writeAll(".tran 1n 10u\n");
    for ([_]?u32{ null, 4 }) |window| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var notes: frontend.Notes = .init(gpa);
        defer notes.deinit();
        const whole = (try asked.answerAs(arena.allocator(), &notes, 1, text.written(), Pinned{ .window = window })).results[0];
        try testing.expectEqual(66, whole.varnames.len);
        try testing.expect(whole.npoints > 10_000);

        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", text.written());
        defer deck.deinit();
        var short: Short = .{ .longest = 4 << 20 };
        var memory: run.Memory = .init(short.allocator(), testing.io);
        defer memory.deinit();
        const answers = try deck.simulate(&memory, arena.allocator(), testing.io, &pool, &notes, &machine, Pinned{ .window = window });
        const cut = answers.results[0];
        try testing.expectEqual(.failed, answers.statuses[0]);
        try testing.expect(cut.npoints > 1000 and cut.npoints < 10_000);
        try testing.expectEqualSlices(u64, @ptrCast(whole.data[0..cut.data.len]), @ptrCast(cut.data));
        try testing.expectEqual(1, notes.rows.items.len);
        const told = try arena.allocator().print("the run ends at {e:.6} s, for no room is left in memory: its {d} points are kept.", .{ cut.data[(cut.npoints - 1) * 66], cut.npoints });
        try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, told));
    }
}

test "points that lie on a disk are those that memory has, and so is every file and every measurement of them" {
    // Oracle: the same deck with all of it in memory: names, bits, and the bytes of the files; and that the points were on a disk at all, whose owner has only what the answers still need.
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    const inner = "m1 c b 0 0 n w=2u l=1u\n.model n nmos level=1 vto=0.4 kp=100u rd=10 rs=10\nd1 b 0 d\n.model d d rs=1\n";
    for ([_]struct { []const u8, u32 }{
        .{ ".tran 1n 20u", 1 }, // some blocks; the others are in the first
        .{ inner ++ ".tran 1n 3u", 1 }, // nodes inside devices, which no file has
        .{ ".save v(b) i(v1)\n.tran 1n 3u", 1 },
        .{ inner ++ ".save i(v2) v(b) @m1[id] @d1[id]\n.tran 1n 3u", 0 }, // worked out in memory
        .{ ".ic v(b)=0.1\n.tran 1n 3u 0 1n uic\n.meas tran top max v(b)\n.meas tran when when v(b)=0.5 cross=1\n.meas tran all integ v(b) from=1u to=2u", 1 },
        .{ ".tran 1n 3u 1u\n.four 1meg v(b)\n.fft v(b) np=256\n.op 1.5u 2.9u", 1 },
        .{ ".save v(b)\n.tran 1n 3u\n.step r1 1k 3k 1k", 3 },
        .{ ".tran 1n 3u\n.mc 3 0.1", 3 },
        .{ ".tran 1n 3u\n.meas tran top max v(b)\n.mc 3 0.1", 0 },
    }) |row| {
        errdefer std.debug.print("{s}\n", .{row[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const own = arena.allocator();
        const text = try own.print("{s}{s}\n", .{ circuit, row[0] });
        const due = try asked.answer(own, text);
        var spool: core.Spool = .init(testing.allocator, testing.io, null, 1);
        defer spool.deinit();
        spool.begins_at = 16 << 10;
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const got = try asked.answerAs(own, &notes, 2, text, Spooled{ .spool = &spool });
        try testing.expectEqual(due.results.len, got.results.len);
        var there: u32 = 0;
        for (due.results, got.results, due.wholes, got.wholes, due.measures, got.measures) |want, have, all, whole, cards, same| {
            there += @intFromBool(have.spool != null);
            try testing.expectEqual(want.npoints, have.npoints);
            try testing.expectEqualSlices(u64, @ptrCast(want.data), @ptrCast(have.data));
            for (want.varnames, have.varnames) |name, called| try testing.expectEqualStrings(name, called);
            var values: [2][4]f64 = @splat(@splat(0));
            output.measureValues(cards, .tran, all, values[0][0..cards.len]);
            output.measureValues(same, .tran, whole, values[1][0..cards.len]);
            try testing.expectEqual(values[0], values[1]);
        }
        try testing.expectEqual(row[1], there);
        if (row[1] == 0) try testing.expectEqual(0, spool.mapped.items.len);
        for ([_]output.Format{ .binary, .ascii, .csv, .psf, .print, .fsdb, .sst2 }) |format| {
            errdefer std.debug.print("{t}\n", .{format});
            try testing.expectEqualStrings(try fileOf(own, folder, &due, format), try fileOf(own, folder, &got, format));
        }
    }
}

test "where the disk has no more the points come back into memory, and where that has no room either the run ends with those it has" {
    // Oracle: the numbers by their place; that every one of them is there, or the first of them without a gap.
    if (@import("builtin").os.tag != .linux) return error.SkipZigTest;
    const count = 40_000;
    for ([_]bool{ true, false }) |has_room| {
        var spool: core.Spool = .init(testing.allocator, testing.io, null, 1);
        defer spool.deinit();
        spool.begins_at = 16 << 10;
        // A block has room in such a system, and two together have not.
        var short: Short = .{ .longest = if (has_room) 1 << 30 else core.Spool.block_bytes + 64 };
        const gpa = short.allocator();
        var wave: registry.analysis.Waveform = .{ .io = testing.io, .spool = &spool };
        defer wave.deinit(gpa);
        const last = for (0..count) |point| {
            // Half of the way the disk is full: it is asked at the next block, which is the first over 64 MB.
            if (point == count / 2) {
                try testing.expect(wave.stream.?.length > 0);
                spool.picked = 1 << 30;
                spool.held.store((64 << 20) - 1, .monotonic);
            }
            const first: f64 = @floatFromInt(3 * point);
            if (!try wave.append(gpa, first, &.{ first + 1, first + 2 }, 0, 1)) break point;
        } else count;
        var converged = [1]bool{true};
        var steps = [1]registry.analysis.Steps{.{}};
        const outcome: registry.analysis.Outcome = .{ .values = &.{}, .converged = &converged, .iterations = &.{}, .continuation = &.{}, .waveforms = (&wave)[0..1], .steps = &steps };
        outcome.end(.from(0));
        try testing.expectEqual(has_room, wave.stays);
        const points = if (has_room) wave.points.items else wave.whole;
        try testing.expectEqual(3 * last, points.len);
        for (points, 0..) |value, at| try testing.expectEqual(@as(f64, @floatFromInt(at)), value);
        try testing.expectEqual(has_room, last == count);
        try testing.expect(last > count / 2);
        try testing.expectEqual(if (has_room) registry.analysis.Lack.nothing else .disk, steps[0].lacks);
        try testing.expectEqual(has_room, converged[0]);
    }
}
