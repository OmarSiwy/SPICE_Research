//! One bench case run through the spine without the runner's code: the
//! case's circuit and session in; its report and the calls and items of
//! every region, summed over queries and workers, out. Shared by
//! `tests/bench.zig` and the transient's count check
//! (`tests/slow/transient_counts.zig`).
//! Cites: build brief 4.11 ("Counts are deterministic and are tests").
//!
//! Contents:
//! - `pub fn runCase(comptime Case: type, gpa: Allocator, pool: *exec.Pool) !struct { ... }`: one run and its counts.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const probe = @import("probe");
const sched = @import("sched");
const run = @import("run");
const bottleneck = @import("bottleneck");

/// One run of `Case` on every worker of `pool` that its machine's file allows a
/// pin of: the report and the counts of every region,
/// summed over queries and workers here, without the runner's code.
pub fn runCase(comptime Case: type, gpa: Allocator, pool: *exec.Pool) !struct { counts: bottleneck.Counts, statuses: []sched.Status, iterations: []u16, arena: std.heap.ArenaAllocator } {
    var circuit = try Case.build(gpa, Case.size);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    var session = try bottleneck.session(Case, arena.allocator(), &circuit, &bottleneck.machine);
    const cores = if (bottleneck.machine.host.cores) |known| known.value else pool.workerCount();
    session.overrides = session.overrides.onAll(@min(pool.workerCount(), cores));
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), bottleneck.ledgerRows(session));
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, pool, &ledger, session);
    var counts: bottleneck.Counts = .{};
    for (0..bottleneck.ledgerRows(session)) |query| for (std.enums.values(probe.Region), 0..) |region, at| {
        counts.calls[at] += ledger.totals(.from(query), region).calls;
        counts.items[at] += ledger.totals(.from(query), region).items;
    };
    return .{ .counts = counts, .statuses = report.statuses, .iterations = report.iterations, .arena = arena };
}
