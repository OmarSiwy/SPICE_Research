//! Compile-fail case: a conforming device with discrete state, handed to the
//! evaluation kernel. Must fail naming the device and the missing owner of
//! its state plane: a stateful device is refused, never evaluated as if it
//! had no state.
//! Cites: build brief 4.4 ("State protocol") and 4.7; docs/DEVICE_INTERFACE.md section 6.
//!
//! Contents: one device namespace and the instantiation that refuses it:
//! `pub const name`, `Unknown`, `terminal_count`, `Model`, `Instance`, `State`,
//! `jac_rows`, `jac_pattern`, `pub inline fn eval`, `pub inline fn accept`.

const contract = @import("device").contract;
const kernel = @import("kernel");

pub const name = "latch";
pub const Unknown = enum(u8) { p, n };
pub const terminal_count = 2;
pub const Model = extern struct { threshold: f64 = 0.5 };
pub const Instance = extern struct { conductance: f64 = 1e-3 };
/// The level held since the last accepted step.
pub const State = extern struct { level: f64 = 0 };
pub const jac_rows = contract.mask(Unknown, .{ .p, .n });
pub const jac_pattern = [_]contract.Mask{ jac_rows, jac_rows };

pub inline fn eval(
    comptime S: type,
    x: [2]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
    state: contract.Lanes(State, S.V),
) contract.Rows(@This(), S) {
    _ = model;
    const v = contract.probes(@This(), S, x);
    const current = v.p.sub(v.n).sub(S.lift(state.level)).mul(S.lift(instance.conductance));
    return contract.rows(@This(), S, .{ .p = current, .n = current.neg() });
}

pub inline fn accept(
    comptime S: type,
    x: [2]S.V,
    model: Model,
    instance: contract.Lanes(Instance, S.V),
    state: contract.Lanes(State, S.V),
) contract.Lanes(State, S.V) {
    _ = .{ instance, state };
    const v = contract.probes(@This(), S, x);
    const high = S.con(model.threshold).lt(v.p.sub(v.n));
    return .{ .level = S.Lane.select(high, S.Lane.splat(1), S.Lane.splat(0)) };
}

comptime {
    contract.validate(@This());
    _ = kernel.evaluate.Evaluate(@This(), .linearize);
}
