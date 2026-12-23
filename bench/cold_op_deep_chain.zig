//! Case: the cold operating point of a deep chain. 200 resistor-load
//! inverters in a row with the input at mid-rail (0.9 V), Newton from zero:
//! the research's hardest operating point (1,511 ngspice iterations at 200
//! stages with a mid-rail input).
//! Cites: build brief 2.2 (round-4 oracle), 2.5 (win table, cold operating
//! point), 4.11.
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
pub const name = "cold_op_deep_chain";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Cold operating point";

/// The chain's stage count.
pub const Size = struct { stages: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 200 };

/// Its queries are operating points.
pub const analysis = .op;

/// The region the research says binds.
pub const expected_binding: probe.Region = .converge;
/// What that expectation rests on.
pub const evidence = "brief 2.5 (win table, cold operating point): ngspice takes 291-390 iterations at " ++
    "1,000 stages and 1,511 at 200 stages with a mid-rail input; brief 2.2 (round-4 oracle): " ++
    "the operating point is 26-30% of a 10k chain's run (193 iterations, gmin stepping); " ++
    "brief 4.11: cold operating point on a deep chain, converge and Newton iterations";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The chain with its input at mid-rail.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.chain(gpa, .{ .stages = at.stages, .input_volts = circuits.supply_volts / 2 });
}

/// One operating point: the circuit as built.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params {
    _ = at;
    return arena.dupe(op.Params, &.{.{}});
}
