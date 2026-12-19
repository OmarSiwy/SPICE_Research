//! Junction limiting in the device stage, as two element kernels. `Limit`:
//! a device's unknowns at the Newton iterate and at the point it was last
//! evaluated at in, the point it is evaluated at now out (the device's own
//! `limit` hook). `Shift`: after the evaluation there, the device's currents
//! carried back to the iterate along its own Jacobian,
//! `f + g * (x - point)`, so that the stamps a Newton step solves are the
//! device's linearisation at the limited point written in the iterate's
//! terms (the delta form of ngspice's companion `I(v') + g (v - v')`).
//! Each element is one instance at one lane; the width-1 instantiation is
//! the scalar oracle of every wider one.
//! Cites: ngspice `devsup.c` `DEVpnjlim` and `niiter.c` (limiting inside the
//! load, the linearisation at the limited voltage) through the
//! `spice-engine` skill's NUMERICS.md; docs/ARCHITECTURE.md section 6.1
//! (the kernel contract); docs/DEVICE_INTERFACE.md section 2 (`limit`).
//!
//! Contents:
//! - `pub const kernels`: every limit and shift kernel the shipped models need.
//! - `pub fn Limit(comptime D: type) type`: the limit kernel of a device that declares `limit`.
//!     - `pub const name`, `pub const Scalar`, `pub const Params`, `pub const input_count`, `pub const output_count`
//!     - `pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V`
//!     - `pub const entry`: its GPU entry, found here by name.
//! - `pub fn Shift(comptime D: type) type`: the shift kernel of any device, with the same declarations.
//! - `pub fn em1_limit(...)`, `pub fn em1_shift(...)`: the GPU entries of EM1's two kernels.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const contract = device.contract;
const convention = exec.device.entry_callconv;

/// The limit and shift kernels of every shipped model that declares
/// `limit`: what the kernel root exports in a GPU compilation.
pub const kernels = all: {
    var count = 0;
    for (std.enums.values(device.Kind)) |kind| count += @intFromBool(contract.declares(device.Device(kind), .limit));
    var list: [2 * count]type = undefined;
    var next = 0;
    for (std.enums.values(device.Kind)) |kind| {
        const D = device.Device(kind);
        if (!contract.declares(D, .limit)) continue;
        list[next] = Limit(D);
        list[next + 1] = Shift(D);
        next += 2;
    }
    break :all list;
};

/// A column in device memory.
const Column = exec.device.Global(f64);

/// This file's namespace: where `Limit` and `Shift` find their entries by name.
const entries = @This();

/// The kernel that runs device `D`'s `limit` hook. Inputs: the unknowns at
/// the iterate in `D.Unknown` order, the unknowns at the previous point in
/// the same order, then the fields of `D.Instance`. Outputs: the point to
/// evaluate at, one column per unknown. The output may be the previous
/// point's own columns: each element reads its inputs before it writes.
pub fn Limit(comptime D: type) type {
    comptime assert(contract.declares(D, .limit));
    const n = contract.unknownCount(D);
    const field_names = @typeInfo(D.Instance).@"struct".field_names;
    return struct {
        /// The exported name of the GPU entry.
        pub const name = D.name ++ "_limit";
        /// Unknowns are answers.
        pub const Scalar = f64;
        /// The card, by value.
        pub const Params = D.Model;
        /// The iterate, the previous point, the instance fields.
        pub const input_count = 2 * n + field_names.len;
        /// The point to evaluate at.
        pub const output_count = n;

        /// One instance at each lane of `F`: the device's `limit`, its mask dropped.
        /// A lane is limited when its point differs from its iterate.
        pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V {
            var instance: contract.Lanes(D.Instance, F.V) = undefined;
            inline for (field_names, 0..) |field, index| @field(instance, field) = in[2 * n + index];
            return D.limit(F, in[0..n].*, in[n..][0..n].*, params, instance).x;
        }

        /// The GPU entry: one thread per element, at width 1.
        pub const entry = @field(entries, name);
    };
}

/// The kernel that carries device `D`'s staged `f` from the point it was
/// evaluated at back to the iterate. Inputs: the unknowns at the iterate,
/// the unknowns at the point, the `f` outputs, then the `g` outputs, each in
/// `contract.outputs(D, .linearize)` order. Outputs: the `f` outputs, which
/// may be their own input columns. Each row adds its terms in ascending
/// column order, after the row's own `f`.
pub fn Shift(comptime D: type) type {
    const n = contract.unknownCount(D);
    const rows = contract.rowCount(D);
    const all = contract.outputs(D, .linearize);
    const gradient = all[rows..][0..gradientCount(D)];
    return struct {
        /// The exported name of the GPU entry.
        pub const name = D.name ++ "_shift";
        /// Currents and conductances are answers.
        pub const Scalar = f64;
        /// Nothing beyond the columns.
        pub const Params = extern struct {};
        /// The iterate, the point, `f`, then `g`.
        pub const input_count = 2 * n + rows + gradient.len;
        /// `f`, carried to the iterate.
        pub const output_count = rows;

        /// One instance at each lane of `F`: `f + g * (x - point)`, row by row.
        pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V {
            _ = params;
            var out: [rows]F.V = in[2 * n ..][0..rows].*;
            inline for (gradient, 0..) |output, index| {
                const at = comptime rowPosition(D, output.row);
                const step = in[output.column] - in[n + output.column];
                out[at] = out[at] + in[2 * n + rows + index] * step;
            }
            return out;
        }

        /// The GPU entry: one thread per element, at width 1.
        pub const entry = @field(entries, name);
    };
}

/// The GPU entry of `Limit(em1)`.
pub fn em1_limit(
    c: Column,
    b: Column,
    e: Column,
    previous_c: Column,
    previous_b: Column,
    previous_e: Column,
    is: Column,
    point_c: Column,
    point_b: Column,
    point_e: Column,
    count: u64,
    bf: f64,
    br: f64,
    temperature: f64,
) callconv(convention) void {
    const K = Limit(device.Device(.em1));
    runElement(K, .{ c, b, e, previous_c, previous_b, previous_e, is }, .{ point_c, point_b, point_e }, count, .{
        .bf = bf,
        .br = br,
        .temperature = temperature,
    });
}

/// The GPU entry of `Shift(em1)`.
pub fn em1_shift(
    c: Column,
    b: Column,
    e: Column,
    point_c: Column,
    point_b: Column,
    point_e: Column,
    f_c: Column,
    f_b: Column,
    f_e: Column,
    g_cc: Column,
    g_cb: Column,
    g_ce: Column,
    g_bc: Column,
    g_bb: Column,
    g_be: Column,
    g_ec: Column,
    g_eb: Column,
    g_ee: Column,
    shifted_c: Column,
    shifted_b: Column,
    shifted_e: Column,
    count: u64,
) callconv(convention) void {
    const K = Shift(device.Device(.em1));
    const inputs = .{ c, b, e, point_c, point_b, point_e, f_c, f_b, f_e, g_cc, g_cb, g_ce, g_bc, g_bb, g_be, g_ec, g_eb, g_ee };
    runElement(K, inputs, .{ shifted_c, shifted_b, shifted_e }, count, .{});
}

comptime {
    assert(core.precision.allowed(.answer, .double));
}

// ---- private ----

/// How many `g` outputs device `D` stages in `linearize`.
fn gradientCount(comptime D: type) comptime_int {
    var count = 0;
    for (contract.outputs(D, .linearize)) |output| count += @intFromBool(output.plane == .g);
    return count;
}

/// The position of `row` among the rows `D.eval` writes, which is the
/// position of its `f` output.
fn rowPosition(comptime D: type, comptime row: comptime_int) comptime_int {
    for (0..contract.rowCount(D)) |position| if (contract.rowAt(D, position) == row) return position;
    unreachable;
}

/// The body of a GPU entry: runs kernel `K` on the element this thread owns.
inline fn runElement(
    comptime K: type,
    inputs: [K.input_count]Column,
    outputs: [K.output_count]Column,
    count: u64,
    params: K.Params,
) void {
    const element = exec.device.globalIndex();
    if (element >= count) return;
    var in: [K.input_count]f64 = undefined;
    inline for (&in, inputs) |*value, column| value.* = column[element];
    const out = K.body(core.lanes.Lanes(f64, 1), in, params);
    inline for (out, outputs) |value, column| column[element] = value;
}

// ---- tests ----

const testing = std.testing;
const Lanes = core.lanes.Lanes;

test "Limit(em1) limits each junction as DEVpnjlim does and keeps the base" {
    // Oracle: ngspice `DEVpnjlim` (devsup.c), transcribed as a scalar branchy function
    // below from the spice-engine skill's numerics.zig, applied to vbe and vbc by hand.
    const D = device.Device(.em1);
    const K = Limit(D);
    const F = Lanes(f64, 1);
    const model: D.Model = .{};
    const vt = device.physics.thermalVoltage(model.temperature);
    const is = 1e-14;
    const critical = vt * @log(vt / (std.math.sqrt2 * is));
    const Case = struct { x: [3]f64, previous: [3]f64 };
    const cases = [_]Case{
        .{ .x = .{ 5, 3.0, 0 }, .previous = .{ 0, 0, 0 } }, // forward from off: vt ln(v / vt)
        .{ .x = .{ 5, 3.6, 2.6 }, .previous = .{ 5, 3.5, 2.8 } }, // forward step from on
        .{ .x = .{ 5, 3.59, 2.89 }, .previous = .{ 5, 3.592, 2.892 } }, // inside 2 vt: unchanged
        .{ .x = .{ 0, -4, 0 }, .previous = .{ 0, 0.5, 0 } }, // reverse, floored at -vold - 1
        .{ .x = .{ 0, -0.2, 0 }, .previous = .{ 0, 0, 0 } }, // reverse above the floor
    };
    for (cases) |case| {
        const out = K.body(F, case.x ++ case.previous ++ [_]f64{is}, model);
        const vbe = pnjlim(case.x[1] - case.x[2], case.previous[1] - case.previous[2], vt, critical);
        const vbc = pnjlim(case.x[1] - case.x[0], case.previous[1] - case.previous[0], vt, critical);
        try testing.expectEqual(case.x[1], out[1]);
        try testing.expectApproxEqAbs(vbe, out[1] - out[2], 1e-12);
        try testing.expectApproxEqAbs(vbc, out[1] - out[0], 1e-12);
        // A junction that was not limited keeps its terminal's own bits.
        if (vbe == case.x[1] - case.x[2]) try testing.expectEqual(case.x[2], out[2]);
        if (vbc == case.x[1] - case.x[0]) try testing.expectEqual(case.x[0], out[0]);
    }
}

test "Shift carries a linear device's current to the iterate exactly as evaluating there does" {
    // Oracle: the evaluation kernel itself at the iterate. RT is linear, so its current at
    // the iterate equals its current at another point plus g times the difference, up to
    // the rounding of the two routes. Shift needs no `limit`, so RT stands in for any model.
    const D = device.Device(.rt);
    const Evaluate = @import("evaluate/root.zig").Evaluate(D, .linearize);
    const K = Shift(D);
    const F = Lanes(f64, 1);
    const model: D.Model = .{ .tc1 = 1e-3, .tnom = 300, .temperature = 320 };
    const r0 = 4e3;
    const iterate = [_]f64{ 3.5925, 5.0 };
    const point = [_]f64{ 2.25, -1.5 };
    const at_point = Evaluate.body(F, point ++ [_]f64{r0}, model);
    const at_iterate = Evaluate.body(F, iterate ++ [_]f64{r0}, model);
    const shifted = K.body(F, iterate ++ point ++ at_point, .{});
    for (shifted, at_iterate[0..2]) |got, want| try testing.expectApproxEqRel(want, got, 1e-14);
}

test "Limit and Shift at width N equal width 1 in every lane, NaN and infinite lanes included" {
    // Oracle: the width-1 instantiation of the same body, one lane at a time, bitwise.
    const D = device.Device(.em1);
    inline for (.{ Limit(D), Shift(D) }) |K| {
        const params: K.Params = .{};
        var prng: std.Random.DefaultPrng = .init(0x11a17);
        const random = prng.random();
        inline for (.{ 2, 4, 8 }) |W| {
            const F = Lanes(f64, W);
            var columns: [K.input_count][W]f64 = undefined;
            for (&columns, 0..) |*column, input| for (column, 0..) |*value, lane| {
                value.* = (random.float(f64) - 0.3) * 6;
                if (lane == 1 and input == 1) value.* = std.math.nan(f64);
                if (lane == 2 and input == 0) value.* = std.math.inf(f64);
                if (input == K.input_count - 1 and K == Limit(D)) value.* = 1e-14;
            };
            var wide_in: [K.input_count]F.V = undefined;
            for (&wide_in, columns) |*value, column| value.* = column;
            const wide = K.body(F, wide_in, params);
            for (0..W) |lane| {
                var one_in: [K.input_count]f64 = undefined;
                for (&one_in, columns) |*value, column| value.* = column[lane];
                const one = K.body(Lanes(f64, 1), one_in, params);
                for (one, wide) |scalar, vector| {
                    try testing.expectEqual(@as(u64, @bitCast(scalar)), @as(u64, @bitCast(F.lane(vector, lane))));
                }
            }
        }
    }
}

/// `DEVpnjlim` as ngspice writes it, with its branches.
fn pnjlim(new: f64, old: f64, vt: f64, critical: f64) f64 {
    if (new > critical and @abs(new - old) > vt + vt) {
        if (old > 0) {
            const step = (new - old) / vt;
            return if (step > 0) old + vt * (2 + @log(step - 2)) else old - vt * (2 + @log(2 - step));
        }
        return vt * @log(new / vt);
    }
    if (new < 0) {
        const floor = if (old > 0) -old - 1 else 2 * old - 1;
        if (new < floor) return floor;
    }
    return new;
}
