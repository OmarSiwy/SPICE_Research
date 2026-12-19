//! Compile-fail case: a launch given an `f32` column where its kernel
//! declares `f64`. Must fail at the call site with a type error naming both
//! column types.
//! Cites: build brief 4.3 (Gompute does not check a raw kernel's arguments).
//!
//! Contents:
//! - `pub fn wrongColumn(...)`: the call that must not compile.

const exec = @import("exec");
const kernel = @import("kernel");

const Launch = exec.Launch(kernel.exponential, .cuda);

pub fn wrongColumn(launch: *Launch, voltage: *Launch.Column, scale: *Launch.Column, current: *exec.DeviceColumn(.cuda, f32)) !void {
    try launch.run(.{
        .inputs = .{ voltage, scale },
        .outputs = .{current},
        .params = .{ .thermal_voltage = 0.025, .slope = 0, .limit = 1 },
    });
}

comptime {
    _ = &wrongColumn;
}
