//! What the machine has free: its own word and that of the groups this process runs in, in; bytes out.
//! Cites: proc_meminfo(5); the kernel's `admin-guide/cgroup-v2.rst`.
//!
//! Contents:
//! - `pub fn freeMemory(io: std.Io) ?u64`

const std = @import("std");
const testing = std.testing;

/// The bytes this process can have before others are pushed out, or before the limit of a control group it runs in, a container's or a job's, ends it;
/// null where the system does not say.
pub fn freeMemory(io: std.Io) ?u64 {
    var buffer: [8192]u8 = undefined;
    var least = 1024 * (numberBehind(read(io, &buffer, "/proc/meminfo", .{}) orelse return null, "MemAvailable:") orelse return null);
    const own = std.mem.cut(u8, read(io, &buffer, "/proc/self/cgroup", .{}) orelse return least, "0::/") orelse return least;
    var names: [1024]u8 = undefined;
    var group: []const u8 = std.fmt.bufPrint(&names, "/{s}", .{std.mem.sliceTo(own[1], '\n')}) catch return least;
    // Its own group and every one around it, to the root of those it sees.
    while (true) {
        least = @min(least, freeIn(io, group));
        group = group[0 .. std.mem.findScalarLast(u8, group, '/') orelse return least];
    }
}

// ---- private ----

/// What is left of the limit of `group`, the pages of files counted as free, for the kernel takes those back first; no end of it where it has none.
fn freeIn(io: std.Io, group: []const u8) u64 {
    const unbounded = std.math.maxInt(u64);
    var buffer: [8192]u8 = undefined;
    const most = numberBehind(read(io, &buffer, "{s}/memory.max", .{group}) orelse return unbounded, "") orelse return unbounded;
    const used = numberBehind(read(io, &buffer, "{s}/memory.current", .{group}) orelse return unbounded, "") orelse return unbounded;
    const pages = read(io, &buffer, "{s}/memory.stat", .{group}) orelse "";
    return most -| (used -| (numberBehind(pages, "\ninactive_file") orelse 0) -| (numberBehind(pages, "\nactive_file") orelse 0));
}

/// The file called so, one of a group where that is named; null where it is not there.
fn read(io: std.Io, buffer: []u8, comptime name: []const u8, arguments: anytype) ?[]const u8 {
    var path: [1200]u8 = undefined;
    const root = if (arguments.len == 0) "" else "/sys/fs/cgroup";
    return std.Io.Dir.cwd().readFile(io, std.fmt.bufPrint(&path, root ++ name, arguments) catch return null, buffer) catch null;
}

/// The number that stands first behind `name` in `text`; null where there is no such name, or a word.
fn numberBehind(text: []const u8, name: []const u8) ?u64 {
    const at = std.mem.find(u8, text, name) orelse return null;
    var words = std.mem.tokenizeAny(u8, text[at + name.len ..], " \n");
    return std.fmt.parseInt(u64, words.next() orelse return null, 10) catch null;
}

// ---- tests ----

test numberBehind {
    // Oracle: the kernel's own texts, read by eye.
    try testing.expectEqual(49018260, numberBehind("MemTotal:       65029912 kB\nMemAvailable:   49018260 kB\n", "MemAvailable:").?);
    try testing.expectEqual(4294967296, numberBehind("4294967296\n", "").?);
    try testing.expectEqual(null, numberBehind("max\n", ""));
    try testing.expectEqual(7, numberBehind("anon 5\ninactive_file 7\nactive_file 9\n", "\ninactive_file").?);
}

test freeMemory {
    // Oracle: the machine's own total, which what is free is under.
    const free = freeMemory(testing.io) orelse return error.SkipZigTest;
    var buffer: [8192]u8 = undefined;
    try testing.expect(free <= 1024 * numberBehind(read(testing.io, &buffer, "/proc/meminfo", .{}).?, "MemTotal:").?);
}
