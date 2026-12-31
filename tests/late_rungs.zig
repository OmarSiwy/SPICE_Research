//! Suite: the last rungs of the operating point's ladder (docs/DECISIONS.md
//! C11): the devices' own `gmin` stepped, and Newton from where the circuit
//! comes to rest in time. SPICE's iteration limits are set low, which is how
//! small circuits need them; the points they give are the ones the limits
//! as they stand give, and a circuit without a point has none.
//! Cites: ngspice 45.2 `cktop.c` and `optran.c`; `fixtures/models/generate.py`
//! (the operating points, ngspice's).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const sched = @import("sched");
const plan = @import("plan");
const run = @import("run");
const analyses = @import("analyses");
const device = @import("device");
const adrift = @import("operating_point").adrift;
const continuation = @import("nonlinear").continuation;
const examples = @import("fixtures/models/circuits.zig");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;
const op = analyses.Module(.op);

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

// ---- private ----

/// SPICE's options with short solves.
fn short(itl1: u16, itl2: u16, gminsteps: u16) core.Accuracy {
    return .{ .itl1 = itl1, .itl2 = itl2, .gminsteps = gminsteps, .srcsteps = 0 };
}

/// Runs one operating point per row of `points`, the ladder from zero.
fn solve(gpa: Allocator, arena: Allocator, workers: u32, circuit: *const Circuit, accuracy: core.Accuracy, points: []const op.Params, width: exec.Width) !run.Report {
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, @intCast(points.len));
    defer ledger.deinit(gpa);
    const queries = try arena.alloc(core.Query, points.len);
    for (queries, 0..) |*query, index| query.* = .{ .analysis = run.tagOf("op"), .params = @intCast(index) };
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .queries = queries, .parameters = .{ .op = points }, .accuracy = accuracy, .machine = &machine, .overrides = .{ .initialiser = .continuation, .lane_width = width } });
}

// ---- tests ----

test "a circuit that only a late rung carries stands where ngspice has it, and its record names the rung" {
    // Oracle: ngspice's operating points (`fixtures/models.zon`), and the rung by the limits
    // set: with no stepping at all only the settling is left, whatever the circuit.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const Case = struct { name: []const u8, accuracy: core.Accuracy, rung: continuation.Rung, oracle: []const u8 = "builtin" };
    for ([_]Case{
        .{ .name = "bsim4_inverter_050", .accuracy = short(3, 2, 1), .rung = .device_gmin },
        .{ .name = "bsim4_chain", .accuracy = short(8, 3, 1), .rung = .device_gmin },
        // This one without its cards' kernels: what the model itself makes of a card follows every step of `gmin` (docs/DECISIONS.md ML15).
        .{ .name = "psp103_inverter_060", .accuracy = short(3, 3, 1), .rung = .device_gmin, .oracle = "osdi" },
        .{ .name = "bsim4_inverter_000", .accuracy = short(3, 2, 1), .rung = .transient },
        .{ .name = "bsim4_inverter_modes", .accuracy = short(3, 2, 0), .rung = .transient },
        .{ .name = "bsim4_chain", .accuracy = short(3, 2, 0), .rung = .transient },
    }) |case| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const example = examples.exampleNamed(case.name, case.oracle);
        var circuit = try if (std.mem.eql(u8, case.oracle, "builtin")) examples.build(gpa, example) else examples.buildBare(gpa, example);
        defer circuit.deinit();
        var rung: continuation.Rung = undefined;
        errdefer std.debug.print("{s}, gminsteps {d}\n", .{ case.name, case.accuracy.gminsteps });
        if (!std.mem.eql(u8, case.oracle, "builtin")) for (circuit.batches) |batch| try testing.expectEqual(device.modelOfKernel(device.kindOf(batch)), device.kindOf(batch));
        const result = try examples.operatingPointOn(gpa, arena.allocator(), &circuit, case.accuracy, &pool, &rung);
        try testing.expectEqual(case.rung, rung);
        for (example.expected) |node| try testing.expectApproxEqAbs(node.volts, examples.voltageOf(result, node.node), case.accuracy.reltol * @abs(node.volts) + case.accuracy.vntol);
    }
}

test "a latch stands on the side its nodesets name whatever rung finds its point, and a nodeset the circuit cannot keep gives way" {
    // Oracle: by symmetry the two sides are one another's mirror, and each is the point that plain Newton gives from the same nodesets (ngspice's too,
    // `tests/continuation.zig`); with none both halves are equal. The third node is an inverter's behind the latch, asked for against what drives it.
    const gpa = testing.allocator;
    const inverter = examples.exampleNamed("bsim4_inverter_000", "builtin");
    var devices = [_]@TypeOf(inverter.devices[0]){ inverter.devices[0], inverter.devices[1], inverter.devices[0], inverter.devices[1], inverter.devices[0], inverter.devices[1] };
    for (&devices, 0..) |*one, k| {
        const is_n = std.mem.eql(u8, one.card, "bsim4_nch");
        const ends = [_][2][]const u8{ .{ "q", "r" }, .{ "r", "q" }, .{ "z", "q" } };
        one.terminals = switch (k / 2) {
            inline 0...2 => |pair| if (is_n) &.{ ends[pair][0], ends[pair][1], "0", "0" } else &.{ ends[pair][0], ends[pair][1], "vdd", "vdd" },
            else => unreachable,
        };
    }
    var cell = inverter;
    cell.supplies = &.{.{ .plus = "vdd", .minus = "0", .volts = 1.2 }};
    cell.devices = &devices;
    var circuit = try examples.build(gpa, cell);
    defer circuit.deinit();
    const nodeOf = struct {
        fn of(of_circuit: *const Circuit, name: []const u8) core.circuit.NodeId {
            for (0..of_circuit.nodeCount()) |node| if (std.mem.eql(u8, of_circuit.nodeName(.from(node)), name)) return .from(node);
            unreachable;
        }
    }.of;
    const q, const r, const z = .{ nodeOf(&circuit, "q"), nodeOf(&circuit, "r"), nodeOf(&circuit, "z") };
    const points = [_]op.Params{
        .{ .nodesets = &.{ .{ .node = q, .volts = 1.2 }, .{ .node = r, .volts = 0 } } },
        .{ .nodesets = &.{ .{ .node = q, .volts = 0 }, .{ .node = r, .volts = 1.2 }, .{ .node = z, .volts = 0 } } },
        .{},
    };
    var fixed = short(5, 50, 6);
    fixed.srcsteps = 0;
    var raised = short(5, 50, 0);
    raised.srcsteps = 1;
    var shares = raised;
    shares.srcsteps = 10;
    for ([_]core.Accuracy{ .{}, short(5, 50, 1), fixed, raised, shares, short(3, 50, 0) }, [_]continuation.Rung{ .plain, .gmin, .gmin, .source, .source, .transient }) |accuracy, rung| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const report = try solve(gpa, arena.allocator(), 1, &circuit, accuracy, &points, .w1);
        errdefer for (report.results, report.continuation) |result, record| std.debug.print("{t}: {any} by {any}\n", .{ rung, result.data, record.converged_on });
        for (report.continuation) |record| try testing.expectEqual(rung, record.converged_on);
        const high, const low = .{ report.results[0].data[q.index()], report.results[0].data[r.index()] };
        try testing.expectApproxEqAbs(1.2, high, 0.01);
        try testing.expectApproxEqAbs(0, low, 0.01);
        try testing.expectApproxEqAbs(high, report.results[1].data[r.index()], 1.2e-3);
        try testing.expectApproxEqAbs(low, report.results[1].data[q.index()], 1.2e-3);
        try testing.expectApproxEqAbs(report.results[2].data[q.index()], report.results[2].data[r.index()], 1.2e-3);
        try testing.expectApproxEqAbs(1.2, report.results[1].data[z.index()], 0.01);
        try testing.expectEqual(z.index(), report.forsaken.?.index());
        try testing.expectEqual(1, report.undecided.cells);
    }
}

test "lanes that take the late rungs beside lanes that do not each equal their run alone, bitwise" {
    // Oracle: each point of a sweep of an inverter's input by itself at width 1. The sweep
    // must hold a lane of plain Newton, one of each late rung.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const example = examples.exampleNamed("bsim4_inverter_050", "builtin");
    var circuit = try examples.build(gpa, example);
    defer circuit.deinit();
    const input = for (example.supplies, 0..) |supply, row| {
        if (std.mem.eql(u8, supply.plus, "in")) break row;
    } else return error.NoInput;
    // Plain, the settling, device gmin, gmin twice and plain twice. At 0.8 V the gmin rung alone takes 65,535 iterations and more.
    const volts = [_]f64{ 0, 0.4, 0.5, 0.6, 0.7, 0.9, 1.0 };
    var points: [volts.len]op.Params = undefined;
    for (&points, volts) |*point, value| point.* = .{ .source = .from(input), .volts = value };
    const accuracy = short(5, 2, 1);
    var alone: [points.len]run.Report = undefined;
    var seen: std.EnumSet(continuation.Rung) = .empty;
    for (&alone, 0..) |*report, k| {
        report.* = try solve(gpa, arena.allocator(), 1, &circuit, accuracy, points[k..][0..1], .w1);
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        seen.insert(report.continuation[0].converged_on.?);
    }
    errdefer std.debug.print("rungs seen: {any}\n", .{seen});
    for ([_]continuation.Rung{ .plain, .device_gmin, .transient }) |rung| try testing.expect(seen.contains(rung));
    // The width alone, then the workers alone: this was a quarter of all test time with both at once and once more as `alone`.
    for ([_]u32{ 1, 3 }, [_]exec.Width{ .w4, .w1 }) |workers, width| {
        const report = try solve(gpa, arena.allocator(), workers, &circuit, accuracy, &points, width);
        for (alone, 0..) |want, lane| {
            try testing.expectEqual(want.statuses[0], report.statuses[lane]);
            try testing.expectEqual(want.iterations[0], report.iterations[lane]);
            try testing.expectEqual(want.continuation[0], report.continuation[lane]);
            for (want.results[0].data, report.results[lane].data) |a, b| try testing.expectEqual(@as(u64, @bitCast(a)), @as(u64, @bitCast(b)));
        }
    }
}

test "nodes that only capacitors reach stand where they divide the voltage from no charge, and are named" {
    // Oracle: by hand: two capacitors in series, uncharged to begin with, share one charge, so
    // the node between them stands at V c1 / (c1 + c2), whatever the resistor between its two
    // halves. ngspice 47 gives 0.4999975 for the 0.5, by its transient operating point. A lane
    // of a batch is its run alone, bitwise; without the capacitors nothing says where the
    // nodes stand.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([_]?f64{ 1e-12, 3e-12, 2e-9, null }) |farads| for ([_]f64{ 1e-3, 1e3 }) |siemens| {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 8, .voltage_sources = 1, .resistors = 2, .capacitors = 2 });
        const in = b.node("in");
        const out = b.node("o");
        const left = b.node("l");
        const right = b.node("r");
        b.voltageSource(in, ground, 1);
        b.resistor(in, out, 1e3);
        b.resistor(left, right, 1 / siemens);
        if (farads) |ends_at| {
            b.capacitor(out, left, 1e-12);
            b.capacitor(right, ground, ends_at);
        }
        var circuit = try b.finish();
        defer circuit.deinit();
        var points: [5]op.Params = undefined;
        for (&points, 0..) |*point, k| point.* = .{ .source = .from(0), .volts = @floatFromInt(k) };
        const together = try solve(gpa, arena.allocator(), 3, &circuit, .{}, &points, .w4);
        try testing.expectEqualSlices(core.UnknownId, &.{ .from(left.index()), .from(right.index()) }, together.adrift);
        for (points, 0..) |point, k| {
            const alone = try solve(gpa, arena.allocator(), 1, &circuit, .{}, &.{point}, .w1);
            for ([_]run.Report{ alone, together }, [_]usize{ 0, k }) |report, query| {
                try testing.expectEqual(if (farads == null) sched.Status.failed else .complete, report.statuses[query]);
                try testing.expectEqualDeep(alone.continuation[0], report.continuation[query]);
                // Every rung's matrix lacks the same equation once its conductance to ground is gone: none is climbed (DECISIONS C17).
                for ([_]continuation.Rung{ .gmin, .device_gmin, .source }) |rung| try testing.expectEqual(0, report.continuation[query].iterations.get(rung));
                const ends_at = farads orelse continue;
                const want = point.volts * 1e-12 / (1e-12 + ends_at);
                for ([_][]const u8{ "l", "r" }) |name| try testing.expectApproxEqAbs(want, examples.voltageOf(report.results[query], name), 1e-6 * want);
                for (alone.results[0].data, report.results[query].data) |x, y| try testing.expectEqual(@as(u64, @bitCast(x)), @as(u64, @bitCast(y)));
            }
        }
    };
}

test "a controlled current that reads the node it feeds holds that node, and one that reads another does not" {
    // Oracle: by hand, each node's own equation at rest. `gain (v(c) - v(d))` from `a` to `b` moves with `v(a)` where `c` is
    // `a`: a conductance to ground there, and between two nodes where the deck ties both pairs. Read elsewhere it is a
    // source, and a gate moves a current and takes none; on its transistor's drain it is a diode. One that reads `x` against `y`
    // leaves both free to shift together, tied to each other or not; one that takes from `x` by `x` against a held node sets it to that node's volts.
    // A gate behind its own resistance (rgatemod) is a gate, though it passes a current to its inner nodes, and one that follows the channel's current.
    const gpa = testing.allocator;
    const Card = enum { source, transistor, resisted_1, resisted_2, resisted_3 };
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    // The terminals by node: ground, `x`, `y`, and `z`, which a resistor holds. Then the nodes without a path, and whether a
    // resistor ties `x` to `y`.
    for ([_]struct { Card, [4]u2, []const u32, bool }{
        .{ .source, .{ 1, 0, 1, 0 }, &.{1}, false },
        .{ .source, .{ 0, 1, 1, 0 }, &.{1}, false },
        .{ .source, .{ 1, 0, 3, 0 }, &.{ 0, 1 }, false },
        .{ .source, .{ 1, 3, 1, 3 }, &.{1}, false },
        .{ .source, .{ 1, 2, 1, 2 }, &.{ 0, 1 }, false },
        .{ .source, .{ 3, 0, 1, 0 }, &.{ 0, 1 }, false },
        .{ .source, .{ 0, 1, 1, 2 }, &.{ 0, 1 }, true },
        .{ .transistor, .{ 1, 1, 0, 0 }, &.{1}, false },
        .{ .transistor, .{ 3, 1, 0, 0 }, &.{ 0, 1 }, false },
        .{ .source, .{ 1, 0, 1, 3 }, &.{1}, false },
        .{ .resisted_1, .{ 3, 1, 0, 0 }, &.{ 0, 1 }, false },
        .{ .resisted_2, .{ 3, 1, 0, 0 }, &.{ 0, 1 }, false },
        .{ .resisted_3, .{ 3, 1, 0, 0 }, &.{ 0, 1 }, false },
        .{ .resisted_1, .{ 1, 1, 0, 0 }, &.{1}, false },
    }) |case| {
        errdefer std.debug.print("{t} {any}\n", .{ case[0], case[1] });
        var circuit = built: {
            var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 8, .resistors = 2, .capacitors = 2, .batches = 1 });
            errdefer b.deinit();
            const nodes = [4]core.circuit.NodeId{ ground, b.node("x"), b.node("y"), b.node("z") };
            b.resistor(nodes[3], ground, 1e3);
            if (case[3]) b.resistor(nodes[1], nodes[2], 1e3);
            for (nodes[1..3]) |node| b.capacitor(node, ground, 1e-12);
            const kind: device.Kind = if (case[0] == .source) .vccs else .bsim4va;
            const mode: f64 = @floatFromInt(@backingInt(case[0]) -| 1);
            const words = try device.prepare(gpa, kind, if (case[0] == .source) &.{.{ .name = "gain", .value = 1e-6 }} else &.{ .{ .name = "rgatemod", .value = mode }, .{ .name = "rshg", .value = 5 } }, &.{});
            defer gpa.free(words);
            const card = try device.productionCard(&b, kind, words, 1);
            var terminals: [4]core.circuit.NodeId = undefined;
            for (&terminals, case[1]) |*terminal, node| terminal.* = nodes[node];
            try card.instance(&b, &terminals, &.{});
            break :built try b.finish();
        };
        defer circuit.deinit();
        const found = try adrift.of(gpa, &circuit, &pool, .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) }, null);
        defer gpa.free(found);
        try testing.expectEqual(case[2].len, found.len);
        for (case[2], found) |due, node| try testing.expectEqual(due, node.index());
    }
}
