//! A cubic conductance, the active device of the collection's LC
//! oscillator: two terminal voltages and an instance in; the current
//! leaving each terminal out: `i = g1 v + g3 v^3` with `v` the voltage
//! across it. With `g1 < 0` it is a negative conductance that the cubic
//! term limits, the law that stands for a cross-coupled transistor pair in
//! a Van der Pol oscillator. No charge, no noise, no limiting.
//! Cites: circuit-sim-by-hand `analyses/08-shooting-pss-and-oscillators.md`
//! section 3 (`i_a(v) = -g_a v + g_3 v^3`).
//!
//! Contents:
//! - `pub const name`, `pub const Unknown`, `pub const terminal_count`
//! - `pub const Model = extern struct`, `pub const Instance = extern struct`
//! - `pub const jac_rows`, `pub const jac_pattern`
//! - `pub inline fn eval(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S)`
//! - `pub fn dcPattern(model: Model) [2]contract.Mask`

const contract = @import("../contract.zig");

/// The prefix of this model's GPU entries.
pub const name = "cubic";

/// The two terminals; current is counted from `p` to `n`.
pub const Unknown = enum(u8) { p, n };
/// No internal unknown.
pub const terminal_count = 2;

/// No card parameter: the law's coefficients are the instance's.
pub const Model = extern struct {};

/// One column per field, one value per lane.
pub const Instance = extern struct {
    /// The linear coefficient, in siemens; negative for an active device.
    g1: f64 = -2e-3,
    /// The cubic coefficient, in siemens per square volt.
    g3: f64 = 4e-3 / 3.0,
};

/// Both terminals carry the current.
pub const jac_rows = terminals;
/// Each row reads both terminals.
pub const jac_pattern = [_]contract.Mask{ terminals, terminals };

const terminals = contract.mask(Unknown, .{ .p, .n });

/// The current leaving each terminal, in amperes.
pub inline fn eval(
    comptime S: type,
    x: [2]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
) contract.Rows(@This(), S) {
    _ = model;
    const v = contract.probes(@This(), S, x);
    const across = v.p.sub(v.n);
    const current = across.mul(S.lift(instance.g1)).add(across.mul(across).mul(across).mul(S.lift(instance.g3)));
    return contract.rows(@This(), S, .{ .p = current, .n = current.neg() });
}

/// The pattern of every card: nothing switches off at DC.
pub fn dcPattern(model: Model) [2]contract.Mask {
    _ = model;
    return jac_pattern;
}

comptime {
    contract.validate(@This());
}

// ---- tests ----

const std = @import("std");

test "the current is the cubic law and its slope the law's derivative" {
    // Oracle: by hand, v = 0.5 V across g1 = -2 mS and g3 = 4/3 mS/V^2:
    // i = -1e-3 + (4/3)(0.125) mS = -1e-3 + 1.6667e-4 A, di/dv = g1 + 3 g3 v^2 = -1 mS.
    const Lanes = @import("core").lanes.Lanes;
    const F = Lanes(f64, 1);
    const S = contract.Family(F, terminals);
    const rows = eval(S, .{ 0.75, 0.25 }, .{}, .{ .g1 = -2e-3, .g3 = 4e-3 / 3.0 });
    const p = rows[0];
    try std.testing.expectApproxEqRel(-1e-3 + 4e-3 / 3.0 * 0.125, p.val(), 1e-15);
    try std.testing.expectApproxEqRel(-2e-3 + 3 * 4e-3 / 3.0 * 0.25, p.ddxAt(0), 1e-15);
    try std.testing.expectApproxEqRel(2e-3 - 3 * 4e-3 / 3.0 * 0.25, p.ddxAt(1), 1e-15);
}
