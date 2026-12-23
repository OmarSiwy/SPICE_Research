//! Case: the pre-layout single circuit, small. A ring of 25 resistor-load
//! inverters (75 device instances, 27 unknowns) at its DC operating point.
//! Device models only, no parasitics: the circuit as the schematic draws it.
//! Cites: build brief 2.2 (round-4 oracle split), 2.5 (win table,
//! pre-layout single), 4.11.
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
pub const name = "prelayout_single_small";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Pre-layout, single circuit";

/// The ring's stage count.
pub const Size = struct { stages: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 25 };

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

/// The ring, bare.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages });
}

/// One operating point: the circuit as built.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params {
    _ = at;
    return arena.dupe(op.Params, &.{.{}});
}
