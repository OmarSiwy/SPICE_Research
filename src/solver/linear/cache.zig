//! The factor cache of one block: an exact factor is keyed by the topology
//! epoch, the block it covers and, per lane, the step coefficient its
//! values were stamped with. Where a block's values depend on nothing but
//! that key (a block with no device: `G + alpha C` at the step's `alpha`),
//! a factor whose key has not changed since its last refresh stands, and
//! the caller skips the factor; any change refreshes every lane, whose
//! unchanged lanes then factor the same values to the same bits. A key in;
//! whether to refactor out, and per lane the count of its key's changes,
//! which depends on that lane alone.
//! Cites: build brief 4.6 ("Factor cache. An exact factor is keyed by
//! topology epoch, step size and block"); round 4 audit (a mesh factor
//! refreshed when the step size changes, 0.15% of a full factor).
//!
//! Contents:
//! - `pub const Key = struct`: what an exact factor's values depend on.
//! - `pub const Cache = struct`: the last key a block was factored under.
//!     - `pub fn init(gpa: Allocator, lane_count: u32) Allocator.Error!Cache`
//!     - `pub fn deinit(cache: *Cache, gpa: Allocator) void`
//!     - `pub fn stale(cache: *Cache, key: Key) bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

/// What an exact factor's values depend on, when they depend on nothing else.
pub const Key = struct {
    /// The topology the pattern belongs to; a new topology is a new epoch.
    epoch: u32,
    /// The block of the matrix the factor covers.
    block: u32,
    /// Per lane, the step coefficient the values were stamped with: the
    /// companion's weight of `C`, compared bit for bit.
    steps: []const f64,
};

/// The last key a block's factor was refreshed under, per lane batch.
pub const Cache = struct {
    epoch: u32 = no_key,
    block: u32 = no_key,
    /// The bits of each lane's step coefficient at the last refresh.
    steps: []u64,
    /// Per lane: how often its key changed, each a factor it needed.
    refreshes: []u32,

    /// A cache of `lane_count` lanes that has seen no key. Caller owns the
    /// result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, lane_count: u32) Allocator.Error!Cache {
        assert(lane_count >= 1);
        const steps = try gpa.alloc(u64, lane_count);
        errdefer gpa.free(steps);
        const refreshes = try gpa.alloc(u32, lane_count);
        @memset(steps, 0);
        @memset(refreshes, 0);
        return .{ .steps = steps, .refreshes = refreshes };
    }

    /// Frees what `init` allocated.
    pub fn deinit(cache: *Cache, gpa: Allocator) void {
        gpa.free(cache.steps);
        gpa.free(cache.refreshes);
        cache.* = undefined;
    }

    /// Whether the block must be refactored for `key`: the first time, and
    /// whenever its epoch, its block or any lane's step coefficient differs
    /// from the last refresh's, bit for bit. Records `key` and counts a
    /// refresh for each lane whose own key changed.
    /// Asserts one step coefficient per lane and that `epoch` and `block` are real.
    pub fn stale(cache: *Cache, key: Key) bool {
        assert(key.steps.len == cache.steps.len);
        assert(key.epoch != no_key);
        assert(key.block != no_key);
        const moved = key.epoch != cache.epoch or key.block != cache.block;
        var any = moved;
        for (cache.steps, cache.refreshes, key.steps) |*bits, *refreshes, step| {
            const changed = moved or bits.* != @as(u64, @bitCast(step));
            bits.* = @bitCast(step);
            refreshes.* += @intFromBool(changed);
            any = any or changed;
        }
        cache.epoch = key.epoch;
        cache.block = key.block;
        return any;
    }
};

/// No key seen yet.
const no_key: u32 = std.math.maxInt(u32);

// ---- tests ----

const testing = std.testing;

test "a factor is refreshed exactly when its key changes" {
    // Oracle: a sequence of keys whose changes are counted by hand, per lane: the first
    // key, one lane's step coefficient changing (by one ulp too), the block and the epoch
    // each changing (every lane), and repeats of each, which must not refresh. -0.0 and
    // 0.0 differ in bits.
    const gpa = testing.allocator;
    var cache: Cache = try .init(gpa, 2);
    defer cache.deinit(gpa);
    const half = 0.5;
    const nudged = std.math.nextAfter(f64, half, 1);
    const sequence = [_]struct { epoch: u32, block: u32, steps: [2]f64, refresh: bool }{
        .{ .epoch = 0, .block = 0, .steps = .{ 2e9, 2e9 }, .refresh = true },
        .{ .epoch = 0, .block = 0, .steps = .{ 2e9, 2e9 }, .refresh = false },
        .{ .epoch = 0, .block = 0, .steps = .{ 2e9, 4e9 }, .refresh = true },
        .{ .epoch = 0, .block = 0, .steps = .{ 2e9, 4e9 }, .refresh = false },
        .{ .epoch = 0, .block = 0, .steps = .{ half, 4e9 }, .refresh = true },
        .{ .epoch = 0, .block = 0, .steps = .{ nudged, 4e9 }, .refresh = true },
        .{ .epoch = 0, .block = 1, .steps = .{ nudged, 4e9 }, .refresh = true },
        .{ .epoch = 1, .block = 1, .steps = .{ nudged, 4e9 }, .refresh = true },
        .{ .epoch = 1, .block = 1, .steps = .{ nudged, 4e9 }, .refresh = false },
        .{ .epoch = 1, .block = 1, .steps = .{ 0.0, 4e9 }, .refresh = true },
        .{ .epoch = 1, .block = 1, .steps = .{ -0.0, 4e9 }, .refresh = true },
    };
    for (sequence) |key| {
        try testing.expectEqual(key.refresh, cache.stale(.{ .epoch = key.epoch, .block = key.block, .steps = &key.steps }));
    }
    try testing.expectEqualSlices(u32, &.{ 7, 4 }, cache.refreshes);
}
