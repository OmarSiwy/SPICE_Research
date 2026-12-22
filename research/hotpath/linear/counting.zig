//! An allocator that counts: every call passes to a backing allocator, and
//! the calls, bytes and live peak are kept, with a tally per return address
//! (symbolised outside, `addr2line`). Safe on several workers.
//!
//! Contents:
//! - `pub const Counting = struct`
//!     - `pub fn allocator(counting: *Counting) Allocator`
//!     - `pub fn report(counting: *const Counting, limit: u32) void`: the busiest call sites, printed.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

pub const Counting = struct {
    backing: Allocator,
    calls: std.atomic.Value(u64) = .init(0),
    resizes: std.atomic.Value(u64) = .init(0),
    bytes: std.atomic.Value(u64) = .init(0),
    live: std.atomic.Value(u64) = .init(0),
    peak: std.atomic.Value(u64) = .init(0),
    addresses: [slots]std.atomic.Value(usize) = @splat(.init(0)),
    counts: [slots]std.atomic.Value(u64) = @splat(.init(0)),
    volumes: [slots]std.atomic.Value(u64) = @splat(.init(0)),

    const slots = 4096;

    pub fn allocator(counting: *Counting) Allocator {
        return .{ .ptr = counting, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    pub fn report(counting: *const Counting, limit: u32) void {
        for (0..slots) |slot| {
            const count = counting.counts[slot].load(.monotonic);
            if (count < limit) continue;
            std.debug.print("site\t0x{x}\t{d}\t{d}\n", .{ counting.addresses[slot].load(.monotonic), count, counting.volumes[slot].load(.monotonic) });
        }
    }

    // ---- private ----

    fn tally(counting: *Counting, address: usize, len: usize) void {
        _ = counting.calls.fetchAdd(1, .monotonic);
        _ = counting.bytes.fetchAdd(len, .monotonic);
        const now = counting.live.fetchAdd(len, .monotonic) + len;
        _ = counting.peak.fetchMax(now, .monotonic);
        var slot = (address *% 0x9e3779b97f4a7c15) >> 52;
        for (0..slots) |_| {
            const held = counting.addresses[slot].load(.monotonic);
            if (held == address or (held == 0 and counting.addresses[slot].cmpxchgStrong(0, address, .monotonic, .monotonic) == null)) {
                _ = counting.counts[slot].fetchAdd(1, .monotonic);
                _ = counting.volumes[slot].fetchAdd(len, .monotonic);
                return;
            }
            slot = (slot + 1) % slots;
        }
    }

    fn alloc(context: *anyopaque, len: usize, alignment: Alignment, address: usize) ?[*]u8 {
        const counting: *Counting = @ptrCast(@alignCast(context));
        counting.tally(address, len);
        return counting.backing.rawAlloc(len, alignment, address);
    }

    fn resize(context: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, address: usize) bool {
        const counting: *Counting = @ptrCast(@alignCast(context));
        _ = counting.resizes.fetchAdd(1, .monotonic);
        if (!counting.backing.rawResize(memory, alignment, new_len, address)) return false;
        counting.move(memory.len, new_len);
        return true;
    }

    fn remap(context: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, address: usize) ?[*]u8 {
        const counting: *Counting = @ptrCast(@alignCast(context));
        _ = counting.resizes.fetchAdd(1, .monotonic);
        const moved = counting.backing.rawRemap(memory, alignment, new_len, address) orelse return null;
        counting.move(memory.len, new_len);
        return moved;
    }

    fn free(context: *anyopaque, memory: []u8, alignment: Alignment, address: usize) void {
        const counting: *Counting = @ptrCast(@alignCast(context));
        _ = counting.live.fetchSub(memory.len, .monotonic);
        counting.backing.rawFree(memory, alignment, address);
    }

    fn move(counting: *Counting, from: usize, to: usize) void {
        const now = counting.live.fetchAdd(to -% from, .monotonic) +% (to -% from);
        _ = counting.peak.fetchMax(now, .monotonic);
    }
};
