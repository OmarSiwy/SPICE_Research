//! Suite: bit-equal bypass through the spine (P1 and P2, registered item
//! 6). Circuits with many instances in few states (an SRAM array of the
//! square-law model, a chain of the production BSIM4) in; every result of
//! an operating point, a DC sweep (its points the lanes of one batch) and a
//! transient with bypass pinned, against the same session without it,
//! bitwise, with the same Newton iterations and steps. A pin on an
//! analysis that does not run it is refused, never dropped.
//! Cites: build brief 2.5 item 6, 4.10 (P2's oracle) and 7 (nothing is a
//! silent fallback).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const plan = @import("plan");
const run = @import("run");
const circuits = @import("circuits");
const cards = @import("bench_cards");
const Circuit = core.circuit.Circuit;

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

// ---- private ----

/// Runs an operating point, a DC sweep of the first source over 0 to its
/// value in 9 points, and a transient to `end` on `circuit`.
fn session(gpa: Allocator, arena: Allocator, pool: *exec.Pool, circuit: *const Circuit, end: f64, overrides: plan.Overrides) !run.Report {
    const queries = [_]core.Query{
        .{ .analysis = run.tagOf("op"), .params = 0 },
        .{ .analysis = run.tagOf("dc"), .params = 0 },
        .{ .analysis = run.tagOf("tran"), .params = 0 },
    };
    const supply = circuit.voltage_sources.volts[0];
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), queries.len + 1);
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, pool, &ledger, .{
        .circuit = circuit,
        .queries = &queries,
        .parameters = .{
            .op = &.{.{}},
            .dc = &.{.{ .swept = .{ .source = .from(0) }, .start = 0, .stop = supply, .step = supply / 8 }},
            .tran = &.{.{ .end = end, .print_step = end / 50 }},
        },
        .accuracy = .{},
        .machine = &machine,
        .overrides = overrides,
    });
}

test "op, dc and tran give the same bytes with bypass pinned as without, on an SRAM and a BSIM4 chain" {
    // Oracle: the same session with bypass off (every instance evaluated: brief 4.10's
    // oracle for P2), compared bitwise: every value of every result, every status,
    // every iteration count and every step count.
    const gpa = testing.allocator;
    var sram = try circuits.sram(gpa, .{ .rows = 4, .columns = 4 });
    defer sram.deinit();
    var chain = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 6, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer chain.deinit();
    for ([_]*const Circuit{ &sram, &chain }, [_]f64{ 2e-9, 1.5e-9 }) |circuit, end| {
        for ([_]u32{ 1, 2 }) |worker_count| {
            var pool: exec.Pool = try .init(gpa, testing.io, worker_count);
            defer pool.deinit(gpa);
            var plain_arena: std.heap.ArenaAllocator = .init(gpa);
            defer plain_arena.deinit();
            var bypassed_arena: std.heap.ArenaAllocator = .init(gpa);
            defer bypassed_arena.deinit();
            const plain = try session(gpa, plain_arena.allocator(), &pool, circuit, end, .{});
            const bypassed = try session(gpa, bypassed_arena.allocator(), &pool, circuit, end, .{ .bypass = .bit_equal });
            try testing.expectEqualSlices(u16, plain.iterations, bypassed.iterations);
            for (plain.statuses, bypassed.statuses) |a, b| try testing.expectEqual(a, b);
            for (plain.statuses) |status| try testing.expectEqual(.complete, status);
            for (plain.steps, bypassed.steps) |a, b| inline for (@typeInfo(@TypeOf(a)).@"struct".field_names) |name| {
                const Bits = @Int(.unsigned, @bitSizeOf(@FieldType(@TypeOf(a), name)));
                try testing.expectEqual(@as(Bits, @bitCast(@field(a, name))), @as(Bits, @bitCast(@field(b, name))));
            };
            for (plain.results, bypassed.results) |a, b| {
                try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(a.data), std.mem.sliceAsBytes(b.data));
            }
        }
    }
}

test "a bypass pin on an analysis that does not run it is refused" {
    // Oracle: build brief 7, nothing is a silent fallback: AC linearizes its operating
    // points without bypass, so a pin refuses its batch, while the op row it needs runs.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try circuits.chain(gpa, .{ .stages = 3, .input_volts = 0.5 });
    defer circuit.deinit();
    const queries = [_]core.Query{.{ .analysis = run.tagOf("ac"), .params = 0 }};
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = &queries,
        .parameters = .{ .op = &.{.{}}, .ac = &.{.{ .source = .from(1), .sweep = .{ .points = 2, .start = 1e3, .stop = 1e4 } }} },
        .accuracy = .{},
        .machine = &machine,
        .overrides = .{ .bypass = .bit_equal },
    });
    try testing.expectEqual(.failed, report.statuses[0]);
}
