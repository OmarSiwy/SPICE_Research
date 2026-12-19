//! Suite: the ledger under the thread pool, with the probe compiled in. A
//! fixed list of batches in; calls and items per query and region out, the
//! same for every worker count.
//! Cites: build brief 4.11 ("Counts are deterministic and are tests").
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");

const query_count = 3;
const batch_count = 41;

// ---- private ----

/// The query, region and item count of batch `batch`: a fixed, irregular pattern.
fn batchOf(batch: u32) struct { query: core.QueryId, region: probe.Region, items: u64 } {
    const regions = [_]probe.Region{ .evaluate, .assemble, .factor, .solve, .converge };
    return .{
        .query = .from(batch % query_count),
        .region = regions[(batch * 7) % regions.len],
        .items = 100 + @as(u64, batch) * 13,
    };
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
                const scope = probe.begin(testing.io);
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
