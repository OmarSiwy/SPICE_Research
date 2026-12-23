//! Suite: the memory a session keeps between its runs (`run.Memory`)
//! through the spine. Equal runs, a larger circuit after a smaller one and
//! back, two sessions at once on one memory, and runs that run out of
//! memory at every request in turn: each against the same run on the test
//! allocator, which also fails a test that leaks.
//! Cites: docs/DECISIONS.md KM1.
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
const tran = @import("analyses").Module(.tran);
const Circuit = core.circuit.Circuit;

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

const small: circuits.Ring = .{ .stages = 5 };
const large: circuits.Ring = .{ .stages = 101 };

/// How one run is made.
const Way = struct { window: u32 = 1, workers: u32 = 1 };

// ---- private ----

/// A free ring's transient from its kicked start, a hash of its answer and
/// step counts out. Everything the run and its results need comes from
/// `gpa`; the pool and the ledger do not.
fn digest(gpa: Allocator, circuit: *const Circuit, shape: circuits.Ring, way: Way) !u64 {
    var pool: exec.Pool = try .init(testing.allocator, testing.io, way.workers);
    defer pool.deinit(testing.allocator);
    var ledger: probe.Ledger = try .init(testing.allocator, way.workers, 2);
    defer ledger.deinit(testing.allocator);
    var results: std.heap.ArenaAllocator = .init(gpa);
    defer results.deinit();
    const params: tran.Params = .{ .end = 1e-9, .print_step = 10e-12, .start = .{ .initial = try circuits.kicked(results.allocator(), shape, circuits.supply_volts) } };
    const report = try run.run(gpa, results.allocator(), testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .op = &.{.{}}, .tran = &.{params} },
        .machine = &machine,
        .overrides = .{ .window = way.window },
    });
    // A batch without the memory for its plan is refused; the run itself goes on.
    if (report.refusals[0]) |why| if (why == .out_of_memory) return error.OutOfMemory;
    try testing.expectEqual(.complete, report.statuses[0]);
    try testing.expect(report.steps[0].accepted > 10);
    var hash: std.hash.Wyhash = .init(report.steps[0].iterations);
    hash.update(std.mem.sliceAsBytes(report.results[0].data));
    return hash.final();
}

/// `repeats` runs of `shape` on `memory`, for a thread of its own; the last answer goes to `out`.
fn repeated(memory: *run.Memory, circuit: *const Circuit, shape: circuits.Ring, repeats: u32, out: *anyerror!u64) void {
    for (0..repeats) |_| out.* = digest(memory.allocator(), circuit, shape, .{});
}

test "equal runs on kept memory give the bytes of the test allocator's, and ask the system for nothing after the first" {
    // Oracle: the same run on the test allocator; the count of a system that is asked.
    var circuit = try circuits.ring(testing.allocator, small);
    defer circuit.deinit();
    for ([_]Way{ .{}, .{ .workers = 2 }, .{ .window = 4 }, .{ .window = 4, .workers = 2 } }) |way| {
        const expected = try digest(testing.allocator, &circuit, small, way);
        var system: testing.FailingAllocator = .init(testing.allocator, .{});
        var memory: run.Memory = .init(system.allocator(), testing.io);
        defer memory.deinit();
        for (0..4) |repeat| {
            const before = system.allocations;
            try testing.expectEqual(expected, try digest(memory.allocator(), &circuit, small, way));
            memory.settle();
            if (repeat > 0) try testing.expectEqual(before, system.allocations);
        }
    }
}

test "a larger circuit after a smaller one, and the smaller again, each give their own bytes" {
    // Oracle: each circuit's run on the test allocator.
    var circuit_of: [2]Circuit = .{ try circuits.ring(testing.allocator, small), undefined };
    defer circuit_of[0].deinit();
    circuit_of[1] = try circuits.ring(testing.allocator, large);
    defer circuit_of[1].deinit();
    const shapes = [2]circuits.Ring{ small, large };
    var expected: [2]u64 = undefined;
    for (&expected, &circuit_of, shapes) |*digested, *circuit, shape| digested.* = try digest(testing.allocator, circuit, shape, .{});
    try testing.expect(expected[0] != expected[1]);
    var memory: run.Memory = .init(testing.allocator, testing.io);
    defer memory.deinit();
    for ([_]usize{ 0, 1, 0, 0, 1 }) |which| {
        try testing.expectEqual(expected[which], try digest(memory.allocator(), &circuit_of[which], shapes[which], .{}));
        memory.settle();
    }
}

test "two sessions at once on one memory each give their own bytes" {
    // Oracle: each session's run on the test allocator, alone.
    const shapes = [2]circuits.Ring{ small, .{ .stages = 11 } };
    var circuit_of: [2]Circuit = .{ try circuits.ring(testing.allocator, shapes[0]), undefined };
    defer circuit_of[0].deinit();
    circuit_of[1] = try circuits.ring(testing.allocator, shapes[1]);
    defer circuit_of[1].deinit();
    var memory: run.Memory = .init(testing.allocator, testing.io);
    defer memory.deinit();
    for (0..2) |_| {
        var got: [2]anyerror!u64 = @splat(error.NeverRan);
        const other = try std.Thread.spawn(.{}, repeated, .{ &memory, &circuit_of[1], shapes[1], 6, &got[1] });
        repeated(&memory, &circuit_of[0], shapes[0], 12, &got[0]);
        other.join();
        for (got, &circuit_of, shapes) |digested, *circuit, shape| try testing.expectEqual(try digest(testing.allocator, circuit, shape, .{}), try digested);
        memory.settle();
    }
}

test "a run that fails half way leaves the memory fit for the next" {
    // Oracle: the run on the test allocator, after each failure; `settle` asserts that the failed run kept nothing.
    var circuit = try circuits.ring(testing.allocator, small);
    defer circuit.deinit();
    var memory: run.Memory = .init(testing.allocator, testing.io);
    defer memory.deinit();
    for ([_]Way{ .{}, .{ .window = 4 } }) |way| {
        const expected = try digest(testing.allocator, &circuit, small, way);
        var requests: testing.FailingAllocator = .init(memory.allocator(), .{});
        try testing.expectEqual(expected, try digest(requests.allocator(), &circuit, small, way));
        memory.settle();
        var failed: u32 = 0;
        var at: usize = 0;
        while (at < requests.allocations) : (at += 1) {
            var short: testing.FailingAllocator = .init(memory.allocator(), .{ .fail_index = at });
            if (digest(short.allocator(), &circuit, small, way)) |digested| {
                // A request the run can do without (a list that grows in another way) may fail unseen, never with other bytes.
                try testing.expectEqual(expected, digested);
            } else |refused| {
                try testing.expectEqual(error.OutOfMemory, refused);
                failed += 1;
            }
            memory.settle();
            try testing.expectEqual(expected, try digest(memory.allocator(), &circuit, small, way));
            memory.settle();
        }
        try testing.expect(failed > 5);
    }
}
