//! The memory a session keeps between its runs: the system's allocator in,
//! an allocator out whose blocks stay mapped from one run to the next. A
//! run cuts its pieces off the blocks in the order it asks for them, and
//! `settle` starts the next run at the first block again, so an equal run
//! finds every piece where the last one had it: it touches no new page and
//! asks the system for nothing. A piece is a power of two long, so that a
//! freed one serves the next request of its size and a growing list grows in
//! place. Which bytes a run is given never decides its answer.
//! Cites: the owner's plan, step 2 ("one arena a lifetime, kept between
//! batches"); docs/DECISIONS.md KM1.
//!
//! Contents:
//! - `pub const Memory = struct`: the blocks, and what of them is in use.
//!     - `pub fn init(system: Allocator, io: std.Io) Memory`
//!     - `pub fn deinit(memory: *Memory) void`
//!     - `pub fn allocator(memory: *Memory) Allocator`
//!     - `pub fn settle(memory: *Memory) void`

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;
const testing = std.testing;

/// Made once by whoever calls `run` more than once, and used by any number
/// of threads and runs at a time.
pub const Memory = struct {
    system: Allocator,
    io: std.Io,
    mutex: std.Io.Mutex = .init,
    blocks: [blocks_max][]align(huge_page) u8 = undefined,
    block_count: u32 = 0,
    /// The block pieces are cut from, and where in it the next one starts.
    current: u32 = 0,
    end: usize = 0,
    /// Up to where the first block's pages are in place (`place`).
    placed: usize = 0,
    /// The freed pieces of each length, the last freed first.
    freed: [class_count]?*Piece = @splat(null),
    /// Pieces handed out and not freed.
    live: usize = 0,

    /// Holds nothing yet. `system` and `io` must outlive the memory; only
    /// blocks are asked of `system`, one thread at a time.
    pub fn init(system: Allocator, io: std.Io) Memory {
        return .{ .system = system, .io = io };
    }

    /// Gives every block back. Asserts that nothing cut from them is in use.
    pub fn deinit(memory: *Memory) void {
        assert(memory.live == 0);
        memory.release();
        memory.* = undefined;
    }

    /// The allocator to give a run. `memory` must not move while it is in use.
    pub fn allocator(memory: *Memory) Allocator {
        return .{ .ptr = memory, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    /// Between two runs, also after one that failed: the next starts at the
    /// first block again. The blocks are given back when what was used since
    /// the last call is under a quarter of them. Asserts that nothing cut
    /// from them is in use, so results that live here are freed first.
    pub fn settle(memory: *Memory) void {
        assert(memory.live == 0);
        const held = lengthOf(memory.blocks[0..memory.block_count]);
        const used = lengthOf(memory.blocks[0..memory.current]) + memory.end;
        assert(used <= held);
        if (held > huge_page and used < held / kept_max) memory.release();
        memory.current = 0;
        memory.end = 0;
        memory.freed = @splat(null);
    }

    // ---- private ----

    /// What a freed piece holds.
    const Piece = struct { next: ?*Piece };

    fn release(memory: *Memory) void {
        for (memory.blocks[0..memory.block_count]) |block| memory.system.free(block);
        memory.block_count = 0;
    }

    fn lengthOf(blocks: []const []align(huge_page) u8) usize {
        var total: usize = 0;
        for (blocks) |block| total += block.len;
        return total;
    }

    /// The class of a piece that holds `len` bytes at `alignment`: its length is `piece_min << class`.
    fn classOf(len: usize, alignment: Alignment) ?usize {
        assert(len > 0);
        const needed = @max(len, alignment.toByteUnits(), piece_min);
        if (needed > piece_max or alignment.toByteUnits() > page) return null;
        return std.math.log2_int_ceil(usize, needed) - std.math.log2_int(usize, piece_min);
    }

    fn alloc(context: *anyopaque, len: usize, alignment: Alignment, _: usize) ?[*]u8 {
        const memory: *Memory = @ptrCast(@alignCast(context));
        const class = classOf(len, alignment) orelse return null;
        memory.mutex.lockUncancelable(memory.io);
        defer memory.mutex.unlock(memory.io);
        const piece: [*]u8 = if (memory.freed[class]) |head| again: {
            memory.freed[class] = head.next;
            break :again @ptrCast(head);
        } else memory.cut(@as(usize, piece_min) << @intCast(class)) orelse return null;
        assert(alignment.check(@intFromPtr(piece)));
        memory.live += 1;
        return piece;
    }

    /// The next `len` bytes of the blocks, a new block when no kept one has them.
    fn cut(memory: *Memory, len: usize) ?[*]u8 {
        assert(std.math.isPowerOfTwo(len));
        while (memory.current < memory.block_count) : (memory.current += 1) {
            const block = memory.blocks[memory.current];
            const at = std.mem.alignForward(usize, memory.end, @min(len, page));
            if (at + len <= block.len) {
                memory.end = at + len;
                memory.place();
                return block.ptr + at;
            }
            if (memory.current + 1 == memory.block_count) break;
            memory.end = 0;
        }
        if (memory.block_count == blocks_max) return null;
        const longest = std.mem.alignForward(usize, @max(len, lengthOf(memory.blocks[0..memory.block_count])), huge_page);
        const block = memory.system.alignedAlloc(u8, .fromByteUnits(huge_page), longest) catch return null;
        // Whole huge pages, of nobody else's memory. A kernel without them, or one that refuses, leaves it as it was. A first block of
        // one has small ones (`place`).
        const small = memory.block_count == 0 and longest == huge_page;
        if (builtin.os.tag == .linux and !small) std.posix.madvise(block.ptr, block.len, std.os.linux.MADV.HUGEPAGE) catch {};
        memory.placed = if (small) 0 else longest;
        memory.current = memory.block_count;
        memory.blocks[memory.current] = block;
        memory.block_count += 1;
        memory.end = len;
        memory.place();
        return block.ptr;
    }

    /// Has the kernel put the pages of a first block of small ones in place up to what is cut from it, twice as many each time: it
    /// clears a huge page whole at its first touch, 60 to 100 us where a small circuit runs for 200 and uses 50 KB, and a fault for each
    /// small one costs a run of 500 KB more than that. A kernel that cannot leaves them to fault.
    fn place(memory: *Memory) void {
        if (memory.current > 0 or memory.end <= memory.placed) return;
        const block = memory.blocks[0];
        const until = @min(block.len, std.mem.alignForward(usize, @max(memory.end, 2 * memory.placed, placed_min), page));
        if (builtin.os.tag == .linux) std.posix.madvise(@alignCast(block.ptr + memory.placed), until - memory.placed, populate_write) catch {};
        memory.placed = until;
    }

    fn resize(_: *anyopaque, bytes: []u8, alignment: Alignment, new_len: usize, _: usize) bool {
        return classOf(new_len, alignment) == classOf(bytes.len, alignment).?;
    }

    fn remap(context: *anyopaque, bytes: []u8, alignment: Alignment, new_len: usize, address: usize) ?[*]u8 {
        return if (resize(context, bytes, alignment, new_len, address)) bytes.ptr else null;
    }

    fn free(context: *anyopaque, bytes: []u8, alignment: Alignment, _: usize) void {
        const memory: *Memory = @ptrCast(@alignCast(context));
        const class = classOf(bytes.len, alignment).?;
        const piece: *Piece = @ptrCast(@alignCast(bytes.ptr));
        memory.mutex.lockUncancelable(memory.io);
        defer memory.mutex.unlock(memory.io);
        assert(memory.live > 0);
        piece.next = memory.freed[class];
        memory.freed[class] = piece;
        memory.live -= 1;
    }
};

/// Shortest piece: a cache line, so that no two workers' pieces share one.
const piece_min = 64;
/// The least of a first block that is put in place at once.
const placed_min = 64 << 10;
/// Linux's `MADV_POPULATE_WRITE`, of 5.14 on, which the standard library does not name.
const populate_write = 23;
/// The most alignment a request may ask for.
const page = 4096;
/// How a block is aligned, what it is a multiple of, and the shortest one, which is never given back between runs: the
/// kernel maps so much at once, and a processor finds it by one entry of its table.
const huge_page = 2 << 20;
/// Longest piece: past any address space's reach.
const piece_max = 1 << 47;
const class_count = std.math.log2_int(usize, piece_max / piece_min) + 1;
/// A block is at least as long as all before it together, so this many pass `piece_max`.
const blocks_max = 32;
/// A run that needs less than one part in this many gives the blocks back.
const kept_max = 4;

// ---- tests ----

test "requests of every size and alignment keep their bytes while others come and go" {
    // Oracle: a plain model that remembers what it wrote where; two live pieces that overlapped would lose bytes.
    var memory: Memory = .init(testing.allocator, testing.io);
    defer memory.deinit();
    const gpa = memory.allocator();
    var random_state: std.Random.DefaultPrng = .init(5);
    const random = random_state.random();
    for (0..3) |_| {
        var lists: [40]std.ArrayList(u8) = @splat(.empty);
        for (0..4000) |step| {
            const which = random.uintLessThan(usize, lists.len);
            const list = &lists[which];
            for (list.items) |byte| try testing.expectEqual(@as(u8, @intCast(which)), byte);
            if (random.uintLessThan(u32, 4) == 0) list.clearAndFree(gpa) else try list.appendNTimes(gpa, @intCast(which), random.uintLessThan(usize, 3000));
            const alignment: Alignment = @fromBackingInt(@intCast(step % 13));
            const line = (gpa.rawAlloc(1 + step % 700, alignment, 0) orelse return error.OutOfMemory)[0 .. 1 + step % 700];
            try testing.expect(alignment.check(@intFromPtr(line.ptr)));
            @memset(line, 0xff);
            gpa.rawFree(line, alignment, 0);
        }
        for (&lists) |*list| list.deinit(gpa);
        memory.settle();
    }
}

test "an equal run is given the same addresses and asks the system for nothing; one that needs far less gives the blocks back" {
    // Oracle: the addresses of the first run, and the test allocator, which fails the test for a block kept too long.
    var memory: Memory = .init(testing.allocator, testing.io);
    defer memory.deinit();
    const gpa = memory.allocator();
    const lengths = [_]usize{ 100, 3 << 20, 5000, 700_000, 9 << 20, 64, 2 << 20 };
    var addresses: [lengths.len]usize = undefined;
    for (0..3) |repeat| {
        const blocks = memory.block_count;
        var pieces: [lengths.len][]u8 = undefined;
        for (lengths, &pieces, &addresses) |len, *piece, *address| {
            piece.* = try gpa.alloc(u8, len);
            if (repeat > 0) try testing.expectEqual(address.*, @intFromPtr(piece.ptr));
            address.* = @intFromPtr(piece.ptr);
        }
        for (pieces) |piece| gpa.free(piece);
        memory.settle();
        if (repeat > 0) try testing.expectEqual(blocks, memory.block_count);
    }
    try testing.expect(memory.block_count > 1);
    gpa.free(try gpa.alloc(u8, 1000));
    memory.settle();
    try testing.expectEqual(@as(u32, 0), memory.block_count);
    // The smallest block is kept however little a run needs.
    for (0..2) |_| {
        gpa.free(try gpa.alloc(u8, 1000));
        memory.settle();
        try testing.expectEqual(@as(u32, 1), memory.block_count);
    }
}

test "a system that refuses a block leaves the memory as it was" {
    // Oracle: the refusal's own rule; the same request succeeds once the system has memory again.
    var failing: std.testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = 0 });
    var memory: Memory = .init(failing.allocator(), testing.io);
    defer memory.deinit();
    try testing.expectError(error.OutOfMemory, memory.allocator().alloc(u8, 10));
    memory.settle();
    failing.fail_index = std.math.maxInt(usize);
    memory.allocator().free(try memory.allocator().alloc(u8, 10));
}
