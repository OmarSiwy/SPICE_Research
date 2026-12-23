//! Case: post-layout, thin, at DC. A ring of 6,667 inverters whose every
//! wire is an extracted RC ladder of 10 segments (20,001 device instances,
//! 66,670 resistors, 66,670 capacitors, 73,339 unknowns, the smallest real
//! design's size in brief 2.5): the linear parasitics outnumber the
//! devices, and each node couples only along its wire.
//! Cites: build brief 2.2 (round-4 oracle, thin decks), 2.5 (post-layout),
//! 4.11.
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

/// The name `bench -- <name>` selects.
pub const name = "postlayout_thin_dc";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Post-layout, single run";

/// The ring's stage count and the RC segments of each wire.
pub const Size = struct { stages: u32, segments: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 6667, .segments = 10 };

/// Its queries are operating points.
pub const analysis = .op;

/// The region the research says binds.
pub const expected_binding: probe.Region = .stamp_linear;
/// What that expectation rests on.
pub const evidence = "brief 2.2 (round-4 oracle: ngspice 45.2 with KLU): on thin decks (chain, ring) factor " ++
    "plus solve is 20-23% and 21-29% goes to restamping extracted R and C every iteration; " ++
    "brief 4.11: post-layout thin, stamp-linear and assemble";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The ring with RC wires.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages, .segments = at.segments });
}

/// One operating point: the circuit as built.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params {
    _ = at;
    return arena.dupe(op.Params, &.{.{}});
}
