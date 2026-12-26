//! What the front end's suites ask of a deck in the same words: every answer
//! of a text on one worker, and a column of one.
//! Cites: none; it is the way of `tools/spice.zig` without its command line.
//!
//! Contents:
//! - `pub const machine`: a host nobody measured.
//! - `pub const Unpinned = struct`: leaves every choice to the planner.
//!     - `pub fn prepare(_: Unpinned, _: *run.Session) void`
//! - `pub fn answer(arena: Allocator, text: []const u8) !frontend.Simulated`
//! - `pub fn answerWith(arena: Allocator, notes: *frontend.Notes, text: []const u8) !frontend.Simulated`
//! - `pub fn at(result: core.Result, name: []const u8, point: usize) !std.math.Complex(f64)`

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");
const plan = @import("plan");
const run = @import("run");

/// A host nobody measured.
pub const machine: plan.machine.Machine = .{ .host = .{ .name = "fixture" } };

/// Pins nothing.
pub const Unpinned = struct {
    pub fn prepare(_: Unpinned, _: *run.Session) void {}
};

/// Everything the deck `text` asks for, run on one worker; in `arena`.
pub fn answer(arena: Allocator, text: []const u8) !frontend.Simulated {
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    return answerWith(arena, &notes, text);
}

/// `answer`, and into `notes` what was said on the way, printed where the deck has none.
pub fn answerWith(arena: Allocator, notes: *frontend.Notes, text: []const u8) !frontend.Simulated {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    var deck = try frontend.readText(gpa, testing.io, &pool, notes, "deck", text);
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    return deck.simulate(&memory, arena, testing.io, &pool, notes, &machine, Unpinned{});
}

/// Column `name` of `result` at `point`; a real result has no second part.
pub fn at(result: core.Result, name: []const u8, point: usize) !std.math.Complex(f64) {
    for (result.varnames, 0..) |column, row| if (std.mem.eql(u8, column, name)) {
        const value = point * result.varnames.len + row;
        return if (result.is_complex) .init(result.data[2 * value], result.data[2 * value + 1]) else .init(result.data[value], 0);
    };
    std.debug.print("no column '{s}' among", .{name});
    for (result.varnames) |column| std.debug.print(" {s}", .{column});
    std.debug.print("\n", .{});
    return error.NoColumn;
}
