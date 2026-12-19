//! EM1: the Ebers-Moll transport npn of the shared example, without charge
//! storage. Three terminal voltages, a card and an instance in; the
//! current leaving each terminal and the two shot noises out:
//! `I_F = is * (exp(vbe / vt) - 1)`, `I_R = is * (exp(vbc / vt) - 1)`,
//! `I_C = I_F - I_R * (1 + 1/br)`, `I_B = I_F / bf + I_R / br`,
//! `I_E = I_C + I_B`. The exponential is not limited here: keeping Newton
//! away from its overflow is the host's junction limiting.
//! Cites: circuit-sim-by-hand `00-shared-example.md` section 2 (EM1);
//! `scripts/models.py`, `bjt`.
//!
//! Contents:
//! - `pub const name`, `pub const Unknown`, `pub const terminal_count`
//! - `pub const Model = extern struct`, `pub const Instance = extern struct`
//! - `pub const jac_rows`, `pub const jac_pattern`
//! - `pub const noise_generators`
//! - `pub inline fn eval(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S)`
//! - `pub inline fn noise(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) [2]S.V`

const contract = @import("../contract.zig");
const physics = @import("../physics.zig");

/// The prefix of this model's GPU entries.
pub const name = "em1";

/// Collector, base, emitter.
pub const Unknown = enum(u8) { c, b, e };
/// No internal unknown: the transport model has no series resistance.
pub const terminal_count = 3;

/// The card a batch shares.
pub const Model = extern struct {
    /// Forward current gain.
    bf: f64 = 100,
    /// Reverse current gain.
    br: f64 = 2,
    /// The device temperature, in kelvin.
    temperature: f64 = 300,
};

/// One column per field, one value per lane.
pub const Instance = extern struct {
    /// Transport saturation current, in amperes.
    is: f64 = 1e-14,
};

/// Every terminal carries current.
pub const jac_rows = terminals;
/// Each terminal current depends on both junction voltages, so on all three terminals.
pub const jac_pattern = [_]contract.Mask{ terminals, terminals, terminals };

/// Shot noise of the collector current, `2q|I_C|` from `c` to `e`, and of
/// the base current, `2q|I_B|` from `b` to `e`, in A^2/Hz.
pub const noise_generators = [_]contract.NoiseGenerator(Unknown){
    .{ .name = "shot_c", .row = .c, .return_row = .e },
    .{ .name = "shot_b", .row = .b, .return_row = .e },
};

const terminals = contract.mask(Unknown, .{ .c, .b, .e });

/// The current entering the collector and the base and leaving the
/// emitter, as the current leaving each terminal's node, in amperes.
pub inline fn eval(
    comptime S: type,
    x: [3]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
) contract.Rows(@This(), S) {
    const currents = terminalCurrents(S, x, model, instance);
    return contract.rows(@This(), S, .{
        .c = currents.collector,
        .b = currents.base,
        .e = currents.collector.add(currents.base).neg(),
    });
}

/// The density of `noise_generators` at bias `x`.
pub inline fn noise(
    comptime S: type,
    x: [3]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
) [2]S.V {
    const currents = terminalCurrents(S, x, model, instance);
    const shot = S.Lane.splat(2 * physics.elementary_charge);
    return .{ shot * @abs(currents.collector.val()), shot * @abs(currents.base.val()) };
}

comptime {
    contract.validate(@This());
}

// ---- private ----

/// Collector and base current, each a function of all three terminals.
fn Currents(comptime S: type) type {
    return struct { collector: S.Of(terminals), base: S.Of(terminals) };
}

inline fn terminalCurrents(
    comptime S: type,
    x: [3]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
) Currents(S) {
    const v = contract.probes(@This(), S, x);
    const per_volt = 1 / physics.thermalVoltage(model.temperature);
    const saturation = S.lift(instance.is);
    const forward = v.b.sub(v.e).scale(per_volt).exp().add(S.con(-1)).mul(saturation);
    const reverse = v.b.sub(v.c).scale(per_volt).exp().add(S.con(-1)).mul(saturation);
    return .{
        .collector = forward.sub(reverse.scale(1 + 1 / model.br)),
        .base = forward.scale(1 / model.bf).add(reverse.scale(1 / model.br)),
    };
}
