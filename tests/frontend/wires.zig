//! Suite: wires that only a leak, a shut device or a capacitor holds, from the deck to the answer, by every analysis: a wire's own resistors are up to 24 decades
//! stronger than what gives it its level, and that is what every test here asks for.
//! Cites: docs/DECISIONS.md C27; `research/stranger/transient/held_wires.py`, which draws 600 of them.
//!
//! Contents:
//! - `Unpinned.prepare(_: Unpinned, _: *run.Session) void`: leaves every choice to the planner.
//! - `OnCard.prepare(_: OnCard, session: *run.Session) void`: a card, whatever the planner thinks.

const std = @import("std");
const testing = std.testing;
const exec = @import("exec");
const frontend = @import("frontend");
const plan = @import("plan");
const run = @import("run");

const machine: plan.machine.Machine = .{ .host = .{ .name = "fixture" } };

const Unpinned = struct {
    pub fn prepare(_: Unpinned, _: *run.Session) void {}
};

const OnCard = struct {
    pub fn prepare(_: OnCard, session: *run.Session) void {
        session.overrides.linear, session.overrides.evaluate = .{ .held_factor, .cuda };
    }
};

// ---- private ----

/// Column `columns` of the last point of the first analysis of `cards`, on `workers`, or null where it has no answer.
fn last(comptime columns: []const []const u8, cards: []const u8, workers: u32) !?[columns.len]f64 {
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    const text = try std.mem.concat(arena.allocator(), u8, &.{ "wires\n", cards });
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", text);
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    const told = try deck.simulate(&memory, arena.allocator(), testing.io, &pool, &notes, &machine, Unpinned{});
    if (told.statuses[0] != .complete) return null;
    const result = told.results[0];
    const width = result.varnames.len * if (result.is_complex) @as(usize, 2) else 1;
    const row = result.data[width * (result.npoints - 1) ..][0..width];
    var found: [columns.len]f64 = undefined;
    for (&found, columns) |*value, column| value.* = for (result.varnames, 0..) |name, at| {
        if (!std.mem.eql(u8, name, column)) continue;
        break if (result.is_complex) std.math.hypot(row[2 * at], row[2 * at + 1]) else row[at];
    } else return error.NoColumn;
    return found;
}

// ---- tests ----

test "a wire that one leak holds stands at the leak's other end, whatever its resistors are and however many work" {
    // Oracle: by hand. No current flows at rest, so every node of the wire is at the 5 V behind the leak. 5 micro-ohm have a last digit of 2e-11 S, a thousandth of
    // the leak: 4.990003, 5.001127 and 5.1647 V were told, complete and without a word.
    inline for (.{
        "va a 0 5\nr0 w1 w0 0.112\nr1 w2 w1 0.973\nr2 w2 w1 5.26u\nrl w2 a 100meg\n.op\n",
        "va a 0 5\nr0 w1 w0 0.112\nr1 w2 w1 9.75u\nr2 w2 w0 123\nr3 w1 w0 0.5\nrl w0 a 100meg\n.op\n",
        "va a 0 5\nrf f a 10k\nr1 w2 w0 21.9\nr2 w1 w0 7670\nr3 w3 w4 77.2\nr4 w4 w3 1.72u\nr5 w5 w2 13.1k\nr6 w5 w4 256\nrl w1 f 1e15\n.op\n",
    }, 0..) |cards, at| for ([_]u32{ 1, 4 }) |workers| {
        errdefer std.debug.print("deck {d}, {d} workers\n", .{ at, workers });
        for ((try last(&.{ "v(w0)", "v(w1)", "v(w2)" }, cards, workers)).?) |volts| try testing.expectApproxEqAbs(5, volts, 1e-9);
    };
}

test "wires that lean on each other each have the level that what holds them gives" {
    // Oracle: by hand, a divider: 1 teraohm from 6 V to the first wire, 2 to the second and 3 from there to ground carry 1 pA. Each wire has micro-ohms in it; the first is one of
    // two that a kilohm joins, whose own rows stand between.
    const cards = "va a 0 6\nr1 a u0 1t\nr2 u0 u1 1u\nr3 u1 v0 1k\nr4 v0 v1 1u\nr5 v1 w0 2t\nr6 w0 w1 1u\nr7 w1 w2 10\nr8 w2 0 3t\n.op\n";
    const volts = (try last(&.{ "v(u0)", "v(u1)", "v(v1)", "v(w0)", "v(w2)" }, cards, 1)).?;
    for ([_]f64{ 5, 5, 5, 3, 3 }, volts) |want, got| try testing.expectApproxEqAbs(want, got, 1e-8);
}

test "a wire that a shut transistor or a diode holds, and a gate on it, stand as one node does" {
    // Oracle: the same circuit with the wire as one node, no link in it, which nothing stronger hides.
    const models = ".model n nmos level=1 vto=0.5 kp=100u is=1e-15\n.model d d is=1e-15\n";
    const devices = "vd d 0 2.2\nvg g 0 0.2\nm1 d g {[a]s} 0 n w=8u l=1u\nm2 {[b]s} g 0 0 n w=2u l=1u\nd1 {[a]s} d d\nro d o 100k\nm3 o {[b]s} 0 0 n w=5u l=1u\n" ++ models ++ ".op\n";
    const whole = (try last(&.{ "v(w)", "v(o)" }, std.fmt.comptimePrint(devices, .{ .a = "w", .b = "w" }), 1)).?;
    const split = (try last(&.{ "v(w0)", "v(w1)", "v(w2)", "v(o)" }, "r1 w0 w1 2u\nr2 w1 w2 30\n" ++ std.fmt.comptimePrint(devices, .{ .a = "w0", .b = "w2" }), 1)).?;
    for ([_]f64{ whole[0], whole[0], whole[0], whole[1] }, split) |want, got| try testing.expectApproxEqAbs(want, got, 1e-3 * @abs(want) + 1e-6);
}

test "small signals at a wire that a leak holds are those of the leak and its capacitor" {
    // Oracle: by hand. 1 gigaohm into 1 pF turns at 1 / (2 pi RC) = 159.15 Hz: 0.707107 there; at rest the gain is 1, the resistance behind it 1 gigaohm, and its noise 4kTR,
    // 4.0715 uV a root hertz at 300.15 K. Of the wire's milli-ohm a last digit is a tenth of the leak's siemens.
    const cards = "v1 in 0 dc 2 ac 1\nrl in w0 1g\nr1 w0 w1 1m\nr2 w1 w2 1u\nc1 w2 0 1p\n";
    const level = (try last(&.{"v(w2)"}, cards ++ ".ac lin 1 159.15494 159.15494\n", 1)).?;
    try testing.expectApproxEqRel(@sqrt(0.5), level[0], 1e-6);
    const gain = (try last(&.{ "transfer_function", "output_impedance_at_v(w2)" }, cards ++ ".tf v(w2) v1\n", 1)).?;
    try testing.expectApproxEqRel(1, gain[0], 1e-9);
    try testing.expectApproxEqRel(1e9, gain[1], 1e-6);
    const noise = (try last(&.{"onoise_spectrum"}, cards ++ ".noise v(w1) v1 lin 1 1m 1m\n", 1)).?;
    try testing.expectApproxEqRel(@sqrt(4 * 1.380649e-23 * 300.15 * 1e9), noise[0], 1e-6);
    // By the leak's ohms nothing: no current flows in it. By the source's volts all.
    const slopes = (try last(&.{ "v1", "rl" }, cards ++ ".sens v(w2)\n", 1)).?;
    try testing.expectApproxEqRel(1, slopes[0], 1e-9);
    try testing.expectApproxEqAbs(0, slopes[1], 1e-15);
    // A leak that is half as large for small signals alone turns at twice the frequency.
    const own = (try last(&.{"v(w2)"}, "v1 in 0 dc 2 ac 1\nrl in w0 1g ac=500meg\nr1 w0 w1 1m\nr2 w1 w2 1u\nc1 w2 0 1p\n.ac lin 1 318.30989 318.30989\n", 1)).?;
    try testing.expectApproxEqRel(@sqrt(0.5), own[0], 1e-6);
    // A current from `k` into the wire, 1 pF between the two: `k` stays at rest where the leak takes what the wire's own capacitor gives, 1 / RC.
    const zero = (try last(&.{"zero(1)"}, cards ++ "c2 w2 k 1p\nrk k 0 1k\n.pz w0 k k 0 cur zer\n", 1)).?;
    try testing.expectApproxEqRel(1e3, zero[0], 1e-6);
}

test "two ports see a wire between them as the node it is" {
    // Oracle: by hand, the admittances of a T of a leak of 1 nS to the first port and 1 pF each to the second and to ground, at 10 Hz. By the wire's milli-ohm the second port's conductance
    // is a last digit beside the capacitors' 126 pS.
    const g, const b = .{ 1e-9, 2 * std.math.pi * 10 * 1e-12 };
    const through = g * b / std.math.hypot(g, 2 * b);
    const into = b * std.math.hypot(g, b) / std.math.hypot(g, 2 * b);
    const cards = "v1 in 0 dc 0 ac 1 portnum 1 z0 50\nv2 out 0 dc 0 ac 0 portnum 2 z0 50\nrl in w0 1g\nr1 w0 w1 1u\nc1 w1 out 1p\nc2 w1 0 1p\n.sp lin 1 10 10\n";
    const seen = (try last(&.{ "y_1_2", "y_2_1", "y_2_2" }, cards, 1)).?;
    for ([_]f64{ through, through, into }, seen) |want, got| try testing.expectApproxEqRel(want, got, 1e-5);
}

test "a run keeps the charge of a wire whose resistors are all that is strong in it" {
    // Oracle: by hand. 1 fF behind 1 micro-ohm at 5 V, which a switch to those 5 V leaves, 1e15 ohm when it is open; and every source still, a wire on one capacitor: 5 V both.
    // Each step put 1 V times the last digit of 1e6 S into 1 fF: 443 and 6.98 V, complete.
    const switched = "v1 s 0 5\nvc c 0 pulse(1 0 1u 1n 1n 1 2)\ns1 s a c 0 sw\n.model sw sw(vt=0.5 vh=0 ron=100 roff=1e15)\nr1 a b 1u\nc1 b 0 1f\n.tran 1u 200u\n";
    if (@hasField(@import("device").Kind, "ideal_switch")) for ((try last(&.{ "v(a)", "v(b)" }, switched, 1)).?) |volts| try testing.expectApproxEqAbs(5, volts, 1e-4);
    for ((try last(&.{ "v(a)", "v(b)" }, "vd d 0 5\nr1 a b 1.08u\nc1 b d 1f\n.tran 1u 200u\n", 1)).?) |volts| try testing.expectApproxEqAbs(5, volts, 1e-6);
}

test "beside a node that an .ic holds a gate's wire stands by its charge too" {
    // Oracle: the same circuit without the .ic (`islands.zig`, by ngspice 47's slow rise): 1.199796 V. It was told at 0 V, the whole run long and without a word.
    const cards = "vdd s 0 1.2\nr1 a s 1\nr2 g 0 1\nr3 d s 1\nm1 d w1 g 0 n w=1u l=1u\nrw1 w1 w0 1\nrw2 w2 w1 1000\nc1 w2 a 4.4e-11\n.model n nmos(level=54 version=4.8)\n" ++
        "rx x s 1k\ncx x 0 1n\n.ic v(x)=0.3\n.tran 1n 100n\n";
    try testing.expectApproxEqAbs(1.199796, (try last(&.{"v(w1)"}, cards, 1)).?[0], 1e-5);
}

test "a climb that needs every rung has them beside a node that capacitors alone hold" {
    // Oracle: the same transistor alone, and by hand for the amplifier, whose input is its output by 1 nF against 10 pF: 1.01 g = o = 1.65 - 1.65 tanh(10 (g - 1.2)). Neither had a point:
    // where such a node made the matrix singular no rung was climbed.
    if (@hasField(@import("device").Kind, "mes")) {
        const stage = "vs s 0 200\nrg s g 1k\nz1 d g 0 mo area=1.65\n.model mo nmf(level=1 rd=807 rs=758 pb=0.732 b=0.709 lambda=0.0277)\n.op\n";
        const alone = (try last(&.{ "v(g)", "v(d)" }, stage, 1)).?;
        const beside = (try last(&.{ "v(g)", "v(d)", "v(f)" }, "vz z 0 0.6\nc1 z f 1p\nc2 f 0 1p\n" ++ stage, 1)).?;
        for (alone, beside[0..2]) |want, got| try testing.expectApproxEqRel(want, got, 1e-5);
        try testing.expectApproxEqAbs(0.3, beside[2], 1e-9);
    }
    const volts = (try last(&.{ "v(g)", "v(o)" }, "b1 o 0 v=1.65-1.65*tanh(10*(v(g)-1.2))\nc1 o g 1n\nc2 g 0 10p\n.op\n", 1)).?;
    try testing.expectApproxEqAbs(1.65 - 1.65 * std.math.tanh(10 * (volts[0] - 1.2)), volts[1], 1e-5);
    try testing.expectApproxEqAbs(1.01 * volts[0], volts[1], 1e-6);
    try testing.expectApproxEqAbs(1.22552, volts[0], 1e-4);
}

test "a gate that leaks behind its own resistance is found at rest" {
    // Oracle: by hand. Nothing holds the gate but its leak, which ends at 0 V, where no volts are left across the oxide; a rise over 100 s says so too. Its leak there is 3e-17 S beside
    // 0.06 S of the gate's own, and the climb ended as not complete.
    const model = " nmos(level=54 toxe=1.8n toxp=1.5n k1=0.5 vth0=0.3 rgatemod=";
    const cards = ".model a" ++ model ++ "3 rshg=10k igcmod=1 igbmod=1)\n.model b" ++ model ++ "1 rshg=0.01 rsh=5)\nvdd vdd 0 1.2\nm0 d0 g 0 0 a w=0.8u l=0.1u\nr0 d0 vdd 100k\n" ++
        "m1 d1 g 0 0 b w=0.8u l=0.1u nrd=1 nrs=1\nr1 d1 vdd 10k\ncb g 0 20f\n.op\n";
    try testing.expectApproxEqAbs(0, (try last(&.{"v(g)"}, cards, 1)).?[0], 1e-4);
}

test "a card refuses a run that wants a wire's sum, and never tells it wrong" {
    // Oracle: by hand, as above: 1 fF behind 1 micro-ohm in steps of up to 1 us. No card needs to be there to be refused.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", "card\nvd d 0 1.2\nr1 a b 1u\nc1 b d 1f\nm1 d a 0 0 n w=1u l=0.1u\n.model n nmos(level=54 version=4.8)\n.tran 1u 200u\n");
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    const told = try deck.simulate(&memory, arena.allocator(), testing.io, &pool, &notes, &machine, OnCard{});
    try testing.expectEqual(.failed, told.statuses[0]);
    try testing.expectEqual(run.Refusal{ .off_card = .wire }, told.refusal.?);
}
