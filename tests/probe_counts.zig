//! Suite: the ledger under the thread pool, with the probe compiled in. A
//! fixed list of batches in; calls and items per query and region out, the
//! same for every worker count. A netlist as a user runs it: no clock read.
//! Cites: build brief 4.11 ("Counts are deterministic and are tests").
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const run = @import("run");
const frontend = @import("frontend");
const asked = @import("frontend/asked.zig");

const query_count = 3;
const batch_count = 41;

// ---- private ----

/// How often `countedNow` was asked.
var clock_reads: u64 = 0;

/// The query, region and item count of batch `batch`: a fixed, irregular pattern.
fn batchOf(batch: u32) struct { query: core.QueryId, region: probe.Region, items: u64 } {
    const regions = [_]probe.Region{ .evaluate, .assemble, .factor, .solve, .converge };
    return .{
        .query = .from(batch % query_count),
        .region = regions[(batch * 7) % regions.len],
        .items = 100 + @as(u64, batch) * 13,
    };
}

/// `testing.io`'s clock, counted.
fn countedNow(userdata: ?*anyopaque, clock: std.Io.Clock) std.Io.Timestamp {
    clock_reads += 1;
    return testing.io.vtable.now(userdata, clock);
}

test "calls and items are identical for 1 and N threads" {
    // Oracle: a serial tally of the same batches into plain arrays, which uses neither
    // the ledger nor the pool. Nanoseconds are reported, never asserted.
    comptime std.debug.assert(probe.enabled);
    const gpa = testing.allocator;
    var expected_calls: [query_count][probe.region_count]u64 = @splat(@splat(0));
    var expected_items: [query_count][probe.region_count]u64 = @splat(@splat(0));
    for (0..batch_count) |batch| {
        const b = batchOf(@intCast(batch));
        expected_calls[b.query.index()][@backingInt(b.region)] += 1;
        expected_items[b.query.index()][@backingInt(b.region)] += b.items;
    }

    for ([_]u32{ 1, 2, 3, 4 }) |worker_count| {
        var pool: exec.Pool = try .init(gpa, testing.io, worker_count);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, worker_count, query_count);
        defer ledger.deinit(gpa);

        pool.run(batch_count, &ledger, struct {
            fn batch(shared: *probe.Ledger, index: u32, worker: u32) void {
                const b = batchOf(index);
                const scope = probe.begin(testing.io, shared);
                probe.end(scope, testing.io, shared, worker, b.query, b.region, b.items);
            }
        }.batch);

        for (0..query_count) |query| for (std.enums.values(probe.Region)) |region| {
            const totals = ledger.totals(.from(query), region);
            try testing.expectEqual(expected_calls[query][@backingInt(region)], totals.calls);
            try testing.expectEqual(expected_items[query][@backingInt(region)], totals.items);
        };
    }
}

test "a netlist's run reads no clock, and has the bytes of one that is timed" {
    // Oracle: the clock itself, which counts who asks it. One worker, for two read it while they wait for each other (exec.flag).
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var vtable = testing.io.vtable.*;
    vtable.now = countedNow;
    const io: std.Io = .{ .userdata = testing.io.userdata, .vtable = &vtable };
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    var pool: exec.Pool = try .init(gpa, io, 1);
    defer pool.deinit(gpa);
    var deck = try frontend.readText(gpa, io, &pool, &notes, "deck", "clipped\nv1 a 0 sin(0 2 1meg)\nr1 a b 1k\nc1 b 0 10p\nd1 b 0 dio\n.model dio d(is=1e-14)\n.tran 10n 2u\n");
    defer deck.deinit();
    var memory: run.Memory = .init(gpa, io);
    defer memory.deinit();

    clock_reads = 0;
    const plain = try deck.simulate(&memory, arena.allocator(), io, &pool, &notes, &asked.machine, asked.Unpinned{});
    try testing.expectEqual(0, clock_reads);

    var job = try deck.build(gpa, &pool, &notes, &asked.machine, (try deck.passes(arena.allocator(), &notes))[0]);
    defer job.deinit();
    var ledger: probe.Ledger = try .init(gpa, 1, @intCast(job.session.queries.len * run.rows_per_query));
    defer ledger.deinit(gpa);
    const timed = try run.run(gpa, arena.allocator(), io, &pool, &ledger, job.session);
    try testing.expect(clock_reads > 2 * plain.results[0].npoints);
    try testing.expectEqualSlices(f64, timed.results[0].data, plain.results[0].data);
}
