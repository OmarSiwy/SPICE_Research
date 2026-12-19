//! Compile-fail case: a kernel whose GPU entry disagrees with its own
//! declaration (the second column is `f32`, the declaration says `f64`).
//! Must fail naming the kernel and the parameter.
//! Cites: docs/ARCHITECTURE.md section 6.1.
//!
//! Contents:
//! - `pub const mismatched`: the kernel that must not launch (`name`, `Scalar`, `Params`,
//!   `input_count`, `output_count`, `body`, `entry`).

const exec = @import("exec");
const core = @import("core");
const device = exec.device;

pub const mismatched = struct {
    pub const name = "mismatched";
    pub const Scalar = f64;
    pub const Params = extern struct { gain: f64 };
    pub const input_count = 1;
    pub const output_count = 1;

    pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V {
        return .{in[0] * F.splat(params.gain)};
    }

    pub fn entry(in: device.Global(f64), out: device.Global(f32), count: u64, gain: f64) callconv(device.entry_callconv) void {
        _ = .{ in, out, count, gain };
    }
};

comptime {
    _ = exec.Launch(mismatched, .cuda);
    _ = core;
}
