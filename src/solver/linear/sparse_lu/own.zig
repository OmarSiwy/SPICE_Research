//! The lanes of a batch on factors of their own, whose pivot sequence is not
//! the planes': each replayed alone at width 1, and kept in the slot the lane
//! was first given. `root.zig` decides which lane is one.
//! Cites: docs/DECISIONS.md K10, K13 and K26.
//!
//! Contents:
//! - `pub fn replayEach(numeric: anytype, values: @TypeOf(numeric.*).Values, pivoting: Pivoting) u64`
//! - `pub fn keep(numeric: anytype, gpa: Allocator, lane: u32, fresh: anytype) Allocator.Error!void`
//! - `pub fn bySupernodes(structure: *const Symbolic) bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const digits = @import("../digits.zig");
const element = @import("element.zig");
const epoch_states = @import("epoch.zig");
const front = @import("front.zig");
const replay = @import("replay.zig");
const strained = @import("strained.zig");
const Pivoting = @import("pivot.zig").Pivoting;
const Symbolic = @import("symbolic.zig").Symbolic;
const Lanes = core.lanes.Lanes;
const isOwn = epoch_states.isOwn;
const no_slot = epoch_states.no_slot;

/// Each lane on a factor of its own replayed alone at width 1, its
/// singular flag set by the replay. One whose last factor had a pivot under
/// `pivtol` is replayed without that floor and asked for its digits again; once
/// every pivot passes the floor it goes back to a fresh factor under it.
/// Returns the pairs done.
pub fn replayEach(numeric: anytype, values: @TypeOf(numeric.*).Values, pivoting: Pivoting) u64 {
    const One = element.Of(Lanes(f64, 1), @TypeOf(numeric.*).Plane);
    const lanes = numeric.lane_count;
    var pairs: u64 = 0;
    for (numeric.epoch_of_lane, numeric.singular, 0..) |epoch, *singular, lane| {
        if (!isOwn(epoch)) continue;
        const own = &numeric.own.items[epoch];
        const small = numeric.small_unknown[lane] != digits.none;
        const absolute = if (small) 0 else pivoting.absolute;
        for (0..own.symbolic.step_of_slot.len) |slot| One.store(own.values, slot, One.load(values, laneIndex(slot, lane, lanes)));
        const planes = .{ .lower = own.lower, .upper = own.upper, .diagonal = own.diagonal, .work = element.range(own.work, 0, own.symbolic.n) };
        const condition = numeric.condition[lane..][0..1];
        const growth = numeric.growth[lane..][0..1];
        singular.* = if (bySupernodes(&own.symbolic))
            replay.refactorSupernodes(Lanes(f64, 1), &own.symbolic, own.values, planes, condition, growth, own.symbolic.n, 1, 0, pivoting.relative, absolute)
        else
            replay.refactorLanes(Lanes(f64, 1), &own.symbolic, own.values, planes, condition, growth, own.symbolic.n, 1, 0, pivoting.relative, absolute);
        pairs += own.symbolic.counts.pairs;
        if (small) {
            numeric.small_unknown[lane] = if (singular.*) digits.none else strained.unknownUnder(own, pivoting.absolute);
            singular.* = numeric.small_unknown[lane] == digits.none or !strained.stands(own);
            if (singular.*) numeric.small_unknown[lane] = digits.none;
        }
    }
    assert(pairs <= std.math.maxInt(u64) / 2);
    return pairs;
}

/// Makes `fresh`, taken over, the factor of lane `lane`, in the lane's own
/// slot. Errors: `OutOfMemory`, with `fresh` freed.
pub fn keep(numeric: anytype, gpa: Allocator, lane: u32, fresh: anytype) Allocator.Error!void {
    const slot = &numeric.slot_of_lane[lane];
    if (slot.* != no_slot) {
        numeric.own.items[slot.*].deinit(gpa);
        numeric.own.items[slot.*] = fresh;
    } else {
        numeric.own.append(gpa, fresh) catch |err| {
            var unkept = fresh;
            unkept.deinit(gpa);
            return err;
        };
        slot.* = @intCast(numeric.own.items.len - 1);
    }
    numeric.epoch_of_lane[lane] = slot.*;
}

/// Whether the host replays `structure` by supernode runs: where a
/// supernode is at least `front.wide_supernode` steps wide, so the run
/// kernel repays its staging; elsewhere the column walk, in step order.
/// Both give the same bits.
pub fn bySupernodes(structure: *const Symbolic) bool {
    return structure.counts.widest_supernode >= front.wide_supernode;
}
