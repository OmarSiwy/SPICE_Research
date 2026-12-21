//! Point sets: where an ensemble's lanes sit in parameter space. A
//! dimension count, points per replicate, a replicate count and a seed in;
//! one value per dimension and lane out, the lanes of one dimension
//! adjacent, as the lane plane of every other batched table. Replicates are
//! independent copies of the set, which give an error bar whatever the
//! points are. Independent standard normal sampling is the default
//! (decision 6.7); scrambled Sobol with 8 to 16 replicates is the option
//! the decision names and is not built.
//! Cites: build brief 4.5 ("point sets with replicates"), 2.5 item 4 and
//! decision 6.7; round 3 `audit/AUDIT.md` section 2(g) (the estimators'
//! claims and why replicates matter).
//!
//! Contents:
//! - `pub const PointSet = struct`: the points of one ensemble.
//!     - `pub fn init(gpa: Allocator, dimensions: u32, points: u32, replicates: u32) Allocator.Error!PointSet`
//!     - `pub fn deinit(set: *PointSet, gpa: Allocator) void`
//!     - `pub fn laneCount(set: PointSet) u32`
//!     - `pub fn lane(set: PointSet, replicate: u32, point: u32) u32`
//!     - `pub fn value(set: PointSet, dimension: u32, lane_index: u32) f64`
//!     - `pub fn fillIndependent(set: *PointSet, seed: u64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;

/// The points of one ensemble. Invariant: `values` holds `dimensions *
/// points * replicates` values, dimension-major with the lanes adjacent.
pub const PointSet = struct {
    dimensions: u32,
    /// Points per replicate.
    points: u32,
    replicates: u32,
    /// `values[laneIndex(dimension, lane, lane_count)]`.
    values: []f64,

    /// Allocates the set, unfilled. Caller owns it and frees it with
    /// `deinit`. Asserts at least one dimension, point and replicate.
    pub fn init(gpa: Allocator, dimensions: u32, points: u32, replicates: u32) Allocator.Error!PointSet {
        assert(dimensions >= 1);
        assert(points >= 1);
        assert(replicates >= 1);
        const values = try gpa.alloc(f64, @as(usize, dimensions) * points * replicates);
        return .{ .dimensions = dimensions, .points = points, .replicates = replicates, .values = values };
    }

    /// Frees the values.
    pub fn deinit(set: *PointSet, gpa: Allocator) void {
        assert(set.values.len == @as(usize, set.dimensions) * set.laneCount());
        gpa.free(set.values);
        set.* = undefined;
    }

    /// Lanes in the set: points times replicates.
    pub fn laneCount(set: PointSet) u32 {
        assert(set.points >= 1);
        return set.points * set.replicates;
    }

    /// The lane of `point` in `replicate`. Asserts both inside the set.
    pub fn lane(set: PointSet, replicate: u32, point: u32) u32 {
        assert(replicate < set.replicates);
        assert(point < set.points);
        return replicate * set.points + point;
    }

    /// The coordinate `dimension` of lane `lane_index`. Asserts both inside the set.
    pub fn value(set: PointSet, dimension: u32, lane_index: u32) f64 {
        assert(dimension < set.dimensions);
        assert(lane_index < set.laneCount());
        return set.values[core.lanes.laneIndex(dimension, lane_index, set.laneCount())];
    }

    /// Fills every coordinate with an independent standard normal draw.
    /// Replicate `r` draws from its own stream, seeded by `seed` and `r`, so
    /// a replicate's points do not depend on how many replicates there are,
    /// and the same seed gives the same bytes.
    pub fn fillIndependent(set: *PointSet, seed: u64) void {
        const lanes = set.laneCount();
        assert(set.values.len == @as(usize, set.dimensions) * lanes);
        for (0..set.replicates) |replicate| {
            var stream: std.Random.DefaultPrng = .init(seed ^ (0x9e37_79b9_7f4a_7c15 *% (replicate + 1)));
            const random = stream.random();
            for (0..set.points) |point| for (0..set.dimensions) |dimension| {
                const at = core.lanes.laneIndex(dimension, set.lane(@intCast(replicate), @intCast(point)), lanes);
                set.values[at] = random.floatNorm(f64);
            };
        }
        assert(std.math.isFinite(set.values[set.values.len - 1]));
    }
};

// ---- tests ----

const testing = std.testing;

test "independent points have the moments of a standard normal, within their sampling error" {
    // Oracle: the standard normal's mean 0 and variance 1; with N draws the sample mean has
    // standard error 1/sqrt(N) and the sample variance sqrt(2/N). A fixed seed makes the
    // test deterministic; the bound is five standard errors.
    const gpa = testing.allocator;
    var set: PointSet = try .init(gpa, 3, 4_000, 4);
    defer set.deinit(gpa);
    set.fillIndependent(42);
    const n: f64 = @floatFromInt(set.laneCount());
    for (0..set.dimensions) |dimension| {
        var sum: f64 = 0;
        var squares: f64 = 0;
        for (0..set.laneCount()) |lane_index| {
            const x = set.value(@intCast(dimension), @intCast(lane_index));
            sum += x;
            squares += x * x;
        }
        const mean = sum / n;
        try testing.expect(@abs(mean) < 5 / @sqrt(n));
        try testing.expect(@abs(squares / n - mean * mean - 1) < 5 * @sqrt(2 / n));
    }
}

test "a seed gives the same bytes, and a replicate does not depend on how many there are" {
    // Oracle: two fills compared byte for byte; replicate 1 of a two-replicate set against
    // replicate 1 of a three-replicate set.
    const gpa = testing.allocator;
    var two: PointSet = try .init(gpa, 2, 5, 2);
    defer two.deinit(gpa);
    var again: PointSet = try .init(gpa, 2, 5, 2);
    defer again.deinit(gpa);
    var three: PointSet = try .init(gpa, 2, 5, 3);
    defer three.deinit(gpa);
    two.fillIndependent(7);
    again.fillIndependent(7);
    three.fillIndependent(7);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(two.values), std.mem.sliceAsBytes(again.values));
    for (0..2) |dimension| for (0..5) |point| {
        const d: u32 = @intCast(dimension);
        const p: u32 = @intCast(point);
        try testing.expectEqual(two.value(d, two.lane(1, p)), three.value(d, three.lane(1, p)));
        try testing.expect(two.value(d, two.lane(0, p)) != two.value(d, two.lane(1, p)));
    };
}
