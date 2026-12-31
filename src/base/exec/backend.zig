//! Backends: where a kernel can run, and what this machine offers for each.
//! In: a backend tag. Out: the number of devices its driver lists now.
//! Cites: build brief 4.3 and 4.9 (a GPU is chosen only when one exists and
//! has passed its oracle; the planner reads the machine file, not this).
//!
//! Contents:
//! - `pub const Backend = enum(u8)`: CPU, CUDA, HIP.
//! - `pub const Error`: every error a GPU call returns.
//! - `pub const Capability = struct`: what one backend offers on this machine.
//!     - `pub fn available(capability: Capability) bool`
//! - `pub fn hasImages(comptime backend: Backend) bool`: whether this build can launch on it.
//! - `pub fn capability(backend: Backend) Capability`
//! - `pub fn cardName(backend: Backend, arena: std.mem.Allocator) std.mem.Allocator.Error!?[]const u8`: what a card's driver calls the first one.
//! - `pub fn inUse(backend: Backend) bool`: whether another program computes on it.

const builtin = @import("builtin");
const std = @import("std");
const assert = std.debug.assert;
const g = @import("gompute");

/// Where a kernel runs. The CPU always exists; a GPU backend exists when its
/// driver loads and lists a device.
pub const Backend = enum(u8) { cpu, cuda, hip };

/// Every error a GPU call of this module returns. The driver's own status
/// code is not a member; it is an operating error of the machine, and the
/// caller's choice is to fall back to the CPU or to report it.
pub const Error = g.Error;

/// What one backend offers on this machine at the time of the call.
pub const Capability = struct {
    /// Devices the driver lists; 1 for the CPU, 0 when no driver loads.
    device_count: u32,

    /// Whether a kernel can be launched on this backend at all.
    pub fn available(capability_now: Capability) bool {
        return capability_now.device_count > 0;
    }
};

/// Whether this build has its kernels for `backend`: one whose models came as texts may have none for AMD's.
pub fn hasImages(comptime backend: Backend) bool {
    return switch (backend) {
        .cpu => true,
        .cuda => g.AutoKernel(void).Cuda.available,
        .hip => g.AutoKernel(void).Hip.available,
    };
}

/// Asks the driver of `backend` how many devices it lists. Never fails: a
/// missing driver, a failed query or a build without images for it is a count of 0. Loads the driver
/// library on the first call for a GPU backend.
pub fn capability(backend: Backend) Capability {
    const device_count: u32 = switch (backend) {
        .cpu => 1,
        .cuda => g.runtime.cuda.deviceCount() catch 0,
        .hip => if (comptime hasImages(.hip)) g.runtime.hip.deviceCount() catch 0 else 0,
    };
    if (backend == .cpu) assert(device_count == 1);
    return .{ .device_count = device_count };
}

/// The name of the first device of `backend`, in `arena`; null where none opens. It opens the device, which takes a tenth of a second or more.
pub fn cardName(backend: Backend, arena: std.mem.Allocator) std.mem.Allocator.Error!?[]const u8 {
    switch (backend) {
        .cpu => return null,
        inline else => |card| {
            var context = @field(g.runtime, @tagName(card)).Context.init(0) catch return null;
            defer context.deinit();
            const info = context.info() catch return null;
            var name: []const u8 = info.name();
            for ([_][]const u8{ "NVIDIA ", "GeForce " }) |maker| name = std.mem.cutPrefix(u8, name, maker) orelse name;
            return try arena.dupe(u8, name);
        },
    }
}

/// Whether another program computes on the first NVIDIA card and has half of its time or more, by the driver's monitor; false where nobody can say, and for
/// AMD's. A desktop alone draws and computes nothing. Ask before this process opens the card, or it finds itself.
pub fn inUse(backend: Backend) bool {
    if (backend != .cuda or builtin.os.tag == .windows) return false; // where `std` opens no library
    var monitor = std.DynLib.open("libnvidia-ml.so.1") catch return false;
    defer monitor.close();
    const start = monitor.lookup(*const fn () callconv(.c) c_int, "nvmlInit_v2") orelse return false;
    const stop = monitor.lookup(*const fn () callconv(.c) c_int, "nvmlShutdown") orelse return false;
    const cardAt = monitor.lookup(*const fn (c_uint, *?*anyopaque) callconv(.c) c_int, "nvmlDeviceGetHandleByIndex_v2") orelse return false;
    const programs = monitor.lookup(*const fn (?*anyopaque, *c_uint, ?*anyopaque) callconv(.c) c_int, "nvmlDeviceGetComputeRunningProcesses_v3") orelse return false;
    const shares = monitor.lookup(*const fn (?*anyopaque, *[2]c_uint) callconv(.c) c_int, "nvmlDeviceGetUtilizationRates") orelse return false;
    if (start() != 0) return false;
    defer _ = stop();
    var card: ?*anyopaque = null;
    var count: c_uint = 0;
    var busy: [2]c_uint = .{ 0, 0 };
    if (cardAt(0, &card) != 0) return false;
    // With no room for their names it gives their number, and says that there was no room.
    _ = programs(card, &count, null);
    return count > 0 and shares(card, &busy) == 0 and busy[0] >= 50;
}

// ---- tests ----

test capability {
    // Oracle: the definition for the CPU; for a GPU only the invariant between the two
    // fields, since the count depends on the machine the test runs on.
    try std.testing.expectEqual(@as(u32, 1), capability(.cpu).device_count);
    try std.testing.expect(capability(.cpu).available());
    inline for (.{ Backend.cuda, Backend.hip }) |backend| {
        const offered = capability(backend);
        try std.testing.expectEqual(offered.device_count > 0, offered.available());
    }
}
