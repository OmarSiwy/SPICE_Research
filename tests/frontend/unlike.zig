//! Suite: a deck in which every element has a card of its own, as an extracted layout and a run with mismatch have: no part
//! of reading, planning, solving or publishing compares its cards with one another.
//! Cites: docs/DECISIONS.md UC1; `research/audit/ledger.tsv`, `typed.unlike`, which counts the instructions of a larger one.
//!
//! Contents:
//! - `Unpinned.prepare(_: Unpinned, _: *run.Session) void`: leaves every choice to the planner.

const std = @import("std");
const builtin = @import("builtin");
const testing = std.testing;
const exec = @import("exec");
const frontend = @import("frontend");
const bottleneck = @import("bottleneck");
const run = @import("run");
const core = @import("core");

const Unpinned = struct {
    pub fn prepare(_: Unpinned, _: *run.Session) void {}
};

/// What a deck costs: the nanoseconds of its thread, and the pages it is the first to touch.
const Cost = struct { nanoseconds: i96, faults: isize };

// ---- private ----

/// What one thread spends on a deck of `stages` stages: in each a transistor of its own width, a formula of its own
/// that follows the stage's node, and a source of its own gain that follows the current of another.
fn worked(stages: usize) !Cost {
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var text: std.Io.Writer.Allocating = .init(arena.allocator());
    const deck = &text.writer;
    try deck.writeAll("cards of their own\n.model n nmos level=54 toxe=1.8e-9 vth0=0.3 rdsw=200\nvdd v 0 1.2\nvg g 0 0.6 ac 1\n");
    for (0..stages) |k| {
        const own = 1 + @as(f64, @floatFromInt(k)) * 1e-5;
        try deck.print("m{0d} o{0d} g 0 0 n w={1d}u l=0.1u\nr{0d} v o{0d} 5k\nb{0d} p{0d} 0 i={1d}m*tanh(v(o{0d}))\nvs{0d} p{0d} q{0d} 0\nrq{0d} q{0d} 0 1k\nh{0d} h{0d} 0 vs{0d} {1d}\nrh{0d} h{0d} 0 1k\n", .{ k, own });
    }
    try deck.writeAll(".op\n.noise v(o0) vg dec 1 1meg 1meg\n.end\n");
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    const clock: std.Io.Clock = .cpu_thread;
    const before = std.posix.getrusage(std.posix.rusage.THREAD).minflt;
    const start = clock.now(testing.io);
    var read = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", text.written());
    defer read.deinit();
    const told = try read.simulate(&memory, arena.allocator(), testing.io, &pool, &notes, &bottleneck.machine, Unpinned{});
    const spent = start.durationTo(clock.now(testing.io));
    for (told.statuses) |status| try testing.expectEqual(.complete, status);
    return .{ .nanoseconds = spent.nanoseconds, .faults = std.posix.getrusage(std.posix.rusage.THREAD).minflt - before };
}

/// The words of the cards of transistors `from .. to`, each of its own width and of one of two models, and how many the circuit holds as others'.
fn cardsOf(arena: std.mem.Allocator, from: usize, to: usize, crew: u32) !struct { words: []const []const f64, held: usize } {
    const gpa = testing.allocator;
    var text: std.Io.Writer.Allocating = .init(arena);
    try text.writer.writeAll("sizes\n.model n nmos level=54 toxe=1.8e-9 vth0=0.3\n.model o nmos level=54 toxe=2e-9 vth0=0.4\nvdd v 0 1.2\n");
    for (from..to) |k| try text.writer.print("m{0d} v v 0 0 {1s} w={2d}n l=0.1u\n", .{ k, ([2][]const u8{ "n", "o" })[k % 2], 1000 + k });
    try text.writer.writeAll(".op\n.end\n");
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", text.written());
    defer deck.deinit();
    deck.crew = crew;
    var job = try deck.build(gpa, &pool, &notes, &bottleneck.machine, .{});
    defer job.deinit();
    const parts = job.built.circuit.parts;
    try testing.expectEqual(to - from, parts.len);
    const words = try arena.alloc([]const f64, parts.len);
    var held: usize = 0;
    var room: [core.circuit.held_words_max]f64 = undefined;
    for (parts, words) |part, *own| {
        own.* = try arena.dupe(f64, part.words(&room));
        held += @intFromBool(part.moved.which.len > 0);
    }
    return .{ .words = words, .held = held };
}

// ---- tests ----

test "eight times the cards cost some eight times the work" {
    // Oracle: arithmetic. Work that grows with the cards takes eight times as long, work that grows with their pairs 64 times; the bound is twice
    // the first. The time is the thread's own, the kernel's for it included, so what others do on the machine is not in it; nor is how long the
    // kernel looks for a huge page, which hangs on them too: 5 ms for each 2 MB where memory is in small pieces. So none is asked for.
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    _ = std.os.linux.prctl(@backingInt(std.os.linux.PR.SET_THP_DISABLE), 1, 0, 0, 0);
    defer _ = std.os.linux.prctl(@backingInt(std.os.linux.PR.SET_THP_DISABLE), 0, 0, 0, 0);
    const few = try worked(500);
    const many = try worked(4000);
    errdefer std.debug.print("{d} and {d} ms, {d} and {d} faults\n", .{ @divTrunc(few.nanoseconds, std.time.ns_per_ms), @divTrunc(many.nanoseconds, std.time.ns_per_ms), few.faults, many.faults });
    try testing.expect(many.nanoseconds < 16 * few.nanoseconds);
    try testing.expect(many.faults < 16 * few.faults);
}

test "a card held as another's words is the card, word for word, whoever prepared it" {
    // Oracle: the same transistors in decks of 100, which keep every card whole. As many as are held, and as many as wake a crew.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]usize{ 1100, 1300 }, [_]u32{ 1, 4 }) |sizes, crew| {
        const together = try cardsOf(arena.allocator(), 0, sizes, crew);
        // Two models: each has a first card, which holds the others.
        try testing.expectEqual(sizes - 2, together.held);
        for (0..sizes / 100) |hundred| {
            const alone = try cardsOf(arena.allocator(), 100 * hundred, 100 * (hundred + 1), 1);
            try testing.expectEqual(0, alone.held);
            for (alone.words, together.words[100 * hundred ..][0..100]) |card, own| try testing.expectEqualSlices(u64, @ptrCast(card), @ptrCast(own));
        }
    }
}
