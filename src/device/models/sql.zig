//! SQL: the square-law nMOS of the shared example. Three terminal
//! voltages, a card and an instance in; the drain current leaving `d` and
//! entering `s`, and its channel noise, out. With `vov = vgs - vth`:
//! cutoff (`vov <= 0`) carries nothing, saturation (`vds >= vov`) carries
//! `k/2 * vov^2 * (1 + lambda * vds)`, and the triode region carries
//! `k * (vov * vds - vds^2 / 2) * (1 + lambda * vds)`. The body is
//! straight-line: both regions are computed and a select keeps one, so a
//! batch of instances in different regions runs as one vector. The gate
//! carries no current, so it has no row. Static: no charge. Newton is kept
//! from large steps by `limit`, ngspice's MOS limiting of the gate and
//! drain voltages against the point the device was last evaluated at
//! (`DEVfetlim` on the controlling gate voltage, `DEVlimvds` on the drain),
//! which the host calls between iterations.
//! Cites: circuit-sim-by-hand `00-shared-example.md` section 2 (SQL);
//! `scripts/models.py`, `mos` (the region tests, `vds >= 0` assumed);
//! ngspice 45.2 `devsup.c` (`DEVfetlim`, `DEVlimvds`) and `mos1load.c`
//! (their order, forward and reverse) (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const name`, `pub const Unknown`, `pub const terminal_count`
//! - `pub const Model = extern struct`, `pub const Instance = extern struct`
//! - `pub const jac_rows`, `pub const jac_pattern`
//! - `pub const noise_generators`, `pub const ddx_reads`, `pub const limit_reads`, `pub const limit_writes`
//! - `pub inline fn eval(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S)`
//! - `pub inline fn noise(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) [1]S.V`
//! - `pub inline fn limit(comptime F: type, x: [3]F.V, previous: [3]F.V, model: Model, instance: contract.Lanes(Instance, F.V)) Limited(F)`
//! - `pub const seeds`, `pub inline fn seed(comptime F: type, model: Model, instance: contract.Lanes(Instance, F.V)) [3]F.V`
//! - `pub fn dcPattern(model: Model) [3]contract.Mask`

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

/// Limiting reads the gate-source and drain-source voltages, so all three terminals.
pub const limit_reads = terminals;
/// Limiting keeps the source and moves the gate and the drain.
pub const limit_writes = contract.mask(Unknown, .{ .d, .g });
/// A cold start sets the gate and the drain (`seed`).
pub const seeds = contract.mask(Unknown, .{ .d, .g });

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

/// The point to evaluate at: `x` with its gate and drain voltages limited
/// as ngspice's MOS1 limits them against `previous`, the point the device
/// was last evaluated at, with the threshold `vth` as `von`. When the last
/// `vds` was not negative, `DEVfetlim` limits `vgs` with `vgd` kept, then
/// `DEVlimvds` limits `vds`; otherwise `DEVfetlim` limits `vgd` with `vgs`
/// kept and `DEVlimvds` limits `-vds`, the gate following the drain. The
/// source stays; a terminal whose voltage to the source was not changed
/// keeps its own bits. Each lane is limited on its own; `limited` holds the
/// lanes it changed.
pub inline fn limit(
    comptime F: type,
    x: [3]F.V,
    previous: [3]F.V,
    model: Model,
    instance: contract.Lanes(Instance, F.V),
) Limited(F) {
    _ = instance;
    const d, const g, const s = x;
    const vgs = g - s;
    const vds = d - s;
    const vgd = g - d;
    const old_vgs = previous[1] - previous[2];
    const old_vds = previous[0] - previous[2];
    const von = F.splat(model.vth);
    // Forward: DEVfetlim on vgs with vgd kept, then DEVlimvds.
    const gate = fetlim(F, vgs, old_vgs, von);
    const gate_moved = F.cmp(.neq, gate, vgs);
    const forward_vds = limvds(F, F.select(gate_moved, gate - vgd, vds), old_vds);
    // Reverse: DEVfetlim on vgd with vgs kept, then DEVlimvds on -vds; vgs = vgd + vds.
    const gate_drain = fetlim(F, vgd, old_vgs - old_vds, von);
    const gate_drain_moved = F.cmp(.neq, gate_drain, vgd);
    const reverse_vds = -limvds(F, -F.select(gate_drain_moved, vgs - gate_drain, vds), -old_vds);
    const reverse_moved = F.either(gate_drain_moved, F.cmp(.neq, reverse_vds, vds));
    const reverse_vgs = F.select(reverse_moved, gate_drain + reverse_vds, vgs);
    const forward = F.cmp(.gte, old_vds, F.splat(0));
    const new_vgs = F.select(forward, gate, reverse_vgs);
    const new_vds = F.select(forward, forward_vds, reverse_vds);
    const gate_changed = F.cmp(.neq, new_vgs, vgs);
    const drain_changed = F.cmp(.neq, new_vds, vds);
    return .{
        .x = .{ F.select(drain_changed, s + new_vds, d), F.select(gate_changed, s + new_vgs, g), s },
        .limited = F.either(gate_changed, drain_changed),
    };
}

/// The cold-start point, ngspice MOS1's `MODEINITJCT`: `vgs` at the
/// threshold and `vds` at zero, as node voltages from the source at 0 V.
pub inline fn seed(comptime F: type, model: Model, instance: contract.Lanes(Instance, F.V)) [3]F.V {
    _ = instance;
    return .{ F.splat(0), F.splat(model.vth), F.splat(0) };
}

/// The drain row depends on all three terminals at DC under every card.
pub fn dcPattern(model: Model) [3]contract.Mask {
    _ = model;
    return jac_pattern;
}

comptime {
    contract.validate(@This());
}

// ---- private ----

/// What `limit` returns: the point to evaluate at and the lanes it changed.
fn Limited(comptime F: type) type {
    return struct { x: [3]F.V, limited: F.Mask };
}

/// `DEVfetlim`: a gate voltage `new` limited against `old` around the
/// threshold `von`, per lane and without a branch. From off it may rise to
/// half a volt above `von`, from the middle region to four volts above it
/// or half a volt below it, and from well on (3.5 V above `von`) it moves
/// by at most a step that grows with its distance from `von`. ngspice's
/// `MAX` and `MIN` are selects, so a NaN takes the bound as they do.
inline fn fetlim(comptime F: type, new: F.V, old: F.V, von: F.V) F.V {
    const above = old - von;
    const step_high = @abs(above + above) + F.splat(2);
    const step_low = @abs(above) + F.splat(1);
    const well_on = von + F.splat(3.5);
    const delta = new - old;
    const falling = F.cmp(.lte, delta, F.splat(0));
    const going_off = F.select(
        F.cmp(.gte, new, well_on),
        F.select(F.cmp(.gt, -delta, step_low), old - step_low, new),
        maximum(F, new, von + F.splat(2)),
    );
    const staying_on = F.select(F.cmp(.gte, delta, step_high), old + step_high, new);
    const high = F.select(falling, going_off, staying_on);
    const middle = F.select(falling, maximum(F, new, von - F.splat(0.5)), minimum(F, new, von + F.splat(4)));
    const on = F.select(F.cmp(.gte, old, well_on), high, middle);
    const ceiling = von + F.splat(0.5);
    const off_rising = F.select(F.cmp(.lte, new, ceiling), F.select(F.cmp(.gt, delta, step_low), old + step_low, new), ceiling);
    const off_falling = F.select(F.cmp(.gt, -delta, step_high), old - step_high, new);
    const off = F.select(falling, off_falling, off_rising);
    return F.select(F.cmp(.gte, old, von), on, off);
}

/// `DEVlimvds`: a drain voltage `new` limited against `old`, per lane and
/// without a branch: below 3.5 V it may rise to 4 V and fall to -0.5 V;
/// above, it may rise to three times `old` plus 2 V and fall to 2 V.
inline fn limvds(comptime F: type, new: F.V, old: F.V) F.V {
    const rising = F.cmp(.gt, new, old);
    const high = F.select(rising, minimum(F, new, F.splat(3) * old + F.splat(2)), F.select(F.cmp(.lt, new, F.splat(3.5)), maximum(F, new, F.splat(2)), new));
    const low = F.select(rising, minimum(F, new, F.splat(4)), maximum(F, new, F.splat(-0.5)));
    return F.select(F.cmp(.gte, old, F.splat(3.5)), high, low);
}

/// ngspice's `MAX(a, b)`: `a > b ? a : b`, per lane.
inline fn maximum(comptime F: type, a: F.V, b: F.V) F.V {
    return F.select(F.cmp(.gt, a, b), a, b);
}

/// ngspice's `MIN(a, b)`: `a < b ? a : b`, per lane.
inline fn minimum(comptime F: type, a: F.V, b: F.V) F.V {
    return F.select(F.cmp(.lt, a, b), a, b);
}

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
