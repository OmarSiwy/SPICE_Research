//! LRS: the inductor with series loss of the shared example, a branch
//! model. Two terminal voltages, its own branch current, a card and an
//! instance in; the branch equation `v = d(flux)/dt + rs * i` with
//! `flux = l * i`, and the series thermal noise out. The branch current is
//! an internal unknown, so at DC the device is a resistor of `rs` ohms and
//! not a short.
//! Cites: circuit-sim-by-hand `00-shared-example.md` sections 2 (LRS) and
//! 3 (row 4 of `f` and `q`).
//!
//! Contents:
//! - `pub const name`, `pub const Unknown`, `pub const terminal_count`
//! - `pub const Model = extern struct`, `pub const Instance = extern struct`
//! - `pub const jac_rows`, `pub const jac_pattern`, `pub const constant`
//! - `pub const q_pattern`, `pub const q_stamps`, `pub const site_classes`
//! - `pub const noise_generators`
//! - `pub inline fn eval(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S)`
//! - `pub inline fn q(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Sites(@This(), S)`
//! - `pub inline fn noise(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) [1]S.V`
//! - `pub fn dcPattern(model: Model) [3]contract.Mask`

const contract = @import("../contract.zig");
const physics = @import("../physics.zig");

/// The prefix of this model's GPU entries.
pub const name = "lrs";

/// The two terminals, then the branch current, which flows from `p` to `n`.
pub const Unknown = enum(u8) { p, n, i };
/// `p` and `n`; the branch current `i` is the internal unknown.
pub const terminal_count = 2;

/// The card a batch shares.
pub const Model = extern struct {
    /// The device temperature, in kelvin.
    temperature: f64 = 300,
};

/// One column per field, one value per lane.
pub const Instance = extern struct {
    /// Inductance, in henries.
    l: f64 = 1e-3,
    /// Series resistance, in ohms.
    rs: f64 = 0,
};

/// Both node rows carry the branch current; row `i` is the branch equation.
pub const jac_rows = contract.mask(Unknown, .{ .p, .n, .i });
/// The node rows read the branch current alone; the branch row reads all three.
pub const jac_pattern = [_]contract.Mask{ branch, branch, contract.mask(Unknown, .{ .p, .n, .i }) };
/// Linear in its unknowns: the batch stamps the step-size plane.
pub const constant: contract.Constant = .{ .g = true, .c = true };

/// One flux, a function of the branch current, in the branch row.
pub const q_pattern = [_]contract.Mask{branch};
/// The flux's time derivative enters the branch equation.
pub const q_stamps = [_]contract.QStamp(Unknown){.{ .site = 0, .row = .i, .sign = .plus }};
/// A flux of the branch current.
pub const site_classes = [_]contract.SiteClass{.inductive};

/// Thermal voltage noise `4kT * rs` in series, in V^2/Hz in the branch row.
pub const noise_generators = [_]contract.NoiseGenerator(Unknown){.{ .name = "thermal", .row = .i }};

const branch = contract.mask(Unknown, .{.i});

/// The branch current leaving `p` and entering `n`, in amperes, and the
/// static part of the branch equation, `rs * i - (v_p - v_n)`, in volts.
pub inline fn eval(
    comptime S: type,
    x: [3]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
) contract.Rows(@This(), S) {
    _ = model;
    const v = contract.probes(@This(), S, x);
    const drop = v.i.mul(S.lift(instance.rs)).sub(v.p.sub(v.n));
    return contract.rows(@This(), S, .{ .p = v.i, .n = v.i.neg(), .i = drop });
}

/// The flux, in webers.
pub inline fn q(
    comptime S: type,
    x: [3]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
) contract.Sites(@This(), S) {
    _ = model;
    const v = contract.probes(@This(), S, x);
    return contract.sites(@This(), S, .{v.i.mul(S.lift(instance.l))});
}

/// The density of `noise_generators` at any bias.
pub inline fn noise(
    comptime S: type,
    x: [3]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
) [1]S.V {
    _ = x;
    return .{S.Lane.splat(4 * physics.boltzmann * model.temperature) * instance.rs};
}

/// At DC the branch is its resistance: the pattern of every card.
pub fn dcPattern(model: Model) [3]contract.Mask {
    _ = model;
    return jac_pattern;
}

comptime {
    contract.validate(@This());
}
