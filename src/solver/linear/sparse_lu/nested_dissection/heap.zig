//! The priority queue of the Fiduccia-Mattheyses passes: vertices in, the
//! vertex with the largest gain out, with any queued vertex's gain changed
//! or the vertex taken out in O(log n). A binary max-heap with each
//! vertex's slot kept beside it. Ties leave in an order fixed by the
//! sequence of calls, so a pass is deterministic.
//! Cites: METIS 5 `rpq` (GKlib `gk_mkpqueue.h`), design only: insert,
//! delete, update, see the top, get the top.
//!
//! Contents:
//! - `pub const Heap = struct`: the queue, sized once for a capacity of vertices.
//!     - `pub fn init(arena: Allocator, capacity: u32) Allocator.Error!Heap`
//!     - `pub fn reset(heap: *Heap) void`
//!     - `pub fn insert(heap: *Heap, vertex: u32, key: i64) void`
//!     - `pub fn remove(heap: *Heap, vertex: u32) void`
//!     - `pub fn update(heap: *Heap, vertex: u32, key: i64) void`
//!     - `pub fn top(heap: *const Heap) ?u32`
//!     - `pub fn topKey(heap: *const Heap) i64`
//!     - `pub fn pop(heap: *Heap) ?u32`
//!     - `pub fn contains(heap: *const Heap, vertex: u32) bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

/// A max-heap of vertices below `capacity`, keyed by gain. `slot_of[v]` is
/// `v`'s index in `vertices`, or `absent`; `keys[i]` is the key of `vertices[i]`.
pub const Heap = struct {
    vertices: []u32,
    keys: []i64,
    slot_of: []u32,
    count: u32,

    /// An empty heap for vertices below `capacity`, from `arena`.
    pub fn init(arena: Allocator, capacity: u32) Allocator.Error!Heap {
        const heap: Heap = .{
            .vertices = try arena.alloc(u32, capacity),
            .keys = try arena.alloc(i64, capacity),
            .slot_of = try arena.alloc(u32, capacity),
            .count = 0,
        };
        @memset(heap.slot_of, absent);
        return heap;
    }

    /// Empties the heap in O(its count).
    pub fn reset(heap: *Heap) void {
        for (heap.vertices[0..heap.count]) |vertex| heap.slot_of[vertex] = absent;
        heap.count = 0;
    }

    /// Queues `vertex` with `key`. Asserts that it is not queued.
    pub fn insert(heap: *Heap, vertex: u32, key: i64) void {
        assert(heap.slot_of[vertex] == absent);
        assert(heap.count < heap.vertices.len);
        heap.vertices[heap.count] = vertex;
        heap.keys[heap.count] = key;
        heap.slot_of[vertex] = heap.count;
        heap.count += 1;
        heap.siftUp(heap.count - 1);
    }

    /// Takes `vertex` out. Asserts that it is queued.
    pub fn remove(heap: *Heap, vertex: u32) void {
        const slot = heap.slot_of[vertex];
        assert(slot != absent);
        heap.slot_of[vertex] = absent;
        heap.count -= 1;
        if (slot == heap.count) return;
        const key = heap.keys[slot];
        heap.place(slot, heap.vertices[heap.count], heap.keys[heap.count]);
        if (heap.keys[slot] > key) heap.siftUp(slot) else heap.siftDown(slot);
    }

    /// Gives the queued `vertex` the key `key`. Asserts that it is queued.
    pub fn update(heap: *Heap, vertex: u32, key: i64) void {
        const slot = heap.slot_of[vertex];
        assert(slot != absent);
        const old = heap.keys[slot];
        heap.keys[slot] = key;
        if (key > old) heap.siftUp(slot) else if (key < old) heap.siftDown(slot);
    }

    /// The vertex with the largest key, or null when empty.
    pub fn top(heap: *const Heap) ?u32 {
        return if (heap.count == 0) null else heap.vertices[0];
    }

    /// The largest key. Asserts that the heap is not empty.
    pub fn topKey(heap: *const Heap) i64 {
        assert(heap.count > 0);
        return heap.keys[0];
    }

    /// Takes out and returns the vertex with the largest key, or null when empty.
    pub fn pop(heap: *Heap) ?u32 {
        const vertex = heap.top() orelse return null;
        heap.remove(vertex);
        return vertex;
    }

    /// Whether `vertex` is queued.
    pub fn contains(heap: *const Heap, vertex: u32) bool {
        return heap.slot_of[vertex] != absent;
    }

    // ---- private ----

    fn place(heap: *Heap, slot: u32, vertex: u32, key: i64) void {
        heap.vertices[slot] = vertex;
        heap.keys[slot] = key;
        heap.slot_of[vertex] = slot;
    }

    fn siftUp(heap: *Heap, start: u32) void {
        var slot = start;
        const vertex = heap.vertices[slot];
        const key = heap.keys[slot];
        while (slot > 0) {
            const parent = (slot - 1) / 2;
            if (heap.keys[parent] >= key) break;
            heap.place(slot, heap.vertices[parent], heap.keys[parent]);
            slot = parent;
        }
        heap.place(slot, vertex, key);
    }

    fn siftDown(heap: *Heap, start: u32) void {
        var slot = start;
        const vertex = heap.vertices[slot];
        const key = heap.keys[slot];
        while (true) {
            const left = 2 * slot + 1;
            if (left >= heap.count) break;
            const right = left + 1;
            const child = if (right < heap.count and heap.keys[right] > heap.keys[left]) right else left;
            if (heap.keys[child] <= key) break;
            heap.place(slot, heap.vertices[child], heap.keys[child]);
            slot = child;
        }
        heap.place(slot, vertex, key);
    }
};

/// No slot: the vertex is not queued.
const absent: u32 = std.math.maxInt(u32);

// ---- tests ----

test "the heap gives vertices back largest key first, through updates and removals" {
    // Oracle: a model, a plain array of (vertex, key) searched linearly for its
    // largest key, driven by the same random sequence of inserts, updates,
    // removals and pops.
    const gpa = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const capacity = 64;
    var heap: Heap = try .init(arena.allocator(), capacity);
    var model: [capacity]?i64 = @splat(null);
    var prng: std.Random.DefaultPrng = .init(7);
    const random = prng.random();
    for (0..4000) |_| {
        const vertex = random.uintLessThan(u32, capacity);
        const key = random.intRangeAtMost(i64, -20, 20);
        switch (random.uintLessThan(u8, 4)) {
            0 => if (model[vertex] == null) {
                heap.insert(vertex, key);
                model[vertex] = key;
            },
            1 => if (model[vertex] != null) {
                heap.update(vertex, key);
                model[vertex] = key;
            },
            2 => if (model[vertex] != null) {
                heap.remove(vertex);
                model[vertex] = null;
            },
            else => {
                var largest: ?i64 = null;
                for (model) |entry| if (entry) |value| {
                    largest = if (largest) |best| @max(best, value) else value;
                };
                const popped = heap.pop();
                try std.testing.expectEqual(largest == null, popped == null);
                if (popped) |got| {
                    try std.testing.expectEqual(largest.?, model[got].?);
                    model[got] = null;
                }
            },
        }
        for (model, 0..) |entry, at| try std.testing.expectEqual(entry != null, heap.contains(@intCast(at)));
    }
    heap.reset();
    try std.testing.expectEqual(@as(?u32, null), heap.top());
}
