//! Numbers that are too many for memory, on a disk. In: a run's points, a block at a time. Out: the same as a slice, of a file that is mapped: whoever reads
//! them reads as ever, and the kernel brings the pages and takes them back. Nobody reads a wave but from its first point to its last, so what was read is let go
//! on the way (`Result.stretches`), and a run holds as much after a billion points as after a million.
//! The files have no name and are gone with the program, however that ends. They lie beside the file the answers go to, whose disk has to have the room anyway.
//! Cites: docs/DECISIONS.md KM12; open(2) (`O_TMPFILE`), statfs(2), madvise(2) (`MADV_DONTNEED` on a mapping of a file: the pages come back from it).
//!
//! Contents:
//! - `pub const Spool = struct`: a place on a disk.
//!     - `pub const block_bytes`: how many go there at a time.
//!     - `pub const rest_max`: what it leaves to others of a disk, or a twentieth of it.
//!     - `pub fn init(gpa: Allocator, io: std.Io, file: ?[]const u8, written: u64) Spool`, `pub fn deinit(spool: *Spool) void`
//!     - `pub fn free(spool: *Spool) ?u64`, `pub fn again(spool: *const Spool) u64`, `pub fn begin(spool: *Spool) ?Stream`
//!     - `pub fn letGo(spool: *Spool, numbers: []const f64) void`, `pub fn giveBack(spool: *Spool, numbers: []const f64) void`
//!     - `pub fn keep(spool: ?*Spool, arena: Allocator, result: Result) Allocator.Error!Result`
//! - `pub const Stream = struct`: numbers on their way there.
//!     - `pub fn write(stream: *Stream, numbers: []const f64) bool`, `pub fn put(stream: *Stream, numbers: []const f64) bool`, `pub fn end(stream: *Stream, last: []const f64) ?[]f64`, `pub fn read(stream: *const Stream, into: []f64) bool`, `pub fn clear(stream: *Stream) void`, `pub fn drop(stream: *Stream) void`

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const linux = std.os.linux;
const testing = std.testing;
const freeMemory = @import("free.zig").freeMemory;
const Result = @import("result.zig").Result;

const page = std.heap.page_size_min;

/// A place on a disk for the points of any number of runs at once. It owns what lies there until it is given back.
pub const Spool = struct {
    gpa: Allocator,
    io: std.Io,
    /// A path in the folder whose disk takes them.
    beside: []const u8,
    /// How many bytes that disk still has to take for each that lies here: the answers' file, none where there is none, and a copy where columns are picked
    /// out of all that are held. A run stops before they have no room.
    written: u64,
    picked: u64 = 1,
    /// What a run has in memory before its points go to the disk: the many that are shorter never touch it. And what results may have there together.
    begins_at: u64 = 16 << 20,
    mutex: std.Io.Mutex = .init,
    mapped: std.ArrayList([]align(page) u8) = .empty,
    /// The bytes that lie here, and those of results that were kept in memory.
    held: std.atomic.Value(u64) = .init(0),
    kept: std.atomic.Value(u64) = .init(0),

    /// Half a second cache, in which it is filled.
    pub const block_bytes = 256 << 10;
    /// A twentieth of a disk is left to others, and no more than this: it may be the system's own, which stands still without room.
    pub const rest_max = 20_000_000_000;
    /// After how many bytes the disk is asked what it has.
    const asked_every = 64 << 20;
    /// Results of fewer bytes stay in memory however many they are: a file each would be more than a process may map.
    const result_min = 1 << 20;

    /// Nothing lies there yet, and no file is made. `file`, null for none, is where the answers go, which takes `written` bytes for each of theirs; the spool borrows its path.
    pub fn init(gpa: Allocator, io: std.Io, file: ?[]const u8, written: u64) Spool {
        // A device has no folder to put anything in.
        const is_file = if (file) |path| (if (std.Io.Dir.cwd().statFile(io, path, .{})) |known| known.kind == .file else |_| true) else false;
        return .{ .gpa = gpa, .io = io, .beside = if (is_file) file.? else "answers", .written = if (is_file) written else 0 };
    }

    /// Gives the disk and the addresses back: no slice of them is read any more.
    pub fn deinit(spool: *Spool) void {
        for (spool.mapped.items) |memory| std.posix.munmap(memory);
        spool.mapped.deinit(spool.gpa);
        spool.* = undefined;
    }

    /// The bytes that its disk has for the points and the answers made of them together, beside what is left to others; null where it takes none.
    pub fn free(spool: *Spool) ?u64 {
        var stream = spool.begin() orelse return null;
        defer stream.drop();
        return freeOn(spool.io, stream.file);
    }

    /// `written` and `picked`.
    pub fn again(spool: *const Spool) u64 {
        return spool.written + spool.picked;
    }

    /// A file for the numbers of one run; null where the system or the folder has none to give.
    pub fn begin(spool: *Spool) ?Stream {
        if (builtin.os.tag != .linux or @sizeOf(usize) != 8) return null;
        var made = std.Io.Dir.cwd().createFileAtomic(spool.io, spool.beside, .{}) catch return null;
        // Where a folder's system has no files without a name this takes the name from it.
        made.file_open = false;
        defer made.deinit(spool.io);
        return .{ .spool = spool, .file = made.file };
    }

    /// Lets go of the memory behind `numbers`, which come back from the disk if they are read again. Of numbers that lie nowhere here it does nothing.
    pub fn letGo(spool: *Spool, numbers: []const f64) void {
        const bytes = std.mem.sliceAsBytes(numbers);
        {
            spool.mutex.lockUncancelable(spool.io);
            defer spool.mutex.unlock(spool.io);
            if (spool.find(bytes) == null) return;
        }
        const first = std.mem.alignBackward(usize, @intFromPtr(bytes.ptr), page);
        const last = std.mem.alignBackward(usize, @intFromPtr(bytes.ptr) + bytes.len, page);
        if (last > first) std.posix.madvise(@ptrFromInt(first), last - first, linux.MADV.DONTNEED) catch {};
    }

    /// Gives the disk back what `numbers` lie in: nobody reads them, or any beside them, again.
    pub fn giveBack(spool: *Spool, numbers: []const f64) void {
        spool.mutex.lockUncancelable(spool.io);
        defer spool.mutex.unlock(spool.io);
        const memory = spool.mapped.swapRemove(spool.find(std.mem.sliceAsBytes(numbers)) orelse return);
        _ = spool.held.fetchSub(memory.len, .monotonic);
        std.posix.munmap(memory);
    }

    /// `result` for as long as `arena` and the spool stand: as it lies there, or copied into `arena`; and there too once many were kept before it.
    pub fn keep(spool: ?*Spool, arena: Allocator, result: Result) Allocator.Error!Result {
        if (result.spool != null) return result;
        var own = result;
        const bytes = @sizeOf(f64) * result.data.len;
        if (spool) |place| if (bytes >= result_min and place.kept.fetchAdd(bytes, .monotonic) >= place.begins_at) if (place.begin()) |made| {
            var stream = made;
            if (!stream.write(result.data)) stream.drop() else if (stream.end(&.{})) |data| {
                own.data, own.spool = .{ data, place };
                return own;
            }
        };
        own.data = try arena.dupe(f64, result.data);
        return own;
    }

    /// Which of `mapped` holds `bytes`. The caller has the lock.
    fn find(spool: *const Spool, bytes: []const u8) ?usize {
        return for (spool.mapped.items, 0..) |memory, at| {
            if (@intFromPtr(bytes.ptr) >= @intFromPtr(memory.ptr) and @intFromPtr(bytes.ptr) + bytes.len <= @intFromPtr(memory.ptr) + memory.len) break at;
        } else null;
    }
};

/// The numbers of one run on their way to the disk. One thread at a time.
pub const Stream = struct {
    spool: *Spool,
    file: std.Io.File,
    /// The bytes written.
    length: u64 = 0,

    /// Puts `numbers` behind those before. False, and nothing is put, where the disk has no room for them, or would then have none for the answers.
    pub fn write(stream: *Stream, numbers: []const f64) bool {
        const spool, const count = .{ stream.spool, @sizeOf(f64) * numbers.len };
        const before = spool.held.load(.monotonic);
        const asks = stream.length == 0 or before / Spool.asked_every != (before + count) / Spool.asked_every;
        if (asks) if (freeOn(spool.io, stream.file)) |free| if (free < count + spool.again() * (before + count)) return false;
        return stream.put(numbers);
    }

    /// `write` of what was reckoned with: a copy of what lies here, a last block.
    pub fn put(stream: *Stream, numbers: []const f64) bool {
        const bytes = std.mem.sliceAsBytes(numbers);
        stream.file.writePositionalAll(stream.spool.io, bytes, stream.length) catch return false;
        stream.length += bytes.len;
        _ = stream.spool.held.fetchAdd(bytes.len, .monotonic);
        return true;
    }

    /// All that was written and behind it `last`, without it where the disk has nothing at all. The spool has the file from now on. Null where it cannot be mapped.
    pub fn end(stream: *Stream, last: []const f64) ?[]f64 {
        defer stream.file.close(stream.spool.io);
        const spool = stream.spool;
        _ = stream.put(last);
        const memory = std.posix.mmap(null, stream.length, .{ .READ = true, .WRITE = true }, .{ .TYPE = .SHARED }, stream.file.handle, 0) catch return null;
        spool.mutex.lockUncancelable(spool.io);
        defer spool.mutex.unlock(spool.io);
        spool.mapped.append(spool.gpa, memory) catch {
            std.posix.munmap(memory);
            return null;
        };
        return std.mem.bytesAsSlice(f64, memory);
    }

    /// Reads the first of what was written back into `into`; false where the disk does not give them.
    pub fn read(stream: *const Stream, into: []f64) bool {
        const bytes = std.mem.sliceAsBytes(into);
        return (stream.file.readPositionalAll(stream.spool.io, bytes, 0) catch 0) == bytes.len;
    }

    /// Begins anew: what was written is nobody's.
    pub fn clear(stream: *Stream) void {
        _ = stream.spool.held.fetchSub(stream.length, .monotonic);
        stream.length = 0;
    }

    /// Ends without an answer.
    pub fn drop(stream: *Stream) void {
        stream.clear();
        stream.file.close(stream.spool.io);
    }
};

/// What `statfs` says of a file's disk, where a word has 64 bits.
const Disk = extern struct { kind: usize, block: usize, blocks: u64, free: u64, open: u64, files: u64, rest: [9]usize };

// ---- private ----

/// The bytes that the disk of `file` has free for whoever runs this beside what is left to others, and where that is memory no more than that has; null where nobody says.
fn freeOn(io: std.Io, file: std.Io.File) ?u64 {
    const in_memory = 0x01021994; // `TMPFS_MAGIC`
    var disk: Disk = undefined;
    if (linux.errno(linux.syscall2(.fstatfs, @intCast(file.handle), @intFromPtr(&disk))) != .SUCCESS) return null;
    const free = disk.open * disk.block -| restOf(disk.blocks * disk.block);
    return if (disk.kind == in_memory) @min(free, freeMemory(io) orelse free) else free;
}

/// What is left to others of a disk of `bytes`.
fn restOf(bytes: u64) u64 {
    return @min(bytes / 20, Spool.rest_max);
}

// ---- tests ----

test restOf {
    // Oracle: by hand, a twentieth up to 400 GB, and 20 GB from there on.
    try testing.expectEqual(2_000_000_000, restOf(40_000_000_000));
    try testing.expectEqual(20_000_000_000, restOf(400_000_000_000));
    try testing.expectEqual(20_000_000_000, restOf(4_000_000_000_000));
}

test Stream {
    // Oracle: the numbers themselves, known by their place; and the system's own word on the files of this process, among which nothing stays open.
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    var spool: Spool = .init(testing.allocator, testing.io, null, 1);
    defer spool.deinit();
    var streams = [2]Stream{ spool.begin() orelse return error.SkipZigTest, spool.begin().? };
    var block: [1000]f64 = undefined;
    for (0..300) |round| for (&streams, 1..) |*stream, sign| {
        for (&block, 0..) |*value, at| value.* = @floatFromInt(sign * (1000 * round + at));
        if (!stream.write(&block)) return error.SkipZigTest; // a disk that is full
        if (round == 7) stream.clear();
    };
    try testing.expectEqual(2 * 292 * 8000, spool.held.load(.monotonic));
    for (&streams, 1..) |*stream, sign| {
        for (&block, 0..) |*value, at| value.* = @floatFromInt(sign * (300_000 + at));
        const all = stream.end(&block).?;
        try testing.expectEqual(293_000, all.len);
        for (0..2) |_| {
            for (all, 8000..) |value, at| try testing.expectEqual(@as(f64, @floatFromInt(sign * at)), value);
            // Read again, they are there again.
            spool.letGo(all);
            spool.letGo(all[1000..2000]);
        }
        spool.letGo(&block); // is not there, and stays as it is
        try testing.expectEqual(@as(f64, @floatFromInt(sign * 300_999)), block[999]);
        if (sign == 1) spool.giveBack(all[5..6]);
    }
    try testing.expectEqual(293 * 8000, spool.held.load(.monotonic));
}
