//! Suite: what a run does with models that do what none of `models/` does, in a build that has the four of `tests/models/` alone. Decks with one that calls
//! `$fatal` at a voltage in; the device, its model and the time by name out. Circuits with one that asks which analysis it is in, one that
//! calls an iterate no solution and one that samples in; what each analysis gives, and the refusals by name, out.
//! Cites: docs/DECISIONS.md ML15, ML24; `src/device/assembly/run.zig` (`stopped`, `rejected`); LRM 4.6.1 (table 4-22) and 9.17.1.
//!
//! Contents: tests.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const plan = @import("plan");
const probe = @import("probe");
const run = @import("run");
const frontend = @import("frontend");
const asks = @import("frontend/asked.zig");
const ground = core.circuit.ground;

const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

// ---- private ----

/// A source of `shape`, 1 kohm behind it and one of `kind` at its end, `cards` of them side by side from that source, each on a card of its own.
fn divider(kind: device.Kind, shape: core.circuit.waveform.Shape, cards: []const []const device.Parameter) !core.circuit.Circuit {
    const gpa = testing.allocator;
    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 16, .voltage_sources = 1, .waveform_values = 8, .resistors = 3, .batches = 3 });
    errdefer builder.deinit();
    const in = builder.node("in");
    builder.voltageWaveform(in, ground, shape);
    const names = [_][]const u8{ "a", "b", "c" };
    for (cards, names[0..cards.len]) |parameters, name| {
        const out = builder.node(name);
        builder.resistor(in, out, 1e3);
        const words = try device.prepare(gpa, kind, parameters, &.{});
        defer gpa.free(words);
        const batch = try device.productionCard(&builder, kind, words, 1);
        try batch.instance(&builder, &.{ out, ground }, &.{});
    }
    return builder.finish();
}

/// `queries` of `circuit`, on `workers`.
fn answers(arena: std.mem.Allocator, circuit: *const core.circuit.Circuit, workers: u32, queries: []const core.Query, parameters: run.Parameters) !run.Report {
    var pool: exec.Pool = try .init(testing.allocator, testing.io, workers);
    defer pool.deinit(testing.allocator);
    var ledger: probe.Ledger = try .init(testing.allocator, workers, @intCast(queries.len * run.rows_per_query));
    defer ledger.deinit(testing.allocator);
    return run.run(testing.allocator, arena, testing.io, &pool, &ledger, .{ .circuit = circuit, .queries = queries, .parameters = parameters, .machine = &machine });
}

// ---- tests ----

test "a model that stops a run is named with its device, and the time it stopped behind" {
    // Oracle: by hand. The model takes 1 V. At 2 V no point is found; a ramp of 2 V in 2 ns passes 1 V at the device, 500 ohm
    // with the one beside it behind 1 ohm, at 1.002 ns, and what was solved until then stays.
    // The device beside it, of another card, takes 5 V, and a run that stays under 1 V says nothing. A noise asks for names; without one its nodes say which.
    const cards = "stop\nr1 a b 1\nn2 b 0 calm\nxs b inside\n.subckt inside b\nn1 b 0 m\n.ends\n.model m stops\n.model calm stops most=5\n";
    for ([_]struct { []const u8, ?[]const u8, []const u8 }{
        .{ "v1 a 0 2\n.op\n", "no operating point was found: the model of the device at b 0, stops, calls '$fatal' or has no value at a point on the way", "" },
        .{ "v1 a 0 2 ac 1\n.noise v(b) v1 dec 1 1 10\n", "", "the model of xs.n1, stops, calls '$fatal' or has no value at a point on the way" },
        .{ "v1 a 0 pwl(0 0 2n 2)\n.tran 0.1n 2n\n", "the model of the device at b 0, stops, calls '$fatal' or has no value behind 1.002", "e-9 s" },
        .{ "v1 a 0 pwl(0 0 2n 0.9)\n.tran 0.1n 2n\n", null, "" },
        .{ "v1 a 0 2\n.tran 0.1n 2n\n", "it starts from the circuit at rest, and no operating point was found: the model of the device at b 0, stops,", "" },
    }) |case| {
        errdefer std.debug.print("{s}", .{case[0]});
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        var notes: frontend.Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer for (notes.rows.items) |note| std.debug.print("said: {s}\n", .{note.text});
        _ = try asks.answerBy(arena.allocator(), &notes, 1, try std.mem.concat(arena.allocator(), u8, &.{ cards, case[0] }));
        const wanted = case[1] orelse {
            try testing.expectEqual(0, notes.rows.items.len);
            continue;
        };
        try testing.expectEqual(1, notes.rows.items.len);
        try testing.expect(std.mem.startsWith(u8, notes.rows.items[0].text, wanted));
        try testing.expect(std.mem.find(u8, notes.rows.items[0].text, case[2]) != null);
    }
}

test "a model that asks which analysis it is in is told so at the operating point and behind it" {
    // Oracle: LRM table 4-22. The device conducts 1 mS times the weights of the names that hold (static 1, tran 2, ac 4, noise 8, dc 16, ic 32), so that the node
    // between it and 1 kohm stands at 1 / (1 + told) of the source: 1 / 18 at rest, 1 / 36 where a transient begins (static, tran, ic) and a third from then on; an
    // alternating volt gives a fifth. Its noise is 1e-20 `told` times the volts of the operating point, a tenth under a noise (static, noise).
    // A period is a transient's. All of them share one row of operating points.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try divider(.tells, .{ .constant = 1 }, &.{&.{}});
    defer circuit.deinit();
    const one: @FieldType(@typeInfo(@FieldType(run.Parameters, "ac")).pointer.child, "sweep") = .{ .scale = .linear, .points = 1, .start = 1e3, .stop = 1e3 };
    var queries: [8]core.Query = undefined;
    inline for (.{ "op", "dc", "tran", "ac", "noise", "pss", "pss", "pac" }, &queries, 0..) |name, *query, at| query.* = .{ .analysis = run.tagOf(name), .params = if (at == 6) 1 else 0 };
    const report = try answers(arena.allocator(), &circuit, 1, &queries, .{
        .op = &.{.{}},
        .dc = &.{.{ .swept = .{ .source = .from(0) }, .start = 1, .stop = 2, .step = 1 }},
        .tran = &.{.{ .end = 1e-9, .print_step = 1e-10 }},
        .ac = &.{.{ .drives = &.{.{ .source = .from(0) }}, .sweep = one }},
        .noise = &.{.{ .output = .from(1), .source = .from(0), .sweep = one, .contributions = true }},
        .pss = &.{ .{ .period = 1e-9, .solver = .shooting }, .{ .period = 1e-9, .solver = .harmonic_balance } },
        .pac = &.{.{ .source = .from(0), .sweep = one, .sidebands = 1 }},
    });
    for (report.statuses, queries) |status, query| {
        errdefer std.debug.print("analysis {d}: {any}\n", .{ query.analysis, report.refusals });
        try testing.expectEqual(.complete, status);
    }
    const near = testing.expectApproxEqRel;
    // A row of an operating point is its unknowns; of a sweep and a transient its voltage or its time first.
    try near(1.0 / 18.0, report.results[0].data[1], 1e-9);
    const width = report.results[1].varnames.len;
    for (0..2) |point| try near(@as(f64, @floatFromInt(1 + point)) / 18.0, report.results[1].data[point * width + 2], 1e-9);
    const waves = report.results[2];
    try near(1.0 / 36.0, waves.data[2], 1e-9);
    for (1..waves.npoints) |point| try near(1.0 / 3.0, waves.data[point * waves.varnames.len + 2], 1e-9);
    try near(1.0 / 5.0, report.results[3].data[2 * 2], 1e-9);
    const noise = report.results[4];
    try testing.expect(std.mem.find(u8, noise.varnames[5], "told") != null);
    try near(1e-20 * 8 * 0.1 * 1e6 / 81.0, noise.data[5], 1e-6);
    for (report.results[5..7]) |period| for (0..period.npoints) |point| try near(1.0 / 3.0, period.data[point * period.varnames.len + 2], 1e-9);
}

test "an iterate that its model calls no solution is never an answer, in its own lane alone" {
    // Oracle: by hand. Every device takes 1 V and has half of its source behind 1 kohm: 1.5 V leave 0.75 and 3 V 1.5, where Newton's steps end at once and are
    // none. One that conducts 1 S over 0.9 V passes 1.5 V on its way and ends at 0.9012. What its word is of is one element, so the lane beside has its answer.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const volts = [_]f64{ 1.5, 3, 1.9 };
    for ([_]bool{ false, true }) |passes| for ([_]u32{ 1, 2 }) |workers| {
        const calm: []const device.Parameter = &.{.{ .name = "most", .value = 10 }};
        const strict: []const device.Parameter = if (passes) &.{.{ .name = "knee", .value = 0.9 }} else &.{};
        var circuit = try divider(.rejects, .{ .constant = 1 }, &.{ calm, strict });
        defer circuit.deinit();
        var points: [volts.len]@typeInfo(@FieldType(run.Parameters, "op")).pointer.child = undefined;
        var queries: [volts.len]core.Query = undefined;
        for (&points, &queries, volts, 0..) |*point, *query, at, row| {
            point.* = .{ .source = .from(0), .volts = at };
            query.* = .{ .analysis = run.tagOf("op"), .params = @intCast(row) };
        }
        const report = try answers(arena.allocator(), &circuit, workers, &queries, .{ .op = &points });
        for (volts, report.statuses, report.results) |at, status, result| {
            const refused = at > 2 and !passes;
            try testing.expectEqual(refused, status == .failed);
            if (refused) continue;
            try testing.expectApproxEqRel(at / 2, result.data[1], 1e-9);
            try testing.expectApproxEqRel(if (passes and at > 1.8) (at + 900) / 1002 else at / 2, result.data[2], 1e-6);
        }
    };
}

test "a transient ends where its model calls every point no solution, with what came before" {
    // Oracle: by hand: a ramp of 3 V in 3 ns leaves 1 V at the device at 2 ns.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try divider(.rejects, .{ .pulse = .{ .low = 0, .high = 3, .rise = 3e-9, .fall = 1e-9, .width = 1 } }, &.{&.{}});
    defer circuit.deinit();
    const report = try answers(arena.allocator(), &circuit, 1, &.{.{ .analysis = run.tagOf("tran"), .params = 0 }}, .{ .op = &.{.{}}, .tran = &.{.{ .end = 3e-9, .print_step = 1e-10 }} });
    try testing.expectEqual(.failed, report.statuses[0]);
    const waves = report.results[0];
    const last = waves.data[(waves.npoints - 1) * waves.varnames.len ..];
    try testing.expectApproxEqRel(2e-9, last[0], 1e-3);
    try testing.expect(last[2] <= 1);
}

test "a model that samples is refused by name by frequency and in a period, one that waits in time, and a table of noise is told" {
    // Oracle: VerA's `docs/core.md`: what a filter in z does by frequency nothing in the device says; and the model's text: two sources of noise, a table
    // that this core does not carry yet and one whose file is not there.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var circuit = try divider(.samples, .{ .constant = 1 }, &.{&.{}});
    defer circuit.deinit();
    const one: @FieldType(@typeInfo(@FieldType(run.Parameters, "ac")).pointer.child, "sweep") = .{ .scale = .linear, .points = 1, .start = 1e3, .stop = 1e3 };
    const names = .{ "op", "ac", "noise", "sp", "pz", "pss", "sens", "tran" };
    var queries: [names.len]core.Query = undefined;
    inline for (names, &queries) |name, *query| query.* = .{ .analysis = run.tagOf(name), .params = 0 };
    const report = try answers(arena.allocator(), &circuit, 1, &queries, .{
        .op = &.{.{}},
        .ac = &.{.{ .drives = &.{.{ .source = .from(0) }}, .sweep = one }},
        .noise = &.{.{ .output = .from(1), .source = .from(0), .sweep = one }},
        .sp = &.{.{ .ports = .{ .from(0), .from(0) }, .sweep = one }},
        .pz = &.{.{ .source = .from(0), .output = .from(1) }},
        .pss = &.{.{ .period = 1e-9, .solver = .shooting }},
        .sens = &.{.{ .output = .from(1), .alternating = .{ .source = .from(0), .sweep = one } }},
        .tran = &.{.{ .end = 1e-9, .print_step = 1e-10 }},
    });
    try testing.expectEqual(.complete, report.statuses[0]);
    for (report.refusals[1 .. names.len - 1]) |refusal| try testing.expectEqual(device.Kind.samples, refusal.?.samples);
    try testing.expectEqual(device.Kind.samples, report.refusals[names.len - 1].?.events);
    const left_out = report.omitted_noise[2];
    try testing.expectEqual(2, left_out.len);
    try testing.expectEqualStrings("here", left_out[0].source);
    try testing.expectEqualStrings("nowhere", left_out[1].source);
}
