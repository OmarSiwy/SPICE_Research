//! Device limiting in the device stage, as two element kernels. `Limit`:
//! a device's unknowns at the Newton iterate and at the point it was last
//! evaluated at in, the point it is evaluated at now out (the device's own
//! `limit` hook). `Shift`: after the evaluation there, the device's currents
//! carried back to the iterate along its own Jacobian,
//! `f + g * (x - point)`, so that the stamps a Newton step solves are the
//! device's linearisation at the limited point written in the iterate's
//! terms (the delta form of ngspice's companion `I(v') + g (v - v')`).
//! Each element is one instance at one lane; the width-1 instantiation is
//! the scalar oracle of every wider one.
//! Cites: ngspice `devsup.c` `DEVpnjlim`, `DEVfetlim`, `DEVlimvds` and
//! `niiter.c` (limiting inside the load, the linearisation at the limited
//! voltage) through the `spice-engine` skill's NUMERICS.md, and
//! `mos1load.c` at ngspice 45.2 (the MOS order); docs/ARCHITECTURE.md
//! section 6.1 (the kernel contract); docs/DEVICE_INTERFACE.md section 2
//! (`limit`).
//!
//! Contents:
//! - `pub const kernels`: every limit and shift kernel the shipped models need.
//! - `pub fn Limit(comptime D: type) type`: the limit kernel of a device that declares `limit`.
//!     - `pub const name`, `pub const Scalar`, `pub const Params`, `pub const input_count`, `pub const output_count`
//!     - `pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V`
//!     - `pub const entry`: its GPU entry, found here by name.
//! - `pub fn Shift(comptime D: type) type`: the shift kernel of any device, with the same declarations.
//! - `pub fn em1_limit(...)`, `pub fn em1_shift(...)`: the GPU entries of EM1's two kernels.
//! - `pub fn sql_limit(...)`, `pub fn sql_shift(...)`: the GPU entries of SQL's two kernels.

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

/// The GPU entry of `Limit(sql)`.
pub fn sql_limit(
    d: Column,
    g: Column,
    s: Column,
    previous_d: Column,
    previous_g: Column,
    previous_s: Column,
    k: Column,
    point_d: Column,
    point_g: Column,
    point_s: Column,
    count: u64,
    vth: f64,
    lambda: f64,
    gamma: f64,
    temperature: f64,
) callconv(convention) void {
    const K = Limit(device.Device(.sql));
    runElement(K, .{ d, g, s, previous_d, previous_g, previous_s, k }, .{ point_d, point_g, point_s }, count, .{
        .vth = vth,
        .lambda = lambda,
        .gamma = gamma,
        .temperature = temperature,
    });
}

/// The GPU entry of `Shift(sql)`.
pub fn sql_shift(
    d: Column,
    g: Column,
    s: Column,
    point_d: Column,
    point_g: Column,
    point_s: Column,
    f_d: Column,
    f_s: Column,
    g_dd: Column,
    g_dg: Column,
    g_ds: Column,
    g_sd: Column,
    g_sg: Column,
    g_ss: Column,
    shifted_d: Column,
    shifted_s: Column,
    count: u64,
) callconv(convention) void {
    const K = Shift(device.Device(.sql));
    const inputs = .{ d, g, s, point_d, point_g, point_s, f_d, f_s, g_dd, g_dg, g_ds, g_sd, g_sg, g_ss };
    runElement(K, inputs, .{ shifted_d, shifted_s }, count, .{});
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

test "Limit(sql) limits as ngspice's MOS1 does, forward and reverse, and keeps the bits it does not limit" {
    // Oracle: ngspice `DEVfetlim` and `DEVlimvds` (devsup.c) and their order in
    // `mos1load.c` (forward when the last vds was not negative: vgs limited with vgd
    // kept, then vds; reverse: vgd limited with vgs kept, then -vds, vgs following),
    // transcribed below as scalar branchy functions, with the source kept. One case per
    // branch of each limiter.
    const D = device.Device(.sql);
    const K = Limit(D);
    const F = Lanes(f64, 1);
    const model: D.Model = .{ .vth = 0.5, .lambda = 0.05 };
    const Case = struct { x: [3]f64, previous: [3]f64 };
    const cases = [_]Case{
        .{ .x = .{ 1.8, 1.8, 0 }, .previous = .{ 0, 0, 0 } }, // off, rising past vto + 0.5: to vto + 0.5
        .{ .x = .{ 0.5, 0.9, 0 }, .previous = .{ 0, 0, 0 } }, // off, small rise: unchanged
        .{ .x = .{ 1, 0.5, 0.2 }, .previous = .{ 1, 1.0, 0.2 } }, // middle, a small fall: unchanged
        .{ .x = .{ 2, 6, 0 }, .previous = .{ 2, 1, 0 } }, // middle, rising past vto + 4
        .{ .x = .{ 2, 6, 0 }, .previous = .{ 2, 3.8, 0 } }, // middle just under vtox, rising past vto + 4
        .{ .x = .{ 2, -1, 0 }, .previous = .{ 2, 1, 0 } }, // middle, falling past vto - 0.5
        .{ .x = .{ 2, 0.2, 0 }, .previous = .{ 2, 5, 0 } }, // well on, going off below vtox: to vto + 2
        .{ .x = .{ 2, 4.1, 0 }, .previous = .{ 2, 5, 0 } }, // well on, going off above vtox, within the step
        .{ .x = .{ 2, 4.1, 0 }, .previous = .{ 2, 8, 0 } }, // well on, going off above vtox, past the step
        .{ .x = .{ 2, 30, 0 }, .previous = .{ 2, 5, 0 } }, // well on, staying on past the step
        .{ .x = .{ 0, -3, 0 }, .previous = .{ 0, 0.1, 0 } }, // off, falling past the step
        .{ .x = .{ 9, 1.8, 0 }, .previous = .{ 1, 1.8, 0 } }, // vds rising past 4 from under 3.5
        .{ .x = .{ -2, 1.8, 0 }, .previous = .{ 1, 1.8, 0 } }, // vds falling past -0.5 from under 3.5
        .{ .x = .{ 30, 5, 0 }, .previous = .{ 5, 5, 0 } }, // vds rising past 3 vold + 2 from above 3.5
        .{ .x = .{ 1, 5, 0 }, .previous = .{ 5, 5, 0 } }, // vds falling under 2 from above 3.5
        .{ .x = .{ -2, 1.5, -0.5 }, .previous = .{ -1, 1, 0 } }, // reverse: last vds negative
        .{ .x = .{ -6, 2, 0 }, .previous = .{ -1, 1, 0 } }, // reverse, vds falling past the limit
        .{ .x = .{ 1.2, 1.0, 0.1 }, .previous = .{ 1.19, 0.99, 0.1 } }, // small step: unchanged
    };
    for (cases) |case| {
        const out = K.body(F, case.x ++ case.previous ++ [_]f64{2e-3}, model);
        const want = mos1(case.x, case.previous, model.vth);
        try testing.expectEqual(case.x[2], out[2]);
        try testing.expectApproxEqAbs(want.vgs, out[1] - out[2], 1e-12);
        try testing.expectApproxEqAbs(want.vds, out[0] - out[2], 1e-12);
        // A voltage the limiters left alone keeps its terminal's own bits.
        if (@abs(want.vgs - (case.x[1] - case.x[2])) < 1e-15) try testing.expectEqual(case.x[1], out[1]);
        if (@abs(want.vds - (case.x[0] - case.x[2])) < 1e-15) try testing.expectEqual(case.x[0], out[0]);
    }
}

test "Limit and Shift at width N equal width 1 in every lane, NaN and infinite lanes included" {
    // Oracle: the width-1 instantiation of the same body, one lane at a time, bitwise.
    inline for (.{ .em1, .sql }) |kind| {
        const D = device.Device(kind);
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
}

/// The gate-source and drain-source voltages `mos1load.c` evaluates at,
/// from `x` and the last point, with its branches.
fn mos1(x: [3]f64, previous: [3]f64, von: f64) struct { vgs: f64, vds: f64 } {
    var vgs = x[1] - x[2];
    var vds = x[0] - x[2];
    var vgd = vgs - vds;
    const old_vgs = previous[1] - previous[2];
    const old_vds = previous[0] - previous[2];
    const vgdo = old_vgs - old_vds;
    if (old_vds >= 0) {
        vgs = fetlim(vgs, old_vgs, von);
        vds = vgs - vgd;
        vds = limvds(vds, old_vds);
    } else {
        vgd = fetlim(vgd, vgdo, von);
        vds = vgs - vgd;
        vds = -limvds(-vds, -old_vds);
        vgs = vgd + vds;
    }
    return .{ .vgs = vgs, .vds = vds };
}

/// `DEVfetlim` as ngspice writes it, with its branches.
fn fetlim(new: f64, old: f64, vto: f64) f64 {
    const vtsthi = @abs(2 * (old - vto)) + 2;
    const vtstlo = @abs(old - vto) + 1;
    const vtox = vto + 3.5;
    const delv = new - old;
    var vnew = new;
    if (old >= vto) {
        if (old >= vtox) {
            if (delv <= 0) {
                if (vnew >= vtox) {
                    if (-delv > vtstlo) vnew = old - vtstlo;
                } else {
                    vnew = @max(vnew, vto + 2);
                }
            } else if (delv >= vtsthi) {
                vnew = old + vtsthi;
            }
        } else if (delv <= 0) {
            vnew = @max(vnew, vto - 0.5);
        } else {
            vnew = @min(vnew, vto + 4);
        }
    } else if (delv <= 0) {
        if (-delv > vtsthi) vnew = old - vtsthi;
    } else {
        const vtemp = vto + 0.5;
        if (vnew <= vtemp) {
            if (delv > vtstlo) vnew = old + vtstlo;
        } else {
            vnew = vtemp;
        }
    }
    return vnew;
}

/// `DEVlimvds` as ngspice writes it, with its branches.
fn limvds(new: f64, old: f64) f64 {
    if (old >= 3.5) {
        if (new > old) return @min(new, 3 * old + 2);
        if (new < 3.5) return @max(new, 2);
        return new;
    }
    if (new > old) return @min(new, 4);
    return @max(new, -0.5);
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
