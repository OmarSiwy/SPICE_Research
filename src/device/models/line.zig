//! LINE: a transmission line, both ends in one device: four terminal voltages, the current into
//! either end and an instance in; each end's equation `v = Z0 i + E` out, where `E` is the wave that left the other
//! end one delay ago, `v + Z0 i` there. At rest that wave is the present one, so the line is a wire, or with loss a resistance. In time it is a number
//! known before the step, which `assembly.Lines` puts into the right-hand side, and the ends do not touch. With loss `Z0` there is one of the step, its too.
//! Cites: ngspice 47 `traload.c`, `trainit.c`; docs/DECISIONS.md T17, T18.
//!
//! Contents:
//! - `pub const name`, `pub const Unknown`, `pub const terminal_count`
//! - `pub const Model = extern struct`, `pub const Instance = extern struct`
//! - `pub const jac_rows`, `pub const jac_pattern`, `pub const constant`
//! - `pub inline fn eval(comptime S: type, x: [6]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S)`
//! - `pub fn dcPattern(model: Model) [6]contract.Mask`

const contract = @import("../contract.zig");

/// The prefix of this model's GPU entries.
pub const name = "line";

/// Plus and minus of the first end, of the second, then the current into the plus of either.
pub const Unknown = enum(u8) { p1, n1, p2, n2, i1, i2 };
/// The four nodes; the currents are internal unknowns.
pub const terminal_count = 4;

/// Two lines differ in their instances alone.
pub const Model = extern struct {};

/// One column per field, one value per lane.
pub const Instance = extern struct {
    /// The characteristic impedance, in ohms.
    ohms: f64 = 50,
    /// The delay, in seconds.
    seconds: f64 = 1e-9,
    /// The resistance along the line over `ohms`: twice the nepers a front loses.
    loss: f64 = 0,
    /// What stands at either end where a transient starts from given voltages: volts across it and amperes into its plus.
    volts_1: f64 = 0,
    amperes_1: f64 = 0,
    volts_2: f64 = 0,
    amperes_2: f64 = 0,
    /// A wave has a corner where its slope changes by this share of the larger of the two and so many volts a second. ngspice's
    /// share is 1, by which an edge after rest has none; and it asks for 1 V/s, which rounding has too. Negative: what moves the wave
    /// by `vntol` if it is left out (`assembly.Lines`).
    relative: f64 = 0.9,
    absolute: f64 = -1,
    /// 0 at rest, 1 in a transient (`assembly.Lines` sets it in its stage).
    moving: f64 = 0,
};

/// The nodes carry the currents; the last two rows are the ends' equations.
pub const jac_rows = every;
/// An end's equation reads all six at rest.
pub const jac_pattern = [_]contract.Mask{ first, first, second, second, every, every };
/// Linear in its unknowns: the batch stamps the step-size plane.
pub const constant: contract.Constant = .{ .g = true, .c = true };

const first = contract.mask(Unknown, .{.i1});
const second = contract.mask(Unknown, .{.i2});
const every = contract.mask(Unknown, .{ .p1, .n1, .p2, .n2, .i1, .i2 });
/// ngspice's `gmin` of the wire, without which a loop of lines is singular.
const lost = 1e-12;

/// The current into every node, in amperes, and what each end's equation misses, in volts.
pub inline fn eval(comptime S: type, x: [6]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S) {
    _ = model;
    const F = S.Lane;
    const v = contract.probes(@This(), S, x);
    const resting = S.lift(F.splat(1) - instance.moving);
    const half = F.splat(0.5) * instance.loss;
    const ohms = S.lift(instance.ohms * (F.splat(1) + half));
    const across = .{ v.p1.sub(v.n1), v.p2.sub(v.n2) };
    const back = S.lift(instance.ohms * (F.splat(1 - lost) - half));
    return contract.rows(@This(), S, .{
        .p1 = v.i1,
        .n1 = v.i1.neg(),
        .p2 = v.i2,
        .n2 = v.i2.neg(),
        .i1 = across[0].sub(v.i1.mul(ohms)).sub(across[1].add(v.i2.mul(back)).mul(resting)),
        .i2 = across[1].sub(v.i2.mul(ohms)).sub(across[0].add(v.i1.mul(back)).mul(resting)),
    });
}

/// At rest: the pattern of every card.
pub fn dcPattern(model: Model) [6]contract.Mask {
    _ = model;
    return jac_pattern;
}

comptime {
    contract.validate(@This());
}
