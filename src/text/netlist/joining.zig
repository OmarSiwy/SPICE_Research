//! Which cards of a deck share a batch of the engine: the prepared cards and
//! how many devices each has in; per card its group, or none, out. A kernel
//! evaluates transistors of any of its cards side by side, and every walk of
//! the engine over its batches is as long as there are batches, so cards of
//! less than a vector of transistors go together. Which do changes no
//! answer: whatever goes by an order goes by the cards' (`core.circuit.Part`).
//! Cites: docs/DECISIONS.md UC2.
//!
//! Contents:
//! - `pub const Group = struct`: cards in one batch.
//! - `pub const Joining = struct`: the group of every card.
//! - `pub fn of(arena: Allocator, cards: []const Card, counts: []const u64) Allocator.Error!Joining`
//! - `pub fn named(kept: Allocator, circuit: *const core.circuit.Circuit, counts: []const u64, last: [3]bool, lists: []const std.ArrayList([]const u8), part_of: []usize) Allocator.Error![]const []const []const u8`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const Card = @import("cards.zig").Card;
const Model = @import("cards.zig").Model;
const none = @import("../reader/outline.zig").none;

/// Cards of one kernel in one batch, and their devices together. `joint`: the batch, once the first of them opened it.
pub const Group = struct { instances: u32 = 0, joint: ?core.circuit.BatchId = null };

/// Per card its row of `groups`, `none` for one with a batch of its own.
pub const Joining = struct { of: []const u32, groups: []Group };

/// The transistors of a card from which it has a batch of its own: a vector of the widest width.
const whole = 8;

/// Groups `cards`, of which `counts` says how many devices each has. Cards of one `.model` differ in few of a kernel's
/// constants, so they go together where they fill a vector; what is left over of all models of a kernel goes together too.
pub fn of(arena: Allocator, cards: []const Card, counts: []const u64) Allocator.Error!Joining {
    const Key = struct { kernel: device.Kind, model: ?*const Model };
    const groups_of = try arena.alloc(u32, cards.len);
    @memset(groups_of, none);
    const keys = try arena.alloc(?Key, cards.len);
    var devices: std.AutoHashMapUnmanaged(Key, u64) = .empty;
    for (cards, counts, keys) |*card, count, *key| {
        key.* = null;
        if (count == 0 or count >= whole) continue;
        // Apart: a `continue` inside what `key` is set to would leave it set.
        const kernel = card.joins orelse continue;
        key.* = .{ .kernel = kernel, .model = card.model };
        (try devices.getOrPutValue(arena, key.*.?, 0)).value_ptr.* += count;
    }
    var tally: std.AutoHashMapUnmanaged(Key, struct { cards: u32, group: u32 }) = .empty;
    for (keys) |*key| if (key.*) |*own| {
        if (devices.get(own.*).? < whole) own.model = null;
        (try tally.getOrPutValue(arena, own.*, .{ .cards = 0, .group = none })).value_ptr.cards += 1;
    };
    var groups: std.ArrayList(Group) = .empty;
    for (keys, counts, groups_of) |key, count, *group| {
        const own = tally.getPtr(key orelse continue).?;
        if (own.cards < 2) continue;
        if (own.group == none) {
            own.group = @intCast(groups.items.len);
            try groups.append(arena, .{});
        }
        group.* = own.group;
        groups.items[own.group].instances += @intCast(count);
    }
    return .{ .of = groups_of, .groups = groups.items };
}

/// Per batch of `circuit` the names of its devices, from `lists`: one a card, of which `counts` says how many devices it
/// has, then one each of `last`, where there are any. The circuit's parts were opened in that order; `part_of` receives the part of every
/// list that has one, and for a card that no device has the number of the next one's: ask `counts` before it is used. A list is empty where nobody asked for names.
pub fn named(kept: Allocator, circuit: *const core.circuit.Circuit, counts: []const u64, last: [3]bool, lists: []const std.ArrayList([]const u8), part_of: []usize) Allocator.Error![]const []const []const u8 {
    const devices = try kept.alloc([]const []const u8, circuit.batches.len);
    @memset(devices, &.{});
    var opened: usize = 0;
    for (lists, part_of, 0..) |list, *at, row| {
        at.* = opened;
        if (!(if (row < counts.len) counts[row] > 0 else last[row - counts.len])) continue;
        const part = circuit.parts[opened];
        const batch = circuit.batches[part.batch];
        opened += 1;
        if (batch.parts.len == 1) {
            devices[part.batch] = list.items;
        } else if (list.items.len > 0) {
            if (devices[part.batch].len == 0) devices[part.batch] = try kept.alloc([]const u8, batch.instance_count);
            @memcpy(@constCast(devices[part.batch])[part.first..][0..part.count], list.items);
        }
    }
    std.debug.assert(opened == circuit.parts.len);
    return devices;
}
