//! Suite: circuits whose transistors have a card each, as extracted layouts and runs with mismatch have them. The same chain of
//! inverters with every card a batch of its own, and with the cards of one kernel in one batch, whose transistors go
//! through the kernel side by side: the same bytes at every width and worker count.
//! Cites: docs/DECISIONS.md UC2.
//!
//! Contents: tests, and the helpers only they use.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const plan = @import("plan");
const probe = @import("probe");
const run = @import("run");
const sched = @import("sched");
const cards = @import("fixtures/models/circuits.zig").cards;
const model_cards = @import("model_cards");
const NodeId = core.circuit.NodeId;
const Parameter = device.Parameter;

const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// What the two transistors of an inverter are made of.
const Process = struct { kind: device.Kind, n: []const Parameter, p: []const Parameter, threshold: []const u8, volts: f64, length: f64, has_nodes_inside: bool = false };

/// The cards the level's kernel was made on (`build/shapes.zig`, `mos1_oxide`).
const mos1_n = [_]Parameter{ .{ .name = "cgdo", .value = 3e-10 }, .{ .name = "cgso", .value = 3e-10 }, .{ .name = "cj", .value = 0.0009 }, .{ .name = "cjsw", .value = 3e-10 }, .{ .name = "gamma", .value = 0.5 }, .{ .name = "kp", .value = 0.00017 }, .{ .name = "lambda", .value = 0.06 }, .{ .name = "phi", .value = 0.8 }, .{ .name = "tnom", .value = 27 }, .{ .name = "tox", .value = 7.6e-09 }, .{ .name = "type", .value = 1 }, .{ .name = "vto", .value = 0.6 } };
const mos1_p = [_]Parameter{ .{ .name = "cgdo", .value = 3e-10 }, .{ .name = "cgso", .value = 3e-10 }, .{ .name = "cj", .value = 0.0009 }, .{ .name = "cjsw", .value = 3e-10 }, .{ .name = "gamma", .value = 0.5 }, .{ .name = "kp", .value = 5.8e-05 }, .{ .name = "lambda", .value = 0.06 }, .{ .name = "phi", .value = 0.8 }, .{ .name = "tnom", .value = 27 }, .{ .name = "tox", .value = 7.6e-09 }, .{ .name = "type", .value = -1 }, .{ .name = "vto", .value = -0.7 } };
/// What the kit's netlists say beside its cards, and its kernels are made for.
const quiet = [_]Parameter{ .{ .name = "tnoimod", .value = 0 }, .{ .name = "nrd", .value = 0 }, .{ .name = "nrs", .value = 0 } };
const processes = [_]Process{
    .{ .kind = .bsim4va, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters, .threshold = "vth0", .volts = 1, .length = 1e-7 },
    // Limits a point by its card's words and remembers Meyer's charges.
    .{ .kind = .mos1, .n = &mos1_n, .p = &mos1_p, .threshold = "vto", .volts = 5, .length = 1e-6 },
    // Three nodes inside each, which leave the matrix batch by batch.
    .{ .kind = .bsim4va, .n = &(model_cards.sky130_nfet_01v8.parameters[0..].* ++ quiet), .p = &(model_cards.sky130_pfet_01v8.parameters[0..].* ++ quiet), .threshold = "vth0", .volts = 1.8, .length = 1.5e-7, .has_nodes_inside = true },
};

/// An odd count of each, so that vectors have elements left over.
const stages = 27;

/// What a run leaves, or takes from one that left it.
const Beside = struct { keep: ?*run.Kept = null, beside: ?run.Beside = null };

// ---- private ----

/// `stages` inverters behind a pulse, each transistor of its own width and threshold, cards of one kernel `together` or a batch each. `off`: how far every threshold is, relatively.
fn chain(gpa: std.mem.Allocator, process: Process, together: bool, off: f64) !core.circuit.Circuit {
    const ground = core.circuit.ground;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = stages + 2, .name_bytes = 8 * stages, .voltage_sources = 2, .waveform_values = 7, .capacitors = stages, .batches = 2 * stages, .parts = 2 * stages });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    var in = b.node("in");
    b.voltageSource(vdd, ground, process.volts);
    b.voltageWaveform(in, ground, .{ .pulse = .{ .low = 0, .high = process.volts, .delay = 1e-10, .rise = 1e-10, .fall = 1e-10, .width = 5e-9 } });
    var joint: [2]?core.circuit.BatchId = @splat(null);
    for (0..stages) |stage| {
        var name: [8]u8 = undefined;
        const out = b.node(try std.fmt.bufPrint(&name, "o{d}", .{stage}));
        b.capacitor(out, ground, 1e-15 * @as(f64, @floatFromInt(1 + stage % 5)));
        for ([2][]const Parameter{ process.n, process.p }, [2]NodeId{ ground, vdd }, &joint, 0..) |parameters, rail, *shared, polarity| {
            const width = process.length * (4 + 4 * @as(f64, @floatFromInt(polarity)) + 0.1 * @as(f64, @floatFromInt(stage)));
            const threshold = for (parameters) |parameter| {
                if (std.mem.eql(u8, parameter.name, process.threshold)) break parameter.value;
            } else unreachable;
            const card = try device.prepare(gpa, process.kind, parameters, &.{
                .{ .name = "w", .value = width },
                .{ .name = "l", .value = process.length },
                .{ .name = "ad", .value = width * process.length },
                .{ .name = "as", .value = width * process.length },
                .{ .name = "pd", .value = 2 * (width + process.length) },
                .{ .name = "ps", .value = 2 * (width + process.length) },
                .{ .name = process.threshold, .value = threshold * (1 + off + 1e-3 * @as(f64, @floatFromInt(stage))) },
            });
            defer gpa.free(card);
            try testing.expect(device.joins(process.kind, card) != null);
            const own = try device.productionCardAmong(&b, process.kind, card, 1, if (together) .{ .joint = shared, .instance_count = stages } else null);
            try own.instance(&b, &.{ out, in, rail, rail }, &.{});
        }
        in = out;
    }
    return b.finish();
}

/// Every number of a transient and of the operating point ahead of it, on `workers`.
fn answer(arena: std.mem.Allocator, circuit: *const core.circuit.Circuit, workers: u32, pins: plan.Overrides, others: Beside) ![]const u8 {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, &pool, null, .{ .circuit = circuit, .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }}, .parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 8e-9, .print_step = 1e-10 }} }, .machine = &machine, .overrides = pins, .keep = others.keep, .beside = others.beside });
    try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    try testing.expect(report.results[0].npoints > 20);
    return std.mem.sliceAsBytes(report.results[0].data);
}

/// Expects the time and the volts of the first `nodes` of `unknowns` numbers a point, time in front, within a nanovolt.
fn expectClose(one: []const u8, other: []const u8, nodes: usize, unknowns: usize) !void {
    const a: []align(1) const f64 = std.mem.bytesAsSlice(f64, one);
    const b: []align(1) const f64 = std.mem.bytesAsSlice(f64, other);
    try testing.expectEqual(a.len, b.len);
    try testing.expectEqual(0, a.len % (unknowns + 1));
    for (a, b, 0..) |x, y, at| if (at % (unknowns + 1) <= nodes) try testing.expectApproxEqAbs(x, y, 1e-9);
}

// ---- tests ----

test "transistors of a card each give in one batch, side by side, the bytes that batches of one give" {
    // Oracle: every card a batch of its own, on one worker: no transistor shares a vector, a table or a walk with another.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for (processes) |process| {
        errdefer std.debug.print("{t}\n", .{process.kind});
        var apart = try chain(gpa, process, false, 0);
        defer apart.deinit();
        var together = try chain(gpa, process, true, 0);
        defer together.deinit();
        try testing.expectEqual(2 * stages, apart.batches.len);
        try testing.expectEqual(2, together.batches.len);
        // Without replay every transistor is evaluated at every iterate, and no plan reads the cells in another order.
        const by_itself = try answer(arena.allocator(), &apart, 1, .{ .bypass = .none }, .{});
        // Nodes inside are numbered by batch, so there the sums run in another order: the volts of the chain are the same but for rounding, and the scalar width is
        // the oracle of the others.
        const alone = if (!process.has_nodes_inside) by_itself else try answer(arena.allocator(), &together, 1, .{ .bypass = .none, .model_width = .w1 }, .{});
        if (process.has_nodes_inside) try expectClose(by_itself, alone, apart.nodeCount(), apart.unknown_count);
        for ([_]exec.Width{ .w1, .w2, .w4, .w8 }) |width| for ([_]u32{ 1, 3 }) |workers| {
            errdefer std.debug.print("width {t}, {d} workers\n", .{ width, workers });
            try testing.expect(std.mem.eql(u8, alone, try answer(arena.allocator(), &together, workers, .{ .bypass = .none, .model_width = width }, .{})));
        };
        if (process.kind != .bsim4va) continue;
        // With it, those asleep and awake are others at every iterate, and those awake are taken together from anywhere in the batch.
        const replayed = try answer(arena.allocator(), &together, 1, .{ .bypass = .budget, .model_width = .w1 }, .{});
        for ([_]exec.Width{ .w4, .w8 }) |width| for ([_]u32{ 1, 3 }) |workers| {
            errdefer std.debug.print("replayed, width {t}, {d} workers\n", .{ width, workers });
            try testing.expect(std.mem.eql(u8, replayed, try answer(arena.allocator(), &together, workers, .{ .bypass = .budget, .model_width = width }, .{})));
        };
    }
}

test "a run that stands on another's layout has its own cards in every vector" {
    // Oracle: the same circuit in a run that builds all of its own. The layout stood on is of cards whose thresholds are 2% off.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for (processes) |process| {
        errdefer std.debug.print("{t}\n", .{process.kind});
        var first = try chain(gpa, process, true, 0.02);
        defer first.deinit();
        var second = try chain(gpa, process, true, 0);
        defer second.deinit();
        const alone = try answer(arena.allocator(), &second, 1, .{}, .{});
        var kept: run.Kept = .{ .gpa = gpa };
        defer kept.deinit();
        const other = try answer(arena.allocator(), &first, 1, .{}, .{ .keep = &kept });
        try testing.expect(!std.mem.eql(u8, alone, other));
        try testing.expect(kept.serves());
        try testing.expect(std.mem.eql(u8, alone, try answer(arena.allocator(), &second, 1, .{}, .{ .beside = .{ .kept = &kept } })));
    }
}
