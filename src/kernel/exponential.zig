//! A sample kernel in the shape of a junction current: a voltage column and
//! a scale column in, one current column out,
//! `scale * (exp(min(voltage, limit) / thermal_voltage) - 1) + slope * voltage`.
//! It exists so the execution layer has a transcendental body to prove its
//! claims on (width N against width 1, 1 thread against N, lanes that do not
//! leak, the emitted GPU image); it is not a device model.
//! Cites: the round-3 spike `toolchain/spike/src/kernels.zig`, `diodeI`
//! (docs/PROVENANCE.md); docs/ARCHITECTURE.md section 6.1 (the contract).
//!
//! Contents:
//! - `pub const name`: the GPU entry's exported name.
//! - `pub const Scalar = f64`
//! - `pub const Params = extern struct`
//! - `pub const input_count`, `pub const output_count`
//! - `pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V`
//! - `pub fn entry(...) callconv(device.entry_callconv) void`: the width-1 GPU wrapper.

const std = @import("std");
const core = @import("core");
const exec = @import("exec");
const device = exec.device;

/// The exported name of the GPU entry.
pub const name = "sample_exponential";

/// An answer quantity, so `f64`.
pub const Scalar = f64;

/// The card of the sample: by value, every field a float.
pub const Params = extern struct {
    /// Divides the limited voltage inside the exponential, in volts.
    thermal_voltage: f64,
    /// Linear term per volt, in siemens.
    slope: f64,
    /// The voltage above which the exponential stops growing, in volts.
    limit: f64,
};

/// Columns read: voltage, scale.
pub const input_count = 2;
/// Columns written: current.
pub const output_count = 1;

/// One element at each lane of `F`. Straight-line: the limit is a `@min`,
/// not a branch. A NaN voltage gives a NaN current in that lane only.
pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V {
    const voltage = in[0];
    const scale = in[1];
    const limited = @min(voltage, F.splat(params.limit));
    const growth = exec.math.exp(limited / F.splat(params.thermal_voltage));
    return .{scale * (growth - F.splat(1.0)) + F.splat(params.slope) * voltage};
}

/// The GPU entry: one thread per element, at width 1. Its parameter list is
/// its declaration laid flat, as its launches fill it: inputs, outputs, the count, then
/// every field of `Params`.
pub fn entry(
    voltage: device.Global(f64),
    scale: device.Global(f64),
    current: device.Global(f64),
    count: u64,
    thermal_voltage: f64,
    slope: f64,
    limit: f64,
) callconv(device.entry_callconv) void {
    const element = device.globalIndex();
    if (element >= count) return;
    const F = core.lanes.Lanes(Scalar, 1);
    const params: Params = .{ .thermal_voltage = thermal_voltage, .slope = slope, .limit = limit };
    current[element] = body(F, .{ voltage[element], scale[element] }, params)[0];
}

comptime {
    std.debug.assert(core.precision.allowed(.answer, .double));
    std.debug.assert(Scalar == core.precision.Float(.double));
}
