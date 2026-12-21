//! The trajectory store (R8): what a backward sweep needs of a transient,
//! kept as it runs. Per accepted step of each lane, the step's end time and
//! length, its `G` and `C` value planes on the topology's pattern, and the
//! density of each noise source there in; the same, read back step by step
//! from the last to the first, out. A6 (`adjoint_noise.zig`) and transient
//! sensitivities walk it backwards with transposed solves (R5) on the
//! factors these values rebuild. Lanes accept their own steps, so each lane
//! has its own count; step `k` of every lane sits in one plane with the
//! lanes of one entry adjacent. The store is sized once from `Capacity`;
//! when the steps do not fit, a run must keep checkpoints of the committed
//! state instead and rebuild each step's values from them (round 1's A6
//! kill condition), which this store does not do.
//! Cites: build brief 4.6 ("Trajectory store for G(t), C(t) and S(t), or
//! the checkpoints to rebuild them, with transposed solves"); circuit-sim-by-hand
//! `00-shared-example.md` section 6 (R8); round 1 `RESEARCH-challengers.md` A6.
//!
//! Contents:
//! - `pub const provides`: R8.
//! - `pub const Capacity = struct`: what one store is sized for.
//! - `pub const Store = struct`: the recorded steps of one lane batch.
//!     - `pub fn init(gpa: Allocator, capacity: Capacity) Allocator.Error!Store`
//!     - `pub fn deinit(store: *Store, gpa: Allocator) void`
//!     - `pub fn record(store: *Store, accepted: []const bool, time: []const f64, step: []const f64, conductance: []const f64, charge: []const f64, noise: []const f64) Error!void`
//!     - `pub fn stepCount(store: Store, lane: u32) u32`
//!     - `pub fn at(store: Store, step: events.scope.StepId) Step`
//! - `pub const Step = struct`: the planes of one recorded step, read-only.
//! - `pub const Error = error{StoreFull}`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const events = @import("events");

/// R8: `G(t)` and `C(t)` along a trajectory.
pub const provides: core.requirements.Set = .initOne(.time_varying_linearisation);

/// What one store holds.
pub const Capacity = struct {
    /// The most accepted steps one lane may record.
    steps_max: u32,
    /// Structural nonzeros of the pattern `G` and `C` are stamped on.
    slot_count: u32,
    /// Noise sources of the circuit.
    source_count: u32,
    lane_count: u32,
};

/// Why a step was not recorded.
pub const Error = error{
    /// A lane accepted more steps than `Capacity.steps_max`; nothing of the
    /// step is recorded for any lane.
    StoreFull,
};

/// The planes of one recorded step, read-only. Each plane holds every lane
/// at that step index; a lane with fewer steps leaves its entries stale.
pub const Step = struct {
    /// End time of each lane's step, in seconds.
    time: []const f64,
    /// Length of each lane's step, in seconds.
    step: []const f64,
    /// `conductance[laneIndex(slot, lane, lane_count)]`: `G` at the step's end.
    conductance: []const f64,
    /// `C` at the step's end, on the same slots.
    charge: []const f64,
    /// `noise[laneIndex(source, lane, lane_count)]`: each source's density, in A^2/Hz.
    noise: []const f64,
};

/// The recorded steps of one lane batch. Invariant: `counts[lane] <=
/// capacity.steps_max` for every lane.
pub const Store = struct {
    capacity: Capacity,
    /// Steps recorded per lane.
    counts: []u32,
    /// One allocation for every step's planes, step-major.
    values: []f64,

    /// Allocates a store for `capacity`; it starts empty. Caller owns it and
    /// frees it with `deinit`. Asserts at least one lane.
    pub fn init(gpa: Allocator, capacity: Capacity) Allocator.Error!Store {
        assert(capacity.lane_count >= 1);
        const counts = try gpa.alloc(u32, capacity.lane_count);
        errdefer gpa.free(counts);
        const values = try gpa.alloc(f64, @as(usize, capacity.steps_max) * perStep(capacity));
        @memset(counts, 0);
        assert(values.len % capacity.lane_count == 0);
        return .{ .capacity = capacity, .counts = counts, .values = values };
    }

    /// Frees the store. Invalidates every `Step` read from it.
    pub fn deinit(store: *Store, gpa: Allocator) void {
        assert(store.counts.len == store.capacity.lane_count);
        gpa.free(store.counts);
        gpa.free(store.values);
        store.* = undefined;
    }

    /// Records one accepted step of every lane flagged in `accepted`, each at
    /// that lane's next step index. Planes are per lane (`time`, `step`) or
    /// per entry and lane (`conductance`, `charge`, `noise`), as `Step`
    /// lays them out. Fails with `StoreFull`, recording nothing, when a
    /// flagged lane has no room. Asserts plane lengths that match the store.
    pub fn record(
        store: *Store,
        accepted: []const bool,
        time: []const f64,
        step: []const f64,
        conductance: []const f64,
        charge: []const f64,
        noise: []const f64,
    ) Error!void {
        const capacity = store.capacity;
        const lanes = capacity.lane_count;
        assert(accepted.len == lanes);
        assert(time.len == lanes);
        assert(step.len == lanes);
        assert(conductance.len == @as(usize, capacity.slot_count) * lanes);
        assert(charge.len == conductance.len);
        assert(noise.len == @as(usize, capacity.source_count) * lanes);
        for (accepted, store.counts) |flag, count| {
            if (flag and count == capacity.steps_max) return error.StoreFull;
        }
        for (accepted, store.counts, 0..) |flag, *count, lane| {
            if (!flag) continue;
            const planes = store.writable(count.*);
            planes.time[lane] = time[lane];
            planes.step[lane] = step[lane];
            copyLane(planes.conductance, conductance, lane, lanes);
            copyLane(planes.charge, charge, lane, lanes);
            copyLane(planes.noise, noise, lane, lanes);
            count.* += 1;
            assert(count.* <= capacity.steps_max);
        }
    }

    /// Steps recorded on `lane`. Asserts a lane of the store.
    pub fn stepCount(store: Store, lane: u32) u32 {
        assert(lane < store.capacity.lane_count);
        assert(store.counts[lane] <= store.capacity.steps_max);
        return store.counts[lane];
    }

    /// The planes of step `step`, valid until the next `record` or `deinit`.
    /// Asserts a step below the capacity.
    pub fn at(store: Store, step: events.scope.StepId) Step {
        const planes = store.writable(step.index());
        assert(planes.time.len == store.capacity.lane_count);
        return .{ .time = planes.time, .step = planes.step, .conductance = planes.conductance, .charge = planes.charge, .noise = planes.noise };
    }

    // ---- private ----

    /// The planes of step index `step`, writable.
    fn writable(store: Store, step: u32) struct { time: []f64, step: []f64, conductance: []f64, charge: []f64, noise: []f64 } {
        const capacity = store.capacity;
        assert(step < capacity.steps_max);
        const lanes: usize = capacity.lane_count;
        const slots = @as(usize, capacity.slot_count) * lanes;
        var rest = store.values[@as(usize, step) * perStep(capacity) ..][0..perStep(capacity)];
        const time = rest[0..lanes];
        const length = rest[lanes..][0..lanes];
        rest = rest[2 * lanes ..];
        assert(rest.len == 2 * slots + @as(usize, capacity.source_count) * lanes);
        return .{ .time = time, .step = length, .conductance = rest[0..slots], .charge = rest[slots..][0..slots], .noise = rest[2 * slots ..] };
    }
};

// ---- private ----

/// Values held per step index: two per lane, then the three planes.
fn perStep(capacity: Capacity) usize {
    return @as(usize, capacity.lane_count) * (2 + 2 * @as(usize, capacity.slot_count) + capacity.source_count);
}

/// Copies one lane's entries of a plane laid out entry by entry.
fn copyLane(destination: []f64, source: []const f64, lane: usize, lane_count: usize) void {
    assert(destination.len == source.len);
    assert(lane < lane_count);
    for (0..source.len / lane_count) |entry| {
        const index = core.lanes.laneIndex(entry, lane, lane_count);
        destination[index] = source[index];
    }
}

// ---- tests ----

const testing = std.testing;

test "steps recorded on lanes with their own grids read back as recorded" {
    // Oracle: a round trip. Lane 0 accepts three steps and lane 1 two; each read
    // returns the values that lane recorded at that step, and nothing of the other lane.
    const gpa = testing.allocator;
    var store: Store = try .init(gpa, .{ .steps_max = 3, .slot_count = 2, .source_count = 1, .lane_count = 2 });
    defer store.deinit(gpa);
    const accepts = [3][2]bool{ .{ true, true }, .{ true, false }, .{ true, true } };
    for (accepts, 0..) |accepted, k| {
        const base: f64 = @floatFromInt(10 * k);
        const conductance = [4]f64{ base + 1, base + 2, base + 3, base + 4 };
        const charge = [4]f64{ -base - 1, -base - 2, -base - 3, -base - 4 };
        try store.record(&accepted, &.{ base, base + 0.5 }, &.{ 1, 2 }, &conductance, &charge, &.{ base + 7, base + 8 });
    }
    try testing.expectEqual(@as(u32, 3), store.stepCount(0));
    try testing.expectEqual(@as(u32, 2), store.stepCount(1));
    // Lane 1's second step is the third call's values.
    const second = store.at(.from(1));
    try testing.expectEqual(@as(f64, 20.5), second.time[1]);
    try testing.expectEqual(@as(f64, 10), second.time[0]);
    try testing.expectEqualSlices(f64, &.{ 11, 22, 13, 24 }, second.conductance);
    try testing.expectEqualSlices(f64, &.{ -11, -22, -13, -24 }, second.charge);
    try testing.expectEqualSlices(f64, &.{ 17, 28 }, second.noise);
}

test "a lane past its capacity fails the record and records nothing" {
    // Oracle: the counts before and after a refused record.
    const gpa = testing.allocator;
    var store: Store = try .init(gpa, .{ .steps_max = 1, .slot_count = 1, .source_count = 0, .lane_count = 2 });
    defer store.deinit(gpa);
    try store.record(&.{ true, false }, &.{ 1, 1 }, &.{ 1, 1 }, &.{ 1, 1 }, &.{ 1, 1 }, &.{});
    try testing.expectError(error.StoreFull, store.record(&.{ true, true }, &.{ 2, 2 }, &.{ 1, 1 }, &.{ 2, 2 }, &.{ 2, 2 }, &.{}));
    try testing.expectEqual(@as(u32, 1), store.stepCount(0));
    try testing.expectEqual(@as(u32, 0), store.stepCount(1));
}
