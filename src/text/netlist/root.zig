//! A deck's bodies made a circuit of the core: the outline and the values of
//! its parameters in; per different call of a subcircuit one variant
//! (`elaborate`), the devices' cards prepared, and everything in the core's
//! builder (`place`) out. What the deck calls the elements the core numbers
//! goes along (`naming`), and so does what another run of it would change
//! (`reached`). It asks for no analysis: that is the control's.
//! Cites: docs/FRONTEND.md; docs/DECISIONS.md KR16.
//!
//! Contents:
//! - `pub const elaborate`: bodies with their values, one variant per different call.
//! - `pub const place`: the circuit, every call put in place.
//! - `pub const models`, `pub const passive`, `pub const source`, `pub const line`: what a card of each kind means.
//! - `pub const starts`: where a circuit is said to stand.
//! - `pub const ports`: the parameters of a circuit's ports.
//! - `pub const naming`: what the deck calls the elements the core numbers.
//! - `pub const reached`: the circuit of another run, of the values that move.
//! - `pub const drawn`: what the numbers that a deck draws are called.

/// Bodies with their values.
pub const elaborate = @import("elaborate.zig");
/// The circuit of a deck.
pub const place = @import("place.zig");
/// Which of the engine's models a `.model` card means.
pub const models = @import("models.zig");
/// A resistor, a capacitor or a coil that is more than its nodes and a number.
pub const passive = @import("passive.zig");
/// An independent source's card.
pub const source = @import("source.zig");
/// Lines: a `T` card, or an `O` or a `Y` with its `.model`.
pub const line = @import("line.zig");
/// What a deck says of where its circuit stands.
pub const starts = @import("starts.zig");
/// The parameters of a circuit's ports.
pub const ports = @import("ports.zig");
/// What the deck calls the elements the core numbers.
pub const naming = @import("naming.zig");
/// The values of a deck that a draw or a step reaches, and the circuit they change.
pub const reached = @import("reached.zig");
/// What the numbers that a deck draws are called.
pub const drawn = @import("drawn.zig");

// ---- tests ----

test {
    _ = source;
    _ = models;
    _ = line;
    _ = @import("coupling.zig");
}
