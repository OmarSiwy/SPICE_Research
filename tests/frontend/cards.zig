//! Suite: options and cards of ngspice and ESpice that ask for a thing in their own way, each against a closed form: the order and the
//! damping of a transient.
//! Cites: ngspice 47 `nicomcof.c`, `dctran.c`; docs/DECISIONS.md SC26.
//!
//! Contents:
//! - `Window.prepare(window: Window, session: *run.Session) void`: pins a window of steps.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const frontend = @import("frontend");
const output = @import("output");
const run = @import("run");
const asks = @import("asked.zig");
const columnOf = asks.columnOf;

/// `steps` of a transient iterated together.
const Window = struct {
    steps: u32,

    pub fn prepare(window: Window, session: *run.Session) void {
        session.overrides.window = window.steps;
    }
};

// ---- private ----

/// What the first `.meas` of the deck's first plot came to.
fn measured(told: *const frontend.Simulated) f64 {
    var values: [1]f64 = undefined;
    output.measureValues(told.measures[0], .tran, told.results[0], &values);
    return values[0];
}

// ---- tests ----

test "maxord, xmu and bdf: every step of a discharge is the one their rule gives" {
    // Oracle: by hand. With i = -v / R and C dv/dt = i a step h from v to w is C (w - v) / h = (1 - s) i(w) + s i(v), so w = v (1 - s k) / (1 + (1 - s) k) with k = h / RC:
    // s = 0 is backward Euler, 1/2 the trapezoid, and ngspice's `xmu` is s. A run opens with backward Euler, and stays there under `maxord=1`, whatever the method.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, f64 }{ .{ "maxord=1", 0 }, .{ "maxord=1 method=gear", 0 }, .{ "method=bdf maxord=1", 0 }, .{ "maxord=2", 0.5 }, .{ "xmu=0.45", 0.45 }, .{ "xmu=0.25 method=trap", 0.25 }, .{ "xmu=0", 0 } }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const text = try arena.allocator().print("rc\nr1 a 0 1k\nc1 a 0 1u ic=1\n.options {s}\n.tran 10u 5m uic\n", .{case[0]});
        const wave = (try asks.answer(arena.allocator(), text)).results[0];
        const column = try columnOf(wave, "v(a)");
        var of_rule: usize = 0;
        for (1..wave.npoints) |point| {
            const before, const here = .{ wave.data[(point - 1) * wave.varnames.len ..][0..wave.varnames.len], wave.data[point * wave.varnames.len ..][0..wave.varnames.len] };
            const k = (here[0] - before[0]) / 1e-3;
            const due = struct {
                fn of(share: f64, step: f64) f64 {
                    return (1 - share * step) / (1 + (1 - share) * step);
                }
            }.of;
            const ratio = here[column] / before[column];
            if (@abs(ratio - due(case[1], k)) < 1e-9) of_rule += 1 else try testing.expectApproxEqAbs(due(0, k), ratio, 1e-9);
        }
        try testing.expect(of_rule * 10 >= (wave.npoints - 1) * 9);
    }
}

test "a tank swings as far, and a source rings, as by ngspice's own steps" {
    // Oracle: ngspice 47 on the same cards, its points and its measurement. Of order one the steps go by second differences of the charges, which feed a last digit
    // back into the next step: from one of 1e-16 at the fifteenth step to the seventh digit at the sixtieth, so there the count is near and not the same.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const tank = "tank\nv1 a 0 pulse(0 1 10n 1n 1n 1 2)\nr1 a n 1k\nr2 n 0 300\nl1 n 0 1u\nc1 n 0 1n\n.tran 10n 1u 0 20n\n.meas tran x pp v(n) from=100n to=300n\n.options ";
    const edge = "edge\nvin in 0 pwl(0 0 1u 1)\nb1 out 0 v=tanh(50*(v(in)-0.5))\nvm out a 0\nc1 a 0 1n\n.tran 10n 1u\n.meas tran x pp i(vm) from=0.7u to=1u\n.options ";
    for ([_]struct { []const u8, f64, usize, f64 }{
        .{ tank ++ "maxord=1", 2.93859e-2, 337, 1e-4 },
        .{ tank ++ "method=gear maxord=1", 2.93859e-2, 337, 1e-4 },
        .{ tank ++ "maxord=2", 4.19513e-2, 73, 1e-5 },
        .{ tank ++ "method=gear maxord=6", 3.79410e-2, 80, 1e-5 },
        .{ tank ++ "method=bdf", 3.79410e-2, 80, 1e-5 },
        .{ tank ++ "xmu=0.45", 3.56358e-2, 73, 1e-5 },
        .{ tank ++ "xmu=0.25", 1.90221e-2, 73, 1e-5 },
        // The ringing starts with what Newton leaves of the edge, a microvolt.
        .{ edge ++ "xmu=0.45", 4.02051e-6, 108, 2e-3 },
        .{ edge ++ "xmu=0.5", 8.02035e-4, 108, 2e-3 },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const told = try asks.answer(arena.allocator(), case[0]);
        const points: f64 = @floatFromInt(case[2]);
        try testing.expectApproxEqAbs(points, @as(f64, @floatFromInt(told.results[0].npoints)), if (case[3] == 1e-4) 0.03 * points else 0);
        try testing.expectApproxEqRel(case[1], measured(&told), case[3]);
        // Steps iterated together go by the same rule.
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const together = try asks.answerAs(arena.allocator(), &notes, 2, case[0], Window{ .steps = 4 });
        try testing.expectApproxEqRel(case[1], measured(&together), 10 * case[3]);
    }
}

test "an order or a damping that there is none of is refused" {
    // Oracle: none needed: what is asked for does not exist.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, []const u8 }{
        .{ "maxord=0", "'maxord' is a whole number from 1 to 6" }, .{ "maxord=7", "'maxord' is" }, .{ "maxord=1.5", "'maxord' is" },
        .{ "xmu=0.6", "'xmu' is 0 to 0.5" },                       .{ "xmu=-0.1", "'xmu' is" },
    }) |case| {
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        const text = try arena.allocator().print("rc\nr1 a 0 1k\nc1 a 0 1u ic=1\n.options {s}\n.tran 10u 5m uic\n", .{case[0]});
        try testing.expectError(error.Refused, asks.answerWith(arena.allocator(), &notes, text));
        try testing.expect(std.mem.find(u8, notes.rows.items[0].text, case[1]) != null);
    }
}
