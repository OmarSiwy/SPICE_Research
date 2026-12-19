//! Compile-fail case: a conforming device with one misspelled hook. Must
//! fail naming the declaration, so a typo is never a silently ignored hook.
//! Cites: build brief 4.4; VerA `docs/host/device.md` ("a typo in a
//! hand-written device is an error, not an ignored hook").
//!
//! Contents: one device namespace that `contract.validate` refuses:
//! `pub const name`, `Unknown`, `terminal_count`, `Model`, `Instance`, `jac_rows`,
//! `jac_pattern`, `pub inline fn eval`, and `noise_generator`, which is no name of the contract.

const contract = @import("device").contract;

pub const name = "typo";
pub const Unknown = enum(u8) { p, n };
pub const terminal_count = 2;
pub const Model = extern struct { gain: f64 = 1 };
pub const Instance = extern struct { size: f64 = 1 };
pub const jac_rows: contract.Mask = 0;
pub const jac_pattern = [_]contract.Mask{ 0, 0 };

/// Misspelled: the contract's name is `noise_generators`.
pub const noise_generator = [_]contract.NoiseGenerator(Unknown){.{ .name = "thermal", .row = .p }};

pub inline fn eval(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S) {
    _ = .{ x, model, instance };
    return contract.rows(@This(), S, .{});
}

comptime {
    contract.validate(@This());
}
