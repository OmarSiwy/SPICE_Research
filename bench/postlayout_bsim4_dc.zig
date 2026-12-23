//! Case: post-layout, thin, at DC, with BSIM4. The CMOS chain of 500
//! BSIM4 inverters (1,000 transistors) with a ten-segment RC wire into
//! every stage after the first (4,990 resistors, 4,990 capacitors), at its
//! DC operating point, the input low.
//! Cites: build brief 2.2 (round-4 oracle: thin decks), 4.11 (post-layout
//! thin, "chain or ring with extracted RC"); docs/DECISIONS.md M7.
//!
//! Contents:
//! - `pub const name`, `pub const row`, `pub const Size`, `pub const size`, `pub const analysis`
//! - `pub const expected_binding`, `pub const evidence`, `pub const status`
//! - `pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit`
//! - `pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");
const circuits = @import("circuits");
const op = @import("analyses").Module(.op);
const cards = @import("bench_cards");

/// The name `bench -- <name>` selects.
pub const name = "postlayout_bsim4_dc";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Post-layout, single run";

/// The chain's stage count and the RC segments of each wire.
pub const Size = struct { stages: u32, segments: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 500, .segments = 10 };

/// Its queries are operating points.
pub const analysis = .op;

/// The region the research says binds.
pub const expected_binding: probe.Region = .evaluate;
/// What that expectation rests on.
pub const evidence = "brief 2.2 (round-4 oracle: ngspice 45.2 with KLU): with BSIM4 on thin decks device " ++
    "evaluation stays the largest share; brief 4.11: post-layout thin";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The chain with its wires, its input at 0 V.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.cmosChain(gpa, .bsim4va, .{ .stages = at.stages, .segments = at.segments, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
}

/// One operating point: the circuit as built.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params {
    _ = at;
    return arena.dupe(op.Params, &.{.{}});
}
