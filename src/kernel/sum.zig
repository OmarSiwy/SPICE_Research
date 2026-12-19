//! Element sums: two or three planes in, their sum per element out, added
//! left to right. What joins the value planes of one system: a Jacobian is
//! its step-size plane plus its iteration plane, a residual its constant
//! part plus the linear elements' currents plus the devices' currents.
//! The element is one entry at one lane; the width-1 instantiation is the
//! scalar oracle of every wider one.
//! Cites: build brief 4.2 ("Two value planes"); docs/ARCHITECTURE.md section 6.1.
//!
//! Contents:
//! - `pub const kernels`: the two instantiations the technique uses.
//! - `pub fn Sum(comptime terms: comptime_int) type`: the kernel that adds `terms` planes.
//!     - `pub const name`, `pub const Scalar`, `pub const Params`, `pub const input_count`, `pub const output_count`
//!     - `pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V`
//!     - `pub const entry`: `sum2` or `sum3`.
//! - `pub fn sum2(...)`, `pub fn sum3(...)`: their GPU entries.

const std = @import("std");
const assert = std.debug.assert;
const exec = @import("exec");
const convention = exec.device.entry_callconv;

/// The two sums the technique runs: what the kernel root exports.
pub const kernels = [_]type{ Sum(2), Sum(3) };

/// A column in device memory.
const Column = exec.device.Global(f64);

/// The kernel that writes `in[0] + in[1] (+ in[2])`, in that order. The
/// output may be one of its input columns.
pub fn Sum(comptime terms: comptime_int) type {
    comptime assert(terms == 2 or terms == 3);
    return struct {
        /// The exported name of the GPU entry.
        pub const name = std.fmt.comptimePrint("sum{d}", .{terms});
        /// Planes of answers.
        pub const Scalar = f64;
        /// Nothing beyond the columns.
        pub const Params = extern struct {};
        /// The planes added.
        pub const input_count = terms;
        /// Their sum.
        pub const output_count = 1;

        /// One element at each lane of `F`.
        pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V {
            _ = params;
            var total = in[0];
            inline for (in[1..]) |value| total = total + value;
            return .{total};
        }

        /// The GPU entry: one thread per element, at width 1.
        pub const entry = if (terms == 2) sum2 else sum3;
    };
}

/// The GPU entry of `Sum(2)`.
pub fn sum2(a: Column, b: Column, total: Column, count: u64) callconv(convention) void {
    const element = exec.device.globalIndex();
    if (element >= count) return;
    total[element] = Sum(2).body(@import("core").lanes.Lanes(f64, 1), .{ a[element], b[element] }, .{})[0];
}

/// The GPU entry of `Sum(3)`.
pub fn sum3(a: Column, b: Column, c: Column, total: Column, count: u64) callconv(convention) void {
    const element = exec.device.globalIndex();
    if (element >= count) return;
    total[element] = Sum(3).body(@import("core").lanes.Lanes(f64, 1), .{ a[element], b[element], c[element] }, .{})[0];
}

// ---- tests ----

test "Sum adds left to right at every width" {
    // Oracle: `(a + b) + c` written out per lane; widths 2, 4 and 8 against it bitwise.
    const Lanes = @import("core").lanes.Lanes;
    const a = [8]f64{ 1e16, 1, -0.0, std.math.nan(f64), 3, -3, 0.1, std.math.inf(f64) };
    const b = [8]f64{ 1, 1e16, 0.0, 1, 0.2, 3, 0.2, 1 };
    const c = [8]f64{ -1e16, -1e16, -0.0, 2, 0.3, 1e-300, 0.3, -1 };
    inline for (.{ 2, 4, 8 }) |W| {
        const F = Lanes(f64, W);
        const wide = Sum(3).body(F, .{ a[0..W].*, b[0..W].*, c[0..W].* }, .{})[0];
        for (0..W) |lane| {
            const want = (a[lane] + b[lane]) + c[lane];
            try std.testing.expectEqual(@as(u64, @bitCast(want)), @as(u64, @bitCast(F.lane(wide, lane))));
        }
    }
}
