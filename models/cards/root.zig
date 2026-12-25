//! SkyWater's own cards of this directory, `tools/cards.py`'s files of
//! `sky130_01v8_tt.sp`, in; one constant per card out, for tests.
//!
//! Contents:
//! - `pub const sky130_nfet_01v8: circuits.Card`, `pub const sky130_pfet_01v8: circuits.Card`
//! - `pub const sky130_memory: []const u8`: the cards of the kit's memory cells, as a netlist has them.

const circuits = @import("circuits");

/// The kit's 1.8 V n-channel transistor, bin 1/0.15 um, typical corner.
pub const sky130_nfet_01v8: circuits.Card = @import("sky130_nfet_01v8.zon");
/// Its p-channel one, bin 2/0.15 um.
pub const sky130_pfet_01v8: circuits.Card = @import("sky130_pfet_01v8.zon");

/// `sky130_memory_tt.sp`: the latch's two transistors, the one that reaches it, and a flash cell's; BSIM3 3.2 with `capmod` 3.
pub const sky130_memory: []const u8 = @embedFile("sky130_memory_tt.sp");
