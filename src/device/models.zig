//! The device models this core ships: a tag in, the namespace of its model
//! out. A closed set: every caller dispatches per batch with `inline else`,
//! so the compiler lists each site a new model must reach.
//! Cites: build brief 4.4 ("Hand-write the five models"); circuit-sim-by-hand
//! `00-shared-example.md` section 2.
//!
//! Contents:
//! - `pub const Kind = enum(u16)`: one tag per device model.
//! - `pub fn Device(comptime kind: Kind) type`: the namespace of a model.

const rt = @import("models/rt.zig");
const cnl = @import("models/cnl.zig");
const lrs = @import("models/lrs.zig");
const sql = @import("models/sql.zig");
const em1 = @import("models/em1.zig");

/// One tag per device model; a circuit batch stores its backing integer.
/// Adding a model is one file under `models/`, one tag here and one arm of
/// `Device`.
pub const Kind = enum(u16) { rt, cnl, lrs, sql, em1 };

/// The namespace of the model `kind`: its declarations under the contract.
pub fn Device(comptime kind: Kind) type {
    return switch (kind) {
        .rt => rt,
        .cnl => cnl,
        .lrs => lrs,
        .sql => sql,
        .em1 => em1,
    };
}
