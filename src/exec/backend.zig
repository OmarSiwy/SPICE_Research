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
//! - `pub const Description = struct`: what the driver reports about one device.
//!     - `pub fn name(description: *const Description) []const u8`
//! - `pub fn describe(comptime backend: Backend, ordinal: u32) Error!Description`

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

/// What the driver reports about one device: the record a machine file
/// keeps beside its measured rows, and the vendor's numbers it may price with.
pub const Description = struct {
    name_bytes: [256]u8,
    name_len: u16,
    /// Device memory in bytes.
    memory_bytes: u64,
    /// The vendor's FP32 over FP64 throughput ratio.
    fp32_per_fp64: u32,
    /// `major * 10 + minor`.
    compute_capability: u32,
    /// Streaming multiprocessors or compute units.
    multiprocessors: u32,
    clock_kilohertz: u32,

    /// The device's name, as the driver spells it.
    pub fn name(description: *const Description) []const u8 {
        return description.name_bytes[0..description.name_len];
    }
};

/// Asks the driver of `backend` about device `ordinal`. Retains the
/// device's context, which the process keeps.
/// Errors: `InitFailed` when no driver loads, `NoDevice` when `ordinal`
/// names no device, `InvalidArgument` when the driver refuses a query.
pub fn describe(comptime backend: Backend, ordinal: u32) Error!Description {
    const Runtime = switch (backend) {
        .cuda => g.runtime.cuda,
        .hip => g.runtime.hip,
        .cpu => @compileError("describe asks a GPU driver; the CPU has none"),
    };
    assert(ordinal <= std.math.maxInt(c_int));
    var context = try Runtime.Context.init(@intCast(ordinal));
    defer context.deinit();
    const info = try context.info();
    const spelled = info.name();
    assert(spelled.len <= info.name_buf.len);
    var description: Description = .{
        .name_bytes = @splat(0),
        .name_len = @intCast(spelled.len),
        .memory_bytes = info.mem_total,
        .fp32_per_fp64 = info.fp64_ratio,
        .compute_capability = info.compute_capability,
        .multiprocessors = info.sms,
        .clock_kilohertz = info.clock_khz,
    };
    @memcpy(description.name_bytes[0..spelled.len], spelled);
    return description;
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
