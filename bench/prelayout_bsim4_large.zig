//! Case: the pre-layout single circuit with BSIM4, as large as runs in a
//! few seconds here. A chain of 5,000 CMOS inverters of BSIM4 (10,000
//! transistors, the research deck's count) at its DC operating point, the input low.
//! Cites: build brief 2.2 (round-4 oracle split), 2.5 (win table,
//! pre-layout single), 4.11; docs/DECISIONS.md M7.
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
pub const name = "prelayout_bsim4_large";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Pre-layout, single circuit";

/// The chain's stage count.
pub const Size = struct { stages: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 5_000 };

/// Its queries are operating points.
pub const analysis = .op;

/// The region the research says binds.
pub const expected_binding: probe.Region = .evaluate;
/// What that expectation rests on.
pub const evidence = "brief 2.2 (round-4 oracle: ngspice 45.2, KLU, one BSIM4 card): device evaluation is " ++
    "83-88% of the pre-layout transient at 1k transistors and 77-81% at 10k; brief 4.11: " ++
    "pre-layout single, evaluate";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The chain, bare, its input at 0 V.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.cmosChain(gpa, .bsim4va, .{ .stages = at.stages, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
}

/// One operating point: the circuit as built.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params {
    _ = at;
    return arena.dupe(op.Params, &.{.{}});
}
