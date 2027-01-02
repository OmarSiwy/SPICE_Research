//! Suite: what the reader, the runs of a deck and the noise share out over
//! the workers is still offered to them. A netlist and a pool of four in, the
//! rounds the pool gave out; no clock, so a busy machine says the same.
//! Cites: docs/OPTIMIZATIONS.md, the five rows that only a clock had guarded.
//!
//! Contents: tests, and
//! - `const Alone = struct`: a run on one worker.
//!     - `pub fn prepare(_: Alone, _: *run.Session) void`

const std = @import("std");
const testing = std.testing;
const assembly = @import("assembly");
const exec = @import("exec");
const frontend = @import("frontend");
const run = @import("run");
const small_signal = @import("small_signal");
const asked = @import("frontend/asked.zig");

const workers = 4;

/// Runs a session on one worker, so that the only rounds are those of the runs beside each other.
const Alone = struct {
    alone: u32 = 1,

    pub fn prepare(_: Alone, _: *run.Session) void {}
};

// ---- private ----

/// How many rounds `pool` has shared between two workers or more: what it counts itself, whoever then came in time.
fn roundsOf(pool: *const exec.Pool) u64 {
    return pool.shared.word.run;
}

/// `count` lines, the `k`-th as `line` with `k` in place of every `#`.
fn repeated(arena: std.mem.Allocator, count: usize, line: []const u8) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    for (1..count + 1) |k| for (line) |letter| if (letter == '#') try text.print(arena, "{d}", .{k}) else try text.append(arena, letter);
    return text.items;
}

test "a long text, a deck's cards, its noise and its steps are shared out over the workers" {
    // Oracle: by hand, a round a loop. A text of three pieces is searched as it is read: one. To build its circuit its cards are
    // counted, its columns filled and the cards of its diodes prepared: three. 40 diodes of a card are three stretches of 16: one. Four steps
    // behind the first go at once: one.
    // With each of the five loops on one worker in turn this was red (docs/OPTIMIZATIONS.md names it as their guard).
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);

    const long = try std.mem.concat(arena.allocator(), u8, &.{ "long\nv1 1 0 1\nda 1 0 dio area=2\ndb 1 0 dio area=3\n", try repeated(arena.allocator(), 40, "d# 1 0 dio\n"), ".model dio d(is=1e-14 kf=1e-12)\n", try repeated(arena.allocator(), 30_000, "r# 1 0 1k ; a line\n"), ".op\n" });
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", long);
    defer deck.deinit();
    try testing.expectEqual(1, roundsOf(&pool));

    var job = try deck.build(gpa, &pool, &notes, &asked.machine, (try deck.passes(arena.allocator(), &notes))[0]);
    defer job.deinit();
    try testing.expectEqual(1 + 3, roundsOf(&pool));

    const circuit = &job.built.circuit;
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    var sources: small_signal.noise_sources.Sources = try .init(gpa, circuit, layout, 1, .white_and_flicker);
    defer sources.deinit(gpa);
    var stage: assembly.Stage = try .init(gpa, circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    const x = try arena.allocator().alloc(f64, layout.entry_count);
    @memset(x, 0);
    const before = roundsOf(&pool);
    sources.evaluate(circuit, layout, x, &stage, &pool);
    try testing.expectEqual(before + 1, roundsOf(&pool));

    var steps = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", "steps\nv1 a 0 1\nr1 a b {r}\nr2 b 0 1k\n.param r=1k\n.step param r list 1k 2k 3k 4k 5k\n.op\n");
    defer steps.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    const alone = roundsOf(&pool);
    const answers = try steps.simulate(&memory, arena.allocator(), testing.io, &pool, &notes, &asked.machine, Alone{});
    try testing.expectEqual(5, answers.results.len);
    try testing.expectEqual(alone + 1, roundsOf(&pool));
    try testing.expectEqual(4, pool.shared.word.active);
}
