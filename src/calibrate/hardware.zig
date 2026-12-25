//! What this machine says it is: the operating system's description of the
//! processor and the driver's of its first CUDA card in; a record to save
//! beside a calibration, and to hold a saved one against, out. It names the
//! hardware and measures nothing.
//! Cites: docs/DECISIONS.md G6 and FC8; docs/REQUESTS.md request 18.
//!
//! Contents:
//! - `pub const CardName = struct`: a card, as its driver describes it.
//! - `pub const Hardware = struct`: a processor, its cores and its card.
//!     - `pub fn same(a: Hardware, b: Hardware) bool`
//!     - `pub fn hash(hardware: Hardware) u64`
//! - `pub fn now(gpa: Allocator, arena: Allocator, io: std.Io) Allocator.Error!Hardware`
//! - `pub fn host(gpa: Allocator, arena: Allocator, io: std.Io) Allocator.Error!Hardware`: without its card.
//! - `pub fn cpuinfo(gpa: Allocator, io: std.Io) ?[]u8`
//! - `pub fn cpuName(arena: Allocator, text: ?[]const u8) Allocator.Error![]const u8`
//! - `pub fn coreCount(text: ?[]const u8) u32`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const exec = @import("exec");

/// A card, as its driver describes it.
pub const CardName = struct { name: []const u8, memory_bytes: u64, compute_capability: u32 };

/// A processor, the cores the process may use, and the first CUDA card.
pub const Hardware = struct {
    cpu: []const u8,
    cores: u32,
    card: ?CardName = null,

    /// Whether what was measured on `a` holds on `b`: the same processor by
    /// name, as many cores, and the same card or none on both.
    pub fn same(a: Hardware, b: Hardware) bool {
        if (a.cores != b.cores or !std.mem.eql(u8, a.cpu, b.cpu)) return false;
        const one = a.card orelse return b.card == null;
        const other = b.card orelse return false;
        return std.mem.eql(u8, one.name, other.name) and one.memory_bytes == other.memory_bytes and one.compute_capability == other.compute_capability;
    }

    /// One number for the same hardware, on every run and every machine.
    pub fn hash(hardware: Hardware) u64 {
        var state: std.hash.Wyhash = .init(0);
        state.update(hardware.cpu);
        state.update(std.mem.asBytes(&std.mem.nativeToLittle(u32, hardware.cores)));
        if (hardware.card) |card| {
            state.update(card.name);
            state.update(std.mem.asBytes(&std.mem.nativeToLittle(u64, card.memory_bytes)));
        }
        return state.final();
    }
};

/// This machine. Its strings live in `arena`. Loads the CUDA driver where
/// there is one; a card its driver cannot describe counts as none.
pub fn now(gpa: Allocator, arena: Allocator, io: std.Io) Allocator.Error!Hardware {
    var hardware = try host(gpa, arena, io);
    if (exec.capability(.cuda).available()) {
        if (exec.describe(.cuda, 0) catch null) |card| hardware.card = .{
            .name = try arena.dupe(u8, card.name()),
            .memory_bytes = card.memory_bytes,
            .compute_capability = card.compute_capability,
        };
    }
    return hardware;
}

/// `now` with no card asked: the driver's start takes 0.3 s, thirty times a small run.
pub fn host(gpa: Allocator, arena: Allocator, io: std.Io) Allocator.Error!Hardware {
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

test "hardware is the same by its names, cores and card, and the hash follows" {
    // Oracle: a table of machines that differ in one thing each.
    const card: CardName = .{ .name = "card", .memory_bytes = 1 << 30, .compute_capability = 90 };
    const machine: Hardware = .{ .cpu = "cpu", .cores = 8, .card = card };
    try testing.expect(machine.same(.{ .cpu = "cpu", .cores = 8, .card = card }));
    try testing.expectEqual(machine.hash(), (Hardware{ .cpu = "cpu", .cores = 8, .card = card }).hash());
    for ([_]Hardware{
        .{ .cpu = "cpu", .cores = 4, .card = card },
        .{ .cpu = "other", .cores = 8, .card = card },
        .{ .cpu = "cpu", .cores = 8 },
        .{ .cpu = "cpu", .cores = 8, .card = .{ .name = "card", .memory_bytes = 2 << 30, .compute_capability = 90 } },
    }) |other| {
        try testing.expect(!machine.same(other));
        try testing.expect(!other.same(machine));
        try testing.expect(machine.hash() != other.hash());
    }
}
