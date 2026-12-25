//! What this machine says it is: the operating system's description of the
//! processor in; a record to save
//! beside a calibration, and to hold a saved one against, out. It names the
//! hardware and measures nothing.
//! Cites: docs/DECISIONS.md G6 and FC8; docs/REQUESTS.md request 18.
//!
//! Contents:
//! - `pub const Hardware = struct`: a processor and its cores.
//!     - `pub fn same(a: Hardware, b: Hardware) bool`
//!     - `pub fn hash(hardware: Hardware) u64`
//! - `pub fn now(gpa: Allocator, arena: Allocator, io: std.Io) Allocator.Error!Hardware`
//! - `pub fn cpuinfo(gpa: Allocator, io: std.Io) ?[]u8`
//! - `pub fn cpuName(arena: Allocator, text: ?[]const u8) Allocator.Error![]const u8`
//! - `pub fn coreCount(text: ?[]const u8) u32`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

/// A processor and the cores the process may use.
pub const Hardware = struct {
    cpu: []const u8,
    cores: u32,

    /// Whether what was measured on `a` holds on `b`: the same processor by
    /// name, and as many cores.
    pub fn same(a: Hardware, b: Hardware) bool {
        return a.cores == b.cores and std.mem.eql(u8, a.cpu, b.cpu);
    }

    /// One number for the same hardware, on every run and every machine.
    pub fn hash(hardware: Hardware) u64 {
        var state: std.hash.Wyhash = .init(0);
        state.update(hardware.cpu);
        state.update(std.mem.asBytes(&std.mem.nativeToLittle(u32, hardware.cores)));
        return state.final();
    }
};

/// This machine. Its strings live in `arena`.
pub fn now(gpa: Allocator, arena: Allocator, io: std.Io) Allocator.Error!Hardware {
    const text = cpuinfo(gpa, io);
    defer if (text) |bytes| gpa.free(bytes);
    const hardware: Hardware = .{ .cpu = try cpuName(arena, text), .cores = coreCount(text) };
    assert(hardware.cores >= 1);
    return hardware;
}

/// `/proc/cpuinfo`, which the caller frees with `gpa`; null where the system has none.
pub fn cpuinfo(gpa: Allocator, io: std.Io) ?[]u8 {
    return readStreaming(gpa, io, "/proc/cpuinfo") catch null;
}

/// The processor's name in `/proc/cpuinfo`: its `model name`, else, where
/// that is missing or says `unknown` (a gVisor sandbox's), its vendor,
/// family and model numbers; `unknown` when it has none of them.
pub fn cpuName(arena: Allocator, listed: ?[]const u8) Allocator.Error![]const u8 {
    const text = listed orelse return "unknown";
    if (field(text, "model name")) |model_name| if (!std.mem.eql(u8, model_name, "unknown")) return arena.dupe(u8, model_name);
    const vendor = field(text, "vendor_id") orelse return "unknown";
    return std.fmt.allocPrint(arena, "{s} family {s} model {s}", .{ vendor, field(text, "cpu family") orelse "?", field(text, "model") orelse "?" });
}

/// The cores the process may use, by its affinity mask and the processors
/// `text` (`/proc/cpuinfo`) lists; at least 1.
pub fn coreCount(text: ?[]const u8) u32 {
    return trusted(std.Thread.getCpuCount() catch null, if (text) |listed| processors(listed) else 0);
}

// ---- private ----

/// The whole of the file at `path`, read to its end: the kernel reports a
/// size of zero for the files of `/proc`. Caller owns the result.
fn readStreaming(gpa: Allocator, io: std.Io, path: []const u8) ![]u8 {
    var file = try std.Io.Dir.openFileAbsolute(io, path, .{});
    defer file.close(io);
    var buffer: [4096]u8 = undefined;
    var reader = file.readerStreaming(io, &buffer);
    return reader.interface.allocRemaining(gpa, .limited(1 << 22));
}

/// The value of the first `key : value` line of `text`, trimmed.
fn field(text: []const u8, key: []const u8) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const colon = std.mem.findScalar(u8, line, ':') orelse continue;
        if (!std.mem.eql(u8, std.mem.trim(u8, line[0..colon], " \t"), key)) continue;
        return std.mem.trim(u8, line[colon + 1 ..], " \t");
    }
    return null;
}

/// The cores the process may use: the affinity mask's count when it is
/// between 1 and the processors `/proc/cpuinfo` lists (or that list is
/// empty), else that list's count, else 1. The standard library counts
/// the mask into a 10-bit sum over a buffer the kernel may fill only in
/// part, so a count outside that range is not trusted (DECISIONS G6).
fn trusted(affinity: ?usize, listed: u32) u32 {
    if (affinity) |count| if (count >= 1 and (listed == 0 or count <= listed)) return @intCast(count);
    return @max(1, listed);
}

/// The `processor` lines of `/proc/cpuinfo`.
fn processors(text: []const u8) u32 {
    var count: u32 = 0;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (field(line, "processor") != null) count += 1;
    }
    return count;
}

// ---- tests ----

const testing = std.testing;

test field {
    // Oracle: a line of a hand-written cpuinfo.
    try testing.expectEqualStrings("Test CPU @ 1.00GHz", field("processor\t: 0\nmodel name\t: Test CPU @ 1.00GHz\n", "model name").?);
}

test "trusted trusts the affinity mask only within the listed processors" {
    // Oracle: the rule of `trusted`, case by case.
    try testing.expectEqual(@as(u32, 8), trusted(8, 16));
    try testing.expectEqual(@as(u32, 8), trusted(8, 0));
    try testing.expectEqual(@as(u32, 8), trusted(0, 8));
    try testing.expectEqual(@as(u32, 8), trusted(1000, 8));
    try testing.expectEqual(@as(u32, 8), trusted(null, 8));
    try testing.expectEqual(@as(u32, 1), trusted(null, 0));
    try testing.expectEqual(@as(u32, 2), processors("processor\t: 0\nmodel\t: 1\n\nprocessor\t: 1\n"));
}

test "cpuName falls back to the vendor, family and model where the model name is unknown" {
    // Oracle: hand-written cpuinfo texts, one as a gVisor sandbox writes it.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("Test CPU @ 1.00GHz", try cpuName(a, "model name\t: Test CPU @ 1.00GHz\n"));
    const sandbox = "processor\t: 0\nvendor_id\t: AuthenticAMD\ncpu family\t: 25\nmodel\t\t: 1\nmodel name\t: unknown\n";
    try testing.expectEqualStrings("AuthenticAMD family 25 model 1", try cpuName(a, sandbox));
    try testing.expectEqualStrings("unknown", try cpuName(a, "processor\t: 0\n"));
}

test "hardware is the same by its name and cores, and the hash follows" {
    // Oracle: a table of machines that differ in one thing each.
    const machine: Hardware = .{ .cpu = "cpu", .cores = 8 };
    try testing.expect(machine.same(.{ .cpu = "cpu", .cores = 8 }));
    try testing.expectEqual(machine.hash(), (Hardware{ .cpu = "cpu", .cores = 8 }).hash());
    for ([_]Hardware{
        .{ .cpu = "cpu", .cores = 4 },
        .{ .cpu = "other", .cores = 8 },
    }) |other| {
        try testing.expect(!machine.same(other));
        try testing.expect(!other.same(machine));
        try testing.expect(machine.hash() != other.hash());
    }
}
