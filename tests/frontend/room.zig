//! Suite: whether what a deck asks for has room. A netlist in; what is said before it runs out.
//! Cites: docs/DECISIONS.md KM11.
//!
//! Contents: tests only, and `prepare`, as `simulate` asks for it.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const frontend = @import("frontend");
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
    return frontend.checkRoom(&deck, gpa, &pool, notes, &machine, passes);
}

// ---- tests ----

test "what surely has no room is refused before it runs, whatever asks for it" {
    // Oracle: by hand, each over 10 TB, which no machine that runs this has free.
    for ([_][2][]const u8{
        .{ ".tran 1f 1", "1000000000 million points of 6 columns: " },
        .{ ".ac lin 100meg 1 1g\n.step param t 1 1000 1", "100 million points of 6 columns in each of 1000 runs: " },
        .{ ".dc v1 0 1 10n\n.step param t 1 10000 1", "100 million points of 6 columns in each of 10000 runs: " },
        .{ ".noise v(b) v1 lin 100meg 1 1g\n.mc 10000", "100 million points of 5 columns in each of 10000 runs: " },
        .{ ".dc v1 0 1 10n v2 0 1 100u", "points of 6 columns: " },
        .{ ".tran 1p 1\n.mc 10", "1000000 million points of 6 columns in each of 10 runs: " },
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
