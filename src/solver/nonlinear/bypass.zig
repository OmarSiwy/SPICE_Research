//! P1 and P2, bypass at bit-equal keys: registered item 6 of build brief
//! 2.5, exact class. Per device batch and Newton iterate, each instance's
//! key in: its model row, the bits of the unknowns it reads, and its held
//! values; for each instance the representative whose evaluation it reads
//! out, so each distinct device state is evaluated once (P2) and assembly
//! reads a member's outputs through one indirection, as the circuit's
//! instance classes already lay out. P1 tests every iterate, the first
//! included, which is 33 to 43% of evaluations and never eligible in
//! ESpice's rule. At bit-equal keys the representative's evaluation is
//! bitwise the member's own: no tolerance, no correction.
//!
//! On BSIM4 a whole-`Instance` key fails in transient (65 to 86% of
//! equal-voltage pairs differ in bytes after two commits), so the key is
//! the model row, the unknowns read and the held values, and the
//! per-instance charges are re-read exactly, at 0.54 to 0.57 of a dual
//! `evalQ`, until VerA offers a latch-free charge output (brief 4.4;
//! decision 6.12's default: re-read, not shared as a rounding change).
//!
//! Admitted (`plan.Item.bit_equal_bypass`): duplicate device states
//! (`Features.duplicate_state_fraction` above 0). Fallback: every instance
//! evaluated (`plan.Bypass.none`). Oracle (brief 4.10): P2 bitwise against
//! evaluating every instance. The body is a known gap, `bit_equal_bypass`
//! (docs/TESTING.md); the script to adapt is round 3's
//! `prelayout/p1_dedup.py`. Evidence: 13 times fewer evaluations on an
//! SRAM, 2.1 times on an inverter chain (round 3's 6 times, corrected by
//! its audit), nothing on analog; toy model.
//! Kill experiments (round 3 `prelayout/REPORT.md`): P1, ESpice's
//! `logic_bsim4_1k` and `chain_psp103_1k`, dead if evaluated instances
//! fall under 30% or a deck leaves tolerance; P2, unique keys per iterate
//! on `scaling_parallel_inverters_2000` and `sram_bsim4_10k`, dead if
//! exact-bit duplicates are under 30% once P1 is on, or if the hash and
//! gather exceed 10% of one evaluation. Not run (ESpice's BSIM4 decks).
//! Cites: build brief 2.5 item 6, 4.2 (instance classes), 4.4 and decision
//! 6.11 (bit-equal keys by default); round 4 `audit/AUDIT.md`, change 21.
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const Error`: why it cannot run.
//! - `pub fn representatives(gpa: Allocator, keys: []const u64, key_words: u32, representative: []u32) Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");

/// The planner's tag for this item (`plan.Item`).
pub const item = .bit_equal_bypass;
/// Its class (`plan.Class`): the same operations' results, read once.
pub const class = .exact;
/// Nothing of the formulation: what it needs is of the device contract
/// (an instance-class id and the declared inputs of an evaluation, brief 4.4).
pub const requires: core.requirements.Set = .empty;

/// Why bypass did not run.
pub const Error = Allocator.Error || error{
    /// Bypass is not built.
    NotBuilt,
};

/// Writes, for each instance, the first instance whose key is bit-equal to
/// its own (itself when none is earlier). `keys[instance * key_words +
/// word]` holds an instance's key. Not built: fails with `error.NotBuilt`
/// (known gap `bit_equal_bypass`). Asserts one key and one output per instance.
pub fn representatives(gpa: Allocator, keys: []const u64, key_words: u32, representative: []u32) Error!void {
    assert(key_words >= 1);
    assert(keys.len == representative.len * key_words);
    _ = gpa;
    return error.NotBuilt;
}
