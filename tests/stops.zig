//! Suite: what a run says of a model that calls `$fatal` at a voltage: decks with `tests/models/stops.va` in, in a build whose
//! only model it is; the device, its model and the time by name out.
//! Cites: docs/DECISIONS.md ML15; `src/device/assembly/run.zig` (`stopped`).
//!
//! Contents: tests.

const std = @import("std");
const testing = std.testing;
const frontend = @import("frontend");
const asks = @import("frontend/asked.zig");

test "a model that stops a run is named with its device, and the time it stopped behind" {
    // Oracle: by hand. The model takes 1 V. At 2 V no point is found; a ramp of 2 V in 2 ns passes 1 V at the device, 500 ohm
    // with the one beside it behind 1 ohm, at 1.002 ns, and what was solved until then stays.
    // The device beside it, of another card, takes 5 V, and a run that stays under 1 V says nothing. A noise asks for names; without one its nodes say which.
    const cards = "stop\nr1 a b 1\nn2 b 0 calm\nxs b inside\n.subckt inside b\nn1 b 0 m\n.ends\n.model m stops\n.model calm stops most=5\n";
    for ([_]struct { []const u8, ?[]const u8, []const u8 }{
        .{ "v1 a 0 2\n.op\n", "no operating point was found: the model of the device at b 0, stops, calls '$fatal' or has no value at a point on the way", "" },
        .{ "v1 a 0 2 ac 1\n.noise v(b) v1 dec 1 1 10\n", "", "the model of xs.n1, stops, calls '$fatal' or has no value at a point on the way" },
        .{ "v1 a 0 pwl(0 0 2n 2)\n.tran 0.1n 2n\n", "the model of the device at b 0, stops, calls '$fatal' or has no value behind 1.002", "e-9 s" },
        .{ "v1 a 0 pwl(0 0 2n 0.9)\n.tran 0.1n 2n\n", null, "" },
        .{ "v1 a 0 2\n.tran 0.1n 2n\n", "it starts from the circuit at rest, and no operating point was found: the model of the device at b 0, stops,", "" },
    }) |case| {
        errdefer std.debug.print("{s}", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer for (notes.rows.items) |note| std.debug.print("said: {s}\n", .{note.text});
        _ = try asks.answerBy(arena.allocator(), &notes, 1, try std.mem.concat(arena.allocator(), u8, &.{ cards, case[0] }));
        const wanted = case[1] orelse {
            try testing.expectEqual(0, notes.rows.items.len);
            continue;
        };
        try testing.expectEqual(1, notes.rows.items.len);
        try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, wanted));
        try testing.expect(std.mem.find(u8, notes.rows.items[0].text, case[2]) != null);
    }
}
