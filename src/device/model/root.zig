//! The `device` module: what a device is and the devices this core ships.
//! The contract and its validation, the scalar family device bodies compute
//! in, the physical constants, the nine hand-written models (the shared
//! example's five, the cubic conductance, the toggle flip-flop, the NAND
//! gate and the line without loss) and the production models of the build behind one closed tag,
//! each model's layout record, the batches of a circuit, and the staging
//! layout with its pull map. A production model is its layout record and
//! the entries of the model library (`library.zig`, over the ABI of
//! `model_abi`): nothing here is compiled per production model. Imports
//! `core`, `exec` (for the device-safe math), `model_abi` and `production`
//! (the names of the build's production models). Everything a hand-written
//! model's kernel body reaches from here compiles for a GPU: no allocation,
//! no thread, no file; a production model runs on the CPU only.
//! Cites: build brief 4.1 and 4.4; docs/DEVICE_INTERFACE.md; docs/DECISIONS.md ML1.
//!
//! Contents:
//! - namespaces: `contract` (the contract, `validate`, `Family`), `physics`,
//!   `staging` (staging cells and the pull map), `abi` (the model library's ABI)
//! - models (`models.zig`): `Kind`, `HandWritten`, `Device`, `nameOf`, `Brought`, `bring`, `isBrought`, `timeField`, `handWrittenOf`,
//!   `productionOf`, `inLanes`, `modelOfKernel`, `layoutOf`, `propertiesOf`, `Properties`, `Sites`, `memoryOf`, `isCopies`, `fieldOf`, `entriesOf`; from the model library
//!   (`library.zig`): `Parameter`, `CardError`, `checkLayout`
//! - batches (`batch.zig`): `Card`, `card`, `prepare`, `cardWords`, `begin`, `finish`, `example`, `withoutKernel`, `parameterOf`, `changeCard`, `changeCardAll`, `setGmin`, `sameCard`, `ProductionCard`,
//!   `productionCard`, `productionCardAmong`, `Among`, `joins`, `kindOf`, `sumsCharge`, `chargeOfPath`, `hasHysteresis`, `holdsPosition`, `asksAnalysis`, `leastEmission`, `modelOf`, `mergesOf`, `dcPatternOf`, `gated`,
//!   `insideOf`, `Points`, `inside`, `plane`
//! - what noise leaves out (`omitted_noise.zig`): `Carried`, `Omission`, `omittedNoise`, `tabled`

const models = @import("models.zig");
const batch = @import("batch.zig");
const library = @import("library.zig");
const model_properties = @import("model_properties");
const omitted_noise = @import("omitted_noise.zig");

/// The device contract: the declarations a device makes and the typed
/// surface hosts read them through.
pub const contract = @import("contract.zig");
/// Physical constants shared by the models and their fixtures.
pub const physics = @import("physics.zig");
/// Where evaluation outputs are staged and which of them each slot sums.
pub const staging = @import("staging.zig");
/// The ABI of the production model library: its layout record and chunk.
pub const abi = @import("model_abi");

/// One tag per shipped model: what a circuit batch stores.
pub const Kind = models.Kind;
/// The nine hand-written models: what a kernel instantiates per model.
pub const HandWritten = models.HandWritten;
/// The namespace of a hand-written model, by tag.
pub const Device = models.Device;
/// What a model is called: in place of `@tagName`, which a model that a deck brought has not.
pub const nameOf = models.nameOf;
/// A model that a deck brings, and the door for it.
pub const Brought = library.Brought;
pub const bring = models.bring;
pub const isBrought = models.isBrought;
/// Where a module that a deck brought has the time of a point.
pub const timeField = models.timeField;
/// The hand-written model a tag names, or null.
pub const handWrittenOf = models.handWrittenOf;
/// The production model a tag names, or null.
pub const productionOf = models.productionOf;
/// Whether a model is evaluated several elements at a time, its bits the
/// same at every width: a hand-written model or a straight-line kernel.
pub const inLanes = models.inLanes;
/// The model whose cards a straight-line kernel serves.
pub const modelOfKernel = models.modelOfKernel;
/// What a model declares, as data.
pub const layoutOf = models.layoutOf;
/// What a model promises beside that: what the core asks for in place of its name.
pub const propertiesOf = models.propertiesOf;
/// Who reads what a model keeps from point to point, and whether one of multiplier m is m side by side: by its record and its promises.
pub const memoryOf = models.memoryOf;
pub const isCopies = models.isCopies;
/// Where a model has the instance field of a name.
pub const fieldOf = models.fieldOf;
pub const Properties = model_properties.Properties;
/// Some charge sites of a model.
pub const Sites = model_properties.Sites;
/// The kinds of noise generator an analysis carries.
pub const Carried = omitted_noise.Carried;
/// A noise source of a circuit's devices that a run leaves out.
pub const Omission = omitted_noise.Omission;
/// Every one of them.
pub const omittedNoise = omitted_noise.omittedNoise;
/// A source of a model that no analysis carries.
pub const tabled = omitted_noise.tabled;
/// A production model's library entries.
pub const entriesOf = models.entriesOf;
/// One named value of a production model's card or instance.
pub const Parameter = library.Parameter;
/// Why a production model's card or instance value is refused.
pub const CardError = library.CardError;
/// Checks a production model's layout record against this core.
pub const checkLayout = library.check;

/// A batch of a hand-written model being filled, typed by its model.
pub const Card = batch.Card;
/// Opens a batch of a hand-written model in a circuit builder.
pub const card = batch.card;
/// Prepares a production model's card.
pub const prepare = batch.prepare;
/// The same in two halves, the first shared by the cards of one model.
pub const cardWords = batch.cardWords;
pub const begin = batch.begin;
pub const finish = batch.finish;
/// A prepared card that a given production model or kernel evaluates.
pub const example = batch.example;
/// A parameter of a production batch's card.
pub const parameterOf = batch.parameterOf;
/// A copy of a production batch's card with one parameter moved.
pub const changeCard = batch.changeCard;
pub const changeCardAll = batch.changeCardAll;
/// A copy of a production batch's card under another `gmin`.
pub const setGmin = batch.setGmin;
/// Whether such a copy still holds the batch's values.
pub const sameCard = batch.sameCard;
/// Hands a prepared card back to its model's own evaluation.
pub const withoutKernel = batch.withoutKernel;
/// A batch of a production model being filled.
pub const ProductionCard = batch.ProductionCard;
/// Opens a batch of a production model in a circuit builder.
pub const productionCard = batch.productionCard;
/// The same for a card that shares its batch with others of its kernel, and which do.
pub const productionCardAmong = batch.productionCardAmong;
pub const Among = batch.Among;
pub const joins = batch.joins;
/// The model of a circuit batch.
pub const kindOf = batch.kindOf;
/// Whether a batch's gate charge is a sum along a path.
pub const sumsCharge = batch.sumsCharge;
pub const chargeOfPath = batch.chargeOfPath;
/// Whether a batch is of switches that remember.
pub const hasHysteresis = batch.hasHysteresis;
/// Whether a circuit has digital primitives or switches.
pub const holdsPosition = batch.holdsPosition;
/// Whether some model of a circuit asks which analysis it is in.
pub const asksAnalysis = batch.asksAnalysis;
pub const leastEmission = batch.leastEmission;
/// The card of a circuit batch, typed.
pub const modelOf = batch.modelOf;
/// The unknowns a prepared card merges.
pub const mergesOf = batch.mergesOf;
/// The DC pattern of a circuit batch's card.
pub const dcPatternOf = batch.dcPatternOf;
/// Whether some terminal steers a batch's devices without DC current of its own.
pub const gated = batch.gated;
/// The values a batch's model names of itself: `id`, `gm`, `vth`.
pub const insideOf = batch.insideOf;
/// Solved points of a circuit, as a result holds them.
pub const Points = batch.Points;
/// The values inside one instance at them.
pub const inside = batch.inside;
/// The value plane a model stamps.
pub const plane = batch.plane;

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
