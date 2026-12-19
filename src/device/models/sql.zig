//! SQL: the square-law nMOS of the shared example. Three terminal
//! voltages, a card and an instance in; the drain current leaving `d` and
//! entering `s`, and its channel noise, out. With `vov = vgs - vth`:
//! cutoff (`vov <= 0`) carries nothing, saturation (`vds >= vov`) carries
//! `k/2 * vov^2 * (1 + lambda * vds)`, and the triode region carries
//! `k * (vov * vds - vds^2 / 2) * (1 + lambda * vds)`. The body is
//! straight-line: both regions are computed and a select keeps one, so a
//! batch of instances in different regions runs as one vector. The gate
//! carries no current, so it has no row. Static: no charge.
//! Cites: circuit-sim-by-hand `00-shared-example.md` section 2 (SQL);
//! `scripts/models.py`, `mos` (the region tests, `vds >= 0` assumed).
//!
//! Contents:
//! - `pub const name`, `pub const Unknown`, `pub const terminal_count`
//! - `pub const Model = extern struct`, `pub const Instance = extern struct`
//! - `pub const jac_rows`, `pub const jac_pattern`
//! - `pub const noise_generators`, `pub const ddx_reads`
//! - `pub inline fn eval(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S)`
//! - `pub inline fn noise(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) [1]S.V`

const contract = @import("../contract.zig");
const physics = @import("../physics.zig");

/// The prefix of this model's GPU entries.
pub const name = "sql";

/// Drain, gate, source.
pub const Unknown = enum(u8) { d, g, s };
/// No internal unknown: no series resistance.
pub const terminal_count = 3;

/// The card a batch shares.
pub const Model = extern struct {
    /// Threshold voltage, in volts.
    vth: f64 = 0.5,
    /// Channel-length modulation, per volt.
    lambda: f64 = 0,
    /// Channel noise factor.
    gamma: f64 = 2.0 / 3.0,
    /// The device temperature, in kelvin.
    temperature: f64 = 300,
};

/// One column per field, one value per lane.
pub const Instance = extern struct {
    /// Transconductance parameter, in A/V^2.
    k: f64 = 2e-3,
};

/// The gate draws no current: no row `g`.
pub const jac_rows = contract.mask(Unknown, .{ .d, .s });
/// The drain current reads all three terminals.
pub const jac_pattern = [_]contract.Mask{ terminals, 0, terminals };

/// Channel current noise `4kT * gamma * gm` from `d` to `s`, in A^2/Hz.
pub const noise_generators = [_]contract.NoiseGenerator(Unknown){
    .{ .name = "channel", .row = .d, .return_row = .s },
};

/// `noise` reads the transconductance, the derivative by the gate.
pub const ddx_reads = contract.mask(Unknown, .{.g});

const terminals = contract.mask(Unknown, .{ .d, .g, .s });

/// The drain current leaving `d` and entering `s`, in amperes.
pub inline fn eval(
    comptime S: type,
    x: [3]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
) contract.Rows(@This(), S) {
    const current = drainCurrent(S, x, model, instance);
    return contract.rows(@This(), S, .{ .d = current, .s = current.neg() });
}

/// The density of `noise_generators` at bias `x`.
pub inline fn noise(
    comptime S: type,
    x: [3]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
) [1]S.V {
    const transconductance = drainCurrent(S, x, model, instance).ddxAt(@backingInt(Unknown.g));
    return .{S.Lane.splat(4 * physics.boltzmann * model.temperature * model.gamma) * transconductance};
}

comptime {
    contract.validate(@This());
}

// ---- private ----

/// The drain current in every region, selected per point.
inline fn drainCurrent(
    comptime S: type,
    x: [3]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
) S.Of(terminals) {
    const v = contract.probes(@This(), S, x);
    const vov = v.g.sub(v.s).add(S.con(-model.vth));
    const vds = v.d.sub(v.s);
    const saturated = vov.mul(vov).scale(0.5);
    const triode = vov.mul(vds).sub(vds.mul(vds).scale(0.5));
    const channel = S.sel(vov.le(vds), saturated, triode);
    const modulated = channel.mul(vds.scale(model.lambda).add(S.con(1))).mul(S.lift(instance.k));
    return S.sel(vov.le(S.con(0)), S.con(0), modulated);
}
