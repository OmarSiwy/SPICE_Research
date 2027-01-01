//! Suite: whether what a deck asks for has room. A netlist in; what is said before it runs out.
//! Cites: docs/DECISIONS.md KM11.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const exec = @import("exec");
const frontend = @import("frontend");
const machine = @import("asked.zig").machine;

const circuit = "room\n.param t=1u\nv1 a 0 1 ac 1\nv2 c 0 1\nr1 a b 1k\nr2 b c 1k\nc1 b 0 1n\n";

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
