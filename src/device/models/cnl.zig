//! CNL: the charge-based nonlinear capacitor of the shared example. Two
//! terminal voltages, a card and an instance in; one charge out:
//! `q(v) = c0 * (v + a/2 * v^2)`. It carries no static current: its
//! current is the time derivative of the charge, which is what conserves
//! charge under any integrator.
//! Cites: circuit-sim-by-hand `00-shared-example.md` section 2 (CNL) and
//! `formulations/03` (why the model is charge-based).
//!
//! Contents:
//! - `pub const name`, `pub const Unknown`, `pub const terminal_count`
//! - `pub const Model = extern struct`, `pub const Instance = extern struct`
//! - `pub const jac_rows`, `pub const jac_pattern`
//! - `pub const q_pattern`, `pub const q_stamps`, `pub const site_classes`
//! - `pub inline fn eval(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S)`
//! - `pub inline fn q(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Sites(@This(), S)`
//! - `pub fn dcPattern(model: Model) [2]contract.Mask`

const contract = @import("../contract.zig");

/// The prefix of this model's GPU entries.
pub const name = "cnl";

/// The two terminals; the charge sits on `p` and its image on `n`.
pub const Unknown = enum(u8) { p, n };
/// No internal unknown: the charge is a function of the terminals alone.
pub const terminal_count = 2;

/// The card a batch shares.
pub const Model = extern struct {
    /// Voltage coefficient of the capacitance, per volt: `c(v) = c0 * (1 + a * v)`.
    a: f64 = 0,
};

/// One column per field, one value per lane.
pub const Instance = extern struct {
    /// Capacitance at zero volts, in farads.
    c0: f64 = 100e-9,
};

/// No row carries a static current.
pub const jac_rows: contract.Mask = 0;
/// No row, so no column.
pub const jac_pattern = [_]contract.Mask{ 0, 0 };

/// One charge, a function of both terminal voltages.
pub const q_pattern = [_]contract.Mask{contract.mask(Unknown, .{ .p, .n })};
/// The charge's current enters `p` and leaves `n`.
pub const q_stamps = [_]contract.QStamp(Unknown){
    .{ .site = 0, .row = .p, .sign = .plus },
    .{ .site = 0, .row = .n, .sign = .minus },
};
/// A capacitor between two nodes, either of which may carry static current elsewhere.
pub const site_classes = [_]contract.SiteClass{.capacitive};

/// No static current: an empty set of rows.
pub inline fn eval(
    comptime S: type,
    x: [2]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
) contract.Rows(@This(), S) {
    _ = .{ x, model, instance };
    return contract.rows(@This(), S, .{});
}

/// The stored charge, in coulombs.
pub inline fn q(
    comptime S: type,
    x: [2]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
) contract.Sites(@This(), S) {
    const v = contract.probes(@This(), S, x);
    const voltage = v.p.sub(v.n);
    const charge = voltage.add(voltage.mul(voltage).scale(0.5 * model.a)).mul(S.lift(instance.c0));
    return contract.sites(@This(), S, .{charge});
}

/// No DC current: a charge only.
pub fn dcPattern(model: Model) [2]contract.Mask {
    _ = model;
    return jac_pattern;
}

comptime {
    contract.validate(@This());
}
