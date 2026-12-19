//! The `device` module: what a device is and the devices this core ships.
//! The contract and its validation, the scalar family device bodies compute
//! in, the physical constants, the five hand-written models of the shared
//! example behind one closed tag, their typed batches in a circuit, and the
//! staging layout with its pull map. Imports `core` and `exec` (for the
//! device-safe math). Everything a kernel body reaches from here compiles
//! for a GPU: no allocation, no thread, no file.
//! Cites: build brief 4.1 and 4.4; docs/DEVICE_INTERFACE.md.
//!
//! Contents:
//! - namespaces: `contract` (the contract, `validate`, `Family`), `physics`,
//!   `staging` (staging cells and the pull map)
//! - models (`models.zig`): `Kind`, `Device`
//! - typed batches (`batch.zig`): `Card`, `card`, `kindOf`, `modelOf`, `plane`, `classFields`

const models = @import("models.zig");
const batch = @import("batch.zig");

/// The device contract: the declarations a device makes and the typed
/// surface hosts read them through.
pub const contract = @import("contract.zig");
/// Physical constants shared by the models and their fixtures.
pub const physics = @import("physics.zig");
/// Where evaluation outputs are staged and which of them each slot sums.
pub const staging = @import("staging.zig");

/// One tag per shipped model: what a circuit batch stores.
pub const Kind = models.Kind;
/// The namespace of a model, by tag.
pub const Device = models.Device;

/// A batch being filled, typed by its model.
pub const Card = batch.Card;
/// Opens a typed batch in a circuit builder.
pub const card = batch.card;
/// The model of a circuit batch.
pub const kindOf = batch.kindOf;
/// The card of a circuit batch, typed.
pub const modelOf = batch.modelOf;
/// The value plane a model stamps.
pub const plane = batch.plane;
/// The instance fields that determine an evaluation of a model.
pub const classFields = batch.classFields;

// ---- tests ----

test {
    _ = @import("family.zig");
    _ = @import("validate.zig");
    _ = contract;
    _ = physics;
    _ = staging;
    _ = models;
    _ = batch;
}
