//! Where each lane of a batch keeps its factor, as one word a lane: on the
//! planes the batch shares, in a slot of its own, on trial there, or
//! nowhere yet. The words and the questions asked of them; `root.zig`
//! moves the lanes.
//! Cites: docs/DECISIONS.md K10, K13, K22 and K23.
//!
//! Contents:
//! - `pub const unfactored`, `pub const shared`, `pub const trial`: the states that are no slot.
//! - `pub const no_slot`: a lane that has never had a slot.
//! - `pub fn holdsPlaneLane(epochs: []const u32) bool`
//! - `pub fn planeLaneCount(epochs: []const u32) u64`
//! - `pub fn isOwn(epoch: u32) bool`

const std = @import("std");
const assert = std.debug.assert;

/// A lane with no factor yet.
pub const unfactored: u32 = std.math.maxInt(u32);
/// A lane on the planes' structure.
pub const shared: u32 = std.math.maxInt(u32) - 1;
/// A lane with no factor yet, replaying on the planes to see whether their
/// structure is the one its own first factor would choose.
pub const trial: u32 = std.math.maxInt(u32) - 2;

/// In `slot_of_lane`: a lane that has never had a slot of its own.
pub const no_slot: u32 = std.math.maxInt(u32);

/// Whether one of `epochs` is a lane on the planes.
pub fn holdsPlaneLane(epochs: []const u32) bool {
    for (epochs) |epoch| {
        if (epoch == shared or epoch == trial) return true;
    }
    return false;
}

/// The lanes of `epochs` on the planes.
pub fn planeLaneCount(epochs: []const u32) u64 {
    var count: u64 = 0;
    for (epochs) |epoch| count += @intFromBool(epoch == shared or epoch == trial);
    assert(count <= epochs.len);
    return count;
}

/// Whether `epoch` is the slot of `own` holding a lane's factor.
pub fn isOwn(epoch: u32) bool {
    return epoch != unfactored and epoch != shared and epoch != trial;
}

// ---- tests ----

test isOwn {
    // Oracle: by hand. Slots count from zero and never reach the three states; of four
    // lanes, one on the planes and one on trial are there, whatever slot the others hold.
    try std.testing.expect(isOwn(0));
    for ([_]u32{ unfactored, shared, trial }) |state| try std.testing.expect(!isOwn(state));
    const lanes = [_]u32{ 3, shared, unfactored, trial };
    try std.testing.expectEqual(@as(u64, 2), planeLaneCount(&lanes));
    try std.testing.expect(holdsPlaneLane(&lanes));
    try std.testing.expect(!holdsPlaneLane(&.{ 3, unfactored }));
}
