//! Suite: what a front end calls before it runs a circuit (`advise`), on
//! circuits built through the public builder: the plan it foretells is the
//! plan a run follows, the rounds a run took lie on its least, the record
//! of a run teaches the next answer, and an unmeasured or unbuilt way is
//! never picked. Prices come from a machine file written here, never from
//! this host's clock, so nothing depends on how busy it is.
//! Cites: docs/DECISIONS.md FC1 to FC9.

const std = @import("std");
const testing = std.testing;
const advise = @import("advise");
const bench_cards = @import("bench_cards");
const circuits = @import("circuits");
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const forecast = @import("forecast");
const plan = @import("plan");
const probe = @import("probe");
const run = @import("run");
const sched = @import("sched");

/// The machine of these tests: two cores, a card, and a stage row for each analysis.
const hardware: advise.Hardware = .{ .cpu = "fixture", .cores = 2 };

const op_queries = [_]core.Query{.{ .analysis = run.tagOf("op"), .params = 0 }};
const tran_queries = [_]core.Query{.{ .analysis = run.tagOf("tran"), .params = 0 }};
const op_rows = [_]OpRow{.{}};
const tran_rows = [_]TranRow{.{ .end = 0.3e-9, .print_step = 10e-12 }};
const OpRow = @typeInfo(@FieldType(run.Parameters, "op")).pointer.child;
const TranRow = @typeInfo(@FieldType(run.Parameters, "tran")).pointer.child;

// ---- private ----

/// A calibration of `hardware` in `arena`: every kernel of `circuit`'s plan
/// at 1 us a device, every stage at 1 ms a round on one thread and 0.6 on two: the
/// set-up is timed by the clock and is the same for both, and on a loaded host it was longer than a run at 1 us.
fn calibrationOf(arena: std.mem.Allocator, circuit: *const core.circuit.Circuit) !advise.calibration.Calibration {
    const bare: plan.machine.Machine = .{ .host = .{ .name = "bare" } };
    const planned = try run.preview(testing.allocator, arena, testing.io, operatingPoint(circuit, &bare));
    const kernels = planned.rows[0].features.models;
    var models: std.ArrayList(plan.machine.HostModel) = .empty;
    for (kernels, 0..) |model, index| {
        for (kernels[0..index]) |earlier| {
            if (std.mem.eql(u8, earlier.kernel, model.kernel)) break;
        } else try models.append(arena, .{ .kernel = model.kernel, .evaluate = &.{
            .{ .size = 1, .microseconds = 1, .evidence = .measured },
            .{ .size = 1000, .microseconds = 1000, .evidence = .measured },
        } });
    }
    var rows: std.ArrayList(forecast.Row) = .empty;
    for (std.enums.values(forecast.Kind)) |kind| for ([_]u32{ 1, 2 }) |threads| {
        const each: f64 = if (threads == 1) 1 else 0.6;
        // A run's evaluation takes `each` of the bare pass.
        const passes = try arena.dupe(plan.machine.TimeRow, &.{ .{ .size = 1, .microseconds = 1e-3 * each, .evidence = .measured }, .{ .size = 1_000_000_000, .microseconds = 1e6 * each, .evidence = .measured } });
        const time = try arena.dupe(plan.machine.TimeRow, &.{.{ .size = 1_000_000, .microseconds = 1000 * each, .evidence = .measured }});
        for (forecast.run_regions) |region| try rows.append(arena, .{ .kind = kind, .region = region, .threads = threads, .rows = if (region == .evaluate) passes else time });
    };
    return .{
        .hardware = hardware,
        .machine = .{ .host = .{
            .name = "fixture",
            .cores = .{ .value = 2, .evidence = .measured },
            .factor = .{ .nanoseconds_per_pair = .{ .value = 0.5, .evidence = .measured } },
            .models = models.items,
        } },
        .stages = .{ .rows = rows.items },
    };
}

fn chain(stages: u32) !core.circuit.Circuit {
    return circuits.cmosChain(testing.allocator, .bsim4va, .{ .stages = stages, .pulse = true, .n = bench_cards.bsim4_nch.parameters, .p = bench_cards.bsim4_pch.parameters });
}

fn operatingPoint(circuit: *const core.circuit.Circuit, machine: *const plan.machine.Machine) run.Session {
    return .{ .circuit = circuit, .queries = &op_queries, .parameters = .{ .op = &op_rows }, .machine = machine };
}

fn transient(circuit: *const core.circuit.Circuit, machine: *const plan.machine.Machine) run.Session {
    return .{ .circuit = circuit, .queries = &tran_queries, .parameters = .{ .op = &op_rows, .tran = &tran_rows }, .machine = machine };
}

test "a preview holds the plan a run then follows, of the query and of what it needs first" {
    // Oracle: the plan the run itself reports, choice by choice; and the plan `place` gives again
    // from the features and the pins the preview kept.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try chain(3);
    defer circuit.deinit();
    const calibration = try calibrationOf(arena.allocator(), &circuit);
    const session = transient(&circuit, &calibration.machine);
    const preview = try run.preview(gpa, arena.allocator(), testing.io, session);
    try testing.expectEqual(@as(?run.Refusal, null), preview.refusal);
    try testing.expectEqual(@as(usize, 2), preview.rows.len);
    try testing.expectEqual(run.tagOf("op"), preview.rows[1].query.analysis);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 5);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, session);
    try testing.expectEqualDeep(report.plans[0].?, preview.rows[0].plan);
    for (preview.rows) |*row| try testing.expectEqualDeep(row.plan, try plan.place(&calibration.machine, &row.features, row.pins));
}

test "the pick is the quicker thread count, a pin is kept, and the rounds bound the run" {
    // Oracle: the fixture's own prices: every stage on two threads costs 0.6 of one, so two
    // win; with one pinned there is nothing to choose. The run's own attempts are no fewer than
    // the least the answer gave.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try chain(3);
    defer circuit.deinit();
    const calibration = try calibrationOf(arena.allocator(), &circuit);
    const known: advise.Known = .{ .calibration = &calibration, .hardware = hardware };
    var session = transient(&circuit, &calibration.machine);
    const answer = try advise.ask(gpa, arena.allocator(), testing.io, session, known);
    const pick = answer.pick().?;
    try testing.expectEqual(@as(u32, 2), pick.threads);
    try testing.expectEqual(@as(u32, 1), answer.runnerUp().?.threads);
    try testing.expectEqual(forecast.Basis.measured, pick.basis());
    // How many a transient wakes is the engine's own rule, so the quicker way pins no count (DECISIONS KR7); a point at rest has no rule but the rows.
    try testing.expectEqual(null, pick.pins.threads);
    try testing.expectEqual(1, answer.runnerUp().?.pins.threads.?);
    const resting = try advise.ask(gpa, arena.allocator(), testing.io, operatingPoint(&circuit, &calibration.machine), known);
    try testing.expectEqual(resting.pick().?.threads, resting.pick().?.pins.threads.?);
    try testing.expectEqual(@as(usize, 0), pick.queries[0].forecast.?.unpriced().count());

    session.overrides.threads = 1;
    const pinned = try advise.ask(gpa, arena.allocator(), testing.io, session, known);
    try testing.expectEqual(@as(usize, 1), pinned.options.len);
    try testing.expectEqual(@as(u32, 1), pinned.pick().?.threads);

    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    session.overrides = pinned.pick().?.pins;
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, session);
    const steps = pinned.pick().?.queries[0].forecast.?.rounds.steps;
    try testing.expect(@as(f64, @floatFromInt(report.steps[0].accepted + report.steps[0].rejected)) >= steps.low);
}

test "the least rounds of a session are known before its set-up" {
    // Oracle: the least of the forecast itself, which walks the rule after the set-up; twice the query, twice the steps; a point at rest is one.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try chain(3);
    defer circuit.deinit();
    const calibration = try calibrationOf(arena.allocator(), &circuit);
    var session = transient(&circuit, &calibration.machine);
    const answer = try advise.ask(gpa, arena.allocator(), testing.io, session, .{ .calibration = &calibration, .hardware = hardware });
    const least: u64 = @intFromFloat(answer.pick().?.queries[0].forecast.?.rounds.steps.low);
    try testing.expect(least > 30);
    try testing.expectEqual(least, try advise.leastRounds(gpa, arena.allocator(), session));
    session.queries = &(tran_queries ++ tran_queries);
    try testing.expectEqual(2 * least, try advise.leastRounds(gpa, arena.allocator(), session));
    try testing.expectEqual(1, try advise.leastRounds(gpa, arena.allocator(), operatingPoint(&circuit, &calibration.machine)));
}

test "the forecast knows that a line holds the steps to half its delay" {
    // Oracle: by hand: 100 ns in steps of 0.65 ns at most, half the line's delay, are 153.8 at the least, where the 2 ns asked for would be 50; and the run's own count.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try @import("fixtures/lined.zig").lined(gpa, 10, .open);
    defer circuit.deinit();
    const calibration = try calibrationOf(arena.allocator(), &circuit);
    var session = transient(&circuit, &calibration.machine);
    session.parameters.tran = &.{.{ .end = 100e-9, .print_step = 2e-9 }};
    const answer = try advise.ask(gpa, arena.allocator(), testing.io, session, .{ .calibration = &calibration, .hardware = hardware });
    const least = answer.pick().?.queries[0].forecast.?.rounds.steps.low;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, session);
    try testing.expect(least >= 153.8);
    try testing.expect(@as(f64, @floatFromInt(report.steps[0].accepted + report.steps[0].rejected)) >= least);
}

test "a run's record gives the same circuit its own counts back, and only it" {
    // Oracle: the report of the run the record was made from.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try chain(3);
    defer circuit.deinit();
    const calibration = try calibrationOf(arena.allocator(), &circuit);
    var known: advise.Known = .{ .calibration = &calibration, .hardware = hardware };
    var session = transient(&circuit, &calibration.machine);
    const answer = try advise.ask(gpa, arena.allocator(), testing.io, session, known);
    const pick = answer.pick().?;
    session.overrides = pick.pins;
    var pool: exec.Pool = try .init(gpa, testing.io, pick.threads);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, pick.threads, @intCast(pick.queries.len));
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, session);
    const record = advise.record(&answer, pick, session, known, &report, &ledger, 0.5).?;
    try testing.expectEqual(@as(f64, 0.5), record.taken_seconds);

    known.log = &.{record};
    const again = try advise.ask(gpa, arena.allocator(), testing.io, session, known);
    const told = again.pick().?.queries[0].forecast.?;
    try testing.expect(told.habits.same_circuit);
    try testing.expectApproxEqRel(@as(f64, @floatFromInt(report.steps[0].iterations)), told.rounds.iterations.middle, 1e-12);
    // One device more is another circuit.
    var other = try chain(4);
    defer other.deinit();
    const elsewhere = try advise.ask(gpa, arena.allocator(), testing.io, transient(&other, &calibration.machine), known);
    try testing.expect(!elsewhere.pick().?.queries[0].forecast.?.habits.same_circuit);
}

test "another machine's calibration is borrowed and widens every price" {
    // Oracle: the bands of the bases, 1.3 and 3, on one set of prices; the set-up, which is
    // timed on this host, is taken off both.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try chain(2);
    defer circuit.deinit();
    const calibration = try calibrationOf(arena.allocator(), &circuit);
    var session = operatingPoint(&circuit, &calibration.machine);
    // The pick between one thread and two weighs the set-up, which each answer times anew.
    session.overrides.threads = 1;
    const own = try advise.ask(gpa, arena.allocator(), testing.io, session, .{ .calibration = &calibration, .hardware = hardware });
    const lent = try advise.ask(gpa, arena.allocator(), testing.io, session, .{ .calibration = &calibration, .hardware = .{ .cpu = "another", .cores = 2 } });
    try testing.expectEqual(forecast.Basis.measured, own.pick().?.basis());
    try testing.expectEqual(forecast.Basis.borrowed, lent.pick().?.basis());
    const measured = own.pick().?.queries[0].forecast.?.seconds;
    const borrowed = lent.pick().?.queries[0].forecast.?.seconds;
    try testing.expectApproxEqRel(measured.middle, borrowed.middle, 1e-12);
    try testing.expectApproxEqRel(measured.high / 1.3 * 3, borrowed.high, 1e-12);
}

test "a card is no way to run unless pinned, and a pin a card cannot take is refused before anything runs" {
    // Oracle: DECISIONS TW12. Two inverters have no held factor, so no card runs them, whatever graphics card this host has.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try chain(2);
    defer circuit.deinit();
    const calibration = try calibrationOf(arena.allocator(), &circuit);
    var session = transient(&circuit, &calibration.machine);
    const answer = try advise.ask(gpa, arena.allocator(), testing.io, session, .{ .calibration = &calibration, .hardware = hardware });
    for (answer.options) |option| for (option.queries) |told| try testing.expectEqual(exec.Backend.cpu, told.plan.where.evaluate);

    session.overrides.evaluate = .cuda;
    const refusal: run.Refusal = .{ .off_card = .matrix };
    const pinned = try advise.ask(gpa, arena.allocator(), testing.io, session, .{ .calibration = &calibration, .hardware = hardware });
    try testing.expectEqual(refusal, pinned.refusal.?);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, session);
    try testing.expectEqual(refusal, report.refusals[0].?);
}

test "a card is taken where it is told to be a fifth quicker, and the host runs what no card takes" {
    // Oracle: DECISIONS CH1. A card at no price is picked and one at a year a round is not, with nobody asking for either; the one that is not there
    // gives way to the host, whose bytes are then those of a run that never heard of a card. No computer here has an AMD card.
    if (comptime !@import("fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    // Drain and source areas: with them the bench's BSIM4 has the kernel that has an image.
    const areas = [_]device.Parameter{ .{ .name = "ad", .value = 1e-13 }, .{ .name = "as", .value = 1e-13 }, .{ .name = "pd", .value = 1.3e-6 }, .{ .name = "ps", .value = 1.3e-6 } };
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 40, .pulse = true, .n = bench_cards.bsim4_nch.parameters ++ areas, .p = bench_cards.bsim4_pch.parameters ++ areas });
    defer circuit.deinit();
    var calibration = try calibrationOf(arena.allocator(), &circuit);
    var session = transient(&circuit, &calibration.machine);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const want = try run.run(gpa, arena.allocator(), testing.io, &pool, null, session);
    // Under 0.8 of the host's time it is taken and over it not, by what is simulated: the set-up beside it was timed by a clock. A round's price for just so much
    // comes from the times told at nothing a round and at a second, for the operating point that the host finds is in both.
    calibration.card = .{ .name = "fixture", .backend = .hip, .start = 0, .run = 0, .made = 0, .round_least = 0, .solve = 0, .evaluation = 0 };
    const known: advise.Known = .{ .calibration = &calibration, .hardware = hardware, .untried = null };
    var told: [2]f64 = undefined;
    var host: f64 = undefined;
    for (&told, [_]f64{ 0, 1e9 }) |*seconds, price| {
        calibration.card.?.round_least = price;
        const answer = try advise.ask(gpa, arena.allocator(), testing.io, session, known);
        seconds.*, host = .{ answer.best(true).?.simulated(), answer.best(false).?.simulated() };
    }
    for ([_]f64{ 0.79, 0.81 }) |share| {
        const price = 1e9 * (share * host - told[0]) / (told[1] - told[0]);
        calibration.card.?.round_least = price;
        const answer = try advise.ask(gpa, arena.allocator(), testing.io, session, known);
        try testing.expectEqual(share < advise.card_under, answer.pick().?.onCard());
        try testing.expectApproxEqRel(price, answer.best(true).?.worth.?.round, 1e-9);
    }
    for ([_]f64{ 3e16, 0 }) |price| {
        calibration.card = .{ .name = "fixture", .backend = .hip, .start = 0, .run = 0, .made = 0, .round_least = price, .solve = 0, .evaluation = 0 };
        const answer = try advise.ask(gpa, arena.allocator(), testing.io, session, known);
        try testing.expect(answer.best(true) != null);
        try testing.expect(answer.best(false) != null);
        try testing.expectEqual(price == 0, answer.pick().?.onCard());
        if (price != 0) continue;
        session.otherwise = session.overrides;
        session.overrides = answer.pick().?.pins;
    }
    if (exec.capability(.hip).available()) return error.SkipZigTest;
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, null, session);
    try testing.expectEqual(plan.Field.evaluate, report.gave_way.?.pin.field);
    try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(want.results[0].data), std.mem.sliceAsBytes(report.results[0].data));
    // Asked for by name it is refused.
    session.otherwise = null;
    try testing.expect((try run.run(gpa, arena.allocator(), testing.io, &pool, null, session)).refusals[0].? == .pin);
}

test "a card of AMD's is told of and never picked, and runs what asks for it by name" {
    // Oracle: docs/research, R3-HIP: no image of ours has run on such a card, so nothing is placed there by itself. At no price at all any other card is taken.
    if (comptime !@import("fixtures/models/circuits.zig").has_images) return error.SkipZigTest;
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const areas = [_]device.Parameter{ .{ .name = "ad", .value = 1e-13 }, .{ .name = "as", .value = 1e-13 }, .{ .name = "pd", .value = 1.3e-6 }, .{ .name = "ps", .value = 1.3e-6 } };
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 40, .pulse = true, .n = bench_cards.bsim4_nch.parameters ++ areas, .p = bench_cards.bsim4_pch.parameters ++ areas });
    defer circuit.deinit();
    var calibration = try calibrationOf(arena.allocator(), &circuit);
    calibration.card = .{ .name = "fixture", .backend = .hip, .start = 0, .run = 0, .made = 0, .round_least = 0, .solve = 0, .evaluation = 0 };
    const known: advise.Known = .{ .calibration = &calibration, .hardware = hardware };
    var session = transient(&circuit, &calibration.machine);
    const answer = try advise.ask(gpa, arena.allocator(), testing.io, session, known);
    try testing.expect(!answer.pick().?.onCard());
    try testing.expectEqual(null, answer.best(true));
    try testing.expect(answer.runnerUp().?.onCard());
    try testing.expectEqual(.untried, answer.runnerUp().?.standing);
    // With a way back the price alone is asked, and no driver, which no computer here has.
    session.overrides, session.otherwise = .{ .{ .evaluate = .hip, .linear = .held_factor }, .{} };
    try testing.expect((try advise.ask(gpa, arena.allocator(), testing.io, session, known)).pick().?.onCard());
}

test "a pin the session cannot have is the answer's refusal, not a time" {
    // Oracle: three threads on a machine of two cores, which `place` refuses: of an operating
    // point itself, and of the one a transient starts from, whose query is then cancelled.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try chain(2);
    defer circuit.deinit();
    const calibration = try calibrationOf(arena.allocator(), &circuit);
    for ([_]run.Session{ operatingPoint(&circuit, &calibration.machine), transient(&circuit, &calibration.machine) }) |asked| {
        var session = asked;
        session.overrides.threads = 3;
        const answer = try advise.ask(gpa, arena.allocator(), testing.io, session, .{ .calibration = &calibration, .hardware = hardware });
        try testing.expectEqual(plan.Field.threads, answer.refusal.?.pin.field);
        try testing.expectEqual(@as(?*const advise.Option, null), answer.pick());
    }
}

test "the answer in words fits a phone and says what is missing, and the JSON parses" {
    // Oracle: 44 characters a line, the words a person must find, and the standard
    // library's own JSON reader.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try chain(2);
    defer circuit.deinit();
    const calibration = try calibrationOf(arena.allocator(), &circuit);
    const session = transient(&circuit, &calibration.machine);
    const elsewhere: advise.Known = .{ .calibration = &calibration, .hardware = .{ .cpu = "another", .cores = 2 } };
    const answer = try advise.ask(gpa, arena.allocator(), testing.io, session, elsewhere);
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try advise.print(&answer, elsewhere, &text.writer);
    var lines = std.mem.splitScalar(u8, text.written(), '\n');
    while (lines.next()) |line| try testing.expect(line.len <= 60);
    for ([_][]const u8{ "Between", "Runs on the CPU, 2 threads", "Next: the CPU, 1 thread", "NOT CALIBRATED", "no such run is logged", "Change it with" }) |words| {
        try testing.expect(std.mem.find(u8, text.written(), words) != null);
    }
    // Nothing is logged, so no one number is told; with three runs of the machine there is a middle.
    try testing.expect(std.mem.find(u8, text.written(), "About") == null);
    const record: forecast.history.Record = .{ .kind = .tran, .circuit = 1, .hardware = hardware.hash(), .threads = 1, .unknowns = 6, .devices = 4, .least = 10, .steps = 10, .iterations = 20, .priced_seconds = 1, .simulated_seconds = 1, .taken_seconds = 1, .told_seconds = .exactly(1) };
    const logged: advise.Known = .{ .calibration = &calibration, .hardware = hardware, .log = &.{ record, record, record } };
    const paced = try advise.ask(gpa, arena.allocator(), testing.io, session, logged);
    text.clearRetainingCapacity();
    try advise.print(&paced, logged, &text.writer);
    try testing.expect(std.mem.startsWith(u8, text.written(), "About"));
    // Without a price for the devices there is no estimate, and the first words say so.
    var hollow = calibration;
    const priced = try arena.allocator().dupe(forecast.Row, calibration.stages.rows);
    for (priced) |*row| if (row.region == .evaluate) {
        row.region = .plan;
    };
    hollow.stages.rows = priced;
    const partial = try advise.ask(gpa, arena.allocator(), testing.io, session, .{ .calibration = &hollow, .hardware = hardware });
    text.clearRetainingCapacity();
    try advise.print(&partial, .{ .calibration = &hollow, .hardware = hardware }, &text.writer);
    try testing.expect(std.mem.startsWith(u8, text.written(), "At least"));
    try testing.expect(std.mem.find(u8, text.written(), "no price for evaluate") != null);
    try testing.expect(std.mem.find(u8, text.written(), "About") == null);
    text.clearRetainingCapacity();
    try advise.printJson(&answer, elsewhere, &text.writer);
    const parsed = try std.json.parseFromSlice(std.json.Value, gpa, text.written(), .{});
    defer parsed.deinit();
    try testing.expectEqual(false, parsed.value.object.get("calibrated_here").?.bool);
    try testing.expectEqual(@as(usize, 2), parsed.value.object.get("options").?.array.items.len);
}

test "the answer for a periodic noise run says first which noise sources it leaves out, and another answer says nothing" {
    // Oracle: BSIM4 writes one flicker source beside its white ones (`models/bsim4va.va`),
    // which PNOISE does not fold; the chain has a batch a polarity, of two transistors each.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try chain(2);
    defer circuit.deinit();
    const calibration = try calibrationOf(arena.allocator(), &circuit);
    const known: advise.Known = .{ .calibration = &calibration, .hardware = hardware };
    const NoiseRow = @typeInfo(@FieldType(run.Parameters, "pnoise")).pointer.child;
    const OrbitRow = @typeInfo(@FieldType(run.Parameters, "pss")).pointer.child;
    const rows = [_]NoiseRow{.{ .output = .from(2), .sweep = .{ .scale = .decade, .points = 1, .start = 1, .stop = 1e3 } }};
    const session: run.Session = .{ .circuit = &circuit, .queries = &.{.{ .analysis = run.tagOf("pnoise"), .params = 0 }}, .parameters = .{ .op = &op_rows, .pss = &[_]OrbitRow{.{ .period = 1e-9 }}, .pnoise = &rows }, .machine = &calibration.machine };
    const answer = try advise.ask(gpa, arena.allocator(), testing.io, session, known);
    try testing.expectEqual(2, answer.omitted_noise.len);
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try advise.print(&answer, known, &text.writer);
    try testing.expect(std.mem.startsWith(u8, text.written(), "NOISE WILL BE TOO LOW: not counted are\n  flicker of bsim4va\n    (2 devices, batch 0)\n"));
    text.clearRetainingCapacity();
    try advise.printJson(&answer, known, &text.writer);
    const parsed = try std.json.parseFromSlice(std.json.Value, gpa, text.written(), .{});
    defer parsed.deinit();
    const left_out = parsed.value.object.get("omitted_noise").?.array.items;
    try testing.expectEqualStrings("flicker", left_out[0].object.get("source").?.string);

    const other = try advise.ask(gpa, arena.allocator(), testing.io, transient(&circuit, &calibration.machine), known);
    try testing.expectEqual(0, other.omitted_noise.len);
}

test "the front end of docs/EXTENDING.md" {
    // Oracle: the page's own code, its log line read back; a circuit without devices is priced
    // by its stages alone.
    const gpa = testing.allocator;
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var transistors = try chain(2);
    defer transistors.deinit();
    const calibration = try calibrationOf(arena, &transistors);
    const log: []const forecast.history.Record = &.{};
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    const log_writer = &text.writer;

    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 5, .voltage_sources = 1, .resistors = 1, .capacitors = 1, .batches = 0 });
    const in = builder.node("in");
    const out = builder.node("out");
    builder.voltageSource(in, core.circuit.ground, 1);
    builder.resistor(in, out, 1e3);
    builder.capacitor(out, core.circuit.ground, 1e-12);
    var circuit = try builder.finish();
    defer circuit.deinit();
    var session: run.Session = .{ .circuit = &circuit, .queries = &tran_queries, .parameters = .{ .op = &op_rows, .tran = &tran_rows }, .machine = &calibration.machine };

    const known: advise.Known = .{ .calibration = &calibration, .hardware = hardware, .log = log };
    session.overrides.lane_width = .w2;
    const answer = try advise.ask(gpa, arena, io, session, known);
    const pick = answer.pick() orelse return error.Refused;
    try testing.expectEqual(exec.Width.w2, pick.queries[0].plan.where.lane_width);

    session.overrides = pick.pins;
    var pool: exec.Pool = try .init(gpa, io, pick.threads);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, pick.threads, @intCast(pick.queries.len));
    defer ledger.deinit(gpa);
    const started: std.Io.Timestamp = .now(io, .awake);
    const report = try run.run(gpa, arena, io, &pool, &ledger, session);
    const seconds = @as(f64, @floatFromInt(started.durationTo(.now(io, .awake)).nanoseconds)) * 1e-9;
    if (advise.record(&answer, pick, session, known, &report, &ledger, seconds)) |record| try forecast.history.write(record, log_writer);

    const read = try forecast.history.parse(gpa, arena, text.written());
    try testing.expectEqual(@as(usize, 1), read.records.len);
    try testing.expectEqual(seconds, read.records[0].taken_seconds);
}

test "a window of steps is shown as a model and never picked, and the published point is the caller's" {
    // Oracle: the planner's rule (docs/DECISIONS.md TW9: 8 cores, 100 devices, no proof yet) and the
    // table of TW10: a window publishes the updated point, the loop ngspice's unless asked.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try chain(60);
    defer circuit.deinit();
    var calibration = try calibrationOf(arena.allocator(), &circuit);
    calibration.hardware.cores = 16;
    calibration.machine.host.cores = .{ .value = 16, .evidence = .measured };
    const known: advise.Known = .{ .calibration = &calibration, .hardware = .{ .cpu = "fixture", .cores = 16 } };
    var session = transient(&circuit, &calibration.machine);
    const answer = try advise.ask(gpa, arena.allocator(), testing.io, session, known);
    try testing.expectEqual(@as(u32, 1), answer.pick().?.queries[0].plan.where.window);
    try testing.expectEqual(.linearised, answer.pick().?.published.?);
    const last = answer.options[answer.options.len - 1];
    try testing.expectEqual(@as(u32, 16), last.queries[0].plan.where.window);
    try testing.expectEqual(advise.Standing.not_measured, last.standing);
    try testing.expectEqual(forecast.Basis.modelled, last.queries[0].forecast.?.basis());
    try testing.expectEqual(.updated, last.published.?);
    // Pinned, it is the caller's choice, and the words still call it a model.
    session.overrides.window = 4;
    const pinned = try advise.ask(gpa, arena.allocator(), testing.io, session, known);
    try testing.expectEqual(@as(u32, 4), pinned.pick().?.queries[0].plan.where.window);
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try advise.print(&pinned, known, &text.writer);
    try testing.expect(std.mem.find(u8, text.written(), "a model, never timed on real cores") != null);
    // The loop publishes the updated point only where the row asks.
    const asking = [_]TranRow{.{ .end = 0.3e-9, .print_step = 10e-12, .published = .updated }};
    session.overrides.window = null;
    session.parameters.tran = &asking;
    const asked = try advise.ask(gpa, arena.allocator(), testing.io, session, known);
    try testing.expectEqual(.updated, asked.pick().?.published.?);
}

test "the set-up, timed once, has a measured price's band" {
    // Oracle: the band of 1.3 (docs/DECISIONS.md FC4) by hand on what is left of an option's
    // range once its queries' own ranges are taken off.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try chain(2);
    defer circuit.deinit();
    const calibration = try calibrationOf(arena.allocator(), &circuit);
    const answer = try advise.ask(gpa, arena.allocator(), testing.io, operatingPoint(&circuit, &calibration.machine), .{ .calibration = &calibration, .hardware = hardware });
    const pick = answer.pick().?;
    const solving = pick.queries[0].forecast.?.seconds;
    try testing.expectApproxEqRel(answer.setup_seconds, pick.seconds.middle - solving.middle, 1e-6);
    try testing.expectApproxEqRel(answer.setup_seconds * 1.3, pick.seconds.high - solving.high, 1e-6);
    try testing.expectApproxEqRel(answer.setup_seconds / 1.3, pick.seconds.low - solving.low, 1e-6);
}

test "a machine never calibrated borrows whole prices, says so, and is offered no core it lacks" {
    // Oracle: the borrowed file's own checks; this fixture's one core against the two the file was measured on.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    try testing.expectEqual(@as(?plan.machine.Flaw, null), plan.machine.flaw(&advise.borrowed.machine));
    try testing.expect(!advise.borrowed.stages.flawed());
    // Not even the machine it was measured on takes it for its own.
    try testing.expect(!advise.borrowed.hardware.same(.{ .cpu = advise.borrowed.machine.host.name, .cores = advise.borrowed.hardware.cores }));
    try testing.expect(advise.borrowed.machine.host.cores.?.value > 1);
    var circuit = try chain(4);
    defer circuit.deinit();
    const known: advise.Known = .{ .calibration = &advise.borrowed, .hardware = .{ .cpu = "never seen", .cores = 1 } };
    const answer = try advise.ask(gpa, arena.allocator(), testing.io, transient(&circuit, &advise.borrowed.machine), known);
    try testing.expectEqual(@as(usize, 1), answer.options.len);
    const pick = answer.pick().?;
    try testing.expectEqual(@as(usize, 0), pick.unpriced().count());
    try testing.expectEqual(forecast.Basis.borrowed, pick.basis());
}

test "a tie is not called the quicker" {
    // Oracle: by hand: every stage at 1 ms on one thread and 0.99 on two, less than a second thread must earn.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var circuit = try chain(3);
    defer circuit.deinit();
    var calibration = try calibrationOf(arena.allocator(), &circuit);
    const rows = try arena.allocator().dupe(forecast.Row, calibration.stages.rows);
    for (rows) |*row| if (row.threads == 2) {
        const times = try arena.allocator().dupe(plan.machine.TimeRow, row.rows);
        for (times) |*time| time.microseconds *= 0.99 / 0.6;
        row.rows = times;
    };
    calibration.stages = .{ .rows = rows };
    const known: advise.Known = .{ .calibration = &calibration, .hardware = hardware };
    const answer = try advise.ask(gpa, arena.allocator(), testing.io, transient(&circuit, &calibration.machine), known);
    try testing.expectEqual(@as(u32, 1), answer.pick().?.threads);
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try advise.print(&answer, known, &text.writer);
    try testing.expect(std.mem.find(u8, text.written(), "near enough") != null);
    try testing.expect(std.mem.find(u8, text.written(), "the quicker") == null);
}
