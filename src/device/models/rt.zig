//! RT: the resistor with a temperature coefficient of the shared example.
//! Two terminal voltages, a card and an instance in; the current leaving
//! each terminal and its thermal noise out: `i = v / R` with
//! `R = r0 * (1 + tc1 * (temperature - tnom))`. Linear in the unknowns, so
//! both Jacobians are constant and the host stamps it once per step size.
//! Cites: circuit-sim-by-hand `00-shared-example.md` section 2 (RT).
//!
//! Contents:
//! - `pub const name`, `pub const Unknown`, `pub const terminal_count`
//! - `pub const Model = extern struct`, `pub const Instance = extern struct`
//! - `pub const jac_rows`, `pub const jac_pattern`, `pub const constant`
//! - `pub const noise_generators`
//! - `pub inline fn eval(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S)`
//! - `pub inline fn noise(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) [1]S.V`
//! - `pub fn dcPattern(model: Model) [2]contract.Mask`

const contract = @import("../contract.zig");
const physics = @import("../physics.zig");

/// The prefix of this model's GPU entries.
pub const name = "rt";

/// The two terminals; current is counted from `p` to `n`.
pub const Unknown = enum(u8) { p, n };
/// No internal unknown.
pub const terminal_count = 2;

/// The card a batch shares. A resistor at another temperature is another batch.
pub const Model = extern struct {
    /// First-order temperature coefficient, per kelvin.
    tc1: f64 = 0,
    /// The temperature at which the resistance is `r0`, in kelvin.
    tnom: f64 = 300,
    /// The device temperature, in kelvin.
    temperature: f64 = 300,
};

/// One column per field, one value per lane.
pub const Instance = extern struct {
    /// Resistance at `tnom`, in ohms.
    r0: f64 = 1e3,
};

/// Both terminals carry the current.
pub const jac_rows = terminals;
/// Each row reads both terminals.
pub const jac_pattern = [_]contract.Mask{ terminals, terminals };
/// Linear in its unknowns: the batch stamps the step-size plane.
pub const constant: contract.Constant = .{ .g = true, .c = true };

/// Thermal current noise `4kT/R` from `p` to `n`, in A^2/Hz.
pub const noise_generators = [_]contract.NoiseGenerator(Unknown){
    .{ .name = "thermal", .row = .p, .return_row = .n },
};

const terminals = contract.mask(Unknown, .{ .p, .n });

/// The current leaving each terminal through the resistor, in amperes.
pub inline fn eval(
    comptime S: type,
    x: [2]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
) contract.Rows(@This(), S) {
    const v = contract.probes(@This(), S, x);
    const current = v.p.sub(v.n).mul(S.lift(conductance(S.Lane, model, instance)));
    return contract.rows(@This(), S, .{ .p = current, .n = current.neg() });
}

/// The density of `noise_generators` at any bias.
pub inline fn noise(
    comptime S: type,
    x: [2]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
) [1]S.V {
    _ = x;
    const F = S.Lane;
    return .{F.splat(4 * physics.boltzmann * model.temperature) * conductance(F, model, instance)};
}

/// The pattern of every card: nothing switches off at DC.
pub fn dcPattern(model: Model) [2]contract.Mask {
    _ = model;
    return jac_pattern;
}

comptime {
    contract.validate(@This());
}

// ---- private ----

/// `1 / R` at the device temperature, in siemens.
inline fn conductance(comptime F: type, model: Model, instance: contract.Lanes(Instance, F.V)) F.V {
    return F.splat(1) / (instance.r0 * F.splat(1 + model.tc1 * (model.temperature - model.tnom)));
}
