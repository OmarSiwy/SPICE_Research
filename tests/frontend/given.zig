//! Suite: runs that begin at given volts, held against each other however they are stepped: one step at a time, by a window of steps, by a card's rounds on
//! the host and by a card.
//! Cites: docs/DECISIONS.md DN5, C12, T21, TW14.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const device = @import("device");
const asks = @import("asked.zig");
const Way = asks.Way;
const at = asks.valueAt;

/// An inverter, without which no card takes a circuit.
const inverter = "vdd vdd 0 1.2\nvin in 0 0\nmn out in 0 0 nch w=1u l=60n\nmp out in vdd vdd pch w=2u l=60n\nc1 out 0 5f\n" ++
    ".model nch nmos level=54 vth0=0.3 toxe=1.8n\n.model pch pmos level=54 vth0=-0.35 toxe=1.8n\n";

// ---- tests ----

test "volts given to nodes start a run alike, one step at a time, in a window and on a card" {
    // Oracle: by hand where nothing moves: a node over a junction that blocks behind its resistance keeps its volt, and a memory cell the state that it was given, whatever the print step. Else the loop: a junction
    // given forward lets go of a femtofarad's volts. In a window the nodes inside the devices began at 0 V (0.13 V for the first), and a latch in steps of a microsecond; a junction found no first step there, and ended a card's program from 1 V on.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    const forward = "r1 a 0 1k\nc2 a 0 10f\nd1 a out dm\n.model dm d is=1e-14 cjo=1f\n.tran 5p 0.1n uic\n.ic v(vdd)=1.2 v(out)=0 ";
    const cell = "mpx x y vdd vdd pch w=1u l=60n\nmnx x y 0 0 nch w=2u l=60n\nmpy y x vdd vdd pch w=1u l=60n\nmny y x 0 0 nch w=2u l=60n\ncx x 0 1f\ncy y 0 1f\n.ic v(vdd)=1.2 ";
    for ([_]struct { cards: []const u8, node: []const u8, due: ?f64 = null }{
        .{ .cards = "c2 a 0 100f\nd1 a vdd dm\n.model dm d is=1e-16 rs=100 cjo=1p\n.tran 5p 0.2n uic\n.ic v(vdd)=1.2 v(a)=1\n", .node = "v(a)", .due = 1 },
        .{ .cards = cell ++ "v(x)=1 v(y)=0.3\n.tran 1u 20u uic\n", .node = "v(x)", .due = 1.2 },
        .{ .cards = cell ++ "v(x)=0.3 v(y)=1\n.tran 1u 20u uic\n", .node = "v(x)", .due = 0 },
        // A load sets the steps here, and the cell's own fall in the first picoseconds led the steps ahead into its other state.
        .{ .cards = cell ++ "v(x)=1.082 v(y)=0.399\ncl out 0 50p\n.tran 50n 0.5u uic\n", .node = "v(x)", .due = 1.2 },
        .{ .cards = forward ++ "v(a)=1\n", .node = "v(a)" },
        .{ .cards = forward ++ "v(a)=3\n", .node = "v(a)" },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case.cards});
        const tolerance: f64 = if (case.due == null) 5e-3 else 1e-3;
        var want: [3]f64 = undefined;
        for ([_]Way{ .loop, .window, .rounds, .card }) |way| if (way.isHere()) {
            errdefer std.debug.print("{t}\n", .{way});
            const told = try asks.answerThis(memory, way, &.{ "given\n", inverter, case.cards });
            if (told.refusal) |why| {
                if (why == .card) std.debug.print("{f}\n", .{why.card});
                return error.Refused;
            }
            try testing.expectEqual(.complete, told.statuses[0]);
            const wave = told.results[0];
            const end = wave.data[(wave.npoints - 1) * wave.varnames.len];
            for (&want, [_]f64{ 0.01, 0.1, 0.9 }) |*due, share| {
                const volts = try at(wave, case.node, share * end);
                if (way == .loop) due.* = case.due orelse volts;
                try testing.expectApproxEqAbs(due.*, volts, tolerance);
            }
        };
    }
}

test "a thyristor that nothing triggers stays off, though the steps ahead in a window find it on" {
    if (!@hasField(device.Kind, "gummel_poon")) return error.SkipZigTest;
    // Oracle: by hand. Two bipolars that hold each other are off while 1 kohm holds the lower base, and the zener to it carries nothing under 6.2 V: the anode goes up with the ramp to 4.5 V in 0.9 ms. On, it would stand at 0.9 V, which solves each step's equations as well:
    // a step that was iterated on guesses came to that and passed every test, and the crowbar of a supply fired at 2.98 V in a window and at 2.95 on a card.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]Way{ .loop, .window, .rounds, .card }) |way| if (way.isHere()) {
        errdefer std.debug.print("{t}\n", .{way});
        const told = try asks.answerThis(arena.allocator(), way, &.{"crowbar\nvi in 0 pwl(0 0 1m 5 5m 5 6m 9 10m 9)\nr1 in a 10\ndz g a dzen\n.model dzen d(bv=6.2 ibv=1m rs=5)\nrg g 0 1k\nx1 a g 0 scr\n.tran 10u 1m\n.subckt scr anode gate cathode\n" ++
            "qp 6 4 1 pfor\nqn 4 6 5 nfor\nrfor 6 4 3.75g\nrrev 1 4 3.75g\nrshort 6 5 1k\nrlat 2 6 17\nron 3 5 82.5m\ndfor 6 4 zbrk\ndrev 1 4 zbrk\ndgate 6 5 zgate\nra anode 1 1m\nrg gate 2 1m\nrk 3 cathode 1m\n" ++
            ".model zbrk d (is=3.2e-16 ibv=100u bv=30)\n.model zgate d (is=1e-16 ibv=100u bv=10 vj=.3)\n.model pfor pnp(is=5e-15 bf=.95 cje=5p cjc=1p tf=0.3u)\n.model nfor npn(is=1e-12 ise=1e-9 bf=100 rc=.25 cje=100p cjc=100p cjs=0 tf=0.3u)\n.ends\n"});
        try testing.expectEqual(.complete, told.statuses[0]);
        for ([_]f64{ 0.3e-3, 0.6e-3, 0.9e-3 }) |time| try testing.expectApproxEqAbs(5e3 * time, try at(told.results[0], "v(a)", time), 1e-2);
    };
}

test "a PSP103 that turns off does not end a card's run" {
    if (!@hasField(device.Kind, "psp103")) return error.SkipZigTest;
    // Oracle: by hand, 2 kohm pull 10 fF and the drain up to 1.2 V once the gate is under the source; on the way the loop. The node of its noise stands behind 1e40 siemens while the channel
    // is off, which no entry of a card holds: each such step was taken for no number, down to the shortest, and the run stopped at 0.159 ns.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var want: [2]f64 = undefined;
    for ([_]Way{ .loop, .window, .rounds, .card }) |way| if (way.isHere()) {
        errdefer std.debug.print("{t}\n", .{way});
        const told = try asks.answerThis(arena.allocator(), way, &.{ "turns off\n", inverter, "vg g 0 pulse(1.2 0 0.1n 0.1n 0.1n 1n 2n)\nrz vdd z 2k\ncz z 0 10f\nvs s 0 0.6\nmz z g s 0 n w=10u l=1u\n.model n psp103va(type=1 toxo=3e-9)\n.tran 10p 0.8n\n" });
        try testing.expectEqual(.complete, told.statuses[0]);
        for (&want, [_]f64{ 0.15e-9, 0.2e-9 }) |*due, time| {
            const volts = try at(told.results[0], "v(z)", time);
            if (way == .loop) due.* = volts;
            try testing.expectApproxEqAbs(due.*, volts, 1e-3);
        }
        try testing.expectApproxEqAbs(1.2, try at(told.results[0], "v(z)", 0.79e-9), 1e-3);
    };
}

test "a card that cannot tell two nodes apart says so" {
    // Oracle: a sentence that a user can read. A resistor of a micro-ohm between nodes of femtofarads leaves the held factor no pivot in single precision, and the card's side read a factor that was not there: the program ended by a signal.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]Way{ .rounds, .card }) |way| if (way.isHere()) {
        const told = try asks.answerThis(arena.allocator(), way, &.{ "tied\n", inverter, "r1 a out 1u\nc2 a 0 10f\n.tran 5p 1n\n" });
        const said = try std.fmt.allocPrint(arena.allocator(), "{f}", .{told.refusal.?.card});
        for ([_][]const u8{ "did not begin", "micro-ohms", "evaluate=cpu" }) |part| try testing.expect(std.mem.find(u8, said, part) != null);
    };
}
