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
//! - `pub fn capability(backend: Backend) Capability`
//! - `pub fn cardName(backend: Backend, arena: std.mem.Allocator) std.mem.Allocator.Error!?[]const u8`: what a card's driver calls the first one.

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

/// Asks the driver of `backend` how many devices it lists. Never fails: a
/// missing driver or a failed query is a count of 0. Loads the driver
/// library on the first call for a GPU backend.
pub fn capability(backend: Backend) Capability {
    const device_count: u32 = switch (backend) {
        .cpu => 1,
        .cuda => g.runtime.cuda.deviceCount() catch 0,
        .hip => g.runtime.hip.deviceCount() catch 0,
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
