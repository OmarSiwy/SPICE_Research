//! Committed device state: the planes a stateful device reads while it is
//! evaluated, and the copies that make a step undoable. Per lane batch, the
//! committed plane (what every Newton iterate and stage point of a step
//! reads and never writes) and the pending plane (what a device's state
//! update writes at the step's accepted point) in; per-lane acceptance in,
//! the committed plane after the step out. An evaluation sees committed
//! state only through `View`, whose every field is read-only, so a stage
//! point cannot commit; a rejected step discards its pending values, which
//! restores the plane its next attempt starts from. Snapshot and restore are
//! array copies. Entries are a model's state fields over its instances, with
//! the lanes of one entry adjacent (`core.lanes.laneIndex`).
//! Cites: build brief 4.4 (the state protocol: evaluation pure in committed
//! state, commit only on an accepted step, snapshot and restore as array
//! copies) and 4.7 (a stage point never commits, a rejected step restores);
//! VerA 0.23.0 `lib/contract.zig` (`updateState`, `stateCtl(.commit)`,
//! `stateCtl(.revert)`) through the brief.
//!
//! Contents:
//! - `pub const View = struct`: what an evaluation may read of committed state.
//! - `pub const Planes = struct`: the committed and pending planes of one lane batch.
//!     - `pub fn init(gpa: Allocator, entry_count: u32, lane_count: u32) Allocator.Error!Planes`
//!     - `pub fn deinit(planes: *Planes, gpa: Allocator) void`
//!     - `pub fn view(planes: *const Planes) View`
//!     - `pub fn commit(planes: *Planes, accepted: []const bool) void`
//!     - `pub fn discard(planes: *Planes, rejected: []const bool) void`
//!     - `pub fn settle(planes: *Planes, accepted: []const bool) void`
//!     - `pub fn snapshot(planes: *const Planes, saved: []f64) void`
//!     - `pub fn restore(planes: *Planes, saved: []const f64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;

/// What a Newton iterate or a stage point may read of committed state: the
/// committed plane, read-only. The integrator hands evaluations this and
/// nothing mutable, which is how "a stage point never commits" is a fact of
/// the types (`tests/compile_fail/stage_commits.zig`).
pub const View = struct {
    /// `committed[laneIndex(entry, lane, lane_count)]`.
    committed: []const f64,
    lane_count: u32,

    comptime {
        // Every pointer a view carries is read-only.
        for (@typeInfo(View).@"struct".field_types) |field| switch (@typeInfo(field)) {
            .pointer => |pointer| assert(pointer.attrs.@"const"),
            else => {},
        };
    }
};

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

    /// Frees both planes. Invalidates every `View` taken from them.
    pub fn deinit(planes: *Planes, gpa: Allocator) void {
        assert(planes.committed.len == planes.pending.len);
        gpa.free(planes.committed);
        gpa.free(planes.pending);
        planes.* = undefined;
    }

    /// The read-only view an evaluation gets. Valid until `deinit`.
    pub fn view(planes: *const Planes) View {
        assert(planes.committed.len % planes.lane_count == 0);
        return .{ .committed = planes.committed, .lane_count = planes.lane_count };
    }

    /// Commits the pending values of every accepted lane; the other lanes
    /// keep their committed values. Called once per accepted step, never at
    /// a stage point. Asserts one flag per lane.
    pub fn commit(planes: *Planes, accepted: []const bool) void {
        copyLanes(planes.committed, planes.pending, accepted, planes.lane_count);
    }

    /// Restores the pending values of every rejected lane from its committed
    /// values, so a rejected step leaves nothing behind. Asserts one flag per lane.
    pub fn discard(planes: *Planes, rejected: []const bool) void {
        copyLanes(planes.pending, planes.committed, rejected, planes.lane_count);
    }

    /// Ends a step for every lane at once: an accepted lane commits its
    /// pending values, every other lane's pending values are set back to
    /// its committed ones, so afterwards the two planes agree on every
    /// lane. Asserts one flag per lane.
    pub fn settle(planes: *Planes, accepted: []const bool) void {
        assert(accepted.len == planes.lane_count);
        planes.commit(accepted);
        @memcpy(planes.pending, planes.committed);
        assert(planes.pending.len == planes.committed.len);
    }

    /// Copies the committed plane into `saved` (a checkpoint).
    /// Asserts that `saved` is as long as the plane.
    pub fn snapshot(planes: *const Planes, saved: []f64) void {
        assert(saved.len == planes.committed.len);
        assert(saved.len % planes.lane_count == 0);
        @memcpy(saved, planes.committed);
    }

    /// Sets both planes to a checkpoint taken by `snapshot`.
    /// Asserts that `saved` is as long as the plane.
    pub fn restore(planes: *Planes, saved: []const f64) void {
        assert(saved.len == planes.committed.len);
        assert(planes.pending.len == planes.committed.len);
        @memcpy(planes.committed, saved);
        @memcpy(planes.pending, saved);
    }
};

// ---- private ----

/// `destination = source` on every lane whose flag is set, entry by entry.
fn copyLanes(destination: []f64, source: []const f64, lanes: []const bool, lane_count: u32) void {
    assert(lanes.len == lane_count);
    assert(destination.len == source.len);
    assert(destination.len % lane_count == 0);
    const entry_count = destination.len / lane_count;
    for (0..entry_count) |entry| {
        for (lanes, 0..) |set, lane| {
            const at = core.lanes.laneIndex(entry, lane, lane_count);
            destination[at] = if (set) source[at] else destination[at];
        }
    }
}

// ---- tests ----

const testing = std.testing;

/// Fills `plane` with values that differ in every entry and lane, offset by `base`.
fn fillDistinct(plane: []f64, base: f64) void {
    for (plane, 0..) |*value, at| value.* = base + @as(f64, @floatFromInt(at)) * 0.25;
}

test "a rejected step restores the committed plane bit for bit, and its next attempt starts from it" {
    // Oracle: a model of the protocol. The committed plane is copied before the
    // step; whatever the step writes to the pending plane, a rejection must leave
    // the committed plane equal to the copy and the pending plane equal to it too.
    const gpa = testing.allocator;
    var planes: Planes = try .init(gpa, 3, 4);
    defer planes.deinit(gpa);
    fillDistinct(planes.committed, 1);
    const before = try gpa.dupe(f64, planes.committed);
    defer gpa.free(before);
    fillDistinct(planes.pending, -7);
    planes.pending[5] = std.math.nan(f64);

    planes.discard(&.{ true, true, true, true });
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(before), std.mem.sliceAsBytes(planes.committed));
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(before), std.mem.sliceAsBytes(planes.pending));
}

test "commit takes the pending values of the accepted lanes only" {
    // Oracle: a hand-worked plane of two entries and three lanes, lane 1 rejected.
    const gpa = testing.allocator;
    var planes: Planes = try .init(gpa, 2, 3);
    defer planes.deinit(gpa);
    @memcpy(planes.committed, &[_]f64{ 1, 2, 3, 4, 5, 6 });
    @memcpy(planes.pending, &[_]f64{ 10, 20, 30, 40, 50, 60 });
    planes.commit(&.{ true, false, true });
    try testing.expectEqualSlices(f64, &.{ 10, 2, 30, 40, 5, 60 }, planes.committed);
    planes.discard(&.{ false, true, false });
    try testing.expectEqualSlices(f64, &.{ 10, 2, 30, 40, 5, 60 }, planes.pending);
}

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

test "a snapshot restored is the committed plane it was taken from" {
    // Oracle: a round trip; the plane between snapshot and restore is overwritten.
    const gpa = testing.allocator;
    var planes: Planes = try .init(gpa, 2, 2);
    defer planes.deinit(gpa);
    fillDistinct(planes.committed, 3);
    var saved: [4]f64 = undefined;
    planes.snapshot(&saved);
    @memcpy(planes.pending, &[_]f64{ 9, 9, 9, 9 });
    planes.commit(&.{ true, true });
    planes.restore(&saved);
    try testing.expectEqualSlices(f64, &saved, planes.committed);
    try testing.expectEqualSlices(f64, &saved, planes.pending);
}

test "a view reads the committed plane and nothing else" {
    // Oracle: the plane itself; the view's slice aliases it, read-only by type.
    const gpa = testing.allocator;
    var planes: Planes = try .init(gpa, 1, 2);
    defer planes.deinit(gpa);
    planes.committed[1] = 4.5;
    const seen = planes.view();
    try testing.expectEqual(@as(f64, 4.5), seen.committed[core.lanes.laneIndex(0, 1, seen.lane_count)]);
    try testing.expect(@typeInfo(@TypeOf(seen.committed)).pointer.attrs.@"const");
}
