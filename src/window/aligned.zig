//! An allocator that starts every allocation on a cache line: the child
//! allocator's, its alignments raised. A lane's planes, written by one core
//! and read by others, then share no line with a neighbour's, and a full
//! vector load never crosses one at a plane's start.
//! Cites nothing: it wraps `std.mem.Allocator`.
//!
//! Contents:
//! - `pub const LineAligned = struct`: the wrapper.
//!     - `pub fn allocator(aligned: *const LineAligned) Allocator`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

/// `child`, every allocation at least 64-byte aligned. Whatever is
/// allocated through it is freed through one over the same child.
pub const LineAligned = struct {
    child: Allocator,

    /// The allocator; `aligned` must outlive its use.
    pub fn allocator(aligned: *const LineAligned) Allocator {
        return .{ .ptr = @constCast(aligned), .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    // ---- private ----

    const line: Alignment = .@"64";

    fn childOf(context: *anyopaque) Allocator {
        const aligned: *const LineAligned = @ptrCast(@alignCast(context));
        return aligned.child;
    }

    fn alloc(context: *anyopaque, len: usize, alignment: Alignment, return_address: usize) ?[*]u8 {
        return childOf(context).rawAlloc(len, alignment.max(line), return_address);
    }

    fn resize(context: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, return_address: usize) bool {
        return childOf(context).rawResize(memory, alignment.max(line), new_len, return_address);
    }

    fn remap(context: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, return_address: usize) ?[*]u8 {
        return childOf(context).rawRemap(memory, alignment.max(line), new_len, return_address);
    }

    fn free(context: *anyopaque, memory: []u8, alignment: Alignment, return_address: usize) void {
        childOf(context).rawFree(memory, alignment.max(line), return_address);
    }
};

// ---- tests ----

test LineAligned {
    // Oracle: the addresses, and the testing allocator, which checks that a block is freed
    // with the alignment it was made with.
    const aligned: LineAligned = .{ .child = std.testing.allocator };
    const gpa = aligned.allocator();
    for (1..40) |len| {
        const plane = try gpa.alloc(f64, len);
        defer gpa.free(plane);
        try std.testing.expect(std.mem.isAligned(@intFromPtr(plane.ptr), 64));
        assert(plane.len == len);
    }
}
