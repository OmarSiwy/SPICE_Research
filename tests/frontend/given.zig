//! Suite: runs that begin at given volts, held against each other however they are stepped: one step at a time, by a window of steps, by a card's rounds on
//! the host and by a card.
//! Cites: docs/DECISIONS.md DN5, C12, T21, TW14.
//!
//! Contents: tests, and `prepare`, by which a session says how its transient is stepped.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const frontend = @import("frontend");
const asks = @import("asked.zig");
const run = @import("run");
const windowed = @import("window");
const at = asks.valueAt;

/// How a transient is stepped.
const Way = enum {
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
    fn isHere(way: Way) bool {
        const has_images = comptime @import("../fixtures/models/circuits.zig").has_images;
        return switch (way) {
            .loop, .window => true,
            .rounds => has_images,
            .card => has_images and exec.capability(.cuda).available(),
        };
    }
};

/// An inverter under a pulse, without which no card takes a circuit.
const inverter = "vdd vdd 0 1.2\nvin in 0 pulse(0 1.2 0.1n 20p 20p 1n 2n)\nm1 out in 0 0 nch w=1u l=60n\nm2 out in vdd vdd pch w=2u l=60n\nc1 out 0 5f\n" ++
    ".model nch nmos level=54 vth0=0.3 toxe=1.8n\n.model pch pmos level=54 vth0=-0.35 toxe=1.8n\n";

// ---- private ----

/// Everything the deck of `parts` asks for, stepped by `way`; in `arena`.
fn answerBy(arena: Allocator, way: Way, parts: []const []const u8) !frontend.Simulated {
    windowed.card_on_host = if (way == .rounds) std.math.maxInt(u32) else null;
    defer windowed.card_on_host = null;
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{t}, {d}: {s}\n", .{ way, note.line, note.text });
    return asks.answerAs(arena, &notes, 1, try std.mem.concat(arena, u8, parts), way);
}

// ---- tests ----

test "a card that cannot tell two nodes apart says so, whether a junction or a resistor ties them" {
    // Oracle: the loop's answer, or a refusal that a user can read. Each ended the program by a signal: where a pivot of the held factor is lost in single precision there is none, and it was read all the same.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    const junction = "r1 a 0 1k\nc2 a 0 10f\nd1 a out dm\n.model dm d is=1e-14 cjo=1f\n.tran 5p 1n uic\n.ic v(out)=0 v(in)=0 ";
    for ([_]struct { []const u8, bool }{
        .{ junction ++ "v(a)=0.9\n", true },
        .{ junction ++ "v(a)=1\n", false },
        .{ junction ++ "v(a)=1.4\n", false },
        .{ junction ++ "v(a)=3\n", false },
        .{ "r1 a out 1u\nc2 a 0 10f\n.tran 5p 1n\n", false },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const want = (try answerBy(memory, .loop, &.{ "tied\n", inverter, case[0] })).results[0];
        for ([_]Way{ .rounds, .card }) |way| if (way.isHere()) {
            const told = try answerBy(memory, way, &.{ "tied\n", inverter, case[0] });
            if (told.refusal) |why| {
                try testing.expect(!case[1]);
                const said = try std.fmt.allocPrint(memory, "{f}", .{why.card});
                for ([_][]const u8{ "did not begin", "micro-ohms", "evaluate=cpu" }) |part| try testing.expect(std.mem.find(u8, said, part) != null);
            } else {
                try testing.expectEqual(.complete, told.statuses[0]);
                for ([_]f64{ 1e-11, 1e-10, 9e-10 }) |time| try testing.expectApproxEqAbs(try at(want, "v(a)", time), try at(told.results[0], "v(a)", time), 5e-3);
            }
        };
    }
}
