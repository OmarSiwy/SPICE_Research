//! Suite: the card path's parts on the host. A group kernel run thread by
//! thread, a queue of them, and the window's kernels against the window's own
//! lanes: the same steps, and every node where the CPU has it.
//! Cites: `research/campaign/card/core/README.md` (the line).
//!
//! Contents: tests only. A group kernel shows `exec` its `name`, `Args`, `Own`, `Shared`, `size`, `phases` and `entry`.

const std = @import("std");
const testing = std.testing;
const advise = @import("advise");
const core = @import("core");
const exec = @import("exec");
const plan = @import("plan");
const probe = @import("probe");
const registry = @import("registry");
const run = @import("run");
const circuits = @import("circuits");
const cards = @import("bench_cards");
const device = @import("device");
const windowed = @import("window");
const tran = @import("analyses").Module(.tran);
const group = exec.group;

/// Drain and source areas: with them the bench's BSIM4 gets the kernel that has an image for a card.
const junctions = [_]device.Parameter{ .{ .name = "ad", .value = 1e-13 }, .{ .name = "as", .value = 1e-13 }, .{ .name = "pd", .value = 1.3e-6 }, .{ .name = "ps", .value = 1.3e-6 } };
/// Inverters behind a pulse train: edges, limits, steps cut by their bounds.
const shape: circuits.CmosChain = .{ .stages = 12, .pulse = true, .n = cards.bsim4_nch.parameters ++ junctions, .p = cards.bsim4_pch.parameters ++ junctions };
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };
/// What the CPU's window is given of a card's plan.
const as_a_card: plan.Overrides = .{ .linear = .held_factor, .bypass = .none, .window = 12 };
const Ran = struct { data: []const f64, steps: registry.analysis.Steps };

/// Sums each run of 16 elements up to its own place, by doubling.
const RunningSum = struct {
    pub const name = "running_sum_of_a_test";
    pub const Args = extern struct { in: exec.device.Global(f32), out: exec.device.Global(f32), most: exec.device.Global(f64), count: u32 };
    pub const Own = struct { sum: f32 };
    pub const Shared = struct { sums: [2][group.size]f32 };
    pub const size = group.size;
    pub const phases = .{ load, step(1, 0), step(2, 1), step(4, 0), step(8, 1), store };
    pub const entry = group.entryOf(@This());

    fn load(args: *const Args, at: group.At, own: *Own, shared: group.Pointer(Shared)) void {
        own.sum = if (at.element() < args.count) args.in[at.element()] else 0;
        shared.sums[0][at.thread] = own.sum;
    }

    fn step(comptime back: u32, comptime side: u1) fn (*const Args, group.At, *Own, group.Pointer(Shared)) void {
        return struct {
            fn phase(_: *const Args, at: group.At, own: *Own, shared: group.Pointer(Shared)) void {
                if (at.thread % 16 >= back) own.sum += shared.sums[side][at.thread - back];
                shared.sums[side ^ 1][at.thread] = own.sum;
            }
        }.phase;
    }

    fn store(args: *const Args, at: group.At, own: *Own, _: group.Pointer(Shared)) void {
        if (at.element() >= args.count) return;
        args.out[at.element()] = own.sum;
        group.raise(&args.most[0], own.sum);
        group.lower(&args.most[1], own.sum);
    }
};

// ---- private ----

/// `params` on `circuit` under `pins`, its waveform in `arena`; from the operating point where `params` says so.
fn ranWith(arena: std.mem.Allocator, circuit: *const core.circuit.Circuit, params: tran.Params, pins: plan.Overrides, workers: u32) !Ran {
    return ranOf(try reported(arena, circuit, params, pins, workers, false));
}

/// The one transient of `report`, which completed.
fn ranOf(report: run.Report) !Ran {
    try testing.expectEqual(null, report.refusals[0]);
    try testing.expectEqual(.complete, report.statuses[0]);
    return .{ .data = report.results[0].data, .steps = report.steps[0] };
}

/// The report of that run, whatever became of it; its equal parts once where `folds`.
fn reported(arena: std.mem.Allocator, circuit: *const core.circuit.Circuit, params: tran.Params, pins: plan.Overrides, workers: u32, folds: bool) !run.Report {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, 2);
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .tran = &.{params} },
        .machine = &machine,
        .overrides = pins,
        .folds = folds,
    });
}

/// Four inverters of the chain's cards, each loaded by what a card has no kernel for: a junction with a node behind its resistance, a PSP103 transistor with
/// a node inside, one of BSIM4 that VerA's own code evaluates, and a current that follows the input, whose partials are constants. The junction is of the kind `junction`.
fn mixed(gpa: std.mem.Allocator, junction: device.Kind, conducts: bool) !core.circuit.Circuit {
    const sizes = [2]f64{ 0.4e-6, 0.8e-6 };
    var words: [6][]f64 = undefined;
    for (words[0..2], sizes, [_][]const device.Parameter{ shape.n, shape.p }) |*own, width, parameters| own.* = try device.prepare(gpa, .bsim4va, parameters, &.{ .{ .name = "w", .value = width }, .{ .name = "l", .value = 0.1e-6 } });
    words[2] = try device.example(gpa, junction);
    words[3] = try device.example(gpa, .psp103_n);
    words[4] = try device.example(gpa, .bsim4va_bench);
    device.withoutKernel(.bsim4va, words[4]);
    words[5] = try device.prepare(gpa, .vccs, &.{.{ .name = "gain", .value = 2e-5 }}, &.{});
    defer for (words) |own| gpa.free(own);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 6, .name_bytes = 12, .voltage_sources = 2, .waveform_values = 7, .capacitors = 4, .batches = 6 });
    errdefer b.deinit();
    const ground = core.circuit.ground;
    const vdd = b.node("vd");
    const in = b.node("in");
    b.voltageSource(vdd, ground, circuits.supply_volts);
    b.voltageWaveform(in, ground, .{ .pulse = .{ .low = 0, .high = circuits.supply_volts, .delay = 0.1e-9, .rise = 50e-12, .fall = 50e-12, .width = 0.45e-9, .period = 1e-9 } });
    const down = try device.productionCard(&b, .bsim4va, words[0], 4);
    const up = try device.productionCard(&b, .bsim4va, words[1], 4);
    var out: [4]core.circuit.NodeId = undefined;
    var gate = in;
    for (&out, [_][]const u8{ "o0", "o1", "o2", "o3" }) |*node, name| {
        node.* = b.node(name);
        try down.instance(&b, &.{ node.*, gate, ground, ground }, &.{});
        try up.instance(&b, &.{ node.*, gate, vdd, vdd }, &.{});
        b.capacitor(node.*, ground, 1e-15);
        gate = node.*;
    }
    try (try device.productionCard(&b, .diode, words[2], 1)).instance(&b, &if (conducts) [2]core.circuit.NodeId{ out[0], ground } else [2]core.circuit.NodeId{ ground, out[0] }, &.{});
    try (try device.productionCard(&b, .psp103, words[3], 1)).instance(&b, &.{ out[1], out[0], ground, ground }, &.{});
    try (try device.productionCard(&b, .bsim4va, words[4], 1)).instance(&b, &.{ out[2], out[1], ground, ground }, &.{});
    try (try device.productionCard(&b, .vccs, words[5], 1)).instance(&b, &.{ out[3], ground, in, ground }, &.{});
    return b.finish();
}

/// The chain from its operating point, or from voltages given: every node at rest at zero but the supply.
fn paramsOf(given: ?[]const f64) tran.Params {
    var params: tran.Params = .{ .end = 1.2e-9, .print_step = 20e-12 };
    if (given) |start| params.start = .{ .initial = start };
    return params;
}

/// Two inverters, and a capacitor to the first's output from a source of its own.
fn struckBy(gpa: std.mem.Allocator, pulse: anytype) !core.circuit.Circuit {
    const ground = core.circuit.ground;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 5, .name_bytes = 32, .voltage_sources = 3, .waveform_values = 14, .resistors = 0, .capacitors = 1, .batches = 2 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    const input = b.node("in");
    const strikes = b.node("strikes");
    b.voltageSource(vdd, ground, 1.2);
    b.voltageWaveform(input, ground, .{ .pulse = .{ .low = 0, .high = 1.2, .delay = 0.1e-9, .rise = 50e-12, .fall = 50e-12, .width = 0.45e-9, .period = 1e-9 } });
    b.voltageWaveform(strikes, ground, .{ .pulse = .{ .low = pulse.low, .high = pulse.high, .delay = pulse.delay, .rise = pulse.rise, .fall = pulse.fall, .width = pulse.width, .period = pulse.period } });
    const outputs = [2]core.circuit.NodeId{ b.node("a"), b.node("b") };
    b.capacitor(strikes, outputs[0], 1e-15);
    for ([_][]const device.Parameter{ shape.n, shape.p }, [_]f64{ 0.4e-6, 0.8e-6 }, [_]core.circuit.NodeId{ ground, vdd }) |parameters, width, rail| {
        const words = try device.prepare(gpa, .bsim4va, parameters, &.{ .{ .name = "w", .value = width }, .{ .name = "l", .value = 0.1e-6 } });
        defer gpa.free(words);
        const both = try device.productionCard(&b, .bsim4va, words, 2);
        for ([_]core.circuit.NodeId{ input, outputs[0] }, outputs) |gate, drain| both.instance(&b, &.{ drain, gate, rail, rail }, &.{}) catch unreachable;
    }
    return b.finish();
}

/// Two inverters, and beside them a diode that clamps a pulse 200 V above `volts`, behind 1 kOhm and with 1 fF at its node, to those. Its node is the last.
fn clampedBeside(gpa: std.mem.Allocator, volts: f64, saturation: f64, emission: f64) !core.circuit.Circuit {
    const ground = core.circuit.ground;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 7, .name_bytes = 16, .voltage_sources = 4, .waveform_values = 14, .resistors = 1, .capacitors = 1, .batches = 3 });
    errdefer b.deinit();
    const vdd, const input, const high, const rail = .{ b.node("vdd"), b.node("in"), b.node("h"), b.node("r") };
    const outputs = [2]core.circuit.NodeId{ b.node("a"), b.node("b") };
    const node = b.node("y");
    b.voltageSource(vdd, ground, 1.2);
    b.voltageWaveform(input, ground, .{ .pulse = .{ .low = 0, .high = 1.2, .delay = 0.1e-9, .rise = 50e-12, .fall = 50e-12, .width = 0.45e-9, .period = 1e-9 } });
    b.voltageWaveform(high, ground, .{ .pulse = .{ .low = 0, .high = 200 + volts, .delay = 0.1e-9, .rise = 50e-12, .fall = 50e-12, .width = 1, .period = 2 } });
    b.voltageSource(rail, ground, volts);
    b.resistor(high, node, 1e3);
    b.capacitor(node, ground, 1e-15);
    for ([_][]const device.Parameter{ shape.n, shape.p }, [_]f64{ 0.4e-6, 0.8e-6 }, [_]core.circuit.NodeId{ ground, vdd }) |parameters, width, bulk| {
        const words = try device.prepare(gpa, .bsim4va, parameters, &.{ .{ .name = "w", .value = width }, .{ .name = "l", .value = 0.1e-6 } });
        defer gpa.free(words);
        const both = try device.productionCard(&b, .bsim4va, words, 2);
        for ([_]core.circuit.NodeId{ input, outputs[0] }, outputs) |gate, drain| both.instance(&b, &.{ drain, gate, bulk, bulk }, &.{}) catch unreachable;
    }
    const words = try device.prepare(gpa, .diode, &.{ .{ .name = "is", .value = saturation }, .{ .name = "n", .value = emission } }, &.{});
    defer gpa.free(words);
    try (try device.productionCard(&b, .diode, words, 1)).instance(&b, &.{ node, rail }, &.{});
    return b.finish();
}

/// A run that no strike of 1e200 V lets end has the points of `want` before it, or none and its cause.
fn expectStruck(want: []const f64, report: run.Report, row: usize) !void {
    try testing.expect(report.statuses[0] != .complete);
    const got = report.results[0].data;
    if (got.len == 0) return try testing.expect(report.refusals[0] != null);
    for (want, got[0..want.len], 0..) |a, b, at| {
        if (at % row == 0) try testing.expectApproxEqRel(a, b, 1e-9) else try testing.expectApproxEqAbs(a, b, 1e-5 * @max(@abs(a), 1));
    }
}

test "the host's groups run every phase of every thread before the next" {
    // Oracle: running sums of 1, 2, 3, ... by Gauss: the k-th of each sixteen from `s` on is
    // k s + k (k - 1) / 2, exact in f32 here; their largest and smallest by the same formula.
    var in: [600]f32 = undefined;
    for (&in, 1..) |*value, k| value.* = @floatFromInt(k);
    var out: [600]f32 = @splat(-1);
    var most: [2]f64 = .{ 0, std.math.inf(f64) };
    group.run(RunningSum, 3, .{ .in = &in, .out = &out, .most = &most, .count = 600 });
    for (out, 0..) |got, i| {
        const first: f32 = @floatFromInt(i / 16 * 16 + 1);
        const k: f32 = @floatFromInt(i % 16 + 1);
        try testing.expectEqual(k * first + k * (k - 1) / 2, got);
    }
    // The last whole sixteen starts at 577: 16 * 577 + 120. The first value is 1.
    try testing.expectEqual([2]f64{ 9352, 1 }, most);
}

test "a maximum and a minimum take a value from any thread" {
    // Oracle: the definitions; a NaN is the most there is, and the least.
    var most: f64 = 0;
    var least: f64 = std.math.inf(f64);
    for ([_]f64{ 1, 3, 2 }) |value| group.raise(&most, value);
    for ([_]f64{ 5, 3, 4 }) |value| group.lower(&least, value);
    try testing.expectEqual(@as(f64, 3), most);
    try testing.expectEqual(@as(f64, 3), least);
    group.raise(&most, std.math.nan(f64));
    group.lower(&least, std.math.nan(f64));
    try testing.expectEqual(std.math.inf(f64), most);
    try testing.expectEqual(@as(f64, 0), least);
}

test "a queue on the host copies and runs what it is asked, in order" {
    // Oracle: by hand. One doubled by each of two launches is four.
    const Twice = struct {
        pub const name = "twice_of_a_test";
        pub const Args = extern struct { x: [*]f64, count: u32 };
        pub const Own = void;
        pub const Shared = void;
        pub const size = group.size;
        pub const phases = .{step};
        fn step(args: *const Args, place: group.At, _: *void, _: group.Pointer(void)) void {
            if (place.element() < args.count) args.x[place.element()] = 2 * args.x[place.element()];
        }
    };
    const Host = exec.Queue(.cpu, &.{Twice});
    var queue: Host = undefined;
    try queue.init(testing.allocator, 0);
    defer queue.deinit();
    const x = try queue.column(f64, 300);
    const near = try queue.staging(f64, 300);
    try testing.expectEqual(@as(f64, 0), x[299]);
    @memset(near, 1);
    try queue.upload(f64, x, near);
    var record: Host.Record = .{};
    const context: struct { *Host, [*]f64 } = .{ &queue, x };
    for (0..2) |_| try queue.replay(&record, context, struct {
        fn body(given: @TypeOf(context)) exec.Error!void {
            try given[0].launch(Twice, 2, .{ .x = given[1], .count = 300 });
        }
    }.body);
    try queue.download(f64, near, x);
    try queue.wait();
    queue.forget(&record);
    for (near) |value| try testing.expectEqual(@as(f64, 4), value);
}

test "a card's rounds take the steps of the host's window, and every unknown stands where it has it" {
    // Oracle: the host's own window of the same width, whose every step passes ngspice's test (`tests/window.zig`):
    // the same steps, their times but for the rounding of the bounds they come from, its values within a hundredth of reltol. From an operating point, and from
    // given voltages, whose first step must balance its currents; on ngspice's grid and on ours. The bytes are the same on one worker and on three.
    if (comptime !@import("fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    var circuit = try circuits.cmosChain(testing.allocator, .bsim4va, shape);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    const start = try memory.alloc(f64, circuit.unknown_count);
    @memset(start, 0);
    var moves: u32 = 0;
    for ([_]@FieldType(tran.Params, "grid"){ .ngspice, .own }) |grid| for ([_]?[]const f64{ null, start }) |given| {
        var params = paramsOf(given);
        params.grid = grid;
        params.print_step = 40e-12; // long enough that steps move
        const want = try ranWith(memory, &circuit, params, as_a_card, 1);
        windowed.card_on_host = std.math.maxInt(u32);
        defer windowed.card_on_host = null;
        const got = try ranWith(memory, &circuit, params, as_a_card, 1);
        try testing.expect(want.steps.accepted > 50);
        moves += got.steps.moves;
        try testing.expectEqual(want.steps.accepted, got.steps.accepted);
        try testing.expectEqual(want.steps.rejected, got.steps.rejected);
        try testing.expect(got.steps.rounds < want.steps.rounds * 5 / 4);
        const row = circuit.unknown_count + 1;
        for (want.data, got.data, 0..) |a, b, at| {
            if (at % row == 0) try testing.expectApproxEqRel(a, b, 1e-9) else try testing.expectApproxEqAbs(a, b, 1e-5 * @max(@abs(a), 1));
        }
        const wide = try ranWith(memory, &circuit, params, as_a_card, 3);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(got.data), std.mem.sliceAsBytes(wide.data));
    };
    // Some step was moved in time while under iteration.
    try testing.expect(moves > 0);
}

test "beside a card the host evaluates what has no image, and the steps stay the loop's" {
    // Oracle: the host's loop, one step at a time, for its own window of twelve and for the card's: the same steps, and every unknown within a hundredth of reltol; and that window for the card's, which
    // stands no node further from it than Newton's own tolerance, `reltol |x| + vntol`, and no source's current further than twice its own, for each of two runs may end one from the answer; from an operating point, and from given voltages, whose first steps are as long as the charges' third differences let them be: their times to a millionth. There the diode blocks, for time; here it conducts: a step that
    // began on guesses of its volts and fails at the front was cut where the loop had ten iterations from the published points for it (90 steps for 83 on the host), and on a card its conductance
    // far ahead, 1e23 siemens, ended solves that had solved nothing.
    if (comptime !@import("fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    const accuracy: core.Accuracy = .{};
    for ([_]bool{ true, false }) |conducts| {
        var circuit = try mixed(testing.allocator, .diode_plain, conducts);
        defer circuit.deinit();
        var without: usize = 0;
        for (circuit.batches) |batch| without += @intFromBool(!windowed.card.hasImage(device.kindOf(batch)));
        try testing.expectEqual(4, without);
        const start = try memory.alloc(f64, circuit.unknown_count);
        @memset(start, 0);
        var params = paramsOf(if (conducts) null else start);
        if (conducts) params.end = 0.8e-9;
        const branches = circuit.nodeCount() + 1;
        params.published = .updated;
        const want = try ranWith(memory, &circuit, params, .{ .window = 1, .bypass = .none }, 1);
        try testing.expect(want.steps.accepted > 30);
        const on_host = try ranWith(memory, &circuit, params, as_a_card, 1);
        windowed.card_on_host = std.math.maxInt(u32);
        defer windowed.card_on_host = null;
        const got = try ranWith(memory, &circuit, params, as_a_card, 1);
        for ([_]Ran{ on_host, got }) |wide| {
            try testing.expectEqual(want.steps.accepted, wide.steps.accepted);
            try testing.expectEqual(want.steps.rejected, wide.steps.rejected);
        }
        const row = circuit.unknown_count + 1;
        for (want.data, on_host.data, got.data, 0..) |alone, a, b, at| {
            const unknown = at % row;
            for ([_]f64{ a, b }) |wide| if (unknown == 0) try testing.expectApproxEqRel(alone, wide, 1e-6) else try testing.expectApproxEqAbs(alone, wide, 1e-5 * @max(@abs(alone), 1));
            const tolerance = accuracy.reltol * @max(@abs(a), @abs(b));
            const is_current = unknown >= branches and unknown < branches + circuit.voltage_sources.volts.len;
            if (unknown > 0) try testing.expectApproxEqAbs(a, b, if (is_current) 2 * (tolerance + accuracy.abstol) else tolerance + accuracy.vntol);
        }
        if (!conducts) {
            const many = try ranWith(memory, &circuit, params, as_a_card, 3);
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(got.data), std.mem.sliceAsBytes(many.data));
        }
        if (!exec.capability(.cuda).available()) continue;
        const there = try ranWith(memory, &circuit, params, .{ .linear = .held_factor, .evaluate = .cuda }, 1);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(got.data), std.mem.sliceAsBytes(there.data));
    }
}

test "a junction given far forward starts without the charge of its current, in the loop and in a window; a card leaves it to the processor" {
    // Oracle: by hand. A rectifier of 5 us given 2.4 V would hold the coulombs of a million amperes, and with them the node there. Without them it has what its 25 pF hold on a line, 60 pC,
    // and some twice that of the same line over its current's foot; and conducting it stands where so much is its current's: 1.8 Vt ln(q / (5 us 7 nA)), 0.35 to 0.41 V. The inverter beside it brings 2 pC in the whole run.
    if (comptime !@import("fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    var circuit = try mixed(testing.allocator, .diode_stored, true);
    defer circuit.deinit();
    const start = try memory.alloc(f64, circuit.unknown_count);
    @memset(start, 0);
    const held = 2;
    start[held] = 2.4;
    const row = circuit.unknown_count + 1;
    for ([_]plan.Overrides{ .{ .window = 1, .bypass = .none }, as_a_card, as_a_card }, 0..) |pins, way| {
        errdefer std.debug.print("way {d}\n", .{way});
        windowed.card_on_host = if (way == 2) std.math.maxInt(u32) else null;
        defer windowed.card_on_host = null;
        var params = paramsOf(start);
        params.charged = true;
        const report = try reported(memory, &circuit, params, pins, 1, false);
        // A card's kernels find the charges of its start, and would have that of the current.
        if (way == 2) {
            try testing.expectEqual(error.Inseparable, report.refusals[0].?.card.fault.?);
            continue;
        }
        try testing.expectEqual(.complete, report.statuses[0]);
        const data = report.results[0].data;
        for (1..data.len / row) |point| {
            const volts = data[point * row + 1 + held];
            errdefer std.debug.print("{d} V at {e}\n", .{ volts, data[point * row] });
            // The node's own femtofarad goes into the junction through 0.04 ohm.
            if (data[point * row] > 1e-14) try testing.expectApproxEqAbs(0.38, volts, 0.03);
        }
    }
}

test "a junction beside a hundred volts, or a sharp one beside five, is not let pass on its way, in the loop, in a window or on a card" {
    // Oracle: the diode's law with the resistor's, once the pulse is flat, by bisection; and all take the loop's steps. Newton's test allows 100 V a tenth of a volt, four times what a junction comes down in an
    // iteration: a window of twelve had it 0.8 V off, and complete, and a card 49 mV. A row may miss a thirtieth of the 0.4 A that meet there, 3.3 mV by that law where it is a card's, and 1.7 mV here; and of a junction
    // with an emission coefficient of 0.05, which comes down by 1.3 mV an iteration where 5 V are allowed 5, a twentieth of that.
    if (comptime !@import("fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    const saturation = 1e-14;
    for ([_][2]f64{ .{ 100, 1 }, .{ 5, 0.05 } }) |clamp| {
        const rail, const emission = clamp;
        errdefer std.debug.print("{d} V, n={d}\n", .{ rail, emission });
        var circuit = try clampedBeside(testing.allocator, rail, saturation, emission);
        defer circuit.deinit();
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const memory = arena.allocator();
        var low: f64 = 0;
        var high: f64 = 1;
        for (0..60) |_| {
            const middle = (low + high) / 2;
            if (saturation * (@exp(middle / emission * 1.602176634e-19 / (1.380649e-23 * 300.15)) - 1) > (200 - middle) / 1e3) high = middle else low = middle;
        }
        const row = circuit.unknown_count + 1;
        var params = paramsOf(null);
        params.end = 0.25e-9;
        params.published = .updated;
        const pins = [_]plan.Overrides{ .{ .window = 1, .bypass = .none }, as_a_card, as_a_card, .{ .linear = .held_factor, .evaluate = .cuda } };
        var steps: u32 = 0;
        for (pins, 0..) |pinned, way| {
            if (way == 3 and !exec.capability(.cuda).available()) continue;
            windowed.card_on_host = if (way == 2) std.math.maxInt(u32) else null;
            defer windowed.card_on_host = null;
            const got = try ranWith(memory, &circuit, params, pinned, 1);
            if (way == 0) steps = got.steps.accepted;
            if (emission == 1) try testing.expectEqual(steps, got.steps.accepted);
            var flat: u32 = 0;
            for (0..got.data.len / row) |at| {
                const values = got.data[at * row ..][0..row];
                if (values[0] < 0.16e-9) continue;
                flat += 1;
                errdefer std.debug.print("way {d}, {e} s: {d} for {d}\n", .{ way, values[0], values[7] - rail, low });
                try testing.expectApproxEqAbs(rail + low, values[7], 3.3e-3 * emission);
            }
            try testing.expect(flat > 5);
        }
    }
}

test "what keeps a circuit off a card is named" {
    // Oracle: by hand: a flip-flop remembers its last edge; a chain of transistors that no card has a kernel for; a run that watches a node.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const pins: plan.Overrides = .{ .linear = .held_factor, .evaluate = .cuda };
    const behind = shape.n ++ [_]device.Parameter{ .{ .name = "rdsmod", .value = 1 }, .{ .name = "rsh", .value = 5 }, .{ .name = "nrd", .value = 1 }, .{ .name = "nrs", .value = 1 } };
    const cases = [_]struct { shape: circuits.CmosChain, crossing: bool = false, bar: windowed.card.Bar }{
        .{ .shape = .{ .stages = 12, .row = 12, .dividers = 1, .n = shape.n, .p = shape.p }, .bar = .{ .state = .toggle } },
        .{ .shape = .{ .stages = 12, .n = behind, .p = shape.p ++ behind[shape.n.len..] }, .bar = .transistor },
        .{ .shape = shape, .crossing = true, .bar = .transient },
    };
    for (cases) |case| {
        var circuit = try circuits.cmosChain(testing.allocator, .bsim4va, case.shape);
        defer circuit.deinit();
        var params = paramsOf(null);
        if (case.crossing) params.crossings = &.{.{ .node = .from(2), .threshold = 0.6 }};
        const report = try reported(arena.allocator(), &circuit, params, pins, 1, false);
        try testing.expectEqual(run.Refusal{ .off_card = case.bar }, report.refusals[0].?);
    }
}

test "a card runs a circuit with equal parts once, and tells it whole" {
    // Oracle: every element of it, on the host's window and on the card's rounds: the same steps, whose bounds weigh a charge as one device's, and no unknown further off than Newton's own
    // tolerance, `reltol |x|` and `vntol` or `abstol`. Nine rows of three inverters behind wires; the first has no wire before its first gate, so two kinds of row are left: how many elements, by hand.
    if (comptime !@import("fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    var circuit = try circuits.cmosChain(testing.allocator, .bsim4va, .{ .stages = 27, .row = 3, .segments = 2, .pulse = true, .n = shape.n, .p = shape.p });
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    const accuracy: core.Accuracy = .{};
    const on_host = try ranWith(memory, &circuit, paramsOf(null), as_a_card, 1);
    windowed.card_on_host = std.math.maxInt(u32);
    defer windowed.card_on_host = null;
    const on_card = try ranWith(memory, &circuit, paramsOf(null), as_a_card, 1);
    const report = try reported(memory, &circuit, paramsOf(null), as_a_card, 1, true);
    // The sources; six transistors a kind of row; two resistors and two capacitors a wire, two wires in the first row and three in the others.
    try testing.expectEqual(run.Sizes{ .whole = 2 + 54 + 4 * 26, .small = 2 + 12 + 4 * 5 }, report.folded.?);
    const got = try ranOf(report);
    const row = circuit.unknown_count + 1;
    for ([_]Ran{ on_host, on_card }) |want| {
        try testing.expectEqual(want.steps.accepted, got.steps.accepted);
        try testing.expectEqual(want.steps.rejected, got.steps.rejected);
        for (want.data, got.data, 0..) |a, b, at| {
            const unknown = at % row;
            const absolute = if (unknown > circuit.nodeCount()) accuracy.abstol else accuracy.vntol;
            if (unknown == 0) try testing.expectApproxEqRel(a, b, 1e-9) else try testing.expectApproxEqAbs(a, b, accuracy.reltol * @max(@abs(a), @abs(b)) + absolute);
        }
    }
    // Where the card stops it is asked once: a report of the whole circuit would be of a second attempt.
    windowed.card_on_host = 5;
    const stopped = try reported(memory, &circuit, paramsOf(null), as_a_card, 1, true);
    try testing.expect(stopped.refusals[0].? == .card and stopped.folded != null);
    if (!exec.capability(.cuda).available()) return;
    const there = try ranOf(try reported(memory, &circuit, paramsOf(null), .{ .linear = .held_factor, .evaluate = .cuda }, 1, true));
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(got.data), std.mem.sliceAsBytes(there.data));
}

test "a card has the bytes of its kernels on the host" {
    // Oracle: the host's run of the same rounds, bitwise. Where no CUDA device opens the pin is refused by its cause.
    if (comptime !@import("fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    var circuit = try circuits.cmosChain(testing.allocator, .bsim4va, shape);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    const on_card: plan.Overrides = .{ .linear = .held_factor, .evaluate = .cuda };
    if (!exec.capability(.cuda).available()) return testing.expectError(error.TestExpectedEqual, ranWith(memory, &circuit, paramsOf(null), on_card, 1));
    const got = try ranWith(memory, &circuit, paramsOf(null), on_card, 1);
    windowed.card_on_host = std.math.maxInt(u32);
    defer windowed.card_on_host = null;
    const want = try ranWith(memory, &circuit, paramsOf(null), as_a_card, 1);
    try testing.expectEqual(want.steps, got.steps);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(want.data), std.mem.sliceAsBytes(got.data));
}

test "a card's solve that does not end is made again over fewer steps, and the shelf of its inverses begins again when it is full" {
    // Oracle: the host's loop: its steps, and every unknown within a hundredth of reltol. A solve of five directions does not find twelve steps of this chain: taken as it was it cost eight steps more and two rejected (a PLL of 1,073
    // transistors did so with all forty). A rise of 1e-21 s has steps of over sixteen lengths behind it, a factor of four apart, and there is room for sixteen inverses: the run ended there.
    if (comptime !@import("fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    for ([_]bool{ true, false }) |few| {
        var circuit = if (few) try circuits.cmosChain(testing.allocator, .bsim4va, shape) else try struckBy(testing.allocator, .{ .low = 0, .high = 1.2, .delay = 0.1e-9, .rise = 1e-21, .fall = 50e-12, .width = 1, .period = 2 });
        defer circuit.deinit();
        var params = paramsOf(null);
        params.published = .updated;
        const want = try ranWith(memory, &circuit, params, .{ .window = 1, .bypass = .none }, 1);
        windowed.card_on_host = std.math.maxInt(u32);
        defer windowed.card_on_host = null;
        if (few) windowed.card_directions = 5;
        defer windowed.card_directions = null;
        const got = try ranWith(memory, &circuit, params, as_a_card, 1);
        try testing.expectEqual(want.steps.accepted, got.steps.accepted);
        try testing.expectEqual(want.steps.rejected, got.steps.rejected);
        for (want.data, got.data, 0..) |a, b, at| {
            if (at % (circuit.unknown_count + 1) == 0) try testing.expectApproxEqRel(a, b, 1e-6) else try testing.expectApproxEqAbs(a, b, 1e-5 * @max(@abs(a), 1));
        }
    }
}

test "a card that cannot run it, or stops, refuses by its cause and publishes nothing" {
    // Oracle: the caller's own limits. 100,000 bytes hold the first tables of this chain and not its planes; five rounds are not its end;
    // no card has 2^50 bytes. The host's rounds stand in for a card's. Every end has its sentence: when, why, and what to do.
    if (comptime !@import("fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    var circuit = try circuits.cmosChain(testing.allocator, .bsim4va, shape);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    windowed.card_on_host = 5;
    defer windowed.card_on_host = null;
    for ([_]u64{ 100_000, std.math.maxInt(u64) }) |room| {
        exec.host_room.* = room;
        defer exec.host_room.* = std.math.maxInt(u64);
        const report = try reported(arena.allocator(), &circuit, paramsOf(null), as_a_card, 1, false);
        const lacked = report.refusals[0].?.card;
        if (room == 100_000) {
            try testing.expectEqual(room, lacked.free);
            try testing.expect(lacked.asked > room);
            try testing.expectEqual(error.OutOfMemory, lacked.fault.?);
        } else {
            try testing.expectEqual(error.Stopped, lacked.fault.?);
            try testing.expect(lacked.at > 0 and lacked.at < 1.2e-9);
        }
        const said = try std.fmt.allocPrint(arena.allocator(), "{f}", .{lacked});
        for (if (room == 100_000) [3][]const u8{ "did not begin", "0 were free", "evaluate=cpu" } else [3][]const u8{ "stopped at ", "it was told to", "evaluate=cpu" }) |part| {
            errdefer std.debug.print("{s}\n", .{said});
            try testing.expect(std.mem.find(u8, said, part) != null);
        }
        try testing.expectEqual(.failed, report.statuses[0]);
        try testing.expectEqual(0, report.results[0].npoints);
    }
    if (!exec.capability(.cuda).available()) return;
    var queue: exec.Queue(.cuda, &.{}) = undefined;
    try queue.init(testing.allocator, 0);
    defer queue.deinit();
    _ = try queue.column(u8, 4096);
    if (queue.column(u8, 1 << 50)) |_| return error.TestUnexpectedResult else |_| {}
    try testing.expectEqual((1 << 50) + 4096, queue.lacked.asked);
    try testing.expect(queue.lacked.free > 4096 and queue.lacked.free < 1 << 50);
}

test "a card that a program chose gives way to the host where it has no room, or stops" {
    // Oracle: the run that never heard of a card, bit for bit. The limits are those of the test above, where the same card is asked for by name and refuses.
    if (comptime !@import("fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    var circuit = try circuits.cmosChain(testing.allocator, .bsim4va, shape);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const want = try reported(arena.allocator(), &circuit, paramsOf(null), .{}, 1, false);
    var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
    defer pool.deinit(testing.allocator);
    windowed.card_on_host = 5;
    defer windowed.card_on_host = null;
    for ([_]u64{ 100_000, std.math.maxInt(u64) }) |room| {
        exec.host_room.* = room;
        defer exec.host_room.* = std.math.maxInt(u64);
        const report = try run.run(testing.allocator, arena.allocator(), testing.io, &pool, null, .{
            .circuit = &circuit,
            .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
            .parameters = .{ .op = &.{.{}}, .tran = &.{paramsOf(null)} },
            .machine = &machine,
            .overrides = as_a_card,
            .otherwise = .{},
            .folds = false,
        });
        try testing.expectEqual(room == 100_000, report.gave_way.?.card.asked > room);
        try testing.expectEqual(null, report.refusals[0]);
        try testing.expectEqual(.complete, report.statuses[0]);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(want.results[0].data), std.mem.sliceAsBytes(report.results[0].data));
    }
}

test "a chosen card whose steps are more work than told gives way by count, and one that is worth it has the bytes of one nobody asks" {
    // Oracle: the host's run bit for bit, and the card's without a question. At a second a round the first look, at sixteen, ends it; at nothing none does.
    if (comptime !@import("fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    var circuit = try circuits.cmosChain(testing.allocator, .bsim4va, shape);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
    defer pool.deinit(testing.allocator);
    const host = try reported(arena.allocator(), &circuit, paramsOf(null), .{}, 1, false);
    windowed.card_on_host = std.math.maxInt(u32);
    defer windowed.card_on_host = null;
    const card = try reported(arena.allocator(), &circuit, paramsOf(null), as_a_card, 1, false);
    try testing.expect(card.steps[0].rounds > exec.Worth.first_look);
    for ([_]f64{ 1e9, 0 }, [_]run.Report{ host, card }) |price, want| {
        const report = try run.run(testing.allocator, arena.allocator(), testing.io, &pool, null, .{
            .circuit = &circuit,
            .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
            .parameters = .{ .op = &.{.{}}, .tran = &.{paramsOf(null)} },
            .machine = &machine,
            .overrides = as_a_card,
            .otherwise = .{},
            .worth = .{ .round = price, .direction = 0, .iteration = 1, .step = 1 },
            .folds = false,
        });
        try testing.expectEqual(price > 0, report.gave_way != null);
        if (report.gave_way) |why| try testing.expect(why.card.fault.? == error.Dearer and why.card.at > 0);
        try testing.expectEqual(.complete, report.statuses[0]);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(want.results[0].data), std.mem.sliceAsBytes(report.results[0].data));
    }
}

test "a pinned card is the way a front end is told to run, its window with it" {
    // Oracle: the pin is the caller's own choice, so what it brings is picked. Where no card opens the refusal names it.
    if (comptime !@import("fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    const gpa = testing.allocator;
    var circuit = try circuits.cmosChain(gpa, .bsim4va, shape);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const known: advise.Known = .{ .calibration = &advise.borrowed, .hardware = .{ .cpu = "fixture", .cores = 2 } };
    const answer = try advise.ask(gpa, arena.allocator(), testing.io, .{
        .circuit = &circuit,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .tran = &.{paramsOf(null)} },
        .machine = &machine,
        .overrides = .{ .linear = .held_factor, .evaluate = .cuda },
    }, known);
    if (!exec.capability(.cuda).available()) {
        return testing.expectEqual(run.Refusal{ .pin = .{ .field = .evaluate, .cause = error.PinUnavailable } }, answer.refusal.?);
    }
    const pick = answer.pick().?;
    try testing.expectEqual(exec.Backend.cuda, pick.pins.evaluate.?);
    try testing.expectEqual(12, pick.queries[0].plan.where.window);
    // Nobody has timed a card, so no time is told.
    try testing.expect(pick.unpriced().contains(.evaluate));
}

test "a step that is no number takes none of those before it along" {
    // Oracle: the loop of one step at a time, which knows nothing of the strike before it comes. A source steps to 1e200 V, and from the round on in which the window first reaches it
    // its far steps are no numbers. They made every step of the card's window none, the solve ended before it began, and steps were published by an update of zero: 1.9 V off, and complete.
    if (comptime !@import("fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    var circuit = try struckBy(testing.allocator, .{ .low = 0, .high = 1e200, .delay = 0.8e-9, .rise = 50e-12, .fall = 50e-12, .width = 1, .period = 2 });
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    var params = paramsOf(null);
    params.published = .updated;
    const row = circuit.unknown_count + 1;
    const want = (try reported(memory, &circuit, params, .{ .window = 1, .bypass = .none }, 1, false)).results[0].data;
    const points = for (0..want.len / row) |point| {
        if (want[point * row] > 0.8e-9) break point;
    } else want.len / row;
    try testing.expect(points > 50);
    for ([_]bool{ false, true }) |on_card| {
        windowed.card_on_host = if (on_card) std.math.maxInt(u32) else null;
        defer windowed.card_on_host = null;
        try expectStruck(want[0 .. points * row], try reported(memory, &circuit, params, as_a_card, 1, false), row);
    }
    if (exec.capability(.cuda).available()) try expectStruck(want[0 .. points * row], try reported(memory, &circuit, params, .{ .linear = .held_factor, .evaluate = .cuda }, 1, false), row);
}
