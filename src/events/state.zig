//! Committed device state: the planes a stateful device reads while it is
//! evaluated, and the copy that ends a step. Per lane batch, the
//! committed plane (what every Newton iterate of a step reads and none
//! writes) and the pending plane (what a device's state update writes at the
//! step's accepted point) in; per-lane acceptance in, both planes after the
//! step out: an accepted lane's pending values, a rejected lane's committed
//! ones, from which its next attempt starts. Entries are a model's state
//! fields over its instances, with the lanes of one entry adjacent
//! (`core.lanes.laneIndex`).
//! Cites: build brief 4.4 (the state protocol: evaluation pure in committed
//! state, commit only on an accepted step) and 4.7 (a rejected step
//! restores); VerA 0.23.0 `lib/contract.zig` (`updateState`,
//! `stateCtl(.commit)`, `stateCtl(.revert)`) through the brief.
//!
//! Contents:
//! - `pub const Planes = struct`: the committed and pending planes of one lane batch.
//!     - `pub fn init(gpa: Allocator, entry_count: u32, lane_count: u32) Allocator.Error!Planes`
//!     - `pub fn deinit(planes: *Planes, gpa: Allocator) void`
//!     - `pub fn settle(planes: *Planes, accepted: []const bool) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;

/// The committed and pending state planes of one lane batch. Invariant:
/// both planes hold `entry_count * lane_count` values.
pub const Planes = struct {
    /// What evaluations read: the state at the last accepted point of each lane.
    committed: []f64,
    /// What the state update writes at a step's accepted point, before the commit.
    pending: []f64,
    lane_count: u32,

    /// Allocates both planes with every value zero. Caller owns them and
    /// frees them with `deinit`. Asserts at least one lane.
    pub fn init(gpa: Allocator, entry_count: u32, lane_count: u32) Allocator.Error!Planes {
        assert(lane_count >= 1);
        const length = @as(usize, entry_count) * lane_count;
        const committed = try gpa.alloc(f64, length);
        errdefer gpa.free(committed);
        const pending = try gpa.alloc(f64, length);
        @memset(committed, 0);
        @memset(pending, 0);
        assert(committed.len == pending.len);
        return .{ .committed = committed, .pending = pending, .lane_count = lane_count };
    }

    /// Frees both planes.
    pub fn deinit(planes: *Planes, gpa: Allocator) void {
        assert(planes.committed.len == planes.pending.len);
        gpa.free(planes.committed);
        gpa.free(planes.pending);
        planes.* = undefined;
    }

    /// Ends a step for every lane at once: an accepted lane commits its
    /// pending values, every other lane's pending values are set back to
    /// its committed ones, so afterwards the two planes agree on every
    /// lane. Asserts one flag per lane.
    pub fn settle(planes: *Planes, accepted: []const bool) void {
        assert(accepted.len == planes.lane_count);
        for (0..planes.committed.len / accepted.len) |entry| for (accepted, 0..) |taken, lane| {
            const at = laneIndex(entry, lane, planes.lane_count);
            const kept = if (taken) planes.pending[at] else planes.committed[at];
            planes.committed[at] = kept;
            planes.pending[at] = kept;
        };
    }
};

// ---- tests ----

const testing = std.testing;

test "settle commits the accepted lanes and sets every other lane's pending values back" {
    // Oracle: a hand-worked plane of two entries and three lanes, lane 1
    // rejected: its committed values stay, and both planes end equal.
    const gpa = testing.allocator;
    var planes: Planes = try .init(gpa, 2, 3);
    defer planes.deinit(gpa);
    @memcpy(planes.committed, &[_]f64{ 1, 2, 3, 4, 5, 6 });
    @memcpy(planes.pending, &[_]f64{ 10, 20, 30, 40, 50, 60 });
    planes.settle(&.{ true, false, true });
    try testing.expectEqualSlices(f64, &.{ 10, 2, 30, 40, 5, 60 }, planes.committed);
    try testing.expectEqualSlices(f64, &.{ 10, 2, 30, 40, 5, 60 }, planes.pending);
}
