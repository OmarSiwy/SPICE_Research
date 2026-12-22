//! An allocator that counts its calls: a backing allocator in, the same
//! memory out, and how many allocations were asked for. Resizes in place
//! are not counted: they take no new block. Safe on several workers.
//!
//! Contents:
//! - `pub const Counting = struct`
//!     - `pub fn allocator(counting: *Counting) Allocator`

const std = @import("std");
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

/// Counts the allocations that pass through it to `backing`.
pub const Counting = struct {
    backing: Allocator,
    calls: std.atomic.Value(u64) = .init(0),

    /// The allocator to hand out; `counting` must outlive it.
    pub fn allocator(counting: *Counting) Allocator {
        return .{ .ptr = counting, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    // ---- private ----

    fn alloc(context: *anyopaque, len: usize, alignment: Alignment, address: usize) ?[*]u8 {
        const counting: *Counting = @ptrCast(@alignCast(context));
        _ = counting.calls.fetchAdd(1, .monotonic);
        return counting.backing.rawAlloc(len, alignment, address);
    }

    fn resize(context: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, address: usize) bool {
        const counting: *Counting = @ptrCast(@alignCast(context));
        return counting.backing.rawResize(memory, alignment, new_len, address);
    }

    fn remap(context: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, address: usize) ?[*]u8 {
        const counting: *Counting = @ptrCast(@alignCast(context));
        return counting.backing.rawRemap(memory, alignment, new_len, address);
    }

    fn free(context: *anyopaque, memory: []u8, alignment: Alignment, address: usize) void {
        const counting: *Counting = @ptrCast(@alignCast(context));
        counting.backing.rawFree(memory, alignment, address);
    }
};
