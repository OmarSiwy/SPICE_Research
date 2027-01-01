//! Suite: FinFETs from a user's deck to the answer: ASAP7's cards as they are
//! published, level 72 in HSPICE's spelling, four nodes a transistor; currents,
//! small signals, self-heating, noise and a chain in time against ngspice 47
//! with a build of the same `bsimcmg.va` that shares no code with VerA; a chain
//! whose transistors replay; and a card that the model itself stops on.
//! Skips where the build has no `bsimcmg` (`-Dmodels=all` has).
//! Cites: `fixtures/ngspice_finfet.py`, which makes the numbers;
//! `fixtures/frontend/asap7_rvt.pm`; docs/DECISIONS.md M15.
//!
//! Contents:
//! - `Unpinned.prepare(_: Unpinned, _: *run.Session) void`: leaves every choice to the planner.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const frontend = @import("frontend");
const plan = @import("plan");
const run = @import("run");
const tran = @import("analyses").Module(.tran);
const windowed = @import("window");
const certify = @import("fixtures/time_window.zig").certify;
const has_images = @import("fixtures/models/circuits.zig").has_images;

const cards = @embedFile("fixtures/frontend/asap7_rvt.pm");
const Pair = [2]f64;
const Polarity = struct { drain: []const f64, warm: []const f64, signal: []const Pair, gate: []const Pair, reversed: []const [4]f64, by_gate: []const [8]f64, by_drain: []const [8]f64 };
const fixture: struct {
    version: []const u8,
    hertz: f64,
    biases: []const [3]f64,
    reversed: []const [3]f64,
    n: Polarity,
    p: Polarity,
    noise: []const struct { hertz: f64, volts: f64 },
    chain: []const struct { seconds: f64, first: f64, last: f64 },
} = @import("fixtures/ngspice_finfet.zon");
const machine: plan.machine.Machine = .{ .host = .{ .name = "fixture" } };
const rest = ".options reltol=1e-9 abstol=1e-18 vntol=1e-12\n";

const Unpinned = struct {
    pub fn prepare(_: Unpinned, _: *run.Session) void {}
};

// ---- private ----

/// Everything the deck `text` asks for, run on one worker; in `arena`. A refusal's words go into `said`.
fn answer(arena: Allocator, text: []const u8, said: *std.ArrayList(u8)) !frontend.Simulated {
    if (!@hasField(device.Kind, "bsimcmg")) return error.SkipZigTest;
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| said.print(arena, "{t}: {s}\n", .{ note.code, note.text }) catch {};
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", text);
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    return deck.simulate(&memory, arena, testing.io, &pool, &notes, &machine, Unpinned{});
}

/// The one result of `text`, a run that completed.
fn only(arena: Allocator, text: []const u8) !core.Result {
    var said: std.ArrayList(u8) = .empty;
    errdefer if (said.items.len != 0) std.debug.print("{s}", .{said.items});
    const answers = try answer(arena, text, &said);
    try testing.expectEqual(1, answers.results.len);
    try testing.expectEqual(.complete, answers.statuses[0]);
    return answers.results[0];
}

/// The values of column `name` at point `point`: the real one, and the imaginary where there is one.
fn at(result: core.Result, point: usize, name: []const u8) !Pair {
    const parts: usize = if (result.is_complex) 2 else 1;
    for (result.varnames, 0..) |named, column| if (std.mem.eql(u8, named, name)) {
        const first = parts * (point * result.varnames.len + column);
        return .{ result.data[first], if (result.is_complex) result.data[first + 1] else 0 };
    };
    std.debug.print("no column {s} beside {s}\n", .{ name, result.varnames[result.varnames.len - 1] });
    return error.NoColumn;
}

/// A transistor a bias of the fixture, every terminal on a source of its own.
fn transistors(arena: Allocator, sign: f64, warm: bool, analysis: []const u8) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.print(arena, "finfets\n{s}{s}", .{ rest, try heated(arena, warm) });
    for (fixture.biases, 0..) |bias, k| try text.print(arena, "vd{d} d{d} 0 {d}\nvg{d} g{d} 0 {d} ac 1\nvb{d} b{d} 0 {d}\nm{d} d{d} g{d} 0 b{d} {s} l=20n nfin=3\n", .{
        k, k, sign * bias[0], k, k, sign * bias[1], k, k, sign * bias[2], k, k, k, k, if (sign > 0) "nmos_rvt" else "pmos_rvt",
    });
    try text.print(arena, "{s}\n.end\n", .{analysis});
    return text.items;
}

/// The cards, with their self-heating on where `warm`.
fn heated(arena: Allocator, warm: bool) ![]const u8 {
    if (!warm) return cards;
    try testing.expectEqual(2, std.mem.count(u8, cards, "shmod   = 0"));
    return std.mem.replaceOwned(u8, arena, cards, "shmod   = 0", "shmod   = 1");
}

/// `stages` inverters in a row behind a pulse, `side` transistors side by side for each of theirs, over 300 ps.
fn chainOf(arena: Allocator, stages: usize, side: u32) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.print(arena, "chain\n{s}vdd vdd 0 0.7\nvin s0 0 pulse(0 0.7 20p 10p 10p 120p 300p)\n", .{cards});
    for (0..stages) |k| try text.print(arena, "mp{d} s{d} s{d} vdd vdd pmos_rvt l=20n nfin=3 m={d}\nmn{d} s{d} s{d} 0 0 nmos_rvt l=20n nfin=3 m={d}\nc{d} s{d} 0 0.5f\n", .{ k, k + 1, k, side, k, k + 1, k, side, k, k + 1 });
    try text.appendSlice(arena, ".tran 5p 300p\n.end\n");
    return text.items;
}

/// A word of four cells of six transistors, written as 0101 and then as 1010 through its bit lines, over 300 ps; its cells hold the other word at first.
fn memoryOf(arena: Allocator) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.print(arena, "memory\n{s}vdd vdd 0 0.7\nvw w 0 pulse(0 0.7 20p 10p 10p 60p 140p)\n", .{cards});
    for (0..4) |k| {
        // A bit line and its other half change sides between the two words.
        const first: f64 = if (k % 2 == 0) 0 else 0.7;
        const second = 0.7 - first;
        try text.print(arena, "vb{d} b{d} 0 pulse({d} {d} 110p 10p 10p 1n 2n)\nvn{d} n{d} 0 pulse({d} {d} 110p 10p 10p 1n 2n)\n", .{ k, k, first, second, k, k, second, first });
        for ([_][2]u8{ .{ 'q', 'z' }, .{ 'z', 'q' } }, [_]u8{ 'b', 'n' }) |sides, line| try text.print(arena,
            \\mp{0c}{2d} {0c}{2d} {1c}{2d} vdd vdd pmos_rvt l=20n nfin=1
            \\mn{0c}{2d} {0c}{2d} {1c}{2d} 0 0 nmos_rvt l=20n nfin=2
            \\ma{0c}{2d} {0c}{2d} w {3c}{2d} 0 nmos_rvt l=20n nfin=3
            \\c{0c}{2d} {0c}{2d} 0 0.2f
            \\
        , .{ sides[0], sides[1], k, line });
        try text.print(arena, ".ic v(q{d})={d} v(z{d})={d}\n", .{ k, second, k, first });
    }
    try text.appendSlice(arena, ".tran 5p 300p\n.end\n");
    return text.items;
}

/// Two inverters that hold each other, thrown over by a gate on either side, one after the other, over 300 ps.
fn latchOf(arena: Allocator) ![]const u8 {
    return try std.fmt.allocPrint(arena, "latch\n{s}{s}", .{
        cards,
        \\vdd vdd 0 0.7
        \\vs s 0 pulse(0 0.7 30p 10p 10p 30p 1n)
        \\vr r 0 pulse(0 0.7 160p 10p 10p 30p 1n)
        \\mp1 q z vdd vdd pmos_rvt l=20n nfin=2
        \\mn1 q z 0 0 nmos_rvt l=20n nfin=2
        \\mp2 z q vdd vdd pmos_rvt l=20n nfin=2
        \\mn2 z q 0 0 nmos_rvt l=20n nfin=2
        \\ms z s 0 0 nmos_rvt l=20n nfin=6
        \\mr q r 0 0 nmos_rvt l=20n nfin=6
        \\c1 q 0 0.5f
        \\c2 z 0 0.5f
        \\.ic v(q)=0 v(z)=0.7
        \\.tran 5p 300p
        \\.end
        \\
    });
}

/// The one query of `session`, a transient by `params`, run on `workers` with the choices of `overrides` made.
fn asked(arena: Allocator, session: run.Session, params: tran.Params, overrides: plan.Overrides, workers: u32) !run.Report {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var own = session;
    own.folds = false;
    own.parameters.tran = &.{params};
    own.overrides = overrides;
    const report = try run.run(gpa, arena, testing.io, &pool, null, own);
    try testing.expectEqual(.complete, report.statuses[0]);
    return report;
}

// ---- tests ----

test "ASAP7's transistors draw ngspice's currents at rest, cold and heating themselves" {
    // Oracle: the fixture, two compilers of one source, and two solvers.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([2]f64{ 1, -1 }, [2]Polarity{ fixture.n, fixture.p }) |sign, polarity| for ([2][]const f64{ polarity.drain, polarity.warm }, [2]bool{ false, true }) |currents, warm| {
        const result = try only(arena.allocator(), try transistors(arena.allocator(), sign, warm, ".op"));
        for (currents, 0..) |amperes, k| {
            const found = try at(result, 0, try std.fmt.allocPrint(arena.allocator(), "i(vd{d})", .{k}));
            try testing.expectApproxEqAbs(amperes, found[0], 1e-9 * @abs(amperes) + 1e-18);
        }
    };
    // What heating changes is far over what is allowed: the two runs are not one.
    try testing.expect(@abs(fixture.n.warm[10] / fixture.n.drain[10] - 1) > 0.01);
}

test "a transistor of a cold card adds no unknown of its own, and a warm one two" {
    // Oracle: by hand, from the published cards: no resistance of a gate, a drain or a source outside the channel's own
    // current (rgatemod 0, rdsmod 0), no charge on its way (nqsmod 0), so nothing is left between its four nodes. Heat adds the
    // temperature and the current of the branch that would hold it, an unknown wherever a branch may be either.
    if (!@hasField(device.Kind, "bsimcmg")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = testing.allocator;
    for ([2]bool{ false, true }) |warm| {
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var notes: frontend.Notes = .init(gpa);
        defer notes.deinit();
        var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", try transistors(arena.allocator(), 1, warm, ".op"));
        defer deck.deinit();
        var job = try deck.build(gpa, &pool, &notes, &machine, .{});
        defer job.deinit();
        // Three sources a transistor, each a node and a current.
        const count: u32 = @intCast(fixture.biases.len);
        try testing.expectEqual(6 * count + @as(u32, if (warm) 2 * count else 0), job.built.circuit.unknown_count);
    }
}

test "a cold card and a warm one in one circuit keep their own unknowns, and what is inside answers by name" {
    // Oracle: the fixture, which has each card alone; the drain's current for the model's own word for it. Each card is a
    // batch, so the one that merges its nodes and the one that keeps its temperature stand beside each other.
    if (!@hasField(device.Kind, "bsimcmg")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    var text: std.ArrayList(u8) = .empty;
    const warm = try std.mem.replaceOwned(u8, memory, try heated(memory, true), "mos_rvt", "mos_hot");
    try text.print(memory, "two cards\n{s}{s}{s}.save all @m2[ids] @mw2[ids]\n", .{ rest, cards, warm });
    for (fixture.biases, 0..) |bias, k| for ([2][]const u8{ "", "w" }, [2][]const u8{ "rvt", "hot" }) |mark, name| {
        try text.print(memory, "v{s}d{d} {s}d{d} 0 {d}\nv{s}g{d} {s}g{d} 0 {d}\nv{s}b{d} {s}b{d} 0 {d}\nm{s}{d} {s}d{d} {s}g{d} 0 {s}b{d} nmos_{s} l=20n nfin=3\n", .{
            mark, k, mark, k, bias[0], mark, k, mark, k, bias[1], mark, k, mark, k, bias[2], mark, k, mark, k, mark, k, mark, k, name,
        });
    };
    try text.appendSlice(memory, ".op\n.end\n");
    const result = try only(memory, text.items);
    for ([2][]const f64{ fixture.n.drain, fixture.n.warm }, [2][]const u8{ "", "w" }) |currents, mark| for (currents, 0..) |amperes, k| {
        const found = try at(result, 0, try std.fmt.allocPrint(memory, "i(v{s}d{d})", .{ mark, k }));
        try testing.expectApproxEqAbs(amperes, found[0], 1e-9 * @abs(amperes) + 1e-18);
    };
    for ([2][]const u8{ "@m2[ids]", "@mw2[ids]" }, [2][]const u8{ "i(vd2)", "i(vwd2)" }) |inside, outside| {
        const amperes = -(try at(result, 0, outside))[0];
        try testing.expectApproxEqRel(amperes, (try at(result, 0, inside))[0], 1e-4);
    }
}

test "a sweep that switches self-heating on decides the nodes anew at each point" {
    // Oracle: the fixture, whose cold and warm currents come of two cards. The card is one here, and its `shmod` the
    // parameter that the sweep moves: at 0 the temperature's node is ground, at 1 it is an unknown.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    const cold = try transistors(memory, 1, false, ".param heat=0\n.step param heat list 0 1\n.op");
    var said: std.ArrayList(u8) = .empty;
    errdefer std.debug.print("{s}", .{said.items});
    const answers = try answer(memory, try std.mem.replaceOwned(u8, memory, cold, "shmod   = 0", "shmod   = {heat}"), &said);
    try testing.expectEqual(2, answers.results.len);
    for ([2][]const f64{ fixture.n.drain, fixture.n.warm }, answers.results) |currents, result| for (currents, 0..) |amperes, k| {
        const found = try at(result, 0, try std.fmt.allocPrint(memory, "i(vd{d})", .{k}));
        try testing.expectApproxEqAbs(amperes, found[0], 1e-9 * @abs(amperes) + 1e-18);
    };
}

test "a kernel serves every transistor of the published cards at eight lanes, from -40 to 125 degrees and from 20 to 100 nm" {
    // Oracle: `build/shapes.zig`: which shape was made for which card. A resistance at the ends, or heat, has no shape. And
    // the machine file: a kernel without a row of its own runs at the build's default, four lanes, 1.12 times as long.
    if (!@hasField(device.Kind, "bsimcmg") or comptime @import("fixtures/models/circuits.zig").isBare("bsimcmg")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = testing.allocator;
    const Case = struct { []const u8, []const u8, []const u8 };
    for ([_]Case{
        .{ "nmos_rvt l=20n nfin=3", ".temp 27", "bsimcmg_asap7_n" },
        .{ "nmos_rvt l=100n nfin=20", ".temp 125", "bsimcmg_asap7_n" },
        .{ "nmos_rvt l=20n nfin=3", ".temp 25", "bsimcmg_asap7_n_nominal" },
        .{ "nmos_rvt l=24n nfin=1", ".temp -40", "bsimcmg_asap7_n" },
        .{ "pmos_rvt l=20n nfin=3", ".temp -40", "bsimcmg_asap7_p" },
        .{ "pmos_rvt l=20n nfin=3", ".temp 25", "bsimcmg_asap7_p" },
        .{ "pmos_rvt l=100n nfin=3", ".temp 125", "bsimcmg_asap7_p" },
        // The kit's fastest n card, one with mismatch, and one with traps, which are zero in the kit and break the pattern.
        .{ "nmos_rvt l=20n nfin=3 u0=0.0303", ".temp 27", "bsimcmg_asap7_n" },
        .{ "pmos_rvt l=20n nfin=3 delvtrand=5m u0mult=0.98 ids0mult=1.02", ".temp 27", "bsimcmg_asap7_p" },
        .{ "nmos_rvt l=20n nfin=3 cit=0.001", ".temp 27", "bsimcmg_asap7_n_flags" },
        .{ "warm l=20n nfin=3", ".temp 27", "bsimcmg" },
    }) |case| {
        errdefer std.debug.print("{s} {s}\n", .{ case[0], case[1] });
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var notes: frontend.Notes = .init(gpa);
        defer notes.deinit();
        const warm = try std.mem.replaceOwned(u8, arena.allocator(), try heated(arena.allocator(), true), "nmos_rvt", "warm");
        const text = try std.fmt.allocPrint(arena.allocator(), "one\n{s}{s}\nvd d 0 0.7\nm1 d d 0 0 {s}\n.op\n.end\n", .{ if (std.mem.startsWith(u8, case[0], "warm")) warm else cards, case[1], case[0] });
        var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", text);
        defer deck.deinit();
        var job = try deck.build(gpa, &pool, &notes, &machine, .{});
        defer job.deinit();
        const kernel = @tagName(device.kindOf(job.built.circuit.batches[0]));
        try testing.expectEqualStrings(case[2], kernel);
        if (std.mem.eql(u8, case[2], "bsimcmg")) continue;
        const width = for (@import("bottleneck").machine.host.models) |row| {
            if (std.mem.eql(u8, row.kernel, kernel)) break row.width;
        } else null;
        try testing.expectEqual(.w8, width.?.value);
    }
}

test "a node at the temperature of a cold card is refused, and ground takes its place where the caller has no say" {
    // Oracle: the source: `Temp(t) <+ 0` without self-heating, so a node there would be shorted to ground, and one that
    // nothing else holds would have no equation.
    if (!@hasField(device.Kind, "bsimcmg")) return error.SkipZigTest;
    const gpa = testing.allocator;
    const card = try device.prepare(gpa, .bsimcmg, &.{}, &.{});
    defer gpa.free(card);
    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 5, .name_bytes = 5, .batches = 1 });
    defer builder.deinit();
    const batch = try device.productionCard(&builder, .bsimcmg, card, 1);
    var nodes: [5]core.circuit.NodeId = undefined;
    for (&nodes, "dgset") |*node, name| node.* = builder.node(&.{name});
    try testing.expectError(error.GroundedTerminal, batch.instance(&builder, &nodes, &.{}));
    batch.tie(&nodes);
    try testing.expect(nodes[4] == core.circuit.ground and nodes[3] != core.circuit.ground);
    try batch.instance(&builder, &nodes, &.{});
}

test "their small signals are ngspice's, at the drain and at the gate" {
    // Oracle: the fixture, 1 V at every gate at 1 GHz: the transconductance and the capacitances of 18 biases.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([2]f64{ 1, -1 }, [2]Polarity{ fixture.n, fixture.p }) |sign, polarity| {
        const result = try only(arena.allocator(), try transistors(arena.allocator(), sign, false, ".ac lin 1 1g 1g"));
        for ([2][]const Pair{ polarity.signal, polarity.gate }, [2][]const u8{ "vd", "vg" }) |phasors, source| for (phasors, 0..) |phasor, k| {
            const found = try at(result, 0, try std.fmt.allocPrint(arena.allocator(), "i({s}{d})", .{ source, k }));
            const scale = @max(@abs(phasor[0]), @abs(phasor[1]));
            for (phasor, found) |wanted, part| try testing.expectApproxEqAbs(wanted, part, 1e-9 * scale);
        };
    }
}

test "with the drain below the source every terminal has ngspice's current, at rest and by the gate and the drain" {
    // Oracle: the fixture. What flows at 1 GHz is each terminal's conductance and its capacitance, in both columns.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    for ([2]f64{ 1, -1 }, [2]Polarity{ fixture.n, fixture.p }) |sign, polarity| for ([3][]const u8{ "", "g", "d" }, 0..) |driven, which| {
        var text: std.ArrayList(u8) = .empty;
        try text.print(memory, "reversed\n{s}{s}", .{ rest, cards });
        for (fixture.reversed, 0..) |bias, k| {
            for ("dgsb", [4]f64{ bias[0], bias[1], 0, bias[2] }) |name, volts| try text.print(memory, "v{c}{d} {c}{d} 0 {d} ac {d}\n", .{ name, k, name, k, sign * volts, @intFromBool(driven.len > 0 and driven[0] == name) });
            try text.print(memory, "m{d} d{d} g{d} s{d} b{d} {s} l=20n nfin=3\n", .{ k, k, k, k, k, if (sign > 0) "nmos_rvt" else "pmos_rvt" });
        }
        try text.print(memory, "{s}\n.end\n", .{if (which == 0) ".op" else ".ac lin 1 1g 1g"});
        const result = try only(memory, text.items);
        for (0..fixture.reversed.len) |k| {
            errdefer std.debug.print("{d} V, driven at '{s}', bias {d}\n", .{ sign, driven, k });
            const wanted: []const f64 = switch (which) {
                0 => &polarity.reversed[k],
                1 => &polarity.by_gate[k],
                else => &polarity.by_drain[k],
            };
            var largest: f64 = 0;
            for (wanted) |value| largest = @max(largest, @abs(value));
            for ("dgsb", 0..) |name, terminal| {
                const found = try at(result, 0, try std.fmt.allocPrint(memory, "i(v{c}{d})", .{ name, k }));
                if (which == 0) try testing.expectApproxEqAbs(wanted[terminal], found[0], 1e-9 * largest + 1e-18) else {
                    for (wanted[2 * terminal ..][0..2], found) |part, have| try testing.expectApproxEqAbs(part, have, 1e-9 * largest);
                }
            }
        }
    };
}

test "an amplifier's noise is ngspice's from the flicker's end to the channel's" {
    // Oracle: the fixture, volts per root hertz at the output of a transistor with 20 kohm.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for (fixture.noise) |point| {
        const text = try std.fmt.allocPrint(arena.allocator(), "noise\n{s}{s}vdd vdd 0 0.7\nvin in 0 0.35 ac 1\nrl vdd out 20k\nm1 out in 0 0 nmos_rvt l=20n nfin=3\n.noise v(out) vin lin 1 {e} {e}\n.end\n", .{ rest, cards, point.hertz, point.hertz });
        var said: std.ArrayList(u8) = .empty;
        errdefer std.debug.print("{s}", .{said.items});
        const answers = try answer(arena.allocator(), text, &said);
        try testing.expectApproxEqRel(point.volts, (try at(answers.results[0], 0, "onoise_spectrum"))[0], 1e-7);
    }
}

test "a chain of four inverters switches when ngspice's does" {
    // Oracle: the fixture, ngspice at `reltol` 1e-6 and steps of 0.02 ps; within 1.4 mV, a five hundredth of the supply, at every 2.5 ps.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var text: std.ArrayList(u8) = .empty;
    try text.print(arena.allocator(), "chain\n.options reltol=1e-5 abstol=1e-14 vntol=1e-8 chgtol=1e-19\n{s}vdd vdd 0 0.7\nvin s0 0 pulse(0 0.7 10p 5p 5p 55p 200p)\n", .{cards});
    for (0..4) |k| try text.print(arena.allocator(), "mp{d} s{d} s{d} vdd vdd pmos_rvt l=20n nfin=3\nmn{d} s{d} s{d} 0 0 nmos_rvt l=20n nfin=3\nc{d} s{d} 0 0.2f\n", .{ k, k + 1, k, k, k + 1, k, k, k + 1 });
    try text.print(arena.allocator(), ".tran 0.5p 150p\n.end\n", .{});
    const result = try only(arena.allocator(), text.items);
    var point: usize = 1;
    for (fixture.chain) |wanted| {
        while (point + 1 < result.npoints and result.data[point * result.varnames.len] < wanted.seconds) point += 1;
        const before, const after = .{ result.data[(point - 1) * result.varnames.len], result.data[point * result.varnames.len] };
        const part = (wanted.seconds - before) / (after - before);
        for ([2]f64{ wanted.first, wanted.last }, [2][]const u8{ "v(s1)", "v(s4)" }) |volts, name| {
            const low, const high = .{ (try at(result, point - 1, name))[0], (try at(result, point, name))[0] };
            errdefer std.debug.print("{s} at {e} s\n", .{ name, wanted.seconds });
            try testing.expectApproxEqAbs(volts, low + part * (high - low), 0.0014);
        }
    }
}

test "many steps of FinFETs at once are the steps of one at a time, on a card too, where a latch and a memory switch" {
    // Oracle: the host's loop, which publishes the point after Newton's last update as a window does: the same points in time, and every column within a hundredth of reltol. BSIM-CMG bounds a
    // step by the charge at each of its four nodes, of all devices side by side (`osditrunc.c`): by BSIM4's rule, three nodes and one device of the four, steps would come out longer. It has no
    // limiter: without the bound on an iteration's move the host's window rejected 6 steps of 100 and the card's 28 of 183. A latch that is thrown over twice and a word written over twice have two
    // states, by hand, to be found again. On a card that opens, the bytes of its kernels here.
    if (!@hasField(device.Kind, "bsimcmg")) return error.SkipZigTest;
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const memory = arena.allocator();
    const decks = [_][]const u8{ try chainOf(memory, 8, 1), try chainOf(memory, 8, 4), try latchOf(memory), try memoryOf(memory) };
    // Where each has a node high and where low at the end, and one that was high in between.
    const ends = [_]?[3][]const u8{ null, null, .{ "v(z)", "v(q)", "v(q)" }, .{ "v(q0)", "v(q1)", "v(z0)" } };
    for (decks, ends) |text, states| {
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var notes: frontend.Notes = .init(gpa);
        defer notes.deinit();
        var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", text);
        defer deck.deinit();
        var job = try deck.build(gpa, &pool, &notes, &machine, .{});
        defer job.deinit();
        var params = job.session.parameters.tran[0];
        params.published = .updated;
        const want = try asked(memory, job.session, params, .{ .window = 1, .bypass = .none }, 1);
        const wave = want.results[0];
        try testing.expect(wave.npoints > 50);
        if (states) |names| {
            try testing.expect((try at(wave, wave.npoints - 1, names[0]))[0] > 0.65);
            try testing.expect((try at(wave, wave.npoints - 1, names[1]))[0] < 0.05);
            try testing.expect(for (0..wave.npoints) |point| {
                if ((try at(wave, point, names[2]))[0] > 0.65) break true;
            } else false);
        }
        for ([_]bool{ false, true }) |on_card| {
            if (on_card and !has_images) continue;
            windowed.card_on_host = if (on_card) std.math.maxInt(u32) else null;
            defer windowed.card_on_host = null;
            const got = try asked(memory, job.session, params, .{ .linear = .held_factor, .window = 12, .bypass = .none }, 1);
            try testing.expectEqual(want.steps[0].accepted, got.steps[0].accepted);
            try testing.expectEqual(want.steps[0].rejected, got.steps[0].rejected);
            for (wave.data, got.results[0].data, 0..) |a, b, index| {
                if (index % wave.varnames.len == 0) try testing.expectApproxEqRel(a, b, 1e-9) else try testing.expectApproxEqAbs(a, b, 1e-5);
            }
            if (!on_card or !exec.capability(.cuda).available()) continue;
            const there = try asked(memory, job.session, params, .{ .linear = .held_factor, .evaluate = .cuda }, 1);
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(got.results[0].data), std.mem.sliceAsBytes(there.results[0].data));
        }
    }
}

test "a chain's transistors sleep, its steps stay and its error is inside the accuracy rule, on any workers" {
    // Oracle: the loop that evaluates every transistor and publishes the same point, for its steps; the grid solved again to
    // convergence, against the larger of ngspice's own distance on it and 1 uV; one worker's bytes.
    if (!@hasField(device.Kind, "bsimcmg")) return error.SkipZigTest;
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const stages = 12;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", try chainOf(arena.allocator(), stages, 1));
    defer deck.deinit();
    var job = try deck.build(gpa, &pool, &notes, &machine, .{});
    defer job.deinit();
    const params = job.session.parameters.tran[0];
    var updated = params;
    updated.published = .updated;
    var linearised = params;
    linearised.published = .linearised;
    const loop = try asked(arena.allocator(), job.session, updated, .{ .window = 1, .bypass = .none }, 1);
    const ngspice = try asked(arena.allocator(), job.session, linearised, .{ .window = 1, .bypass = .none }, 1);
    const replay = try asked(arena.allocator(), job.session, params, .{ .window = 1, .bypass = .budget }, 1);
    try testing.expectEqual(plan.Bypass.budget, replay.plans[0].?.what.bypass);
    try testing.expectEqual(loop.steps[0].accepted, replay.steps[0].accepted);
    try testing.expectEqual(loop.steps[0].rejected, replay.steps[0].rejected);
    try testing.expectEqual(@as(u64, loop.steps[0].iterations) * 2 * stages, loop.steps[0].evaluations);
    try testing.expect(replay.steps[0].evaluations > 0 and 2 * replay.steps[0].evaluations < loop.steps[0].evaluations);
    const own = try certify(gpa, testing.io, &job.built.circuit, params, ngspice.results[0].data, .distance_only);
    const added = try certify(gpa, testing.io, &job.built.circuit, params, replay.results[0].data, .distance_only);
    try testing.expect(added.added <= @max(own.added, 1e-6));
    const many = try asked(arena.allocator(), job.session, params, .{ .window = 1, .bypass = .budget }, 3);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(replay.results[0].data), std.mem.sliceAsBytes(many.results[0].data));
}

test "a card that the model stops on is refused by the parameter that does it" {
    // Oracle: `bsimcmg.va`, "Fatal: Leff = %g is not positive.": 20 nm less twice 15. ngspice stops there too.
    if (!@hasField(device.Kind, "bsimcmg")) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var said: std.ArrayList(u8) = .empty;
    const text = "too short\n" ++ cards ++ "vd d 0 0.7\nm1 d d 0 0 nmos_rvt l=20n nfin=3 lint=15n\n.op\n.end\n";
    try testing.expectError(error.Refused, answer(arena.allocator(), text, &said));
    errdefer std.debug.print("{s}", .{said.items});
    try testing.expect(std.mem.indexOf(u8, said.items, "bsimcmg refuses") != null);
    try testing.expect(std.mem.indexOf(u8, said.items, "lint") != null);
}

test "a channel whose charge lags keeps its gate's, whichever way a model writes it" {
    // Oracle: the same card with `nqsmod=0`, whose gate has the channel's charge itself: at rest nothing lags. By slow rises 0.8374 V, and 1.137 V behind 2 fF (ngspice 47 with another
    // compiler's library of the model). With `nqsmod=2` the charge stands at a node of the model's own, by 1 V a volt there, and reaches the gate as a current that is nothing at rest, of
    // a pMOS with the other sign: the gate's own charge is not kept, only its sum with that, and there was no point.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const n = "vdd vdd 0 1.2\nm0 d g 0 0 x l=20n nfin=3\nrd d vdd 10k\nca w vdd {s}\n.model x nmos(level=72 nqsmod={d})\n.op\n";
    const p = "vdd vdd 0 1.2\nm0 d g vdd vdd x l=20n nfin=3\nrd d 0 10k\nca w 0 {s}\n.model x pmos(level=72 nqsmod={d})\n.op\n";
    inline for (.{ n, n, p }, .{ "0.2f", "2f", "0.2f" }, .{ 0.8374, 1.1369, 0.37825 }) |stage, farads, want| inline for (.{ "rw w g 1m\n", "rw w g 10\n" }) |wire| inline for (.{ 0, 2 }) |lags| {
        errdefer std.debug.print("{s}{s}", .{ wire, std.fmt.comptimePrint(stage, .{ farads, lags }) });
        const result = try only(arena.allocator(), "lag\n" ++ wire ++ std.fmt.comptimePrint(stage, .{ farads, lags }));
        try testing.expectApproxEqAbs(want, (try at(result, 0, "v(g)"))[0], 1e-4);
    };
    // No wire at all: the gate alone.
    const bare = try only(arena.allocator(), "lag\nvdd vdd 0 1.2\nm0 d g 0 0 x l=20n nfin=3\nrd d vdd 10k\nca g vdd 0.2f\n.model x nmos(level=72 nqsmod=2)\n.op\n");
    try testing.expectApproxEqAbs(0.8374, (try at(bare, 0, "v(g)"))[0], 1e-4);
}
