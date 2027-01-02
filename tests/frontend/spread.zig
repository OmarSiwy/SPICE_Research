//! Suite: how far an answer spreads and who makes it, by the `.dcmatch`, `.dcsens` and `.acmatch` cards: sigma, its ends and its causes
//! against closed forms and against the runs of an `.mc`; that a circuit of a spread is a run of the deck; that the bytes hang on no
//! number of workers; and what is told.
//! Cites: ESpice `docs/using/analyses.md` (the cards, their plots and columns).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const frontend = @import("frontend");
const asks = @import("asked.zig");
const answerBy = asks.answerBy;

// ---- private ----

/// The plot called `name` of the deck `text`; nothing may be said.
fn plotOf(arena: Allocator, name: []const u8, text: []const u8) !core.Result {
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    const told = try answerBy(arena, &notes, 1, text);
    try testing.expectEqual(0, notes.rows.items.len);
    return find(told, name);
}

fn find(told: frontend.Simulated, name: []const u8) !core.Result {
    return for (told.results) |result| {
        if (std.mem.startsWith(u8, result.plotname, name)) break result;
    } else error.NoPlot;
}

fn worth(result: core.Result, name: []const u8) !f64 {
    return result.data[try asks.columnOf(result, name)];
}

// ---- tests ----

test "a line has the sigma and the columns of its slopes, the largest first" {
    // Oracle: by hand. Half a volt from two resistors of 1 k: r1 alone moves it by -50 / 4k, r2 by +50 / 4k a sigma, the source by 0.5 of its own 10 mV.
    // Sigma is read from eight circuits, which leave it known to some 1%.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const deck = "line\n.param rv=agauss(1k,100,2)\nv1 a 0 {agauss(1,30m,3)}\nr1 a b {rv}\n.subckt half p\nr2 p 0 {agauss(1k,50,1)}\n.ends\nx1 b half\n";
    const told = try plotOf(arena.allocator(), "DC Mismatch", deck ++ ".dcmatch v(b)\n");
    try testing.expectEqualStrings("total_3sigma", told.varnames[0]);
    try testing.expectApproxEqRel(3 * @sqrt(2 * 12.5e-3 * 12.5e-3 + 5e-3 * 5e-3), told.data[0], 0.02);
    try testing.expectApproxEqRel(-12.5e-3, try worth(told, "rv"), 1e-3);
    try testing.expectApproxEqRel(12.5e-3, try worth(told, "x1.r2@r"), 1e-3);
    try testing.expectApproxEqRel(5e-3, try worth(told, "v1@dc"), 1e-9);
    try testing.expectEqualStrings("v1@dc", told.varnames[3]);
    const alone = try plotOf(arena.allocator(), "DC Sensitivity", deck ++ ".dcsens v(a,b)\n");
    try testing.expectEqual(3, alone.varnames.len);
    try testing.expectApproxEqRel(12.5e-3, try worth(alone, "rv"), 1e-3);
}

test "two calls of one text draw two numbers each" {
    // Oracle: by hand. Two cells of 1 mA into 1 k that strays by 5%: what lies between them strays by root 2 of one's 50 mV; were they one it would be nothing.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try plotOf(arena.allocator(), "DC Mismatch", "cells\n.subckt cell a\ni1 0 a 1m\nr1 a 0 {agauss(1k,50,1)}\n.ends\nx1 a cell\nx2 b cell\n.op\n.dcmatch v(a,b)\n");
    try testing.expectApproxEqRel(150e-3 * @sqrt(2.0), told.data[0], 1e-6);
    try testing.expectApproxEqRel(-50e-3, try worth(told, "x2.r1@r"), 1e-6);
}

test "numbers that are even or one of two count by their own sigma" {
    // Oracle: by hand. An even number of half width 30 mV has the sigma 30 / root 3, one of two values 20 mV off has 20 mV.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const even = try plotOf(arena.allocator(), "DC Mismatch", "even\nv1 a b {aunif(1,30m)}\nv2 b c {agauss(1,40m,1)}\nv3 c 0 {agauss(1,40m,1)}\nr1 a 0 1k\n.dcmatch v(a)\n");
    try testing.expectApproxEqRel(30e-3 / @sqrt(3.0), try worth(even, "v1@dc"), 1e-9);
    try testing.expectApproxEqRel(3 * @sqrt(2 * 40e-3 * 40e-3 + 30e-3 * 30e-3 / 3.0), even.data[0], 0.01);
    const sides = try plotOf(arena.allocator(), "DC Sensitivity", "sides\nv1 a b {limit(1,20m)}\nv2 b 0 {agauss(1,40m,1)}\nr1 a 0 1k\n.dcsens v(a)\n");
    try testing.expectApproxEqRel(20e-3, try worth(sides, "v1@dc"), 1e-9);
}

test "the rows of a .variation are causes, a device's own and a model's" {
    // Oracle: ESpice's `dcmatch/pelgrom_expression`, by hand: two diode-connected transistors at one current, whose voltage goes one for one with vto.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const circuit = "pair\n.param avt=5m\n.model nch nmos level=1 vto=0.5 kp=100u\ni1 0 a 10u\ni2 0 b 10u\nm1 a a 0 0 nch w=1u l=1u\nm2 b b 0 0 nch w=4u l=1u\n";
    const own = try plotOf(arena.allocator(), "DC Mismatch", circuit ++ ".variation\n.local_variation\nnmos nch vto='avt*1u/sqrt(w*l)'\n.end_local_variation\n.end_variation\n.dcmatch v(a,b)\n");
    try testing.expectApproxEqRel(0.01677051, own.data[0], 1e-6);
    try testing.expectApproxEqRel(5e-3, try worth(own, "m1@vto"), 1e-6);
    try testing.expectApproxEqRel(-2.5e-3, try worth(own, "m2@vto"), 1e-6);
    const shared = try plotOf(arena.allocator(), "DC Mismatch", circuit ++ ".variation\n.global_variation\nnmos nch vto=5m\n.end_global_variation\n.end_variation\n.dcmatch v(a)\n");
    try testing.expectApproxEqRel(15e-3, shared.data[0], 1e-6);
    try testing.expectApproxEqRel(5e-3, try worth(shared, "nch@vto"), 1e-6);
}

test "a small signal spreads with its operating point, in size, phase and both parts" {
    // Oracle: the closed form of a low-pass. y = 1 / (1 + jx), x = w R C: per sigma of R or C, 1% of either, dy = -j x 0.01 / (1 + jx)^2, so |y| moves by
    // 0.01 x^2 / (1 + x^2)^1.5 and the phase by 0.01 x / (1 + x^2); two alike causes make root 2 of one.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try plotOf(arena.allocator(), "AC Mismatch", "pass\nv1 a 0 dc 0 ac 1\nr1 a b {agauss(1k,10,1)}\nc1 b 0 {agauss(1n,10p,1)}\n.ac dec 1 15.915494 15915494\n.acmatch v(b)\n");
    try testing.expect(told.is_complex);
    try testing.expectEqual(7, told.varnames.len);
    const stride = 2 * told.varnames.len;
    for (0..told.npoints) |k| {
        const x = 2 * std.math.pi * told.data[k * stride] * 1e-6;
        const both = 0.01 * @sqrt(2.0);
        const due = [_]f64{ both * x * x / std.math.pow(f64, 1 + x * x, 1.5), both * x / (1 + x * x) * (180.0 / std.math.pi) };
        for (due, [_][]const u8{ "acm_mag", "acm_phase" }) |value, name| {
            try testing.expectApproxEqRel(value, told.data[k * stride + 2 * try asks.columnOf(told, name)], 0.01);
        }
    }
    const at = 3 * stride + 2 * try asks.columnOf(told, "r1@r");
    const x = 2 * std.math.pi * told.data[3 * stride] * 1e-6;
    const slope: std.math.Complex(f64) = (std.math.Complex(f64).init(0, -0.01 * x)).div(std.math.Complex(f64).init(1, x).mul(.init(1, x)));
    try testing.expectApproxEqRel(slope.re, told.data[at], 1e-3);
    try testing.expectApproxEqRel(slope.im, told.data[at + 1], 1e-3);
}

test "the bytes are the same at any number of workers, step by step, beside other cards" {
    // Oracle: one worker.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = "steps\n.param r=1k\n.subckt cell a\nr1 a b {agauss(r,50,1)}\nd1 b 0 dd\nc1 b 0 {agauss(1p,0.1p,1)}\n.model dd d is={gauss(1e-14,0.1,1)}\n.ends\nv1 a 0 dc 2 ac 1\nx1 a cell\nx2 a cell\n" ++
        ".step param r list 1k 3k\n.op\n.ac dec 2 1meg 1g\n.dcmatch v(x1.b,x2.b)\n.acmatch v(x1.b)\n.dcsens v(x2.b)\n.mc 3\n";
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    const alone = try answerBy(arena.allocator(), &notes, 1, text);
    for ([_]u32{ 4, 16 }) |workers| {
        const beside = try answerBy(arena.allocator(), &notes, workers, text);
        try testing.expectEqual(alone.results.len, beside.results.len);
        for (alone.results, beside.results) |one, other| {
            try testing.expectEqualStrings(one.plotname, other.plotname);
            for (one.varnames, other.varnames) |name, same| try testing.expectEqualStrings(name, same);
            try testing.expectEqualSlices(u64, @ptrCast(one.data), @ptrCast(other.data));
        }
    }
    var mismatches: usize = 0;
    for (alone.results) |result| mismatches += @intFromBool(std.mem.startsWith(u8, result.plotname, "DC Mismatch (r="));
    try testing.expectEqual(2, mismatches);
}

test "a measurement reads the plots of a spread" {
    // Oracle: the plots themselves, and by hand that one source of 1 V and 10 mV has a third of them for a sigma.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    const told = try answerBy(arena.allocator(), &notes, 1, "told\nv1 a 0 dc {agauss(1,30m,3)} ac 1\nr1 a b {agauss(1k,10,1)}\nc1 b 0 1n\n.ac dec 1 1k 1meg\n.dcmatch v(a)\n.acmatch v(b)\n" ++
        ".meas dcmatch all find total_3sigma\n.meas dcmatch one find v1@dc\n.meas acmatch size find acm_mag at=1meg\n.meas acmatch most max acm_phase\n");
    var said: std.Io.Writer.Allocating = .init(arena.allocator());
    try told.printMeasures(&said.writer);
    const rest = try find(told, "DC Mismatch");
    try testing.expectApproxEqRel(30e-3, rest.data[0], 1e-9);
    const wave = try find(told, "AC Mismatch");
    const last = wave.data[(wave.npoints - 1) * 2 * wave.varnames.len ..];
    for ([_]struct { []const u8, f64 }{ .{ "all", rest.data[0] }, .{ "one", rest.data[1] }, .{ "size", last[2] } }) |row| {
        var lines = std.mem.tokenizeScalar(u8, said.written(), '\n');
        const value = while (lines.next()) |line| {
            var words = std.mem.tokenizeAny(u8, line, " =");
            if (!std.mem.eql(u8, words.next() orelse continue, row[0])) continue;
            break try std.fmt.parseFloat(f64, words.next().?);
        } else return error.NotMeasured;
        try testing.expectApproxEqRel(row[1], value, 1e-5);
    }
}

test "what a spread cannot say is told" {
    // Oracle: each deck written to be told of one thing, with a word of it.
    const wrong = [_]struct { []const u8, []const u8, bool }{
        .{ "v1 a 0 1\nr1 a b 1k\nr2 b 0 1k\n.dcmatch v(b)\n", "does not say how far its values stray", false },
        .{ ".param s=0 r={1k+s*agauss(0,10,1)}\nv1 a 0 1\nr1 a b {r}\nr2 b 0 1k\n.dcmatch v(b)\n", "multiplied by zero", false },
        .{ "v1 a 0 1 ac 1\nr1 a 0 1k\n.ac dec 1 1 10\n.acmatch v(a)\n", "nothing is drawn", true },
        .{ "v1 a 0 {agauss(1,1m,1)}\nr1 a 0 1k\n.acmatch v(a)\n", "there is none", true },
        .{ "v1 a 0 {agauss(1,1m,1)}\nr1 a 0 1k\n.dcmatch v(q)\n", "no node of the circuit is called 'q'", true },
        .{ "v1 a 0 {agauss(1,1m,1)}\nr1 a 0 1k\n.dcmatch v(a) loudly\n", "HSPICE's listing", true },
        // What the second number does hangs on the first, so that its column is nothing and four fifths of the variance are the other's.
        .{ "v1 a 0 {agauss(0,1,1)}\nv2 b 0 {agauss(0,1,1)}\nb1 o 0 v={v(a)*(1+0.5*v(b))}\nr1 o 0 1k\n.dcmatch v(o)\n", "act together", false },
    };
    for (wrong) |row| {
        errdefer std.debug.print("{s}", .{row[0]});
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const text = try std.mem.concat(arena.allocator(), u8, &.{ "t\n", row[0] });
        if (row[2]) try testing.expectError(error.Refused, answerBy(arena.allocator(), &notes, 1, text)) else _ = try answerBy(arena.allocator(), &notes, 1, text);
        for (notes.rows.items) |note| {
            if (std.mem.find(u8, note.text, row[1]) != null) break;
        } else {
            for (notes.rows.items) |note| std.debug.print("said: {s}\n", .{note.text});
            return error.NotTold;
        }
    }
}
