//! The ledger: per worker, per query and per region, how many times a stage
//! ran, how many items it processed and how many nanoseconds it took. Each
//! worker writes only its own block; totals are summed over workers in
//! ascending order, so the counts are the same bytes for 1 and N threads.
//! Time is reported and never asserted.
//! Cites: build brief 4.11 ("One ledger, plain data").
//!
//! Contents:
//! - `pub const Totals = struct`: one region of one query, summed over workers.
//! - `pub const Recorded = struct`: the ledger when the probe is on.
//!     - `pub fn init(gpa: Allocator, worker_count: u32, query_count: u32) Allocator.Error!Recorded`
//!     - `pub fn deinit(ledger: *Recorded, gpa: Allocator) void`
//!     - `pub fn add(ledger: *Recorded, worker: u32, query: QueryId, region: Region, items: u64, nanoseconds: u64) void`
//!     - `pub fn totals(ledger: Recorded, query: QueryId, region: Region) Totals`
//! - `pub const Absent = struct`: the same surface with no bytes and no work, when the probe is off.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const QueryId = @import("core").QueryId;
const Region = @import("region.zig").Region;
const region_count = @import("region.zig").region_count;

/// One region of one query, summed over every worker.
pub const Totals = struct {
    /// Times the stage ran.
    calls: u64 = 0,
    /// Items it processed, in the region's own unit.
    items: u64 = 0,
    /// Wall time inside the stage.
    nanoseconds: u64 = 0,
};

/// The ledger when the probe is on: three columns of counters at
/// `[worker][query][region]`. A worker's block starts on a cache line of its
/// own in every column, so workers never write the same line.
pub const Recorded = struct {
    calls: []align(std.atomic.cache_line) u64,
    items: []align(std.atomic.cache_line) u64,
    nanoseconds: []align(std.atomic.cache_line) u64,
    worker_count: u32,
    query_count: u32,
    /// Counters per worker in each column, rounded up to whole cache lines.
    block_len: u32,

    /// Allocates a zeroed ledger for `worker_count` workers and `query_count` queries.
    /// Caller owns the ledger and must `deinit` it with `gpa`.
    /// Asserts that both counts are at least 1.
    pub fn init(gpa: Allocator, worker_count: u32, query_count: u32) Allocator.Error!Recorded {
        assert(worker_count >= 1);
        assert(query_count >= 1);
        const used = @as(usize, query_count) * region_count;
        const block_len = std.mem.alignForward(usize, used, counters_per_line);
        const len = block_len * worker_count;

        const calls = try gpa.alignedAlloc(u64, .fromByteUnits(std.atomic.cache_line), len);
        errdefer gpa.free(calls);
        const items = try gpa.alignedAlloc(u64, .fromByteUnits(std.atomic.cache_line), len);
        errdefer gpa.free(items);
        const nanoseconds = try gpa.alignedAlloc(u64, .fromByteUnits(std.atomic.cache_line), len);
        errdefer gpa.free(nanoseconds);

        @memset(calls, 0);
        @memset(items, 0);
        @memset(nanoseconds, 0);
        assert(block_len % counters_per_line == 0);
        return .{
            .calls = calls,
            .items = items,
            .nanoseconds = nanoseconds,
            .worker_count = worker_count,
            .query_count = query_count,
            .block_len = @intCast(block_len),
        };
    }

    /// Frees the three columns.
    pub fn deinit(ledger: *Recorded, gpa: Allocator) void {
        assert(ledger.calls.len == @as(usize, ledger.block_len) * ledger.worker_count);
        gpa.free(ledger.calls);
        gpa.free(ledger.items);
        gpa.free(ledger.nanoseconds);
        ledger.* = undefined;
    }

    /// Records one run of `region` for `query` on `worker`. Only the thread
    /// acting as `worker` may call this for that worker; there is no lock.
    /// Asserts that `worker` and `query` are in range.
    pub fn add(ledger: *Recorded, worker: u32, query: QueryId, region: Region, items: u64, nanoseconds: u64) void {
        const at = ledger.indexOf(worker, query, region);
        ledger.calls[at] += 1;
        ledger.items[at] += items;
        ledger.nanoseconds[at] += nanoseconds;
        assert(ledger.calls[at] >= 1);
    }

    /// The totals of `region` for `query`, summed over workers in ascending
    /// order. Call it only while no worker is recording.
    pub fn totals(ledger: Recorded, query: QueryId, region: Region) Totals {
        var sum: Totals = .{};
        for (0..ledger.worker_count) |worker| {
            const at = ledger.indexOf(@intCast(worker), query, region);
            sum.calls += ledger.calls[at];
            sum.items += ledger.items[at];
            sum.nanoseconds += ledger.nanoseconds[at];
        }
        return sum;
    }

    // ---- private ----

    fn indexOf(ledger: Recorded, worker: u32, query: QueryId, region: Region) usize {
        assert(worker < ledger.worker_count);
        assert(query.index() < ledger.query_count);
        const within = @as(usize, query.index()) * region_count + @backingInt(region);
        assert(within < ledger.block_len);
        return @as(usize, worker) * ledger.block_len + within;
    }
};

/// The ledger when the probe is off: the surface of `Recorded` with no
/// bytes, no allocation and no work, so a spine compiles unchanged.
pub const Absent = struct {
    /// Returns the empty ledger. Never allocates and never fails.
    pub fn init(_: Allocator, _: u32, _: u32) Allocator.Error!Absent {
        return .{};
    }

    /// Does nothing.
    pub fn deinit(_: *Absent, _: Allocator) void {}

    /// Does nothing.
    pub inline fn add(_: *Absent, _: u32, _: QueryId, _: Region, _: u64, _: u64) void {}

    /// Always zero: nothing was recorded.
    pub fn totals(_: Absent, _: QueryId, _: Region) Totals {
        return .{};
    }
};

/// Counters per cache line; a worker's block is a whole number of lines.
const counters_per_line = std.atomic.cache_line / @sizeOf(u64);

comptime {
    assert(@sizeOf(Absent) == 0);
    assert(counters_per_line >= 1);
}

// ---- tests ----

const testing = std.testing;

test "Recorded sums calls, items and nanoseconds over workers" {
    // Oracle: sums worked by hand from the literals below.
    const gpa = testing.allocator;
    var ledger: Recorded = try .init(gpa, 3, 2);
    defer ledger.deinit(gpa);
    const first: QueryId = .from(0);
    const second: QueryId = .from(1);

    ledger.add(0, first, .evaluate, 100, 7);
    ledger.add(2, first, .evaluate, 50, 5);
    ledger.add(2, first, .evaluate, 1, 1);
    ledger.add(1, second, .factor, 9, 2);

    try testing.expectEqual(Totals{ .calls = 3, .items = 151, .nanoseconds = 13 }, ledger.totals(first, .evaluate));
    try testing.expectEqual(Totals{ .calls = 1, .items = 9, .nanoseconds = 2 }, ledger.totals(second, .factor));
    try testing.expectEqual(Totals{}, ledger.totals(second, .evaluate));
    try testing.expectEqual(Totals{}, ledger.totals(first, .output));
}

test "each worker's block starts on its own cache line" {
    // Oracle: address arithmetic on the columns, independent of `indexOf`.
    const gpa = testing.allocator;
    var ledger: Recorded = try .init(gpa, 4, 3);
    defer ledger.deinit(gpa);
    try testing.expectEqual(@as(usize, 0), @intFromPtr(ledger.calls.ptr) % std.atomic.cache_line);
    try testing.expectEqual(@as(usize, 0), (@as(usize, ledger.block_len) * @sizeOf(u64)) % std.atomic.cache_line);
    try testing.expect(ledger.block_len >= 3 * region_count);
}

test "Recorded.init leaks nothing when an allocation fails" {
    // Oracle: std.testing.checkAllAllocationFailures, which fails each allocation in turn.
    try testing.checkAllAllocationFailures(testing.allocator, initAndDeinit, .{});
}

fn initAndDeinit(gpa: Allocator) !void {
    var ledger: Recorded = try .init(gpa, 2, 2);
    defer ledger.deinit(gpa);
}
