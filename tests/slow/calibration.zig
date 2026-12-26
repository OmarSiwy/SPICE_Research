//! Slow suite: a machine measured for forecasts (`advise.calibration`): the
//! quick calibration of this host, whole reference runs included, written,
//! read back and asked. Times are never asserted, only what the rows
//! cover; with the probe compiled out there is no ledger to read them from.
//! Cites: docs/DECISIONS.md FC3, FC8.

const std = @import("std");
const testing = std.testing;
const advise = @import("advise");
const bench_cards = @import("bench_cards");
const circuits = @import("circuits");
const forecast = @import("forecast");
const probe = @import("probe");
const run = @import("run");

const queries = [_]@import("core").Query{.{ .analysis = run.tagOf("tran"), .params = 0 }};
const op_rows = [_]@typeInfo(@FieldType(run.Parameters, "op")).pointer.child{.{}};
const tran_rows = [_]@typeInfo(@FieldType(run.Parameters, "tran")).pointer.child{.{ .end = 0.2e-9, .print_step = 10e-12 }};

test "a calibration covers every analysis and stage here, survives its text, and prices a circuit whole" {
    // Oracle: the round trip; `Stages.measuredAt` and `Forecast.unpriced`, which name whatever a
    // row is missing for; and the hardware's own description, taken again.
    const gpa = testing.allocator;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    if (!probe.enabled) return testing.expectError(error.ProbeNotCompiled, advise.calibration.measure(gpa, arena, testing.io, advise.calibration.quick));
    // A machine that others fill leaves its rows out of order, and it says so: tried again, and after that there is nothing to judge here.
    const measured = for (0..3) |_| {
        break advise.calibration.measure(gpa, arena, testing.io, advise.calibration.quick) catch |err| if (err == error.Disturbed) continue else return err;
    } else return error.SkipZigTest;
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try advise.calibration.write(measured, &text.writer);
    const read = try advise.calibration.parse(gpa, arena, try arena.dupeSentinel(u8, text.written(), 0));
    try testing.expectEqualDeep(measured, read);
    try testing.expectError(error.ParseZon, advise.calibration.parse(gpa, arena, ".{ .hardware = 3 }"));

    var hardware = try advise.hardwareNow(gpa, arena, testing.io);
    // How many cores a process may use can change while it runs; the record keeps those it was measured on.
    hardware.cores = read.hardware.cores;
    try testing.expect(read.hardware.same(hardware));
    for (std.enums.values(forecast.Kind)) |kind| {
        try testing.expect(read.stages.measuredAt(kind, 1));
        try testing.expect(read.stages.measuredAt(kind, hardware.cores));
    }
    var circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 4, .pulse = true, .n = bench_cards.bsim4_nch.parameters, .p = bench_cards.bsim4_pch.parameters });
    defer circuit.deinit();
    const session: run.Session = .{ .circuit = &circuit, .queries = &queries, .parameters = .{ .op = &op_rows, .tran = &tran_rows }, .machine = &read.machine };
    const answer = try advise.ask(gpa, arena, testing.io, session, .{ .calibration = &read, .hardware = hardware });
    const pick = answer.pick().?;
    for (pick.queries) |told| try testing.expectEqual(@as(usize, 0), told.forecast.?.unpriced().count());
    try testing.expect(pick.seconds.low > 0);
}
