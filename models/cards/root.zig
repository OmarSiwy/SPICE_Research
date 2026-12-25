//! SkyWater's own cards of this directory, `tools/cards.py`'s files of
//! `sky130_01v8_tt.sp`, and ASAP7's, in; one constant per card out, for tests.
//!
//! Contents:
//! - `pub const sky130_nfet_01v8: circuits.Card`, `pub const sky130_pfet_01v8: circuits.Card`
//! - `pub const asap7_nmos_rvt: circuits.Card`, `pub const asap7_pmos_rvt: circuits.Card`
//! - `pub const sky130_memory: []const u8`: the cards of the kit's memory cells, as a netlist has them.
//! - `pub const kits`: the netlist cards of four pairs of BSIM4 transistors, each with its two names.

const circuits = @import("circuits");

/// The kit's 1.8 V n-channel transistor, bin 1/0.15 um, typical corner.
pub const sky130_nfet_01v8: circuits.Card = @import("sky130_nfet_01v8.zon");
/// Its p-channel one, bin 2/0.15 um.
pub const sky130_pfet_01v8: circuits.Card = @import("sky130_pfet_01v8.zon");
/// ASAP7's 7 nm FinFETs of regular threshold, n and p, typical corner (BSIM-CMG).
pub const asap7_nmos_rvt: circuits.Card = @import("asap7_nmos_rvt.zon");
pub const asap7_pmos_rvt: circuits.Card = @import("asap7_pmos_rvt.zon");

/// `sky130_memory_tt.sp`: the latch's two transistors, the one that reaches it, and a flash cell's; BSIM3 3.2 with `capmod` 3.
pub const sky130_memory: []const u8 = @embedFile("sky130_memory_tt.sp");

/// SkyWater's 1.8 V and 5 V pairs and gf180's 3.3 V and 6 V ones, `version` 4.5 but for the last p, 4.6: the file, the n-channel card's name, the p-channel one's.
pub const kits = [_][3][]const u8{
    .{ @embedFile("sky130_01v8_tt.sp"), "sky130_nfet_01v8", "sky130_pfet_01v8" },
    .{ @embedFile("sky130_g5v0d10v5_tt.sp"), "sky130_nfet_g5v0d10v5", "sky130_pfet_g5v0d10v5" },
    .{ @embedFile("gf180_03v3_typical.sp"), "nfet_03v3", "pfet_03v3" },
    .{ @embedFile("gf180_06v0_typical.sp"), "nfet_06v0", "pfet_06v0" },
};
