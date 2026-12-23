//! Numbers in, the least of them out: a binary heap. The rows still to be
//! eliminated from one in the making, and the rows of a part that are ready to follow.
//! Cites: Williams, "Algorithm 232: Heapsort", Commun. ACM 7(6), 1964.
//!
//! Contents:
//! - `pub const Heap = struct`: the heap, empty by default.
//!     - `pub fn push(heap: *Heap, gpa: Allocator, step: u32) Allocator.Error!void`
//!     - `pub fn pop(heap: *Heap) ?u32`

const std = @import("std");
const Allocator = std.mem.Allocator;

/// The numbers put in and not yet taken out. Its list is the caller's to free.
pub const Heap = struct {
    items: std.ArrayList(u32) = .empty,

    /// Adds `step`.
    pub fn push(heap: *Heap, gpa: Allocator, step: u32) Allocator.Error!void {
        try heap.items.append(gpa, step);
        const all = heap.items.items;
        var at = all.len - 1;
        while (at > 0) {
            const parent = (at - 1) / 2;
            if (all[parent] <= all[at]) break;
            std.mem.swap(u32, &all[parent], &all[at]);
            at = parent;
        }
    }

    /// Takes the least out; null when there is none.
    pub fn pop(heap: *Heap) ?u32 {
        const last = heap.items.pop() orelse return null;
        const all = heap.items.items;
        if (all.len == 0) return last;
        const least = all[0];
        all[0] = last;
        var at: usize = 0;
        while (true) {
            var child = 2 * at + 1;
            if (child >= all.len) break;
            if (child + 1 < all.len and all[child + 1] < all[child]) child += 1;
            if (all[at] <= all[child]) break;
            std.mem.swap(u32, &all[at], &all[child]);
            at = child;
        }
        return least;
    }
};
