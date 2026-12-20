//! The bench's cards: the `.model` lines of the round-4 10k-chain deck
//! (`pre_chain_bsim4_10k.sp`), as `tools/cards.py` wrote them beside this
//! file, in; one constant per card out. One module, so every case that
//! names a card reads the same file.
//! Cites: round-4 oracle decks; `tools/cards.py` (the conversion rules).
//!
//! Contents:
//! - `pub const bsim4_nch: circuits.Card`, `pub const bsim4_pch: circuits.Card`

const circuits = @import("circuits");

/// The deck's `nch`: BSIM4 (LEVEL=54) as `bsim4va` parameters.
pub const bsim4_nch: circuits.Card = @import("bsim4_nch.zon");
/// The deck's `pch`.
pub const bsim4_pch: circuits.Card = @import("bsim4_pch.zon");
