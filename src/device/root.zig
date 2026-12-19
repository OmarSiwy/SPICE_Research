//! The `device` module: what a device is and the devices this core ships.
//! The contract and its validation, the scalar family device bodies compute
//! in, the physical constants, and the five hand-written models of the
//! shared example behind one closed tag. Imports `core` and `exec` (for the
//! device-safe math). Everything a kernel body reaches from here compiles
//! for a GPU: no allocation, no thread, no file.
//! Cites: build brief 4.1 and 4.4; docs/DEVICE_INTERFACE.md.
//!
//! Contents:
//! - namespaces: `contract` (the contract, `validate`, `Family`), `physics`,
//!   `staging` (staging cells and the pull map)
//! - `pub const Kind = enum(u16)`: one tag per device model.
//! - `pub fn Device(comptime kind: Kind) type`: the namespace of a model.

const rt = @import("models/rt.zig");
const cnl = @import("models/cnl.zig");
const lrs = @import("models/lrs.zig");
const sql = @import("models/sql.zig");
const em1 = @import("models/em1.zig");

/// The device contract: the declarations a device makes and the typed
/// surface hosts read them through.
pub const contract = @import("contract.zig");
/// Physical constants shared by the models and their fixtures.
pub const physics = @import("physics.zig");
/// Where evaluation outputs are staged and which of them each slot sums.
pub const staging = @import("staging.zig");

/// One tag per device model, in the order batches of a circuit are kept.
/// Adding a model is one file under `models/`, one tag here and one arm of
/// `Device`; every caller dispatches per batch with `inline else`.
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

// ---- tests ----

test {
    _ = @import("family.zig");
    _ = contract;
    _ = physics;
    _ = staging;
    _ = @import("validate.zig");
}
