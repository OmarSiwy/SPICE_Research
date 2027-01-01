//! Suite: coupled coils, a netlist's K, from the deck to the answer: the modes of two against their closed form, what
//! each way to write one means, and what is refused. A nodeset beside a coil or a controlled source. And its U, a line of
//! R and C, against ngspice's ladder.
//! Cites: ngspice 47 `inp2k.c`, `muttemp.c`, `indtrunc.c`, `urcsetup.c`; docs/DECISIONS.md NL24, NL26.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const frontend = @import("frontend");
const asks = @import("asked.zig");
const answer = asks.answerWith;
const columnOf = asks.columnOf;

// ---- private ----

/// The size of `name` at the last frequency of a small signal, turned by a quarter: what `j w M` times an ampere is.
fn volts(arena: Allocator, cards: []const u8, name: []const u8) !f64 {
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {s}\n", .{ note.line, note.text });
    // 1 A of 1e6 radians a second, so that a microhenry is a volt.
    const text = try arena.print("bench\ni1 0 a ac 1\nr2 b 0 1g\n{s}\n.ac lin 1 159154.94309189535 159154.94309189535\n", .{cards});
    const result = (try answer(arena, &notes, text)).results[0];
    return result.data[2 * try columnOf(result, name) + 1];
}

// ---- tests ----

test "what each way to write a K means" {
    // Oracle: by hand, v2 = w M i1 with M = k sqrt(L1 L2) = 1 uH; ngspice 47 has the same on each deck but the call of
    // two side by side, where it keeps M and halves the coils: twice the voltage two transformers in parallel give.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const coils = "l1 a 0 1u\nl2 b 0 4u\n";
    const cell = ".subckt s p q kk=1\nl1 p 0 1u\nl2 q 0 4u\nk1 l1 l2 {kk}\n.ends\n";
    for ([_]struct { []const u8, f64 }{
        .{ coils ++ "k1 l1 l2 0.5", 1 },
        .{ coils ++ "K1 L2 L1 -0.5", -1 },
        .{ coils ++ "k1 l1 l2 k=0.5", 1 },
        .{ coils ++ "k1 l1 l2 coefficient={1/2}", 1 },
        .{ coils ++ "k1 l1 l2 1", 2 },
        .{ coils ++ "k1 l1 l2 0.5\nk2 l1 l2 0.25", 1.5 },
        .{ coils ++ "k1 l1 l2 0", 0 },
        .{ "l1 a 0 1u\nl2 b 0 4u m=4\nk1 l1 l2 0.5", 1 },
        .{ "l1 a 0 1u m=4\nl2 b 0 4u\nk1 l1 l2 0.5", 1 },
        .{ "l1 a 0 1u tc1=0.1 dtemp=10\nl2 b 0 4u\nk1 l1 l2 0.5", @sqrt(2.0) },
        .{ coils ++ "l3 c 0 1u\nr3 c 0 1g\nk1 l1 l2 l3 0.5", 1 },
        .{ cell ++ "x1 a b s kk=0.5", 1 },
        .{ cell ++ "x1 a b s kk=0.5 m=2", 0.5 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectApproxEqAbs(case[1], try volts(arena.allocator(), case[0], "v(b)"), 1e-7);
    }
    // The current of a coupled coil is its own, not what the coil in it carries.
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try answer(arena.allocator(), &notes, "rest\nv1 a 0 1\nr1 a c 10\nl1 c 0 1u\nl2 b 0 4u\ni2 0 b 5m\nk1 l1 l2 0.9\n.op\n");
    const rest = told.results[0];
    try testing.expectApproxEqRel(0.1, rest.data[try columnOf(rest, "i(l1)")], 1e-9);
    try testing.expectApproxEqRel(5e-3, rest.data[try columnOf(rest, "i(l2)")], 1e-9);
    for (rest.varnames) |name| for (name) |byte| try testing.expect(byte > ' ' and byte < 0x7f);
}

test "a nodeset beside a coil or a controlled source leaves nothing of itself in the answer" {
    // Oracle: by hand. 1 V over 30 and 100 ohms, 1/130 A, with a wire between them, which a coil at rest is and a source of
    // the volts before it; what the current sources give of that current; and a node an .ic holds starts at its volts. A
    // nodeset says where a solve starts and nothing of where it ends.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const between = 1.0 / 1.3;
    for ([_]struct { []const u8, [3]f64 }{
        .{ "l1 a b 1n\n.nodeset v(b)=0.5\n.op", .{ between, between, 0 } },
        .{ "l1 a b 1n\n.nodeset v(a)=0.2 v(b)=0.5\n.op", .{ between, between, 0 } },
        .{ "l1 a b 1n\n.nodeset v(b)=0.5\n.tran 1p 10p", .{ between, between, 0 } },
        .{ "l1 a b 1n\n.nodeset v(b)=0.5\n.dc v1 0 2 1", .{ between, between, 0 } },
        .{ "l1 a b 1n\n.ic v(b)=0.5\n.tran 1p 1.5p", .{ 0.5, 0.5, 0 } },
        .{ "l1 a b 1n\nl2 c 0 1n\nk1 l1 l2 0.5\n.nodeset v(b)=0.5 v(c)=0.3\n.op", .{ between, between, 0 } },
        .{ "e1 b 0 a 0 1\n.nodeset v(b)=0.5\n.op", .{ 1, 1, 0 } },
        .{ "v2 a b 0\nf1 0 c v2 2\n.nodeset v(b)=0.5 v(c)=0.7\n.op", .{ between, between, 20.0 / 130.0 } },
        .{ "v2 a b 0\nh1 c 0 v2 10\n.nodeset v(b)=0.5 v(c)=0.7\n.op", .{ between, between, 10.0 / 130.0 } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try arena.allocator().print("rest\nv1 s 0 1\nr1 s a 30\nr2 b 0 100\nr3 c 0 10\n{s}\n", .{case[0]});
        const result = (try answer(arena.allocator(), &notes, text)).results[0];
        // Of a sweep every point, whose volts lead it; of a transient from held volts the first.
        const swept = std.mem.startsWith(u8, result.varnames[0], "v(v");
        const points = if (std.mem.find(u8, case[0], ".ic") != null) 1 else result.npoints;
        for (0..points) |point| for ([_][]const u8{ "v(a)", "v(b)", "v(c)" }, case[1]) |name, due| {
            const row = result.data[point * result.varnames.len ..];
            try testing.expectApproxEqAbs(due * if (swept) row[0] else 1, row[try columnOf(result, name)], 1e-9);
        };
    }
}

test "a coil of no henries is a wire whose current is known" {
    // Oracle: by hand, 1 V over 2 kohm with nothing between; ngspice 47 has the same on both. A K cannot name one.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ ".op", ".tran 1n 10n", ".ac lin 1 1meg 1meg" }) |card| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try arena.allocator().print("bench\nv1 a 0 1 ac 1\nr1 a b 1k\nl1 b c 0\nr2 c 0 1k\n{s}\n", .{card});
        const result = (try answer(arena.allocator(), &notes, text)).results[0];
        const stride: usize = if (result.is_complex) 2 else 1;
        const last = result.data[result.data.len - stride * result.varnames.len ..];
        for ([_]struct { []const u8, f64 }{ .{ "v(b)", 0.5 }, .{ "v(c)", 0.5 }, .{ "i(l1)", 5e-4 } }) |due| try testing.expectApproxEqRel(due[1], last[stride * try columnOf(result, due[0])], 1e-9);
    }
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    try testing.expectError(error.Refused, answer(arena.allocator(), &notes, "bench\nv1 a 0 1\nl1 a 0 0\nl2 b 0 1u\nr2 b 0 1\nk1 l1 l2 0.5\n.op\n"));
}

test "a small signal that no source has is zero everywhere, and said" {
    // Oracle: ngspice 47, whose every value is zero; it says nothing.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const result = (try answer(arena.allocator(), &notes, "bench\nv1 a 0 1\nr1 a b 1k\nl1 b 0 1u\n.ac dec 1 1k 10k\n")).results[0];
    try testing.expectEqual(2, result.npoints);
    const name = try columnOf(result, "v(b)");
    for (0..2) |row| for (result.data[2 * (row * result.varnames.len + name) ..][0..2]) |part| try testing.expectEqual(0, part);
    try testing.expectEqual(1, notes.rows.items.len);
    try testing.expect(std.mem.find(u8, notes.rows.items[0].text, "every value is zero") != null);
}

test "two equal coils swing in their two modes" {
    // Oracle: closed form. L + M and L - M with C each, let go from 1 V and 0 V: v1 = (cos(p t) + cos(q t)) / 2 with
    // p, q = 1 / sqrt((L +- M) C). Halving the step quarters what is left of a rule of the second order.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const slow = 1.0 / @sqrt(1.6e-6 * 1e-9);
    const fast = 1.0 / @sqrt(0.4e-6 * 1e-9);
    var worst: [2]f64 = @splat(0);
    for (&worst, [_][]const u8{ "0.5n", "0.25n" }) |*far, step| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try arena.allocator().print("modes\nc1 a 0 1n\nc2 b 0 1n\nl1 a 0 1u\nl2 b 0 1u\nk1 l1 l2 0.6\n.ic v(a)=1 v(b)=0\n.option reltol=1e-9 abstol=1e-18 vntol=1e-13 trtol=1000\n.tran {s} 500n 0 {s} uic\n", .{ step, step });
        const result = (try answer(arena.allocator(), &notes, text)).results[0];
        const at = try columnOf(result, "v(a)");
        for (0..result.npoints) |point| {
            const row = result.data[point * result.varnames.len ..][0..result.varnames.len];
            far.* = @max(far.*, @abs(row[at] - (@cos(slow * row[0]) + @cos(fast * row[0])) / 2));
        }
    }
    try testing.expect(worst[1] < 3e-3);
    try testing.expectApproxEqAbs(4, worst[0] / worst[1], 0.6);
}

test "at rest the current round a loop of coils and sources is the one that leaves it without a flux" {
    // Oracle: by hand, L1 i1 + M i2 + ... = 0 round each loop, and ngspice 47's transient operating point, which is there within the 10 us it takes. Side by side two coils
    // share by their henries; a winding straight on its source carries the turns of what another takes at rest, -M / L1 of it.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, []const []const u8, []const f64 }{
        .{ "v1 a 0 sin(0 1 1k)\nl1 a 0 1m\n", &.{ "i(l1)", "i(v1)", "v(a)" }, &.{ 0, 0, 0 } },
        .{ "v1 a 0 1\nr1 a b 1k\nl1 b 0 1u\nl2 b 0 2u\n", &.{ "i(l1)", "i(l2)", "v(b)" }, &.{ 2e-3 / 3.0, 1e-3 / 3.0, 0 } },
        .{ "v1 a 0 1\nr1 a b 1k\nl2 0 b 2u\nl1 b 0 1u\n", &.{ "i(l1)", "i(l2)", "v(b)" }, &.{ 2e-3 / 3.0, -1e-3 / 3.0, 0 } },
        .{ "v1 a 0 1\nr1 a b 1k\nl1 b c 1u\nl2 c 0 2u\nl3 b 0 1u\n", &.{ "i(l1)", "i(l2)", "i(l3)" }, &.{ 2.5e-4, 2.5e-4, 7.5e-4 } },
        .{ "v1 a 0 sin(0 1 1k)\nl1 a 0 1m\nl2 b 0 4m\nk1 l1 l2 0.9\nr2 b c 1k\nv2 c 0 5\n", &.{ "i(l1)", "i(l2)", "i(v1)" }, &.{ -9e-3, 5e-3, 9e-3 } },
        // So tightly coupled that the currents are sensed by an H; and round an ammeter, whose current a source copies, and a source by formula.
        .{ "v1 a 0 sin(0 1 1k)\nl1 a 0 1m\nl2 b 0 4m\nk1 l1 l2 0.9999\nr2 b c 1k\nv2 c 0 5\n", &.{ "i(l1)", "i(l2)", "i(v1)" }, &.{ -9.999e-3, 5e-3, 9.999e-3 } },
        .{ "v1 in 0 2\nr1 in 0 1k\nb1 a 0 v='v(in)-2'\nva a b 0\nl1 b 0 1m\nf1 0 c va 2\nr2 c 0 1k\n", &.{ "i(l1)", "v(c)" }, &.{ 0, 0 } },
        .{ "v1 a 0 5\nl1 a b 1m\nv2 b 0 5\nr1 b 0 1k\n", &.{ "i(l1)", "i(v2)" }, &.{ 0, -5e-3 } },
        .{ "v1 in 0 0\nr1 in 0 1\ne1 a 0 in 0 2\nl1 a 0 1m\nl2 b 0 1m\nr2 b 0 1k\nk1 l1 l2 0.9\n", &.{ "i(l1)", "v(b)" }, &.{ 0, 0 } },
        .{ "v1 a 0 sin(0 1 1k)\nl1 a 0 1m\nl2 b c 1m\nk1 l1 l2 0.5\nc1 v b 1n\nc2 c 0 3n\nv2 v 0 4\n", &.{ "v(b)", "v(c)", "i(l1)" }, &.{ 1, 1, 0 } },
        .{ "v1 a 0 sin(0 1 1k)\nl1 a 0 1m\nl2 b c 1m\nk1 l1 l2 0.5\nc1 v b 1n\nc2 c 0 3n\nv2 v 0 4\nd1 0 x dd\nr1 x v 1k\n.model dd d is=1e-14\n", &.{ "v(b)", "v(c)", "i(l1)" }, &.{ 1, 1, 0 } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        for ([_][]const u8{ ".op\n", ".tran 1n 1n\n", ".ac lin 1 1k 1k\n" }, 0..) |card, which| {
            var notes: frontend.Notes = .init(testing.allocator);
            defer notes.deinit();
            const told = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "loop\n", case[0], card }));
            try testing.expectEqual(.complete, told.statuses[0]);
            // Said only where something in the loop has a current: a transformer on its source is no news.
            const flows = for (case[1], case[2]) |name, due| (if (name[0] == 'i' and due != 0) break true) else false;
            try testing.expectEqual(flows, for (notes.rows.items) |note| (if (std.mem.find(u8, note.text, "nothing says what current goes round") != null) break true) else false);
            if (which == 2) continue;
            for (case[1], case[2]) |name, due| try testing.expectApproxEqAbs(due, told.results[0].data[try columnOf(told.results[0], name)], 1e-12);
        }
    }
}

test "every small signal and sweep runs beside a transformer on its source" {
    // Oracle: by hand. 1 V over r3 and r4, 1 and 3 kilohm, beside the transformer: 0.75 of it, 0.75 kilohm, whatever the coils do; at 1e6 radians a second the open
    // winding has k sqrt(L2 / L1) = 1.8 of the primary's volts. A change of the source that lies across a coil has no answer that lasts.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    const told = try answer(arena.allocator(), &notes, "beside\nv1 a 0 dc 0 ac 1\nl1 a 0 1m\nl2 b 0 4m\nk1 l1 l2 0.9\nv2 c 0 1\nr3 c d 1k\nr4 d 0 3k\n" ++
        ".tf v(d) v2\n.sens v(d)\n.dc v2 0 2 1\n.ac lin 1 159154.94309189535 159154.94309189535\n.noise v(d) v2 lin 1 1k 1k\n.tf v(b) v1\n");
    for (told.statuses[0..5]) |status| try testing.expectEqual(.complete, status);
    for ([_]f64{ 0.75, 750, 4e3 }, told.results[0].data) |due, value| try testing.expectApproxEqRel(due, value, 1e-12);
    const sweep = told.results[2];
    for (0..3) |point| try testing.expectApproxEqAbs(0.75 * @as(f64, @floatFromInt(point)), sweep.data[point * sweep.varnames.len + try columnOf(sweep, "v(d)")], 1e-12);
    try testing.expectApproxEqRel(1.8, told.results[3].data[2 * try columnOf(told.results[3], "v(b)")], 1e-9);
    try testing.expectEqual(.failed, told.statuses[5]);
    try testing.expect(std.mem.find(u8, notes.rows.items[notes.rows.items.len - 1].text, "has no transfer at rest") != null);
}

test "a period beside a loop of coils is not told, and the coil is named" {
    // Oracle: by hand. What goes round a loop without a resistance stays what it was for ever: any amount is a period.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ ".hb 1k 8\n", ".pss 1k 64\n" }) |card| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "period\nv1 a 0 sin(0 1 1k)\nl1 a 0 1m\nl2 b 0 1m\nk1 l1 l2 0.5\nr2 b 0 10\n", card }));
        try testing.expectEqual(.failed, told.statuses[0]);
        try testing.expectEqual(1, notes.rows.items.len);
        try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, "l1 closes a loop"));
    }
}

test "coils coupled to the last digit run where no resistor lies in their loop" {
    // Oracle: ngspice 47 runs each. What is left of a coil's row at the end is `1 - k^2` of it, under the least pivot of 1e-13 once
    // the row is in microsiemens. The first is a deck of the stranger's. By an `F` alone the six pairs in series end at the first step;
    // the last three ran by it as well and are here for the group, which `tight` is asked of, and for the transformer everybody draws.
    const loop = "l0 0 a0 1.732e-05\nc0 a0 0 7.161e-11\nl1 a0 b1 8.444e-05\n";
    for ([_][]const u8{
        loop ++ "d1 b1 0 dd\nk0 l1 l0 1\n",
        loop ++ "d1 b1 0 dd\nk0 l1 l0 -1\n",
        loop ++ "d1 b1 0 dd\nk0 l1 l0 0.99999999\n",
        loop ++ "d1 b1 0 dd\nk0 l1 l0 0.999999999999\n",
        loop ++ "cb b1 0 1p\nd2 s1 x dd\nr2 x 0 1k\nk0 l1 l0 1\n",
        "l0 0 a0 1.732\nc0 a0 0 7.161e-6\nl1 a0 b1 8.444\nd1 b1 0 dd\nk0 l1 l0 1\n",
        loop ++ "l2 b1 c1 3e-5\nd1 b1 0 dd\nd2 c1 0 dd\nk0 l0 l1 1\nk1 l1 l2 1\nk2 l0 l2 1\n",
        loop ++ "l2 b1 c1 3e-5\nd1 b1 0 dd\nd2 c1 0 dd\nk0 l0 l1 0.9\nk1 l1 l2 0.9\nk2 l0 l2 0.62\n",
        "l0 s1 a0 1u\nc0 a0 0 1n\nl1 b1 0 100u\nd1 b1 o dd\nco o 0 1n\nk0 l1 l0 1\n",
    }) |cards| {
        errdefer std.debug.print("{s}\n", .{cards});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "tight\nv1 s1 0 pulse(0.4831 -0.5102 0 3.612e-11 3.612e-11 8.826e-07 1.303e-06)\n", cards, ".model dd d is=1e-14 rs=1 cjo=1p\n.tran 1.806e-08 3.612e-06\n" }));
        try testing.expectEqual(.complete, told.statuses[0]);
    }
}

test "a coupling that an m= makes impossible is refused by that word" {
    // Oracle: by hand: two coils side by side are half a coil, and `M` stays, so that a `k` of 0.8 is one of 0.8 sqrt(2) = 1.13.
    for ([_]struct { []const u8, bool }{ .{ "l1 a 0 1u m=2\nl2 b 0 1u\nk1 l1 l2 0.8\n", true }, .{ "l1 a 0 1u\nl2 b 0 1u\nk1 l1 l2 1.13\n", false } }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, answer(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "several\nv1 a 0 1\nr1 b 0 1\n", case[0], ".op\n" })));
        try testing.expectEqual(case[1], std.mem.find(u8, notes.rows.items[0].text, "'m=' divides a coil") != null);
    }
}

test "a K that names no coil, or couples as no coils do, is refused" {
    // Oracle: by hand; ngspice 47 warns "not positive definite" of the groups and runs on, to 1e62 V.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, frontend.Code }{
        .{ "k1 l1 l9 0.5", .unknown },
        .{ "k1 l1 x1.l5 0.5", .form },
        .{ "k1 l1 l.x1.l5 0.5", .unknown },
        .{ "k1 l1 0.5", .form },
        .{ "k1 l1 l2", .form },
        .{ "k1 l1 l1 0.5", .form },
        .{ "k1 l1 l2 0.5 0.6", .form },
        .{ "k1 l1 l2 m=0.5", .unsupported },
        .{ "k1 l1 l2 1.2", .value },
        .{ "k1 l1 l2 0.7\nk2 l2 l1 0.7", .value },
        .{ "k1 l1 l2 0.9\nk2 l2 l3 0.9\nk3 l1 l3 -0.9", .value },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, answer(arena.allocator(), &notes, try arena.allocator().print("none\nv1 a 0 1\nr1 a b 1\nl1 b 0 1u\nl2 c 0 1u\nr2 c 0 1\nl3 d 0 1u\nr3 d 0 1\nx1 e s\nr4 e 0 1\n.subckt s p\nl5 p 0 1u\n.ends\n{s}\n.op\n", .{case[0]})));
        try testing.expectEqual(case[1], notes.rows.items[0].code);
        try testing.expect(notes.rows.items[0].line >= 14);
    }
}

test "a line of resistance and capacitance is ngspice's ladder" {
    // Oracle: ngspice 47 on these decks: a line of 1 kohm and 100 fF, at rest over a reference of its own that carries no
    // current, and at 100 MHz; its own choice of steps; and one with diodes, which conduct.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "line\ni1 0 in 1m\nu1 in out ref um l=100u {s}\nrl out 0 10k\nrr ref 0 1\nv1 x 0 ac 1\nrx x y 1k\nu2 y z 0 um l=100u {s}\nrz z 0 1meg\n" ++
        ".model um urc(k=2 fmax=1g rperl=1e7 cperl=1n {s})\n.op\n.ac lin 1 100meg 100meg\n";
    for ([_]struct { []const u8, []const u8, [2]f64, ?[2]f64 }{
        .{ "n=4", "", .{ 11, 10 }, .{ 9.899801822129e-1, -9.32277942057e-2 } },
        .{ "n=1", "", .{ 11, 10 }, .{ 9.892431859797e-1, -9.30944019536e-2 } },
        .{ "", "", .{ 11, 10 }, .{ 9.899490622904e-1, -9.32224496454e-2 } },
        .{ "n=4", "isperl=0", .{ 1.503724769243, 1.285066126939 }, .{ 9.899801719735e-1, -9.32277924594e-2 } },
        .{ "n=4", "isperl=1e-9 rsperl=1000", .{ 6.910364346146e-1, 5.180532206724e-1 }, null },
    }) |case| {
        errdefer std.debug.print("{s} {s}\n", .{ case[0], case[1] });
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const told = try answer(arena.allocator(), &notes, try arena.allocator().print(deck, .{ case[0], case[0], case[1] }));
        try testing.expectEqual(0, notes.rows.items.len);
        const rest = told.results[0];
        for ([_][]const u8{ "v(in)", "v(out)" }, case[2]) |name, volts_there| try testing.expectApproxEqRel(volts_there, rest.data[try columnOf(rest, name)], 1e-6);
        const swing = told.results[1];
        const at = 2 * try columnOf(swing, "v(z)");
        if (case[3]) |parts| for (parts, swing.data[at..][0..2]) |due, got| try testing.expectApproxEqRel(due, got, 1e-9);
        for (rest.varnames) |name| for (name) |byte| try testing.expect(byte > ' ' and byte < 0x7f);
    }
    for ([_][]const u8{ "u1 a b 0 um", "u1 a b 0 um l=1 n=0", "u1 a b 0 um l=1 n=2.5", "u1 a b 0 um l=1 m=2", "u1 a b 0 none l=1" }) |card| {
        errdefer std.debug.print("{s}\n", .{card});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, answer(arena.allocator(), &notes, try arena.allocator().print("line\nv1 a 0 1\nr1 b 0 1k\n.model um urc\n{s}\n.op\n", .{card})));
        try testing.expectEqual(@as(u32, 5), notes.rows.items[0].line);
    }
}
