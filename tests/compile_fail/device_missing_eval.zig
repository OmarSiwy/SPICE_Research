//! Compile-fail case: a device that declares everything but `eval`. Must
//! fail naming the device and the missing declaration with its signature.
//! Cites: build brief 4.4 ("compile-time validation"); docs/DEVICE_INTERFACE.md section 2.
//!
//! Contents: one device namespace that `contract.validate` refuses:
//! `pub const name`, `Unknown`, `terminal_count`, `Model`, `Instance`, `jac_rows`,
//! `jac_pattern`, and no `eval`.

const contract = @import("device").contract;

pub const name = "broken";
pub const Unknown = enum(u8) { p, n };
pub const terminal_count = 2;
pub const Model = extern struct { gain: f64 = 1 };
pub const Instance = extern struct { size: f64 = 1 };
pub const jac_rows = contract.mask(Unknown, .{ .p, .n });
pub const jac_pattern = [_]contract.Mask{ jac_rows, jac_rows };

comptime {
    contract.validate(@This());
}
