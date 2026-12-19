//! Compile-fail case: a device whose row depends on an unknown its declared
//! pattern leaves out. Must fail naming the row and both dependency sets:
//! a declared pattern is checked against the arithmetic, not trusted.
//! Cites: build brief 4.4 ("a structural DC Jacobian pattern per device");
//! docs/DEVICE_INTERFACE.md section 3.
//!
//! Contents: one device namespace and the instantiation that refuses it:
//! `pub const name`, `Unknown`, `terminal_count`, `Model`, `Instance`, `jac_rows`,
//! `jac_pattern` (wrong) and `pub inline fn eval`.

const core = @import("core");
const contract = @import("device").contract;

pub const name = "leaky";
pub const Unknown = enum(u8) { p, n };
pub const terminal_count = 2;
pub const Model = extern struct { gain: f64 = 1 };
pub const Instance = extern struct { size: f64 = 1 };
pub const jac_rows = contract.mask(Unknown, .{.p});
/// Wrong: row `p` below also reads `n`.
pub const jac_pattern = [_]contract.Mask{ contract.mask(Unknown, .{.p}), 0 };

pub inline fn eval(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S) {
    _ = instance;
    const v = contract.probes(@This(), S, x);
    return contract.rows(@This(), S, .{ .p = v.p.sub(v.n).scale(model.gain) });
}

comptime {
    contract.validate(@This());
    const F = core.lanes.Lanes(f64, 1);
    _ = eval(contract.Family(F, 0), .{ 0, 0 }, .{}, .{ .size = 1 });
}
