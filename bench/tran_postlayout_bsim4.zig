//! Case: the post-layout single run in time with the device the research
//! timed. A chain of 100 CMOS inverters of BSIM4, every wire after the
//! first an RC ladder of 10 segments (the thin post-layout class of brief
//! 4.11), driven by the transient fixture's pulse train, from its operating
//! point, on ngspice's step control.
//! Cites: build brief 2.2 (round-4 oracle: on thin decks factor plus solve
//! is 20-23% and restamping the extracted R and C 21-29%), 2.5 (win table,
//! post-layout single), 4.11; docs/DECISIONS.md ML1.
//!
//! Contents:
//! - `pub const name`, `pub const row`, `pub const Size`, `pub const size`, `pub const analysis`
//! - `pub const expected_binding`, `pub const evidence`, `pub const status`
//! - `pub const end`, `pub const print_step`: the window and ngspice's print step.
//! - `pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit`
//! - `pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tran.Params`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");
const circuits = @import("circuits");
const tran = @import("analyses").Module(.tran);
const cards = @import("bench_cards");

/// The name `bench -- <name>` selects.
pub const name = "tran_postlayout_bsim4";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Post-layout, single run";

/// The chain's stage count and the RC segments of each wire.
pub const Size = struct { stages: u32, segments: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 100, .segments = 10 };

/// Its queries are transients.
pub const analysis = .tran;

/// The region the research says binds.
pub const expected_binding: probe.Region = .stamp_linear;
/// What that expectation rests on.
pub const evidence = "brief 2.2 (round-4 oracle): on thin post-layout decks factor plus solve is 20-23% of " ++
    "ngspice's transient and restamping the extracted R and C every iteration 21-29%; brief 4.11: " ++
    "post-layout thin, stamp-linear and assemble";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The window, in seconds: two periods of the input.
pub const end: f64 = 2e-9;
/// ngspice's print step, in seconds; it is also the longest step.
pub const print_step: f64 = 10e-12;

/// The chain with its RC wires, driven by the pulse train.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.cmosChain(gpa, .bsim4va, shape(at));
}

/// One transient from the logic state of a low input.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tran.Params {
    const start = try circuits.cmosLow(arena, shape(at));
    return arena.dupe(tran.Params, &.{.{ .end = end, .print_step = print_step, .start = .{ .initial = start } }});
}

// ---- private ----

fn shape(at: Size) circuits.CmosChain {
    return .{ .stages = at.stages, .segments = at.segments, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters };
}
