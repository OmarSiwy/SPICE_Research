//! Case: harmonic balance. A sine-driven RC ladder of 24 sections with a
//! junction at every node, 16 harmonics (33 samples): each Newton step is
//! one GMRES solve on the collocation Jacobian, preconditioned by the
//! period's mean `G + jkwC` factored for every harmonic as the lanes of one
//! complex factor. The planner takes harmonic balance only on a hint no
//! session carries, so the case pins it (`pins`).
//! Cites: build brief 2.5 (win table, periodic and RF); circuit-sim-by-hand
//! `analyses/07-harmonic-balance.md` section 7; round 3 `timescales/REPORT.md` 3.1.
//!
//! Contents:
//! - `pub const name`, `pub const row`, `pub const Size`, `pub const size`, `pub const analysis`
//! - `pub const expected_binding`, `pub const evidence`, `pub const status`
//! - `pub const pins`: the steady solver, harmonic balance.
//! - `pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit`
//! - `pub fn points(arena: Allocator, at: Size) Allocator.Error![]const pss.Params`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");
const circuits = @import("circuits");
const pss = @import("analyses").Module(.pss);

/// The name `bench -- <name>` selects.
pub const name = "harmonic_balance";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Periodic and RF";

/// The ladder's sections and the harmonics kept.
pub const Size = struct { sections: u32, harmonics: u16 };
/// The size the bench runs.
pub const size: Size = .{ .sections = 24, .harmonics = 16 };

/// Its queries are periodic steady states.
pub const analysis = .pss;

/// The region the research says binds.
pub const expected_binding: probe.Region = .solve;
/// What that expectation rests on.
pub const evidence = "circuit-sim-by-hand analyses/07 section 7: matrix-free GMRES, each Krylov iteration " ++
    "the device data reused and a preconditioner solve; round-3 timescales 3.1: the block-diagonal " ++
    "preconditioner in harmonics takes 2 to 73 GMRES iterations a Newton step";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// Harmonic balance, which the planner chooses only on the hint `linear`.
pub const pins = .{ .steady = .harmonic_balance };

/// The ladder.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.drivenLadder(gpa, .{ .sections = at.sections });
}

/// One periodic steady state of the drive's period from the operating point.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const pss.Params {
    return arena.dupe(pss.Params, &.{.{ .period = 1 / circuits.ladder_drive_hertz, .harmonics = at.harmonics }});
}
