//! What the front end's suites ask of a deck in the same words: every answer
//! of a text, on one worker or several, and a column of one.
//! Cites: none; it is the way of `tools/spice.zig` without its command line.
//!
//! Contents:
//! - `pub const machine`: a host nobody measured.
//! - `pub const Unpinned = struct`: leaves every choice to the planner.
//!     - `pub fn prepare(_: Unpinned, _: *run.Session) void`
//! - `pub const Way = enum`: how a transient is stepped.
//!     - `pub fn prepare(way: Way, session: *run.Session) void`, `pub fn isHere(way: Way) bool`
//! - `pub fn answer(arena: Allocator, text: []const u8) !frontend.Simulated`
//! - `pub fn answerWith(arena: Allocator, notes: *frontend.Notes, text: []const u8) !frontend.Simulated`
//! - `pub fn answerBy(arena: Allocator, notes: *frontend.Notes, workers: u32, text: []const u8) !frontend.Simulated`
//! - `pub fn answerAs(arena: Allocator, notes: *frontend.Notes, workers: u32, text: []const u8, setup: anytype) !frontend.Simulated`
//! - `pub fn answerThis(arena: Allocator, way: Way, parts: []const []const u8) !frontend.Simulated`
//! - `pub fn columnOf(result: core.Result, name: []const u8) !usize`
//! - `pub fn at(result: core.Result, name: []const u8, point: usize) !std.math.Complex(f64)`
//! - `pub fn valueAt(wave: core.Result, name: []const u8, time: f64) !f64`
//! - `pub fn longRing(arena: Allocator, stages: usize) ![]const u8`

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");
const plan = @import("plan");
const run = @import("run");
const windowed = @import("window");

/// A host nobody measured.
pub const machine: plan.machine.Machine = .{ .host = .{ .name = "fixture" } };

/// Pins nothing.
pub const Unpinned = struct {
    pub fn prepare(_: Unpinned, _: *run.Session) void {}
};

/// How a transient is stepped: one step at a time, by a window of them, by a card's rounds on the host, by a card.
pub const Way = enum {
    loop,
    window,
    rounds,
    card,

    pub fn prepare(way: Way, session: *run.Session) void {
        session.overrides = switch (way) {
            .loop => .{ .window = 1, .bypass = .none },
            .window => .{ .window = 12, .bypass = .none },
            .rounds => .{ .window = 12, .bypass = .none, .linear = .held_factor },
            .card => .{ .linear = .held_factor, .evaluate = .cuda },
        };
    }

    /// Whether this build and this machine have it.
    pub fn isHere(way: Way) bool {
        const has_images = comptime @import("../fixtures/models/circuits.zig").has_images;
        return switch (way) {
            .loop, .window => true,
            .rounds => has_images,
            .card => has_images and exec.capability(.cuda).available(),
        };
    }
};

/// Everything the deck `text` asks for, run on one worker; in `arena`. What was said is printed where that is refused.
pub fn answer(arena: Allocator, text: []const u8) !frontend.Simulated {
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    return answerWith(arena, &notes, text);
}

/// `answer`, and into `notes` what was said on the way; nothing is printed, for a refusal may be what is due.
pub fn answerWith(arena: Allocator, notes: *frontend.Notes, text: []const u8) !frontend.Simulated {
    return answerBy(arena, notes, 1, text);
}

/// `answerWith` on `workers` workers.
pub fn answerBy(arena: Allocator, notes: *frontend.Notes, workers: u32, text: []const u8) !frontend.Simulated {
    return answerAs(arena, notes, workers, text, Unpinned{});
}

/// `answerBy` for a caller who has every session prepared by `setup`.
pub fn answerAs(arena: Allocator, notes: *frontend.Notes, workers: u32, text: []const u8, setup: anytype) !frontend.Simulated {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var deck = try frontend.readText(gpa, testing.io, &pool, notes, "deck", text);
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    return deck.simulate(&memory, arena, testing.io, &pool, notes, &machine, setup);
}

/// Everything the deck of `parts` asks for, stepped `way`; in `arena`. What was said is printed where that is refused.
pub fn answerThis(arena: Allocator, way: Way, parts: []const []const u8) !frontend.Simulated {
    windowed.card_on_host = if (way == .rounds) std.math.maxInt(u32) else null;
    defer windowed.card_on_host = null;
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{t}, {d}: {s}\n", .{ way, note.line, note.text });
    return answerAs(arena, &notes, 1, try std.mem.concat(arena, u8, parts), way);
}

/// Column `name` of `result` at `point`; a real result has no second part.
pub fn at(result: core.Result, name: []const u8, point: usize) !std.math.Complex(f64) {
    const value = point * result.varnames.len + try columnOf(result, name);
    return if (result.is_complex) .init(result.data[2 * value], result.data[2 * value + 1]) else .init(result.data[value], 0);
}

/// The place of column `name` in a row of `result`; the names there are printed where it has none.
pub fn columnOf(result: core.Result, name: []const u8) !usize {
    for (result.varnames, 0..) |column, place| if (std.mem.eql(u8, column, name)) return place;
    std.debug.print("no column '{s}' among", .{name});
    for (result.varnames) |column| std.debug.print(" {s}", .{column});
    std.debug.print("\n", .{});
    return error.NoColumn;
}

/// `name` at `time`, on the straight line between the points around it.
pub fn valueAt(wave: core.Result, name: []const u8, time: f64) !f64 {
    const width, const column = .{ wave.varnames.len, try columnOf(wave, name) };
    for (1..wave.npoints) |point| {
        const before, const here = .{ wave.data[(point - 1) * width ..][0..width], wave.data[point * width ..][0..width] };
        if (here[0] >= time) return before[column] + (here[column] - before[column]) * (time - before[0]) / (here[0] - before[0]);
    }
    return error.TooShort;
}

/// A ring of `stages` inverters, let go with every stage but the last at a level: one edge runs round, so that a period has twice as many as stages.
pub fn longRing(arena: Allocator, stages: usize) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(arena, "ring\n.model n nmos level=1 vto=0.5 kp=200u lambda=0.05\n.model p pmos level=1 vto=-0.5 kp=80u lambda=0.05\nvdd v 0 1.8\n.ic");
    for (0..stages) |stage| try text.print(arena, " v(x{d})={d}", .{ stage, if (stage % 2 == 0) 1.8 else @as(f64, 0) });
    for (0..stages) |stage| try text.print(arena, "\nmn{0d} x{1d} x{0d} 0 0 n w=2u l=1u\nmp{0d} x{1d} x{0d} v v p w=5u l=1u\nc{0d} x{0d} 0 100f", .{ stage, (stage + 1) % stages });
    try text.append(arena, '\n');
    return text.items;
}
