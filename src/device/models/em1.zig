//! EM1: the Ebers-Moll transport npn of the shared example, without charge
//! storage. Three terminal voltages, a card and an instance in; the
//! current leaving each terminal and the two shot noises out:
//! `I_F = is * (exp(vbe / vt) - 1)`, `I_R = is * (exp(vbc / vt) - 1)`,
//! `I_C = I_F - I_R * (1 + 1/br)`, `I_B = I_F / bf + I_R / br`,
//! `I_E = I_C + I_B`. The exponential is not limited in `eval`: Newton is
//! kept away from its overflow by `limit`, ngspice's junction limiting of
//! both junction voltages against the point the device was last evaluated
//! at, which the host calls between iterations.
//! Cites: circuit-sim-by-hand `00-shared-example.md` section 2 (EM1);
//! `scripts/models.py`, `bjt`; ngspice `devsup.c` `DEVpnjlim` and
//! `bjtload.c` (both junctions limited), through the `spice-engine` skill's
//! NUMERICS.md and numerics.zig (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const name`, `pub const Unknown`, `pub const terminal_count`
//! - `pub const Model = extern struct`, `pub const Instance = extern struct`
//! - `pub const jac_rows`, `pub const jac_pattern`
//! - `pub const noise_generators`, `pub const limit_reads`, `pub const limit_writes`, `pub const seeds`
//! - `pub inline fn eval(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S)`
//! - `pub inline fn noise(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) [2]S.V`
//! - `pub inline fn limit(comptime F: type, x: [3]F.V, previous: [3]F.V, model: Model, instance: contract.Lanes(Instance, F.V)) Limited(F)`
//! - `pub inline fn seed(comptime F: type, model: Model, instance: contract.Lanes(Instance, F.V)) [3]F.V`
//! - `pub fn dcPattern(model: Model) [3]contract.Mask`

const std = @import("std");
const math = @import("exec").math;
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

/// Limiting reads both junctions, so all three terminals.
pub const limit_reads = terminals;
/// Limiting keeps the base and moves the collector and the emitter.
pub const limit_writes = contract.mask(Unknown, .{ .c, .e });
/// A cold start sets the collector and the emitter (`seed`).
pub const seeds = contract.mask(Unknown, .{ .c, .e });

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

/// The point to evaluate at: `x` with each junction voltage limited by
/// ngspice's `DEVpnjlim` against the same junction at `previous`, the
/// point the device was last evaluated at. The base stays; the emitter and
/// the collector move so that `vbe` and `vbc` take their limited values,
/// and a terminal whose junction was not limited keeps its own bits. Each
/// lane is limited on its own; `limited` holds the lanes it changed.
pub inline fn limit(
    comptime F: type,
    x: [3]F.V,
    previous: [3]F.V,
    model: Model,
    instance: contract.Lanes(Instance, F.V),
) Limited(F) {
    const vt = F.splat(physics.thermalVoltage(model.temperature));
    // Nagel's critical voltage, where the junction's curvature radius is smallest.
    const critical = vt * math.log(vt / (F.splat(std.math.sqrt2) * instance.is));
    const c, const b, const e = x;
    const emitter = junction(F, b - e, previous[1] - previous[2], vt, critical);
    const collector = junction(F, b - c, previous[1] - previous[0], vt, critical);
    return .{
        .x = .{ F.select(collector.limited, b - collector.v, c), b, F.select(emitter.limited, b - emitter.v, e) },
        .limited = F.either(emitter.limited, collector.limited),
    };
}

/// The cold-start point, ngspice BJT's `MODEINITJCT`: `vbe` at the
/// critical voltage and `vbc` at zero, as node voltages from the base at 0 V.
pub inline fn seed(comptime F: type, model: Model, instance: contract.Lanes(Instance, F.V)) [3]F.V {
    const vt = F.splat(physics.thermalVoltage(model.temperature));
    const critical = vt * math.log(vt / (F.splat(std.math.sqrt2) * instance.is));
    return .{ F.splat(0), F.splat(0), -critical };
}

/// Every terminal row depends on all three terminals at DC under every card.
pub fn dcPattern(model: Model) [3]contract.Mask {
    _ = model;
    return jac_pattern;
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

/// What `limit` returns: the point to evaluate at and the lanes it changed.
fn Limited(comptime F: type) type {
    return struct { x: [3]F.V, limited: F.Mask };
}

/// One junction voltage limited as `DEVpnjlim` limits it, per lane and
/// without a branch: a forward step past the critical voltage larger than
/// two thermal voltages is compressed logarithmically, and a reverse step
/// is floored one volt below the reflection of the previous voltage. The
/// logarithms of the lanes a select discards may be NaN.
inline fn junction(comptime F: type, new: F.V, old: F.V, vt: F.V, critical: F.V) struct { v: F.V, limited: F.Mask } {
    const two = F.splat(2);
    const forward = F.both(F.cmp(.gt, new, critical), F.cmp(.gt, @abs(new - old), vt + vt));
    const step = (new - old) / vt;
    const rising = old + vt * (two + math.log(step - two));
    const falling = old - vt * (two + math.log(two - step));
    const from_on = F.select(F.cmp(.gt, step, F.splat(0)), rising, falling);
    const from_off = vt * math.log(new / vt);
    const compressed = F.select(F.cmp(.gt, old, F.splat(0)), from_on, from_off);
    const floor = F.select(F.cmp(.gt, old, F.splat(0)), -old - F.splat(1), two * old - F.splat(1));
    const floored = F.both(F.cmp(.lt, new, F.splat(0)), F.cmp(.lt, new, floor));
    return .{
        .v = F.select(forward, compressed, F.select(floored, floor, new)),
        .limited = F.either(forward, floored),
    };
}
