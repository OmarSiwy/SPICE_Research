//! The factor cache of one block: an exact factor is keyed by the topology
//! epoch, the block it covers and, per lane, the step coefficient its
//! values were stamped with. Where a block's values depend on nothing but
//! that key (a block with no device: `G + alpha C` at the step's `alpha`),
//! a factor whose key has not changed since its last refresh stands, and
//! the caller skips the factor; any change refreshes every lane, whose
//! unchanged lanes then factor the same values to the same bits. A key in;
//! whether to refactor out, and per lane the count of its key's changes,
//! which depends on that lane alone.
//! A preconditioner factor is no exact factor: it carries the float format
//! it was computed in and the test that admits it, its own condition
//! estimate times that format's epsilon below one (the planner's guard,
//! `plan.place`, on the factor's measured pivots instead of a predicted
//! condition number).
//! Cites: build brief 4.6 ("Factor cache. An exact factor is keyed by
//! topology epoch, step size and block"; "A preconditioner factor carries
//! its own precision and a condition test"); round 4 audit (a mesh factor
//! refreshed when the step size changes, 0.15% of a full factor).
//!
//! Contents:
//! - `pub const Preconditioner = struct`: a preconditioner factor's precision and condition.
//!     - `pub fn admits(preconditioner: Preconditioner) bool`
//! - `pub const Key = struct`: what an exact factor's values depend on.
//! - `pub const Cache = struct`: the last key a block was factored under.
//!     - `pub fn init(gpa: Allocator, lane_count: u32) Allocator.Error!Cache`
//!     - `pub fn deinit(cache: *Cache, gpa: Allocator) void`
//!     - `pub fn stale(cache: *Cache, key: Key) bool`
//!     - `pub fn restamp(cache: *Cache, was: []const f64, now: []const f64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Precision = @import("core").precision.Precision;

/// What a factor used only as a preconditioner carries beside its values.
pub const Preconditioner = struct {
    /// The float format of its values.
    precision: Precision,
    /// Its largest over its smallest pivot magnitude, as the factor reported it.
    condition: f64,

    /// Whether it may precondition: its condition times its format's
    /// epsilon below one. A NaN or infinite condition is refused.
    pub fn admits(preconditioner: Preconditioner) bool {
        const epsilon: f64 = switch (preconditioner.precision) {
            .double => std.math.floatEps(f64),
            .single => std.math.floatEps(f32),
        };
        return preconditioner.condition * epsilon < 1;
    }
};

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
    /// Whether the solves on the factor stood when they were tested once more
    /// (DECISIONS SC16). The caller sets it; a new factor's are not yet.
    confirmed: bool = false,
    /// The bits of each lane's step coefficient at the last refresh.
    steps: []u64,
    /// Per lane: how often its key changed, each a factor it needed.
    refreshes: []u32,
    /// Per lane: how often the values were restamped with a new step coefficient.
    restamps: []u32,

    /// A cache of `lane_count` lanes that has seen no key. Caller owns the
    /// result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, lane_count: u32) Allocator.Error!Cache {
        assert(lane_count >= 1);
        const steps = try gpa.alloc(u64, lane_count);
        errdefer gpa.free(steps);
        const counts = try gpa.alloc(u32, 2 * @as(usize, lane_count));
        @memset(steps, 0);
        @memset(counts, 0);
        return .{ .steps = steps, .refreshes = counts[0..lane_count], .restamps = counts[lane_count..] };
    }

    /// Frees what `init` allocated.
    pub fn deinit(cache: *Cache, gpa: Allocator) void {
        gpa.free(cache.steps);
        gpa.free(cache.refreshes.ptr[0 .. 2 * cache.steps.len]);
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
        if (any) cache.confirmed = false;
        return any;
    }

    /// Counts a restamp for each lane whose step coefficient differs from
    /// the one its values were stamped with, bit for bit.
    /// Asserts one coefficient of each per lane.
    pub fn restamp(cache: *Cache, was: []const f64, now: []const f64) void {
        assert(was.len == cache.restamps.len and now.len == cache.restamps.len);
        for (cache.restamps, was, now) |*restamps, before, after| restamps.* += @intFromBool(@as(u64, @bitCast(before)) != @as(u64, @bitCast(after)));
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
    // Restamps by hand: lane 0 moves, lane 1 does not; NaN to a value moves; -0.0 to 0.0 moves.
    cache.restamp(&.{ 1, 2 }, &.{ 3, 2 });
    cache.restamp(&.{ std.math.nan(f64), 2 }, &.{ 3, 2 });
    cache.restamp(&.{ -0.0, 2 }, &.{ 0.0, 2 });
    try testing.expectEqualSlices(u32, &.{ 3, 0 }, cache.restamps);
}

test "a preconditioner factor is admitted while its condition times its format's epsilon stays below one" {
    // Oracle: the bound by hand at both sides of 1 / epsilon(f32) = 2^23, and for f64.
    try testing.expect((Preconditioner{ .precision = .single, .condition = 0x1p22 }).admits());
    try testing.expect(!(Preconditioner{ .precision = .single, .condition = 0x1p23 }).admits());
    try testing.expect((Preconditioner{ .precision = .double, .condition = 0x1p23 }).admits());
    try testing.expect(!(Preconditioner{ .precision = .double, .condition = 0x1p52 }).admits());
    try testing.expect(!(Preconditioner{ .precision = .single, .condition = std.math.nan(f64) }).admits());
}
