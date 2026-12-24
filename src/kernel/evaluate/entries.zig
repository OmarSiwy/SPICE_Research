//! The GPU entries of the device evaluation kernels: a device and a mode
//! in, the exported function of that kernel out. An entry's parameter list
//! is its declaration laid flat (input columns, output columns, the
//! count, then every field of the card), which Zig cannot
//! generate from a declaration, so each is written out here and does
//! nothing but hand its parameters to `runElement`. A list that disagrees
//! with its device does not compile: `runElement` takes arrays of the
//! declared lengths, and a launch laid out from the declaration does not
//! fit another entry (`tests/gpu_oracle.zig`, which launches every one).
//! Cites: docs/ARCHITECTURE.md section 6.1; docs/DECISIONS.md F4 (explicit
//! kernel parameters) and D6.
//!
//! Contents:
//! - `pub fn of(comptime D: type, comptime mode: Mode) @TypeOf(...)`: the entry of `Evaluate(D, mode)`.
//! - one `pub fn <device>_<mode>(...) callconv(convention) void` per shipped model and mode:
//!   `rt_linearize`, `rt_residual`, `cnl_linearize`, `cnl_residual`, `lrs_linearize`,
//!   `lrs_residual`, `sql_linearize`, `sql_residual`, `em1_linearize`, `em1_residual`,
//!   `cubic_linearize`, `cubic_residual`, `toggle_linearize`, `toggle_residual`,
//!   `nand_linearize`, `nand_residual`.

const exec = @import("exec");
const device = @import("device");
const evaluate = @import("root.zig");
const Mode = evaluate.Mode;
const run = evaluate.runElement;
const convention = exec.device.entry_callconv;

/// A column in device memory.
const Column = exec.device.Global(f64);

/// The entry of `Evaluate(D, mode)`: the function here named
/// `<D.name>_<mode>`. A compile error for a device with no entry here.
pub fn of(comptime D: type, comptime mode: Mode) @TypeOf(@field(@This(), D.name ++ "_" ++ @tagName(mode))) {
    return @field(@This(), D.name ++ "_" ++ @tagName(mode));
}

/// The GPU entry of `Evaluate(rt, .linearize)`.
pub fn rt_linearize(
    p: Column,
    n: Column,
    r0: Column,
    f_p: Column,
    f_n: Column,
    g_pp: Column,
    g_pn: Column,
    g_np: Column,
    g_nn: Column,
    count: u64,
    tc1: f64,
    tnom: f64,
    temperature: f64,
) callconv(convention) void {
    run(device.Device(.rt), .linearize, .{ p, n, r0 }, .{ f_p, f_n, g_pp, g_pn, g_np, g_nn }, count, .{
        .tc1 = tc1,
        .tnom = tnom,
        .temperature = temperature,
    });
}

/// The GPU entry of `Evaluate(rt, .residual)`.
pub fn rt_residual(
    p: Column,
    n: Column,
    r0: Column,
    f_p: Column,
    f_n: Column,
    count: u64,
    tc1: f64,
    tnom: f64,
    temperature: f64,
) callconv(convention) void {
    run(device.Device(.rt), .residual, .{ p, n, r0 }, .{ f_p, f_n }, count, .{
        .tc1 = tc1,
        .tnom = tnom,
        .temperature = temperature,
    });
}

/// The GPU entry of `Evaluate(cnl, .linearize)`.
pub fn cnl_linearize(
    p: Column,
    n: Column,
    c0: Column,
    q_0: Column,
    c_0p: Column,
    c_0n: Column,
    count: u64,
    a: f64,
) callconv(convention) void {
    run(device.Device(.cnl), .linearize, .{ p, n, c0 }, .{ q_0, c_0p, c_0n }, count, .{ .a = a });
}

/// The GPU entry of `Evaluate(cnl, .residual)`.
pub fn cnl_residual(
    p: Column,
    n: Column,
    c0: Column,
    q_0: Column,
    count: u64,
    a: f64,
) callconv(convention) void {
    run(device.Device(.cnl), .residual, .{ p, n, c0 }, .{q_0}, count, .{ .a = a });
}

/// The GPU entry of `Evaluate(lrs, .linearize)`.
pub fn lrs_linearize(
    p: Column,
    n: Column,
    i: Column,
    l: Column,
    rs: Column,
    f_p: Column,
    f_n: Column,
    f_i: Column,
    g_pi: Column,
    g_ni: Column,
    g_ip: Column,
    g_in: Column,
    g_ii: Column,
    q_0: Column,
    c_0i: Column,
    count: u64,
    temperature: f64,
) callconv(convention) void {
    run(device.Device(.lrs), .linearize, .{ p, n, i, l, rs }, .{
        f_p, f_n, f_i, g_pi, g_ni, g_ip, g_in, g_ii, q_0, c_0i,
    }, count, .{ .temperature = temperature });
}

/// The GPU entry of `Evaluate(lrs, .residual)`.
pub fn lrs_residual(
    p: Column,
    n: Column,
    i: Column,
    l: Column,
    rs: Column,
    f_p: Column,
    f_n: Column,
    f_i: Column,
    q_0: Column,
    count: u64,
    temperature: f64,
) callconv(convention) void {
    run(device.Device(.lrs), .residual, .{ p, n, i, l, rs }, .{ f_p, f_n, f_i, q_0 }, count, .{
        .temperature = temperature,
    });
}

/// The GPU entry of `Evaluate(sql, .linearize)`.
pub fn sql_linearize(
    d: Column,
    g: Column,
    s: Column,
    k: Column,
    f_d: Column,
    f_s: Column,
    g_dd: Column,
    g_dg: Column,
    g_ds: Column,
    g_sd: Column,
    g_sg: Column,
    g_ss: Column,
    count: u64,
    vth: f64,
    lambda: f64,
    gamma: f64,
    temperature: f64,
) callconv(convention) void {
    run(device.Device(.sql), .linearize, .{ d, g, s, k }, .{
        f_d, f_s, g_dd, g_dg, g_ds, g_sd, g_sg, g_ss,
    }, count, .{ .vth = vth, .lambda = lambda, .gamma = gamma, .temperature = temperature });
}

/// The GPU entry of `Evaluate(sql, .residual)`.
pub fn sql_residual(
    d: Column,
    g: Column,
    s: Column,
    k: Column,
    f_d: Column,
    f_s: Column,
    count: u64,
    vth: f64,
    lambda: f64,
    gamma: f64,
    temperature: f64,
) callconv(convention) void {
    run(device.Device(.sql), .residual, .{ d, g, s, k }, .{ f_d, f_s }, count, .{
        .vth = vth,
        .lambda = lambda,
        .gamma = gamma,
        .temperature = temperature,
    });
}

/// The GPU entry of `Evaluate(em1, .linearize)`.
pub fn em1_linearize(
    c: Column,
    b: Column,
    e: Column,
    is: Column,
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
    count: u64,
    bf: f64,
    br: f64,
    temperature: f64,
) callconv(convention) void {
    run(device.Device(.em1), .linearize, .{ c, b, e, is }, .{
        f_c, f_b, f_e, g_cc, g_cb, g_ce, g_bc, g_bb, g_be, g_ec, g_eb, g_ee,
    }, count, .{ .bf = bf, .br = br, .temperature = temperature });
}

/// The GPU entry of `Evaluate(em1, .residual)`.
pub fn em1_residual(
    c: Column,
    b: Column,
    e: Column,
    is: Column,
    f_c: Column,
    f_b: Column,
    f_e: Column,
    count: u64,
    bf: f64,
    br: f64,
    temperature: f64,
) callconv(convention) void {
    run(device.Device(.em1), .residual, .{ c, b, e, is }, .{ f_c, f_b, f_e }, count, .{
        .bf = bf,
        .br = br,
        .temperature = temperature,
    });
}

/// The GPU entry of `Evaluate(cubic, .linearize)`.
pub fn cubic_linearize(
    p: Column,
    n: Column,
    g1: Column,
    g3: Column,
    f_p: Column,
    f_n: Column,
    g_pp: Column,
    g_pn: Column,
    g_np: Column,
    g_nn: Column,
    count: u64,
) callconv(convention) void {
    run(device.Device(.cubic), .linearize, .{ p, n, g1, g3 }, .{ f_p, f_n, g_pp, g_pn, g_np, g_nn }, count, .{});
}

/// The GPU entry of `Evaluate(cubic, .residual)`.
pub fn cubic_residual(
    p: Column,
    n: Column,
    g1: Column,
    g3: Column,
    f_p: Column,
    f_n: Column,
    count: u64,
) callconv(convention) void {
    run(device.Device(.cubic), .residual, .{ p, n, g1, g3 }, .{ f_p, f_n }, count, .{});
}

/// The GPU entry of `Evaluate(toggle, .linearize)`.
pub fn toggle_linearize(
    clock: Column,
    out: Column,
    out_bit: Column,
    clock_bit: Column,
    f_out: Column,
    g_out_out: Column,
    q_0: Column,
    c_0_out: Column,
    count: u64,
    threshold: f64,
    low: f64,
    high: f64,
    conductance: f64,
    capacitance: f64,
) callconv(convention) void {
    run(device.Device(.toggle), .linearize, .{ clock, out, out_bit, clock_bit }, .{ f_out, g_out_out, q_0, c_0_out }, count, .{
        .threshold = threshold,
        .low = low,
        .high = high,
        .conductance = conductance,
        .capacitance = capacitance,
    });
}

/// The GPU entry of `Evaluate(toggle, .residual)`.
pub fn toggle_residual(
    clock: Column,
    out: Column,
    out_bit: Column,
    clock_bit: Column,
    f_out: Column,
    q_0: Column,
    count: u64,
    threshold: f64,
    low: f64,
    high: f64,
    conductance: f64,
    capacitance: f64,
) callconv(convention) void {
    run(device.Device(.toggle), .residual, .{ clock, out, out_bit, clock_bit }, .{ f_out, q_0 }, count, .{
        .threshold = threshold,
        .low = low,
        .high = high,
        .conductance = conductance,
        .capacitance = capacitance,
    });
}

/// The GPU entry of `Evaluate(nand, .linearize)`.
pub fn nand_linearize(
    a: Column,
    b: Column,
    out: Column,
    out_bit: Column,
    f_out: Column,
    g_out_out: Column,
    q_0: Column,
    c_0_out: Column,
    count: u64,
    threshold: f64,
    low: f64,
    high: f64,
    conductance: f64,
    capacitance: f64,
) callconv(convention) void {
    run(device.Device(.nand), .linearize, .{ a, b, out, out_bit }, .{ f_out, g_out_out, q_0, c_0_out }, count, .{
        .threshold = threshold,
        .low = low,
        .high = high,
        .conductance = conductance,
        .capacitance = capacitance,
    });
}

/// The GPU entry of `Evaluate(nand, .residual)`.
pub fn nand_residual(
    a: Column,
    b: Column,
    out: Column,
    out_bit: Column,
    f_out: Column,
    q_0: Column,
    count: u64,
    threshold: f64,
    low: f64,
    high: f64,
    conductance: f64,
    capacitance: f64,
) callconv(convention) void {
    run(device.Device(.nand), .residual, .{ a, b, out, out_bit }, .{ f_out, q_0 }, count, .{
        .threshold = threshold,
        .low = low,
        .high = high,
        .conductance = conductance,
        .capacitance = capacitance,
    });
}
