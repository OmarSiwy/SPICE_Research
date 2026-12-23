//! Case: post-layout, thin, in time. The ring of 6,667 inverters whose
//! every wire is an extracted RC ladder of 10 segments (73,339 unknowns)
//! from the kicked state (every output at a logic level but one) over a
//! window of a few stage delays: one edge travels while the rest of the
//! ring holds, the nearly idle activity of the round-4 post-layout decks.
//! Cites: build brief 2.2 (round-4 oracle, thin decks), 2.5 (post-layout),
//! 4.11.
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

/// The name `bench -- <name>` selects.
pub const name = "tran_postlayout_thin";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Post-layout, single run";

/// The ring's stage count and the RC segments of each wire.
pub const Size = struct { stages: u32, segments: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 6667, .segments = 10 };

/// Its queries are transients.
pub const analysis = .tran;

/// The region the research says binds.
pub const expected_binding: probe.Region = .stamp_linear;
/// What that expectation rests on.
pub const evidence = "brief 2.2 (round-4 oracle: ngspice 45.2 with KLU): on thin decks (chain, ring) factor " ++
    "plus solve is 20-23% and 21-29% goes to restamping extracted R and C every iteration; " ++
    "brief 4.11: post-layout thin, stamp-linear and assemble";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The window, in seconds: a few stage delays.
pub const end: f64 = 1e-9;
/// ngspice's print step, in seconds; it is also the longest step.
pub const print_step: f64 = 10e-12;

/// The ring with RC wires.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages, .segments = at.segments });
}

/// One transient from the kicked ring.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tran.Params {
    const start = try circuits.kicked(arena, .{ .stages = at.stages, .segments = at.segments }, circuits.supply_volts);
    return arena.dupe(tran.Params, &.{.{ .end = end, .print_step = print_step, .start = .{ .initial = start } }});
}
