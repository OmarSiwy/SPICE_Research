//! Suite: a netlist's cards for radio circuits, from the deck to the answer:
//! ports and the parameters of any number of them (`.sp`), and what is
//! refused by name.
//! Cites: ngspice 47 `vsrcload.c`, `vsrcacld.c` (a port has its impedance in
//! series in every analysis, without noise), `cktspdum.c` (the columns).
//!
//! Contents:
//! - `Unpinned.prepare(_: Unpinned, _: *run.Session) void`: leaves every choice to the planner.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const Complex = std.math.Complex(f64);
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");
const plan = @import("plan");
const run = @import("run");

const machine: plan.machine.Machine = .{ .host = .{ .name = "fixture" } };

const Unpinned = struct {
    pub fn prepare(_: Unpinned, _: *run.Session) void {}
};

// ---- private ----

/// Everything the deck `text` asks for, run on one worker; in `arena`.
fn answer(arena: Allocator, text: []const u8) !frontend.Simulated {
    var notes: frontend.Notes = .init(testing.allocator);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    return answerWith(arena, &notes, text);
}

/// `answer`, and into `notes` what was said on the way.
fn answerWith(arena: Allocator, notes: *frontend.Notes, text: []const u8) !frontend.Simulated {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var deck = try frontend.readText(gpa, testing.io, &pool, notes, "deck", text);
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    return deck.simulate(&memory, arena, testing.io, &pool, notes, &machine, Unpinned{});
}

/// Column `name` of `result` at `point`; a real result has no second part.
fn at(result: core.Result, name: []const u8, point: usize) !Complex {
    for (result.varnames, 0..) |column, row| if (std.mem.eql(u8, column, name)) {
        const value = point * result.varnames.len + row;
        return if (result.is_complex) .init(result.data[2 * value], result.data[2 * value + 1]) else .init(result.data[value], 0);
    };
    std.debug.print("no column '{s}'\n", .{name});
    return error.NoColumn;
}

fn expectNear(want: Complex, got: Complex, tolerance: f64) !void {
    if (want.sub(got).magnitude() <= tolerance) return;
    std.debug.print("{e} {e}j, not {e} {e}j\n", .{ got.re, got.im, want.re, want.im });
    return error.TestExpectedApproxEqAbs;
}

// ---- tests ----

test "the parameters of one port, of two unlike ones and of three" {
    // Oracle: by hand. A load R on Z0 reflects (R - Z0) / (R + Z0), a capacitor (1 - jwCZ0) / (1 + jwCZ0). 25 ohm between
    // ports of 25 and 100: the sum is 150, so 100 / 150 and -50 / 150 come back and 2 sqrt(25 100) / 150 goes through.
    // Three arms of Z0 / 3 match each port and halve the wave to the others.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Case = struct { []const u8, []const u8, Complex };
    const w = 2 * std.math.pi * 1e6 * 1e-9 * 50.0;
    const below = 1 + w * w;
    const cases = [_]Case{
        .{ "v1 a 0 dc 0 portnum 1\nr1 a 0 25\n", "v(s_1_1)", .init(-1.0 / 3.0, 0) },
        .{ "v1 a 0 dc 0 portnum 1 z0 50\nr1 a 0 25\n", "v(y_1_1)", .init(0.04, 0) },
        .{ "v1 a 0 dc 0 portnum 1 z0 50\nr1 a 0 25\n", "v(z_1_1)", .init(25, 0) },
        .{ "v1 a 0 ac 7 portnum 1 z0=50\nc1 a 0 1n\n", "v(s_1_1)", .init((1 - w * w) / below, -2 * w / below) },
        .{ "v1 a 0 portnum 1 z0 25\nr1 a b 25\nv2 b 0 portnum 2 z0 100\n", "v(s_1_1)", .init(2.0 / 3.0, 0) },
        .{ "v1 a 0 portnum 1 z0 25\nr1 a b 25\nv2 b 0 portnum 2 z0 100\n", "v(s_2_2)", .init(-1.0 / 3.0, 0) },
        .{ "v1 a 0 portnum 1 z0 25\nr1 a b 25\nv2 b 0 portnum 2 z0 100\n", "v(s_2_1)", .init(2.0 / 3.0, 0) },
        .{ "v1 a 0 portnum 1 z0 25\nr1 a b 25\nv2 b 0 portnum 2 z0 100\n", "v(y_2_1)", .init(-0.04, 0) },
        // The numbers count, not the order of the cards; a port need not stand on ground.
        .{ "v1 b c portnum 2 z0 100\nr1 a b 25\nr2 c 0 1\nv2 a c portnum 1 z0 25\n", "v(s_1_1)", .init(2.0 / 3.0, 0) },
        .{ "v1 a 0 portnum 1\nv2 b 0 portnum 2\nv3 c 0 portnum 3\nr1 a m {50/3}\nr2 b m {50/3}\nr3 c m {50/3}\n", "v(s_2_2)", .init(0, 0) },
        .{ "v1 a 0 portnum 1\nv2 b 0 portnum 2\nv3 c 0 portnum 3\nr1 a m {50/3}\nr2 b m {50/3}\nr3 c m {50/3}\n", "v(s_3_1)", .init(0.5, 0) },
        // A path from port 1 to port 2 alone: rows are where it comes out, columns where it goes in.
        .{ "v1 a 0 portnum 1\nr1 a 0 50\ne1 x 0 a 0 2\nr2 x b 50\nv2 b 0 portnum 2\n", "v(s_2_1)", .init(1, 0) },
        .{ "v1 a 0 portnum 1\nr1 a 0 50\ne1 x 0 a 0 2\nr2 x b 50\nv2 b 0 portnum 2\n", "v(s_1_2)", .init(0, 0) },
    };
    for (cases) |case| {
        errdefer std.debug.print("{s}{s}\n", .{ case[0], case[1] });
        const text = try std.mem.concat(arena.allocator(), u8, &.{ "ports\n", case[0], ".sp lin 2 1meg 2meg\n" });
        const told = try answer(arena.allocator(), text);
        try testing.expectEqual(1, told.results.len);
        try testing.expectEqualStrings("SP Analysis", told.results[0].plotname);
        try testing.expectEqual(2, told.results[0].npoints);
        try expectNear(case[2], try at(told.results[0], case[1], 0), 1e-12 + 1e-12 * case[2].magnitude());
    }
}

test "a port has its impedance in series in every analysis, and that makes no noise" {
    // Oracle: by hand. 1 V behind 50 ohm into 50: half of it, and 10 mA. R1's noise sees both in parallel, so the
    // output's density is sqrt(4 k T 50 (1/2)^2) and the input's twice that.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const told = try answer(arena.allocator(), "port\nv1 a 0 dc 1 ac 1 portnum 1 z0 50\nr1 a 0 50\n.op\n.ac lin 1 1k 1k\n.noise v(a) v1 dec 1 1k 10k\n");
    try expectNear(.init(0.5, 0), try at(told.results[0], "v(a)", 0), 1e-9);
    try expectNear(.init(-0.01, 0), try at(told.results[0], "i(v1)", 0), 1e-11);
    try expectNear(.init(1, 0), try at(told.results[0], "v(v1#res)", 0), 1e-9);
    try expectNear(.init(0.5, 0), try at(told.results[1], "v(a)", 0), 1e-9);
    const density = @sqrt(4 * 1.380649e-23 * 300.15 * 12.5);
    try expectNear(.init(density, 0), try at(told.results[2], "onoise_spectrum", 0), 1e-5 * density);
    try expectNear(.init(2 * density, 0), try at(told.results[2], "inoise_spectrum", 0), 2e-5 * density);
}

test "ports that are none and cards that ask too much are refused by name" {
    // Oracle: ngspice 47 `vsrctemp.c:127-160` for the numbers; the rest by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const cases = [_][2][]const u8{
        .{ "v1 a 0 1\nr1 a 0 1\n.sp lin 1 1k 1k\n", "portnum" },
        .{ "v1 a 0 portnum 1\nv2 b 0 portnum 3\nr1 a b 1\n.sp lin 1 1k 1k\n", "port 2" },
        .{ "v1 a 0 portnum 1\nv2 b 0 portnum 1\nr1 a b 1\n.sp lin 1 1k 1k\n", "port 1" },
        .{ "v1 a 0 portnum 1 z0 -5\nr1 a 0 1\n.sp lin 1 1k 1k\n", "z0" },
        .{ "v1 a 0 portnum 1.5\nr1 a 0 1\n.sp lin 1 1k 1k\n", "portnum" },
        .{ "i1 a 0 portnum 1\nr1 a 0 1\n.op\n", "current source" },
        .{ "v1 a 0 portnum 1\nr1 a 0 1\n.sp lin 1 1k 1k 1\n", "noise" },
    };
    for (cases) |case| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectError(error.Refused, answerWith(arena.allocator(), &notes, try std.mem.concat(arena.allocator(), u8, &.{ "refused\n", case[0] })));
        for (notes.rows.items) |note| {
            if (std.mem.find(u8, note.text, case[1]) != null) break;
        } else {
            for (notes.rows.items) |note| std.debug.print("said: {s}\n", .{note.text});
            return error.NotNamed;
        }
    }
}
